import AppKit
import FleetModel
import SwiftUI

/// A small rounded label in one of the board's chip colors. A chip with a link opens it.
public struct ChipView: View {
    let chip: Chip
    @Environment(\.openURL) private var openURL

    public init(_ chip: Chip) { self.chip = chip }

    public var body: some View {
        let colors = Palette.chip(chip.tone)
        let label = Text(chip.text).font(Fonts.chip).foregroundStyle(chip.url == nil ? colors.text : Color.accentColor)
            .lineLimit(1).padding(.horizontal, 8).frame(height: 18)
            .background(colors.fill, in: Capsule())
        if let url = chip.url.flatMap(URL.init(string:)) {
            Button { openURL(url) } label: { label }.buttonStyle(.plain).help(url.absoluteString)
        } else {
            label
        }
    }
}

/// The agent's picture in a circle. The image is drawn from the full 512 pixel file at the
/// screen's scale, so it stays sharp on Retina.
public struct AvatarView: View {
    let image: NSImage?
    let size: CGFloat

    public init(_ image: NSImage?, size: CGFloat = 30) {
        self.image = image
        self.size = size
    }

    public var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high).antialiased(true) }
            else { Circle().fill(.quaternary) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.separator))
        .accessibilityLabel(AgentName.current)
    }
}

/// A count in a small capsule on a toolbar or rail icon. Fixed size: an overlay offers its
/// icon's own width, which cut a long count to "...".
struct CountBadge: View {
    let text: String
    var tint = Palette.new

    var body: some View {
        Text(text).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).fixedSize()
            .background(tint, in: Capsule())
    }
}

/// Why an action failed, under the part of the card it is about. Selectable, to copy it to the agent.
struct ErrorLine: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(Fonts.small).foregroundStyle(Palette.error).textSelection(.enabled)
    }
}

/// The dimmed board behind search and the shortcut sheet. A click on it closes them.
struct ModalScrim: View {
    let close: () -> Void

    var body: some View {
        Color.black.opacity(0.25).ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: close)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A message's bubble in the chat and the Tell panel, also around the agent's working dots.
    func bubble(_ fill: Color) -> some View {
        padding(.horizontal, 12).padding(.vertical, 8)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// The row the keyboard is on, in search results and a project's items.
    func rowHighlight(_ on: Bool) -> some View {
        background(on ? Color.accentColor.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A key as the help sheet and the snooze list show it.
public struct KeyCap: View {
    let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text).font(Fonts.code).foregroundStyle(.secondary)
            .frame(minWidth: 20, minHeight: 18).padding(.horizontal, 4)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// One view in the sidebar, on one line: its symbol and name, with the count as a badge (red
/// when something is late, the new color for unread chat). What the view holds is the tooltip.
/// A main view with nothing left shows a green check and "Done".
public struct SidebarRow: View {
    let entry: BoardLists.NavEntry
    /// Shows the view's key (Cmd+number) in place of the badge, while Command is held.
    let keyHint: Bool

    public init(_ entry: BoardLists.NavEntry, keyHint: Bool = false) {
        self.entry = entry
        self.keyHint = keyHint
    }

    public var body: some View {
        Label {
            Text(entry.view.title).lineLimit(1)
        } icon: {
            Image(systemName: entry.done ? "checkmark.circle.fill" : entry.view.symbol)
                .foregroundStyle(entry.done ? Palette.done : Color.accentColor)
        }
        .badge(keyHint ? Text("\u{2318}\(entry.view.key)").foregroundStyle(.primary)
               : entry.done ? Text("Done").foregroundStyle(Palette.done) : entry.count.map(count))
        .help("\(entry.view.title) (\u{2318}\(entry.view.key)): \(entry.subtitle)")
    }
}

extension SidebarRow {
    private func count(_ n: Int) -> Text {
        switch entry.tone {
        case .late: Text("\(n)").foregroundStyle(Palette.late)
        case .new: Text("\(n)").foregroundStyle(Palette.new).fontWeight(.semibold)
        case nil: Text("\(n)")
        }
    }
}

/// Where a Tell panel note stands: three dots while it is on its way and once the agent has it,
/// "Queued" when the agent has not picked it up. The note itself shows in the log at once, so the
/// dots are the only sign of the send.
public struct ReplyStateView: View {
    let state: ReplyState
    let animated: Bool
    /// `animated: false` holds the dots still, for a picture that must not change between renders.
    public init(_ state: ReplyState, animated: Bool = true) { self.state = state; self.animated = animated }

    public var body: some View {
        // One dots view for the send and for the agent at work, so the hand-over never restarts them.
        if state == .queued {
            Text("Queued").font(Fonts.small).foregroundStyle(.secondary)
        } else {
            WorkingDots(animated: animated).accessibilityElement()
                .accessibilityLabel(state == .sending ? "Sending to \(AgentName.midSentence)" : "\(AgentName.current) is on it")
        }
    }
}

/// The agent's working dots: three dots that rise and brighten in turn, as the web board's do.
/// The animation runs from the display's own clock, so it keeps going when the window is
/// not key, and it ends when the dots leave the screen. Reduce motion holds them still.
public struct WorkingDots: View {
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Frames drawn, for the dots check to see the animation run and stop.
    @MainActor public static var framesDrawn = 0

    public init(animated: Bool = true) { self.animated = animated }

    public var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation) { context in
                dots(at: context.date.timeIntervalSinceReferenceDate)
                    .onChange(of: context.date) { Self.framesDrawn += 1 }
            }
        } else {
            dots(at: nil)
        }
    }

    private func dots(at time: TimeInterval?) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                let pose = time.map { DotPulse.pose(dot: index, at: $0) } ?? DotPulse.Pose(opacity: 0.6, lift: 0)
                Circle().fill(.secondary).frame(width: 6, height: 6)
                    .opacity(pose.opacity).offset(y: -pose.lift)
            }
        }
        .frame(height: 12)
    }
}

/// The web board's `@keyframes dot`: each dot spends 1.2 seconds resting at 0.25 opacity,
/// rising 3 points to full opacity at 30% and back by 60%. The dots start 0.15 seconds apart.
public enum DotPulse {
    public struct Pose: Equatable, Sendable {
        public var opacity: Double
        public var lift: Double
    }

    public static let period = 1.2
    public static let delay = 0.15

    public static func pose(dot: Int, at time: TimeInterval) -> Pose {
        let shifted = time - Double(dot) * delay
        let phase = (shifted.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period) / period
        // Up over 0 to 0.3, down over 0.3 to 0.6, each eased in and out, then at rest.
        let up: Double
        if phase < 0.3 { up = phase / 0.3 } else if phase < 0.6 { up = 1 - (phase - 0.3) / 0.3 } else { up = 0 }
        let eased = up * up * (3 - 2 * up)
        return Pose(opacity: 0.25 + 0.75 * eased, lift: 3 * eased)
    }
}

/// The 7-day Claude plan usage ring: green, orange from 70%, red from 90%, faded when stale.
public struct UsageRingView: View {
    let ring: UsageRing
    public init(_ ring: UsageRing) { self.ring = ring }

    public var color: Color {
        switch ring.tone {
        case .normal: .green
        case .warn: .orange
        case .high: .red
        }
    }

    public var body: some View {
        HStack(spacing: 4) {
            ZStack {
                // A light track and a full-strength fill, thick enough to read at a glance.
                Circle().stroke(Color.white.opacity(0.28), lineWidth: 3.5)
                Circle().trim(from: 0, to: ring.percent / 100).stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 17, height: 17)
            Text("7d \(ring.label)").font(Fonts.small).monospacedDigit().foregroundStyle(.primary.opacity(0.85))
        }
        .opacity(ring.stale ? 0.45 : 1)
        .help(ring.tooltip)
        .accessibilityLabel(ring.tooltip.replacingOccurrences(of: "\n", with: ". "))
    }
}

/// The warning across the window when the watcher is stale.
public struct BannerView: View {
    let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(Fonts.small)
            .symbolRenderingMode(.multicolor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .glassEffect(.regular.tint(.red.opacity(0.35)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 12).padding(.top, 8)
    }
}

/// A row of views that wraps onto the next line when it runs out of room, like the page's chip rows.
public struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    public init(spacing: CGFloat = 8, lineSpacing: CGFloat = 8) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] = []
        var cur: (items: [Int], width: CGFloat, height: CGFloat) = ([], 0, 0)
        var y: CGFloat = 0
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = cur.items.isEmpty ? size.width : cur.width + spacing + size.width
            if needed > width, !cur.items.isEmpty {
                rows.append((cur.items, y, cur.width, cur.height))
                y += cur.height + lineSpacing
                cur = ([i], size.width, size.height)
            } else {
                cur = (cur.items + [i], needed, max(cur.height, size.height))
            }
        }
        if !cur.items.isEmpty { rows.append((cur.items, y, cur.width, cur.height)) }
        return rows
    }
}

/// Sizes shared by the board's layout.
public enum BoardLayout {
    /// The folded sidebar: room for an icon and its badge.
    static let railWidth: CGFloat = 68
    /// The center panel's inset from the window and the columns beside it.
    public static let panelInset: CGFloat = 8
    /// Below this window width an open Tell panel folds the sidebar: the card keeps about 500
    /// points at the Tell panel's default width.
    public static let narrowWindow: CGFloat = 1340
    /// As a web app's page box (radius xl).
    static let panelRadius: CGFloat = 12
}

extension View {
    /// The Tell panel as a second sidebar: the sidebar's own glass panel, set in from the window's
    /// top, right and bottom edges as the sidebar is from its top, left and bottom. Nothing is
    /// painted under it: the glass and the gutter around it sit on the window, as the sidebar's
    /// do, so both take the same tone on a real display.
    func sidePanel() -> some View {
        padding([.bottom, .trailing], BoardLayout.panelInset)
            .background {
                SidebarGlass()
                    .padding([.top, .bottom, .trailing], BoardLayout.panelInset)
                    .ignoresSafeArea()
            }
    }

    /// The detail as a panel: inset from the window edge, rounded, with only the board's
    /// low-contrast hairline as its edge. No glass and no shadow: on a real display the glass
    /// lights its own rim, which drew a bright outline around the whole panel.
    func floatingPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: BoardLayout.panelRadius, style: .continuous)
        return clipShape(shape)
            .overlay(shape.strokeBorder(Palette.border, lineWidth: 1).allowsHitTesting(false))
            // No top inset: the toolbar's safe area already sets the panel below it, and padding
            // there fed back into the toolbar's layout without end (AppKit stopped the app).
            .padding([.horizontal, .bottom], BoardLayout.panelInset)
    }
}

/// The folded sidebar: each view's symbol, its count as a small badge, and its name and key
/// in a tooltip. Click picks the view, as in the full sidebar.
public struct SidebarRail: View {
    let model: BoardModel

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        let nav = model.lists?.nav ?? []
        List {
            ForEach(Array(nav.enumerated()), id: \.element.view) { i, entry in
                if i > 0, entry.view.isTile != nav[i - 1].view.isTile { Divider().frame(width: 32).frame(maxWidth: .infinity) }
                RailButton(entry: entry, selected: entry.view == model.view) { model.show(entry.view) }
                    .frame(maxWidth: .infinity)
            }
        }
        .listStyle(.sidebar)
    }
}

struct RailButton: View {
    let entry: BoardLists.NavEntry
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: entry.done ? "checkmark.circle.fill" : entry.view.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(entry.done ? Palette.done : selected ? Color.primary : Color.accentColor)
                .frame(width: 40, height: 36)
                .background(selected ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if !entry.done, let count = entry.count, count > 0 {
                        // Loud only where something needs the user: the Today views, late items and
                        // unread chat. The other counts are quiet, as in the open sidebar.
                        CountBadge(text: "\(count)", tint: entry.tone == .late ? Palette.late : entry.tone == .new ? Palette.new
                                   : entry.view.isTile ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                            .offset(x: 6, y: -4)
                    }
                }
        }
        .buttonStyle(.plain)
        .help("\(entry.view.title) (\u{2318}\(entry.view.key))")
        .accessibilityLabel(entry.count.map { "\(entry.view.title), \($0)" } ?? entry.view.title)
    }
}

/// "5m ago" style text that moves on once a minute, with the full date on hover. Only this text
/// redraws on the minute, never the row or card around it.
struct RelativeTimeText: View {
    let time: RelativeTime

    init(_ time: RelativeTime) { self.time = time }

    var body: some View {
        TimelineView(.everyMinute) { context in Text(time.text(now: context.date)) }
            .help(time.full())
    }
}

/// The glass the system draws behind the sidebar: AppKit's concentric glass container (its
/// corners follow the window's) in its sidebar variant. AppKit gives the inspector the same
/// class edge to edge in another variant, a darker tone (45 against the sidebar's 40 in an off
/// screen picture), so the Tell panel makes its own in the sidebar's and the window hides the
/// system's (`NativeBoard.hideSystemGlass`). Both are private, so without them it is the
/// public glass, and `app-check.sh tell-chloe-panel` fails on the tone.
struct SidebarGlass: NSViewRepresentable {
    /// The sidebar's variant, read off its glass view on macOS 26.
    private static let sidebarVariant = 16

    func makeNSView(context: Context) -> NSGlassEffectView {
        let type = NSClassFromString("NSContainerConcentricGlassEffectView") as? NSGlassEffectView.Type ?? NSGlassEffectView.self
        let glass = type.init(frame: .zero)
        if glass.responds(to: NSSelectorFromString("set_variant:")) { glass.setValue(Self.sidebarVariant, forKey: "_variant") }
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {}
}
