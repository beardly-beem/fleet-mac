import AppKit
import FleetModel
import SwiftUI

/// A stretch of Markdown text blocks (paragraphs, headings and lists) drawn by TextKit in one
/// text view. SwiftUI laid each block out as its own Text, which made a long card slow to open.
/// Tables, code and quotes stay SwiftUI views beside it.
struct TextRunView: NSViewRepresentable {
    let blocks: [MarkdownBlock]
    let color: Color
    let actions: BoardActions

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> RunTextView {
        let view = RunTextView(usingTextLayoutManager: true)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        // Each link carries its own color, so the view adds only the hand cursor.
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: RunTextView, context: Context) {
        context.coordinator.actions = actions
        view.openCitation = { [actions] in _ = actions.handle($0) }
        TextRunUpdates.count += 1
        if view.show(RunTextView.Source(blocks: blocks, color: color, size: TextRuns.bodySize)) { TextRunUpdates.textSets += 1 }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: RunTextView, context: Context) -> CGSize? {
        let width = min(proposal.width ?? 600, 10_000)
        return CGSize(width: width, height: view.height(forWidth: width))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var actions = BoardActions.none

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
            CitationPreview.shared.hide()
            if let url { _ = actions.handle(url) }
            return true
        }
    }
}

/// The text view, which remembers its height for the last width it was asked about.
final class RunTextView: NSTextView {
    /// The text's size is part of it, so a zoom redraws the text, and only a zoom does.
    struct Source: Equatable {
        var blocks: [MarkdownBlock]
        var color: Color
        var size: CGFloat
    }

    /// What the text was built from, so an update with the same blocks and color changes nothing.
    private(set) var source: Source?
    /// Heights by width. SwiftUI asks at several widths in one layout (the column, the window's
    /// probes), and each new ask is a full layout of the text.
    var measured: [CGFloat: CGFloat] = [:]
    /// Opens a citation's source from its pill or its preview.
    var openCitation: (URL) -> Void = { _ in }
    /// The citation pill under the pointer, so moving within one pill does nothing.
    private var hovered: Citation?

    /// Shows the text built from `source`. Returns false, changing nothing, when it already shows
    /// it. Compared by source, never by the attributed string: the text storage fixes paragraph
    /// styles across each paragraph's newline, so what it holds never equals a fresh build, and
    /// replacing the text on every update made SwiftUI lay the view out and update it again, in a
    /// loop that froze the window.
    @discardableResult
    func show(_ source: Source) -> Bool {
        guard source != self.source else { return false }
        self.source = source
        textStorage?.setAttributedString(TextRuns.attributed(source.blocks, color: NSColor(source.color), size: source.size))
        measured = [:]
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["citations"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: ["citations": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        hoverCitation(at: convert(event.locationInWindow, from: nil))
    }

    /// A pill has no link (a link would add a raw URL tooltip over the preview), so its click is handled here.
    override func mouseDown(with event: NSEvent) {
        guard let hit = citation(at: convert(event.locationInWindow, from: nil)), let url = URL(string: hit.citation.url) else {
            return super.mouseDown(with: event)
        }
        CitationPreview.shared.hide()
        openCitation(url)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverCitation(at: nil)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, hovered != nil { hoverCitation(at: nil) }
        super.viewWillMove(toWindow: newWindow)
    }

    /// Tells the preview which pill the pointer is on, if any. Only a change of pill reaches it.
    func hoverCitation(at point: NSPoint?) {
        let hit = point.flatMap(citation(at:))
        guard hit?.citation != hovered else { return }
        hovered = hit?.citation
        CitationPreview.shared.hover(hit?.citation, anchor: hit?.rect ?? .zero, open: openCitation)
    }

    /// The citation pill at a point in the view, with its frame on screen.
    func citation(at point: NSPoint) -> (citation: Citation, rect: NSRect)? {
        guard let storage = textStorage, storage.length > 0, let window else { return nil }
        let index = characterIndexForInsertion(at: point)
        for i in [index - 1, index] where i >= 0 && i < storage.length {
            guard let c = storage.attribute(.citation, at: i, effectiveRange: nil) as? Citation else { continue }
            let onScreen = firstRect(forCharacterRange: NSRange(location: i, length: 1), actualRange: nil)
            let rect = convert(window.convertFromScreen(onScreen), from: nil)
            if rect.insetBy(dx: -1, dy: -2).contains(point) { return (c, onScreen) }
        }
        return nil
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        if let height = measured[width] { return height }
        guard let layout = textLayoutManager, let container = textContainer else { return 0 }
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: layout.documentRange)
        let height = ceil(layout.usageBoundsForTextContainer.height)
        // A live resize asks at every width on the way. Only the recent ones come back.
        if measured.count >= 16 { measured.removeAll() }
        measured[width] = height
        return height
    }
}

/// How often text runs were updated and how often their text was replaced, for the checks that
/// a re-render settles.
@MainActor
public enum TextRunUpdates {
    public internal(set) static var count = 0
    public internal(set) static var textSets = 0
}

/// The attributed text for a run of text blocks, with the same fonts, colors and spacing the
/// SwiftUI blocks used.
@MainActor
enum TextRuns {
    /// Card text at the app's text size: 15 point at the default step.
    static var bodySize: CGFloat { Fonts.size(15) }
    /// Space between blocks, as MarkdownView's stack had.
    static let blockSpacing: CGFloat = 8

    /// Blocks TextKit draws. The rest stay SwiftUI views.
    static func isText(_ block: MarkdownBlock) -> Bool {
        switch block {
        case .paragraph, .heading, .list: true
        case .table, .code, .quote: false
        }
    }

    static func attributed(_ blocks: [MarkdownBlock], color: NSColor, size bodySize: CGFloat = bodySize) -> NSAttributedString {
        let headingSize = (bodySize * 17 / 15).rounded()
        let out = NSMutableAttributedString()
        for (i, block) in blocks.enumerated() {
            let last = i == blocks.count - 1
            switch block {
            case .paragraph(let runs):
                append(runs, to: out, font: .systemFont(ofSize: bodySize), color: color, style: style(after: last ? 0 : blockSpacing))
            case .heading(let runs):
                let s = style(after: last ? 0 : blockSpacing)
                s.paragraphSpacingBefore = i == 0 ? 0 : 4
                append(runs, to: out, font: .systemFont(ofSize: headingSize, weight: .semibold), color: .labelColor, style: s)
            case .list(let ordered, let items):
                for (n, item) in items.enumerated() {
                    let s = style(after: n == items.count - 1 ? (last ? 0 : blockSpacing) : 2)
                    s.tabStops = [NSTextTab(textAlignment: .left, location: 20)]
                    s.headIndent = 20
                    let marker = NSAttributedString(string: (ordered ? "\(n + 1)." : "\u{2022}") + "\t", attributes: [
                        .font: NSFont.systemFont(ofSize: bodySize), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: s,
                    ])
                    if out.length > 0 { out.append(NSAttributedString(string: "\n")) }
                    out.append(marker)
                    append(item, to: out, font: .systemFont(ofSize: bodySize), color: color, style: s, newParagraph: false)
                }
            case .table, .code, .quote:
                break
            }
        }
        return out
    }

    private static func style(after spacing: CGFloat) -> NSMutableParagraphStyle {
        let s = NSMutableParagraphStyle()
        s.paragraphSpacing = spacing
        return s
    }

    private static func append(_ runs: [InlineRun], to out: NSMutableAttributedString, font: NSFont, color: NSColor,
                               style: NSParagraphStyle, newParagraph: Bool = true) {
        if newParagraph && out.length > 0 { out.append(NSAttributedString(string: "\n")) }
        out.append(inline(runs, font: font, color: color, style: style))
    }

    /// One stretch of inline Markdown, by the same rules as InlineText: code tinted in the text's
    /// own color, links in the accent color, or on a colored bubble in the text's color and underlined.
    static func inline(_ runs: [InlineRun], font: NSFont, color: NSColor, style: NSParagraphStyle? = nil) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let plainText = color == .labelColor || color == NSColor(Color.primary)
        for run in runs {
            if let citation = run.citation {
                out.append(CitationPill.string(citation, size: font.pointSize, style: style))
                continue
            }
            var f = run.code ? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular) : font
            if run.bold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
            if run.italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: f, .foregroundColor: run.link == nil || !plainText ? color : NSColor.controlAccentColor,
            ]
            if let style { attributes[.paragraphStyle] = style }
            if run.link != nil && !plainText { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if run.code { attributes[.backgroundColor] = color.withAlphaComponent(0.14) }
            switch run.link {
            case .url(let s): if let url = URL(string: s) { attributes[.link] = url }
            case .card(let id): if let url = BoardActions.cardURL(id) { attributes[.link] = url }
            case nil: break
            }
            out.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return out
    }
}
