import SilboCore
@preconcurrency import AVFoundation

/// Transcribes an audio file (or the audio track of a video): reads it piece by piece at 16 kHz mono,
/// splits it at pauses with `Segmenter`, like a dictation, and transcribes each segment with the engine.
/// Each segment is a paragraph with its start time. It doesn't tell speakers apart: it transcribes all
/// voices in a row. The file is never loaded whole into memory (one hour at 16 kHz would be about 230 MB).
final class FileTranscriber: @unchecked Sendable {   // mutable state shared only under `lock`
    struct Paragraph {
        let start: TimeInterval
        let text: String
    }

    struct Transcript {
        let file: URL
        let duration: TimeInterval
        let paragraphs: [Paragraph]

        /// Plain text, with or without each paragraph's time.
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
    private var cancelled = false   // guarded by `lock`
    private var isCancelled: Bool { lock.withLock { cancelled } }

    init(engine: Engine) { self.engine = engine }

    /// Stops the current transcription; `completion` is never called.
    func cancel() { lock.withLock { cancelled = true } }

    /// Transcribes `url` in the background. `progress` (0…1) and `completion` arrive on the main thread.
    func run(_ url: URL, language: String,
             progress: @escaping (Double) -> Void,
             completion: @escaping (Result<Transcript, Failure>) -> Void) {
        engine.beginDictation()   // starts the engine now and keeps it pinned for the whole file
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

    // MARK: Work (off the main thread)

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
        var consumed = 0   // samples already sent to the engine: the start of the next segment
        var read = 0
        var paragraphs: [Paragraph] = []
        var lost = 0

        func send(_ pcm: [Float]) {
            let start = TimeInterval(consumed) / Double(Segmenter.rate)
            consumed += pcm.count
            guard pcm.count >= Segmenter.rate * 3 / 10 else { return }   // < 0.3 s: nothing to transcribe
            if let raw = engine.transcribeNow(pcm, language: language) {
                let cleaned = Settings.cleanup == .off ? raw : TextCleanup.basic(raw)
                let text = Replacement.apply(Settings.replacements, to: cleaned)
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
            // One second at a time, like the microphone: Segmenter re-analyzes the pending audio on every call.
            while buffer.count >= Segmenter.rate {
                let second = Array(buffer.prefix(Segmenter.rate))
                buffer.removeFirst(Segmenter.rate)
                if let segment = segmenter.add(second) { send(segment) }
            }
        }
        if isCancelled { reader.cancelReading(); return .failure(.unreadable) }
        if reader.status == .failed {
            Log.dictation.error("Could not read the file: \(reader.error?.localizedDescription ?? "?", privacy: .public)")
            if read == 0 { return .failure(.unreadable) }
        }
        send(segmenter.take() + buffer)

        let secs = Int(Date().timeIntervalSince(started))
        Log.dictation.info("File transcribed: \(seconds(read), privacy: .public) in \(secs, privacy: .public) s, \(paragraphs.count, privacy: .public) paragraphs, \(lost, privacy: .public) segments lost")
        return .success(Transcript(file: url, duration: Double(read) / Double(Segmenter.rate), paragraphs: paragraphs))
    }
}
