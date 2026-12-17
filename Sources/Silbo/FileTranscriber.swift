@preconcurrency import AVFoundation

/// Transcribe un archivo de audio (o la pista de audio de un vídeo): lo lee poco a poco a 16 kHz mono,
/// lo corta en las pausas con `Segmenter`, igual que un dictado, y transcribe cada tramo con el motor.
/// Cada tramo es un párrafo con la hora a la que empieza. No distingue quién habla: transcribe todas las
/// voces seguidas. El archivo nunca se carga entero en memoria (una hora a 16 kHz serían unos 230 MB).
final class FileTranscriber: @unchecked Sendable {   // estado mutable compartido solo bajo `lock`
    struct Paragraph {
        let start: TimeInterval
        let text: String
    }

    struct Transcript {
        let file: URL
        let duration: TimeInterval
        let paragraphs: [Paragraph]

        /// Texto plano, con o sin la hora de cada párrafo.
        func text(timestamps: Bool) -> String {
            paragraphs.map { p in
                timestamps ? "[\(Self.clock(p.start, long: duration >= 3600))] \(p.text)" : p.text
            }.joined(separator: "\n\n")
        }

        static func clock(_ t: TimeInterval, long: Bool) -> String {
            let s = Int(t)
            return long ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                        : String(format: "%02d:%02d", s / 60, s % 60)
        }
    }

    enum Failure: Error { case unreadable, noAudio }

    private let engine: Engine
    private let lock = NSLock()
    private var cancelled = false   // protegido por `lock`
    private var isCancelled: Bool { lock.withLock { cancelled } }

    init(engine: Engine) { self.engine = engine }

    /// Para la transcripción en curso; `completion` no llega a llamarse.
    func cancel() { lock.withLock { cancelled = true } }

    /// Transcribe `url` en segundo plano. `progress` (0…1) y `completion` llegan en el hilo principal.
    func run(_ url: URL, language: String,
             progress: @escaping (Double) -> Void,
             completion: @escaping (Result<Transcript, Failure>) -> Void) {
        engine.beginDictation()   // arranca el motor ya y lo fija durante todo el archivo
        Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: url)
            let readable = (try? await asset.load(.isReadable)) ?? false
            let tracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            DispatchQueue.global(qos: .userInitiated).async {
                let result: Result<Transcript, Failure>
                if !readable {
                    result = .failure(.unreadable)
                } else if tracks.isEmpty {
                    result = .failure(.noAudio)
                } else {
                    result = self.transcribe(asset, tracks, url, duration, language, progress)
                }
                self.engine.endFile()
                DispatchQueue.main.async {
                    guard !self.isCancelled else { return }
                    completion(result)
                }
            }
        }
    }

    // MARK: Trabajo (fuera del hilo principal)

    private func transcribe(_ asset: AVURLAsset, _ tracks: [AVAssetTrack], _ url: URL, _ duration: TimeInterval,
                            _ language: String, _ progress: @escaping (Double) -> Void) -> Result<Transcript, Failure> {
        guard let reader = try? AVAssetReader(asset: asset) else { return .failure(.unreadable) }
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Segmenter.rate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        guard reader.canAdd(output) else { return .failure(.unreadable) }
        reader.add(output)
        guard reader.startReading() else { return .failure(.unreadable) }

        let started = Date()
        let total = max(duration * Double(Segmenter.rate), 1)
        var segmenter = Segmenter()
        var buffer: [Float] = []
        var consumed = 0   // muestras ya enviadas al motor: el inicio del tramo siguiente
        var read = 0
        var paragraphs: [Paragraph] = []
        var lost = 0

        func send(_ pcm: [Float]) {
            let start = TimeInterval(consumed) / Double(Segmenter.rate)
            consumed += pcm.count
            guard pcm.count >= Segmenter.rate * 3 / 10 else { return }   // < 0,3 s: nada que transcribir
            if let raw = engine.transcribeNow(pcm, language: language) {
                let text = Settings.cleanup == .off ? raw : TextCleanup.basic(raw)
                if !text.isEmpty { paragraphs.append(Paragraph(start: start, text: text)) }
            } else {
                lost += 1
                paragraphs.append(Paragraph(start: start, text: L("[This part couldn't be transcribed]")))
            }
            let done = min(Double(consumed) / total, 1)
            DispatchQueue.main.async { progress(done) }
        }

        while !isCancelled, let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: bytes / 4)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
            read += chunk.count
            buffer += chunk
            // De segundo en segundo, como el micrófono: el Segmenter reanaliza lo pendiente en cada llamada.
            while buffer.count >= Segmenter.rate {
                let second = Array(buffer.prefix(Segmenter.rate))
                buffer.removeFirst(Segmenter.rate)
                if let segment = segmenter.add(second) { send(segment) }
            }
        }
        if isCancelled { reader.cancelReading(); return .failure(.unreadable) }
        if reader.status == .failed {
            Log.dictation.error("No se pudo leer el archivo: \(reader.error?.localizedDescription ?? "?", privacy: .public)")
            if read == 0 { return .failure(.unreadable) }
        }
        send(segmenter.take() + buffer)

        let secs = Int(Date().timeIntervalSince(started))
        Log.dictation.info("Archivo transcrito: \(seconds(read), privacy: .public) en \(secs, privacy: .public) s, \(paragraphs.count, privacy: .public) párrafos, \(lost, privacy: .public) tramos perdidos")
        return .success(Transcript(file: url, duration: Double(read) / Double(Segmenter.rate), paragraphs: paragraphs))
    }
}
