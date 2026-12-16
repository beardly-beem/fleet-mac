import CryptoKit
import Foundation

/// The exact text the app signs to approve one write, and the server rebuilds to check it.
///
/// Six lines joined by "\n", with no newline at the end:
///
///     board-approval/1
///     POST
///     /api/cards/<id>/send
///     <unix seconds>
///     <nonce>
///     <sha256 of the body bytes, lowercase hex>
///
/// The server refuses a timestamp more than 60 seconds old and a nonce it has seen before,
/// so a captured signature cannot be sent again.
public struct ApprovalMessage: Equatable, Sendable {
    public static let version = "board-approval/1"

    public var method: String
    public var path: String
    public var timestamp: Int
    public var nonce: String
    public var bodySHA256: String

    public init(method: String, path: String, timestamp: Int, nonce: String, body: Data) {
        self.method = method
        self.path = path
        self.timestamp = timestamp
        self.nonce = nonce
        bodySHA256 = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
    }

    public var text: String {
        [Self.version, method, path, String(timestamp), nonce, bodySHA256].joined(separator: "\n")
    }

    public var data: Data { Data(text.utf8) }
}
