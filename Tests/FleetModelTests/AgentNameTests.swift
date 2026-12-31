import Foundation
import Testing
@testable import FleetModel

struct AgentNameTests {
    /// The name read from a setup answers file with this content.
    private func name(_ content: String) throws -> String? {
        let file = FileManager.default.temporaryDirectory.appending(path: "agent-name-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(content.utf8).write(to: file)
        return AgentName.read(from: file)
    }

    @Test func readsTheNameChosenAtSetup() throws {
        #expect(try name(#"{"name": "Dana Lee", "agent_name": " Max "}"#) == "Max")
        #expect(try name(#"{"agent_name": "\#(String(repeating: "a", count: 80))"}"#)?.count == 80)
    }

    @Test func noUsableNameIsNil() throws {
        for content in [#"{"name": "Dana Lee"}"#, #"{"agent_name": "  "}"#, #"{"agent_name": 7}"#, "not json",
                        #"{"agent_name": "\#(String(repeating: "a", count: 81))"}"#] {
            #expect(try name(content) == nil, "\(content)")
        }
        #expect(AgentName.read(from: URL(filePath: "/nonexistent/onboarding.json")) == nil)
    }
}
