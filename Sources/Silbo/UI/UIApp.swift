import AppKit
import SwiftUI

/// App delegate of the settings/onboarding process (see `UIProcess`). Shows one window and quits when
/// it closes, so the SwiftUI memory goes with it.
final class UIAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    /// Local notification asking the settings view to switch section (object: section raw value).
    static let showSection = Notification.Name("silbo.showSection")
    private var window: NSWindow?
    private var page: UIProcess.Page
    /// Closing because the menu bar app quit, not because the person closed the window.
    private var closingWithMenuBarApp = false

    init(page: UIProcess.Page) {
        self.page = page
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMenu()
        IPC.observe(.showSettings) { [weak self] in
            self?.show(.settings)
            if let section = UserDefaults.standard.string(forKey: "settingsSection") {
                UserDefaults.standard.removeObject(forKey: "settingsSection")
                NotificationCenter.default.post(name: Self.showSection, object: section)
            }
        }
        IPC.observe(.showOnboarding) { [weak self] in self?.show(.onboarding) }
        IPC.observe(.menuBarAppQuit) { [weak self] in
            self?.closingWithMenuBarApp = true
            NSApp.terminate(nil)
        }
        show(page)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowWillClose(_ notification: Notification) {
        // Closing it counts as skipping it; quitting Silbo halfway through shows it again next time.
        if page == .onboarding, !closingWithMenuBarApp { Settings.onboarded = true }
    }

    private func show(_ page: UIProcess.Page) {
        if let window, self.page == page {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        self.page = page
        let old = window
        let w: NSWindow
        switch page {
        case .settings:
            w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: SettingsView())
            w.title = L("Silbo Settings")
            w.toolbarStyle = .unified
            w.setFrameAutosaveName("SilboSettings")
        case .onboarding:
            w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.contentViewController = NSHostingController(rootView: OnboardingView { [weak self] in
                Settings.onboarded = true
                self?.window?.close()
            })
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
        }
        w.isReleasedWhenClosed = false
        w.delegate = self
        if w.frameAutosaveName.isEmpty || !w.setFrameUsingName(w.frameAutosaveName) { w.center() }
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        old?.delegate = nil
        old?.close()
    }

    /// App, Edit and Window menus: without an Edit menu ⌘C / ⌘V don't work in text fields.
    private static func makeMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("Quit Silbo Settings"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: L("Edit"))
        edit.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L("Window"))
        windowMenu.addItem(withTitle: L("Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        return main
    }
}
