import FleetModel
import Foundation
import Testing

struct AppLinkTests {
    @Test func linksRoundTrip() {
        for link: AppLink in [.board, .chat, .card("fx-big-brief"), .card("pr 1234/odd")] {
            #expect(AppLink(url: link.url) == link)
        }
        #expect(AppLink.card("ev_04e864").url.absoluteString == "chloe://card/ev_04e864")
        #expect(AppLink(.card("a")).target == .card("a") && AppLink(nil) == .board && AppLink.board.target == nil)
    }

    @Test func otherLinksAreNotOurs() {
        for text in ["https://linear.app/x", "chloe://card", "chloe://card/a/b", "chloe://settings", "mailto:kade@example.com"] {
            #expect(AppLink(url: URL(string: text)!) == nil, "\(text)")
        }
        #expect(AppLink(url: URL(string: "CHLOE://Chat")!) == .chat)
    }
}
