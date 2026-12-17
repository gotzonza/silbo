import AppKit
import UniformTypeIdentifiers

/// Transparent layer over the menu bar icon that accepts an audio or video file dropped on it
/// to transcribe it. It doesn't receive clicks (`hitTest` → nil): the menu still opens as usual.
final class StatusDrop: NSView {
    /// Dropped file (on the main thread).
    var onDrop: (URL) -> Void = { _ in }
    /// false while it can't start (recording, transcribing…): the icon doesn't accept the file.
    var canDrop: () -> Bool = { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// First file of the drag if it is audio or video.
    private func mediaURL(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { url in
            guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return type.conforms(to: .audio) || type.conforms(to: .movie)
        }
    }

    private var button: NSButton? { superview as? NSButton }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard canDrop(), mediaURL(sender) != nil else { return [] }
        button?.highlight(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        canDrop() && mediaURL(sender) != nil ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { button?.highlight(false) }

    override func draggingEnded(_ sender: NSDraggingInfo) { button?.highlight(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        button?.highlight(false)
        guard canDrop(), let url = mediaURL(sender) else { return false }
        onDrop(url)
        return true
    }
}
