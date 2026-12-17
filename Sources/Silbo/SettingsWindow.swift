import AppKit
import AVFoundation
import ServiceManagement

/// Ventana de ajustes nativa (AppKit puro: sin SwiftUI para no sumar memoria).
final class SettingsWindow: NSWindowController, NSWindowDelegate {
    private let languagePopup = NSPopUpButton()
    private let modelPopup = NSPopUpButton()
    private let cleanupPopup = NSPopUpButton()
    private let loginCheckbox = NSButton(checkboxWithTitle: L("Open Silbo at login"), target: nil, action: nil)
    private let modePopup = NSPopUpButton()
    private let shortcutRecorder = ShortcutRecorder()
    private let readRecorder = ShortcutRecorder()
    private let keepLoadedCheckbox = NSButton(checkboxWithTitle: L("Keep the model always loaded"), target: nil, action: nil)
    private let micStatus = NSTextField(labelWithString: "")
    private let axStatus = NSTextField(labelWithString: "")

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 10),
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

    // MARK: Construcción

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
        for c in TextCleanup.allCases {
            cleanupPopup.addItem(withTitle: c.name)
            cleanupPopup.lastItem?.representedObject = c.rawValue
            cleanupPopup.lastItem?.isEnabled = c.isAvailable
        }
        cleanupPopup.target = self
        cleanupPopup.action = #selector(pickCleanup)
        let cleanupNote = NSTextField(wrappingLabelWithString: L("Basic removes filler words and repeats. With AI also fixes self-corrections and punctuation using Apple Intelligence (macOS 26), and adds about a second."))
        cleanupNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        cleanupNote.textColor = .secondaryLabelColor
        cleanupNote.preferredMaxLayoutWidth = 280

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
        keepLoadedNote.preferredMaxLayoutWidth = 280
        let micButton = NSButton(title: L("Open…"), target: self, action: #selector(openMicSettings))
        let axButton = NSButton(title: L("Open…"), target: self, action: #selector(openAccessibilitySettings))

        let grid = NSGridView(views: [
            [label(L("Model:")), modelPopup],
            [NSGridCell.emptyContentView, modelNote],
            [label(L("Language:")), languagePopup],
            [label(L("Cleanup:")), cleanupPopup],
            [NSGridCell.emptyContentView, cleanupNote],
            [label(L("Shortcut:")), row(shortcutRecorder, resetShortcut)],
            [label(L("Dictate:")), modePopup],
            [NSGridCell.emptyContentView, label(L("Esc cancels the recording."), small: true)],
            [label(L("Read aloud:")), row(readRecorder, resetRead)],
            [NSGridCell.emptyContentView, label(L("Reads the selected text. Press again or Esc to stop."), small: true)],
            [NSGridCell.emptyContentView, keepLoadedCheckbox],
            [NSGridCell.emptyContentView, keepLoadedNote],
            [NSGridCell.emptyContentView, loginCheckbox],
            [label(L("Microphone:")), row(micStatus, micButton)],
            [label(L("Accessibility:")), row(axStatus, axButton)],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.row(at: 1).bottomPadding = 8
        grid.row(at: 4).bottomPadding = 8
        grid.row(at: 7).bottomPadding = 8
        grid.row(at: 9).bottomPadding = 8
        grid.row(at: 11).bottomPadding = 8
        grid.row(at: 12).bottomPadding = 8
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
            content.widthAnchor.constraint(equalToConstant: 420),
        ])
        window?.contentView = content
    }

    private func label(_ s: String, small: Bool = false) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        if small {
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

    // MARK: Estado

    private func refresh() {
        let lang = Settings.language
        languagePopup.removeAllItems()   // los idiomas dependen del motor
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
        micStatus.stringValue = Recorder.hasMicAccess ? L("✓ Granted") : L("Not granted")
        axStatus.stringValue = Paster.canPaste ? L("✓ Granted") : L("Not granted")
    }

    @objc private func pickLanguage() {
        Settings.language = languagePopup.selectedItem?.representedObject as? String ?? "es"
    }

    @objc private func pickModel() {
        Settings.model = Engine.Model(rawValue: modelPopup.selectedItem?.representedObject as? String ?? "") ?? .whistle
        refresh()   // la lista de idiomas cambia con el motor
    }

    @objc private func pickCleanup() {
        Settings.cleanup = TextCleanup(rawValue: cleanupPopup.selectedItem?.representedObject as? String ?? "") ?? .off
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

    @objc private func toggleKeepLoaded() { Settings.keepModelLoaded = keepLoadedCheckbox.state == .on }

    @objc private func toggleLogin() {
        Settings.launchAtLogin = loginCheckbox.state == .on
        refresh()
    }

    @objc private func openMicSettings() {
        // Sin decidir: macOS solo muestra el diálogo si se pide; en Ajustes ni siquiera aparece la app.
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

/// Preferencias compartidas entre el menú y la ventana de ajustes.
enum Settings {
    static var language: String {
        get {
            // Uno que el motor actual no tiene (tailandés al pasar a Whistle) se queda guardado para cuando
            // se vuelva a Apple, pero mientras tanto se dicta en español.
            let l = UserDefaults.standard.string(forKey: "language") ?? "es"
            return Engine.languages.contains { $0.code == l } ? l : "es"
        }
        set { UserDefaults.standard.set(newValue, forKey: "language") }
    }

    static let changed = Notification.Name("silbo.settingsChanged")

    /// Limpieza del texto antes de pegarlo (desactivada por defecto).
    static var cleanup: TextCleanup {
        get {
            let c = TextCleanup(rawValue: UserDefaults.standard.string(forKey: "cleanup") ?? "") ?? .off
            return c.isAvailable ? c : .basic
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cleanup") }
    }

    /// Motor de transcripción: Apple si el macOS lo tiene (mucho más preciso), si no Whistle.
    static var model: Engine.Model {
        get {
            let fallback: Engine.Model = Engine.Model.apple.isAvailable ? .apple : .whistle
            let m = Engine.Model(rawValue: UserDefaults.standard.string(forKey: "model") ?? "") ?? fallback
            return m.isAvailable ? m : .whistle
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "model"); NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// Atajo global para dictar (por defecto ⌃⌥Espacio).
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

    /// Atajo global para leer en voz alta el texto seleccionado (por defecto ⌃⌥⇧Espacio).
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

    /// true: una pulsación empieza y otra para. false: mantener pulsado mientras se habla.
    static var toggleMode: Bool {
        get { UserDefaults.standard.bool(forKey: "toggleMode") }
        set { UserDefaults.standard.set(newValue, forKey: "toggleMode"); NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// El motor no se cierra por inactividad (idleMinutes == 0, ver Engine).
    static var keepModelLoaded: Bool {
        get { (UserDefaults.standard.object(forKey: "idleMinutes") as? Int ?? 3) == 0 }
        set { UserDefaults.standard.set(newValue ? 0 : 3, forKey: "idleMinutes"); NotificationCenter.default.post(name: changed, object: nil) }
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

/// Panel "Acerca de" estándar de macOS con autor y enlace a GitHub.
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

/// Texto localizado: la clave es el texto en inglés (fallback si no hay traducción).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }
