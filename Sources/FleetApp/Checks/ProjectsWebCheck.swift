import AppKit
import FleetAPI
import FleetModel
import Foundation
import Sandbox

/// The web page's Projects view (patches/board-page-projects.patch) on a sandbox copy of the
/// page: every row and every detail item says what the app's says, key 9 opens it, the other
/// views are unchanged, and a picture at phone size goes to docs/screens/phone-projects.png.
@MainActor
struct ProjectsWebCheck {
    let folder: URL

    func run(into report: inout CheckReport) async throws {
        let sandbox = try await Task.detached { try Sandbox.start() }.value
        defer { sandbox.stop() }
        let client = BoardClient(endpoint: .sandbox(sandbox))
        guard let summary = try await client.projects().summary else { throw CheckError.timedOut("the sandbox has no /api/projects") }

        // The user may have put the patch on the live board already, and the sandbox copies the
        // live page. Then the copy is taken back to the page without it first.
        let patchFile = Sandbox.defaultRepo.appending(path: "patches/board-page-projects.patch").path
        func runPatch(_ extra: [String]) throws -> Int32 {
            let patch = Process()
            patch.executableURL = URL(fileURLWithPath: "/usr/bin/patch")
            patch.arguments = ["-p1", "-s", "-d", sandbox.root.path] + extra + ["-i", patchFile]
            patch.standardOutput = FileHandle.nullDevice
            patch.standardError = FileHandle.nullDevice
            try patch.run()
            patch.waitUntilExit()
            return patch.terminationStatus
        }
        let onLive = try runPatch(["-R", "--dry-run", "-f"]) == 0
        if onLive { _ = try runPatch(["-R", "-f"]) }

        // The views before the patch, to compare after it.
        let before = try await WebPage(url: sandbox.url)
        let unpatched = try await before.run(Self.otherViews)
        before.stop()

        let status = try runPatch(["--forward"])
        report.expect(status == 0, "the patch applies to the board page",
                      "patch exited \(status)" + (onLive ? ", after taking it off the copy of the live page, which already has it" : ""))

        let page = try await WebPage(url: sandbox.url)
        defer { page.stop() }
        let patched = try await page.run(Self.otherViews)
        report.expect(patched == unpatched, "the other views are unchanged", "every view's list is the same text before and after the patch")

        let now = Date()
        let rows = ProjectRules.rows(summary, now: now)
        let pageRows = try JSONSerialization.jsonObject(with: Data(try await page.run(Self.rowsScript).utf8)) as? [[String: Any]] ?? []
        var rowDiffs: [String] = []
        for (i, row) in rows.enumerated() {
            let w = i < pageRows.count ? pageRows[i] : [:]
            let app: [String: String] = [
                "name": row.name, "chips": ([row.kindLabel, row.status, row.health?.text, row.target].compactMap { $0 }).joined(separator: "|"),
                "milestone": row.milestone ?? "", "pct": row.progress.map { "\(Int(($0 * 100).rounded()))%" } ?? "",
                "counts": row.counts, "items": row.items.joined(separator: "|"), "waiting": row.waiting.joined(separator: "|"),
                "last": row.lastChange ?? "",
            ]
            for (field, value) in app where (w[field] as? String ?? "") != value {
                rowDiffs.append("\(row.name) \(field): app \"\(value)\", page \"\(w[field] as? String ?? "")\"")
            }
        }
        report.expect(pageRows.count == rows.count && rowDiffs.isEmpty, "every row field matches the app",
                      rowDiffs.isEmpty ? "\(rows.count) rows, 8 fields each" : rowDiffs.joined(separator: "; "))

        var detailDiffs: [String] = []
        var itemCount = 0
        for row in rows {
            guard let p = ProjectRules.project(row.key, in: summary) else { continue }
            let detail = ProjectDetail(p, freshness: summary.linear, now: now)
            let lines = try await page.run(Self.detailScript, ["key": row.key]).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let app = detail.items.map { "\($0.kind.rawValue)|\($0.title)|\($0.detail ?? "")|\(Self.target($0.target))" }
                + [detail.staleNote ?? "", detail.url ?? ""]
            itemCount += detail.items.count
            if lines != app { detailDiffs.append("\(row.name): app \(app), page \(lines)") }
        }
        report.expect(detailDiffs.isEmpty, "every detail item matches the app",
                      detailDiffs.isEmpty ? "\(itemCount) items across \(rows.count) projects, with kind, title, detail, where it opens, the stale note and the Linear link" : detailDiffs.joined(separator: "; "))

        let key9 = try await page.run(#"switchView("all"); document.dispatchEvent(new KeyboardEvent("keydown", { key: "9", bubbles: true })); return view;"#)
        report.expect(key9 == "projects", "key 9 opens Projects", "the page shows \(key9)")

        try await page.resize(width: 390, height: 844)
        _ = try await page.run(##"switchView("projects"); window.scrollTo(0, 0); const h = document.querySelector("#list .view-head"); if (h) document.getElementById("list").scrollTop = h.offsetTop - 8; return "";"##)
        try await Task.sleep(for: .milliseconds(300))
        let overflow = try await page.run("return String(document.documentElement.scrollWidth > window.innerWidth)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await page.shot(to: folder.appending(path: "phone-projects.png"))
        report.expect(overflow == "false", "fits a phone screen", "no sideways scrolling at 390 points wide, picture at docs/screens/phone-projects.png")
    }

    static func target(_ t: ProjectDetail.Target?) -> String {
        switch t {
        case .card(let id): "card:\(id)"
        case .waiting(let w): "waiting:\(w.person)|\(w.what)"
        case .url(let u): "url:\(u)"
        case nil: ""
        }
    }

    /// Every other view's list as text, Projects left out.
    static let otherViews = """
    const out = [];
    for (const v of ["now", "quick", "focus", "all", "snoozed", "waiting", "closed", "chat"]) {
      switchView(v);
      out.push(v + ": " + [...document.querySelectorAll("#list > :not(.nav)")].map((e) => e.textContent.replace(/\\s+/g, " ").trim()).join(" / "));
    }
    return out.join("\\n");
    """

    static let rowsScript = """
    switchView("projects");
    const t = (e, s) => { const x = e.querySelector(s); return x ? x.textContent.trim() : ""; };
    return JSON.stringify([...document.querySelectorAll(".pj-row")].map((r) => ({
      name: t(r, ".pj-name"),
      chips: [...r.querySelector(".pj-line").children].map((c) => c.textContent.trim()).join("|"),
      milestone: t(r, ".pj-ms"), pct: t(r, ".pj-pct"), counts: t(r, ".pj-counts"),
      items: [...r.querySelectorAll(".pj-item")].map((x) => x.textContent.trim()).join("|"),
      waiting: [...r.querySelectorAll(".pj-wait")].map((x) => x.textContent.trim()).join("|"),
      last: t(r, ".pj-last"),
    })));
    """

    /// One line per item, "kind|title|detail|target", then the stale note and the Linear link.
    static let detailScript = """
    switchView("projects"); selected = "p:" + key; renderList(); renderDetail();
    const d = document.getElementById("detail"), ws = (attack && attack.waiting) || [];
    const lines = [];
    for (const card of d.querySelectorAll("article.card")) {
      const h = card.querySelector(".pj-items") && card.querySelector("h3");
      if (!h) continue;
      for (const it of card.querySelectorAll(".pj-detail-item")) {
        const small = it.querySelector("small");
        const title = small ? it.textContent.slice(0, it.textContent.length - small.textContent.length) : it.textContent;
        const w = it.dataset.wait !== undefined ? ws[Number(it.dataset.wait)] : null;
        const target = it.dataset.card ? "card:" + it.dataset.card : w ? "waiting:" + w.person + "|" + w.what : it.tagName === "A" ? "url:" + it.getAttribute("href") : "";
        lines.push([h.textContent, title, small ? small.textContent : "", target].join("|"));
      }
    }
    const note = d.querySelector(".pj-note"), link = [...d.querySelectorAll("a.btn")].find((a) => a.textContent === "Open in Linear");
    lines.push(note ? note.textContent : "", link ? link.getAttribute("href") : "");
    return lines.join("\\n");
    """
}
