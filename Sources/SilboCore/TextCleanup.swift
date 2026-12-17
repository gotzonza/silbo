import Foundation

/// Rule-based cleanup of dictated text before pasting it (the AI cleanup runs in silbo-engine).
public enum TextCleanup {
    /// Filler words removed by the basic cleanup (standalone, unambiguous words).
    private static let fillers = [
        "eh+", "ehm+", "em+", "erm+", "mm+", "hm+", "um+", "uh+", "uhm+", "ah+", "euh+", "äh+", "ähm+",
    ]

    /// Basic rule-based cleanup, no model: filler words, consecutive repeated words, stray spaces and
    /// punctuation, and initial capital.
    public static func basic(_ text: String) -> String {
        var s = text
        let filler = "(?i)(?<![\\p{L}\\p{N}])(?:\(fillers.joined(separator: "|")))(?![\\p{L}\\p{N}])[,.…]*"
        s = s.replacingOccurrences(of: filler, with: "", options: .regularExpression)
        // "con con" → "con" (also "con, con")
        s = s.replacingOccurrences(of: "(?i)(?<![\\p{L}\\p{N}])([\\p{L}\\p{N}]+)(?:[,]?\\s+\\1)+(?![\\p{L}\\p{N}])",
                                   with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+([,.;:!?…])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "([¿¡])\\s+", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: ",(\\s*[,.;:!?])", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
        return capitalizeSentences(s)
    }

    /// Words that never end a sentence (articles, prepositions, conjunctions, possessives…), per
    /// language. Only the unambiguous ones: nothing that can go at the end ("eso.", "that.", "das.", "son.").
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

    /// Joins sentences the recognizer cut with a period because the speaker paused to think:
    /// "mira las. Los tamaños" → "mira las los tamaños". Only when what comes before the period is a
    /// word that cannot end a sentence.
    public static func mergeBrokenSentences(_ text: String, language: String) -> String {
        guard let words = neverLast[language] else { return text }
        let pattern = "(?<![\\p{L}\\p{N}])([\\p{L}]+)\\.\\s+([\\p{Lu}])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var s = text
        // Back to front so ranges stay valid when replacing.
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let wordRange = Range(m.range(at: 1), in: s), let nextRange = Range(m.range(at: 2), in: s),
                  words.contains(s[wordRange].lowercased()) else { continue }
            let next = String(s[nextRange])
            // "I" in English is always capitalized.
            let lowered = language == "en" && s[nextRange.lowerBound...].hasPrefix("I ") ? next : next.lowercased()
            s.replaceSubrange(wordRange.upperBound..<nextRange.upperBound, with: " " + lowered)
        }
        return s
    }

    /// Splits the text into chunks of at most `maxChars`, cutting after a sentence end (. ! ? …) or, if
    /// a single sentence doesn't fit, between words.
    public static func chunks(_ text: String, maxChars: Int) -> [String] {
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

    /// Capital at the start and after . ! ? … (and after ¿ ¡ that open a sentence).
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
