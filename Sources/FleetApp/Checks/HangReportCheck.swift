import Foundation

/// The hang watchdog: the main thread blocked for 3 seconds leaves one report with a readable
/// stack that names the blocking function, the version, the commit, the place and the trail.
@MainActor
struct HangReportCheck {
    func run(into report: inout CheckReport) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "chloe-hangs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let watchdog = HangWatchdog(folder: folder, keep: 3)
        defer { watchdog.stop() }
        watchdog.place = { "view now, card hang-fixture" }
        watchdog.note("poll board")
        watchdog.note("choose 1 on hang-fixture")
        try await Task.sleep(for: .seconds(1))
        let quietBefore = Self.reports(in: folder).isEmpty
        DispatchQueue.main.async { Self.blockMainThreadForThreeSeconds() }
        try await waitUntil("a hang report", timeout: .seconds(6)) { !Self.reports(in: folder).isEmpty }
        let files = Self.reports(in: folder)
        let text = files.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let stackLines = text.components(separatedBy: "Main thread stack:\n").last?.split(separator: "\n") ?? []
        let named = stackLines.contains { $0.contains("blockMainThreadForThreeSeconds") }
        report.expect(quietBefore && files.count == 1 && named && text.contains("Version: ") && text.contains("Commit: ")
                      && text.contains("Place: view now, card hang-fixture") && text.contains("choose 1 on hang-fixture"),
                      "a 3 second main-thread block leaves a report with a readable stack",
                      "\(files.count) report, \(stackLines.count) frames, the blocking function \(named ? "named" : "missing") in the stack")

        // A healthy main thread writes nothing more, and only the newest reports are kept.
        try await Task.sleep(for: .seconds(2))
        let stillOne = Self.reports(in: folder).count == 1
        for _ in 0..<3 {
            DispatchQueue.main.async { Self.blockMainThreadForThreeSeconds() }
            try await Task.sleep(for: .seconds(4.2))
        }
        let kept = Self.reports(in: folder).count
        report.expect(stillOne && kept == 3, "no report while healthy, and only the newest are kept",
                      "one report after 2 healthy seconds, \(kept) kept after three more hangs (keeps 3 here, 20 in the app)")
    }

    @inline(never) @_optimize(none)
    static func blockMainThreadForThreeSeconds() {
        Thread.sleep(forTimeInterval: 3)
    }

    static func reports(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "txt" }
    }
}
