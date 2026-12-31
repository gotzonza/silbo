import SilboCore
import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let engine = Engine()
    private let recorder = Recorder()
    private let overlay = Overlay()
    private var hotKey: HotKey?
    private var escKey: HotKey?   // only registered while recording or reading
    private var readHotKey: HotKey?
    private let speaker = Speaker()
    /// From the moment reading the selection is requested until the speech ends (includes the time spent copying it).
    private var reading = false
    private var busy = false
    private var segmenter = Segmenter()
    /// While recording: warns in the pill when `warnSeconds` remain before the recording limit.
    private var countdown: Timer?
    private static let warnSeconds = 120

    private let stateItem = NSMenuItem()
    private let toggleItem = NSMenuItem()
    private let memoryItem = NSMenuItem()
    private let loginItem = NSMenuItem()
    private let cancelItem = NSMenuItem()
    private let lastItem = NSMenuItem()
    private let readItem = NSMenuItem()
    private let fileItem = NSMenuItem()
    /// File transcription in progress (blocks dictation: they share the engine) and its progress (0…100).
    private var fileJob: FileTranscriber?
    private var filePercent = 0
    /// Recent dictations (in memory only), in case the paste didn't reach the app or you need one again.
    private var history = DictationHistory()
    private var lastText: String? { history.items.first }
    private let historyItem = NSMenuItem()
    private let historyMenu = NSMenu()
    private let updater = Updater()
    private let downloader = TinyASRDownloader()
    private let languageMenu = NSMenu()
    private let modelMenu = NSMenu()
    private var activeModel = Settings.model
    private var flashID = 0   // the latest `flash` message is the only one that clears itself

    private var language: String {
        get { Settings.language }
        set { Settings.language = newValue }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.removeObject(forKey: "whisperMode")   // setting from an old version
        buildMenu()
        setIcon(.idle)
        installDropTarget()
        signal(SIGPIPE, SIG_IGN)   // writing to a dead engine must not kill the app
        registerHotKey()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsChanged), name: Settings.changed, object: nil)
        // Messages from the settings/onboarding process (see UIProcess).
        IPC.observe(.settingsChanged) { NotificationCenter.default.post(name: Settings.changed, object: nil) }
        IPC.observe(.shortcutRecordingBegan) { [weak self] in self?.unregisterHotKey() }
        IPC.observe(.shortcutRecordingEnded) { [weak self] in self?.registerHotKey() }
        IPC.observe(.checkForUpdates) { [weak self] in self?.updater.checkForUpdates(nil) }
        IPC.observe(.quitSilbo) { NSApp.terminate(nil) }
        IPC.observe(.downloadModel) { [weak self] in self?.prepareModel() }
        downloader.onEnd = { [weak self] ok in
            guard let self else { return }
            if ok {
                self.flash(L("TinyASR is ready"))
                self.prepareModel()
            } else {
                self.flash(L("Couldn't download TinyASR"))
                IPC.post(.modelDownloadFailed)
            }
        }
        prepareModel()
        speaker.onFinish = { [weak self] in self?.stopReading() }
        if !Settings.onboarded { UIProcess.open(.onboarding) }
        watchForAccessibility()
    }

    @objc private func settingsChanged() {
        if Settings.model != activeModel, !recorder.isRecording, !busy, fileJob == nil {
            activeModel = Settings.model
            engine.shutdown()   // the next dictation starts the new engine
        }
        prepareModel()
        if !Settings.keepModelLoaded { engine.scheduleIdle() }
        if hotKey != nil, hotKey?.shortcut != Settings.shortcut || readHotKey?.shortcut != Settings.readShortcut {
            registerHotKey()
        }
    }

    /// Downloads the TinyASR model of the chosen language if it's missing (and drops a download no longer
    /// wanted); otherwise, loads the model if it has to stay loaded.
    private func prepareModel() {
        if Settings.model == .tinyasr, !TinyASRStore.isInstalled(for: language) {
            downloader.start(language)
        } else {
            if Settings.model != .tinyasr { downloader.cancel() }
            if Settings.keepModelLoaded { engine.warmUp() }
        }
    }

    /// false, saying so, while the TinyASR model for `language` isn't here yet (its download starts if needed).
    private func modelIsReady(for language: String) -> Bool {
        guard Settings.model == .tinyasr, !TinyASRStore.isInstalled(for: language) else { return true }
        downloader.start(language)
        flash(downloadStatus(language))
        return false
    }

    private func downloadStatus(_ language: String) -> String {
        L("Downloading TinyASR…") + " " + String(format: L("%d%%"), Int(TinyASRStore.progress(for: language) * 100))
    }

    /// Shortcuts with fn need Accessibility (see HotKey). Until it's granted, look every couple of seconds
    /// and register them as soon as it is.
    private func watchForAccessibility() {
        guard !Accessibility.isTrusted else { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard Accessibility.isTrusted else { return }
            timer.invalidate()
            Log.dictation.info("Accessibility granted; registering the shortcuts again")
            self?.registerHotKey()
        }
    }

    @objc private func registerHotKey() {
        hotKey = nil   // release the previous one before registering the new one
        readHotKey = nil
        // Without Accessibility on macOS 27+ registering would only make macOS prompt for it at launch,
        // before the onboarding asks. `watchForAccessibility` registers them once it's granted.
        if HotKey.needsPermission(Settings.shortcut) { return }
        let hk = HotKey(Settings.shortcut)
        hk.onDown = { [weak self] in
            guard let self else { return }
            if Settings.toggleMode, self.recorder.isRecording { self.end() } else { self.begin() }
        }
        hk.onUp = { [weak self] in
            guard let self, !Settings.toggleMode else { return }
            self.end()
        }
        hotKey = hk

        readHotKey = nil
        let rk = HotKey(Settings.readShortcut)
        rk.onDown = { [weak self] in self?.toggleReading() }
        readHotKey = rk
    }

    /// While a new shortcut is being recorded in Settings, the current ones must not fire.
    @objc private func unregisterHotKey() {
        hotKey = nil
        readHotKey = nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        downloader.cancel()
        engine.shutdown()
        UIProcess.closeAll()
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        toggleItem.action = #selector(toggleFromMenu)
        toggleItem.target = self
        menu.addItem(toggleItem)
        cancelItem.title = L("Cancel Dictation")
        cancelItem.action = #selector(cancel)
        cancelItem.target = self
        menu.addItem(cancelItem)
        lastItem.title = L("Copy Last Transcription")
        lastItem.action = #selector(copyLast)
        lastItem.target = self
        menu.addItem(lastItem)
        historyItem.title = L("Recent Dictations")
        historyItem.submenu = historyMenu
        menu.addItem(historyItem)
        readItem.action = #selector(toggleReading)
        readItem.target = self
        menu.addItem(readItem)
        fileItem.action = #selector(fileFromMenu)
        fileItem.target = self
        menu.addItem(fileItem)
        menu.addItem(.separator())

        let langItem = NSMenuItem(title: L("Language"), action: nil, keyEquivalent: "")
        langItem.submenu = languageMenu
        menu.addItem(langItem)

        let modelItem = NSMenuItem(title: L("Model"), action: nil, keyEquivalent: "")
        modelMenu.autoenablesItems = false
        for m in Engine.Model.allCases {
            let it = NSMenuItem(title: m.name, action: #selector(pickModel(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
            it.isEnabled = m.isAvailable
            modelMenu.addItem(it)
        }
        modelItem.submenu = modelMenu
        menu.addItem(modelItem)

        loginItem.title = L("Open at Login")
        loginItem.action = #selector(toggleLogin)
        loginItem.target = self
        menu.addItem(loginItem)

        memoryItem.isEnabled = false
        menu.addItem(memoryItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: L("Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let aboutItem = NSMenuItem(title: L("About Silbo"), action: #selector(openAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        if updater.isAvailable {
            let updateItem = NSMenuItem(title: L("Check for Updates…"), action: #selector(Updater.checkForUpdates(_:)), keyEquivalent: "")
            updateItem.target = updater
            menu.addItem(updateItem)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit Silbo"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let hint = String(format: Settings.toggleMode ? L("Press %@ to dictate") : L("Hold %@ to dictate"),
                          Settings.shortcut.display)
        stateItem.title = recorder.isRecording ? L("Listening…") : (busy ? L("Transcribing…") : hint)
        if fileJob != nil { stateItem.title = L("Transcribing file…") + " " + String(format: L("%d%%"), filePercent) }
        if let l = downloader.language { stateItem.title = downloadStatus(l) }
        toggleItem.isHidden = fileJob != nil
        fileItem.title = fileJob != nil ? L("Cancel File Transcription") : L("Transcribe Audio File…")
        fileItem.isHidden = recorder.isRecording || busy
        cancelItem.isHidden = !recorder.isRecording
        lastItem.isHidden = lastText == nil
        historyItem.isHidden = history.items.count < 2
        historyMenu.removeAllItems()
        for (i, text) in history.items.enumerated() {
            let it = NSMenuItem(title: DictationHistory.menuTitle(text), action: #selector(copyFromHistory(_:)), keyEquivalent: "")
            it.target = self
            it.tag = i
            it.toolTip = String(text.prefix(500))
            historyMenu.addItem(it)
        }
        historyMenu.addItem(.separator())
        let clear = NSMenuItem(title: L("Clear History"), action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        historyMenu.addItem(clear)
        readItem.title = reading ? L("Stop Reading")
                                 : String(format: L("Read Selection Aloud (%@)"), Settings.readShortcut.display)
        readItem.isHidden = recorder.isRecording || busy
        toggleItem.title = recorder.isRecording ? L("Stop and Transcribe") : L("Start Dictation")
        // Languages depend on the engine: the list is rebuilt every time.
        languageMenu.removeAllItems()
        for l in Engine.languages {
            let it = NSMenuItem(title: l.name, action: #selector(pickLanguage(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = l.code
            it.state = l.code == language ? .on : .off
            languageMenu.addItem(it)
        }
        for it in modelMenu.items { it.state = (it.representedObject as? String) == Settings.model.rawValue ? .on : .off }
        loginItem.state = Settings.launchAtLogin ? .on : .off
        // The app plus the engine, if running (Apple's model lives in a separate system service).
        let engineMB = engine.enginePID.map { footprintMB(pid: $0) } ?? 0
        memoryItem.title = String(format: L("Memory: %.0f MB"), footprintMB() + engineMB)
    }

    @objc private func pickLanguage(_ sender: NSMenuItem) { language = sender.representedObject as? String ?? "es" }

    @objc private func pickModel(_ sender: NSMenuItem) {
        Settings.model = Engine.Model(rawValue: sender.representedObject as? String ?? "") ?? .whistle
    }

    @objc private func copyLast() {
        guard let lastText else { return }
        copy(lastText)
    }

    @objc private func copyFromHistory(_ sender: NSMenuItem) {
        guard history.items.indices.contains(sender.tag) else { return }
        copy(history.items[sender.tag])
    }

    @objc private func clearHistory() { history.clear() }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func toggleLogin() { Settings.launchAtLogin.toggle() }

    @objc private func openSettings() { UIProcess.open(.settings) }

    @objc private func openAbout() { UIProcess.open(.settings, section: "about") }

    @objc private func toggleFromMenu() { recorder.isRecording ? end() : begin() }

    private func setIcon(_ icon: StatusIcon) {
        statusItem.button?.image = icon.image
    }

    // MARK: Dictation

    private func begin() {
        guard !recorder.isRecording, !busy else { return }
        guard fileJob == nil else { flash(L("Wait for the file transcription to finish")); return }
        guard modelIsReady(for: language) else { return }
        stopReading()
        Recorder.requestAccess { [weak self] ok in
            guard let self else { return }
            guard ok else { self.flash(L("Microphone permission missing")); return }
            if !Paster.canPaste { Paster.askForAccessibility() }
            do {
                self.engine.beginDictation()
                self.recorder.onLevel = { [weak self] level in self?.overlay.push(level: level) }
                let lang = self.language
                self.segmenter = Segmenter()
                self.recorder.onChunk = { [weak self] chunk in
                    guard let self, let segment = self.segmenter.add(chunk) else { return }
                    Log.dictation.info("Segment closed: \(seconds(segment.count), privacy: .public)")
                    self.engine.feed(segment, language: lang)
                }
                self.recorder.onLimit = { [weak self] in
                    guard let self else { return }
                    self.end()
                    self.flash(String(format: L("Stopped at the %d-minute limit"), Recorder.maxSeconds / 60))
                }
                try self.recorder.start()
                self.setIcon(.recording)
                self.statusItem.button?.contentTintColor = .systemRed
                self.overlay.showListening()
                self.startCountdown()
                let esc = HotKey(keyCode: kVK_Escape, modifiers: 0)
                esc.onDown = { [weak self] in self?.cancel() }
                self.escKey = esc
            } catch { self.flash(L("Couldn't open the microphone")) }
        }
    }

    private func end() {
        guard recorder.isRecording else { return }
        overlay.showTranscribing()   // first thing: make it obvious right away that we stopped listening
        stopCountdown()
        let (count, all, unsent) = recorder.stop()
        let rest = segmenter.take() + unsent
        escKey = nil
        statusItem.button?.contentTintColor = nil
        guard count > 16000 * 3 / 10 else {   // < 0.3 s: ignore
            setIcon(.idle); overlay.hide(); engine.cancelStream(); engine.scheduleIdle(); return
        }
        busy = true
        setIcon(.busy)
        engine.finish(rest: rest, all: all, count: count, language: language) { [weak self] text in
            guard let self else { return }
            self.busy = false
            self.setIcon(.idle)
            self.overlay.hide()
            guard let text, !text.isEmpty else { Log.dictation.notice("Dictation produced no text"); return }
            self.history.add(text)
            if !Paster.paste(text) { self.flash(L("Copied: grant Accessibility access to paste")) }
        }
    }

    /// Discards the recording without transcribing.
    @objc private func cancel() {
        guard recorder.isRecording else { return }
        Log.dictation.info("Dictation cancelled")
        stopCountdown()
        _ = recorder.stop()
        engine.cancelStream()
        escKey = nil
        statusItem.button?.contentTintColor = nil
        setIcon(.idle)
        overlay.hide()
        engine.scheduleIdle()
    }

    // MARK: Read aloud

    @objc private func toggleReading() {
        if reading { stopReading(); return }
        guard !recorder.isRecording, !busy else { return }
        guard Paster.canPaste else {
            Paster.askForAccessibility()
            flash(L("Grant Accessibility access to read the selection"))
            return
        }
        reading = true
        Selection.read { [weak self] text in
            guard let self, self.reading else { return }   // stopped while copying
            let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { self.reading = false; self.flash(L("Select some text first")); return }
            do {
                try self.speaker.speak(text, fallbackLanguage: self.language)
            } catch Speaker.Failure.noVoice(let lang) {
                self.reading = false
                let name = Locale.current.localizedString(forLanguageCode: lang) ?? lang
                self.flash(String(format: L("No voice installed for %@"), name))
                return
            } catch { self.reading = false; return }
            self.overlay.showReading()
            let esc = HotKey(keyCode: kVK_Escape, modifiers: 0)
            esc.onDown = { [weak self] in self?.stopReading() }
            self.escKey = esc
        }
    }

    private func stopReading() {
        guard reading else { return }
        reading = false
        speaker.stop()
        escKey = nil
        if fileJob != nil { overlay.showTranscribingFile(percent: filePercent) } else { overlay.hide() }
    }

    // MARK: Files

    /// Finder > Open With > Silbo (or drag onto the app icon).
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        transcribeFile(url, language: language)
    }

    /// Dropping an audio or video file onto the menu bar icon transcribes it.
    private func installDropTarget() {
        guard let button = statusItem.button else { return }
        let drop = StatusDrop(frame: button.bounds)
        drop.canDrop = { [weak self] in
            guard let self else { return false }
            return !self.recorder.isRecording && !self.busy && self.fileJob == nil
        }
        drop.onDrop = { [weak self] url in
            guard let self else { return }
            self.transcribeFile(url, language: self.language)
        }
        button.addSubview(drop)
    }

    @objc private func fileFromMenu() {
        if let job = fileJob { cancelFile(job); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = false
        panel.message = L("Choose an audio or video file to transcribe")
        panel.prompt = L("Transcribe")
        // Language of the file, which may differ from the dictation language; starts with the one chosen in the menu.
        let popup = NSPopUpButton()
        for l in Engine.languages {
            popup.addItem(withTitle: l.name)
            popup.lastItem?.representedObject = l.code
            if l.code == language { popup.select(popup.lastItem) }
        }
        let label = NSTextField(labelWithString: L("Language:"))
        let accessory = NSStackView(views: [label, popup])
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        panel.accessoryView = accessory
        panel.isAccessoryViewDisclosed = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        transcribeFile(url, language: popup.selectedItem?.representedObject as? String ?? language)
    }

    private func transcribeFile(_ url: URL, language: String) {
        guard !recorder.isRecording, !busy else { return }
        guard fileJob == nil else { flash(L("Already transcribing a file")); return }
        guard modelIsReady(for: language) else { return }
        Log.dictation.info("Transcribing a file (\(url.pathExtension, privacy: .public), \(language, privacy: .public))")
        let job = FileTranscriber(engine: engine)
        fileJob = job
        filePercent = 0
        setIcon(.busy)
        if !reading { overlay.showTranscribingFile(percent: 0) }
        job.run(url, language: language, progress: { [weak self] fraction in
            guard let self, self.fileJob === job else { return }
            self.filePercent = Int(fraction * 100)
            if !self.reading { self.overlay.showTranscribingFile(percent: self.filePercent) }
        }, completion: { [weak self] result in
            guard let self, self.fileJob === job else { return }
            self.endFileJob()
            switch result {
            case .success(let transcript):
                self.history.add(transcript.text(timestamps: false))
                TranscriptWindow.show(transcript)
            case .failure(.noAudio):
                self.flash(L("That file has no audio"))
            case .failure(.unreadable):
                self.flash(L("Couldn't read that file"))
            }
        })
    }

    private func cancelFile(_ job: FileTranscriber) {
        Log.dictation.info("File transcription cancelled")
        job.cancel()
        endFileJob()
    }

    private func endFileJob() {
        fileJob = nil
        setIcon(.idle)
        if !reading { overlay.hide() }
        settingsChanged()   // in case the engine was changed in the meantime
    }

    private func startCountdown() {
        stopCountdown()
        var warned = false
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.recorder.isRecording else { return }
            let remaining = max(Recorder.maxSeconds - self.recorder.recordedSeconds, 0)
            guard remaining <= Self.warnSeconds else { return }
            if !warned {
                warned = true
                Log.dictation.notice("\(remaining, privacy: .public) s left until the recording limit")
            }
            self.overlay.showListening(remaining: remaining)
        }
        RunLoop.main.add(t, forMode: .common)
        countdown = t
    }

    private func stopCountdown() {
        countdown?.invalidate()
        countdown = nil
    }

    private func flash(_ message: String) {
        flashID += 1
        let id = flashID
        statusItem.button?.toolTip = message
        statusItem.button?.title = " " + message
        statusItem.length = NSStatusItem.variableLength
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard id == self.flashID else { return }   // a more recent message is still visible
            self.statusItem.button?.title = ""
            self.statusItem.button?.toolTip = nil
            self.statusItem.length = NSStatusItem.squareLength
        }
    }
}
