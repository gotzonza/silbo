import Foundation

/// Custom vocabulary: names and jargon the speech model should favour ("Siobhan", "Kubernetes", "SwiftUI").
/// Written by the user one entry per line; blank lines and lines starting with `#` are ignored.
public enum Vocabulary {
    /// Upper bound on entries sent to the engine: biasing works best with a short, focused list.
    public static let maxEntries = 100

    /// Entries in order, trimmed, without duplicates (case-insensitive) and capped at `maxEntries`.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let entry = line.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty, !entry.hasPrefix("#"), seen.insert(entry.lowercased()).inserted else { continue }
            out.append(entry)
            if out.count == maxEntries { break }
        }
        return out
    }
}

/// A "say this → write that" rule applied to the final text: fixes words the model keeps getting wrong
/// ("silvo" → "Silbo") or expands shortcuts ("my email" → "me@example.com").
public struct Replacement: Equatable, Sendable {
    public let from: String
    public let to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }

    /// Separators accepted between both sides, in order of preference.
    static let separators = ["→", "->", "=>", "="]

    /// One rule per line: `from -> to` (also `→`, `=>` or `=`). Blank lines, `#` comments and lines
    /// without a separator or with an empty left side are ignored; the right side may be empty (deletes it).
    public static func parse(_ text: String) -> [Replacement] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty, !l.hasPrefix("#") else { return nil }
            for sep in separators {
                guard let r = l.range(of: sep) else { continue }
                let from = l[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let to = l[r.upperBound...].trimmingCharacters(in: .whitespaces)
                return from.isEmpty ? nil : Replacement(from: from, to: to)
            }
            return nil
        }
    }

    /// Applies the rules in order. Matches are case-insensitive and only on whole words, so "cat → dog"
    /// leaves "category" alone. The replacement is inserted exactly as written.
    public static func apply(_ rules: [Replacement], to text: String) -> String {
        var s = text
        for rule in rules {
            let escaped = NSRegularExpression.escapedPattern(for: rule.from)
            let pattern = "(?i)(?<![\\p{L}\\p{N}])\(escaped)(?![\\p{L}\\p{N}])"
            let template = NSRegularExpression.escapedTemplate(for: rule.to)
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        if rules.contains(where: { $0.to.isEmpty }) {
            // A rule that deletes a word leaves a double space or a space before punctuation behind.
            s = s.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            s = s.replacingOccurrences(of: "\\s+([,.;:!?…])", with: "$1", options: .regularExpression)
            s = s.replacingOccurrences(of: ",([,.;:!?…])", with: "$1", options: .regularExpression)
            s = s.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
        }
        return s
    }
}
