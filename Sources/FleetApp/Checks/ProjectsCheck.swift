import AppKit
import FleetModel
import FleetUI
import Foundation

/// The Projects view against the sandbox board's own `/api/projects`, read here as plain JSON
/// so the check does not lean on the app's decoding. Then a keyboard-only run: every project,
/// every item, the Linear link, Esc back, and a live update.
@MainActor
struct ProjectsCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)
        func press(_ key: Key, _ mods: KeyModifiers = []) {
            guard let event = NativeKeysCheck.event(key, mods, window: window) else { return }
            if menu.performKeyEquivalent(with: event) { return }
            window.sendEvent(event)
        }

        try await waitUntil("the projects") { model.lists?.projects.summary != nil }
        let body: Data = try await rig.client.get("/api/projects")
        let raw = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        let projects = raw["projects"] as? [[String: Any]] ?? []
        guard let lists = model.lists else { throw CheckError.timedOut("board") }

        // Every field and count, row by row.
        var issues: [String] = []
        let rows = lists.projectRows.filter { $0.key != ProjectRules.otherKey }
        if rows.map(\.key) != projects.compactMap({ $0["key"] as? String }) {
            issues.append("order: \(rows.map(\.key)) against \(projects.compactMap { $0["key"] as? String })")
        }
        for p in projects {
            guard let key = p["key"] as? String, let row = rows.first(where: { $0.key == key }) else { continue }
            let linear = p["linear"] as? [String: Any]
            let milestone = linear?["milestone"] as? [String: Any]
            let target = (linear?["target"] as? String) ?? (p["target"] as? String)
            var want: [String] = [
                "name \(p["name"] as? String ?? "")",
                "status \(linear?["status"] as? String ?? "-")",
                "health \(linear?["health"] as? String ?? "-")",
                "target \(target.map { String($0.prefix(10)) } ?? "-")",
                "milestone \(milestone?["name"] as? String ?? "-") \(milestone?["progress"].map { "\($0)" } ?? "-")",
                "cards \((p["cards"] as? [Any])?.count ?? 0)",
                "tasks \((p["tasks"] as? [Any])?.count ?? 0)",
                "issues \((linear?["in_progress"] as? [Any])?.count ?? 0)",
                "waiting \((p["waiting"] as? [Any])?.count ?? 0)",
                "changed \(p["last_change"] as? String ?? "-")",
            ]
            let healthRaw = ["On track": "onTrack", "At risk": "atRisk", "Off track": "offTrack"]
            let summary = lists.projects.summary?.projects.first { $0.key == key }
            let got: [String] = [
                "name \(row.name)",
                "status \(row.status ?? "-")",
                "health \(row.health.map { healthRaw[$0.text] ?? $0.text } ?? "-")",
                "target \(summary.flatMap { $0.linear?.target ?? $0.target }.map { String($0.prefix(10)) } ?? "-")",
                "milestone \(row.milestone ?? "-") \(row.progress.map { "\($0)" } ?? "-")",
                "cards \(row.cardCount)", "tasks \(row.taskCount)", "issues \(row.issueCount)",
                "waiting \(row.waiting.count)",
                "changed \(summary?.lastChange ?? "-")",
            ]
            if row.target != nil, target == nil { want.append("no target shown") }
            if got != want { issues.append("\(key): \(zip(got, want).filter { $0 != $1 }.map { "\($0) against \($1)" })") }
        }
        let other = raw["other"] as? [String: [Any]] ?? [:]
        if let row = lists.projectRows.last, row.key == ProjectRules.otherKey {
            let want = [(other["cards"] ?? []).count, (other["tasks"] ?? []).count, (other["waiting"] ?? []).count]
            if [row.cardCount, row.taskCount, row.waiting.count] != want { issues.append("Other: \(row.counts) against \(want)") }
        }
        report.expect(issues.isEmpty, "every field and count matches the project summary",
                      issues.isEmpty ? "\(rows.count) projects and Other: name, status, health, target, milestone and progress, cards, tasks, issues, waiting, last change" : issues.joined(separator: "; "))

        // The stale Linear copy shows its age, in the list and in a project.
        let age = (raw["linear"] as? [String: Any])?["age_seconds"] as? Int ?? 0
        let note = lists.note(.projects) ?? ""
        report.expect(note.hasPrefix("Linear data \(ProjectRules.duration(age)) old"), "a stale Linear copy shows its age", note)

        // Keyboard only: 9, then every project with Down, Return into each, every item, Esc back.
        press(.character("9"))
        report.expect(model.view == .projects && model.selection == .project(rows.first?.key ?? ""), "9 opens Projects on its first project",
                      "\(model.view.rawValue), \(String(describing: model.selection))")
        var reached: [String] = []
        var itemsWalked = 0, itemsTotal = 0
        for (i, row) in lists.projectRows.enumerated() {
            if i > 0 { press(.down) }
            guard model.selection == .project(row.key) else { reached.append("missed \(row.name)"); break }
            press(.return)
            guard case .project(let d) = model.detail else { reached.append("\(row.name): no detail"); break }
            itemsTotal += d.items.count
            for j in d.items.indices {
                if j > 0 { press(.down, .command) }
                if model.projectItem == j { itemsWalked += 1 }
            }
            press(.escape)
            reached.append(row.name)
        }
        report.expect(reached.count == lists.projectRows.count && itemsWalked == itemsTotal && model.focus == .list,
                      "the keyboard reaches every project and every item, and Esc goes back",
                      "\(reached.joined(separator: ", ")), \(itemsWalked) of \(itemsTotal) items")

        // Cmd+O opens the Linear project. Return on an item opens it.
        press(.character("9"))
        press(.return)
        guard case .project(let rollout) = model.detail else { throw CheckError.timedOut("a project detail") }
        let before = rig.opened.count
        press(.character("o"), .command)
        report.expect(rig.opened.dropFirst(before).first?.absoluteString == rollout.url, "Cmd+O opens the Linear project",
                      rig.opened.last?.absoluteString ?? "nothing opened")

        guard let rolloutKey = lists.projectRows.first(where: { $0.issueCount > 0 })?.key else { throw CheckError.timedOut("a project with issues") }
        press(.escape)
        model.select(.project(rolloutKey))
        press(.return)
        guard case .project(let d) = model.detail, let cardIndex = d.items.firstIndex(where: { if case .card = $0.target { true } else { false } }),
              case .card(let cardID) = d.items[cardIndex].target else { throw CheckError.timedOut("a project with a card") }
        press(.return)  // the issue, first: opens Linear in the browser
        let issueOpened = rig.opened.last?.absoluteString
        for _ in 0..<cardIndex { press(.down, .command) }
        press(.return)
        report.expect(issueOpened == "https://linear.app/example/issue/EX-101" && model.selection == .card(cardID) && model.view == .everything,
                      "Return opens an issue in the browser and a card in the app", "\(issueOpened ?? "-"), then \(String(describing: model.selection))")

        // Live: a new card on the project shows up in its count.
        press(.character("9"))
        let count = model.lists?.projectRows.first { $0.key == rolloutKey }?.cardCount ?? 0
        _ = try rig.sandbox.dropCard(id: "fx-projects-live", title: "A new rollout card",
                                     extra: ["project": ["name": "Rollout (sample)", "url": "https://linear.app/example/project/sample-rollout-0a1b2c3d4e5f"]])
        await rig.feed.refresh()
        try await waitUntil("the new card in its project") { model.lists?.projectRows.first { $0.key == rolloutKey }?.cardCount == count + 1 }
        report.pass("the view updates live", "a new card on the project took it from \(count) to \(count + 1) cards")
    }
}
