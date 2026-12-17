import AppKit

let app = NSApplication.shared

if let page = UIProcess.requestedPage {
    // Settings or onboarding, in their own short-lived process (see UIProcess).
    let uiDelegate = UIAppDelegate(page: page)
    app.delegate = uiDelegate
    app.setActivationPolicy(.regular)
    app.run()
} else {
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
