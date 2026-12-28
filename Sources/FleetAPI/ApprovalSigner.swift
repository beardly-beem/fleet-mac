import CryptoKit
import Foundation
import FleetModel

/// Signs approval messages with a P-256 key: a DER ECDSA signature over SHA-256 of the message.
/// The app passes its Touch ID key. A signer throws an `ApprovalRefusal` when the user cancels.
public protocol ApprovalSigner: Sendable {
    /// `reason` is what Touch ID shows, for example "send to #team".
    func sign(_ message: Data, reason: String) async throws -> Data
}

/// A key held in memory, for tests and headless checks. The server takes its signatures only
/// when its public key is the pinned one, which only a sandbox ever does.
public struct SoftwareSigner: ApprovalSigner {
    public let key: P256.Signing.PrivateKey

    public init(key: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) {
        self.key = key
    }

    /// The public key in the form the server pins: base64 of its DER.
    public var publicKeyBase64: String { key.publicKey.derRepresentation.base64EncodedString() }

    public func sign(_ message: Data, reason: String) async throws -> Data {
        try key.signature(for: message).derRepresentation
    }
}
