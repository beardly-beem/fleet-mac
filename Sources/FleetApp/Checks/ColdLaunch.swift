import AppKit
import Darwin
import FleetAPI
import FleetModel
import Foundation

/// `--check cold-launch --board URL`: the app's whole cold launch, timed from the moment the
/// process started to the first board drawn in an off-screen window. The speed check runs it
/// as a fresh process each time.
@MainActor
struct ColdLaunch {
    let endpoint: BoardEndpoint

    func run(into report: inout CheckReport) async throws {
        let native = NativeBoard(placement: .offScreen, defaults: .scratch(), copy: { _ in }, openURL: { _ in })
        native.show()
        let store = BoardStore()
        store.onFetch = { if case .board(let b, let c, let p) = $0 { native.apply(b, chat: c.messages, projects: p) } }
        store.start(feed: BoardFeed(client: BoardClient(endpoint: endpoint), fleetRoot: FileManager.default.temporaryDirectory))
        defer { store.stop() }
        try await waitUntil("the first board", timeout: .seconds(10)) { native.model.lists != nil }
        native.window.contentView?.layoutSubtreeIfNeeded()
        native.window.displayIfNeeded()
        report.pass("cold launch", String(format: "%.1f", Self.sinceProcessStart()))
    }

    /// Milliseconds since the kernel started this process.
    static func sinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return .nan }
        let start = info.kp_proc.p_un.__p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        return (Date().timeIntervalSince1970 - started) * 1000
    }
}
