import FleetModel
import SwiftUI

/// The Cmd+K palette over the board: a glass card at the top of the window. Typing filters,
/// Up and Down move, Return opens, Esc, Cmd+K or a click outside closes.
public struct SearchPaletteView: View {
    @Bindable var model: BoardModel
    let palette: SearchPalette
    @FocusState private var fieldFocused: Bool
    @State private var query = ""

    public init(model: BoardModel, palette: SearchPalette) {
        self.model = model
        self.palette = palette
    }

    public var body: some View {
        ZStack(alignment: .top) {
            ModalScrim { model.closeSearch() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search cards and waiting items", text: $query)
                        .textFieldStyle(.plain).font(Fonts.searchField)
                        .focused($fieldFocused)
                        .onChange(of: query) { _, q in model.setSearchQuery(q) }
                        .onSubmit { model.openSearchResult() }
                        .onKeyPress(.downArrow) { model.moveSearch(1); return .handled }
                        .onKeyPress(.upArrow) { model.moveSearch(-1); return .handled }
                        .onKeyPress(.escape) { model.closeSearch(); return .handled }
                        .accessibilityLabel("Search")
                }
                .padding(16)
                Divider()
                results
            }
            .frame(width: 600)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.top, 60)
        }
        .onAppear {
            query = palette.query
            fieldFocused = true
        }
        // The field may not be in the window yet when the palette appears, and a view behind
        // it may still be taking the keyboard: ask again over the next few frames.
        .task {
            for _ in 0..<5 where !fieldFocused {
                try? await Task.sleep(for: .milliseconds(16))
                fieldFocused = true
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        let flat = palette.flat
        if flat.isEmpty {
            Text(palette.terms.isEmpty ? "No cards yet." : "No cards match.")
                .foregroundStyle(.secondary).padding(20).frame(maxWidth: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        let starts = Self.starts(palette.groups)
                        ForEach(Array(palette.groups.enumerated()), id: \.offset) { g, group in
                            HStack {
                                Text(group.group.rawValue).font(Fonts.chip).foregroundStyle(.secondary)
                                Text("\(group.results.count)").font(Fonts.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.top, g == 0 ? 4 : 12)
                            ForEach(Array(group.results.enumerated()), id: \.offset) { k, result in
                                row(result, index: starts[g] + k).id(starts[g] + k)
                            }
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 440)
                .onChange(of: palette.index) { _, i in proxy.scrollTo(i) }
            }
        }
    }

    private func row(_ r: Search.Result, index: Int) -> some View {
        let on = index == palette.index
        return Button { model.openSearchResult(index) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.marked(r.title, palette.terms)).font(Fonts.listTitleStrong).lineLimit(1)
                if let s = r.snippet { Text(Self.marked(s, palette.terms)).font(Fonts.caption).foregroundStyle(.secondary).lineLimit(2) }
                else if !r.meta.isEmpty { Text(r.meta).font(Fonts.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rowHighlight(on)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Where each group's results start in the flat list.
    static func starts(_ groups: [SearchPalette.Group]) -> [Int] {
        var at = 0
        return groups.map { g in defer { at += g.results.count }; return at }
    }

    /// The text with every term highlighted.
    static func marked(_ text: String, _ terms: [String]) -> AttributedString {
        var out = AttributedString(text)
        for r in Search.marks(text, terms: terms) {
            guard let lo = AttributedString.Index(r.lowerBound, within: out), let hi = AttributedString.Index(r.upperBound, within: out) else { continue }
            out[lo..<hi].backgroundColor = Color.yellow.opacity(0.35)
            out[lo..<hi].foregroundColor = Color.primary
        }
        return out
    }
}
