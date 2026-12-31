import AppKit

/// Messages between the menu bar app and the settings/onboarding process, as distributed notifications.
/// Each process ignores the ones it posted itself.
enum IPC {
    enum Message: String {
        case settingsChanged        // either side: re-read Settings
        case shortcutRecordingBegan // UI → menu bar: release the global shortcuts while one is being typed
        case shortcutRecordingEnded // UI → menu bar: register them again
        case checkForUpdates        // UI → menu bar (Sparkle lives there)
        case downloadModel          // UI → menu bar: try the TinyASR download again
        case modelDownloadFailed    // menu bar → UI
        case quitSilbo              // UI → menu bar
        case showSettings           // menu bar → UI, when it is already open
        case showOnboarding         // menu bar → UI
        case menuBarAppQuit         // menu bar → UI: close too
    }

    private static let me = String(getpid())

    static func post(_ message: Message) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("dev.silbo.\(message.rawValue)"), object: me, userInfo: nil, deliverImmediately: true)
    }

    @discardableResult
    static func observe(_ message: Message, _ handler: @escaping () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("dev.silbo.\(message.rawValue)"), object: nil, queue: .main) { note in
            guard (note.object as? String) != me else { return }
            handler()
        }
    }
}

/// Settings and onboarding run in a separate, short-lived process: the same executable started with
/// `--ui settings|onboarding`. SwiftUI keeps ~20 MB around after its window closes; in its own process
/// that memory goes away the moment the window does, and the menu bar app stays at ~15 MB.
enum UIProcess {
    enum Page: String { case settings, onboarding }

    private static var process: Process?

    /// Settings section to open first (`--section about`), see `SettingsView.Section`.
    static var requestedSection: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--section"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// The page passed on the command line, if this process is the UI process.
    static var requestedPage: Page? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--ui"), i + 1 < args.count else { return nil }
        return Page(rawValue: args[i + 1])
    }

    static func open(_ page: Page, section: String? = nil) {
        if let p = process, p.isRunning {
            if page == .settings, let section { UserDefaults.standard.set(section, forKey: "settingsSection") }
            IPC.post(page == .settings ? .showSettings : .showOnboarding)
            return
        }
        guard let exe = Bundle.main.executableURL else { return }
        let p = Process()
        p.executableURL = exe
        p.arguments = ["--ui", page.rawValue] + (section.map { ["--section", $0] } ?? [])
        p.terminationHandler = { _ in DispatchQueue.main.async { process = nil } }
        do {
            try p.run()
            process = p
            Log.dictation.info("UI process started (\(page.rawValue, privacy: .public), pid \(p.processIdentifier, privacy: .public))")
        } catch {
            Log.dictation.error("Couldn't start the UI process: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Called when the menu bar app quits, so a settings window never outlives it.
    static func closeAll() {
        IPC.post(.menuBarAppQuit)
        process?.terminate()
    }
}
