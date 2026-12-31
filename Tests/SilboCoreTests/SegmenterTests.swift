import Foundation
import Testing
@testable import SilboCore

/// Synthetic audio: a 200 Hz tone with a 4 Hz "syllable" envelope stands in for speech (its loudness
/// varies like a voice, with dips far shorter than a pause), near-silence for pauses.
private func speech(_ seconds: Double) -> [Float] {
    let n = Int(seconds * Double(Segmenter.rate))
    let rate = Float(Segmenter.rate)
    return (0..<n).map { i -> Float in
        let t = Float(i) / rate
        let envelope: Float = 0.03 + 0.27 * (0.5 + 0.5 * sin(2 * .pi * 4 * t))
        return envelope * sin(2 * .pi * 200 * t)
    }
}

private func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0.0001, count: Int(seconds * Double(Segmenter.rate)))
}

/// Feeds audio one second at a time, like the recorder, and collects the segments that close.
private func feed(_ audio: [Float], into s: inout Segmenter) -> [Audio] {
    var out: [Audio] = []
    var i = 0
    while i < audio.count {
        let end = min(i + Segmenter.rate, audio.count)
        if let seg = s.add(Audio(audio[i..<end])) { out.append(seg) }
        i = end
    }
    return out
}

@Suite("Segmenter")
struct SegmenterTests {
    @Test func shortDictationIsNeverCut() {
        var s = Segmenter()
        #expect(feed(speech(3) + silence(1) + speech(3), into: &s).isEmpty)
        #expect(s.take().count == 7 * Segmenter.rate)
        #expect(s.pending.isEmpty)
    }

    @Test func cutsInsideAPauseAfterTheMinimum() {
        var s = Segmenter()
        let segments = feed(speech(9) + silence(1) + speech(4), into: &s)
        #expect(segments.count == 1)
        let cut = Double(segments[0].count) / Double(Segmenter.rate)
        #expect(cut > 9 && cut < 10, "cut at \(cut) s should fall inside the pause")
    }

    @Test func noAudioIsLostOrDuplicated() {
        var s = Segmenter()
        let audio = speech(9) + silence(0.6) + speech(10) + silence(0.6) + speech(9) + silence(1.2) + speech(2)
        let segments = feed(audio, into: &s)
        let total = segments.reduce(0) { $0 + $1.count } + s.take().count
        #expect(total == audio.count)
        #expect(segments.count >= 2)
    }

    @Test func cutsAtTheMaximumWithoutPauses() {
        var s = Segmenter()
        let segments = feed(speech(Double(Segmenter.maxSeconds) + 2), into: &s)
        #expect(segments.count == 1)
        #expect(segments[0].count <= Segmenter.maxSeconds * Segmenter.rate)
    }

    @Test func levelsAreOnePerFrame() {
        let levels = Segmenter.levels(Audio(speech(1)))
        #expect(levels.count == Segmenter.rate / Segmenter.frame)
        #expect(Segmenter.levels(Audio(silence(1))).allSatisfy { $0 < levels[0] - 20 })
    }
}
