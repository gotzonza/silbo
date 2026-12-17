import AppKit
import ApplicationServices

/// Inserts text into the active app: clipboard + Cmd+V, restoring the clipboard afterwards. With
/// Settings › "Insert text without using the clipboard" it first tries to set the text directly through
/// Accessibility and only pastes if the app doesn't take it.
enum Paster {
    static var canPaste: Bool { Accessibility.isTrusted }

    static func askForAccessibility() {
        Accessibility.asked = true
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]

    /// nspasteboard.org convention: clipboard managers don't record items carrying this type, so the
    /// dictation and the restored clipboard don't pile up in their history.
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    /// Returns true if it will insert the text; without permission, leaves it on the clipboard.
    @discardableResult
    static func paste(_ text: String) -> Bool {
        guard canPaste else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return false
        }
        // With the shortcut still held (e.g. ⌃⌥ when stopping in press/press mode), ⌘V would arrive as ⌃⌥⌘V
        // and paste nothing: wait for the modifier keys to be released (max 3 s).
        waitForModifiersReleased(deadline: Date().addingTimeInterval(3)) {
            guard Settings.insertDirectly else { pasteViaClipboard(text); return }
            insertViaAccessibility(text) { inserted in
                if inserted { Log.dictation.info("Text inserted through Accessibility") } else { pasteViaClipboard(text) }
            }
        }
        return true
    }

    private static func pasteViaClipboard(_ text: String) {
        let pb = NSPasteboard.general
        let previous = snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        pb.setData(Data(), forType: transient)
        let ours = pb.changeCount
        postKey(9, flags: .maskCommand)   // V

        // Restore the clipboard only if nobody changed it in the meantime.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard pb.changeCount == ours else { return }
            pb.clearContents()
            guard !previous.isEmpty else { return }
            for item in previous { item.setData(Data(), forType: transient) }
            pb.writeObjects(previous)
        }
    }

    // MARK: Direct insertion

    /// Replaces the selection of the focused text field with `text` through Accessibility, then checks
    /// that the field's value really changed (many apps, Electron ones especially, accept the call and
    /// do nothing). `done(false)` means nothing was inserted and the caller should paste instead.
    private static func insertViaAccessibility(_ text: String, done: @escaping (Bool) -> Void) {
        let system = AXUIElementCreateSystemWide()
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { done(false); return }
        let field = ref as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 1)   // a hung app must not freeze Silbo for the default 6 s
        // Password fields hide their value, so the insertion can't be checked: paste there.
        guard string(field, kAXSubroleAttribute) != (kAXSecureTextFieldSubrole as String) else { done(false); return }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue, let before = string(field, kAXValueAttribute) else { done(false); return }
        let selected = string(field, kAXSelectedTextAttribute) ?? ""
        let expected = (before as NSString).length - (selected as NSString).length + (text as NSString).length

        guard AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success
        else { done(false); return }
        // Some apps update their value a moment later: give them up to 0.3 s.
        let deadline = Date().addingTimeInterval(0.3)
        func check() {
            if let after = string(field, kAXValueAttribute), (after as NSString).length == expected, after.contains(text) {
                done(true)
            } else if Date() < deadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: check)
            } else {
                Log.dictation.notice("Accessibility insertion not confirmed; pasting instead")
                done(false)
            }
        }
        check()
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Copy of everything on the clipboard, with all its types (images, files, rich
    /// text…), not just plain text.
    static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    /// Presses and releases a key (virtual key code) with the given modifiers.
    static func postKey(_ key: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .privateState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    static func waitForModifiersReleased(deadline: Date, then action: @escaping () -> Void) {
        let held = CGEventSource.flagsState(.hidSystemState).intersection(modifiers)
        if held.isEmpty || Date() >= deadline {
            // A short breather so the target app also processes the key release.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: action)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { waitForModifiersReleased(deadline: deadline, then: action) }
        }
    }
}

/// Whether Silbo has the Accessibility permission ("Device Control and Data Access" on macOS 27), checked
/// without asking for it. On macOS 27 `AXIsProcessTrusted()` itself makes macOS show its permission prompt
/// while the app has never been asked, which at launch came before the onboarding could explain anything.
/// TCC's preflight answers without prompting, but a process keeps the answer it read first, so once Silbo
/// has asked (macOS has an answer and AX no longer prompts) the live AX call takes over.
enum Accessibility {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32

    private static let preflight: Preflight? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW),
              let symbol = dlsym(handle, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    /// Silbo has asked for the permission at least once (shared by the menu bar app and the UI process).
    static var asked: Bool {
        get { UserDefaults.standard.bool(forKey: "accessibilityAsked") }
        set { UserDefaults.standard.set(newValue, forKey: "accessibilityAsked") }
    }

    static var isTrusted: Bool {
        if asked { return AXIsProcessTrusted() }
        // 0 granted, 1 refused, 2 never asked; -1 or no symbol: unknown.
        switch preflight?("kTCCServiceAccessibility" as CFString, nil) {
        case 0: return true
        case 2: return false   // asking AX now would prompt
        default: return AXIsProcessTrusted()
        }
    }
}
