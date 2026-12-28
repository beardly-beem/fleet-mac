import FleetModel
import Foundation
import Synchronization

public enum BoardError: LocalizedError, Equatable, Sendable {
    case badStatus(Int, String)
    /// The server has not written its token file: it is not running, or has no signed approvals yet.
    case noToken

    public var errorDescription: String? {
        switch self {
        case .badStatus(let status, let body): "The board answered \(status): \(body)"
        case .noToken: "The board server has not written its token file. Is it running, with the signed approvals patch?"
        }
    }

    /// What the board page would show: the server's own error text when it gave one.
    public var shortMessage: String {
        struct Failure: Decodable { let error: String }
        if case .badStatus(_, let body) = self, let failure = try? JSONDecoder().decode(Failure.self, from: Data(body.utf8)) {
            return failure.error
        }
        return errorDescription ?? "The board did not answer."
    }
}

/// Talks to the board server. Writes carry the per-start write key the server leaves in its
/// token file. The file is read for every write, so a restarted server needs nothing from the app.
public actor BoardClient {
    private let current: Mutex<BoardEndpoint>
    private let session: URLSession

    /// Where the client talks now. Settings can move it to another board address.
    public nonisolated var endpoint: BoardEndpoint { current.withLock { $0 } }

    public init(endpoint: BoardEndpoint = .local, session: URLSession = .shared) {
        current = Mutex(endpoint)
        self.session = session
    }

    /// Moves every later request to another board address. The write key file stays.
    public nonisolated func move(to baseURL: URL) {
        current.withLock { $0.baseURL = baseURL }
    }

    /// The raw body of a GET request, for callers that decode it themselves.
    public func get(_ path: String) async throws -> Data {
        let (data, response) = try await session.data(for: request(path))
        return try Self.checked(data, response)
    }

    public func snapshot() async throws -> BoardSnapshot {
        try JSONDecoder().decode(BoardSnapshot.self, from: await get("/api/cards"))
    }

    public func chat() async throws -> ChatLog {
        try JSONDecoder().decode(ChatLog.self, from: await get("/api/chat"))
    }

    /// The projects summary, or `.missing` when the board has no `/api/projects` (a 404:
    /// the projects patch is not applied). Other failures throw.
    public func projects() async throws -> ProjectsState {
        do {
            return .loaded(try JSONDecoder().decode(ProjectsSummary.self, from: await get("/api/projects")))
        } catch BoardError.badStatus(404, _) {
            return .missing
        }
    }

    /// Whether the server answers at all. Any HTTP response counts.
    public func isUp() async -> Bool {
        (try? await session.data(for: request("/api/ping")).1 as? HTTPURLResponse) != nil
    }

    /// Posts a message to the board chat, with files as the page sends them (base64 in JSON).
    @discardableResult
    public func postChat(text: String, files: [Attachment] = []) async throws -> ActionResult {
        let body = try JSONEncoder().encode(CardAction.reply(text: text, files: files).body)
        return try JSONDecoder().decode(ActionResult.self, from: await post("/api/chat", json: body))
    }

    /// Runs a card action that needs no signature: save, done, dismiss, reopen, snooze, reply,
    /// and choices and sends on a server that does not check approvals.
    public func act(cardID: String, _ action: CardAction) async throws -> ActionResult {
        let body = try JSONEncoder().encode(action.body)
        return try JSONDecoder().decode(ActionResult.self, from: await post("/api/cards/\(Self.escaped(cardID))/\(action.kind.rawValue)", json: body))
    }

    /// Where the board serves a file uploaded with a message.
    public nonisolated func uploadURL(_ path: String) -> URL? {
        var parts = URLComponents(url: endpoint.baseURL.appending(path: "api/upload"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "p", value: path)]
        return parts?.url
    }

    /// The write key the running server left in its token file.
    public func token() throws -> String {
        guard let text = try? String(contentsOf: endpoint.tokenFile, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw BoardError.noToken }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stops the agent's chat turn or cancels a queued note. Needs the write key and no Touch ID,
    /// since nothing goes outward.
    public func stop(_ target: StopTarget) async throws -> StopResult {
        try JSONDecoder().decode(StopResult.self, from: try await post(target.path, json: Data("{}".utf8)))
    }

    /// POSTs a JSON body with the write key and returns the response body.
    public func post(_ path: String, json body: Data) async throws -> Data {
        try await write(path, body: body, headers: [:])
    }

    /// Sends one draft, several or all of a card, signed with Touch ID. The body names the hash of
    /// each draft as the card showed it, so a draft changed since then is refused.
    public func send(cardID: String, _ request: SendRequest, signer: any ApprovalSigner, reason: String) async throws -> Data {
        try await signedPost("/api/cards/\(Self.escaped(cardID))/send", json: JSONEncoder().encode(request), signer: signer, reason: reason)
    }

    /// Answers a card with one of its choices, signed with Touch ID.
    public func choose(cardID: String, choice: String, signer: any ApprovalSigner, reason: String) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: ["choice": choice])
        return try await signedPost("/api/cards/\(Self.escaped(cardID))/choose", json: body, signer: signer, reason: reason)
    }

    /// Sends or chooses with Touch ID when the server asks for it. The hashes signed are those of
    /// `seen`, the board the user looked at, or of the board as the server serves it now when that is
    /// not given. Returns nil when no signature is needed, for the caller to post as usual. A
    /// refusal throws `ApprovalRefusal`.
    public func approved(cardID: String, action: String, body: [String: JSONValue], signer: any ApprovalSigner,
                         seen: BoardSnapshot? = nil) async throws -> Data? {
        let board: BoardSnapshot
        if let seen { board = seen } else { board = try await snapshot() }
        switch ApprovalPlan.plan(board: board, cardID: cardID, action: action, body: body) {
        case .passThrough: return nil
        case .refuse(let refusal): throw refusal
        case .send(let id, let request, let reason): return try await send(cardID: id, request, signer: signer, reason: reason)
        case .choose(let id, let choice, let reason): return try await choose(cardID: id, choice: choice, signer: signer, reason: reason)
        }
    }

    /// POSTs `body` with a signature over the approval message. A refusal throws `ApprovalRefusal`.
    public func signedPost(_ path: String, json body: Data, signer: any ApprovalSigner, reason: String) async throws -> Data {
        let message = ApprovalMessage(method: "POST", path: path, timestamp: Int(Date().timeIntervalSince1970),
                                      nonce: Self.nonce(), body: body)
        let signature = try await signer.sign(message.data, reason: reason)
        return try await write(path, body: body, headers: [
            "X-Board-Signature": signature.base64EncodedString(),
            "X-Board-Timestamp": String(message.timestamp),
            "X-Board-Nonce": message.nonce,
        ])
    }

    private func write(_ path: String, body: Data, headers: [String: String]) async throws -> Data {
        var (data, response) = try await session.data(for: postRequest(path, body: body, token: token(), headers: headers))
        if Self.refusal(data) == nil && (response as? HTTPURLResponse)?.statusCode == 403 {
            // The write key was refused: the server restarted between reading the file and the
            // request. Read it again, once. A signed request is still fresh and unused.
            (data, response) = try await session.data(for: postRequest(path, body: body, token: token(), headers: headers))
        }
        if let refusal = Self.refusal(data) { throw refusal }
        return try Self.checked(data, response)
    }

    private func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: endpoint.baseURL)!.absoluteURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10
        return request
    }

    private func postRequest(_ path: String, body: Data, token: String, headers: [String: String]) -> URLRequest {
        var request = request(path)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Board-Token")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    /// The approval refusal a response carries, if any.
    static func refusal(_ data: Data) -> ApprovalRefusal? {
        struct Refused: Decodable { let refused: String }
        return (try? JSONDecoder().decode(Refused.self, from: data)).flatMap { ApprovalRefusal(serverReason: $0.refused) }
    }

    /// 18 random bytes in URL-safe base64: 24 characters the server accepts as a nonce.
    static func nonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 18)
        for i in bytes.indices { bytes[i] = .random(in: .min ... .max) }
        return Data(bytes).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_")
    }

    private static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "_.-"))) ?? id
    }

    private static func checked(_ data: Data, _ response: URLResponse) throws -> Data {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw BoardError.badStatus(status, String(decoding: data.prefix(300), as: UTF8.self))
        }
        return data
    }
}
