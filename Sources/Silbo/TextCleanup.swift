import Foundation

/// Limpieza del texto dictado antes de pegarlo.
enum TextCleanup: String, CaseIterable {
    case off, basic, ai

    var name: String {
        switch self {
        case .off: L("Off")
        case .basic: L("Basic")
        case .ai: L("With AI")
        }
    }

    /// La limpieza con IA usa Foundation Models (Apple Intelligence, macOS 26+).
    var isAvailable: Bool {
        if self == .ai { if #available(macOS 26, *) { return true } else { return false } }
        return true
    }

    /// Muletillas que se quitan en la limpieza básica (palabras sueltas, sin ambigüedad).
    private static let fillers = [
        "eh+", "ehm+", "em+", "erm+", "mm+", "hm+", "um+", "uh+", "uhm+", "ah+", "euh+", "äh+", "ähm+",
    ]

    /// Limpieza básica por reglas, sin modelo: muletillas, palabras repetidas seguidas, espacios y
    /// puntuación sueltos, y mayúscula inicial.
    static func basic(_ text: String) -> String {
        var s = text
        let filler = "(?i)(?<![\\p{L}\\p{N}])(?:\(fillers.joined(separator: "|")))(?![\\p{L}\\p{N}])[,.…]*"
        s = s.replacingOccurrences(of: filler, with: "", options: .regularExpression)
        // "con con" → "con" (también "con, con")
        s = s.replacingOccurrences(of: "(?i)(?<![\\p{L}\\p{N}])([\\p{L}\\p{N}]+)(?:[,]?\\s+\\1)+(?![\\p{L}\\p{N}])",
                                   with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+([,.;:!?…])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "([¿¡])\\s+", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: ",(\\s*[,.;:!?])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
        return capitalizeSentences(s)
    }

    /// Palabras que nunca cierran una frase (artículos, preposiciones, conjunciones, posesivos…), por
    /// idioma. Solo las inequívocas: nada que pueda ir al final ("eso.", "that.", "das.", "son.").
    private static let neverLast: [String: Set<String>] = [
        "es": ["el", "la", "los", "las", "un", "una", "unos", "unas", "de", "del", "a", "al", "por", "para",
               "con", "sin", "en", "entre", "sobre", "hasta", "desde", "hacia", "que", "y", "e", "o", "u",
               "ni", "pero", "porque", "como", "cuando", "donde", "mi", "mis", "tu", "tus", "su", "sus",
               "nuestro", "nuestra", "nuestros", "nuestras", "este", "esta", "estos", "estas", "ese",
               "esa", "esos", "esas", "muy", "se", "le", "les", "me", "te", "nos", "lo", "si"],
        "en": ["the", "a", "an", "of", "to", "for", "with", "from", "by", "at", "and", "or", "but",
               "because", "if", "my", "your", "his", "their", "our", "very", "than", "into"],
        "fr": ["le", "la", "les", "un", "une", "des", "du", "de", "au", "aux", "et", "ou", "mais", "que",
               "qui", "pour", "avec", "sans", "dans", "sur", "mon", "ma", "mes", "ton", "ta", "tes",
               "son", "sa", "ses", "cette", "ces", "très", "parce"],
        "it": ["il", "lo", "la", "gli", "le", "un", "una", "uno", "di", "del", "della", "dei", "degli",
               "al", "alla", "e", "o", "ma", "che", "per", "con", "senza", "su", "nel", "nella", "mio",
               "mia", "molto", "perché"],
        "de": ["der", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder",
               "aber", "dass", "weil", "mit", "für", "von", "zu", "zum", "zur", "im", "sehr"],
        "nl": ["de", "het", "een", "en", "of", "maar", "omdat", "met", "voor", "van", "naar", "zeer"],
        "pl": ["i", "lub", "ale", "że", "bo", "w", "we", "z", "ze", "na", "do", "od", "dla", "przez"],
    ]

    /// Une las frases que el reconocedor cortó con un punto porque el hablante se paró a pensar:
    /// "mira las. Los tamaños" → "mira las los tamaños". Solo cuando lo que va antes del punto es una
    /// palabra que no puede cerrar una frase.
    static func mergeBrokenSentences(_ text: String, language: String) -> String {
        guard let words = neverLast[language] else { return text }
        let pattern = "(?<![\\p{L}\\p{N}])([\\p{L}]+)\\.\\s+([\\p{Lu}])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var s = text
        // De atrás adelante para que los rangos sigan siendo válidos al reemplazar.
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let wordRange = Range(m.range(at: 1), in: s), let nextRange = Range(m.range(at: 2), in: s),
                  words.contains(s[wordRange].lowercased()) else { continue }
            let next = String(s[nextRange])
            // "I" en inglés va siempre en mayúscula.
            let lowered = language == "en" && s[nextRange.lowerBound...].hasPrefix("I ") ? next : next.lowercased()
            s.replaceSubrange(wordRange.upperBound..<nextRange.upperBound, with: " " + lowered)
        }
        return s
    }

    /// Parte el texto en trozos de como mucho `maxChars`, cortando tras un final de frase (. ! ? …) o, si
    /// una frase sola no cabe, entre palabras.
    static func chunks(_ text: String, maxChars: Int) -> [String] {
        guard text.count > maxChars else { return [text] }
        var sentences: [String] = []
        var current = ""
        for ch in text {
            current.append(ch)
            if ".!?…".contains(ch) { sentences.append(current); current = "" }
        }
        if !current.isEmpty { sentences.append(current) }

        var out: [String] = []
        var chunk = ""
        func add(_ piece: String) {
            if !chunk.isEmpty, chunk.count + piece.count > maxChars { out.append(chunk); chunk = "" }
            chunk += piece
        }
        for sentence in sentences {
            if sentence.count <= maxChars { add(sentence); continue }
            for word in sentence.split(separator: " ", omittingEmptySubsequences: false) { add(word + " ") }
        }
        if !chunk.isEmpty { out.append(chunk) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Mayúscula al principio y tras . ! ? … (y tras ¿ ¡ que abren frase).
    private static func capitalizeSentences(_ s: String) -> String {
        var out = ""
        var start = true
        for ch in s {
            if start, ch.isLetter {
                out += ch.uppercased()
                start = false
                continue
            }
            out.append(ch)
            if ".!?…".contains(ch) { start = true }
            else if !ch.isWhitespace, !"¿¡\"«(".contains(ch) { start = false }
        }
        return out
    }
}
