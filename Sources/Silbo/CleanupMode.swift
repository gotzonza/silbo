import FoundationModels
import SilboCore

/// Which cleanup to apply to dictated text before pasting it (AI by default where it can run, else Basic).
enum CleanupMode: String, CaseIterable {
    case off, basic, ai

    var name: String {
        switch self {
        case .off: L("Off")
        case .basic: L("Basic")
        case .ai: L("With AI")
        }
    }

    /// AI cleanup needs Apple Intelligence's on-device model (Foundation Models, macOS 26+), which also
    /// needs Apple silicon, Apple Intelligence turned on and its model downloaded.
    var isAvailable: Bool { self != .ai || Self.aiUnavailableReason == nil }

    /// Why AI cleanup can't run on this Mac right now, or nil if it can.
    static var aiUnavailableReason: String? {
        guard #available(macOS 26, *) else { return L("With AI needs macOS 26 or later.") }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return L("With AI needs a Mac with Apple silicon.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return L("With AI needs Apple Intelligence, which is turned off in System Settings.")
        case .unavailable(.modelNotReady): return L("With AI will be available once Apple Intelligence finishes downloading.")
        case .unavailable: return L("Apple Intelligence isn't available on this Mac.")
        }
    }
}
