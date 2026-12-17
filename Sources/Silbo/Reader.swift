import AppKit
import ApplicationServices
import AVFoundation
import NaturalLanguage

/// Selected text in the active app. First via Accessibility (doesn't touch the clipboard); if the app
/// doesn't expose it (Electron, parts of Chrome, terminals…), by simulating ⌘C and restoring the clipboard.
enum Selection {
    static func read(_ done: @escaping (String?) -> Void) {
        if let text = viaAccessibility(), !text.isEmpty { done(text); return }
        viaCopy(done)
    }

    private static func viaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success
        else { return nil }
        return selected as? String
    }

    private static func viaCopy(_ done: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let previous = Paster.snapshot(pb)
        let before = pb.changeCount
        // With the shortcut still held, ⌘C would arrive as ⌃⌥⌘C: wait for the modifiers to be released.
        Paster.waitForModifiersReleased(deadline: Date().addingTimeInterval(3)) {
            Paster.postKey(8, flags: .maskCommand)   // C
            // With no selection many apps copy nothing: allow up to 0.5 s for the clipboard to change.
            poll(until: Date().addingTimeInterval(0.5)) { pb.changeCount != before } then: { changed in
                guard changed else { done(nil); return }
                let text = pb.string(forType: .string)
                pb.clearContents()
                if !previous.isEmpty { pb.writeObjects(previous) }
                done(text)
            }
        }
    }

    private static func poll(until deadline: Date, _ condition: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        if condition() { then(true); return }
        guard Date() < deadline else { then(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { poll(until: deadline, condition, then: then) }
    }
}

/// Reads text aloud with the system voices, choosing the voice by the text's own language.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    enum Failure: Error { case noVoice(language: String) }

    /// Called when the current reading finishes or is stopped (not for earlier ones that were interrupted).
    var onFinish: () -> Void = {}
    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// `fallbackLanguage`: ISO code (es, en…) used when the text is too short or ambiguous to detect.
    func speak(_ text: String, fallbackLanguage: String) throws {
        let language = Self.detectLanguage(text) ?? fallbackLanguage
        guard let voice = Self.bestVoice(for: language) else { throw Failure.noVoice(language: language) }
        Log.dictation.info("Reading \(text.count, privacy: .public) characters in \(language, privacy: .public) with \(voice.name, privacy: .public)")
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        current = u
        synth.speak(u)
    }

    func stop() {
        current = nil
        synth.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished(u) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finished(u) }

    private func finished(_ u: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard u === self.current else { return }
            self.current = nil
            self.onFinish()
        }
    }

    private static func detectLanguage(_ text: String) -> String? {
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(2000)))
        guard let (lang, confidence) = r.languageHypotheses(withMaximum: 1).first, confidence >= 0.6 else { return nil }
        return lang.rawValue
    }

    /// The best installed voice for the language: Premium > Enhanced > standard quality, and on a tie the one for the
    /// user's region (es-ES before es-MX if the Mac is in Spain). No novelty voices.
    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        let region = Locale.current.region?.identifier
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.split(separator: "-").first.map(String.init) == base && !v.voiceTraits.contains(.isNoveltyVoice)
        }
        // If the user's region has no voice (French on a Mac in Spain), the language's main region
        // (fr-FR, not fr-CA; nl-NL, not nl-BE).
        let main = Locale(identifier: Locale.Language(identifier: base).maximalIdentifier).region?.identifier
        let fallbackVariant = main.map { "\(base)-\($0)" }
        return candidates.max { a, b in
            score(a, region: region, variant: fallbackVariant) < score(b, region: region, variant: fallbackVariant)
        }
    }

    private static func score(_ v: AVSpeechSynthesisVoice, region: String?, variant: String?) -> Int {
        let quality = v.quality.rawValue * 10   // default 1, enhanced 2, premium 3
        let sameRegion = region.map { v.language.hasSuffix("-" + $0) } == true ? 2 : 0
        let defaultVariant = v.language == variant ? 1 : 0
        return quality + sameRegion + defaultVariant
    }
}
