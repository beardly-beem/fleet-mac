import AppKit
import FleetModel
import SwiftUI

/// A Markdown table drawn by one AppKit view: header on the muted background, column alignment
/// and lines between rows. SwiftUI's Grid made one view per cell, which made a card with long
/// tables slow to open. Links in cells open on a click.
struct TableGridView: NSViewRepresentable {
    let table: MarkdownTable
    /// The width the table fills when its columns are narrower.
    let minWidth: CGFloat
    let actions: BoardActions

    func makeNSView(context: Context) -> TableGrid { TableGrid() }

    func updateNSView(_ view: TableGrid, context: Context) {
        view.onLink = { [actions] in _ = actions.handle($0) }
        view.set(table, minWidth: minWidth, size: TextRuns.bodySize)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: TableGrid, context: Context) -> CGSize? {
        view.size
    }
}

final class TableGrid: NSView {
    static let padX: CGFloat = 10, padY: CGFloat = 6, minColumn: CGFloat = 90

    var onLink: (URL) -> Void = { _ in }
    private var table: MarkdownTable?
    private var minWidth: CGFloat = 0
    private var textSize: CGFloat = 0
    /// Each row's cells, header first.
    private var cells: [[NSAttributedString]] = []
    private var columns: [CGFloat] = []
    private var rows: [CGFloat] = []
    private(set) var size = CGSize.zero

    override var isFlipped: Bool { true }

    /// `size` is the card text's size: the table is drawn a little smaller, and redrawn on a zoom.
    func set(_ table: MarkdownTable, minWidth: CGFloat, size points: CGFloat) {
        guard table != self.table || minWidth != self.minWidth || points != textSize else { return }
        self.table = table
        self.minWidth = minWidth
        textSize = points
        let header = NSFont.systemFont(ofSize: (points * 14 / 15).rounded(), weight: .semibold)
        let body = NSFont.systemFont(ofSize: (points * 13 / 15).rounded())
        cells = [table.header.map { TextRuns.inline($0, font: header, color: .labelColor) }]
            + table.rows.map { $0.map { TextRuns.inline($0, font: body, color: .labelColor) } }
        let count = cells.map(\.count).max() ?? 0
        columns = (0..<count).map { c in
            max(Self.minColumn, cells.map { $0.indices.contains(c) ? ceil($0[c].size().width) : 0 }.max() ?? 0) + 2 * Self.padX
        }
        let total = columns.reduce(0, +)
        if total < minWidth, count > 0 { columns = columns.map { $0 + (minWidth - total) / CGFloat(count) } }
        rows = cells.map { row in (row.map { ceil($0.size().height) }.max() ?? 0) + 2 * Self.padY }
        // One point of line between rows.
        size = CGSize(width: columns.reduce(0, +), height: rows.reduce(0, +) + CGFloat(max(rows.count - 1, 0)))
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var intrinsicContentSize: NSSize { size }

    override func draw(_ dirtyRect: NSRect) {
        guard let table else { return }
        var y: CGFloat = 0
        for (r, row) in cells.enumerated() {
            let height = rows[r]
            if r == 0 {
                NSColor.quaternarySystemFill.setFill()
                NSRect(x: 0, y: 0, width: size.width, height: height).fill()
            } else {
                NSColor.separatorColor.setFill()
                NSRect(x: 0, y: y, width: size.width, height: 1).fill()
                y += 1
            }
            if NSRect(x: 0, y: y, width: size.width, height: height).intersects(dirtyRect) {
                var x: CGFloat = 0
                for (c, text) in row.enumerated() where c < columns.count {
                    text.draw(in: cellTextRect(text, x: x, y: y, column: c, alignment: table.alignment(c)))
                    x += columns[c]
                }
            }
            y += height
        }
    }

    private func cellTextRect(_ text: NSAttributedString, x: CGFloat, y: CGFloat, column: Int, alignment: MarkdownTable.Alignment) -> NSRect {
        let width = ceil(text.size().width), room = columns[column] - 2 * Self.padX
        let left: CGFloat = switch alignment {
        case .leading: 0
        case .center: (room - width) / 2
        case .trailing: room - width
        }
        return NSRect(x: x + Self.padX + left, y: y + Self.padY, width: width + 1, height: ceil(text.size().height))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let table, let url = link(at: point, table: table) else { return super.mouseDown(with: event) }
        onLink(url)
    }

    /// The link under a point, found by laying out only the cell under it.
    private func link(at point: NSPoint, table: MarkdownTable) -> URL? {
        var y: CGFloat = 0
        for (r, row) in cells.enumerated() {
            if r > 0 { y += 1 }
            defer { y += rows[r] }
            guard point.y >= y && point.y < y + rows[r] else { continue }
            var x: CGFloat = 0
            for (c, text) in row.enumerated() where c < columns.count {
                defer { x += columns[c] }
                let rect = cellTextRect(text, x: x, y: y, column: c, alignment: table.alignment(c))
                guard rect.contains(point) else { continue }
                let storage = NSTextStorage(attributedString: text)
                let layout = NSLayoutManager()
                let container = NSTextContainer(size: rect.size)
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                storage.addLayoutManager(layout)
                var fraction: CGFloat = 0
                let index = layout.characterIndex(for: NSPoint(x: point.x - rect.minX, y: point.y - rect.minY), in: container,
                                                  fractionOfDistanceBetweenInsertionPoints: &fraction)
                guard index < storage.length else { return nil }
                return storage.attribute(.link, at: index, effectiveRange: nil) as? URL
            }
        }
        return nil
    }
}
