import os

/// Dictation log. To view it:
/// `log show --last 30m --predicate 'subsystem == "dev.silbo.Silbo"' --info`
/// (or `log stream` with the same predicate while dictating). It never logs the dictated text.
enum Log {
    static let dictation = Logger(subsystem: "dev.silbo.Silbo", category: "dictation")
    static let engine = Logger(subsystem: "dev.silbo.Silbo", category: "engine")
}

/// Seconds of audio at 16 kHz, for log messages.
func seconds(_ samples: Int) -> String { String(format: "%.1f s", Double(samples) / 16000) }
