import AppKit
import SilboCore
import SwiftUI

/// First-launch walkthrough: welcome, microphone, accessibility, language and model, try it, done.
struct OnboardingView: View {
    enum Step: Int, CaseIterable { case welcome, microphone, accessibility, model, tryIt, ready }

    @StateObject private var model = SettingsModel()
    @StateObject private var permissions = Permissions()
    @StateObject private var preparer = ModelPreparer()
    @State private var step: Step = .welcome
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            StepDots(current: step.rawValue, count: Step.allCases.count)
                .padding(.top, 18)
            Spacer(minLength: 12)
            Group {
                switch step {
                case .welcome: welcome
                case .microphone: microphone
                case .accessibility: accessibility
                case .model: modelStep
                case .tryIt: TryItStep(shortcut: model.shortcut, toggleMode: $model.toggleMode, next: { go(.ready) })
                case .ready: ready
                }
            }
            .frame(maxWidth: 440)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)
            Spacer(minLength: 12)
            PrivacyFooter().padding(.bottom, 18)
        }
        .frame(width: 600, height: 500)
        .onChange(of: permissions.microphone) { _, granted in if granted, step == .microphone { go(.accessibility) } }
        .onChange(of: permissions.accessibility) { _, granted in if granted, step == .accessibility { go(.model) } }
    }

    private func go(_ next: Step) {
        withAnimation(.easeInOut(duration: 0.3)) { step = next }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 14) {
            AppIconView(size: 104)
            Text(L("Welcome to Silbo")).font(.largeTitle.bold())
            Text(L("Hold a shortcut, speak, release: your words appear wherever you're typing. Everything stays on your Mac, and Silbo uses about 15 MB of memory while it waits."))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button(L("Get Started")) { go(permissions.microphone ? (permissions.accessibility ? .model : .accessibility) : .microphone) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
        }
    }

    private var microphone: some View {
        StepLayout(title: L("Let Silbo hear you"), subtitle: L("Silbo only listens while you dictate.")) {
            PermissionCard(icon: "mic", title: L("Microphone"),
                           detail: L("macOS asks once. The audio is transcribed on this Mac and never sent anywhere."),
                           granted: permissions.microphone, action: permissions.requestMicrophone)
        } footer: {
            Button(L("Continue")) { go(.accessibility) }
                .disabled(!permissions.microphone)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var accessibility: some View {
        StepLayout(title: L("Let Silbo type for you"),
                   subtitle: L("To paste your words into other apps, macOS needs you to allow Silbo in System Settings. Silbo shows you where.")) {
            PermissionCard(icon: "character.cursor.ibeam", title: L("Paste into apps"),
                           detail: L("Silbo only sends the paste keystroke. It never reads your screen."),
                           granted: permissions.accessibility, action: permissions.requestAccessibility)
        } footer: {
            HStack {
                Button(L("Skip for Now")) { go(.model) }
                    .buttonStyle(.borderless)
                Button(L("Continue")) { go(.model) }
                    .disabled(!permissions.accessibility)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var modelStep: some View {
        StepLayout(title: L("Choose your language"),
                   subtitle: modelNote) {
            VStack(spacing: 0) {
                SettingRow(icon: "globe", title: L("Language")) {
                    Picker("", selection: $model.language) {
                        ForEach(model.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(12)
                Divider()
                HStack(spacing: 10) {
                    switch preparer.state {
                    case .idle, .working:
                        ProgressView().controlSize(.small)
                        Text(L("Preparing the speech model… the first time it may take a minute."))
                    case .ready:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(L("Ready to dictate."))
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(L("Couldn't prepare it now. Silbo will try again on your first dictation."))
                    }
                    Spacer()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
        } footer: {
            Button(L("Continue")) { go(.tryIt) }
                .disabled(preparer.state == .working || preparer.state == .idle)
                .keyboardShortcut(.defaultAction)
        }
        .onAppear { preparer.prepare(language: model.language) }
        .onChange(of: model.language) { _, lang in preparer.prepare(language: lang) }
    }

    private var modelNote: String {
        switch model.model {
        case .apple: L("Silbo uses Apple's speech model. It downloads once per language and is shared with macOS dictation.")
        case .whistle: L("Silbo uses Whistle, a 17 MB model that comes built in.")
        case .tinyasr: L("Silbo uses TinyASR. It downloads 30–40 MB for each group of languages.")
        }
    }

    private var ready: some View {
        VStack(spacing: 14) {
            AppIconView(size: 88)
            Text(L("Silbo is ready")).font(.largeTitle.bold())
            HStack(spacing: 6) {
                Text(model.toggleMode ? L("Press") : L("Hold"))
                Keycaps(shortcut: model.shortcut)
                Text(model.toggleMode ? L("anywhere to start and stop.") : L("anywhere, then talk."))
            }
            .foregroundStyle(.secondary)
            Label(L("Lives quietly in your menu bar"), systemImage: "menubar.rectangle")
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(.quaternary.opacity(0.6)))
            Toggle(L("Open Silbo when your Mac starts"), isOn: $model.launchAtLogin)
                .toggleStyle(.switch)
                .padding(.top, 6)
            Button(L("Start Using Silbo"), action: onFinish)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 6)
        }
    }
}

// MARK: Pieces

private struct StepLayout<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(title).font(.title.bold())
                Text(subtitle).multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
            content()
            footer().controlSize(.large)
        }
    }
}

private struct PermissionCard: View {
    let icon: String
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        SettingRow(icon: icon, title: title, subtitle: detail) {
            PermissionButton(granted: granted, action: action)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 0.5))
    }
}

private struct StepDots: View {
    let current: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: i == current ? 18 : 6, height: 6)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: current)
    }
}

/// The user tries the real thing: the menu bar app dictates and pastes into this text box.
private struct TryItStep: View {
    let shortcut: Shortcut
    @Binding var toggleMode: Bool
    let next: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        StepLayout(title: L("Try it"),
                   subtitle: toggleMode ? L("Press the shortcut, say a sentence, and press it again.")
                                        : L("Hold the shortcut, say a sentence, and let go.")) {
            VStack(spacing: 12) {
                Picker("", selection: $toggleMode) {
                    Text(L("Hold to talk")).tag(false)
                    Text(L("Press to start and stop")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Keycaps(shortcut: shortcut).scaleEffect(1.3).padding(.vertical, 4)
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(L("Your words will appear here."))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .focused($focused)
            }
        } footer: {
            HStack {
                if text.isEmpty {
                    Button(L("Skip")) { next() }.buttonStyle(.borderless)
                } else {
                    Label(L("That's it!"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Button(L("Continue"), action: next)
                    .disabled(text.isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { focused = true }
        .onChange(of: toggleMode) { _, _ in focused = true }   // keep the box ready for the paste
    }
}

/// Downloads/loads the speech model for a language during onboarding with its own short-lived engine,
/// by transcribing a second of silence (Apple's model downloads its assets on the first request).
final class ModelPreparer: ObservableObject {
    enum State { case idle, working, ready, failed }
    @Published private(set) var state = State.idle
    private var generation = 0
    private var engine: Engine?

    func prepare(language: String) {
        generation += 1
        let mine = generation
        state = .working
        let engine = self.engine ?? Engine()
        self.engine = engine
        DispatchQueue.global(qos: .userInitiated).async {
            // TinyASR: the menu bar app is downloading the model.
            let deadline = Date().addingTimeInterval(180)
            while Settings.model == .tinyasr, !TinyASRStore.isInstalled(for: language), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.5)
            }
            engine.beginDictation()
            let text = engine.transcribeNow(Audio([Float](repeating: 0, count: 16000)), language: language)
            engine.endFile()
            DispatchQueue.main.async {
                guard mine == self.generation else { return }
                self.state = text == nil ? .failed : .ready
            }
        }
    }

    deinit { engine?.shutdown() }
}
