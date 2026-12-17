import AppKit
import AVFoundation
import ApplicationServices

/// A small floating card shown over System Settings while a permission is missing: for Accessibility it
/// holds a tile with Silbo's icon that you drag straight into the list (the same thing as dragging the
/// app from Finder); for the microphone, which can only be switched on, it says so. It follows the
/// Settings window, hides when another app is in front, and closes itself once the permission is granted.
///
/// macOS 27.3 stopped accepting apps dropped into the Accessibility list (now "System & App Protection
/// Override"), so there the card only points at the pane's + button.
final class PermissionGuide: NSObject {
    enum Kind { case accessibility, microphone }

    static let shared = PermissionGuide()

    private var panel: NSPanel?
    private var timer: Timer?
    private var kind = Kind.accessibility
    private var sawSettings = false
    private var shownAt = Date()
    private static let settingsID = "com.apple.systempreferences"

    /// Whether the Accessibility list still takes a dragged app (macOS up to 27.2).
    static var dragSupported: Bool {
        !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }

    func show(_ kind: Kind) {
        close()
        self.kind = kind
        sawSettings = false
        shownAt = Date()
        let pane = kind == .accessibility ? "Privacy_Accessibility" : "Privacy_Microphone"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)")!)
        // Asking puts Silbo in the Accessibility list (switched off), so all that's left is the switch.
        // It's the only way to add it there, and macOS shows its own alert along with it.
        if kind == .accessibility { Paster.askForAccessibility() }

        let panel = makePanel()
        self.panel = panel
        let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private var granted: Bool {
        switch kind {
        case .accessibility: Accessibility.isTrusted
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    // MARK: Following System Settings

    private func update() {
        guard let panel else { return }
        if granted { close(); return }
        guard let frame = settingsWindowFrame() else {
            panel.orderOut(nil)
            // Settings closed (or never opened) with the permission still missing: give up.
            if sawSettings || Date().timeIntervalSince(shownAt) > 10 { close() }
            return
        }
        sawSettings = true
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsID else {
            panel.orderOut(nil)   // never float over whatever else the person is doing
            return
        }
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? frame
        var origin: NSPoint
        if kind == .accessibility, !Self.dragSupported {
            // The pane's + and list controls sit at the bottom: stay outside the window, below it.
            origin = NSPoint(x: frame.midX - size.width / 2, y: frame.minY - size.height - 12)
            if origin.y < visible.minY + 8 { origin.y = frame.maxY + 12 }
        } else {
            // Bottom right corner inside the window, clear of the list it points at.
            origin = NSPoint(x: frame.maxX - size.width - 16, y: frame.minY + 16)
        }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        }
    }

    /// The largest on-screen window of System Settings, in AppKit (bottom-left origin) coordinates.
    private func settingsWindowFrame() -> NSRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        var best: CGRect?
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict), r.width >= 300, r.height >= 200 else { continue }
            if best == nil || r.width * r.height > best!.width * best!.height { best = r }
        }
        guard let r = best, let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: r.minX, y: primary.frame.height - r.maxY, width: r.width, height: r.height)
    }

    // MARK: The card

    private func makePanel() -> NSPanel {
        let width: CGFloat = 300
        let text: String
        switch kind {
        case .accessibility, .microphone:
            text = L("Turn on Silbo in the list")
        }
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.alignment = .center
        label.preferredMaxLayoutWidth = width - 32

        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        if kind == .accessibility, Self.dragSupported {
            let tile = DragTile(frame: NSRect(x: 0, y: 0, width: width - 32, height: 46))
            tile.translatesAutoresizingMaskIntoConstraints = false
            tile.widthAnchor.constraint(equalToConstant: width - 32).isActive = true
            tile.heightAnchor.constraint(equalToConstant: 46).isActive = true
            stack.addArrangedSubview(tile)
        }
        if kind == .accessibility {
            let hint = NSTextField(wrappingLabelWithString: Self.dragSupported
                ? L("Not in the list? Drag this tile into it. Your Mac may ask for your password.")
                : L("Not in the list? Click + below it and choose Silbo in Applications."))
            hint.font = .systemFont(ofSize: 11)
            hint.textColor = .secondaryLabelColor
            hint.alignment = .center
            hint.preferredMaxLayoutWidth = width - 32
            stack.addArrangedSubview(hint)
        }

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            background.widthAnchor.constraint(equalToConstant: width),
        ])
        background.layoutSubtreeIfNeeded()

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: background.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = background
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

/// Silbo's icon and name, as System Settings lists apps. Dragging it drags the app bundle itself.
private final class DragTile: NSView, NSDraggingSource {
    private let bundleURL = Bundle.main.bundleURL
    private lazy var icon: NSImage = {
        let i = NSWorkspace.shared.icon(forFile: bundleURL.path)
        i.size = NSSize(width: 30, height: 30)
        return i
    }()
    private var downEvent: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
        icon.draw(in: NSRect(x: 10, y: (bounds.height - 30) / 2, width: 30, height: 30))
        let name = FileManager.default.displayName(atPath: bundleURL.path).replacingOccurrences(of: ".app", with: "")
        (name as NSString).draw(at: NSPoint(x: 50, y: (bounds.height - 16) / 2), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        let grip = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: nil)
        grip?.isTemplate = true
        NSColor.secondaryLabelColor.set()
        grip?.draw(in: NSRect(x: bounds.width - 30, y: (bounds.height - 18) / 2, width: 18, height: 18))
    }

    override func mouseDown(with event: NSEvent) { downEvent = event }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent,
              hypot(event.locationInWindow.x - down.locationInWindow.x, event.locationInWindow.y - down.locationInWindow.y) >= 3
        else { return }
        downEvent = nil
        let item = NSDraggingItem(pasteboardWriter: bundleURL as NSURL)
        let snapshot = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            snapshot.addRepresentation(rep)
        }
        item.setDraggingFrame(bounds, contents: snapshot)
        let session = beginDraggingSession(with: [item], event: down, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
