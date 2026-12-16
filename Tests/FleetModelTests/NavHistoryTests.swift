import FleetModel
import Testing

struct NavHistoryTests {
    @Test func backAndForwardKeepEachPlaceAsItWasLeft() {
        var h = NavHistory<String>()
        #expect(!h.canGoBack && !h.canGoForward)
        h.visit(from: "quest card a", to: "focus")
        h.visit(from: "focus scrolled", to: "quick")
        #expect(h.back(from: "quick") == "focus scrolled")
        #expect(h.back(from: "focus scrolled") == "quest card a")
        #expect(h.back(from: "quest card a") == nil)
        #expect(h.forward(from: "quest card a, scrolled") == "focus scrolled")
        #expect(h.back(from: "focus scrolled") == "quest card a, scrolled")
    }

    @Test func aNewVisitDropsThePlacesAhead() {
        var h = NavHistory<String>()
        h.visit(from: "a", to: "b")
        h.visit(from: "b", to: "c")
        _ = h.back(from: "c")
        h.visit(from: "b", to: "d")
        #expect(!h.canGoForward)
        #expect(h.back(from: "d") == "b")
        h.visit(from: "b", to: "b")
        #expect(h.canGoForward)
    }
}
