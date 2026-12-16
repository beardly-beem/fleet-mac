import SwiftUI

/// One line of the platform trial's checklist.
public struct TrialRow: Identifiable, Sendable {
    public enum State: Sendable { case waiting, passed, failed, skipped }

    public var id: String { title }
    public var title: String
    public var state: State
    public var detail: String

    public init(title: String, state: State, detail: String) {
        self.title = title
        self.state = state
        self.detail = detail
    }
}

/// The trial window: what each check is waiting for, and how it went.
public struct TrialChecklistView: View {
    let heading: String
    let rows: [TrialRow]
    let footer: String

    public init(heading: String, rows: [TrialRow], footer: String) {
        self.heading = heading
        self.rows = rows
        self.footer = footer
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(heading).font(Fonts.title)
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    symbol(row.state).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(Fonts.heading)
                        Text(row.detail).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
            Divider()
            Text(footer).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
    }

    @ViewBuilder
    private func symbol(_ state: TrialRow.State) -> some View {
        switch state {
        case .waiting: ProgressView().controlSize(.small)
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}
