import AppKit

/// The agent's picture for the menu bar: a full-color circle at 18 points with the unseen count
/// drawn over it. Drawn on demand, so it is sharp at whatever scale the screen uses.
enum MenuBarImage {
    static let size = NSSize(width: 18, height: 18)

    static func make(avatar: NSImage?, badge: String?) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).addClip()
            if let avatar {
                avatar.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            } else {
                NSColor.systemGray.setFill()
                rect.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            if let badge { drawBadge(badge, in: rect) }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// A red pill in the top right corner with white bold digits, ringed in dark so it stays
    /// apart from the picture.
    private static func drawBadge(_ text: String, in rect: NSRect) {
        let font = NSFont.systemFont(ofSize: 7.5, weight: .heavy)
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let textSize = label.size()
        let height: CGFloat = 10
        let width = max(height, textSize.width + 4)
        let pill = NSRect(x: rect.maxX - width, y: rect.maxY - height, width: width, height: height)
        NSColor(white: 0.1, alpha: 1).setFill()
        NSBezierPath(roundedRect: pill.insetBy(dx: -0.75, dy: -0.75), xRadius: (height + 1.5) / 2, yRadius: (height + 1.5) / 2).fill()
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: pill, xRadius: height / 2, yRadius: height / 2).fill()
        label.draw(at: NSPoint(x: pill.midX - textSize.width / 2, y: pill.midY - textSize.height / 2))
    }
}
