import Foundation

/// How the server checks approvals, from `GET /api/cards`. Missing on a server without signed approvals.
public typealias ApprovalSettings = Record<ApprovalSettingsFields>
public struct ApprovalSettingsFields: RecordFields {
    /// "verify" (unsigned requests still pass) or "enforce".
    public var mode: String
    /// Choices that need Touch ID. Sends always do.
    public var signedChoices: [String]
    public enum CodingKeys: String, CodingKey, CaseIterable { case mode, signedChoices = "signed_choices" }
}

/// Which drafts of a card one send covers.
public enum SendScope: Equatable, Sendable {
    case draft
    case item(Int)
    case all
}

/// The body of a signed send: which drafts, and the hash of each one as the user was shown it.
/// The server refuses the send when a draft no longer has that hash.
public struct SendRequest: Equatable, Sendable, Encodable {
    public var scope: SendScope
    public var hashes: [String]

    /// Reads the hashes from the card as served. Nil when a draft has no hash: the server does
    /// not check approvals yet, or the scope names no draft on this card.
    public init?(card: Card, scope: SendScope) {
        let hashes: [String?] = switch scope {
        case .draft: [card.draft?.draftSHA256]
        case .item(let i): [card.drafts.flatMap { $0.indices.contains(i) ? $0[i].draftSHA256 : nil }]
        case .all: card.drafts?.map(\.draftSHA256) ?? [nil]
        }
        guard !hashes.isEmpty, hashes.allSatisfy({ $0 != nil }) else { return nil }
        self.scope = scope
        self.hashes = hashes.compactMap(\.self)
    }

    private enum Keys: String, CodingKey { case index, all, draftSHA256 = "draft_sha256" }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch scope {
        case .draft: try c.encode(hashes[0], forKey: .draftSHA256)
        case .item(let i): try c.encode(i, forKey: .index); try c.encode(hashes[0], forKey: .draftSHA256)
        case .all: try c.encode(true, forKey: .all); try c.encode(hashes, forKey: .draftSHA256)
        }
    }
}

/// Why an approval did not go through. Each has its own message for the user. Nothing was sent.
public enum ApprovalRefusal: Error, Equatable, Sendable {
    case touchIDCancelled
    case touchIDFailed(String)
    case signatureRefused
    case draftChanged
    case expired
    case replayed
    case unsigned
    case noKeyPinned
    case serverNotReady

    /// Reads the server's `refused` reason. Nil for anything that is not an approval refusal.
    public init?(serverReason: String) {
        switch serverReason {
        case "signature": self = .signatureRefused
        case "draft_changed": self = .draftChanged
        case "stale": self = .expired
        case "replay": self = .replayed
        case "unsigned": self = .unsigned
        case "no_key": self = .noKeyPinned
        default: return nil
        }
    }

    public var message: String {
        switch self {
        case .touchIDCancelled: "Touch ID was cancelled. Nothing was sent."
        case .touchIDFailed(let why): "Touch ID did not sign (\(why)). Nothing was sent."
        case .signatureRefused: "The board refused the signature. Nothing was sent."
        case .draftChanged: "The draft changed since you saw it. Nothing was sent. Look at it again, then send."
        case .expired: "The approval took too long and expired. Nothing was sent. Try again."
        case .replayed: "The board had already seen this approval. Nothing was sent. Try again."
        case .unsigned: "The board needs Touch ID for this. Nothing was sent."
        case .noKeyPinned: "The board has no Touch ID key pinned for this Mac. Nothing was sent."
        case .serverNotReady: "The board server does not check Touch ID approvals yet. Nothing was sent."
        }
    }
}
