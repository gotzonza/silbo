import Testing
@testable import SilboCore

private func ramp(_ range: Range<Int>) -> [Float] { range.map(Float.init) }

@Suite("Audio")
struct AudioTests {
    @Test func appendingInSmallPiecesKeepsEverySample() {
        var audio = Audio()
        for i in stride(from: 0, to: 100_000, by: 341) { audio += ramp(i..<min(i + 341, 100_000)) }
        #expect(Array(audio) == ramp(0..<100_000))
    }

    @Test func copiesAreIndependent() {
        var a = Audio(ramp(0..<10))
        let b = a
        a += [99]
        #expect(Array(b) == ramp(0..<10))
        #expect(Array(a) == ramp(0..<10) + [99])
        var c = b
        c.removeFirst(4)
        #expect(Array(b) == ramp(0..<10))
        #expect(Array(c) == ramp(4..<10))
    }

    @Test func appendsItself() {
        var a = Audio(ramp(0..<5000))
        a += a
        #expect(Array(a) == ramp(0..<5000) + ramp(0..<5000))
        #expect(Array(a + a).count == 20_000)
    }

    @Test func slicesAndEmptyAudio() {
        let a = Audio(ramp(0..<100))
        #expect(Array(Audio(a[40..<60])) == ramp(40..<60))
        #expect(Array(Audio(a.prefix(3))) == ramp(0..<3))
        #expect(Audio(a[100...]).isEmpty)
        var b = a
        b.removeFirst(100)
        #expect(b.isEmpty)
        b += [1, 2]
        #expect(Array(b) == [1, 2])
        #expect(Audio().withUnsafeBufferPointer { $0.count } == 0)
    }
}
