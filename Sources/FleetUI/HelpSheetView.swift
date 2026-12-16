import FleetModel
import SwiftUI

/// Every shortcut by menu, built from the same list as the menus (Cmd+/ or Help > Keyboard
/// Shortcuts). Esc, Cmd+/ again or a click outside closes it.
public struct HelpSheetView: View {
    let model: BoardModel

    public init(model: BoardModel) { self.model = model }

    public var body: some View {
        ZStack {
            ModalScrim { model.showingHelp = false }
            // Three columns show every shortcut at once. A window too narrow for them gets two,
            // which scroll.
            ViewThatFits(in: .horizontal) {
                sheet(Self.wide)
                sheet(Self.narrow)
            }
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard Shortcuts")
    }

    /// Card is the longest menu, so it has a column to itself either way.
    static let wide = [["View"], ["Go", "Help"], ["Card"]]
    static let narrow = [["View", "Go", "Help"], ["Card"]]
    static let rowWidth: CGFloat = 300

    private func sheet(_ columns: [[String]]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Keyboard Shortcuts").font(Fonts.title)
                Text("1 to 9 switch views too, and 1 to 5 pick a time while Snooze is open.")
                    .font(Fonts.small).foregroundStyle(.secondary)
                HStack(alignment: .top, spacing: 40) {
                    ForEach(columns, id: \.self) { column in
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(column, id: \.self) { menu in group(menu) }
                        }
                    }
                }
            }
            .padding(28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: CGFloat(columns.count) * Self.rowWidth + CGFloat(columns.count - 1) * 40 + 56)
        .frame(maxHeight: 640)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func group(_ menu: String) -> some View {
        let items = Shortcuts.help().first { $0.menu == menu }?.items ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text(menu).font(Fonts.heading)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.shortcut.title)
                    Spacer(minLength: 16)
                    Text([item.shortcut.keyText, item.also?.keyText].compactMap { $0 }.joined(separator: "  or  "))
                        .foregroundStyle(.secondary)
                }
                .frame(width: Self.rowWidth)
            }
        }
    }
}
