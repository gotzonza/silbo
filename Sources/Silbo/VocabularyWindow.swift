import AppKit
import SilboCore

/// Edits the custom vocabulary (words the model should favour) and the word replacements as two native
/// tables with + / − buttons. Every edit is saved right away.
final class VocabularyWindow: NSWindowController, NSWindowDelegate {
    private let words = EditableTable(columns: [L("Word")], placeholder: ["Kubernetes"])
    private let replacements = EditableTable(columns: [L("When it writes"), L("Replace with")],
                                             placeholder: ["silvo", "Silbo"])

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = L("Vocabulary and Replacements")
        window.minSize = NSSize(width: 440, height: 440)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        words.onChange = { rows in Settings.vocabularyWords = rows.map { $0[0] } }
        replacements.onChange = { rows in Settings.replacementRows = rows }
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show() {
        words.set(Settings.vocabularyWords.map { [$0] })
        replacements.set(Settings.replacementRows.filter { $0.count == 2 })
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Commit a cell that is still being edited when the window closes.
    func windowWillClose(_ notification: Notification) { window?.makeFirstResponder(nil) }

    private func build() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView(views: [
            title(L("Vocabulary")),
            note(L("Names, brands and jargon the model should recognize. Short lists work best.")),
            words.view,
            title(L("Replacements")),
            note(L("Changes a word or phrase every time it appears in a dictation. Whole words, any case.")),
            replacements.view,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(18, after: words.view)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            words.view.widthAnchor.constraint(equalTo: stack.widthAnchor),
            replacements.view.widthAnchor.constraint(equalTo: stack.widthAnchor),
            words.view.heightAnchor.constraint(equalTo: replacements.view.heightAnchor),
        ])
        for v in stack.arrangedSubviews where v is NSTextField {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func title(_ s: String) -> NSTextField {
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
}

/// A bordered table of editable text cells with the standard + / − buttons underneath.
private final class EditableTable: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    /// Edited in place by the cells; `set(_:)` replaces them all.
    private(set) var rows: [[String]] = []
    /// Called with every row (blank ones included, so a just-added row survives) after each edit.
    var onChange: ([[String]]) -> Void = { _ in }

    let view = NSStackView()
    private let table = NSTableView()
    private let buttons = NSSegmentedControl()
    private let columnCount: Int
    private let placeholder: [String]

    init(columns: [String], placeholder: [String]) {
        columnCount = columns.count
        self.placeholder = placeholder
        super.init()
        for (i, name) in columns.enumerated() {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
            c.title = name
            c.resizingMask = .autoresizingMask
            table.addTableColumn(c)
        }
        table.headerView = columns.count > 1 ? NSTableHeaderView() : nil
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.style = .fullWidth
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true

        buttons.segmentStyle = .smallSquare
        buttons.trackingMode = .momentary
        buttons.segmentCount = 2
        buttons.setImage(NSImage(systemSymbolName: "plus", accessibilityDescription: L("Add")), forSegment: 0)
        buttons.setImage(NSImage(systemSymbolName: "minus", accessibilityDescription: L("Remove")), forSegment: 1)
        buttons.setWidth(26, forSegment: 0)
        buttons.setWidth(26, forSegment: 1)
        buttons.target = self
        buttons.action = #selector(buttonPressed)

        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 0
        view.addArrangedSubview(scroll)
        view.addArrangedSubview(buttons)
        scroll.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true
        updateButtons()
    }

    func set(_ newRows: [[String]]) {
        rows = newRows
        reload()
    }

    private func reload() {
        table.reloadData()
        updateButtons()
    }

    // MARK: Data

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn.flatMap({ Int($0.identifier.rawValue) }) else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let field = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? {
            let f = NSTextField()
            f.identifier = id
            f.isBordered = false
            f.drawsBackground = false
            f.isEditable = true
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
            f.delegate = self
            return f
        }()
        field.stringValue = rows[row][column]
        field.placeholderString = placeholder[column]   // only visible while the cell is empty
        field.tag = column
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    /// A cell finished editing: store its text.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let row = table.row(for: field)
        guard rows.indices.contains(row), field.tag < columnCount else { return }
        rows[row][field.tag] = field.stringValue
        onChange(rows)
    }

    // MARK: + / −

    @objc private func buttonPressed() {
        buttons.selectedSegment == 0 ? add() : remove()
    }

    private func add() {
        // Reuse an empty last row instead of piling up blank ones.
        if let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            edit(row: rows.count - 1)
            return
        }
        rows.append(Array(repeating: "", count: columnCount))
        reload()
        onChange(rows)
        edit(row: rows.count - 1)
    }

    private func remove() {
        let selected = table.selectedRowIndexes
        guard !selected.isEmpty else { return }
        table.window?.makeFirstResponder(nil)   // drop an edit in progress on a row being removed
        rows = rows.enumerated().filter { !selected.contains($0.offset) }.map(\.element)
        reload()
        onChange(rows)
    }

    private func edit(row: Int) {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        table.editColumn(0, row: row, with: nil, select: true)
    }

    private func updateButtons() {
        buttons.setEnabled(!table.selectedRowIndexes.isEmpty, forSegment: 1)
    }
}
