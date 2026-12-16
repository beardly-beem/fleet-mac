import Foundation
import Testing
@testable import FleetModel

/// Golden values: the server rebuilds this text byte for byte, so any change here breaks every signature.
struct ApprovalMessageTests {
    @Test func signsVersionMethodPathTimeNonceAndBodyHash() {
        let message = ApprovalMessage(method: "POST", path: "/api/cards/ev_1/send", timestamp: 1_765_130_400,
                                      nonce: "n0nce-A_1", body: Data(#"{"draft_sha256":"0f1e","index":2}"#.utf8))
        #expect(message.text == """
        board-approval/1
        POST
        /api/cards/ev_1/send
        1765130400
        n0nce-A_1
        7cfafedcc03cfefba8e153297e58e44da3d4b69d110df56bee0ec7eb69c7d62d
        """)
        #expect(message.data == Data(message.text.utf8))
    }

    @Test func anEmptyBodyHashesToTheEmptyDigest() {
        let message = ApprovalMessage(method: "POST", path: "/api/cards/x/choose", timestamp: 0, nonce: "n", body: Data())
        #expect(message.bodySHA256 == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(!message.text.hasSuffix("\n"))
    }
}
