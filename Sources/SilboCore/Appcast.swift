import Foundation

/// Just enough of a Sparkle appcast to tell whether there's a newer build, without loading Sparkle.
public enum Appcast {
    /// Highest `<sparkle:version>` (build number) listed in the appcast.
    public static func latestBuild(in appcast: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "<sparkle:version>\\s*([^<\\s]+)\\s*</sparkle:version>")
        else { return nil }
        let ns = appcast as NSString
        return regex.matches(in: appcast, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
            .max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    /// Numeric comparison of build numbers ("10" is newer than "9", "1.10" newer than "1.9").
    public static func isNewer(_ build: String, than current: String) -> Bool {
        build.compare(current, options: .numeric) == .orderedDescending
    }
}
