import FleetModel
import Foundation
import Testing
@testable import FleetAPI

/// Decodes everything the running board serves. Read only: GET requests and nothing else.
/// Runs when FLEET_LIVE_BOARD is set, for example FLEET_LIVE_BOARD=http://127.0.0.1:4317.
@Suite(.enabled(if: liveBoard != nil, "set FLEET_LIVE_BOARD to the board URL"))
struct LiveContractTests {
    let client = BoardClient(endpoint: BoardEndpoint(baseURL: liveBoard ?? BoardEndpoint.local.baseURL, tokenFile: BoardEndpoint.local.tokenFile))

    @Test func everyLiveCardDecodes() async throws {
        let body = try await client.get("/api/cards")
        let raw = try JSONDecoder().decode([String: JSONValue].self, from: body)
        guard case .array(let cards)? = raw["cards"] else {
            Issue.record("no cards array")
            return
        }
        var failures: [String] = []
        var unknowns: [String] = []
        for card in cards {
            let id: String
            if case .object(let obj) = card, case .string(let s)? = obj["id"] { id = s } else { id = "?" }
            do {
                let decoded = try JSONDecoder().decode(Card.self, from: JSONEncoder().encode(card))
                unknowns += ContractReport.unknowns(in: decoded, at: id)
            } catch {
                failures.append("\(id): \(error)")
            }
        }
        print("live cards: \(cards.count) decoded, \(failures.count) failed, \(unknowns.count) unknown fields or values")
        unknowns.forEach { print("  unknown \($0)") }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
        #expect(!cards.isEmpty)
        // The whole response, quest file and usage included.
        let snapshot = try JSONDecoder().decode(BoardSnapshot.self, from: body)
        #expect(snapshot.cards.count == cards.count)
    }

    @Test func liveChatDecodes() async throws {
        let log = try await client.chat()
        print("live chat: \(log.messages.count) messages decoded")
        #expect(ContractReport.unknowns(in: log).isEmpty)
    }
}

let liveBoard = ProcessInfo.processInfo.environment["FLEET_LIVE_BOARD"].flatMap(URL.init(string:))
