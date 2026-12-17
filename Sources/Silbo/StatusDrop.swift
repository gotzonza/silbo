import AppKit
import UniformTypeIdentifiers

/// Capa transparente sobre el icono de la barra de menús que acepta soltar encima un archivo de audio o
/// vídeo para transcribirlo. No recibe clics (`hitTest` → nil): el menú se sigue abriendo igual.
final class StatusDrop: NSView {
    /// Archivo soltado (en el hilo principal).
    var onDrop: (URL) -> Void = { _ in }
    /// false mientras no se puede empezar (grabando, transcribiendo…): el icono no acepta el archivo.
    var canDrop: () -> Bool = { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Primer archivo del arrastre si es audio o vídeo.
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
