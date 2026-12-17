import AVFoundation

/// Microphone capture at 16 kHz mono Float32. The AVAudioEngine only exists while recording.
final class Recorder {
    private var engine: AVAudioEngine?
    /// Audio not yet delivered by `onChunk` and, while the recording lasts <= `keepAllSeconds`, also what was
    /// already delivered (so the whole recording can be transcribed if a segment fails). Guarded by `lock`.
    private var samples: [Float] = []
    private var total = 0         // total samples recorded (guarded by `lock`)
    private var trimmed = false   // delivered audio has already been discarded (guarded by `lock`)
    /// Up to this duration the whole recording is kept; beyond it, only what is still undelivered.
    static let keepAllSeconds = 120
    private let lock = NSLock()
    private var session = 0   // guarded by `lock`; discards buffers from recordings already stopped
    /// Stopping AVAudioEngine can take seconds (low memory, Bluetooth mic): never on the main thread.
    private static let teardown = DispatchQueue(label: "silbo.recorder.teardown", qos: .userInitiated)
    /// Safety cap: when reached, `onLimit` fires (the app stops and transcribes) instead of recording
    /// blindly. 16 kHz mono Float32 is about 3.8 MB per minute.
    static let maxSeconds = 15 * 60
    /// `maxSeconds` was reached; called on the main thread, once per recording.
    var onLimit: (() -> Void)?
    private var limitHit = false        // guarded by `lock`
    private var convertErrors = 0       // guarded by `lock`
    /// Normalized input level (0…1), delivered on the main thread while recording.
    var onLevel: ((Float) -> Void)?
    /// New audio chunks (>= `chunkSeconds`) while recording, on the main thread, to transcribe
    /// on the fly. `stop()` separately returns whatever has not been delivered yet.
    var onChunk: (([Float]) -> Void)?
    static let chunkSeconds = 1
    private var delivered = 0   // samples already delivered by `onChunk` (guarded by `lock`)
    private var chunkTimer: Timer?

    var isRecording: Bool { engine != nil }

    /// Seconds recorded so far in the current recording.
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
        Log.dictation.info("Recording: input \(inFormat.sampleRate, privacy: .public) Hz, \(inFormat.channelCount, privacy: .public) channels")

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
                Log.dictation.notice("Limit of \(Recorder.maxSeconds, privacy: .public) s reached")
                DispatchQueue.main.async { self.onLimit?() }
            }
        }
        try engine.start()
        self.engine = engine
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.deliverChunk() }
        RunLoop.main.add(t, forMode: .common)
        chunkTimer = t
    }

    /// Main thread only, like `stop()`: that way no chunk is delivered after stopping.
    private func deliverChunk() {
        lock.lock()
        let chunk = samples.count - delivered >= Recorder.chunkSeconds * 16000 ? Array(samples[delivered...]) : []
        delivered += chunk.count
        if total > Recorder.keepAllSeconds * 16000 {
            // It will no longer be transcribed whole: what was delivered is not needed (15 min would be ~57 MB).
            samples.removeFirst(delivered)
            delivered = 0
            trimmed = true
        }
        lock.unlock()
        if !chunk.isEmpty { onChunk?(chunk) }
    }

    /// Stops the recording and immediately returns the total samples recorded, the whole recording (only if
    /// it lasts <= `keepAllSeconds`) and what `onChunk` has not yet delivered; the audio engine is released in the background.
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
        Log.dictation.info("Recording stopped: \(seconds(count), privacy: .public)")
        if errors > 0 { Log.dictation.error("\(errors, privacy: .public) audio buffers could not be converted") }
        Recorder.teardown.async {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        return (count, all, rest)
    }
}
