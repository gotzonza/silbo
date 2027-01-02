import AppKit
import ServiceManagement
import SilboCore

/// Preferences shared by the menu bar app and the settings/onboarding process (same UserDefaults domain).
enum Settings {
    static var language: String {
        get {
            // One the current engine doesn't have (Thai when switching to Whistle) stays saved for when
            // you switch back to Apple, but meanwhile dictation uses Spanish.
            let l = UserDefaults.standard.string(forKey: "language") ?? "es"
            return Engine.languages.contains { $0.code == l } ? l : "es"
        }
        set { UserDefaults.standard.set(newValue, forKey: "language"); notifyChanged() }
    }

    static let changed = Notification.Name("silbo.settingsChanged")

    /// Tells this process (local notification) and the other Silbo process (distributed notification)
    /// that a setting changed. The settings window runs in its own process, see `UIProcess`.
    static func notifyChanged() {
        NotificationCenter.default.post(name: changed, object: nil)
        IPC.post(.settingsChanged)
    }

    /// Text cleanup before pasting. AI by default; Basic while AI can't run here (see `CleanupMode.isAvailable`).
    static var cleanup: CleanupMode {
        get {
            let c = CleanupMode(rawValue: UserDefaults.standard.string(forKey: "cleanup") ?? "") ?? .ai
            return c.isAvailable ? c : .basic
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cleanup"); notifyChanged() }
    }

    /// Transcription engine: Apple if macOS has it (much more accurate), otherwise Whistle.
    static var model: Engine.Model {
        get {
            let fallback: Engine.Model = Engine.Model.apple.isAvailable ? .apple : .whistle
            let m = Engine.Model(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? fallback
            return m.isAvailable ? m : .whistle
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "model"); notifyChanged() }
    }

    /// Global shortcut to dictate (default ⌃⌥Space).
    static var shortcut: Shortcut {
        get {
            let d = UserDefaults.standard
            guard d.object(forKey: "hotKeyCode") != nil else { return .default }
            return Shortcut(keyCode: d.integer(forKey: "hotKeyCode"), modifiers: d.integer(forKey: "hotKeyModifiers"))
        }
        set {
            UserDefaults.standard.set(newValue.keyCode, forKey: "hotKeyCode")
            UserDefaults.standard.set(newValue.modifiers, forKey: "hotKeyModifiers")
            notifyChanged()
        }
    }

    /// Global shortcut to read the selected text aloud (default ⌃⌥⇧Space).
    static var readShortcut: Shortcut {
        get {
            let d = UserDefaults.standard
            guard d.object(forKey: "readKeyCode") != nil else { return .defaultRead }
            return Shortcut(keyCode: d.integer(forKey: "readKeyCode"), modifiers: d.integer(forKey: "readKeyModifiers"))
        }
        set {
            UserDefaults.standard.set(newValue.keyCode, forKey: "readKeyCode")
            UserDefaults.standard.set(newValue.modifiers, forKey: "readKeyModifiers")
            notifyChanged()
        }
    }

    /// true: one press starts and another stops. false: hold while speaking.
    static var toggleMode: Bool {
        get { UserDefaults.standard.bool(forKey: "toggleMode") }
        set { UserDefaults.standard.set(newValue, forKey: "toggleMode"); notifyChanged() }
    }

    /// The engine isn't shut down when idle (idleMinutes == 0, see Engine).
    static var keepModelLoaded: Bool {
        get { (UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3) == 0 }
        set { UserDefaults.standard.set(newValue ? 0 : 3, forKey: "idleMinutes"); notifyChanged() }
    }

    /// Custom vocabulary: names and jargon to favour, one per row in Settings › Vocabulary.
    static var vocabularyWords: [String] {
        get {
            if let words = UserDefaults.standard.stringArray(forKey: "vocabularyWords") { return words }
            return Vocabulary.parse(UserDefaults.standard.string(forKey: "vocabulary") ?? "")   // older text format
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "vocabularyWords")
            UserDefaults.standard.removeObject(forKey: "vocabulary")
            notifyChanged()
        }
    }

    static var vocabulary: [String] { Vocabulary.normalize(vocabularyWords) }

    /// Word replacements, in order: [from, to] pairs. Rows with an empty "from" are kept while editing but
    /// never applied.
    static var replacementRows: [[String]] {
        get {
            if let rows = UserDefaults.standard.array(forKey: "replacementRules") as? [[String]] { return rows }
            let old = Replacement.parse(UserDefaults.standard.string(forKey: "replacements") ?? "")   // older text format
            return old.map { [$0.from, $0.to] }
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "replacementRules")
            UserDefaults.standard.removeObject(forKey: "replacements")
            notifyChanged()
        }
    }

    static var replacements: [Replacement] {
        replacementRows.compactMap { row in
            guard row.count == 2 else { return nil }
            let from = row[0].trimmingCharacters(in: .whitespacesAndNewlines)
            return from.isEmpty ? nil : Replacement(from: from, to: row[1].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// true: insert the text through Accessibility (doesn't touch the clipboard) and fall back to ⌘V
    /// when the app doesn't accept it. false (default): always paste with ⌘V.
    static var insertDirectly: Bool {
        get { UserDefaults.standard.bool(forKey: "insertDirectly") }
        set { UserDefaults.standard.set(newValue, forKey: "insertDirectly"); notifyChanged() }
    }

    /// Daily background check for a new version (on by default). See `Updater`.
    static var checkForUpdates: Bool {
        get { UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "checkForUpdates"); notifyChanged() }
    }

    /// The first-launch onboarding was completed, up to its last step.
    static var onboarded: Bool {
        get { UserDefaults.standard.bool(forKey: "onboarded") }
        set { UserDefaults.standard.set(newValue, forKey: "onboarded") }
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch { NSSound.beep() }
            notifyChanged()
        }
    }
}

/// Author credit shown in Settings › About.
enum About {
    static let author = "Gotzon Zabala"
}

/// Localized text: the key is the English text (fallback if there is no translation).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
