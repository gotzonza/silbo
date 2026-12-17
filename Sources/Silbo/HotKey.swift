import Carbon.HIToolbox

/// Global shortcut with press and release events. Carbon needs no permission; shortcuts with fn
/// (which Carbon can't distinguish) go through an event tap, which needs the Accessibility permission.
/// Unregisters itself on deinit (useful for temporary shortcuts like Esc while recording).
final class HotKey {
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    private var ref: EventHotKeyRef?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var tapPressed = false
    /// false if another app (or the system) already has that shortcut, or if it uses fn and the Accessibility permission is missing.
    var isRegistered: Bool { ref != nil || tap != nil }
    private var handler: EventHandlerRef?
    private let id: UInt32
    private static var nextID: UInt32 = 1

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        id = HotKey.nextID
        HotKey.nextID += 1
        if modifiers & Shortcut.fnKey != 0 { installTap(); return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            let me = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard hk.id == me.id else { return OSStatus(eventNotHandledErr) }   // belongs to another HotKey
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { me.onDown() } else { me.onUp() }
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: 0x53494C42, id: id),
                               GetApplicationEventTarget(), 0, &ref) != noErr { ref = nil }
    }

    var shortcut: Shortcut { Shortcut(keyCode: keyCode, modifiers: modifiers) }
    private let keyCode: Int
    private let modifiers: Int

    convenience init(_ shortcut: Shortcut) { self.init(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) }

    /// Tries to register the shortcut and releases it right away.
    static func isAvailable(_ shortcut: Shortcut) -> Bool { HotKey(shortcut).isRegistered }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
    }

    // MARK: Event tap (shortcuts with fn)

    private static let relevantFlags: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn]

    private var wantedFlags: CGEventFlags {
        var f: CGEventFlags = []
        if modifiers & controlKey != 0 { f.insert(.maskControl) }
        if modifiers & optionKey != 0 { f.insert(.maskAlternate) }
        if modifiers & shiftKey != 0 { f.insert(.maskShift) }
        if modifiers & cmdKey != 0 { f.insert(.maskCommand) }
        if modifiers & Shortcut.fnKey != 0 { f.insert(.maskSecondaryFn) }
        return f
    }

    private func installTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            return Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue().handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        tapSource = source
    }

    /// The shortcut's press (and release) is consumed: it doesn't reach the active app.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.keyboardEventKeycode) == Int64(keyCode) else { return Unmanaged.passUnretained(event) }
        if type == .keyUp {
            guard tapPressed else { return Unmanaged.passUnretained(event) }
            tapPressed = false
            onUp()
            return nil
        }
        guard type == .keyDown, event.flags.intersection(Self.relevantFlags) == wantedFlags else {
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            tapPressed = true
            onDown()
        }
        return nil
    }
}
