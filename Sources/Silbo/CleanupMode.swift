import SilboCore

/// Which cleanup to apply to dictated text before pasting it (off by default).
enum CleanupMode: String, CaseIterable {
    case off, basic, ai

    var name: String {
        switch self {
        case .off: L("Off")
        case .basic: L("Basic")
        case .ai: L("With AI")
        }
    }

    /// AI cleanup uses Foundation Models (Apple Intelligence, macOS 26+).
    var isAvailable: Bool {
        if self == .ai { if #available(macOS 26, *) { return true } else { return false } }
        return true
    }
}
