import Foundation
import Testing
@testable import FleetModel

struct PrepBannersTests {
    /// 10:00 AM MST on Dec 8, 2026.
    let now = try! Date("2026-12-08T17:00:00Z", strategy: .iso8601)

    func meeting(_ id: String, startsIn minutes: Double) -> PrepMeeting {
        PrepMeeting(cardID: id, name: "Weekly standup", who: "Who: Pat, you.", start: now.addingTimeInterval(minutes * 60),
                    notice: Notice(id: "prep|\(id)", title: "", body: "", target: .card(id)))
    }

    func later(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

    @Test func showsFromTheAlertTimeUntilFifteenMinutesIn() {
        let m = meeting("prep-a", startsIn: 20)
        let b = PrepBanners()
        #expect(b.showing([m], now: now).isEmpty)
        #expect(b.showing([m], now: later(5)) == [m])
        #expect(b.showing([m], now: later(34)) == [m])
        #expect(b.showing([m], now: later(35)).isEmpty)
        #expect(b.nextChange([m], now: now) == later(5) && b.nextChange([m], now: later(5)) == later(35))
    }

    @Test func snoozesHideForFiveOrTenMinutes() {
        let m = meeting("prep-a", startsIn: 15)
        for minutes in [5, 10] {
            var b = PrepBanners()
            b.snooze(m, minutes: minutes, now: now)
            #expect(b.showing([m], now: later(Double(minutes) - 0.1)).isEmpty)
            #expect(b.showing([m], now: later(Double(minutes))) == [m])
            #expect(b.nextChange([m], now: now) == later(Double(minutes)))
        }
    }

    @Test func viewAndDismissCloseItForThatMeetingOnly() throws {
        let m = meeting("prep-a", startsIn: 10)
        var b = PrepBanners()
        b.snooze(m, minutes: 5, now: now)
        b.close(m)
        #expect(b.showing([m], now: later(6)).isEmpty)
        var moved = m
        moved.start = later(12)
        #expect(b.showing([moved], now: now) == [moved], "a moved meeting is a new alert")
        let saved = try JSONDecoder().decode(PrepBanners.self, from: JSONEncoder().encode(b))
        #expect(saved == b && saved.showing([m], now: later(6)).isEmpty, "the state survives a relaunch")
        b.keep(only: [moved])
        #expect(b == PrepBanners())
    }

    @Test func twoMeetingsDueTogetherStackSoonestFirst() {
        let a = meeting("prep-a", startsIn: 14), b = meeting("prep-b", startsIn: 10)
        var banners = PrepBanners()
        #expect(banners.showing([a, b], now: now) == [b, a])
        banners.close(b)
        #expect(banners.showing([a, b], now: now) == [a])
    }
}
