import Testing
@testable import SilboCore

@Suite("Appcast")
struct AppcastTests {
    @Test func findsTheHighestBuild() {
        let xml = """
            <rss><channel>
              <item><sparkle:version>9</sparkle:version></item>
              <item><sparkle:version> 10 </sparkle:version></item>
              <item><sparkle:version>2</sparkle:version></item>
            </channel></rss>
            """
        #expect(Appcast.latestBuild(in: xml) == "10")
    }

    @Test func noVersionNoBuild() {
        #expect(Appcast.latestBuild(in: "<html>Not Found</html>") == nil)
        #expect(Appcast.latestBuild(in: "") == nil)
    }

    @Test func comparesNumerically() {
        #expect(Appcast.isNewer("10", than: "9"))
        #expect(Appcast.isNewer("1.10", than: "1.9"))
        #expect(!Appcast.isNewer("3", than: "3"))
        #expect(!Appcast.isNewer("2", than: "3"))
    }
}
