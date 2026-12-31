import Foundation

/// Splits dictation into segments at pauses so they can be transcribed while the user speaks: when the
/// key is released only the last one remains. Each sample is transcribed once, so it never costs more CPU than
/// transcribing everything at once (Cactus streaming reprocesses windows and stalls when the Mac is busy).
public struct Segmenter {
    public static let rate = 16000
    public static let minSeconds = 8       // don't cut shorter segments: the model is more accurate with context
    public static let maxSeconds = 25      // with no pauses, still cut at the quietest point
    public static let frame = rate / 50    // 20 ms
    public static let pauseFrames = 15     // 300 ms of silence counts as a pause
    public static let longPauseFrames = 50 // 1 s: cut even if speech hasn't resumed yet

    public private(set) var pending: Audio = []

    public init() {}

    /// Adds audio; returns a closed segment if one is ready to transcribe.
    public mutating func add(_ samples: Audio) -> Audio? {
        pending += samples
        guard pending.count >= Self.minSeconds * Self.rate, let cut = cutPoint() else { return nil }
        let segment = Audio(pending[..<cut])
        pending.removeFirst(cut)
        return segment
    }

    /// What is left unclosed (when the key is released).
    public mutating func take() -> Audio {
        defer { pending = [] }
        return pending
    }

    /// Middle of the longest pause after the first `minSeconds / 2` s (on a tie, the last one); or, past
    /// `maxSeconds`, the quietest 300 ms stretch of the second half. A pause only cuts if it has already
    /// ended (speech resumed) or lasts `longPauseFrames`: so we don't cut in the middle of a
    /// thinking pause and, among several, we pick the one most likely to separate two sentences.
    private func cutPoint() -> Int? {
        let db = Self.levels(pending)
        guard db.count > Self.pauseFrames * 2 else { return nil }
        let floor = db.sorted()[db.count / 10]   // approximate background noise
        let threshold = floor + 8
        let start = Self.minSeconds * 50 / 2

        var best: (at: Int, length: Int)?
        var run = 0
        for i in start..<db.count {
            run = db[i] < threshold ? run + 1 : 0
            let ended = i + 1 < db.count && db[i + 1] >= threshold
            let open = i + 1 == db.count && run >= Self.longPauseFrames
            if run >= Self.pauseFrames, ended || open, run >= (best?.length ?? 0) {
                best = (i - run / 2, run)
            }
        }
        if let best { return best.at * Self.frame }

        guard pending.count >= Self.maxSeconds * Self.rate else { return nil }
        var quietest = db.count / 2, lowest = Float.infinity
        for i in (db.count / 2)...(db.count - Self.pauseFrames) {
            let sum = db[i..<(i + Self.pauseFrames)].reduce(0, +)
            if sum < lowest { lowest = sum; quietest = i + Self.pauseFrames / 2 }
        }
        return quietest * Self.frame
    }

    /// Level in dB of each 20 ms fragment.
    public static func levels(_ audio: Audio) -> [Float] {
        audio.withUnsafeBufferPointer { pcm in
            (0..<(pcm.count / frame)).map { f in
                var sum: Float = 0
                for i in (f * frame)..<((f + 1) * frame) { sum += pcm[i] * pcm[i] }
                return 10 * log10(max(sum / Float(frame), 1e-12))
            }
        }
    }
}
