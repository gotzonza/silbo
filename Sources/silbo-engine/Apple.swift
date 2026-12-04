import AVFoundation
import Foundation
import Speech

// Motor de Apple (macOS 26+): SpeechTranscriber y, para los idiomas que no cubre (neerlandés, polaco),
// DictationTranscriber. El modelo lo carga el sistema en su propio proceso, así que aquí apenas se gasta
// memoria. Cada petición es un análisis nuevo, igual que con Whistle.

@available(macOS 26, *)
enum AppleEngine {
    private enum Kind { case speech, dictation }

    /// Locale y transcriptor ya preparados (soportado y con el modelo descargado), por idioma pedido.
    nonisolated(unsafe) private static var ready: [String: (Locale, Kind)] = [:]

    /// Transcribe PCM 16 kHz mono. Bloquea hasta tener el texto; nil si falla.
    static func transcribe(_ pcm: [Float], language: String) -> String? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var text: String?
        Task.detached {
            text = try? await run(pcm, language)
            done.signal()
        }
        done.wait()
        return text
    }

    private static func run(_ pcm: [Float], _ language: String) async throws -> String? {
        guard let (locale, kind) = try await prepare(language) else { return nil }
        let module = makeModule(locale, kind)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let buffer = convert(pcm, to: format) else { return nil }

        let collect = Task { () throws -> String in
            var parts: [String] = []
            if let t = module as? SpeechTranscriber {
                for try await r in t.results where r.isFinal { parts.append(String(r.text.characters)) }
            } else if let t = module as? DictationTranscriber {
                for try await r in t.results where r.isFinal { parts.append(String(r.text.characters)) }
            }
            return parts.joined()
        }
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.start(inputSequence: input)
        feed.yield(AnalyzerInput(buffer: buffer))
        feed.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collect.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeModule(_ locale: Locale, _ kind: Kind) -> any SpeechModule {
        switch kind {
        case .speech: SpeechTranscriber(locale: locale, preset: .transcription)
        case .dictation: DictationTranscriber(locale: locale, preset: .longDictation)
        }
    }

    /// Elige transcriptor y locale (con la región del sistema si encaja: es → es_ES en España) y
    /// descarga el modelo la primera vez.
    private static func prepare(_ language: String) async throws -> (Locale, Kind)? {
        if let r = ready[language] { return r }
        var wanted = [Locale(identifier: language)]
        if let region = Locale.current.region?.identifier {
            wanted.insert(Locale(identifier: "\(language)_\(region)"), at: 0)
        }
        var found: (Locale, Kind)?
        for w in wanted where found == nil {
            if let l = await SpeechTranscriber.supportedLocale(equivalentTo: w) { found = (l, .speech) }
        }
        for w in wanted where found == nil {
            if let l = await DictationTranscriber.supportedLocale(equivalentTo: w) { found = (l, .dictation) }
        }
        guard let found else { return nil }

        if let install = try await AssetInventory.assetInstallationRequest(supporting: [makeModule(found.0, found.1)]) {
            try await install.downloadAndInstall()
        }
        ready[language] = found
        return found
    }

    private static func convert(_ pcm: [Float], to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let src = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let inBuf = AVAudioPCMBuffer(pcmFormat: src, frameCapacity: AVAudioFrameCount(pcm.count))
        else { return nil }
        inBuf.frameLength = AVAudioFrameCount(pcm.count)
        pcm.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: pcm.count) }
        if format == src { return inBuf }

        guard let conv = AVAudioConverter(from: src, to: format) else { return nil }
        let capacity = AVAudioFrameCount(Double(pcm.count) * format.sampleRate / 16000) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        conv.convert(to: out, error: &error) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return inBuf
        }
        return error == nil ? out : nil
    }
}
