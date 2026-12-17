import AVFoundation
import Foundation
import Speech

// Apple engine (macOS 26+): SpeechTranscriber and, for languages it doesn't cover (Dutch, Polish),
// DictationTranscriber. The system loads the model in its own process, so very little
// memory is used here. Each request is a fresh analysis, same as with Whistle.

@available(macOS 26, *)
enum AppleEngine {
    private enum Kind { case speech, dictation }

    /// Locale and transcriber already prepared (supported and with the model downloaded), per requested language.
    nonisolated(unsafe) private static var ready: [String: (Locale, Kind)] = [:]

    /// Transcribes 16 kHz mono PCM. Blocks until the text is ready; nil on failure.
    static func transcribe(_ pcm: [Float], language: String, vocabulary: [String] = []) -> String? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var text: String?
        Task.detached {
            text = try? await run(pcm, language, vocabulary)
            done.signal()
        }
        done.wait()
        return text
    }

    private static func run(_ pcm: [Float], _ language: String, _ vocabulary: [String]) async throws -> String? {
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
        if !vocabulary.isEmpty {
            // Custom vocabulary: biases recognition towards these words. As of macOS 27 only
            // DictationTranscriber uses it; SpeechTranscriber accepts the context and ignores it.
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try? await analyzer.setContext(context)
        }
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

    /// Picks the transcriber and locale (with the system region if it fits: es → es_ES in Spain) and
    /// downloads the model the first time.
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
