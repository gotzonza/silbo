import CTinyASR
import Foundation
import SilboCore

/// TinyASR (https://github.com/dkaraush/tinyasr): one model file per group of languages, loaded whole.
/// It has no use for the custom vocabulary: with the weight needed to recover a name, a list of a dozen
/// words already leaks into sentences that don't contain them.
final class TinyASREngine {
    private let models: OpaquePointer
    /// Silence added around the audio: its voice detector misses the first word when the speech starts right
    /// at the first sample.
    private static let margin = [Float](repeating: 0, count: 16000 * 3 / 10)

    init?(model: String, vad: String) {
        guard let m = tinyasr_load_file(model, vad, nil, 0) else { return nil }
        tinyasr_set_threads(m, 2)
        models = m
    }

    /// Transcribes 16 kHz mono PCM; nil on failure (for example, a language the model doesn't have).
    func transcribe(_ pcm: [Float], language: String) -> String? {
        guard let file = tinyasr_file_new(models, TinyASR.modelCode(language), 0, nil, 0) else { return nil }
        defer { tinyasr_file_free(file) }
        for part in [Self.margin, pcm, Self.margin] { tinyasr_file_push(file, part, part.count) }
        tinyasr_file_finish(file)
        var pieces: [String] = []
        while let json = tinyasr_file_next(file) {
            guard let text = TinyASR.text(fromWords: Data(bytes: json, count: strlen(json))) else { return nil }
            if !text.isEmpty { pieces.append(text) }
        }
        return pieces.joined(separator: " ")
    }
}
