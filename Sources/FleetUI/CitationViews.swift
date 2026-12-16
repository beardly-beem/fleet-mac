import AppKit
import FleetModel
import SwiftUI

public extension NSAttributedString.Key {
    /// The `Citation` a pill in card text stands for.
    static let citation = NSAttributedString.Key("ChloeCitation")
}

/// A citation's [n] pill in TextKit text: a small rounded chip, as the page draws it.
@MainActor
enum CitationPill {
    static func string(_ citation: Citation, size bodySize: CGFloat, style: NSParagraphStyle?) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: (bodySize * 11 / 15).rounded(), weight: .semibold)
        let label = NSAttributedString(string: "[\(citation.number)]", attributes: [.font: font, .foregroundColor: NSColor.linkColor])
        let height = ceil(font.ascender - font.descender) + 3
        let size = NSSize(width: ceil(label.size().width) + 10, height: height)
        // Drawn when shown, so the colors follow the window's appearance.
        let image = NSImage(size: size, flipped: false) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: rect.height / 2, yRadius: rect.height / 2)
            NSColor.labelColor.withAlphaComponent(0.1).setFill()
            shape.fill()
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            shape.stroke()
            label.draw(at: NSPoint(x: 5, y: (rect.height - label.size().height) / 2))
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        // Centered on the text's lowercase letters, a little above the baseline.
        let body = NSFont.systemFont(ofSize: bodySize)
        attachment.bounds = NSRect(x: 0, y: ((body.xHeight - size.height) / 2).rounded(), width: size.width, height: size.height)
        let out = NSMutableAttributedString(attachment: attachment)
        // No `.link`: the text view would show the raw URL as a tooltip on top of the preview.
        // The text view handles a click on the pill itself.
        var attributes: [NSAttributedString.Key: Any] = [.citation: citation, .cursor: NSCursor.pointingHand]
        if let style { attributes[.paragraphStyle] = style }
        out.addAttributes(attributes, range: NSRange(location: 0, length: out.length))
        // A thin space on each side, as the page's pill margin.
        let gap = NSAttributedString(string: "\u{2009}", attributes: style.map { [.paragraphStyle: $0, .font: body] } ?? [.font: body])
        return [gap, out, gap].reduce(into: NSMutableAttributedString()) { $0.append($1) }
    }
}

/// The floating preview of a citation's source, shown while the pointer rests on its pill:
/// the site, the title in bold and the summary, on a rounded card like Arc's link previews.
/// A click on it opens the source. One panel serves the whole app.
@MainActor
public final class CitationPreview {
    public static let shared = CitationPreview()

    /// How long the pointer rests on a pill before the preview shows, and how long it may be
    /// off both the pill and the preview before the preview hides, as on the page.
    static let showDelay: Duration = .milliseconds(120)
    static let hideDelay: Duration = .milliseconds(200)
    static let width: CGFloat = 320

    /// The citation on screen, for the checks.
    public private(set) var shown: Citation?
    public var panel: NSPanel? { window }

    private var window: NSPanel?
    private var pending: Citation?
    private var timer: Task<Void, Never>?
    private var overPreview = false
    private var open: (URL) -> Void = { _ in }

    /// The pointer is on `citation`'s pill at `anchor` (screen coordinates), or on no pill.
    func hover(_ citation: Citation?, anchor: NSRect, open: @escaping (URL) -> Void) {
        guard let citation else {
            pending = nil
            if shown != nil && !overPreview { later(Self.hideDelay) { $0.hide() } }
            else if shown == nil { timer?.cancel() }
            return
        }
        guard citation != pending else { return }
        pending = citation
        if citation == shown { timer?.cancel(); return }
        later(Self.showDelay) { $0.show(citation, anchor: anchor, open: open) }
    }

    func hide() {
        timer?.cancel()
        pending = nil
        shown = nil
        overPreview = false
        window?.orderOut(nil)
    }

    private func later(_ delay: Duration, _ action: @escaping @MainActor (CitationPreview) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    private func show(_ citation: Citation, anchor: NSRect, open: @escaping (URL) -> Void) {
        self.open = open
        let panel = window ?? makePanel()
        window = panel
        let host = NSHostingView(rootView: CitationCard(citation: citation, hovering: { [weak self] in self?.previewHover($0) },
                                                        click: { [weak self] in self?.click(citation) }))
        let size = host.fittingSize
        panel.contentView = host
        panel.setFrame(Self.frame(size, below: anchor), display: false)
        shown = citation
        panel.orderFront(nil)
    }

    private func previewHover(_ inside: Bool) {
        overPreview = inside
        if inside { timer?.cancel() } else if pending == nil { later(Self.hideDelay) { $0.hide() } }
    }

    private func click(_ citation: Citation) {
        hide()
        if let url = URL(string: citation.url) { open(url) }
    }

    /// Under the pill, or over it when the screen has no room below, kept on the pill's screen.
    /// A pill on no screen (a check's window far off screen) keeps its preview beside it.
    static func frame(_ size: NSSize, below anchor: NSRect) -> NSRect {
        var origin = NSPoint(x: anchor.midX - size.width / 2, y: anchor.minY - 6 - size.height)
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame else {
            return NSRect(origin: origin, size: size)
        }
        let pad: CGFloat = 8
        origin.x = min(max(screen.minX + pad, origin.x), screen.maxX - size.width - pad)
        if origin.y < screen.minY + pad { origin.y = min(anchor.maxY + 6, screen.maxY - size.height - pad) }
        return NSRect(origin: origin, size: size)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

/// The preview card's content.
struct CitationCard: View {
    let citation: Citation
    let hovering: (Bool) -> Void
    let click: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "globe").imageScale(.small)
                Text(citation.site).lineLimit(1)
            }
            .font(Fonts.caption).foregroundStyle(.secondary)
            Text(citation.title).font(.system(size: Fonts.size(14), weight: .semibold)).foregroundStyle(.primary)
                .padding(.top, 2)
            if !citation.summary.isEmpty {
                Text(citation.summary).font(Fonts.small).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: CitationPreview.width, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover(perform: hovering)
        .onTapGesture(perform: click)
        .pointerStyle(.link)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isLink)
    }
}
