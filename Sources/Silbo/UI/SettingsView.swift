import AppKit
import SilboCore
import SwiftUI

/// Settings window: a sidebar of sections and grouped rows, like System Settings.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general, dictation, vocabulary, readAloud, about
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: L("General")
            case .dictation: L("Dictation")
            case .vocabulary: L("Vocabulary")
            case .readAloud: L("Read Aloud")
            case .about: L("About")
            }
        }

        var icon: String {
            switch self {
            case .general: "gearshape"
            case .dictation: "waveform"
            case .vocabulary: "character.book.closed"
            case .readAloud: "speaker.wave.2"
            case .about: "info.circle"
            }
        }
    }

    @StateObject private var model = SettingsModel()
    @StateObject private var permissions = Permissions()
    @State private var section: Section? = UIProcess.requestedSection.flatMap(Section.init(rawValue:)) ?? .general

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { s in
                Label(s.title, systemImage: s.icon).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 190, max: 220)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            Group {
                switch section ?? .general {
                case .general: GeneralPane(model: model, permissions: permissions)
                case .dictation: DictationPane(model: model)
                case .vocabulary: VocabularyPane(model: model)
                case .readAloud: ReadAloudPane(model: model)
                case .about: AboutPane()
                }
            }
            .navigationTitle((section ?? .general).title)
        }
        .frame(minWidth: 720, minHeight: 520)
        .onReceive(NotificationCenter.default.publisher(for: UIAppDelegate.showSection)) { note in
            if let s = (note.object as? String).flatMap(Section.init(rawValue:)) { section = s }
        }
    }
}

private struct SidebarFooter: View {
    var body: some View {
        HStack {
            Text("Silbo \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .foregroundStyle(.secondary)
            Spacer()
            Button(L("Quit Silbo")) {
                IPC.post(.quitSilbo)
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: General

private struct GeneralPane: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var permissions: Permissions

    var body: some View {
        Form {
            if !permissions.allGranted {
                Section(L("Permissions needed")) {
                    if !permissions.microphone {
                        SettingRow(icon: "mic", title: L("Microphone"),
                                   subtitle: L("Silbo can't record until microphone access is allowed.")) {
                            PermissionButton(granted: false, action: permissions.requestMicrophone)
                        }
                    }
                    if !permissions.accessibility {
                        SettingRow(icon: "character.cursor.ibeam", title: L("Accessibility"),
                                   subtitle: L("Needed to paste the text where you type. Until then it's left on the clipboard.")) {
                            PermissionButton(granted: false, action: permissions.requestAccessibility)
                        }
                    }
                }
            }

            Section {
                SettingRow(icon: "keyboard", title: L("Dictation shortcut"), subtitle: L("Esc cancels the recording.")) {
                    ShortcutField(shortcut: model.shortcut, taken: [model.readShortcut]) { model.shortcut = $0 }
                    Button(L("Reset")) { model.shortcut = .default }
                        .controlSize(.small)
                        .disabled(model.shortcut == .default)
                }
                SettingRow(icon: "hand.tap", title: L("Shortcut mode")) {
                    Picker("", selection: $model.toggleMode) {
                        Text(L("Hold to talk")).tag(false)
                        Text(L("Press to start and stop")).tag(true)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow(icon: "globe", title: L("Language")) {
                    Picker("", selection: $model.language) {
                        ForEach(model.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow(icon: "waveform.badge.mic", title: L("Speech model"),
                           subtitle: modelNote) {
                    Picker("", selection: $model.model) {
                        ForEach(Engine.Model.allCases, id: \.self) { m in
                            Text(m.name).tag(m).disabled(!m.isAvailable)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                if model.model == .tinyasr { TinyASRDownloadRow(language: model.language) }
            }

            Section {
                SettingRow(icon: "power", title: L("Open Silbo at login")) {
                    Toggle("", isOn: $model.launchAtLogin).labelsHidden().toggleStyle(.switch)
                }
                SettingRow(icon: "arrow.triangle.2.circlepath", title: L("Check for updates automatically"),
                           subtitle: L("Once a day. Apart from downloading models, it's the only time Silbo connects to the internet.")) {
                    Toggle("", isOn: $model.checkForUpdates).labelsHidden().toggleStyle(.switch)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var modelNote: String {
        switch model.model {
        case .apple: L("Downloads once per language, shared with macOS dictation.")
        case .whistle: L("17 MB, built in. Spanish, English, German, French, Italian, Dutch and Polish.")
        case .tinyasr: String(format: L("%d languages. Downloads 30–40 MB for each group of languages."), model.languages.count)
        }
    }
}

/// State of the TinyASR model for the chosen language, while it isn't downloaded. The menu bar app does the
/// download (as soon as the model or the language is picked); this only watches the files.
private struct TinyASRDownloadRow: View {
    let language: String
    @State private var installed = true
    @State private var progress = 0.0
    @State private var failed = false
    @State private var failure: NSObjectProtocol?
    private let tick = Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if !installed {
                HStack(spacing: 10) {
                    if failed {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(L("Couldn't download TinyASR"))
                        Spacer()
                        Button(L("Try Again")) { failed = false; IPC.post(.downloadModel) }.controlSize(.small)
                    } else {
                        Text(L("Downloading TinyASR…"))
                        ProgressView(value: progress)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                EmptyView()
            }
        }
        .onAppear {
            refresh()
            failure = IPC.observe(.modelDownloadFailed) { failed = true }
        }
        .onDisappear { failure.map(DistributedNotificationCenter.default().removeObserver) }
        .onChange(of: language) { _, _ in failed = false; refresh() }
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        installed = TinyASRStore.isInstalled(for: language)
        if !installed { progress = TinyASRStore.progress(for: language) }
    }
}

// MARK: Dictation

private struct DictationPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                SettingRow(icon: "wand.and.stars", title: L("Cleanup"), subtitle: cleanupNote) {
                    Picker("", selection: $model.cleanup) {
                        ForEach(CleanupMode.allCases, id: \.self) { c in
                            Text(c.name).tag(c).disabled(!c.isAvailable)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Cleanup runs on your Mac too. With AI uses Apple Intelligence's on-device model and falls back to Basic if it isn't available."))
                    if let reason = CleanupMode.aiUnavailableReason { Text(reason) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            Section {
                SettingRow(icon: "doc.on.clipboard", title: L("Insert text without using the clipboard"),
                           subtitle: L("Types the text through Accessibility, so the clipboard and clipboard managers are left alone. Apps that don't support it get a normal paste.")) {
                    Toggle("", isOn: $model.insertDirectly).labelsHidden().toggleStyle(.switch)
                }
                SettingRow(icon: "memorychip", title: L("Keep the model always loaded"),
                           subtitle: L("Keeps the speech engine running between dictations, so it never has to start up again. Uses about 6 MB more memory with Apple's model, 40 MB with Whistle, 60–100 MB with TinyASR.")) {
                    Toggle("", isOn: $model.keepModelLoaded).labelsHidden().toggleStyle(.switch)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var cleanupNote: String {
        switch model.cleanup {
        case .off: L("The text is pasted exactly as transcribed.")
        case .basic: L("Removes filler words (um, eh…) and accidental repeats. Instant.")
        case .ai: L("Also drops self-corrections and fixes punctuation. Adds about a second.")
        }
    }
}

// MARK: Vocabulary

private struct VocabularyPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ForEach(model.words.indices, id: \.self) { i in
                    HStack {
                        TextField("", text: Binding(get: { model.words.indices.contains(i) ? model.words[i] : "" },
                                                    set: { if model.words.indices.contains(i) { model.words[i] = $0 } }),
                                  prompt: Text("Kubernetes"))
                            .leadingField()
                        RemoveButton { model.words.remove(at: i) }
                    }
                }
                Button { model.words.append("") } label: { Label(L("Add Word"), systemImage: "plus") }
                    .buttonStyle(.borderless)
            } header: {
                Text(L("Words to recognize"))
            } footer: {
                Text(L("Names, brands and jargon. Whistle and the languages Apple transcribes with its dictation model use them; Apple's newer model (Spanish, English, French…) ignores them for now, so use replacements there. TinyASR ignores them too."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach($model.replacements) { $row in
                    HStack(spacing: 8) {
                        TextField("", text: $row.from, prompt: Text("silvo")).leadingField()
                        Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                        TextField("", text: $row.to, prompt: Text("Silbo")).leadingField()
                        RemoveButton { model.replacements.removeAll { $0.id == row.id } }
                    }
                }
                Button { model.replacements.append(.init()) } label: { Label(L("Add Replacement"), systemImage: "plus") }
                    .buttonStyle(.borderless)
            } header: {
                Text(L("Replacements"))
            } footer: {
                Text(L("Changes a word or phrase every time it appears in a dictation. Whole words, any case."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private extension View {
    /// In a grouped Form an unlabeled TextField is right-aligned like a value; these are list entries.
    func leadingField() -> some View {
        textFieldStyle(.plain)
            .labelsHidden()
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.borderless)
            .help(L("Remove"))
    }
}

// MARK: Read aloud

private struct ReadAloudPane: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                SettingRow(icon: "keyboard", title: L("Read aloud shortcut"),
                           subtitle: L("Reads the selected text with the system voices. Press again or Esc to stop.")) {
                    ShortcutField(shortcut: model.readShortcut, taken: [model.shortcut]) { model.readShortcut = $0 }
                    Button(L("Reset")) { model.readShortcut = .defaultRead }
                        .controlSize(.small)
                        .disabled(model.readShortcut == .defaultRead)
                }
            } footer: {
                Text(L("The voice is picked from the language of the text. Better voices can be downloaded in System Settings › Accessibility › Spoken Content."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: About

private struct AboutPane: View {
    @State private var memory = Self.menuBarMemory()
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    AppIconView(size: 88)
                    Text("Silbo").font(.title.bold())
                    Text(String(format: L("Version %@"), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"))
                        .foregroundStyle(.secondary)
                    Text(L("Private, on-device dictation that barely touches your RAM."))
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            Section {
                SettingRow(icon: "memorychip", title: L("Memory in use right now"),
                           subtitle: L("The menu bar app plus the speech engine, if it's running. This window runs separately and frees its memory when you close it.")) {
                    Text(String(format: L("%.0f MB"), memory)).monospacedDigit().foregroundStyle(.secondary)
                }
                SettingRow(icon: "arrow.down.circle", title: L("Updates")) {
                    Button(L("Check for Updates…")) { IPC.post(.checkForUpdates) }
                }
            }

            Section {
                Link(destination: URL(string: "https://github.com/gotzonza/silbo")!) {
                    SettingRow(icon: "chevron.left.forwardslash.chevron.right", title: L("Source code on GitHub")) {
                        Image(systemName: "arrow.up.right").foregroundStyle(.tertiary)
                    }
                }
                Link(destination: URL(string: "https://github.com/gotzonza/silbo/issues/new/choose")!) {
                    SettingRow(icon: "ladybug", title: L("Report a problem or suggest an idea")) {
                        Image(systemName: "arrow.up.right").foregroundStyle(.tertiary)
                    }
                }
            } footer: {
                Text(String(format: L("Made by %@. MIT License."), About.author))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in memory = Self.menuBarMemory() }
    }

    /// Memory of the menu bar app (this window's parent process) and its speech engine.
    static func menuBarMemory() -> Double {
        let parent = getppid()
        var total = footprintMB(pid: parent)
        // The engine is a child of the menu bar app.
        let size = proc_listchildpids(parent, nil, 0)
        if size > 0 {
            var pids = [pid_t](repeating: 0, count: Int(size))
            let n = proc_listchildpids(parent, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            for pid in pids.prefix(Int(n)) where pid != getpid() && pid > 0 { total += footprintMB(pid: pid) }
        }
        return total
    }
}
