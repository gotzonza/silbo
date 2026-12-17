import AppKit
import UniformTypeIdentifiers

/// Window with a file's transcription: it can be copied or saved as .txt, with or without the time of
/// each paragraph. One per file; released when closed.
final class TranscriptWindow: NSWindowController, NSWindowDelegate {
    /// Open windows (otherwise they would be released as soon as they are shown).
    private static var open: [TranscriptWindow] = []

    private let transcript: FileTranscriber.Transcript
    /// The NSTextView created by `scrollableTextView()`.
    private weak var textViewRef: NSTextView?
    private let timestampsCheckbox = NSButton(checkboxWithTitle: L("Timestamps"), target: nil, action: nil)

    static func show(_ transcript: FileTranscriber.Transcript) {
        let w = TranscriptWindow(transcript)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.window?.center()
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
    }

    private init(_ transcript: FileTranscriber.Transcript) {
        self.transcript = transcript
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        window.title = transcript.file.lastPathComponent
        window.representedURL = transcript.file
        window.minSize = NSSize(width: 380, height: 260)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }

    private var text: String { transcript.text(timestamps: timestampsCheckbox.state == .on) }

    private func build() {
        guard let content = window?.contentView else { return }

        let scroll = NSTextView.scrollableTextView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.borderType = .noBorder
        if let tv = scroll.documentView as? NSTextView {
            tv.isEditable = false
            tv.isSelectable = true
            tv.font = .systemFont(ofSize: 14)
            tv.textContainerInset = NSSize(width: 14, height: 14)
            textViewRef = tv
        }

        timestampsCheckbox.state = .on
        timestampsCheckbox.target = self
        timestampsCheckbox.action = #selector(refresh)

        let info = NSTextField(labelWithString: String(
            format: L("%@ of audio · speakers are not told apart"),
            FileTranscriber.Transcript.clock(transcript.duration, long: transcript.duration >= 3600)))
        info.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        info.textColor = .secondaryLabelColor

        let copy = NSButton(title: L("Copy"), target: self, action: #selector(copyText))
        let save = NSButton(title: L("Save…"), target: self, action: #selector(saveText))
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command

        let bar = NSStackView(views: [timestampsCheckbox, info, NSView(), copy, save])
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(scroll)
        content.addSubview(line)
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            line.topAnchor.constraint(equalTo: scroll.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.topAnchor.constraint(equalTo: line.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    @objc private func refresh() {
        let body = transcript.paragraphs.isEmpty ? L("No speech was found in this file.") : text
        textViewRef?.string = body
    }

    @objc private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func saveText() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = transcript.file.deletingPathExtension().lastPathComponent + ".txt"
        panel.directoryURL = transcript.file.deletingLastPathComponent()
        let text = self.text
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }
}
