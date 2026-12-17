import AppKit
import AVFoundation
import ServiceManagement
import SilboCore

/// Native settings window (pure AppKit: no SwiftUI, to avoid adding memory).
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let languagePopup = NSPopUpButton()
    private let modelPopup = NSPopUpButton()
    private let cleanupPopup = NSPopUpButton()
    private let loginCheckbox = NSButton(checkboxWithTitle: L("Open Silbo at login"), target: nil, action: nil)
    private let modePopup = NSPopUpButton()
    private let shortcutRecorder = ShortcutRecorder()
    private let readRecorder = ShortcutRecorder()
    private let keepLoadedCheckbox = NSButton(checkboxWithTitle: L("Keep the model always loaded"), target: nil, action: nil)
    private let updatesCheckbox = NSButton(checkboxWithTitle: L("Check for updates automatically"), target: nil, action: nil)
    private let insertCheckbox = NSButton(checkboxWithTitle: L("Insert text without using the clipboard"), target: nil, action: nil)
    private let vocabularyStatus = NSTextField(labelWithString: "")
    private lazy var vocabularyWindow = VocabularyWindow()
    private let micStatus = NSTextField(labelWithString: "")
    private let axStatus = NSTextField(labelWithString: "")

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 10),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = L("Silbo Settings")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        refresh()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) {
        shortcutRecorder.cancel()
        readRecorder.cancel()
    }

    // MARK: Construction

    private func build() {
        languagePopup.target = self
        languagePopup.action = #selector(pickLanguage)

        modelPopup.autoenablesItems = false
        for m in Engine.Model.allCases {
            modelPopup.addItem(withTitle: m.name)
            modelPopup.lastItem?.representedObject = m.rawValue
            modelPopup.lastItem?.isEnabled = m.isAvailable
        }
        modelPopup.target = self
        modelPopup.action = #selector(pickModel)
        let modelNote = label(L("Apple's model needs macOS 26 and downloads once per language."), small: true)

        cleanupPopup.autoenablesItems = false
        for c in CleanupMode.allCases {
            cleanupPopup.addItem(withTitle: c.name)
            cleanupPopup.lastItem?.representedObject = c.rawValue
            cleanupPopup.lastItem?.isEnabled = c.isAvailable
        }
        cleanupPopup.target = self
        cleanupPopup.action = #selector(pickCleanup)
        let cleanupNote = NSTextField(wrappingLabelWithString: L("Basic removes filler words and repeats. With AI also fixes self-corrections and punctuation using Apple Intelligence (macOS 26), and adds about a second."))
        cleanupNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        cleanupNote.textColor = .secondaryLabelColor
        cleanupNote.preferredMaxLayoutWidth = 300

        loginCheckbox.target = self
        loginCheckbox.action = #selector(toggleLogin)

        shortcutRecorder.onChange = { [weak self] in Settings.shortcut = $0; self?.refresh() }
        shortcutRecorder.taken = { [Settings.readShortcut] }
        readRecorder.onChange = { [weak self] in Settings.readShortcut = $0; self?.refresh() }
        readRecorder.taken = { [Settings.shortcut] }
        let resetRead = NSButton(title: L("Reset"), target: self, action: #selector(resetReadShortcut))
        resetRead.controlSize = .small
        resetRead.bezelStyle = .rounded
        let resetShortcut = NSButton(title: L("Reset"), target: self, action: #selector(resetShortcut))
        resetShortcut.controlSize = .small
        resetShortcut.bezelStyle = .rounded
        modePopup.addItems(withTitles: ["", ""])
        modePopup.target = self
        modePopup.action = #selector(pickMode)

        keepLoadedCheckbox.target = self
        keepLoadedCheckbox.action = #selector(toggleKeepLoaded)
        let keepLoadedNote = NSTextField(wrappingLabelWithString:
            L("Keeps the speech engine running between dictations, so it never has to start up again. Uses about 6 MB more memory with Apple's model, 40 MB with Whistle."))
        keepLoadedNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        keepLoadedNote.textColor = .secondaryLabelColor
        keepLoadedNote.preferredMaxLayoutWidth = 300
        updatesCheckbox.target = self
        updatesCheckbox.action = #selector(toggleUpdates)
        insertCheckbox.target = self
        insertCheckbox.action = #selector(toggleInsert)
        let insertNote = NSTextField(wrappingLabelWithString:
            L("Types the text through Accessibility, so the clipboard and clipboard managers are left alone. Apps that don't support it get a normal paste."))
        insertNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        insertNote.textColor = .secondaryLabelColor
        insertNote.preferredMaxLayoutWidth = 300
        let vocabularyButton = NSButton(title: L("Edit…"), target: self, action: #selector(openVocabulary))
        vocabularyStatus.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        vocabularyStatus.textColor = .secondaryLabelColor
        let micButton = NSButton(title: L("Open…"), target: self, action: #selector(openMicSettings))
        let axButton = NSButton(title: L("Open…"), target: self, action: #selector(openAccessibilitySettings))

        let grid = NSGridView(views: [
            [label(L("Model:")), modelPopup],
            [NSGridCell.emptyContentView, modelNote],
            [label(L("Language:")), languagePopup],
            [label(L("Cleanup:")), cleanupPopup],
            [NSGridCell.emptyContentView, cleanupNote],
            [label(L("Vocabulary:")), row(vocabularyButton, vocabularyStatus)],
            [NSGridCell.emptyContentView, label(L("Words to recognize, and replacements."), small: true)],
            [label(L("Shortcut:")), row(shortcutRecorder, resetShortcut)],
            [label(L("Dictate:")), modePopup],
            [NSGridCell.emptyContentView, label(L("Esc cancels the recording."), small: true)],
            [label(L("Read aloud:")), row(readRecorder, resetRead)],
            [NSGridCell.emptyContentView, label(L("Reads the selected text. Press again or Esc to stop."), small: true)],
            [NSGridCell.emptyContentView, keepLoadedCheckbox],
            [NSGridCell.emptyContentView, keepLoadedNote],
            [NSGridCell.emptyContentView, insertCheckbox],
            [NSGridCell.emptyContentView, insertNote],
            [NSGridCell.emptyContentView, loginCheckbox],
            [NSGridCell.emptyContentView, updatesCheckbox],
            [label(L("Microphone:")), row(micStatus, micButton)],
            [label(L("Accessibility:")), row(axStatus, axButton)],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for i in [1, 4, 6, 9, 11, 13, 15, 17] { grid.row(at: i).bottomPadding = 8 }
        grid.translatesAutoresizingMaskIntoConstraints = false

        let note = NSTextField(wrappingLabelWithString:
            L("Audio is processed on your Mac and never leaves it. Accessibility is needed to paste text where you type."))
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(grid)
        content.addSubview(note)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 20),
            note.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 16),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            note.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            content.widthAnchor.constraint(equalToConstant: 480),
        ])
        window?.contentView = content
    }

    private func label(_ s: String, small: Bool = false) -> NSTextField {
        // Small notes wrap: translations are often longer than the English text.
        let t = small ? NSTextField(wrappingLabelWithString: s) : NSTextField(labelWithString: s)
        if small {
            t.preferredMaxLayoutWidth = 300
            t.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            t.textColor = .secondaryLabelColor
        }
        return t
    }

    private func row(_ views: NSView...) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = 8
        s.alignment = .firstBaseline
        return s
    }

    // MARK: State

    private func refresh() {
        let lang = Settings.language
        languagePopup.removeAllItems()   // languages depend on the engine
        for l in Engine.languages {
            languagePopup.addItem(withTitle: l.name)
            languagePopup.lastItem?.representedObject = l.code
        }
        if let item = languagePopup.itemArray.first(where: { ($0.representedObject as? String) == lang }) {
            languagePopup.select(item)
        }
        if let item = modelPopup.itemArray.first(where: { ($0.representedObject as? String) == Settings.model.rawValue }) {
            modelPopup.select(item)
        }
        if let item = cleanupPopup.itemArray.first(where: { ($0.representedObject as? String) == Settings.cleanup.rawValue }) {
            cleanupPopup.select(item)
        }
        loginCheckbox.state = Settings.launchAtLogin ? .on : .off
        let keys = Settings.shortcut.display
        shortcutRecorder.shortcut = Settings.shortcut
        readRecorder.shortcut = Settings.readShortcut
        modePopup.item(at: 0)?.title = String(format: L("Hold %@"), keys)
        modePopup.item(at: 1)?.title = String(format: L("Press %@ to start and stop"), keys)
        modePopup.selectItem(at: Settings.toggleMode ? 1 : 0)
        keepLoadedCheckbox.state = Settings.keepModelLoaded ? .on : .off
        insertCheckbox.state = Settings.insertDirectly ? .on : .off
        updatesCheckbox.state = Settings.checkForUpdates ? .on : .off
        let words = Settings.vocabulary.count, rules = Settings.replacements.count
        vocabularyStatus.stringValue = words + rules == 0 ? "" : String(format: L("%d words · %d replacements"), words, rules)
        micStatus.stringValue = Recorder.hasMicAccess ? L("✓ Granted") : L("Not granted")
        axStatus.stringValue = Paster.canPaste ? L("✓ Granted") : L("Not granted")
    }

    @objc private func pickLanguage() {
        Settings.language = languagePopup.selectedItem?.representedObject as? String ?? "es"
    }

    @objc private func pickModel() {
        Settings.model = Engine.Model(rawValue: modelPopup.selectedItem?.representedObject as? String ?? "") ?? .whistle
        refresh()   // the language list changes with the engine
    }

    @objc private func pickCleanup() {
        Settings.cleanup = CleanupMode(rawValue: cleanupPopup.selectedItem?.representedObject as? String ?? "") ?? .off
    }

    @objc private func resetShortcut() {
        shortcutRecorder.cancel()
        Settings.shortcut = .default
        refresh()
    }

    @objc private func resetReadShortcut() {
        readRecorder.cancel()
        Settings.readShortcut = .defaultRead
        refresh()
    }

    @objc private func pickMode() { Settings.toggleMode = modePopup.indexOfSelectedItem == 1 }

    @objc private func toggleUpdates() { Settings.checkForUpdates = updatesCheckbox.state == .on }

    @objc private func toggleInsert() { Settings.insertDirectly = insertCheckbox.state == .on }

    @objc private func openVocabulary() { vocabularyWindow.show() }

    @objc private func toggleKeepLoaded() { Settings.keepModelLoaded = keepLoadedCheckbox.state == .on }

    @objc private func toggleLogin() {
        Settings.launchAtLogin = loginCheckbox.state == .on
        refresh()
    }

    @objc private func openMicSettings() {
        // Undetermined: macOS only shows the dialog if requested; the app doesn't even appear in Settings.
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Recorder.requestAccess { [weak self] _ in self?.refresh() }
        } else {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
    }

    @objc private func openAccessibilitySettings() {
        Paster.askForAccessibility()
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }
}

/// Preferences shared between the menu and the settings window.
enum Settings {
    static var language: String {
        get {
            // One the current engine doesn't have (Thai when switching to Whistle) stays saved for when
            // you switch back to Apple, but meanwhile dictation uses Spanish.
            let l = UserDefaults.standard.string(forKey: "language") ?? "es"
            return Engine.languages.contains { $0.code == l } ? l : "es"
        }
        set { UserDefaults.standard.set(newValue, forKey: "language") }
    }

    static let changed = Notification.Name("silbo.settingsChanged")

    /// Text cleanup before pasting (off by default).
    static var cleanup: CleanupMode {
        get {
            let c = CleanupMode(rawValue: UserDefaults.standard.string(forKey: "cleanup") ?? "") ?? .off
            return c.isAvailable ? c : .basic
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cleanup") }
    }

    /// Transcription engine: Apple if macOS has it (much more accurate), otherwise Whistle.
    static var model: Engine.Model {
        get {
            let fallback: Engine.Model = Engine.Model.apple.isAvailable ? .apple : .whistle
            let m = Engine.Model(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? fallback
            return m.isAvailable ? m : .whistle
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "model"); NotificationCenter.default.post(name: changed, object: nil) }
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
            NotificationCenter.default.post(name: changed, object: nil)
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
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// true: one press starts and another stops. false: hold while speaking.
    static var toggleMode: Bool {
        get { UserDefaults.standard.bool(forKey: "toggleMode") }
        set { UserDefaults.standard.set(newValue, forKey: "toggleMode"); NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// The engine isn't shut down when idle (idleMinutes == 0, see Engine).
    static var keepModelLoaded: Bool {
        get { (UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3) == 0 }
        set { UserDefaults.standard.set(newValue ? 0 : 3, forKey: "idleMinutes"); NotificationCenter.default.post(name: changed, object: nil) }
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
            NotificationCenter.default.post(name: changed, object: nil)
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
            NotificationCenter.default.post(name: changed, object: nil)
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
        set { UserDefaults.standard.set(newValue, forKey: "insertDirectly") }
    }

    /// Daily background check for a new version (on by default). See `Updater`.
    static var checkForUpdates: Bool {
        get { UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "checkForUpdates") }
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch { NSSound.beep() }
        }
    }
}

/// Standard macOS "About" panel with author and GitHub link.
enum About {
    static let author = "Gotzon Zabala"
    static let github = URL(string: "https://github.com/gotzonza")!

    static func show() {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(
            string: L("Local dictation with Apple SpeechAnalyzer or Whistle (Cactus Compute).") + "\n" + String(format: L("Made by %@"), author) + "\n",
            attributes: [.font: small, .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
        credits.append(NSAttributedString(
            string: "github.com/gotzonza",
            attributes: [.font: small, .link: github, .paragraphStyle: para]))

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© 2026 \(author)",
        ])
    }
}

/// Localized text: the key is the English text (fallback if there is no translation).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
