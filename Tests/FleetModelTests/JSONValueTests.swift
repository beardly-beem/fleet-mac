import Foundation
import Testing
@testable import FleetModel

@Test func jsonValueRoundTrips() throws {
    let raw = #"{"a":[1,true,null,"x"],"b":{"c":2.5}}"#
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    #expect(value == again)
}
