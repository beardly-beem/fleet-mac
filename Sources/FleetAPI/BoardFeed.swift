import FleetModel
import Foundation

/// Fetches the board whenever its files change, and every 20 seconds in case a change was
/// missed. Fetches never overlap: a change during a fetch queues exactly one more.
public actor BoardFeed {
    public enum Update: Sendable {
        /// The projects are nil when their fetch failed for a reason other than a missing
        /// endpoint, so the app keeps the ones it has.
        case board(BoardSnapshot, ChatLog, ProjectsState?)
        case unreachable
        /// The server answered with something the app cannot read as a whole, in words.
        case unreadable(String)
    }

    private let client: BoardClient
    private let fleetRoot: URL?
    private let poll: Duration
    private var watcher: FolderWatcher?
    private var fetching = false
    private var again = false
    private var continuation: AsyncStream<Update>.Continuation?
    private var pollTask: Task<Void, Never>?

    /// `fleetRoot` is the folder the server serves from. Without it the feed only polls.
    public init(client: BoardClient, fleetRoot: URL?, poll: Duration = .seconds(20)) {
        self.client = client
        self.fleetRoot = fleetRoot
        self.poll = poll
    }

    /// Starts watching and polling. The first update comes from an immediate fetch.
    public func updates() -> AsyncStream<Update> {
        let (stream, continuation) = AsyncStream.makeStream(of: Update.self, bufferingPolicy: .bufferingNewest(1))
        self.continuation = continuation
        if let fleetRoot {
            let watcher = FolderWatcher(folders: BoardFiles.folders.map { fleetRoot.appending(path: $0) }) { [weak self] paths in
                guard let self, paths.contains(where: BoardFiles.meansRefetch) else { return }
                Task { await self.refresh() }
            }
            _ = watcher.start()
            self.watcher = watcher
        }
        pollTask = Task { [weak self, poll] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: poll)
            }
        }
        continuation.onTermination = { [weak self] _ in Task { await self?.stop() } }
        return stream
    }

    public func refresh() {
        guard !fetching else {
            again = true
            return
        }
        fetching = true
        Task { await fetchLoop() }
    }

    private func fetchLoop() async {
        repeat {
            again = false
            continuation?.yield(await fetch())
        } while again
        fetching = false
    }

    /// A server that answers with something the app cannot read is not unreachable: that case
    /// names what failed. A single bad record never gets here, it is left out of its list.
    private func fetch() async -> Update {
        async let board = Self.read("the board") { [client] in try await client.snapshot() }
        async let chat = Self.read("the chat") { [client] in try await client.chat() }
        async let projects = try? client.projects()
        do {
            return .board(try await board, try await chat, await projects)
        } catch let Unreadable.because(reason) {
            return .unreadable(reason)
        } catch {
            return .unreachable
        }
    }

    private enum Unreadable: Error { case because(String) }

    private static func read<T: Sendable>(_ what: String, _ value: @Sendable () async throws -> T) async throws -> T {
        do { return try await value() } catch let error as DecodingError {
            throw Unreadable.because("Couldn't read \(what): \(LossyList.reason(error))")
        }
    }

    private func stop() {
        pollTask?.cancel()
        watcher?.stop()
        watcher = nil
    }
}
