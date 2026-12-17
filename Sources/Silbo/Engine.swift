import Foundation

/// Cliente del proceso auxiliar `silbo-engine` (donde vive Whistle o, en modo `--apple`, el puente con
/// SpeechTranscriber de Apple).
///
/// El motor se arranca al empezar a dictar y se cierra tras `idleMinutes` sin uso: al morir el
/// proceso, macOS recupera toda su memoria. Con `idleMinutes == 0` (Ajustes > mantener el modelo
/// cargado) se queda siempre en marcha.
final class Engine {
    /// Idiomas que entiende Whistle.
    private static let whistleCodes = ["es", "en", "de", "fr", "it", "nl", "pl"]
    /// Idiomas del modelo de Apple: los de SpeechTranscriber más los que solo cubre DictationTranscriber
    /// (el motor elige el transcriptor; ver `AppleEngine.prepare`). Comprobados en macOS 26: todos se
    /// resuelven a un locale con `supportedLocale(equivalentTo:)`.
    private static let appleCodes = [
        "ar", "bn", "ca", "cs", "da", "de", "el", "en", "es", "fi", "fr", "gu", "he", "hi", "hr", "hu", "id",
        "it", "ja", "kn", "ko", "ml", "mr", "ms", "nb", "ne", "nl", "or", "pa", "pl", "pt", "ro", "ru", "sk",
        "sv", "ta", "te", "th", "tr", "uk", "ur", "vi", "yue", "zh",
    ]

    /// Idiomas del motor elegido, con su nombre en el idioma de la interfaz y en orden alfabético.
    static var languages: [(code: String, name: String)] { languages(for: Settings.model) }

    static func languages(for model: Model) -> [(code: String, name: String)] {
        (model == .apple ? appleCodes : whistleCodes)
            .map { (code: $0, name: name(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func name(of code: String) -> String {
        let n = Locale.current.localizedString(forIdentifier: code) ?? code
        return n.prefix(1).capitalized(with: Locale.current) + n.dropFirst()
    }

    /// Motores de transcripción. Apple necesita macOS 26 (SpeechAnalyzer).
    enum Model: String, CaseIterable {
        case whistle, apple

        var name: String {
            switch self {
            case .whistle: "Whistle (Cactus)"
            case .apple: "Apple (SpeechTranscriber)"
            }
        }

        var isAvailable: Bool {
            if self == .apple { if #available(macOS 26, *) { return true } else { return false } }
            return true
        }
    }

    private var idleMinutes: Int { UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3 }

    /// PID del motor si está en marcha (seguro de leer desde cualquier hilo), para medir su memoria.
    var enginePID: pid_t? { lock.withLock { _pid > 0 ? _pid : nil } }

    private let queue = DispatchQueue(label: "silbo.engine", qos: .userInitiated)
    private let lock = NSLock()
    private var _pid: pid_t = 0
    private var lastActivity = Date()
    private var process: Process?
    private var processModel: Model?              // motor con el que se arrancó `process`
    private var toChild: FileHandle?
    private var fromChild: FileHandle?
    private var idleTimer: DispatchSourceTimer?   // solo en el hilo principal
    // Estado del dictado en curso (solo en `queue`): texto de cada tramo en orden (nil si falló) y el
    // audio de los que fallaron, para reintentarlos al cerrar.
    private var parts: [String?] = []
    private var failed: [Int: [Float]] = [:]
    /// Motor fijado al empezar el dictado: cambiarlo en Ajustes a mitad no lo parte entre dos motores.
    private var dictationModel: Model?
    /// Tamaño máximo de cada trozo de la limpieza con IA: el modelo de Apple Intelligence tiene un contexto
    /// de ~4096 tokens (instrucciones + texto + respuesta), así que un dictado largo no cabe de una vez.
    private static let cleanChunkChars = 1500

    // MARK: API

    /// Arranca el motor ya (para que cargue el modelo mientras el usuario habla).
    func warmUp() {
        cancelIdle()
        touch()
        queue.async { _ = self.ensureRunning() }
    }

    /// Empieza un dictado: fija el motor elegido ahora y lo arranca.
    func beginDictation() {
        cancelIdle()
        touch()
        queue.async {
            self.dictationModel = Settings.model
            _ = self.ensureRunning()
        }
    }

    // MARK: Por tramos (transcribir mientras se habla)

    /// Transcribe en segundo plano un tramo ya cerrado (cortado en una pausa) del dictado en curso.
    func feed(_ segment: [Float], language: String) {
        touch()
        queue.async { self.transcribePart(segment, language) }
    }

    /// Cierra el dictado: transcribe lo que falta, reintenta los tramos que fallaron y los une en orden.
    /// `all` (la grabación entera, solo si es corta) sirve de último recurso. Devuelve el texto en el hilo
    /// principal.
    func finish(rest: [Float], all: [Float]?, count: Int, language: String, completion: @escaping (String?) -> Void) {
        cancelIdle()
        touch()
        queue.async {
            if rest.count >= 16000 * 3 / 10 { self.transcribePart(rest, language) }
            for (i, pcm) in self.failed.sorted(by: { $0.key < $1.key }) {
                Log.engine.notice("Reintentando el tramo \(i + 1, privacy: .public) al cerrar")
                self.parts[i] = self.request(pcm, language)
            }
            let missing = self.parts.indices.filter { self.parts[$0] == nil }
            var text: String?
            // El motor no acepta más de 130 s seguidos.
            if !missing.isEmpty, let all, all.count <= Recorder.keepAllSeconds * 16000 {
                Log.engine.error("Tramos sin transcribir: \(missing.map { $0 + 1 }, privacy: .public); transcribiendo todo de golpe")
                text = self.request(all, language)
            }
            if text == nil {
                if !missing.isEmpty {
                    Log.engine.fault("Se pierden los tramos \(missing.map { $0 + 1 }, privacy: .public) de \(self.parts.count, privacy: .public)")
                }
                text = self.parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            }
            Log.engine.info("Dictado cerrado: \(seconds(count), privacy: .public), \(self.parts.count, privacy: .public) tramos, \(text?.count ?? 0, privacy: .public) caracteres")
            self.parts = []
            self.failed = [:]
            if let raw = text, !raw.isEmpty { text = self.clean(raw, language: language) }
            self.dictationModel = nil
            DispatchQueue.main.async {
                self.touch()
                self.scheduleIdle()
                completion(text)
            }
        }
    }

    /// Transcribe un tramo y lo añade en su sitio; si falla, reintenta una vez (con el motor rearrancado
    /// si había muerto) y, si vuelve a fallar, lo guarda para otro intento al cerrar. Solo en `queue`.
    private func transcribePart(_ pcm: [Float], _ language: String) {
        let index = parts.count
        let started = Date()
        var text = request(pcm, language)
        if text == nil {
            Log.engine.error("Tramo \(index + 1, privacy: .public) (\(seconds(pcm.count), privacy: .public)) falló; reintentando")
            text = request(pcm, language)
        }
        parts.append(text)
        if let text {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            Log.engine.info("Tramo \(index + 1, privacy: .public): \(seconds(pcm.count), privacy: .public) → \(text.count, privacy: .public) caracteres en \(ms, privacy: .public) ms")
            if text.isEmpty { Log.engine.notice("Tramo \(index + 1, privacy: .public) sin texto (¿silencio?)") }
        } else {
            Log.engine.error("Tramo \(index + 1, privacy: .public) falló dos veces; se reintentará al cerrar")
            failed[index] = pcm
        }
    }

    // MARK: Archivos

    /// Transcribe un tramo de un archivo y espera al texto (reintenta una vez). Bloquea: nunca desde el hilo
    /// principal. Antes, `beginDictation()` para fijar el motor; al acabar el archivo, `endFile()`.
    func transcribeNow(_ pcm: [Float], language: String) -> String? {
        touch()
        return queue.sync {
            if let text = request(pcm, language) { return text }
            Log.engine.error("Tramo de archivo (\(seconds(pcm.count), privacy: .public)) falló; reintentando")
            return request(pcm, language)
        }
    }

    /// Termina la transcripción de un archivo: suelta el motor fijado y vuelve a contar la inactividad.
    func endFile() {
        queue.async { self.dictationModel = nil }
        DispatchQueue.main.async {
            self.touch()
            self.scheduleIdle()
        }
    }

    /// Descarta el dictado en curso (Esc).
    func cancelStream() {
        queue.async {
            self.parts = []
            self.failed = [:]
            self.dictationModel = nil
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
        let wanted = dictationModel ?? Settings.model
        if let p = process, p.isRunning, processModel == wanted { return true }
        stopProcess()

        let dir = Bundle.main.executableURL?.deletingLastPathComponent()
        guard let helper = dir?.appendingPathComponent("silbo-engine"),
              FileManager.default.isExecutableFile(atPath: helper.path) else {
            Log.engine.fault("No se encuentra silbo-engine junto al ejecutable"); return false
        }
        let arguments: [String]
        switch wanted {
        case .apple:
            arguments = ["--apple"]
        case .whistle:
            let model = Bundle.main.url(forResource: "whistle", withExtension: "cact")
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/models/whistle.cact")
            guard FileManager.default.fileExists(atPath: model.path) else {
                Log.engine.fault("No se encuentra el modelo en \(model.path, privacy: .public)"); return false
            }
            arguments = [model.path]
        }

        let p = Process()
        let inPipe = Pipe(), outPipe = Pipe()
        p.executableURL = helper
        p.arguments = arguments
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] dead in
            self?.queue.async {
                guard let self, self.process === dead else { return }
                Log.engine.error("El motor terminó inesperadamente (estado \(dead.terminationStatus, privacy: .public), motivo \(dead.terminationReason.rawValue, privacy: .public))")
                self.process = nil
                self.processModel = nil
                self.toChild = nil
                self.fromChild = nil
                self.lock.withLock { self._pid = 0 }
            }
        }
        do { try p.run() } catch {
            Log.engine.fault("No se pudo arrancar el motor: \(error.localizedDescription, privacy: .public)"); return false
        }
        Log.engine.info("Motor arrancado (\(wanted.rawValue, privacy: .public), pid \(p.processIdentifier, privacy: .public))")
        process = p
        processModel = wanted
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
        processModel = nil
        toChild = nil
        fromChild = nil
        lock.withLock { _pid = 0 }
    }

    /// Aplica la limpieza elegida. Si la de IA no está disponible o falla, la básica.
    private func clean(_ raw: String, language: String) -> String {
        guard Settings.cleanup != .off else { return raw }
        // Puntos puestos en las pausas para pensar ("mira las. Los tamaños"): se quitan antes de limpiar
        // para que la IA reciba la frase entera.
        let text = TextCleanup.mergeBrokenSentences(raw, language: language)
        switch Settings.cleanup {
        case .off: return text
        case .basic: return TextCleanup.basic(text)
        case .ai:
            // Por trozos (cortados entre frases) para no pasarse del contexto del modelo; un trozo que falle
            // se queda con la limpieza básica.
            let chunks = TextCleanup.chunks(text, maxChars: Self.cleanChunkChars)
            var fellBack = 0
            let cleaned = chunks.map { chunk -> String in
                if let c = cleanRequest(chunk) { return c }
                fellBack += 1
                return TextCleanup.basic(chunk)
            }
            if fellBack > 0 {
                Log.engine.notice("Limpieza con IA no disponible en \(fellBack, privacy: .public) de \(chunks.count, privacy: .public) trozos; se usó la básica")
            }
            return cleaned.joined(separator: " ")
        }
    }

    private func cleanRequest(_ text: String) -> String? {
        guard ensureRunning(), let w = toChild, let r = fromChild else { return nil }
        let tag = Array("clean".utf8), body = Array(text.utf8)
        var req = Data()
        var tagLen = UInt32(tag.count).littleEndian, count = UInt32(body.count).littleEndian
        withUnsafeBytes(of: &tagLen) { req.append(contentsOf: $0) }
        req.append(contentsOf: tag)
        withUnsafeBytes(of: &count) { req.append(contentsOf: $0) }
        req.append(contentsOf: body)
        do { try w.write(contentsOf: req) } catch { stopProcess(); return nil }
        return readReply(r)
    }

    private func request(_ pcm: [Float], _ language: String) -> String? {
        guard ensureRunning(), let w = toChild, let r = fromChild else { return nil }
        do { try w.write(contentsOf: Self.audioMessage(pcm, language)) } catch {
            Log.engine.error("No se pudo enviar audio al motor: \(error.localizedDescription, privacy: .public)"); stopProcess(); return nil
        }
        return readReply(r)
    }

    /// Petición en el formato que espera `silbo-engine`.
    private static func audioMessage(_ pcm: [Float], _ language: String) -> Data {
        let lang = Array(language.utf8)
        var req = Data()
        var langLen = UInt32(lang.count).littleEndian
        var count = UInt32(pcm.count).littleEndian
        withUnsafeBytes(of: &langLen) { req.append(contentsOf: $0) }
        req.append(contentsOf: lang)
        withUnsafeBytes(of: &count) { req.append(contentsOf: $0) }
        pcm.withUnsafeBytes { req.append(contentsOf: $0) }
        return req
    }

    private func readReply(_ r: FileHandle) -> String? {
        guard let head = readExact(r, 4) else {
            Log.engine.error("El motor no respondió (pipe cerrado)"); stopProcess(); return nil
        }
        let len = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard len > 0 else { Log.engine.error("El motor no pudo transcribir el tramo"); return nil }
        guard len < 1 << 20, let body = readExact(r, len) else {
            // Sin leer la respuesta entera el canal queda desincronizado: mejor rearrancar el motor.
            Log.engine.error("Respuesta del motor inválida (\(len, privacy: .public) bytes)"); stopProcess(); return nil
        }
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            Log.engine.error("Respuesta del motor no es JSON"); return nil
        }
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
