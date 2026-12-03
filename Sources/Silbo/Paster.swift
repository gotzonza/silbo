import AppKit
import ApplicationServices

/// Inserta texto en la app activa: portapapeles + Cmd+V, restaurando el portapapeles después.
enum Paster {
    static var canPaste: Bool { AXIsProcessTrusted() }

    static func askForAccessibility() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Devuelve true si pegó; si no hay permiso, deja el texto en el portapapeles.
    @discardableResult
    static func paste(_ text: String) -> Bool {
        let pb = NSPasteboard.general
        let previous = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        guard canPaste else { return false }

        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            pb.clearContents()
            if let previous { pb.setString(previous, forType: .string) }
        }
        return true
    }
}
