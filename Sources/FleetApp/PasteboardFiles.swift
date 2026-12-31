import AppKit
import UniformTypeIdentifiers
import FleetModel
import FleetUI

/// Files for messages to the agent from the clipboard, a drop or the open panel.
@MainActor
enum PasteboardFiles {
    /// What Cmd+V attaches and pastes. Copied files attach (their names are not pasted as text).
    /// An image attaches as a PNG with a timestamped name, and any text pastes as well, as on the web board.
    static func clipboard(_ pasteboard: NSPasteboard) -> BoardActions.Clipboard {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return .init(files: read(urls), text: nil) }
        let text = pasteboard.string(forType: .string)
        guard let png = png(from: pasteboard) else { return .init(files: [], text: text) }
        return .init(files: [Attachment(name: Attachments.pastedName(), data: png)], text: text)
    }

    /// Reads files from disk. One that cannot be read is left out.
    static func read(_ urls: [URL]) -> [Attachment] {
        urls.compactMap { url in (try? Data(contentsOf: url)).map { Attachment(name: url.lastPathComponent, data: $0) } }
    }

    /// The system open panel, limited to the types the board takes.
    static func pick() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Attachments.allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// The first image on the pasteboard as PNG, or nil. File icons do not count.
    static func png(from pasteboard: NSPasteboard) -> Data? {
        guard pasteboard.availableType(from: [.png, .tiff]) != nil, let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }

    static func actions(_ pasteboard: NSPasteboard, open: @escaping @MainActor @Sendable (LinkTarget) -> Void = { _ in },
                        copy: @escaping @MainActor @Sendable (String) -> Void = { _ in },
                        uploadURL: @escaping @MainActor @Sendable (String) -> URL? = { _ in nil }) -> BoardActions {
        nonisolated(unsafe) let pasteboard = pasteboard
        return BoardActions(open: open, copy: copy, clipboard: { clipboard(pasteboard) }, readFiles: { read($0) }, uploadURL: uploadURL)
    }
}
