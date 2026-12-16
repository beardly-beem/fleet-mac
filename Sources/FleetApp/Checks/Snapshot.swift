import AppKit

/// Off-screen pictures of views for the checks.
@MainActor
enum Snapshot {
    /// Puts the view in a borderless window far off every screen, lets it draw on `backdrop`,
    /// and saves the window as a PNG. Nothing shows on the desktop.
    static func save(_ view: NSView, to url: URL, size: NSSize? = nil,
                     backdrop: NSColor = NSColor(white: 0.16, alpha: 1),
                     appearance: NSAppearance? = NSAppearance(named: .darkAqua)) async throws {
        let size = size ?? view.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.backgroundColor = backdrop
        let holder = view.superview == nil ? nil : (view.superview, view.frame)
        window.contentView = view
        view.frame = NSRect(origin: .zero, size: size)
        window.orderBack(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
            if let (parent, frame) = holder { view.frame = frame; parent?.addSubview(view) }
        }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        try save(window, to: url)
    }

    /// CGWindowListCreateImage is gone from the Swift SDK but still in CoreGraphics. It captures
    /// this app's own window without any permission, wherever the window is.
    private typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?

    /// Saves one of the app's windows as it is drawn now.
    static func save(_ window: NSWindow, to url: URL) throws {
        try write(image(window), to: url)
    }

    static func write(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// One of the app's windows as it is drawn now.
    static func image(_ window: NSWindow) throws -> CGImage {
        guard let symbol = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else {
            throw CheckError.timedOut("window capture is not available")
        }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let includingWindow: UInt32 = 1 << 3, ignoreFraming: UInt32 = 1 << 0, bestResolution: UInt32 = 1 << 3
        guard let image = capture(.null, includingWindow, UInt32(window.windowNumber), ignoreFraming | bestResolution)?
            .takeRetainedValue() else { throw CheckError.timedOut("an image of window \(window.windowNumber)") }
        return image
    }

    /// Two pictures next to each other at one point per pixel, left and right, on the board's background.
    static func sideBySide(_ left: CGImage, _ right: CGImage, pointSize: NSSize) -> CGImage? {
        let w = Int(pointSize.width), h = Int(pointSize.height)
        guard let ctx = CGContext(data: nil, width: w * 2 + 16, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w * 2 + 16, height: h))
        ctx.draw(left, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(right, in: CGRect(x: w + 16, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
