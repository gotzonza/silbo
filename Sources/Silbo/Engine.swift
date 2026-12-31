import SilboCore
import Foundation

/// Client for the `silbo-engine` helper process (where Whistle or TinyASR live or, in `--apple` mode, the
/// bridge to Apple's SpeechTranscriber).
///
/// The engine starts when dictation begins and shuts down after `idleMinutes` of inactivity: when the
/// process dies, macOS reclaims all its memory. With `idleMinutes == 0` (Settings > keep the model
/// loaded) it stays running forever.
final class Engine {
    /// Languages Whistle understands.
    private static let whistleCodes = ["es", "en", "de", "fr", "it", "nl", "pl"]
    /// Languages of Apple's model: those of SpeechTranscriber plus those only DictationTranscriber covers
    /// (the engine picks the transcriber; see `AppleEngine.prepare`). Verified on macOS 26: all of them
    /// resolve to a locale with `supportedLocale(equivalentTo:)`.
    private static let appleCodes = [
        "ar", "bn", "ca", "cs", "da", "de", "el", "en", "es", "fi", "fr", "gu", "he", "hi", "hr", "hu", "id",
        "it", "ja", "kn", "ko", "ml", "mr", "ms", "nb", "ne", "nl", "or", "pa", "pl", "pt", "ro", "ru", "sk",
        "sv", "ta", "te", "th", "tr", "uk", "ur", "vi", "yue", "zh",
    ]

    /// Languages of the chosen engine, named in the interface language and sorted alphabetically.
    static var languages: [(code: String, name: String)] { languages(for: Settings.model) }

    static func languages(for model: Model) -> [(code: String, name: String)] {
        codes(for: model)
            .map { (code: $0, name: name(of: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func codes(for model: Model) -> [String] {
        switch model {
        case .apple: appleCodes
        case .whistle: whistleCodes
        case .tinyasr: TinyASR.languages
        }
    }

    static func name(of code: String) -> String {
        let n = Locale.current.localizedString(forIdentifier: code) ?? code
        return n.prefix(1).capitalized(with: Locale.current) + n.dropFirst()
    }

    /// Transcription engines. Apple requires macOS 26 (SpeechAnalyzer).
    enum Model: String, CaseIterable {
        case whistle, tinyasr, apple

        var name: String {
            switch self {
            case .whistle: "Whistle (Cactus)"
            case .tinyasr: "TinyASR (Telegram)"
            case .apple: "Apple (SpeechTranscriber)"
            }
        }

        var isAvailable: Bool {
            if self == .apple { if #available(macOS 26, *) { return true } else { return false } }
            return true
        }
    }

    private var idleMinutes: Int { UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3 }

    /// Engine PID if running (safe to read from any thread), used to measure its memory.
    var enginePID: pid_t? { lock.withLock { _pid > 0 ? _pid : nil } }

    private let queue = DispatchQueue(label: "silbo.engine", qos: .userInitiated)
    private let lock = NSLock()
    private var _pid: pid_t = 0
    private var lastActivity = Date()
    private var process: Process?
    private var processModel: Model?              // engine `process` was started with
    private var processPack: TinyASR.Pack?       // TinyASR: languages `process` was started with
    private var processVocabulary: [String] = []  // custom vocabulary `process` was started with
    private var toChild: FileHandle?
    private var fromChild: FileHandle?
    private var idleTimer: DispatchSourceTimer?   // main thread only
    // State of the dictation in progress (`queue` only): text of each segment in order (nil if it failed) and the
    // audio of the ones that failed, to retry them on close.
    private var parts: [String?] = []
    private var failed: [Int: Audio] = [:]
    /// Engine pinned when dictation starts: changing it in Settings midway doesn't split it across two engines.
    private var dictationModel: Model?
    /// Same for the custom vocabulary: editing it mid-dictation doesn't restart the engine.
    private var dictationVocabulary: [String]?
    /// Maximum size of each chunk for AI cleanup: the Apple Intelligence model has a context
    /// of ~4096 tokens (instructions + text + response), so a long dictation doesn't fit at once.
    private static let cleanChunkChars = 1500

    // MARK: API

    /// Starts the engine now (so it loads the model while the user speaks).
    func warmUp() {
        cancelIdle()
        touch()
        queue.async { _ = self.ensureRunning() }
    }

    /// Begins a dictation: pins the currently chosen engine and starts it.
    func beginDictation() {
        cancelIdle()
        touch()
        queue.async {
            self.dictationModel = Settings.model
            self.dictationVocabulary = Settings.vocabulary
            _ = self.ensureRunning()
        }
    }

    // MARK: By segment (transcribe while speaking)

    /// Transcribes in the background a segment already closed (cut at a pause) of the dictation in progress.
    func feed(_ segment: Audio, language: String) {
        touch()
        queue.async { self.transcribePart(segment, language) }
    }

    /// Closes the dictation: transcribes what's left, retries the segments that failed and joins them in order.
    /// `all` (the whole recording, only if short) is the last resort. Returns the text on the main
    /// thread.
    func finish(rest: Audio, all: Audio?, count: Int, language: String, completion: @escaping (String?) -> Void) {
        cancelIdle()
        touch()
        queue.async {
            if rest.count >= 16000 * 3 / 10 { self.transcribePart(rest, language) }
            for (i, pcm) in self.failed.sorted(by: { $0.key < $1.key }) {
                Log.engine.notice("Retrying segment \(i + 1, privacy: .public) on close")
                self.parts[i] = self.request(pcm, language)
            }
            let missing = self.parts.indices.filter { self.parts[$0] == nil }
            var text: String?
            // The engine doesn't accept more than 130 s in a row.
            if !missing.isEmpty, let all, all.count <= Recorder.keepAllSeconds * 16000 {
                Log.engine.error("Untranscribed segments: \(missing.map { $0 + 1 }, privacy: .public); transcribing everything at once")
                text = self.request(all, language)
            }
            if text == nil {
                if !missing.isEmpty {
                    Log.engine.fault("Losing segments \(missing.map { $0 + 1 }, privacy: .public) of \(self.parts.count, privacy: .public)")
                }
                text = self.parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            }
            Log.engine.info("Dictation closed: \(seconds(count), privacy: .public), \(self.parts.count, privacy: .public) segments, \(text?.count ?? 0, privacy: .public) characters")
            self.parts = []
            self.failed = [:]
            if let raw = text, !raw.isEmpty {
                text = Replacement.apply(Settings.replacements, to: self.clean(raw, language: language))
            }
            self.dictationModel = nil
            self.dictationVocabulary = nil
            DispatchQueue.main.async {
                self.touch()
                self.scheduleIdle()
                completion(text)
            }
        }
    }

    /// Transcribes a segment and slots it into place; on failure, retries once (with the engine restarted
    /// if it had died) and, if it fails again, keeps it for another attempt on close. `queue` only.
    private func transcribePart(_ pcm: Audio, _ language: String) {
        let index = parts.count
        let started = Date()
        var text = request(pcm, language)
        if text == nil {
            Log.engine.error("Segment \(index + 1, privacy: .public) (\(seconds(pcm.count), privacy: .public)) failed; retrying")
            text = request(pcm, language)
        }
        parts.append(text)
        if let text {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            Log.engine.info("Segment \(index + 1, privacy: .public): \(seconds(pcm.count), privacy: .public) → \(text.count, privacy: .public) characters in \(ms, privacy: .public) ms")
            if text.isEmpty { Log.engine.notice("Segment \(index + 1, privacy: .public) has no text (silence?)") }
        } else {
            Log.engine.error("Segment \(index + 1, privacy: .public) failed twice; will retry on close")
            failed[index] = pcm
        }
    }

    // MARK: Files

    /// Transcribes a segment of a file and waits for the text (retries once). Blocking: never call from the main
    /// thread. Call `beginDictation()` first to pin the engine; when the file is done, `endFile()`.
    func transcribeNow(_ pcm: Audio, language: String) -> String? {
        touch()
        return queue.sync {
            if let text = request(pcm, language) { return text }
            Log.engine.error("File segment (\(seconds(pcm.count), privacy: .public)) failed; retrying")
            return request(pcm, language)
        }
    }

    /// Ends a file transcription: releases the pinned engine and resumes counting inactivity.
    func endFile() {
        queue.async {
            self.dictationModel = nil
            self.dictationVocabulary = nil
        }
        DispatchQueue.main.async {
            self.touch()
            self.scheduleIdle()
        }
    }

    /// Discards the dictation in progress (Esc).
    func cancelStream() {
        queue.async {
            self.parts = []
            self.failed = [:]
            self.dictationModel = nil
            self.dictationVocabulary = nil
        }
    }

    /// Shuts down the engine and frees its memory.
    func shutdown() {
        queue.async { self.stopProcess() }
    }

    // MARK: Inactivity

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
                // If there was activity in the meantime, leave it alone.
                let idle = self.lock.withLock { Date().timeIntervalSince(self.lastActivity) }
                if idle >= Double(self.idleMinutes * 60) - 1 { self.stopProcess() }
            }
        }
        t.resume()
        idleTimer = t
    }

    // MARK: Process (`queue` only)

    /// `language`: the one about to be transcribed. TinyASR has a model per group of languages, so another
    /// language may need the engine restarted; without one, whatever is running is fine.
    private func ensureRunning(_ language: String? = nil) -> Bool {
        let wanted = dictationModel ?? Settings.model
        var pack: TinyASR.Pack?
        if wanted == .tinyasr {
            pack = language.map { TinyASR.pack(for: $0) } ?? processPack ?? TinyASR.pack(for: Settings.language)
        }
        let vocabulary = dictationVocabulary ?? Settings.vocabulary
        if let p = process, p.isRunning, processModel == wanted, processPack == pack, processVocabulary == vocabulary { return true }
        stopProcess()

        let dir = Bundle.main.executableURL?.deletingLastPathComponent()
        guard let helper = dir?.appendingPathComponent("silbo-engine"),
              FileManager.default.isExecutableFile(atPath: helper.path) else {
            Log.engine.fault("silbo-engine not found next to the executable"); return false
        }
        var arguments: [String]
        switch wanted {
        case .apple:
            arguments = ["--apple"]
        case .whistle:
            let model = Bundle.main.url(forResource: "whistle", withExtension: "cact")
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath + "/models/whistle.cact")
            guard FileManager.default.fileExists(atPath: model.path) else {
                Log.engine.fault("Model not found at \(model.path, privacy: .public)"); return false
            }
            arguments = [model.path]
        case .tinyasr:
            guard let pack else { Log.engine.fault("TinyASR doesn't have this language"); return false }
            let files = [pack.file, TinyASR.vad].map { TinyASRStore.url($0).path }
            guard files.allSatisfy(FileManager.default.fileExists) else {
                Log.engine.error("TinyASR model \(pack.file.name, privacy: .public) not downloaded"); return false
            }
            arguments = ["--tinyasr"] + files
        }
        // Words to favour, one per line (TinyASR ignores them).
        if !vocabulary.isEmpty { arguments += ["--vocabulary", vocabulary.joined(separator: "\n")] }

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
                Log.engine.error("Engine terminated unexpectedly (status \(dead.terminationStatus, privacy: .public), reason \(dead.terminationReason.rawValue, privacy: .public))")
                self.process = nil
                self.processModel = nil
                self.toChild = nil
                self.fromChild = nil
                self.lock.withLock { self._pid = 0 }
            }
        }
        do { try p.run() } catch {
            Log.engine.fault("Could not start the engine: \(error.localizedDescription, privacy: .public)"); return false
        }
        Log.engine.info("Engine started (\(wanted.rawValue, privacy: .public), pid \(p.processIdentifier, privacy: .public))")
        process = p
        processModel = wanted
        processPack = pack
        processVocabulary = vocabulary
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
        processPack = nil
        toChild = nil
        fromChild = nil
        lock.withLock { _pid = 0 }
    }

    /// Applies the chosen cleanup. If the AI one is unavailable or fails, falls back to the basic one.
    private func clean(_ raw: String, language: String) -> String {
        // Periods inserted at thinking pauses ("look at the. The sizes"): a recognizer error, not style,
        // so removed even with cleanup off; before cleaning, so the AI receives the whole sentence.
        let text = TextCleanup.mergeBrokenSentences(raw, language: language)
        guard Settings.cleanup != .off else { return text }
        switch Settings.cleanup {
        case .off: return text
        case .basic: return TextCleanup.basic(text)
        case .ai:
            // In chunks (cut between sentences) to stay within the model's context; a chunk that fails
            // keeps the basic cleanup.
            let chunks = TextCleanup.chunks(text, maxChars: Self.cleanChunkChars)
            var fellBack = 0
            let cleaned = chunks.map { chunk -> String in
                if let c = cleanRequest(chunk) { return c }
                fellBack += 1
                return TextCleanup.basic(chunk)
            }
            if fellBack > 0 {
                Log.engine.notice("AI cleanup unavailable for \(fellBack, privacy: .public) of \(chunks.count, privacy: .public) chunks; used the basic one")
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

    private func request(_ pcm: Audio, _ language: String) -> String? {
        guard ensureRunning(language), let w = toChild, let r = fromChild else { return nil }
        do {
            try w.write(contentsOf: Self.audioHeader(pcm.count, language))
            // Straight from the audio's own pages, without copying it into a message.
            try pcm.withUnsafeBufferPointer { samples in
                guard let base = samples.baseAddress else { return }
                try w.write(contentsOf: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base),
                                             count: samples.count * MemoryLayout<Float>.stride, deallocator: .none))
            }
        } catch {
            Log.engine.error("Could not send audio to the engine: \(error.localizedDescription, privacy: .public)"); stopProcess(); return nil
        }
        return readReply(r)
    }

    /// Start of a request in the format `silbo-engine` expects; the samples follow.
    private static func audioHeader(_ samples: Int, _ language: String) -> Data {
        let lang = Array(language.utf8)
        var req = Data()
        var langLen = UInt32(lang.count).littleEndian
        var count = UInt32(samples).littleEndian
        withUnsafeBytes(of: &langLen) { req.append(contentsOf: $0) }
        req.append(contentsOf: lang)
        withUnsafeBytes(of: &count) { req.append(contentsOf: $0) }
        return req
    }

    private func readReply(_ r: FileHandle) -> String? {
        guard let head = readExact(r, 4) else {
            Log.engine.error("Engine did not respond (pipe closed)"); stopProcess(); return nil
        }
        let len = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
        guard len > 0 else { Log.engine.error("Engine could not transcribe the segment"); return nil }
        guard len < 1 << 20, let body = readExact(r, len) else {
            // Without reading the whole response the channel gets out of sync: better to restart the engine.
            Log.engine.error("Invalid engine response (\(len, privacy: .public) bytes)"); stopProcess(); return nil
        }
        guard let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            Log.engine.error("Engine response is not JSON"); return nil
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
