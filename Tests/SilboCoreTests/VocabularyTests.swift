import Testing
@testable import SilboCore

@Suite("Vocabulary")
struct VocabularyTests {
    @Test func parsesOnePerLine() {
        let text = """
            # names
            Siobhan
              Krzysztof

            kubernetes
            Kubernetes
            """
        #expect(Vocabulary.parse(text) == ["Siobhan", "Krzysztof", "kubernetes"])
    }

    @Test func normalizesAList() {
        #expect(Vocabulary.normalize(["  Siobhan ", "", "siobhan", "#hashtag", "SwiftUI"]) == ["Siobhan", "#hashtag", "SwiftUI"])
    }

    @Test func capsTheList() {
        let text = (1...500).map { "word\($0)" }.joined(separator: "\n")
        #expect(Vocabulary.parse(text).count == Vocabulary.maxEntries)
    }
}

@Suite("Replacements")
struct ReplacementTests {
    @Test func parsesEverySeparator() {
        let rules = Replacement.parse("""
            silvo -> Silbo
            jota ese on → JSON
            my email => me@example.com
            uve ese code = VS Code
            # comment -> ignored
            no separator here
             -> empty left side
            delete me ->
            """)
        #expect(rules == [
            Replacement(from: "silvo", to: "Silbo"),
            Replacement(from: "jota ese on", to: "JSON"),
            Replacement(from: "my email", to: "me@example.com"),
            Replacement(from: "uve ese code", to: "VS Code"),
            Replacement(from: "delete me", to: ""),
        ])
    }

    @Test func replacesWholeWordsIgnoringCase() {
        let rules = [Replacement(from: "cat", to: "dog")]
        #expect(Replacement.apply(rules, to: "Cat, category and CAT.") == "dog, category and dog.")
    }

    @Test func replacesPhrasesAndSpecialCharacters() {
        let rules = [Replacement(from: "jota ese on", to: "JSON"), Replacement(from: "c++", to: "C++ ($1)")]
        #expect(Replacement.apply(rules, to: "Parse the jota ese on in c++") == "Parse the JSON in C++ ($1)")
    }

    @Test func handlesAccentedWords() {
        let rules = [Replacement(from: "árbol", to: "tree")]
        #expect(Replacement.apply(rules, to: "El árbol y los árboles") == "El tree y los árboles")
    }

    @Test func deletingAWordTidiesSpaces() {
        let rules = [Replacement(from: "basically", to: "")]
        #expect(Replacement.apply(rules, to: "It is basically done, basically.") == "It is done.")
    }

    @Test func noRulesNoChange() {
        #expect(Replacement.apply([], to: "Hola  mundo ") == "Hola  mundo ")
    }
}

@Suite("History")
struct HistoryTests {
    @Test func keepsNewestFirstUpToTheLimit() {
        var h = DictationHistory(limit: 3)
        for t in ["one", "two", "three", "four"] { h.add(t) }
        #expect(h.items == ["four", "three", "two"])
    }

    @Test func movesRepeatsToTheTopAndIgnoresEmpty() {
        var h = DictationHistory()
        h.add("a"); h.add("b"); h.add("a"); h.add("  ")
        #expect(h.items == ["a", "b"])
        h.clear()
        #expect(h.items.isEmpty)
    }

    @Test func menuTitleIsOneShortLine() {
        #expect(DictationHistory.menuTitle("Short\nline") == "Short line")
        let long = "This is a fairly long dictation that will not fit in a single menu item at all"
        let title = DictationHistory.menuTitle(long, maxChars: 30)
        #expect(title == "This is a fairly long…")
        #expect(title.count <= 31)
    }
}
