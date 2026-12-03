import Carbon.HIToolbox

/// Atajo global con evento de pulsar y de soltar. No requiere ningún permiso.
/// Se desregistra al liberarse (útil para atajos temporales como Esc durante la grabación).
final class HotKey {
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    private var ref: EventHotKeyRef?
    /// false si otra app (o el sistema) ya tiene ese atajo.
    var isRegistered: Bool { ref != nil }
    private var handler: EventHandlerRef?
    private let id: UInt32
    private static var nextID: UInt32 = 1

    init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        id = HotKey.nextID
        HotKey.nextID += 1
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
            guard hk.id == me.id else { return OSStatus(eventNotHandledErr) }   // es de otro HotKey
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

    /// Prueba a registrar el atajo y lo suelta enseguida.
    static func isAvailable(_ shortcut: Shortcut) -> Bool { HotKey(shortcut).isRegistered }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
