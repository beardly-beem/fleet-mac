import FleetModel
import Foundation
import Sandbox
import Testing
@testable import FleetAPI

/// The client against a sandbox copy of the board server, never the live board.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: fleetRoot.appending(path: "board/server.py").path),
                "the fleet folder with the board server is not on this Mac"))
struct SandboxClientTests {
    @Test func writesUseTheTokenFileAcrossARestart() async throws {
        let sandbox = try Sandbox.start()
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: endpoint(sandbox))
        _ = try await client.post("/api/chat", json: try JSONSerialization.data(withJSONObject: ["text": "before restart"]))
        let before = try await client.token()

        try sandbox.restart()
        #expect(try await client.token() != before)
        _ = try await client.post("/api/chat", json: try JSONSerialization.data(withJSONObject: ["text": "after restart"]))
        let texts = try await client.chat().messages.map(\.text)
        #expect(texts.suffix(2) == ["before restart", "after restart"])
    }

    @Test func signedSendsPass() async throws {
        let signer = SoftwareSigner()
        let sandbox = try Sandbox.start(config: ["board_approval_key": signer.publicKeyBase64])
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: endpoint(sandbox))

        let single = try #require(SendRequest(card: try await card("fx-bench-send", client), scope: .draft))
        _ = try await client.send(cardID: "fx-bench-send", single, signer: signer, reason: "test")
        #expect(try await card("fx-bench-send", client).status == .known(.sent))

        let item = try #require(SendRequest(card: try await card("fx-github-multi", client), scope: .item(2)))
        _ = try await client.send(cardID: "fx-github-multi", item, signer: signer, reason: "test")
        #expect(try await card("fx-github-multi", client).drafts?[2].status == .known(.sent))
    }

    @Test func eachRefusalHasItsOwnError() async throws {
        let signer = SoftwareSigner()
        let sandbox = try Sandbox.start(config: ["board_approval_key": signer.publicKeyBase64])
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: endpoint(sandbox))
        let request = try #require(SendRequest(card: try await card("fx-slack-thread", client), scope: .draft))

        await #expect(throws: ApprovalRefusal.touchIDCancelled) {
            try await client.send(cardID: "fx-slack-thread", request, signer: CancellingSigner(), reason: "test")
        }
        await #expect(throws: ApprovalRefusal.signatureRefused) {
            try await client.send(cardID: "fx-slack-thread", request, signer: SoftwareSigner(), reason: "test")
        }
        _ = try await client.post("/api/cards/fx-slack-thread/save", json: try JSONSerialization.data(withJSONObject: ["body": "Changed after the confirm."]))
        await #expect(throws: ApprovalRefusal.draftChanged) {
            try await client.send(cardID: "fx-slack-thread", request, signer: signer, reason: "test")
        }
        let after = try await card("fx-slack-thread", client)
        #expect(after.status == .known(.open))
        #expect(after.log?.contains { $0.what.hasPrefix("send") } == false)
    }

    private func endpoint(_ sandbox: Sandbox) -> BoardEndpoint {
        BoardEndpoint(baseURL: sandbox.url, tokenFile: sandbox.tokenFile)
    }

    private func card(_ id: String, _ client: BoardClient) async throws -> Card {
        try #require(try await client.snapshot().cards.first { $0.id == id })
    }
}

/// Plays the user pressing Cancel on the Touch ID sheet.
private struct CancellingSigner: ApprovalSigner {
    func sign(_ message: Data, reason: String) async throws -> Data {
        throw ApprovalRefusal.touchIDCancelled
    }
}

/// Where the sandbox copies the board server from (FLEET_ROOT, default ~/fleet).
let fleetRoot = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLEET_ROOT"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet").path)
