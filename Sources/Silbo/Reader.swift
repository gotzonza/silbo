import AppKit
import ApplicationServices
import AVFoundation
import NaturalLanguage

/// Texto seleccionado en la app activa. Primero por Accesibilidad (no toca el portapapeles); si la app
/// no lo expone (Electron, parte de Chrome, terminales…), simulando ⌘C y restaurando el portapapeles.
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
        // Con el atajo aún pulsado el ⌘C llegaría como ⌃⌥⌘C: esperar a que se suelten los modificadores.
        Paster.waitForModifiersReleased(deadline: Date().addingTimeInterval(3)) {
            Paster.postKey(8, flags: .maskCommand)   // C
            // Sin selección muchas apps no copian nada: dar hasta 0,5 s a que cambie el portapapeles.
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

/// Lee texto en voz alta con las voces del sistema, eligiendo la voz por el idioma del propio texto.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    enum Failure: Error { case noVoice(language: String) }

    /// Se llama al terminar o al pararse la lectura en curso (no las anteriores que se interrumpieron).
    var onFinish: () -> Void = {}
    private let synth = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synth.delegate = self
    }

    /// `fallbackLanguage`: código ISO (es, en…) cuando el texto es demasiado corto o ambiguo para detectarlo.
    func speak(_ text: String, fallbackLanguage: String) throws {
        let language = Self.detectLanguage(text) ?? fallbackLanguage
        guard let voice = Self.bestVoice(for: language) else { throw Failure.noVoice(language: language) }
        Log.dictation.info("Leyendo \(text.count, privacy: .public) caracteres en \(language, privacy: .public) con \(voice.name, privacy: .public)")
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

    /// La mejor voz instalada para el idioma: calidad Premium > Mejorada > normal, y a igualdad la de la
    /// región del usuario (es-ES antes que es-MX si el Mac está en España). Sin voces "de broma".
    static func bestVoice(for language: String) -> AVSpeechSynthesisVoice? {
        let base = language.split(separator: "-").first.map(String.init) ?? language
        let region = Locale.current.region?.identifier
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.split(separator: "-").first.map(String.init) == base && !v.voiceTraits.contains(.isNoveltyVoice)
        }
        // Si la región del usuario no tiene voz (francés en un Mac de España), la región principal del idioma
        // (fr-FR, no fr-CA; nl-NL, no nl-BE).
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
