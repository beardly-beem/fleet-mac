import FleetModel
import SwiftUI

/// What a view does with a link or a Copy button. The app supplies the side effects.
public struct BoardActions: Sendable {
    /// Opens a web link in the default browser, or a card in the app.
    public var open: @MainActor @Sendable (LinkTarget) -> Void
    /// Puts text on the clipboard.
    public var copy: @MainActor @Sendable (String) -> Void
    /// What Cmd+V would paste into a box to the agent: images and files as attachments, and the text.
    public var clipboard: @MainActor @Sendable () -> Clipboard
    /// Reads files dropped or picked, as attachments.
    public var readFiles: @MainActor @Sendable ([URL]) -> [Attachment]
    /// Where the board serves a file that came with a message.
    public var uploadURL: @MainActor @Sendable (String) -> URL?

    public struct Clipboard: Sendable {
        public var files: [Attachment]
        public var text: String?
        public init(files: [Attachment], text: String?) {
            self.files = files
            self.text = text
        }
    }

    public init(open: @escaping @MainActor @Sendable (LinkTarget) -> Void, copy: @escaping @MainActor @Sendable (String) -> Void,
                clipboard: @escaping @MainActor @Sendable () -> Clipboard = { Clipboard(files: [], text: nil) },
                readFiles: @escaping @MainActor @Sendable ([URL]) -> [Attachment] = { _ in [] },
                uploadURL: @escaping @MainActor @Sendable (String) -> URL? = { _ in nil }) {
        self.open = open
        self.copy = copy
        self.clipboard = clipboard
        self.readFiles = readFiles
        self.uploadURL = uploadURL
    }

    public static let none = BoardActions(open: { _ in }, copy: { _ in })

    /// Card links travel inside text as this scheme, then come back to `open`.
    static let cardScheme = "chloe-card"

    static func cardURL(_ id: String) -> URL? {
        URL(string: "\(cardScheme):\(id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id)")
    }

    @MainActor
    func handle(_ url: URL) -> OpenURLAction.Result {
        if url.scheme == Self.cardScheme {
            open(.card(String(url.absoluteString.dropFirst(Self.cardScheme.count + 1)).removingPercentEncoding ?? ""))
        } else {
            open(.url(url.absoluteString))
        }
        return .handled
    }
}

private struct BoardActionsKey: EnvironmentKey {
    static let defaultValue = BoardActions.none
}

extension EnvironmentValues {
    public var boardActions: BoardActions {
        get { self[BoardActionsKey.self] }
        set { self[BoardActionsKey.self] = newValue }
    }
}

/// Card text as the board shows it. Fenced code gets a Copy button when `copyable`. `color`
/// is the text color, for text on a colored chat bubble.
public struct MarkdownView: View {
    let blocks: [MarkdownBlock]
    let copyable: Bool
    let color: Color
    @Environment(\.boardActions) private var actions

    public init(_ blocks: [MarkdownBlock], copyable: Bool = true, color: Color = .primary) {
        self.blocks = blocks
        self.copyable = copyable
        self.color = color
    }

    public var body: some View {
        // A plain stack. Markdown sits inside other stacks (a card's sections, each message of a
        // log), and a lazy stack nested there laid its items out in a loop that froze the app
        // (2026-12-08, a card rewritten while open). Text runs already keep the blocks few.
        VStack(alignment: .leading, spacing: TextRuns.blockSpacing) {
            ForEach(Array(Self.segments(blocks).enumerated()), id: \.offset) { _, segment in
                if segment.allSatisfy(TextRuns.isText) {
                    TextRunView(blocks: segment, color: color, actions: actions)
                } else {
                    ForEach(Array(segment.enumerated()), id: \.offset) { _, block in blockView(block) }
                }
            }
        }
        .environment(\.openURL, OpenURLAction { actions.handle($0) })
    }

    /// Consecutive text blocks go together into one TextKit view. Each other block stands alone.
    static func segments(_ blocks: [MarkdownBlock]) -> [[MarkdownBlock]] {
        var out: [[MarkdownBlock]] = []
        for block in blocks {
            if TextRuns.isText(block), let last = out.last, last.allSatisfy(TextRuns.isText) {
                out[out.count - 1].append(block)
            } else {
                out.append([block])
            }
        }
        return out
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let runs):
            InlineText(runs, color: color)
        case .heading(let runs):
            InlineText(runs, font: Fonts.heading, color: Color.primary).padding(.top, 4)
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(i + 1)." : "•").font(Fonts.body).foregroundStyle(Color.secondary)
                            .frame(minWidth: 14, alignment: .trailing)
                        InlineText(item, color: color)
                    }
                }
            }
        case .table(let table):
            TableView(table: table)
        case .code(let code):
            CodeBlock(code: code, copy: copyable ? { actions.copy(code) } : nil)
        case .quote(let runs):
            InlineText(runs, color: Color.secondary)
                .padding(.leading, 12).padding(.vertical, 2)
                .overlay(alignment: .leading) { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 3) }
        }
    }
}

/// One stretch of inline Markdown as a single Text, so it wraps and selects as one.
public struct InlineText: View {
    let runs: [InlineRun]
    let font: Font
    let color: Color

    public init(_ runs: [InlineRun], font: Font = Fonts.body, color: Color = Color.primary) {
        self.runs = runs
        self.font = font
        self.color = color
    }

    public var body: some View {
        Text(Self.attributed(runs, font: font, color: color))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    static func attributed(_ runs: [InlineRun], font: Font, color: Color) -> AttributedString {
        var out = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var f = run.code ? Fonts.inlineCode : font
            // A citation in a quote: its [n] smaller and in the link color. Only text runs draw the pill.
            if run.citation != nil { f = .system(size: Fonts.size(11), weight: .semibold) }
            if run.bold { f = f.bold() }
            if run.italic { f = f.italic() }
            piece.font = f
            // On a colored bubble a link keeps the text's color and is underlined, so it never
            // disappears into the bubble.
            let plainText = color == .primary
            piece.foregroundColor = run.link == nil || !plainText ? color : Color.accentColor
            if run.link != nil && !plainText { piece.underlineStyle = .single }
            // A tint of the text's own color, so code reads on any background.
            if run.code { piece.backgroundColor = color.opacity(0.14) }
            switch run.link {
            case .url(let s): piece.link = URL(string: s)
            case .card(let id): piece.link = BoardActions.cardURL(id)
            case nil: break
            }
            out += piece
        }
        return out
    }
}

/// A Markdown table, scrolling sideways when it is wider than the card. TableGridView draws it.
struct TableView: View {
    let table: MarkdownTable
    @Environment(\.boardActions) private var actions
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            TableGridView(table: table, minWidth: width, actions: actions)
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .scrollIndicators(.automatic)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.border))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Fenced code in a box with its own Copy button, which copies the block exactly.
struct CodeBlock: View {
    let code: String
    let copy: (() -> Void)?
    @State private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal) {
                Text(code).font(Fonts.code).foregroundStyle(Color.primary).textSelection(.enabled)
                    .fixedSize().padding(.horizontal, 12).padding(.vertical, 12)
                    .padding(.trailing, copy == nil ? 0 : 56)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let copy {
                Button(copied ? "Copied" : "Copy") {
                    copy()
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                }
                .buttonStyle(.glass).controlSize(.small).padding(8)
            }
        }
        // A dark well that reads on the window and on either chat bubble.
        .background(Color.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
