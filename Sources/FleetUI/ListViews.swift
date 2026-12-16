import FleetModel
import SwiftUI

/// The sidebar: the three main views, then the rest, as a native source list on glass.
public struct SidebarView: View {
    let model: BoardModel

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        let nav = model.lists?.nav ?? []
        List(selection: Binding(get: { model.view }, set: { if let v = $0, v != model.view { model.show(v) } })) {
            Section("Today") {
                ForEach(nav.filter { $0.view.isTile }, id: \.view) { SidebarRow($0, keyHint: model.showingKeyHints).tag($0.view) }
            }
            Section("Board") {
                ForEach(nav.filter { !$0.view.isTile }, id: \.view) { SidebarRow($0, keyHint: model.showingKeyHints).tag($0.view) }
            }
        }
        .listStyle(.sidebar)
    }
}

/// The chosen view's items, grouped as the board groups them, with its empty or closing text.
/// The selection follows the model, and the list has the keyboard while the model says so.
public struct ListColumn: View {
    let model: BoardModel
    @FocusState private var focused: Bool
    /// The list's width when its rows were last measured, and a count bumped each time the width
    /// settles somewhere else, which draws a new list that measures its rows again.
    @State private var measuredWidth: CGFloat?
    @State private var remeasures = 0
    @State private var widthSettling: Task<Void, Never>?

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        ScrollViewReader { proxy in
            List(selection: Binding(get: { model.selection }, set: { if let s = $0 { model.select(s) } })) {
                if model.view == .quest, let headline = model.lists?.headline {
                    Text(headline).font(Fonts.small).foregroundStyle(.secondary).selectionDisabled()
                }
                ForEach(Array(model.sections.enumerated()), id: \.offset) { _, section in
                    Section {
                        ForEach(section.rows, id: \.self) { row in
                            Group {
                                if let selection = row.selection { rowView(row).tag(selection) }
                                else { rowView(row).selectionDisabled() }
                            }
                            .id(row)
                        }
                    } header: {
                        if let title = section.title {
                            HStack(spacing: 8) {
                                Text(title)
                                if let n = section.count { Text("\(n)").foregroundStyle(.tertiary) }
                            }
                        }
                    }
                }
                if let note = model.lists?.note(model.view) {
                    Text(note).font(Fonts.small).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center).padding(.vertical, 20).selectionDisabled()
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            // The list measures each row at its full width. An always-shown scroll bar took 17
            // points from the rows after that, so a row that wraps at the narrower width came
            // out too short and the row or header below covered its end (Dec 8). The app's
            // scroll bars are all overlay bars (main.swift), which take no width.
            .focused($focused)
            // The table keeps each row's measured height. A new text size, or a new width (a title
            // that wraps onto another line), draws a new list, which measures every row again,
            // then shows the selected row.
            .id(ListMeasure(textStep: TextScale.shared.step, remeasures: remeasures))
            .onChange(of: model.selection) { _, selection in
                guard let row = model.sections.flatMap(\.rows).first(where: { $0.selection == selection }) else { return }
                proxy.scrollTo(row)
            }
            .onChange(of: ListMeasure(textStep: TextScale.shared.step, remeasures: remeasures)) {
                guard let row = model.sections.flatMap(\.rows).first(where: { $0.selection == model.selection }) else { return }
                DispatchQueue.main.async { proxy.scrollTo(row) }
            }
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width.rounded() }, action: widthChanged)
        }
        .onChange(of: model.focus, initial: true) { _, f in focused = f == .list }
    }

    /// Waits for the width to hold still for 150 ms, so dragging the window or a column edge draws
    /// one new list at the end instead of one per step. The first width is the one the rows were
    /// measured at, so it draws nothing.
    private func widthChanged(to width: CGFloat) {
        widthSettling?.cancel()
        guard let measured = measuredWidth else { measuredWidth = width; return }
        guard width != measured else { return }
        widthSettling = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            measuredWidth = width
            remeasures += 1
        }
    }

    @ViewBuilder
    private func rowView(_ row: BoardLists.Row) -> some View {
        switch row {
        case .quest(let q): QuestRowView(row: q)
        case .card(let c): CardRowView(row: c)
        case .waiting(let w): WaitingRowView(row: w)
        case .project(let p): ProjectRowView(row: p)
        }
    }
}

/// What the list's rows were measured for. When it changes the list is drawn anew.
private struct ListMeasure: Hashable {
    let textStep: Int
    let remeasures: Int
}

public struct QuestRowView: View {
    let row: BoardLists.QuestRow

    public init(row: BoardLists.QuestRow) { self.row = row }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // An open item has no badge, a cleared one a check.
            if row.cleared {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: Fonts.size(17))).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Palette.questCleared)
            }
            // The time sits under the title, not beside it: a column for "Before 5 PM MT" left
            // the title and the why half the row, wrapped over twice the lines.
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(Fonts.listTitleStrong).strikethrough(row.cleared)
                if let when = row.when {
                    Text(when).font(Fonts.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let why = row.why { Text(why).font(Fonts.small).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
        .opacity(row.cleared ? 0.55 : 1)
    }
}

public struct CardRowView: View {
    let row: CardRowInfo

    public init(row: CardRowInfo) { self.row = row }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title).font(Fonts.listTitle).lineLimit(2)
            FlowLayout {
                ForEach(row.chips, id: \.self) { ChipView($0) }
                if let reply = row.reply { ReplyStateView(reply) }
                // One time per row: the last update, or the age of a card never updated. The
                // card itself shows both.
                Group {
                    if let until = row.snoozedUntil { Text(until) }
                    if let updated = row.updated { RelativeTimeText(updated) } else if let age = row.age { RelativeTimeText(age) }
                }
                .font(Fonts.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

public struct WaitingRowView: View {
    let row: BoardLists.WaitingRow

    public init(row: BoardLists.WaitingRow) { self.row = row }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title).font(Fonts.listTitle).lineLimit(2)
            FlowLayout {
                if let since = row.since { Text(since).font(Fonts.caption).foregroundStyle(.secondary) }
                if let due = row.due { ChipView(due) }
                if row.noContext { ChipView(Chip("No context yet")) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}
