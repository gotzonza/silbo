import AppKit
import SilboCore

/// Edits the custom vocabulary (words the model should favour) and the word replacements, as plain text:
/// one entry per line. Saved when the window closes or with the Save button.
final class VocabularyWindow: NSWindowController, NSWindowDelegate {
    private var vocabularyView: NSTextView?
    private var replacementsView: NSTextView?
    private let status = NSTextField(labelWithString: "")

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 540),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = L("Vocabulary and Replacements")
        window.minSize = NSSize(width: 420, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        vocabularyView?.string = Settings.vocabularyText
        replacementsView?.string = Settings.replacementsText
        updateStatus()
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { save() }

    @objc private func save() {
        let vocabulary = vocabularyView?.string ?? ""
        let replacements = replacementsView?.string ?? ""
        if vocabulary != Settings.vocabularyText { Settings.vocabularyText = vocabulary }
        if replacements != Settings.replacementsText { Settings.replacementsText = replacements }
        updateStatus()
    }

    private func updateStatus() {
        let words = Vocabulary.parse(vocabularyView?.string ?? "").count
        let rules = Replacement.parse(replacementsView?.string ?? "").count
        status.stringValue = String(format: L("%d words · %d replacements"), words, rules)
    }

    private func build() {
        guard let content = window?.contentView else { return }

        let vocabTitle = bold(L("Vocabulary"))
        let vocabNote = note(L("Names, brands and jargon the model should recognize, one per line. Short lists work best."))
        let (vocabScroll, vocabView) = editor(placeholder: "Siobhan\nKubernetes\nSwiftUI")
        vocabularyView = vocabView

        let replTitle = bold(L("Replacements"))
        let replNote = note(L("Fix words the model keeps getting wrong or expand shortcuts, one per line: what it writes -> what you want. Whole words, any case."))
        let (replScroll, replView) = editor(placeholder: "silvo -> Silbo\nmy email -> me@example.com")
        replacementsView = replView

        let saveButton = NSButton(title: L("Save"), target: self, action: #selector(save))
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = .command
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        let bar = NSStackView(views: [status, NSView(), saveButton])
        bar.orientation = .horizontal

        let stack = NSStackView(views: [vocabTitle, vocabNote, vocabScroll, replTitle, replNote, replScroll, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(16, after: vocabScroll)
        stack.setCustomSpacing(12, after: replScroll)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            vocabScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            replScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor),
            vocabNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            replNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            vocabScroll.heightAnchor.constraint(equalTo: replScroll.heightAnchor),
            vocabScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
        ])
    }

    private func bold(_ s: String) -> NSTextField {
        let t = NSTextField(labelWithString: s)
        t.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return t
    }

    private func note(_ s: String) -> NSTextField {
        let t = NSTextField(wrappingLabelWithString: s)
        t.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        t.textColor = .secondaryLabelColor
        return t
    }

    private func editor(placeholder: String) -> (NSScrollView, NSTextView) {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let tv = scroll.documentView as! NSTextView
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false   // keep "->" as typed
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = NSSize(width: 4, height: 6)
        // Undocumented but long-standing NSTextView property; skipped if it ever goes away.
        if tv.responds(to: NSSelectorFromString("setPlaceholderAttributedString:")) {
            tv.setValue(NSAttributedString(string: placeholder, attributes: [
                .foregroundColor: NSColor.placeholderTextColor, .font: tv.font!,
            ]), forKey: "placeholderAttributedString")
        }
        return (scroll, tv)
    }
}
