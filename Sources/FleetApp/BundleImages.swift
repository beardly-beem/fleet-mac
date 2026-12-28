import AppKit

/// The agent's picture, shipped in the app bundle's Resources folder.
enum BundleImages {
    static var avatar: NSImage? {
        Bundle.main.url(forResource: "chloe-512", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }

    /// The agent's picture as a circle of `points` across. It draws from the full 512 pixel picture
    /// at whatever scale the screen asks for, with high-quality interpolation, so it is never a
    /// small bitmap blown up.
    static func avatar(points: CGFloat) -> NSImage? {
        guard let source = avatar else { return nil }
        let image = NSImage(size: NSSize(width: points, height: points), flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            NSBezierPath(ovalIn: rect).addClip()
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return image
    }
}
