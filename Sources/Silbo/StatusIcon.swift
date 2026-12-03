import AppKit

/// Icono de la barra de menús: la misma idea que el icono de la app (barras de voz que se
/// convierten en renglones de texto), dibujado como imagen plantilla para que macOS lo tiña.
enum StatusIcon {
    case idle, recording, busy

    var image: NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            draw(self)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Silbo"
        return img
    }
}

private func draw(_ state: StatusIcon) {
    let barW: CGFloat = 1.6
    let step: CGFloat = 2.5
    let cy: CGFloat = 9
    // Alturas proporcionales al icono de la app; al grabar, la onda se amplía.
    let heights: [CGFloat] = state == .recording ? [6, 12, 15, 9, 13, 7] : [5, 10, 14, 8, 12, 6]
    let barAlpha: CGFloat = state == .busy ? 0.35 : 1   // transcribiendo: la voz se apaga, el texto queda
    var x: CGFloat = 0.5
    for h in heights {
        NSColor.black.withAlphaComponent(barAlpha).setFill()
        let r = NSRect(x: x, y: cy - h / 2, width: barW, height: h)
        NSBezierPath(roundedRect: r, xRadius: barW / 2, yRadius: barW / 2).fill()
        x += step
    }
    let lineH: CGFloat = 1.6
    let tx = x + 0.2
    for (dy, w) in [(3.6, 4.0), (0.0, 3.2), (-3.6, 2.2)] as [(CGFloat, CGFloat)] {
        NSColor.black.setFill()
        let r = NSRect(x: tx, y: cy + dy - lineH / 2, width: w, height: lineH)
        NSBezierPath(roundedRect: r, xRadius: lineH / 2, yRadius: lineH / 2).fill()
    }
}
