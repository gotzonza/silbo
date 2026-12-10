import AVFoundation

/// Captura del micrófono a 16 kHz mono Float32. El AVAudioEngine solo existe mientras se graba.
final class Recorder {
    private var engine: AVAudioEngine?
    /// Audio aún no entregado por `onChunk` y, mientras la grabación dure ≤ `keepAllSeconds`, también el ya
    /// entregado (para poder transcribirla entera si falla un tramo). Protegido por `lock`.
    private var samples: [Float] = []
    private var total = 0         // muestras grabadas en total (protegido por `lock`)
    private var trimmed = false   // ya se descartó audio entregado (protegido por `lock`)
    /// Hasta esta duración se guarda la grabación entera; pasada, solo lo que falta por entregar.
    static let keepAllSeconds = 120
    private let lock = NSLock()
    private var session = 0   // protegido por `lock`; descarta buffers de grabaciones ya paradas
    /// Parar AVAudioEngine puede tardar segundos (memoria justa, micro Bluetooth): nunca en el hilo principal.
    private static let teardown = DispatchQueue(label: "silbo.recorder.teardown", qos: .userInitiated)
    /// Tope de seguridad: al llegar se avisa por `onLimit` (la app para y transcribe) en vez de seguir
    /// grabando a ciegas. 16 kHz mono Float32 ≈ 3,8 MB por minuto.
    static let maxSeconds = 15 * 60
    /// Se ha llegado a `maxSeconds`; en el hilo principal, una vez por grabación.
    var onLimit: (() -> Void)?
    private var limitHit = false        // protegido por `lock`
    private var convertErrors = 0       // protegido por `lock`
    /// Nivel de entrada normalizado (0…1), entregado en el hilo principal mientras se graba.
    var onLevel: ((Float) -> Void)?
    /// Trozos de audio nuevos (≥ `chunkSeconds`) mientras se graba, en el hilo principal, para transcribir
    /// sobre la marcha. `stop()` devuelve aparte lo que aún no se ha entregado.
    var onChunk: (([Float]) -> Void)?
    static let chunkSeconds = 1
    private var delivered = 0   // muestras ya entregadas por `onChunk` (protegido por `lock`)
    private var chunkTimer: Timer?

    var isRecording: Bool { engine != nil }

    /// Segundos grabados hasta ahora en la grabación en curso.
    var recordedSeconds: Int { lock.withLock { total } / 16000 }

    static var hasMicAccess: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    static func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() throws {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: target)
        else { throw NSError(domain: "silbo", code: 1) }

        lock.lock()
        samples.removeAll(keepingCapacity: false); delivered = 0; total = 0; trimmed = false; session += 1
        limitHit = false; convertErrors = 0
        let mine = session
        lock.unlock()
        Log.dictation.info("Grabando: entrada \(inFormat.sampleRate, privacy: .public) Hz, \(inFormat.channelCount, privacy: .public) canales")

        input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let ratio = target.sampleRate / inFormat.sampleRate
            let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
            var fed = false
            var err: NSError?
            converter.convert(to: out, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard err == nil, let ch = out.floatChannelData?[0] else {
                self.lock.withLock { if self.session == mine { self.convertErrors += 1 } }
                return
            }
            let n = Int(out.frameLength)
            if n > 0, self.onLevel != nil, self.lock.withLock({ self.session == mine }) {
                var sum: Float = 0
                for i in 0..<n { sum += ch[i] * ch[i] }
                let db = 20 * log10(max(sqrt(sum / Float(n)), 1e-6))
                let level = min(max((db + 55) / 40, 0), 1)   // -55 dB → 0, -15 dB → 1
                DispatchQueue.main.async { self.onLevel?(level) }
            }
            self.lock.lock()
            var reachedLimit = false
            if self.session == mine {
                if self.total < Recorder.maxSeconds * 16000 {
                    self.samples.append(contentsOf: UnsafeBufferPointer(start: ch, count: n))
                    self.total += n
                } else if !self.limitHit {
                    self.limitHit = true
                    reachedLimit = true
                }
            }
            self.lock.unlock()
            if reachedLimit {
                Log.dictation.notice("Límite de \(Recorder.maxSeconds, privacy: .public) s alcanzado")
                DispatchQueue.main.async { self.onLimit?() }
            }
        }
        try engine.start()
        self.engine = engine
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.deliverChunk() }
        RunLoop.main.add(t, forMode: .common)
        chunkTimer = t
    }

    /// Solo en el hilo principal, igual que `stop()`: así ningún trozo se entrega después de parar.
    private func deliverChunk() {
        lock.lock()
        let chunk = samples.count - delivered >= Recorder.chunkSeconds * 16000 ? Array(samples[delivered...]) : []
        delivered += chunk.count
        if total > Recorder.keepAllSeconds * 16000 {
            // Ya no se transcribirá entera: lo entregado sobra (15 min serían ~57 MB).
            samples.removeFirst(delivered)
            delivered = 0
            trimmed = true
        }
        lock.unlock()
        if !chunk.isEmpty { onChunk?(chunk) }
    }

    /// Para la grabación y devuelve al instante el total de muestras grabadas, la grabación entera (solo si
    /// dura ≤ `keepAllSeconds`) y lo que `onChunk` aún no entregó; el motor de audio se libera en segundo plano.
    func stop() -> (count: Int, all: [Float]?, rest: [Float]) {
        guard let engine else { return (0, nil, []) }
        self.engine = nil
        chunkTimer?.invalidate()
        chunkTimer = nil
        lock.lock()
        session += 1
        let count = total
        let all = trimmed ? nil : samples
        let rest = Array(samples[min(delivered, samples.count)...])
        let errors = convertErrors
        samples = []
        delivered = 0
        total = 0
        lock.unlock()
        Log.dictation.info("Grabación parada: \(seconds(count), privacy: .public)")
        if errors > 0 { Log.dictation.error("\(errors, privacy: .public) búferes de audio no se pudieron convertir") }
        Recorder.teardown.async {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        return (count, all, rest)
    }
}
