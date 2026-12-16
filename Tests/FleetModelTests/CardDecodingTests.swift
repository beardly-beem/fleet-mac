import Foundation
import Testing
@testable import FleetModel

/// The recorded fixtures are what a sandbox copy of the board server served for the fixture
/// cards (bench/sandbox.py record Fixtures/api).
struct CardDecodingTests {
    let snapshot: BoardSnapshot
    let byID: [String: Card]

    init() throws {
        snapshot = try JSONDecoder().decode(BoardSnapshot.self, from: Fixtures.data("api/cards.json"))
        byID = Dictionary(uniqueKeysWithValues: snapshot.cards.map { ($0.id, $0) })
    }

    @Test func everyFixtureCardIsServedAndKnown() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Fixtures.root.appending(path: "cards").path)
        #expect(Set(byID.keys) == Set(files.map { ($0 as NSString).deletingPathExtension }))
        #expect(ContractReport.unknowns(in: snapshot).isEmpty)
    }

    @Test func coversEveryDraftKindSourceAndStatus() {
        let drafts = snapshot.cards.flatMap { [$0.draft].compactMap { $0 } + ($0.drafts ?? []) }
        #expect(Set(drafts.compactMap(\.kind.known)) == Set(DraftKind.allCases))
        #expect(Set(snapshot.cards.compactMap(\.source.known)).isSuperset(of: [.slack, .gmail, .email, .github, .linear, .calendar, .promise, .watcher, .card, .other]))
        #expect(Set(snapshot.cards.compactMap(\.status.known)) == [.open, .snoozed, .sent, .dismissed, .failed])
    }

    @Test func draftFieldsDecode() throws {
        let slack = try #require(byID["fx-slack-thread"]?.draft)
        #expect(slack.channelID == "C0000000001" && slack.channelLabel == "#rollout" && slack.threadTS == "1765000000.000100")
        let email = try #require(byID["fx-email-new"])
        #expect(email.draft?.to == ["sam@example.com"] && email.draft?.cc == ["lee@example.com"])
        #expect(email.draft?.subject == "Intro: Sam meet Lee" && email.edited == true)
        let reply = try #require(byID["fx-email-reply"]?.draft)
        #expect(reply.threadID == "thread-0001" && reply.messageID == "msg-0001" && reply.replyAll == true && reply.toLabel == "Pat, Robin")
        let inline = try #require(byID["fx-github-inline"]?.draft)
        #expect(inline.repo == "Example-Org/sample" && inline.pr == 101 && inline.path == "src/parser.py" && inline.line == 42)
        #expect(inline.side == "RIGHT" && inline.commitID?.count == 40)
        #expect(byID["fx-text-copy"]?.draft?.kind == .known(.text))
    }

    @Test func multipleDraftsCarryItemStatus() throws {
        let items = try #require(byID["fx-github-multi"]?.drafts)
        #expect(items.map(\.status) == [.known(.sent), .known(.failed), .known(.open)])
        #expect(items[0].url?.hasPrefix("https://github.com/") == true && items[0].replyTo == 9001)
        #expect(items[1].error == "review thread not found" && items[1].resolve == false)
        #expect(items[2].edited == true && items[2].body == "Review replies are up on 102, thanks." && items[2].label == "Ping in channel")
    }

    @Test func cardStateAndActionFieldsDecode() throws {
        let task = try #require(byID["fx-choice-task"])
        #expect(task.choices == ["Approve plan", "Cancel"] && task.task == "tk_00aa11")
        #expect(task.patch == "out/patches/sample-patch.py" && task.patchSHA256?.count == 64 && task.patchArgs == ["--dry-run"])
        #expect(task.onto?.branch == "kade/abc-1000-sample" && task.onto?.pr?.hasPrefix("https://") == true)
        #expect(task.owner?.session == "events" && task.thread?.first?.text.isEmpty == false)
        #expect(task.project?.name == "Sample rollout" && task.project?.url == nil)
        let snoozed = try #require(byID["fx-snoozed"])
        #expect(snoozed.snoozeUntil == "2099-01-01T15:00:00Z")
        let sent = try #require(byID["fx-sent"])
        #expect(sent.closedAt != nil && sent.log?.isEmpty == false && sent.updated != nil && sent.invalid == [])
        let legacy = try #require(byID["fx-legacy"])
        #expect(legacy.legacyMarkdown?.hasPrefix("# Legacy") == true && legacy.source == .known(.card))
        #expect(byID["fx-big-brief"]?.effort == .known(.focus) && byID["fx-slack-thread"]?.sourceURL != nil)
    }

    @Test func questUsageAndReplyingDecode() throws {
        let quest = try #require(snapshot.attack)
        #expect(quest.headline?.isEmpty == false && quest.items?.count == 4 && quest.later?.isEmpty == true)
        #expect(quest.items?.first?.card == "fx-slack-thread" && quest.items?.first?.effort == .known(.quick))
        let waiting = try #require(quest.waiting)
        #expect(waiting[0].person == "Robin" && waiting[0].expect != nil && waiting[0].url != nil)
        #expect(waiting[1].card == nil)
        #expect(snapshot.claudeUsage?.sevenDay?.usedPercentage == 72 && snapshot.claudeUsage?.fiveHour == nil)
        #expect(snapshot.replying == ["fx-choice-task": true, "fx-text-copy": false])
        #expect(snapshot.watcherLastRun != nil && !snapshot.now.isEmpty)
    }

    @Test func chatDecodes() throws {
        let log = try JSONDecoder().decode(ChatLog.self, from: Fixtures.data("api/chat.json"))
        #expect(log.messages.map(\.from) == [.known(.kade), .known(.chloe), .known(.kade)])
        #expect(log.messages[2].files?.count == 1)
    }
}
