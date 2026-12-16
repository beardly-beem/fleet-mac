import FleetModel
import SwiftUI
import Testing
@testable import FleetUI

struct PaletteTests {
    @Test func effortTakesItsColorOnTheLineAndTheSidebarIcon() {
        #expect(Palette.edge(.quick) == Palette.quick)
        #expect(Palette.edge(.focus) == Palette.focus)
        #expect(Palette.edge(nil) == Color.accentColor)
        #expect(Palette.symbol(.quick) == Palette.quick)
        #expect(Palette.symbol(.focus) == Palette.focus)
        #expect(Palette.symbol(.everything) == Color.accentColor)
        #expect(Palette.quick == Color(nsColor: .systemYellow) && Palette.focus == Color(nsColor: .systemPurple))
    }
}
