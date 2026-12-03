import Foundation

/// Cliente del proceso auxiliar `silbo-engine` (donde vive Whistle).
///
/// El motor se arranca al empezar a dictar y se cierra tras `idleMinutes` sin uso: al morir el
/// proceso, macOS recupera toda su memoria. Con `idleMinutes == 0` se queda siempre cargado.
final class Engine {
    static let languages: [(code: String, name: String)] = [
        ("es", "Español"), ("en", "English"), ("de", "Deutsch"), ("fr", "Français"),
        ("it", "Italiano"), ("nl", "Nederlands"), ("pl", "Polski"),
    ]
    static let idleChoices = [1, 3, 10, 0]

    var idleMinutes: Int {
        get { UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: "idleMinutes"); DispatchQueue.main.async { self.scheduleIdle() } }
    }

    /// PID del motor si está en marcha (seguro de leer desde cualquier hilo).
    var enginePID: pid_t? { lock.withLock { _pid > 0 ? _pid : nil } }

    private let queue = DispatchQueue(label: "silbo.engine", qos: .userInitiated)
    private let lock = NSLock()
    private var _pid: pid_t = 0
    private var lastActivity = Date()
    private var process: Process?
    private var toChild: FileHandle?
    private var fromChild: FileHandle?
    private var idleTimer: DispatchSourceTimer?   // solo en el hilo principal

    // MARK: API

    /// Arranca el motor ya (para que cargue el modelo mientras el usuario habla).
    func warmUp() {
        cancelIdle()
        touch()
        queue.async { _ = self.ensureRunning() }
    }

    /// Transcribe en segundo plano y devuelve el texto en el hilo principal.
    func transcribe(_ pcm: [Float], language: String, completion: @escaping (String?) -> Void) {
        cancelIdle()
        touch()
        queue.async {
            let text = self.request(pcm, language)
            DispatchQueue.main.async {
                self.touch()
                self.scheduleIdle()
                completion(text)
            }
        }
    }

    /// Cierra el motor y libera su memoria.
    func shutdown() {
        queue.async { self.stopProcess() }
    }

    // MARK: Inactividad

    private func touch() { lock.withLock { lastActivity = Date() } }

    private func cancelIdle() {
        idleTimer?.cancel()
        idleTimer = nil
    }

    func scheduleIdle() {
        cancelIdle()
        let minutes = idleMinutes
        guard minutes > 0 else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .seconds(minutes * 60))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.queue.async {
                // Si hubo actividad entretanto, no tocar.
                let idle = self.lock.withLock { Date().timeIntervalSince(self.lastActivity) }
                if idle >= Double(self.idleMinutes * 60) - 1 { self.stopProcess() }
            }
        }
        t.resume()
        idleTimer = t
    }

    // MARK: Proceso (solo en `queue`)

    private func ensureRunning() -> Bool {
        if let p = process, p.isRunning { return true }
        stopProcess()

        let dir = Bundle.main.executableURL?.deletingLastPathComponent()
        let helper = dir?.appendingPathComponent("silbo-engine")
        let model = Bundle.main.url(forResource: "whistle", withExtension: "cact")
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/models/whistle.cact")
        guard let helper, FileManager.default.isExecutableFile(atPath: helper.path),
              FileManager.default.fileExists(atPath: model.path) else { return false }

        let p = Process()
        let inPipe = Pipe(), outPipe = Pipe()
        p.executableURL = helper
        p.arguments = [model.path]
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] dead in
            self?.queue.async {
                guard let self, self.process === dead else { return }
                self.process = nil
                self.toChild = nil
                self.fromChild = nil
                self.lock.withLock { self._pid = 0 }
            }
        }
        do { try p.run() } catch { return false }
        process = p
        toChild = inPipe.fileHandleForWriting
        fromChild = outPipe.fileHandleForReading
        lock.withLock { _pid = p.processIdentifier }
        return true
    }

    private func stopProcess() {
        guard let p = process else { return }
        try? toChild?.close()
        if p.isRunning { p.terminate() }
        process = nil
        toChild = nil
        fromChild = nil
        lock.withLock { _pid = 0 }
    }

    private func request(_ pcm: [Float], _ language: String) -> String? {
        guard ensureRunning(), let w = toChild, let r = fromChild else { return nil }

        let lang = Array(language.utf8)
        var req = Data()
        var langLen = UInt32(lang.count).littleEndian
        var count = UInt32(pcm.count).littleEndian
        withUnsafeBytes(of: &langLen) { req.append(contentsOf: $0) }
        req.append(contentsOf: lang)
        withUnsafeBytes(of: &count) { req.append(contentsOf: $0) }
        pcm.withUnsafeBytes { req.append(contentsOf: $0) }

        do { try w.write(contentsOf: req) } catch { stopProcess(); return nil }
        guard let head = readExact(r, 4) else { stopProcess(); return nil }
        let len = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard len > 0, len < 1 << 20, let body = readExact(r, len) else { return nil }

        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        return (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func readExact(_ h: FileHandle, _ n: Int) -> Data? {
        var data = Data()
        while data.count < n {
            guard let chunk = try? h.read(upToCount: n - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }
}
