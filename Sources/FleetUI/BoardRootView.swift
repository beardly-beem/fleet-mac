import AppKit
import FleetModel
import SwiftUI

/// The native board window: the views in a glass sidebar, the chosen view's list, the detail and
/// the Tell panel inspector, with the board's status in the toolbar and the watcher warning on top.
public struct BoardRootView: View {
    @Bindable var model: BoardModel
    let avatar: NSImage?
    let actions: BoardActions

    public init(model: BoardModel, avatar: NSImage?, actions: BoardActions) {
        self.model = model
        self.avatar = avatar
        self.actions = actions
    }

    /// The system's sidebar button asks to hide the sidebar. The board folds it instead.
    @State private var columns = NavigationSplitViewVisibility.all
    /// The Tell panel's ideal width while it is open: the saved width as it opens, then left alone.
    /// A new ideal re-lays out every split pane in the window, and a width saved during a layout
    /// pass (the mouse held down while a card opens) fed back into that pass until AppKit gave
    /// up and quit the app (Dec 8). A width saved while it is open takes effect at the next open.
    @State private var tellChloeIdeal: CGFloat?

    public var body: some View {
        // The sidebar is always there. Its toolbar button and Ctrl+Cmd+S fold it to a rail of
        // icons and back, rather than hiding it. Prep banners run across the top, above it.
        VStack(spacing: 0) {
            PrepBannersView(model: model)
            NavigationSplitView(columnVisibility: $columns) {
                let rail = model.railShown
                Group {
                    if rail { SidebarRail(model: model) } else { SidebarView(model: model) }
                }
                .navigationSplitViewColumnWidth(min: rail ? BoardLayout.railWidth : 200, ideal: rail ? BoardLayout.railWidth : 230,
                                                max: rail ? BoardLayout.railWidth : 300)
            } content: {
                ListColumn(model: model).navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 460)
            } detail: {
                VStack(spacing: 0) {
                    if let banner = model.lists.flatMap({ BoardStatus.banner(watcherLastRun: $0.board.watcherLastRun, now: $0.now) }) {
                        BannerView(banner)
                    }
                    if let skipped = BoardStatus.skippedBanner(model.skipped) { BannerView(skipped) }
                    DetailColumn(model: model)
                }
                // The detail fills its column, whatever its content's own width.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A panel on the window's background, as a web app's page box:
                // inset from the edges, rounded, with a hairline edge.
                .floatingPanel()
                // The toolbar runs over the Tell panel too, so the pill draws its own glass and keeps
                // the panel's width clear on its right: it sits at the detail's right edge.
                .toolbar {
                    ToolbarSpacer(.flexible)
                    ToolbarItem(placement: .primaryAction) {
                        TopBarTrailSlot(model: model)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
                .inspector(isPresented: Binding(get: { model.inspectorAvailable }, set: { model.inspectorPresented($0) })) {
                    InspectorView(model: model)
                        // Outermost: a geometry reader after it hid these limits and fixed the
                        // column at 270 points, so its left edge would not drag.
                        .inspectorColumnWidth(min: TellChloeWidth.range.lowerBound, ideal: tellChloeIdeal ?? model.tellChloeWidth,
                                              max: TellChloeWidth.range.upperBound)
                }
                .onChange(of: model.inspectorAvailable, initial: true) { _, shown in if shown { tellChloeIdeal = model.tellChloeWidth } }
            }
        }
        // The window's width, not a column's: it changes only when the window is resized, so
        // folding the sidebar cannot feed back into it.
        .onGeometryChange(for: Bool.self, of: { $0.size.width < BoardLayout.narrowWindow }) { model.windowNarrow = $0 }
        // Here, not on the sidebar: a hidden sidebar's views are gone and would never hear it.
        .onChange(of: columns) { before, now in
            // One flip per press: a hide can pass through more than one state on its way.
            guard before == .all, now != .all else { return }
            model.sidebarRail.toggle()
            columns = .all
        }
        .overlay { if let palette = model.search { SearchPaletteView(model: model, palette: palette) } }
        .overlay { if model.showingHelp { HelpSheetView(model: model) } }
        // The title bar shows no title: the lead pill carries the greeting and the count. The
        // window keeps its title for the Window menu and Mission Control (NativeBoard sets it).
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.perform(.back) } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.history.canGoBack).help("Back (\u{2318}[)").accessibilityLabel("Back")
                Button { model.perform(.forward) } label: { Image(systemName: "chevron.right") }
                    .disabled(!model.history.canGoForward).help("Forward (\u{2318}])").accessibilityLabel("Forward")
            }
            ToolbarItem(placement: .navigation) { TopBarLead(avatar: avatar, status: status) }
        }
        .environment(\.boardActions, actions)
        .environment(\.openURL, OpenURLAction { actions.handle($0) })
        .environment(\.colorScheme, .dark)
        .font(Fonts.body)
    }

    /// The greeting and the "needs you" count.
    private var status: String {
        let greeting = BoardStatus.greeting(hour: Calendar.current.component(.hour, from: .now))
        return [greeting, model.lists?.needsYou].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// The agent's picture at the start of the toolbar.
public struct TopBarLead: View {
    let avatar: NSImage?
    let status: String

    public init(avatar: NSImage?, status: String) {
        self.avatar = avatar
        self.status = status
    }

    public var body: some View {
        HStack(spacing: 8) {
            AvatarView(avatar, size: 24)
            Text(status).font(Fonts.small).foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
        .padding(.leading, 4).padding(.trailing, 12)
    }
}

/// Connection, usage ring, the bell and the chat button.
public struct TopBarTrail: View {
    let model: BoardModel
    /// The height of the toolbar's own glass around the back and forward buttons.
    public static let height: CGFloat = 36

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Circle().fill(model.connection.isProblem ? Color.red : model.connection == .live ? Color.green : Color(nsColor: .tertiaryLabelColor))
                    .frame(width: 7, height: 7)
                Text(model.connection.text).font(Fonts.small)
                    .foregroundStyle(model.connection.isProblem ? Color.red : Color(nsColor: .tertiaryLabelColor))
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: 280)
                    .help(model.connection.text)
            }
            .accessibilityElement(children: .combine)
            if let lists = model.lists, let ring = UsageRing(lists.board.claudeUsage, now: lists.now) {
                UsageRingView(ring)
            }
            BellButton(model: model)
            Button { model.openChat() } label: {
                Image(systemName: "bubble.left").overlay(alignment: .topTrailing) {
                    if let badge = ChatUnread.badge(model.chatUnread) {
                        CountBadge(text: badge).offset(x: 8, y: -8)
                    }
                }
            }
            .help("Chat with \(AgentName.midSentence) (\u{2318}8)")
            .accessibilityLabel(model.chatUnread > 0 ? "Chat with \(AgentName.midSentence), \(model.chatUnread) new" : "Chat with \(AgentName.midSentence)")
        }
        // Room inside the toolbar's glass pill, so nothing runs into its edges.
        .padding(.horizontal, 12)
        .fixedSize()
    }
}

/// The bell: how many things need the user, and the list of them. A pick opens its card or the chat.
struct BellButton: View {
    @Bindable var model: BoardModel

    var body: some View {
        Button { model.showingBell.toggle() } label: {
            Image(systemName: "bell").overlay(alignment: .topTrailing) {
                if let badge = Unseen.badge(model.needsYou.count) {
                    CountBadge(text: badge).offset(x: 8, y: -8)
                }
            }
        }
        .help("What needs you")
        .accessibilityLabel(model.needsYou.isEmpty ? "Nothing needs you" : "\(model.needsYou.count) things need you")
        .popover(isPresented: $model.showingBell, arrowEdge: .bottom) { BellList(model: model) }
    }
}

/// One bell item: a click opens it and marks it read, the check beside it only marks it read.
struct BellRow: View {
    let model: BoardModel
    let entry: Unseen.Entry

    var body: some View {
        HStack(spacing: 0) {
            Button { model.open(entry) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: entry.symbol).foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).lineLimit(1)
                        Text(entry.kind).font(Fonts.small).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.onMarkRead(entry) } label: { Image(systemName: "checkmark.circle") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).padding(.horizontal, 12)
                .help("Mark as read").accessibilityLabel("Mark \(entry.title) as read")
        }
    }
}

struct BellList: View {
    let model: BoardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Needs you").font(Fonts.heading)
                Spacer()
                if !model.needsYou.isEmpty {
                    Button("Clear all") { model.onMarkRead(nil) }.buttonStyle(.borderless)
                        .help("Mark everything here read. An item comes back when its card changes.")
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 4)
            if model.needsYou.isEmpty {
                Text("Nothing needs you right now.").foregroundStyle(.secondary).padding(12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.needsYou, id: \.key) { BellRow(model: model, entry: $0) }
                }
            }
            .frame(maxHeight: 420)
        }
        .padding(.vertical, 12)
        .frame(width: 340)
    }
}

/// The status pill in its place: as tall as the left pill (the back and forward buttons' glass),
/// and clear of the Tell panel on its right, where the Tell panel's header sits. The Tell panel's width is
/// read here, not in the board's body: it changes during layout, and a read there made every
/// column lay out again. The width
/// is the panel's on screen at every step of its slide, so the pill moves with the panel's edge
/// as it opens and closes, on the same timing and curve.
struct TopBarTrailSlot: View {
    let model: BoardModel

    var body: some View {
        HStack(spacing: 0) {
            TopBarTrail(model: model)
                .frame(height: TopBarTrail.height)
                .glassEffect(.regular, in: Capsule())
            // Only as wide as the panel on screen, so it clicks only there and leaves with it.
            TellChloeHeader(model: model)
                .frame(width: model.inspectorWidth, alignment: .leading).clipped().contentShape(Rectangle())
        }
    }
}
