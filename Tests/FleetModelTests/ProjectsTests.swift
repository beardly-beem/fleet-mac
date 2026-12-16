import FleetModel
import Foundation
import Testing

/// The Projects view's rules, on the sandbox board's own `/api/projects` answer
/// (Fixtures/api/projects.json).
struct ProjectsTests {
    static func summary() throws -> ProjectsSummary {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/api/projects.json")
        return try JSONDecoder().decode(ProjectsSummary.self, from: Data(contentsOf: url))
    }

    static let now = try! Date("2026-12-07T22:00:00Z", strategy: .iso8601)

    @Test func rowsKeepTheBoardsOrderThenOther() throws {
        let rows = ProjectRules.rows(try Self.summary(), now: Self.now)
        #expect(rows.map(\.name) == ["Data export", "Rollout (sample)", "Sample initiative", "Side quest", "Other"])
        #expect(rows[2].kindLabel == "Initiative")
    }

    @Test func aRowCarriesEveryField() throws {
        let row = ProjectRules.rows(try Self.summary(), now: Self.now)[1]
        #expect(row.status == "In Progress")
        #expect(row.health == Chip("At risk", .orange))
        #expect(row.target == "Target Dec 19")
        #expect(row.milestone == "General release" && row.progress == 0.4)
        #expect((row.cardCount, row.taskCount, row.issueCount) == (4, 1, 1))
        #expect(row.counts == "4 cards · 1 task · 1 issue")
        // The issue and its task share a title, so it is named once.
        #expect(row.items == ["Export the rollout list", "Reply to Dana in the rollout thread", "Three review replies on the sync PR"])
        #expect(row.lastChange == "7m ago")
    }

    @Test func otherHoldsWhatMatchedNoProject() throws {
        let s = try Self.summary()
        let other = try #require(ProjectRules.rows(s, now: Self.now).last)
        #expect(other.counts == "8 cards · 1 task")
        #expect(other.waiting == ["Robin: Signed order form", "IT: A separate API key"])
        #expect(ProjectRules.project(ProjectRules.otherKey, in: s)?.cards.count == 8)
    }

    @Test func finishedProjectsLeaveTheView() throws {
        var s = try Self.summary()
        s.projects[0].linear?.status = "Completed"
        #expect(!ProjectRules.rows(s, now: Self.now).map(\.name).contains("Data export"))
    }

    @Test func staleLinearDataShowsItsAge() throws {
        let s = try Self.summary()
        #expect(ProjectRules.staleNote(s.linear) == "Linear data 3h old. The last refresh failed: sandbox: linear is disabled")
        let fresh = ProjectsSummary.Freshness(fetchedAt: "x", ageSeconds: 600, error: nil, errorAt: nil)
        #expect(ProjectRules.staleNote(fresh) == nil)
        let old = ProjectsSummary.Freshness(fetchedAt: "x", ageSeconds: 3 * 86400, error: nil, errorAt: nil)
        #expect(ProjectRules.staleNote(old) == "Linear data 3d old.")
        #expect(ProjectRules.staleNote(.init(fetchedAt: nil, ageSeconds: nil, error: nil, errorAt: nil)) == "No Linear data yet.")
    }

    @Test func theDetailListsEveryItemWithWhereItLeads() throws {
        let s = try Self.summary()
        let rollout = try #require(ProjectRules.project("0a1b2c3d4e5f", in: s))
        let d = ProjectDetail(rollout, freshness: s.linear, now: Self.now)
        #expect(d.url == "https://linear.app/example/project/sample-rollout-0a1b2c3d4e5f")
        #expect(d.items.map(\.kind) == [.issue, .task, .card, .card, .card, .card])
        #expect(d.items[0].target == .url("https://linear.app/example/issue/EX-101"))
        #expect(d.items[0].detail == "EX-101 · In Progress · Sample Person")
        // The task builds EX-101, so it leads to that issue's page.
        #expect(d.items[1].target == .url("https://linear.app/example/issue/EX-101"))
        #expect(d.items[2].target == .card("fx-slack-thread"))

        let other = try #require(ProjectRules.project(ProjectRules.otherKey, in: s))
        let od = ProjectDetail(other, freshness: s.linear, now: Self.now)
        #expect(od.staleNote == nil)
        #expect(od.items.last?.target == .waiting(WaitingKey(person: "IT", what: "A separate API key")))
        #expect(od.items.last?.detail == "IT · 5d")
    }
}
