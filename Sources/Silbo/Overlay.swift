import AppKit

/// Píldora flotante en la parte baja de la pantalla mientras se graba / transcribe.
/// No roba el foco (el texto se pega en la app activa) ni recibe clics. Solo existe mientras se ve.
final class Overlay {
    private var panel: NSPanel?
    private var dot: NSView?
    private var label: NSTextField?
    private var bars: LevelBars?
    private var barsWidth: NSLayoutConstraint?
    private var barsGap: NSLayoutConstraint?
    /// Pantalla en la que apareció: la píldora no salta de monitor al refrescarse (cuenta atrás).
    private var screen: NSScreen?

    /// Con `remaining` (segundos hasta el límite de grabación) muestra la cuenta atrás en lugar de la ayuda.
    func showListening(remaining: Int? = nil) {
        let text = NSMutableAttributedString(string: L("Listening…"), attributes: [.foregroundColor: NSColor.labelColor])
        if let remaining {
            let left = String(format: L("%d:%02d left"), remaining / 60, remaining % 60)
            text.append(NSAttributedString(string: "   " + left, attributes: [
                .foregroundColor: NSColor.systemOrange,
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            ]))
        } else {
            text.append(NSAttributedString(string: "   " + L("esc to cancel"), attributes: [
                .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 11),
            ]))
        }
        show(text: text, color: .systemRed, pulse: true, meter: true)
    }

    /// Nivel del micrófono (0…1) para las barras mientras se escucha.
    func push(level: Float) { bars?.push(level) }

    func showTranscribing() {
        show(text: NSAttributedString(string: L("Transcribing…"), attributes: [.foregroundColor: NSColor.labelColor]),
             color: .controlAccentColor, pulse: true, meter: false)
    }

    /// Progreso de la transcripción de un archivo (0…100).
    func showTranscribingFile(percent: Int) {
        let text = NSMutableAttributedString(string: L("Transcribing file…"), attributes: [.foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: "   " + String(format: L("%d%%"), percent), attributes: [
            .foregroundColor: NSColor.secondaryLabelColor,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
        ]))
        show(text: text, color: .controlAccentColor, pulse: true, meter: false)
    }

    func showReading() {
        let text = NSMutableAttributedString(string: L("Reading…"), attributes: [.foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: "   " + L("esc to stop"), attributes: [
            .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 11),
        ]))
        show(text: text, color: .systemGreen, pulse: true, meter: false)
    }

    func hide() {
        bars?.stop()
        panel?.orderOut(nil)
        panel = nil; dot = nil; label = nil; bars = nil; barsWidth = nil; barsGap = nil; screen = nil
    }

    private func show(text: NSAttributedString, color: NSColor, pulse: Bool, meter: Bool) {
        if panel == nil { build() }
        guard let panel, let dot, let label, let bars else { return }
        let meterWidth = meter ? LevelBars.width : 0
        barsWidth?.constant = meterWidth
        barsGap?.constant = meter ? 8 : 0
        bars.isHidden = !meter
        if meter { bars.start() } else { bars.stop() }
        let full = NSMutableAttributedString(attributedString: text)
        full.enumerateAttribute(.font, in: NSRange(location: 0, length: full.length)) { v, r, _ in
            if v == nil { full.addAttribute(.font, value: NSFont.systemFont(ofSize: 13, weight: .medium), range: r) }
        }
        label.attributedStringValue = full
        dot.layer?.backgroundColor = color.cgColor
        // La cuenta atrás refresca la píldora cada segundo: no reiniciar el parpadeo si ya está en marcha.
        if !pulse { dot.layer?.removeAllAnimations() }
        if pulse, dot.layer?.animation(forKey: "pulse") == nil {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25
            a.duration = 0.6; a.autoreverses = true; a.repeatCount = .infinity
            dot.layer?.add(a, forKey: "pulse")
        }
        let width = ceil(label.intrinsicContentSize.width) + 44 + meterWidth + (meter ? 8 : 0)
        if screen == nil || !NSScreen.screens.contains(screen!) {
            screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        }
        let vf = screen?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: vf.midX - width / 2, y: vf.minY + 40, width: width, height: 32), display: true)
        panel.orderFrontRegardless()
    }

    private func build() {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let bg = NSVisualEffectView()
        bg.material = .hudWindow
        bg.state = .active
        bg.blendingMode = .behindWindow
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 16
        bg.layer?.masksToBounds = true
        p.contentView = bg

        let d = NSView()
        d.wantsLayer = true
        d.layer?.cornerRadius = 5
        d.translatesAutoresizingMaskIntoConstraints = false

        let t = NSTextField(labelWithString: "")
        t.font = .systemFont(ofSize: 13, weight: .medium)
        t.textColor = .labelColor
        t.translatesAutoresizingMaskIntoConstraints = false

        let b = LevelBars()
        b.translatesAutoresizingMaskIntoConstraints = false

        bg.addSubview(d)
        bg.addSubview(b)
        bg.addSubview(t)
        let bw = b.widthAnchor.constraint(equalToConstant: LevelBars.width)
        let gap = t.leadingAnchor.constraint(equalTo: b.trailingAnchor, constant: 8)
        NSLayoutConstraint.activate([
            d.widthAnchor.constraint(equalToConstant: 10),
            d.heightAnchor.constraint(equalToConstant: 10),
            d.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 12),
            d.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            b.leadingAnchor.constraint(equalTo: d.trailingAnchor, constant: 8),
            b.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
            b.heightAnchor.constraint(equalToConstant: 18),
            bw, gap,
            t.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
        ])
        panel = p; dot = d; label = t; bars = b; barsWidth = bw; barsGap = gap
    }
}

/// Barras de nivel que se desplazan de derecha a izquierda según se habla.
private final class LevelBars: NSView {
    static let count = 16
    static let barWidth: CGFloat = 3
    static let spacing: CGFloat = 2
    static var width: CGFloat { CGFloat(count) * (barWidth + spacing) - spacing }

    private var history = [CGFloat](repeating: 0, count: LevelBars.count)
    private var target: CGFloat = 0
    private var current: CGFloat = 0
    private var timer: Timer?

    func push(_ level: Float) { target = max(target, CGFloat(level)) }

    func start() {
        guard timer == nil else { return }
        history = .init(repeating: 0, count: Self.count)
        target = 0; current = 0
        let t = Timer(timeInterval: 1.0 / 25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        // Sube rápido, baja suave; el pico se consume en cada fotograma.
        current = target > current ? current + (target - current) * 0.7 : current * 0.75
        target = 0
        history.removeFirst()
        history.append(current)
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.85).setFill()
        let h = bounds.height
        let minH: CGFloat = 3
        for (i, v) in history.enumerated() {
            let barH = minH + (h - minH) * min(max(v, 0), 1)
            let x = CGFloat(i) * (Self.barWidth + Self.spacing)
            let r = NSRect(x: x, y: (h - barH) / 2, width: Self.barWidth, height: barH)
            NSBezierPath(roundedRect: r, xRadius: Self.barWidth / 2, yRadius: Self.barWidth / 2).fill()
        }
    }
}
