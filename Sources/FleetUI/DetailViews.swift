import FleetModel
import SwiftUI

/// The detail column: the selected card, waiting item or the chat, with every action.
public struct DetailColumn: View {
    @Bindable var model: BoardModel
    /// The user's finger or wheel is moving the detail, for the scroll log.
    @State private var detailScrolling = false

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        if case .chat(let messages) = model.detail {
            ChatPane(model: model, messages: messages)
                .overlay { FocusEdge(model: model, pane: .detail) }
        } else {
            scrolling
        }
    }

    private var scrolling: some View {
        ScrollView {
            // A plain stack. It holds one detail with a bounded number of sections, so a lazy
            // one saved nothing, and its placement loop froze the app twice on 2026-12-08 (a
            // card rewritten while open, then a plain refetch with a long card selected).
            VStack(spacing: 16) {
                switch model.detail {
                case .none: placeholder("Pick a card. Start with the Quest log.")
                case .gone: placeholder("That item is gone. \(AgentName.current) may have closed it.")
                case .card(let d): CardDetailView(detail: d, model: model)
                case .waiting(let w): WaitingDetailView(detail: w, model: model)
                case .project(let p): ProjectDetailView(detail: p, model: model)
                case .chat: EmptyView()
                }
            }
            .frame(maxWidth: 820)
            .padding(.horizontal, 32).padding(.top, 24).padding(.bottom, 64)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($model.detailScroll)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { old, y in
            if !detailScrolling, abs(Double(y - old)) > ScrollLog.jump {
                ScrollLog.log.notice("detail: moved \(Int(y - old)) pt without the user, to \(Int(y)) of \(Int(model.detailHeight))")
            }
            model.detailOffset = y
        }
        .onScrollPhaseChange { _, phase in detailScrolling = [.tracking, .interacting, .decelerating].contains(phase) }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, h in model.detailHeight = h }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentInsets.top }) { _, top in model.detailInset = top }
        .overlay { FocusEdge(model: model, pane: .detail) }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).foregroundStyle(Color(nsColor: .tertiaryLabelColor)).padding(.top, 80)
    }
}

/// A grouped section of the detail, as System Settings groups its rows: a quiet fill, no border.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A thin line along the top of the pane that has the keyboard, and a loading bar while
/// something is being done on the open card. The detail keeps an open card's line, dimmed, while
/// the keyboard is elsewhere, since a click on a list row leaves the keyboard on the list. It
/// reads the model in its own body, so a change of focus or of what runs redraws only the line.
struct FocusEdge: View {
    let model: BoardModel
    let pane: BoardModel.Pane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let focused = model.focus == pane
        if focused || pane == .detail && cardOpen {
            let look = model.edgeLook
            let color = Palette.edge(look.effort, in: model.view)
            VStack(spacing: 0) {
                Group {
                    if look.working {
                        LoadingBar(color: color, calm: reduceMotion)
                    } else {
                        Rectangle().fill(color)
                    }
                }
                .frame(height: 2)
                .opacity(focused ? 1 : Palette.edgeDimmed)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
        }
    }

    private var cardOpen: Bool {
        if case .card = model.detail { true } else { false }
    }
}

/// An indeterminate loading bar: a bright band sweeps left to right over a dim track. `calm`
/// (Reduce Motion) pulses the track gently in its place. Core Animation plays it in the render
/// server, so the main thread does nothing per frame, and it ends when the bar leaves.
public struct LoadingBar: NSViewRepresentable {
    let color: Color
    let calm: Bool
    public init(color: Color, calm: Bool) { self.color = color; self.calm = calm }

    public func makeNSView(context: Context) -> SweepView { SweepView() }

    public func updateNSView(_ view: SweepView, context: Context) {
        view.show(color, calm: calm)
    }
}

/// The loading bar's layers: a dim track and a gradient band that moves across it.
public final class SweepView: NSView {
    static let sweep: CFTimeInterval = 1.4
    static let pulse: CFTimeInterval = 1.2

    private let track = CALayer()
    private let band = CAGradientLayer()
    private var color = Color.accentColor
    private var calm = false
    /// The width the animation was set up for, so only a real resize restarts it.
    private var animatedWidth: CGFloat = -1

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(track)
        layer?.addSublayer(band)
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Restarts the animation only when the look changes, so a redraw of the pane never jumps it.
    func show(_ color: Color, calm: Bool) {
        guard color != self.color || calm != self.calm else { return }
        self.color = color
        self.calm = calm
        animatedWidth = -1
        needsLayout = true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        animatedWidth = -1
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        guard bounds.width != animatedWidth else { return }
        animatedWidth = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tint = NSColor(color)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.backgroundColor = tint.withAlphaComponent(calm ? 0.9 : 0.3).cgColor
            band.colors = [tint.withAlphaComponent(0).cgColor, tint.cgColor, tint.withAlphaComponent(0).cgColor]
        }
        track.frame = bounds
        let width = max(bounds.width * 0.3, 1)
        band.frame = CGRect(x: -width, y: 0, width: width, height: bounds.height)
        band.isHidden = calm
        track.removeAllAnimations()
        band.removeAllAnimations()
        if calm {
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 0.4
            glow.toValue = 1
            glow.duration = Self.pulse
            glow.autoreverses = true
            glow.repeatCount = .infinity
            glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            track.add(glow, forKey: "pulse")
        } else {
            let move = CABasicAnimation(keyPath: "position.x")
            move.fromValue = -width / 2
            move.toValue = bounds.width + width / 2
            move.duration = Self.sweep
            move.repeatCount = .infinity
            band.add(move, forKey: "sweep")
        }
        CATransaction.commit()
    }
}

/// A section title inside a card: Background, What I found, Your call.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Fonts.section).foregroundStyle(Color.secondary).padding(.bottom, 8)
    }
}

/// The card id under the title, with a copy button that shows while the pointer is on the line.
/// A double-click selects only part of a hyphenated id, so the button copies it whole and shows
/// a check for a moment.
struct CardIDLine: View {
    let id: String
    @Environment(\.boardActions) private var actions
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(id).font(Fonts.cardID).foregroundStyle(Color.secondary).textSelection(.enabled)
            Button {
                actions.copy(id)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(Fonts.small).foregroundStyle(copied ? Color.green : Color.secondary)
                    // The icon fades, not the button, so the button stays in the accessibility tree.
                    .opacity(hovering || copied ? 1 : 0)
            }
            .buttonStyle(.borderless)
            .help("Copy card id")
            .accessibilityLabel(copied ? "Copied card id" : "Copy card id")
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

public struct CardDetailView: View {
    let detail: CardDetail
    let model: BoardModel
    @Environment(\.openURL) private var openURL

    public init(detail: CardDetail, model: BoardModel) {
        self.detail = detail
        self.model = model
    }

    public var body: some View {
        Panel {
            Text(detail.title).font(Fonts.title).foregroundStyle(Color.primary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            CardIDLine(id: detail.id).padding(.top, 2)
            FlowLayout(spacing: 8) {
                ChipView(detail.meta.status)
                ChipView(detail.meta.source)
                if let p = detail.meta.project { ChipView(p) }
                HStack(spacing: 4) {
                    RelativeTimeText(detail.meta.created)
                    if let u = detail.meta.updated { Text("\u{00B7}"); RelativeTimeText(u) }
                }
                .font(Fonts.small).foregroundStyle(Color.secondary)
                if let s = detail.meta.sourceURL.flatMap(URL.init(string:)) {
                    Button("Open source") { openURL(s) }.buttonStyle(.link).font(Fonts.small)
                }
                if let s = detail.meta.snoozedUntil { meta(s) }
            }
            .padding(.top, 12)
            if let invalid = detail.invalid {
                Text(invalid).font(Fonts.small).foregroundStyle(Color.orange).padding(.horizontal, 12).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.chip(.orange).fill, in: RoundedRectangle(cornerRadius: 8)).padding(.top, 12)
            }
            switch detail.body {
            case .legacy(let blocks):
                MarkdownView(blocks).padding(.top, 20)
            case .sections(let sections):
                ForEach(sections, id: \.title) { s in
                    VStack(alignment: .leading, spacing: 0) { SectionTitle(s.title); MarkdownView(s.blocks) }.padding(.top, 20)
                }
            }
            DecisionView(detail: detail, model: model)
            CardControls(detail: detail, model: model).padding(.top, 16)
        }
        if let drafts = detail.drafts, let card = model.currentCard, card.id == detail.id {
            DraftsView(drafts: drafts, card: card, model: model)
        }
        if !detail.activity.isEmpty {
            ActivityPanel(lines: detail.activity, model: model)
        }
    }

    private func meta(_ text: String) -> some View {
        Text(text).font(Fonts.small).foregroundStyle(Color.secondary)
    }
}

/// What happened to the card, folded under one header with its count. A click on the header, or
/// Space while it has the keyboard, unfolds it. Every card shares the one fold, for the session.
struct ActivityPanel: View {
    let lines: [CardDetail.ActivityLine]
    let model: BoardModel

    var body: some View {
        let open = model.activityOpen
        Panel {
            Button { model.activityOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: Fonts.size(11), weight: .semibold)).foregroundStyle(Color.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text("Activity").font(Fonts.heading).foregroundStyle(Color.primary)
                    Text("\(lines.count)").font(Fonts.small).foregroundStyle(Color.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Activity, \(lines.count) \(lines.count == 1 ? "entry" : "entries")")
            .accessibilityValue(open ? "open" : "folded")
            .accessibilityHint(open ? "Folds the activity" : "Shows the activity")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        if i > 0 { Divider().overlay(Palette.border) }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(line.when).foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                            InlineText(line.text, font: Fonts.small, color: Color.secondary)
                        }
                        .font(Fonts.small).padding(.vertical, 8)
                    }
                }
                .padding(.top, 8)
            }
        }
    }
}

public struct WaitingDetailView: View {
    let detail: WaitingDetail
    let model: BoardModel
    @Environment(\.openURL) private var openURL

    public init(detail: WaitingDetail, model: BoardModel) {
        self.detail = detail
        self.model = model
    }

    private func open(_ selection: Selection) {
        if case .card(let id) = selection { model.open(card: id) } else { model.select(selection) }
    }

    public var body: some View {
        Panel {
            Text(detail.what).font(Fonts.title).foregroundStyle(Color.primary)
            FlowLayout(spacing: 8) {
                ChipView(detail.person)
                if let s = detail.since { Text(s).font(Fonts.small).foregroundStyle(Color.secondary) }
                if let d = detail.due { Text(d).font(Fonts.small).foregroundStyle(Color.secondary) }
                if let u = detail.url.flatMap(URL.init(string:)) {
                    Button("Open source") { openURL(u) }.buttonStyle(.link).font(Fonts.small)
                }
            }
            .padding(.top, 12)
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Context")
                if let context = detail.context { MarkdownView(context, copyable: false) }
                else { Text(WaitingDetail.noContext).font(Fonts.body).foregroundStyle(Color.primary) }
            }
            .padding(.top, 20)
            if let rel = detail.relatedCard {
                VStack(alignment: .leading, spacing: 4) {
                    SectionTitle("Related card")
                    Button(rel.title) { open(rel.selection) }.buttonStyle(.glass).controlSize(.large)
                }
                .padding(.top, 20)
            }
            if !detail.others.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SectionTitle("Also waiting on \(detail.person.text.replacingOccurrences(of: "Waiting on ", with: ""))")
                    FlowLayout(spacing: 8) {
                        ForEach(detail.others, id: \.selection) { o in
                            Button(o.title) { open(o.selection) }.buttonStyle(.borderless)
                        }
                    }
                }
                .padding(.top, 20)
            }
            Button("Tell \(AgentName.midSentence)") { model.focusComposer(.waiting(detail.key)) }.buttonStyle(.glass).controlSize(.large).padding(.top, 20)
        }
    }
}

/// A conversation: the chat, or a card's Tell panel log. The agent's messages render as Markdown,
/// The user's as plain text. `typing` adds the agent's dots, or "Queued" while the agent does not have it yet.
public struct ChatLogView: View {
    let messages: [Message]
    let cardIDs: Set<String>
    let empty: String
    let typing: ReplyState?
    /// Lays out only the messages on screen, for the full chat's 200 and more.
    let lazy: Bool

    public init(messages: [Message], cardIDs: Set<String>, empty: String = "No messages yet. Say hi.", typing: ReplyState? = nil, lazy: Bool = false) {
        self.messages = messages
        self.cardIDs = cardIDs
        self.empty = empty
        self.typing = typing
        self.lazy = lazy
    }

    /// The full chat is lazy. The Tell panel is laid out whole: a lazy log guesses the height of
    /// the notes off screen and corrects it as they come into view, and a log anchored to its
    /// end moves by every correction below what the user reads, which pulled him down mid-scroll.
    public var body: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: 12) { rows }
        } else {
            VStack(alignment: .leading, spacing: 12) { rows }
        }
    }

    @ViewBuilder private var rows: some View {
        if messages.isEmpty {
            Text(empty).foregroundStyle(Color(nsColor: .tertiaryLabelColor)).frame(maxWidth: .infinity).padding(24)
        }
        ForEach(Array(messages.enumerated()), id: \.offset) { _, m in
            MessageView(message: m, cardIDs: cardIDs)
        }
        if let typing {
            ReplyStateView(typing).bubble(Color(nsColor: .quaternarySystemFill))
        }
    }
}

/// The room a note leaves on its other side: 60 points in the wide chat. The Tell panel's narrow
/// panel sets 24, so a sentence still fits on a line.
private struct NoteGutterKey: EnvironmentKey {
    static let defaultValue: CGFloat = 60
}

extension EnvironmentValues {
    var noteGutter: CGFloat {
        get { self[NoteGutterKey.self] }
        set { self[NoteGutterKey.self] = newValue }
    }
}

struct MessageView: View {
    /// The room a note leaves on the other side.
    @Environment(\.noteGutter) private var gutter
    let message: Message
    let cardIDs: Set<String>
    @Environment(\.boardActions) private var actions

    var body: some View {
        HStack {
            if !message.fromChloe { Spacer(minLength: gutter) }
            VStack(alignment: .leading, spacing: 4) {
                if !message.text.isEmpty {
                    MarkdownView(message.blocks(cardIDs: cardIDs), copyable: false,
                                 color: message.fromChloe ? Color.primary : Color.white)
                }
                ForEach(message.files, id: \.self) { path in
                    file(path)
                }
                Text(TimeText.note(message.at, now: .now)).font(Fonts.caption).opacity(0.65)
                    .help(TimeText.when(message.at))
                    .foregroundStyle(message.fromChloe ? Color.primary : Color.white)
            }
            .bubble(message.fromChloe ? Color(nsColor: .quaternarySystemFill) : Color.accentColor)
            if message.fromChloe { Spacer(minLength: gutter) }
        }
    }

    /// Images show inline, other files as links. Either opens the file from the board.
    @ViewBuilder
    private func file(_ path: String) -> some View {
        let url = actions.uploadURL(path)
        let open = { if let url { actions.open(.url(url.absoluteString)) } }
        if Attachment(name: path, data: Data()).isImage, let url {
            Button(action: open) {
                AsyncImage(url: url) { image in image.resizable().aspectRatio(contentMode: .fit) } placeholder: { ProgressView().controlSize(.small) }
                    .frame(maxWidth: 260, maxHeight: 200, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain).help(Message.fileName(path))
        } else {
            Button(Message.fileName(path), action: open).buttonStyle(.link).font(Fonts.caption)
                .foregroundStyle(message.fromChloe ? Color.accentColor : Color.white)
        }
    }
}

/// The full chat: the log opens on the newest message and sticks to it unless the user scrolls up,
/// with the box below. The log is lazy, so a long chat shows in the frame it is opened.
struct ChatPane: View {
    let model: BoardModel
    let messages: [Message]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                ChatLogView(messages: model.actions.withPending(messages, for: .chat), cardIDs: model.cardIDs,
                            typing: model.actions.replyState(messages, for: .chat, board: Conversation.chloeTyping(model.chat) ? .chloeHasIt : nil), lazy: true)
                    .frame(maxWidth: 820).padding(.horizontal, 32).padding(.vertical, 24).frame(maxWidth: .infinity)
            }
            .pinnedToEnd("chat")
            ComposerView(model: model, conversation: .chat, cardID: nil)
                .frame(maxWidth: 820).padding(.horizontal, 32).padding(.vertical, 16).frame(maxWidth: .infinity)
        }
    }
}

/// The Tell panel's title and close button, in the title bar's row over the panel, level with the
/// window buttons and the sidebar button as the panel runs up under the title bar as the sidebar
/// does. The title bar pill's item holds it in the room it keeps for the panel (TopBarTrailSlot):
/// a view of the panel's own there would sit under that item, which takes its clicks.
struct TellChloeHeader: View {
    let model: BoardModel

    var body: some View {
        HStack {
            Text("Tell \(AgentName.midSentence)").font(Fonts.heading).foregroundStyle(Color.primary).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Button { model.hideTellChloe() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .help("Hide Tell \(AgentName.midSentence) (\u{2318}R, or Esc)").accessibilityLabel("Hide Tell \(AgentName.midSentence)")
        }
        // The room starts at the pill's 8 point gap and ends at the panel's right edge; inside
        // the panel the text keeps the log's 16 point margin.
        .padding(.leading, BoardLayout.panelInset + 16).padding(.trailing, 16)
    }
}

/// The inspector beside the detail: the Tell panel log for the selected card or waiting item,
/// on its newest note as the chat is, and the box to write to the agent. A waiting item's notes travel on its card.
public struct InspectorView: View {
    let model: BoardModel

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        // Its title and close button are in the title bar, over the panel (TellChloeHeader).
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                Group {
                    switch model.detail {
                    case .card(let d): ChatLogView(messages: model.actions.withPending(d.conversation, for: .card(d.id)), cardIDs: model.cardIDs, empty: "No notes on this card yet.", typing: typing(d.id, d.conversation))
                    case .waiting(let w) where w.relatedCard == nil:
                        Text(WaitingDetail.noCardNote).font(Fonts.small).foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    case .waiting(let w):
                        ChatLogView(messages: model.conversation.map { model.actions.withPending(w.conversation, for: $0.0) } ?? w.conversation, cardIDs: model.cardIDs, empty: "No notes on this card yet.", typing: w.relatedCard?.selection.cardID.flatMap { typing($0, w.conversation) })
                    default: EmptyView()
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
            }
            .pinnedToEnd("tell-chloe", key: model.selection)
            .clipped()
            .environment(\.noteGutter, 24)
            if let (conversation, cardID) = model.conversation, conversation != .chat, cardID != nil {
                ComposerView(model: model, conversation: conversation, cardID: cardID).padding(12)
            }
        }
        .overlay { FocusEdge(model: model, pane: .inspector) }
        .sidePanel()
    }

    /// What shows under the notes: the user's note on its way, then the agent's dots or Queued.
    private func typing(_ cardID: String, _ log: [Message]) -> ReplyState? {
        let board = model.lists.flatMap { ReplyState(cardID: cardID, replying: $0.board.replying) }
        guard let (conversation, _) = model.conversation else { return board }
        return model.actions.replyState(log, for: conversation, board: board)
    }
}
