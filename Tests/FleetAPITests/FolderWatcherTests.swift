import Foundation
import Synchronization
import Testing
@testable import FleetAPI

struct FolderWatcherTests {
    @Test func aChangedBoardFileIsReportedWithin300ms() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "watcher-\(UUID().uuidString)")
        for folder in BoardFiles.folders {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }
        let seen = Mutex<ContinuousClock.Instant?>(nil)
        let watcher = FolderWatcher(folders: BoardFiles.folders.map { root.appending(path: $0) }) { paths in
            if paths.contains(where: BoardFiles.meansRefetch) {
                seen.withLock { $0 = $0 ?? .now }
            }
        }
        #expect(watcher.start())
        try await Task.sleep(for: .milliseconds(200))  // let FSEvents settle

        let start = ContinuousClock.now
        try Data("{}".utf8).write(to: root.appending(path: "state/board.json"))
        while seen.withLock({ $0 }) == nil && ContinuousClock.now - start < .seconds(2) {
            try await Task.sleep(for: .milliseconds(5))
        }
        watcher.stop()
        let at = try #require(seen.withLock { $0 })
        #expect(at - start < .milliseconds(300))
    }

    @Test(arguments: ["/x/out/cards/a.json", "/x/out/board/chat.jsonl", "/x/out/board/attack.json", "/private/x/state/board.json"])
    func boardFilesMeanRefetch(_ path: String) {
        #expect(BoardFiles.meansRefetch(path))
    }

    @Test(arguments: ["/x/state/watcher.log", "/x/out/board/uploads/chat/a.png", "/x/state/board.lock"])
    func otherFilesDoNot(_ path: String) {
        #expect(!BoardFiles.meansRefetch(path))
    }
}
