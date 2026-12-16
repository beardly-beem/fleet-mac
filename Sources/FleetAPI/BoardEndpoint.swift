import Foundation

/// Where the board server listens, and where it leaves its write key. The app always talks to
/// the loopback listener.
public struct BoardEndpoint: Sendable, Equatable {
    public var baseURL: URL
    /// The server writes its per-start write key here (mode 600) each time it starts.
    public var tokenFile: URL

    public init(baseURL: URL, tokenFile: URL) {
        self.baseURL = baseURL
        self.tokenFile = tokenFile
    }

    /// The token file of a board served from `fleetRoot`.
    public static func tokenFile(in fleetRoot: URL) -> URL {
        fleetRoot.appending(path: "state/board-token")
    }

    public static let local = BoardEndpoint(
        baseURL: URL(string: "http://127.0.0.1:4317")!,
        tokenFile: tokenFile(in: FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet")))
}
