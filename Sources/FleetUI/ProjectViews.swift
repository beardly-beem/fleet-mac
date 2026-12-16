import FleetModel
import SwiftUI

/// A row of the Projects view: name, Linear status and health, target, milestone progress,
/// counts, the first few items, who it waits on and the last change.
public struct ProjectRowView: View {
    let row: ProjectRow

    public init(row: ProjectRow) { self.row = row }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.name).font(Fonts.listTitleStrong).lineLimit(1)
                Spacer(minLength: 4)
                if let last = row.lastChange { Text(last).font(Fonts.caption).foregroundStyle(.secondary) }
            }
            FlowLayout {
                if let kind = row.kindLabel { ChipView(Chip(kind)) }
                if let status = row.status { ChipView(Chip(status, .blue)) }
                if let health = row.health { ChipView(health) }
                if let target = row.target { Text(target).font(Fonts.caption).foregroundStyle(.secondary) }
            }
            if let milestone = row.milestone {
                HStack(spacing: 8) {
                    Text(milestone).font(Fonts.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let p = row.progress {
                        ProgressView(value: p).progressViewStyle(.linear).frame(maxWidth: 120)
                        Text("\(Int((p * 100).rounded()))%").font(Fonts.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            Text(row.counts).font(Fonts.caption).foregroundStyle(.secondary)
            ForEach(row.items, id: \.self) { item in
                Label(item, systemImage: "circle.dotted").font(Fonts.small).lineLimit(1).labelStyle(.titleAndIcon)
            }
            ForEach(row.waiting, id: \.self) { w in
                Label(w, systemImage: "clock").font(Fonts.small).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// A project's detail: its summary, every issue, task, card and waiting item, and the Linear link.
/// The arrow keys walk the items and Return opens one.
public struct ProjectDetailView: View {
    let detail: ProjectDetail
    let model: BoardModel

    public init(detail: ProjectDetail, model: BoardModel) {
        self.detail = detail
        self.model = model
    }

    public var body: some View {
        Panel {
            Text(detail.row.name).font(Fonts.title)
            FlowLayout(spacing: 8) {
                if let kind = detail.row.kindLabel { ChipView(Chip(kind)) }
                if let status = detail.row.status { ChipView(Chip(status, .blue)) }
                if let health = detail.row.health { ChipView(health) }
                if let target = detail.row.target { Text(target).font(Fonts.small).foregroundStyle(.secondary) }
                if let last = detail.row.lastChange { Text("Changed " + last).font(Fonts.small).foregroundStyle(.secondary) }
            }
            .padding(.top, 12)
            if let milestone = detail.row.milestone {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Milestone")
                    Text(milestone)
                    if let p = detail.row.progress { ProgressView(value: p) { EmptyView() } currentValueLabel: { Text("\(Int((p * 100).rounded()))% done") } }
                }
                .padding(.top, 20)
            }
            if let note = detail.staleNote {
                Label(note, systemImage: "exclamationmark.triangle").font(Fonts.small).foregroundStyle(.orange).padding(.top, 16)
            }
            if let url = detail.url {
                Button("Open in Linear") { model.onOpenURL(url) }
                    .buttonStyle(.glassProminent).controlSize(.large).help("\u{2318}O").padding(.top, 20)
            }
        }
        if detail.items.isEmpty {
            Panel { Text("Nothing open in this project.").foregroundStyle(.secondary) }
        }
        ForEach(kinds, id: \.self) { kind in
            Panel {
                SectionTitle(kind.rawValue)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(detail.items.enumerated()).filter { $0.element.kind == kind }, id: \.offset) { i, item in
                        itemRow(item, current: model.focus == .detail && model.projectItem == i)
                    }
                }
            }
        }
    }

    private var kinds: [ProjectDetail.Item.Kind] {
        var seen: [ProjectDetail.Item.Kind] = []
        for item in detail.items where !seen.contains(item.kind) { seen.append(item.kind) }
        return seen
    }

    private func itemRow(_ item: ProjectDetail.Item, current: Bool) -> some View {
        Button {
            if let target = item.target { model.openProjectItem(target) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).foregroundStyle(item.target == nil ? Color.primary : Color.accentColor)
                    if let d = item.detail, !d.isEmpty { Text(d).font(Fonts.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if case .url = item.target { Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary) }
            }
            .padding(.vertical, 4).padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rowHighlight(current)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.target == nil)
    }
}
