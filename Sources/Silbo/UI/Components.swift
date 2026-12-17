import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI

// Building blocks shared by the settings window and the onboarding (UI process only).

/// A key drawn like a physical keycap.
struct Keycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
            )
    }
}

struct Keycaps: View {
    let shortcut: Shortcut

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(shortcut.parts.enumerated()), id: \.offset) { Keycap(label: $0.element) }
        }
    }
}

/// A settings row: SF Symbol, title, optional explanation underneath, and the control on the right.
struct SettingRow<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

/// Permission states the UI cares about, polled because macOS sends no notification when they change.
final class Permissions: ObservableObject {
    @Published private(set) var microphone = Recorder.hasMicAccess
    @Published private(set) var accessibility = Paster.canPaste
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    deinit { timer?.invalidate() }

    var allGranted: Bool { microphone && accessibility }

    func refresh() {
        if microphone != Recorder.hasMicAccess { microphone = Recorder.hasMicAccess }
        if accessibility != Paster.canPaste { accessibility = Paster.canPaste }
    }

    func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Recorder.requestAccess { [weak self] _ in self?.refresh() }
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
    }

    func requestAccessibility() {
        Paster.askForAccessibility()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

/// "Allow" button that turns into a green check once the permission is granted.
struct PermissionButton: View {
    let granted: Bool
    let action: () -> Void

    var body: some View {
        if granted {
            Label(L("Allowed"), systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.green)
        } else {
            Button(L("Allow"), action: action)
                .buttonStyle(.borderedProminent)
        }
    }
}

/// Shows a shortcut as keycaps; click it, type a new combination and it is saved. Esc cancels.
/// While typing, the menu bar app releases its global shortcuts so the current one can be typed again.
struct ShortcutField: View {
    let shortcut: Shortcut
    /// Shortcuts of Silbo's other actions, which can't be reused.
    var taken: [Shortcut] = []
    let onChange: (Shortcut) -> Void

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: toggle) {
            Group {
                if recording {
                    Text(L("Type shortcut…"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 22)
                        .padding(.horizontal, 8)
                } else {
                    Keycaps(shortcut: shortcut)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Click and type a new shortcut"))
        .onDisappear(perform: stop)
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        recording = true
        IPC.post(.shortcutRecordingBegan)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == kVK_Escape,
               event.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: [.control, .option, .command, .shift]) {
                stop()
                return nil
            }
            // Give the menu bar app a moment to release its shortcut before checking availability.
            guard let s = Shortcut(event: event), !taken.contains(s), HotKey.isAvailable(s) else {
                NSSound.beep()
                return nil
            }
            onChange(s)
            stop()
            return nil
        }
    }

    private func stop() {
        guard recording || monitor != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        IPC.post(.shortcutRecordingEnded)
    }
}

/// The app icon at a given size.
struct AppIconView: View {
    var size: CGFloat = 96

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
    }
}

/// "Silbo hears you on this Mac. Your voice never leaves it."
struct PrivacyFooter: View {
    var body: some View {
        Label(L("Silbo hears you on this Mac. Your voice never leaves it."), systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}
