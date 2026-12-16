import Foundation
import Testing
@testable import FleetModel

struct UnknownFieldTests {
    let json = #"""
    {"id": "x1", "title": "T", "source": "fax", "created": "2026-12-07T00:00:00Z", "status": "open",
     "effort": "medium", "priority": 3,
     "draft": {"kind": "carrier_pigeon", "body": "hi", "wings": 2}}
    """#

    @Test func unknownKindsAndFieldsAreReportedNotFatal() throws {
        let card = try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        #expect(card.draft?.kind == .unknown("carrier_pigeon"))
        #expect(ContractReport.unknowns(in: card, at: "x1") == [
            "x1: unknown field 'priority'",
            "x1.source: unknown value 'fax'",
            "x1.effort: unknown value 'medium'",
            "x1.draft: unknown field 'wings'",
            "x1.draft.kind: unknown value 'carrier_pigeon'",
        ])
    }

    @Test func unknownFieldsSurviveARoundTrip() throws {
        let card = try JSONDecoder().decode(Card.self, from: Data(json.utf8))
        let again = try JSONDecoder().decode(Card.self, from: JSONEncoder().encode(card))
        #expect(again == card)
        #expect(again.unknownFields["priority"] == .number(3))
        #expect(again.draft?.unknownFields["wings"] == .number(2))
    }
}
