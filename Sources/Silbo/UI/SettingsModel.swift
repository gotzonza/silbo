import Foundation
import SilboCore

/// Observable mirror of `Settings` for the SwiftUI views. Writes go straight to `Settings` (which tells
/// the menu bar app); changes made from the menu bar app arrive through IPC and reload everything.
final class SettingsModel: ObservableObject {
    @Published var shortcut = Settings.shortcut { didSet { if shortcut != oldValue { Settings.shortcut = shortcut } } }
    @Published var readShortcut = Settings.readShortcut { didSet { if readShortcut != oldValue { Settings.readShortcut = readShortcut } } }
    @Published var toggleMode = Settings.toggleMode { didSet { if toggleMode != oldValue { Settings.toggleMode = toggleMode } } }
    @Published var language = Settings.language { didSet { if language != oldValue { Settings.language = language } } }
    @Published var model = Settings.model {
        didSet {
            guard model != oldValue else { return }
            Settings.model = model
            language = Settings.language   // the new engine may not have the old language
        }
    }
    @Published var cleanup = Settings.cleanup { didSet { if cleanup != oldValue { Settings.cleanup = cleanup } } }
    @Published var keepModelLoaded = Settings.keepModelLoaded { didSet { if keepModelLoaded != oldValue { Settings.keepModelLoaded = keepModelLoaded } } }
    @Published var insertDirectly = Settings.insertDirectly { didSet { if insertDirectly != oldValue { Settings.insertDirectly = insertDirectly } } }
    @Published var checkForUpdates = Settings.checkForUpdates { didSet { if checkForUpdates != oldValue { Settings.checkForUpdates = checkForUpdates } } }
    @Published var launchAtLogin = Settings.launchAtLogin {
        didSet {
            guard launchAtLogin != oldValue else { return }
            Settings.launchAtLogin = launchAtLogin
            if Settings.launchAtLogin != launchAtLogin { launchAtLogin = Settings.launchAtLogin }   // macOS refused
        }
    }
    @Published var words: [String] = Settings.vocabularyWords { didSet { if words != oldValue { Settings.vocabularyWords = words } } }
    @Published var replacements: [ReplacementRow] = Settings.replacementRows.map(ReplacementRow.init) {
        didSet { if replacements != oldValue { Settings.replacementRows = replacements.map { [$0.from, $0.to] } } }
    }

    struct ReplacementRow: Identifiable, Equatable {
        let id = UUID()
        var from: String
        var to: String

        init(from: String = "", to: String = "") {
            self.from = from
            self.to = to
        }

        init(_ row: [String]) { self.init(from: row.first ?? "", to: row.count > 1 ? row[1] : "") }

        static func == (a: Self, b: Self) -> Bool { a.from == b.from && a.to == b.to }
    }

    var languages: [(code: String, name: String)] { Engine.languages(for: model) }

    init() {
        IPC.observe(.settingsChanged) { [weak self] in self?.reload() }
    }

    /// Re-read everything (another process changed something). Assigning equal values is a no-op.
    func reload() {
        shortcut = Settings.shortcut
        readShortcut = Settings.readShortcut
        toggleMode = Settings.toggleMode
        model = Settings.model
        language = Settings.language
        cleanup = Settings.cleanup
        keepModelLoaded = Settings.keepModelLoaded
        insertDirectly = Settings.insertDirectly
        checkForUpdates = Settings.checkForUpdates
        launchAtLogin = Settings.launchAtLogin
        if words != Settings.vocabularyWords { words = Settings.vocabularyWords }
        let rows = Settings.replacementRows.map(ReplacementRow.init)
        if rows != replacements { replacements = rows }
    }
}
