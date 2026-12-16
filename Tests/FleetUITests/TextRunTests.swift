import AppKit
import SwiftUI
import Testing
@testable import FleetModel
@testable import FleetUI

@MainActor
struct TextRunTests {
    static var blocks: [MarkdownBlock] { Markdown.parse("""
    First paragraph with **bold**, `code` and a [link](https://example.com).

    - one
    - two

    Last paragraph.
    """).filter { TextRuns.isText($0) } }

    /// Why the text view compares sources: its storage never equals a fresh build of the same
    /// text, so a string comparison replaced the text on every update.
    @Test func storageNeverEqualsAFreshBuild() {
        let view = RunTextView(usingTextLayoutManager: true)
        view.textStorage?.setAttributedString(TextRuns.attributed(Self.blocks, color: .labelColor))
        #expect(view.textStorage?.isEqual(to: TextRuns.attributed(Self.blocks, color: .labelColor)) == false)
    }

    @Test func sameSourceReplacesTheTextOnce() {
        let view = RunTextView(usingTextLayoutManager: true)
        let source = RunTextView.Source(blocks: Self.blocks, color: .primary, size: 15)
        #expect(view.show(source))
        _ = view.height(forWidth: 300)
        #expect(!view.show(source))
        #expect(!view.measured.isEmpty)
        #expect(view.show(RunTextView.Source(blocks: Self.blocks, color: .secondary, size: 15)))
        #expect(view.show(RunTextView.Source(blocks: Array(Self.blocks.dropLast()), color: .secondary, size: 15)))
        // A zoom changes the size, so the text is drawn again, once.
        #expect(view.show(RunTextView.Source(blocks: Array(Self.blocks.dropLast()), color: .secondary, size: 21)))
        #expect(!view.show(RunTextView.Source(blocks: Array(Self.blocks.dropLast()), color: .secondary, size: 21)))
    }
}
