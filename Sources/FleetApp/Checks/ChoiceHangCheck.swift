import AppKit
import FleetModel
import Foundation

/// Picking a choice on a long card, with the app's full wiring (attention, bell, meeting alerts),
/// never stalls the main thread: the card closes, the list and detail redraw and the app keeps
/// answering. Runs on a long card like the one the user picked on, and on the last card of its list.
@MainActor
struct ChoiceHangCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "chloe-choice-hangs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let watchdog = HangWatchdog(folder: folder, limit: .seconds(1))
        defer { watchdog.stop() }
        let attention = Attention(store: rig.store, notifier: Notifier(deliver: { _ in }),
                                  file: StateFile(url: rig.sandbox.root.appending(path: "choice-attention.json")))
        Wiring.connectNative(rig.native, board: { rig.sandbox.url }, store: rig.store, attention: attention)
        let model = rig.model

        for (id, last) in [("hang-long", false), ("hang-last", true)] {
            try rig.sandbox.dropCard(id: id, title: last ? "Zz last quick card with a long brief" : "Mac app polish: what's done and what's left",
                                     extra: ["found": Self.longFound, "choices": ["Checks pass, keep the beeps", "Checks pass, silence those too", "Something's off"],
                                             "recommendation": "Pick one.", "effort": "quick"])
            await rig.feed.refresh()
            try await waitUntil("\(id) on the board") { model.lists?.card(id) != nil }
            model.show(.quick)
            model.open(card: id)
            if last, let rows = model.lists.map({ _ in model.rowSelections }), rows.last != .card(id) {
                print("note: \(id) is not last in its list")
            }
            var gaps = GapMeter()
            for _ in 0..<10 { rig.render(); gaps.tick(); try await Task.sleep(for: .milliseconds(30)) }
            // Scrolled to the middle of the brief, as the user would be when reading to the buttons.
            model.detailScroll.scrollTo(edge: .bottom)
            for _ in 0..<10 { rig.render(); gaps.tick(); try await Task.sleep(for: .milliseconds(30)) }
            _ = model.perform(.choose(1))
            let deadline = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < deadline {
                rig.render(); gaps.tick()
                if case .some(.known(.done)) = model.lists?.card(id)?.status { break }
                if model.lists?.card(id)?.choice != nil { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let chosen = model.lists?.card(id)?.choice ?? "nothing"
            for _ in 0..<25 { rig.render(); gaps.tick(); try await Task.sleep(for: .milliseconds(20)) }
            _ = model.perform(.nextItem)
            for _ in 0..<25 { rig.render(); gaps.tick(); try await Task.sleep(for: .milliseconds(20)) }
            let hangs = HangReportCheck.reports(in: folder)
            report.expect(hangs.isEmpty && gaps.worst < .milliseconds(500) && chosen != "nothing",
                          last ? "a choice on the last card of its list keeps the app answering" : "a choice on a long card keeps the app answering",
                          "chose \"\(chosen)\", longest main-thread gap \(gaps.worst.formatted(.units(allowed: [.milliseconds]))), \(hangs.count) hang reports"
                          + (hangs.first.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map { "\n" + $0 } ?? ""))
        }
    }

    /// The longest time between two ticks on the main thread.
    struct GapMeter {
        private var last = ContinuousClock.now
        private(set) var worst: Duration = .zero
        mutating func tick() {
            let now = ContinuousClock.now
            worst = max(worst, now - last)
            last = now
        }
    }

    static let longFound: String = {
        var parts: [String] = []
        for n in 1...5 {
            parts.append("""
            **Section \(n), commit 2482fa\(n), local only:**
            - **Cause, from the system logs:** macOS never found the chime inside the app. It played its fallback tone every time, and it remembers a missing name until it restarts.
            - **Fix:** the app now copies each chime into ~/Library/Sounds under a new name, like `chloe-coin-56bd0c15.caf`. A test played all three chimes from the real notification code.
            - **Checks:** all 140 tests and every app check passed with the screen unlocked, including the two that failed earlier.

            ```
            cd ~/fleet-mac && scripts/check.sh && scripts/bundle.sh
            scripts/app-check.sh quick && scripts/app-check.sh approval-key
            ```
            """)
        }
        return parts.joined(separator: "\n\n")
    }()
}
