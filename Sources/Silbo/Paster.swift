import AppKit
import ApplicationServices

/// Inserta texto en la app activa: portapapeles + Cmd+V, restaurando el portapapeles después.
enum Paster {
    static var canPaste: Bool { AXIsProcessTrusted() }

    static func askForAccessibility() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private static let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn]

    /// Devuelve true si va a pegar; si no hay permiso, deja el texto en el portapapeles.
    @discardableResult
    static func paste(_ text: String) -> Bool {
        let pb = NSPasteboard.general
        let previous = snapshot(pb)
        pb.clearContents()
        pb.setString(text, forType: .string)
        let ours = pb.changeCount
        guard canPaste else { return false }
        // Con el atajo aún pulsado (p. ej. ⌃⌥ al parar en modo pulsar/pulsar), el ⌘V llegaría como ⌃⌥⌘V
        // y no pegaría nada: esperar a que se suelten las teclas modificadoras (máx. 3 s).
        waitForModifiersReleased(deadline: Date().addingTimeInterval(3)) {
            postKey(9, flags: .maskCommand)   // V

            // Restaurar el portapapeles solo si nadie lo ha cambiado entretanto.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard pb.changeCount == ours else { return }
                pb.clearContents()
                if !previous.isEmpty { pb.writeObjects(previous) }
            }
        }
        return true
    }

    /// Copia de todo lo que hay en el portapapeles, con todos sus tipos (imágenes, archivos, texto con
    /// formato…), no solo el texto plano.
    static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
    }

    /// Pulsa y suelta una tecla (código virtual) con los modificadores dados.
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
            // Un respiro para que la app destino procese también la suelta de las teclas.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: action)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { waitForModifiersReleased(deadline: deadline, then: action) }
        }
    }
}
