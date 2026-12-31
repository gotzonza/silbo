import Foundation
import Testing
@testable import SilboCore

@Suite struct TinyASRTests {
    @Test func everyLanguageIsInOnePack() {
        #expect(Set(TinyASR.languages).count == TinyASR.languages.count)
        for l in TinyASR.languages { #expect(TinyASR.pack(for: l)?.languages.contains(l) == true) }
        #expect(TinyASR.pack(for: "es")?.file.name == "en-es-it-pt.tzf")
        #expect(TinyASR.pack(for: "eu") == nil)
    }

    @Test func filesAreWellFormed() {
        let files = TinyASR.packs.map(\.file) + [TinyASR.vad]
        #expect(Set(files.map(\.name)).count == files.count)
        #expect(Set(files.map(\.sha256)).count == files.count)
        for f in files {
            #expect(f.sha256.count == 64 && f.sha256.allSatisfy(\.isHexDigit))
            #expect(URL(string: f.url) != nil)
        }
    }

    /// silbo-engine rejects language codes over 16 bytes.
    @Test func codesFitTheEngineProtocol() {
        for l in TinyASR.languages { #expect(l.utf8.count <= 16) }
    }

    @Test func joinsWords() {
        let json = #"[{"text":"Hola,","start":0.1,"end":0.3},{"text":"mundo.","start":0.4,"end":0.9}]"#
        #expect(TinyASR.text(fromWords: Data(json.utf8)) == "Hola, mundo.")
    }

    @Test func joinsUnitsWithoutSpaces() {
        let json = #"[{"text":"你"},{"text":"好","join":true},{"text":"。","join":true}]"#
        #expect(TinyASR.text(fromWords: Data(json.utf8)) == "你好。")
    }

    @Test func emptyAndInvalidResults() {
        #expect(TinyASR.text(fromWords: Data("[]".utf8)) == "")
        #expect(TinyASR.text(fromWords: Data("nope".utf8)) == nil)
    }
}
