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
