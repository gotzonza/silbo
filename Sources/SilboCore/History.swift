import Foundation

/// The most recent dictations, newest first. Kept in memory only: nothing is written to disk, so the
/// history is gone when Silbo quits.
public struct DictationHistory {
    public static let defaultLimit = 20

    public private(set) var items: [String] = []
    public let limit: Int

    public init(limit: Int = DictationHistory.defaultLimit) {
        self.limit = max(limit, 1)
    }

    /// Adds a dictation at the top. Empty text is ignored; dictating the same text again moves it up
    /// instead of storing it twice.
    public mutating func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        items.removeAll { $0 == t }
        items.insert(t, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }

    public mutating func clear() { items = [] }

    /// One line short enough for a menu item: newlines flattened, cut at a word with an ellipsis.
    public static func menuTitle(_ text: String, maxChars: Int = 60) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard flat.count > maxChars else { return flat }
        let cut = flat.prefix(maxChars)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}
