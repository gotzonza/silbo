import AppKit
import Carbon.HIToolbox

/// Global keyboard shortcut: key code + Carbon modifiers (controlKey, optionKey…) and `fnKey`.
struct Shortcut: Equatable {
    var keyCode: Int
    var modifiers: Int

    /// The fn key (🌐). Carbon can't distinguish it in shortcuts: those that use it go through an event tap (see HotKey).
    static let fnKey = 1 << 17   // kEventKeyModifierFnMask

    static let `default` = Shortcut(keyCode: kVK_Space, modifiers: controlKey | optionKey)
    static let defaultRead = Shortcut(keyCode: kVK_Space, modifiers: controlKey | fnKey)

    var usesFn: Bool { modifiers & Shortcut.fnKey != 0 }

    /// From a keyboard event. nil if it isn't valid as a global shortcut (no modifiers and not F1–F20).
    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        let code = Int(event.keyCode)
        // macOS also flags arrows, F1–F20, Home/End… with .function: there it doesn't mean fn is pressed.
        if f.contains(.function), Shortcut.functionKeys[code] == nil, Shortcut.specialKeys[code] == nil { m |= Shortcut.fnKey }
        guard m & ~shiftKey != 0 || Shortcut.functionKeys[code] != nil else { return nil }
        self.init(keyCode: code, modifiers: m)
    }

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// macOS-style text: "⌃⌥Space", "⌘⇧D", "F5", "fn⌃Space".
    var display: String {
        var s = usesFn ? "fn" : ""
        if modifiers & controlKey != 0 { s += "⌃" }
        if modifiers & optionKey != 0 { s += "⌥" }
        if modifiers & shiftKey != 0 { s += "⇧" }
        if modifiers & cmdKey != 0 { s += "⌘" }
        return s + Shortcut.keyName(keyCode)
    }

    // MARK: Key names

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let specialKeys: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
    ]

    private static func keyName(_ code: Int) -> String {
        if code == kVK_Space { return L("Space") }
        if let f = functionKeys[code] { return f }
        if let s = specialKeys[code] { return s }
        return character(for: code)?.uppercased() ?? "#\(code)"
    }

    /// Character the key produces in the current keyboard layout (no modifiers).
    private static func character(for code: Int) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var dead: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var len = 0
            let err = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                     OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &len, &chars)
            guard err == noErr, len > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: len)
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
        }
    }
}

/// Button that records a shortcut: click it, type the combination and it is saved. Esc cancels.
final class ShortcutRecorder: NSButton {
    static let began = Notification.Name("silbo.shortcutRecordingBegan")
    static let ended = Notification.Name("silbo.shortcutRecordingEnded")

    var onChange: (Shortcut) -> Void = { _ in }
    /// Silbo shortcuts that can't be duplicated (all are unregistered while recording).
    var taken: () -> [Shortcut] = { [] }
    var shortcut = Shortcut.default { didSet { updateTitle() } }
    private var monitor: Any?

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggle)
        updateTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func toggle() { monitor == nil ? start() : stop() }

    private func start() {
        // While recording, the current shortcut is unregistered so it can be typed again.
        NotificationCenter.default.post(name: Self.began, object: nil)
        title = L("Type shortcut…")
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown {
                if event.window != self.window || !self.frame.contains(self.superview?.convert(event.locationInWindow, from: nil) ?? .zero) {
                    self.stop()
                }
                return event
            }
            if event.keyCode == kVK_Escape, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isDisjoint(with: [.control, .option, .command, .shift]) {
                self.stop()
                return nil
            }
            guard let s = Shortcut(event: event) else { NSSound.beep(); return nil }
            guard HotKey.isAvailable(s) else { NSSound.beep(); return nil }   // used by another app or the system
            guard !self.taken().contains(s) else { NSSound.beep(); return nil }   // used by another Silbo shortcut
            self.shortcut = s
            self.onChange(s)   // before stop(): the new shortcut gets registered as soon as it finishes
            self.stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        updateTitle()
        NotificationCenter.default.post(name: Self.ended, object: nil)
    }

    /// Stops recording without changing the shortcut (e.g. when the window closes).
    func cancel() { if monitor != nil { stop() } }

    private func updateTitle() { title = shortcut.display }

}
