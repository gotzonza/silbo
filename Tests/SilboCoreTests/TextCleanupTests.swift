import Testing
@testable import SilboCore

@Suite("Basic cleanup")
struct BasicCleanupTests {
    @Test(arguments: [
        ("eh, quería decir que sí", "Quería decir que sí"),
        ("um I think so", "I think so"),
        ("Ehhh vale, mmm vamos", "Vale, vamos"),
        ("ähm das ist gut", "Das ist gut"),
    ])
    func removesFillerWords(input: String, expected: String) {
        #expect(TextCleanup.basic(input) == expected)
    }

    @Test func keepsWordsThatContainFillers() {
        // "hemos", "ahora", "umbrella" contain filler letters but are real words.
        #expect(TextCleanup.basic("hemos llegado ahora con el umbrella") == "Hemos llegado ahora con el umbrella")
    }

    @Test(arguments: [
        ("con con mucho cuidado", "Con mucho cuidado"),
        ("con, con mucho cuidado", "Con mucho cuidado"),
        ("the the the end", "The end"),
        ("Que que pasa", "Que pasa"),
    ])
    func collapsesRepeatedWords(input: String, expected: String) {
        #expect(TextCleanup.basic(input) == expected)
    }

    @Test func doesNotCollapseDifferentWords() {
        #expect(TextCleanup.basic("no, no es eso") == "No es eso")   // a real repeat
        #expect(TextCleanup.basic("es esto") == "Es esto")
    }

    @Test func tidiesSpacesAndPunctuation() {
        #expect(TextCleanup.basic("hola ,  qué tal  .") == "Hola, qué tal.")
        #expect(TextCleanup.basic("¿ vienes ?") == "¿Vienes?")
        #expect(TextCleanup.basic("sí, eh, .") == "Sí.")
    }

    @Test func capitalizesSentences() {
        #expect(TextCleanup.basic("hola. qué tal? bien! y tú… genial") == "Hola. Qué tal? Bien! Y tú… Genial")
        #expect(TextCleanup.basic("¿qué hora es? ¡ya!") == "¿Qué hora es? ¡Ya!")
    }

    @Test func emptyStaysEmpty() {
        #expect(TextCleanup.basic("") == "")
        #expect(TextCleanup.basic("eh, um") == "")
    }
}

@Suite("Broken sentences")
struct MergeBrokenSentencesTests {
    @Test func joinsAtWordsThatNeverEndASentence() {
        let raw = "Revisa los proyectos y mira las. Los tamaños que tienen. Y ordénalos por. Por lo que ocupan."
        #expect(TextCleanup.mergeBrokenSentences(raw, language: "es")
            == "Revisa los proyectos y mira las los tamaños que tienen y ordénalos por por lo que ocupan.")
    }

    @Test func joinsBeforeConjunctionsThatContinueTheSentence() {
        let raw = "Descargará todo en el local. Y se le explicará que no hay internet. Que solo es local."
        #expect(TextCleanup.mergeBrokenSentences(raw, language: "es")
            == "Descargará todo en el local y se le explicará que no hay internet que solo es local.")
        #expect(TextCleanup.mergeBrokenSentences("Buy milk. And bread.", language: "en") == "Buy milk and bread.")
    }

    @Test func conjunctionMustBeAWholeWord() {
        let raw = "Lo dejo así. Yo lo reviso. Origen claro."
        #expect(TextCleanup.mergeBrokenSentences(raw, language: "es") == raw)
    }

    @Test func leavesRealSentenceEndsAlone() {
        let raw = "Quiero eso. Luego vemos."
        #expect(TextCleanup.mergeBrokenSentences(raw, language: "es") == raw)
    }

    @Test func keepsEnglishICapitalized() {
        #expect(TextCleanup.mergeBrokenSentences("I went to the. I mean the shop", language: "en")
            == "I went to the I mean the shop")
        #expect(TextCleanup.mergeBrokenSentences("Talk to the. Manager", language: "en") == "Talk to the manager")
    }

    @Test func unknownLanguageIsUntouched() {
        let raw = "Ich bin der. Mann"
        #expect(TextCleanup.mergeBrokenSentences(raw, language: "ja") == raw)
    }
}

@Suite("Chunks for AI cleanup")
struct ChunkTests {
    @Test func shortTextIsOneChunk() {
        #expect(TextCleanup.chunks("Hola. Adiós.", maxChars: 100) == ["Hola. Adiós."])
    }

    @Test func cutsBetweenSentences() {
        let text = "One two three. Four five six. Seven eight nine."
        let chunks = TextCleanup.chunks(text, maxChars: 30)
        #expect(chunks == ["One two three. Four five six.", "Seven eight nine."])
        #expect(chunks.allSatisfy { $0.count <= 30 })
    }

    @Test func splitsALongSentenceBetweenWords() {
        let sentence = Array(repeating: "palabra", count: 20).joined(separator: " ")
        let chunks = TextCleanup.chunks(sentence, maxChars: 50)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= 50 })
        #expect(chunks.joined(separator: " ") == sentence)
    }

    @Test func keepsAllTheText() {
        let text = (1...200).map { "Sentence number \($0)." }.joined(separator: " ")
        let chunks = TextCleanup.chunks(text, maxChars: 1500)
        #expect(chunks.joined(separator: " ") == text)
    }
}
