// Generates Resources/AppIcon.icns: voice waves that turn into lines of text.
// Usage: swift scripts/make-icon.swift  (from the repo root)
import AppKit

func render(_ size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = s / 1024   // everything is designed at 1024

    // macOS squircle (824 px inside 1024, leaving room for the shadow).
    let tile = NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * u, yRadius: 185 * u)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * u
    shadow.shadowOffset = NSSize(width: 0, height: -10 * u)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [
        NSColor(srgbRed: 0.98, green: 0.36, blue: 0.33, alpha: 1),   // coral (bottom left)
        NSColor(srgbRed: 0.90, green: 0.22, blue: 0.47, alpha: 1),
        NSColor(srgbRed: 0.42, green: 0.22, blue: 0.80, alpha: 1),   // violet (top right)
    ])!.draw(in: tile, angle: 50)
    // Soft highlight at the top.
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.18), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Voice bars (left) that flatten into lines of text (right).
    let barW: CGFloat = 52 * u
    let gap: CGFloat = 30 * u
    let cy = 512 * u
    let heights: [CGFloat] = [170, 330, 470, 290, 400, 200]
    var x = 185 * u
    for (i, h) in heights.enumerated() {
        let a = 1.0 - CGFloat(i) * 0.04
        NSColor.white.withAlphaComponent(a).setFill()
        let r = NSRect(x: x, y: cy - h * u / 2, width: barW, height: h * u)
        NSBezierPath(roundedRect: r, xRadius: barW / 2, yRadius: barW / 2).fill()
        x += barW + gap
    }
    // Lines of text: three lines on the right.
    let lineH: CGFloat = 44 * u
    let tx = x + 12 * u
    let lines: [(dy: CGFloat, w: CGFloat)] = [(110, 150), (0, 120), (-110, 80)]
    for l in lines {
        NSColor.white.withAlphaComponent(0.92).setFill()
        let r = NSRect(x: tx, y: cy + l.dy * u - lineH / 2, width: l.w * u, height: lineH)
        NSBezierPath(roundedRect: r, xRadius: lineH / 2, yRadius: lineH / 2).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: URL(fileURLWithPath: "Resources/AppIcon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "OK -> Resources/AppIcon.icns" : "iconutil failed")
