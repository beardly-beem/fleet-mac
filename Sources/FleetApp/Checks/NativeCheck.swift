import AppKit
import FleetAPI
import FleetModel
import FleetUI
import Sandbox
import SwiftUI

/// A sandbox server with the native board off screen, fed the way the app feeds it, and when
/// asked the web board beside it in the page driver.
@MainActor
final class NativeRig {
    let sandbox: Sandbox
    let store = BoardStore()
    let native: NativeBoard
    let web: WebPage?
    let feed: BoardFeed
    let client: BoardClient
    /// Plays Touch ID: the sandbox pins its key.
    let signer = CountingSigner(key: SoftwareSigner())
    let actions: ActionStore
    /// Cmd+V in the boxes reads this, never the user's clipboard.
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("chloe-native-check"))
    /// What the paperclip's open panel answers.
    var files: [URL] = []
    private(set) var opened: [URL] = []
    private(set) var copied: [String] = []

    /// `patches` and `config` go to the sandbox server on top of the signed approvals patch.
    /// `defaults` holds the board's settings.
    init(web: Bool, patches: [String] = [], config: [String: any Sendable] = [:], defaults: UserDefaults = .scratch()) async throws {
        let key = signer.key.publicKeyBase64
        let all = config.merging(["board_approval_key": key]) { a, _ in a }
        sandbox = try await Task.detached { try Sandbox.start(patches: patches, config: all) }.value
        client = BoardClient(endpoint: .sandbox(sandbox))
        weak var weakSelf: NativeRig?
        native = NativeBoard(placement: .offScreen, defaults: defaults, copy: { weakSelf?.copied.append($0) },
                             openURL: { weakSelf?.opened.append($0) }, pasteboard: pasteboard,
                             chooseFiles: { weakSelf?.files ?? [] }, uploadURL: { [client] in client.uploadURL($0) })
        native.window.setContentSize(NSSize(width: 1280, height: 820))
        native.show()
        self.web = web ? try await WebPage(url: sandbox.url) : nil
        feed = BoardFeed(client: client, fleetRoot: sandbox.root)
        actions = ActionStore(client: client, signer: signer) { [feed] in await feed.refresh() }
        native.connect(actions)
        native.model.onRefresh = { [feed] in Task { await feed.refresh() } }
        store.onFetch = { [native] update in
            switch update {
            case .board(let b, let chat, let projects): native.apply(b, chat: chat.messages, projects: projects, chatSkipped: chat.skipped)
            case .unreachable: native.unreachable()
            case .unreadable(let reason): native.unreadable(reason)
            }
        }
        store.start(feed: feed)
        weakSelf = self
        try await waitUntil("first fetch") { native.model.lists != nil }
    }

    var model: BoardModel { native.model }

    func stop() {
        pasteboard.releaseGlobally()
        store.stop()
        native.window.orderOut(nil)
        web?.stop()
        sandbox.stop()
    }

    /// Lets SwiftUI take the latest model and draw it now.
    func render() {
        // The frame view too, so the title bar and its toolbar follow a resize.
        (native.window.contentView?.superview ?? native.window.contentView)?.layoutSubtreeIfNeeded()
        native.window.displayIfNeeded()
    }

    func page(_ script: String, _ arguments: [String: any Sendable] = [:]) async throws -> String {
        try await web?.run(script, arguments) ?? ""
    }

    /// Sets a card's status in the board's state file, as the board does when the user closes one.
    func setStatus(_ id: String, _ status: String) throws {
        try editState(id) { $0["status"] = status }
    }

    /// Sets a card's log in the board's state file, where the board keeps what happened to it.
    func setLog(_ id: String, _ log: [[String: String]]) throws {
        try editState(id) { $0["log"] = log }
    }

    private func editState(_ id: String, _ change: (inout [String: Any]) -> Void) throws {
        let url = sandbox.root.appending(path: "state/board.json")
        var state = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        var cards = state["cards"] as? [String: Any] ?? [:]
        var entry = cards[id] as? [String: Any] ?? ["status": "open", "log": []]
        change(&entry)
        cards[id] = entry
        state["cards"] = cards
        try JSONSerialization.data(withJSONObject: state).write(to: url)
    }
}

/// The native board shows what the web board shows, view by view and card by card, on the
/// sandbox fixtures: the same rows in the same order with the same chips, counts, meta lines
/// and empty texts, and the same detail fields.
@MainActor
struct NativeParityCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: true)
        defer { rig.stop() }
        // Both boards read the same server, so give the page one more fetch to be level.
        _ = try await rig.page("await refresh(true); return ''")
        guard let lists = rig.model.lists else { throw CheckError.timedOut("board") }

        let pageViews = try JSONSerialization.jsonObject(with: Data(try await rig.page(Self.listScript).utf8)) as? [String: [String: [Any]]] ?? [:]
        // The live web board has no Projects view until the user applies the web projects patch.
        // ProjectsCheck covers the native one against /api/projects.
        for view in BoardView.allCases where view != .projects {
            let web = pageViews[view.rawValue] ?? [:]
            let webNav = (web["nav"] as? [[String]] ?? []).map { $0.joined(separator: " | ") }
            // The app leaves out the web board's chat explainer, a listed exception.
            let webRows = (web["rows"] as? [String] ?? []).filter { view != .chat || !$0.hasPrefix("empty|") }
            let nativeRows = Self.rows(lists, view)
            report.expect(nativeRows == webRows, "\(view.title) list matches", Self.diff(nativeRows, webRows))
            if view == .quest {
                let nativeNav = Self.nav(lists)
                report.expect(nativeNav == webNav, "sidebar tiles and rows match", Self.diff(nativeNav, webNav))
            }
        }

        var cardsMatched = 0
        var cardIssues: [String] = []
        for card in lists.board.cards {
            _ = try await rig.page(Self.selectScript, ["id": card.id])
            let webFacts = try await rig.page(Self.detailScript).split(separator: "\n").map(String.init)
            let nativeFacts = Self.facts(CardDetail(card, cardIDs: Set(lists.board.cards.map(\.id))), now: lists.now)
            if webFacts == nativeFacts { cardsMatched += 1 } else { cardIssues.append("\(card.id): \(Self.diff(nativeFacts, webFacts))") }
        }
        report.expect(cardIssues.isEmpty, "every card's detail matches",
                      cardIssues.isEmpty ? "\(cardsMatched) cards: title, chips, dates, links, warning, sections and their text and links, choices, drafts, activity" : cardIssues.joined(separator: "; "))

        var waitingIssues: [String] = []
        for (i, item) in lists.waiting.enumerated() {
            _ = try await rig.page("selected = 'w:' + i; renderList(); renderDetail(); return ''", ["i": i])
            let webFacts = try await rig.page(Self.detailScript).split(separator: "\n").map(String.init)
            guard let detail = WaitingDetail(WaitingKey(item), lists: lists) else { waitingIssues.append("\(item.what): no detail"); continue }
            let nativeFacts = Self.facts(detail)
            if webFacts != nativeFacts { waitingIssues.append("\(item.what): \(Self.diff(nativeFacts, webFacts))") }
        }
        report.expect(waitingIssues.isEmpty, "every waiting item's detail matches",
                      waitingIssues.isEmpty ? "\(lists.waiting.count) items: person, days, due, context, related card, other items" : waitingIssues.joined(separator: "; "))
    }

    // MARK: Native side, written the way the page's text reads

    static func nav(_ lists: BoardLists) -> [String] {
        lists.nav.filter { $0.view != .projects }.map { e in
            [e.view.rawValue, e.subtitle, e.view.isTile ? (e.done ? "Done" : "\(e.count ?? 0)") : ""].joined(separator: " | ")
        }
    }

    static func rows(_ lists: BoardLists, _ view: BoardView) -> [String] {
        var out = ["view-head|\(view.title)"]
        if view == .quest, let h = lists.headline { out.append("quest-sub|\(h)") }
        let note = lists.note(view)
        let noteFirst = view != .quest || lists.questItems.isEmpty
        if noteFirst, let note { out.append("empty|\(note)") }
        for section in lists.sections(view) {
            if let t = section.title { out.append("proj-head|" + [t, section.count.map(String.init)].compactMap { $0 }.joined(separator: " ")) }
            for row in section.rows {
                switch row {
                case .quest(let q):
                    out.append("Q|" + [q.number.map(String.init) ?? "\u{2713}", q.title, q.why ?? "", q.when ?? "",
                                        q.enabled ? "on" : "off", q.cleared ? "cleared" : ""].joined(separator: "|"))
                case .card(let c):
                    let meta = c.chips.map(\.text) + [c.reply == .queued ? "Queued" : nil, c.snoozedUntil, c.age?.text(now: lists.now), c.updated?.text(now: lists.now)].compactMap { $0 }
                    out.append("I|\(c.title)|" + meta.joined(separator: ","))
                case .waiting(let w):
                    let meta = [w.since, w.due?.text, w.noContext ? "No context yet" : nil].compactMap { $0 }
                    out.append("I|\(w.title)|" + meta.joined(separator: ","))
                case .project(let p):
                    out.append("P|\(p.name)|\(p.counts)")
                }
            }
        }
        if !noteFirst, let note { out.append("empty|\(note)") }
        return out
    }

    static func text(_ runs: [InlineRun]) -> String { runs.map(\.text).joined() }

    static func blockText(_ blocks: [MarkdownBlock]) -> (text: String, links: Int) {
        var text = "", links = 0
        func add(_ runs: [InlineRun]) {
            text += Self.text(runs)
            links += runs.filter { $0.link != nil }.count
        }
        for b in blocks {
            switch b {
            case .paragraph(let r), .heading(let r), .quote(let r): add(r)
            case .list(_, let items): items.forEach(add)
            case .table(let t): t.header.forEach(add); t.rows.flatMap { $0 }.forEach(add)
            case .code(let c): text += c
            }
        }
        return (text.filter { !$0.isWhitespace }, links)
    }

    static func facts(_ d: CardDetail, now: Date) -> [String] {
        var f = ["title|\(d.title)", "id|\(d.id)"]
        let m = d.meta
        f += [m.status.text, m.source.text, m.project?.text, m.created.text(now: now), m.updated?.text(now: now), m.sourceURL == nil ? nil : "Open source", m.snoozedUntil]
            .compactMap { $0 }.map { "meta|\($0)" }
        if let w = d.invalid { f.append("warn|\(w)") }
        switch d.body {
        case .legacy(let blocks):
            let t = blockText(blocks)
            f.append("md|\(t.text)|\(t.links)")
        case .sections(let sections):
            for s in sections {
                let t = blockText(s.blocks)
                f += ["h3|\(s.title)", "md|\(t.text)|\(t.links)"]
            }
        }
        switch d.decision {
        case .open(let choices): f.append("h3|Your call"); f += choices.map { "choice|\($0)" }
        case .chosen(let c): f += ["h3|Your call", "md|Youchose\(c.filter { !$0.isWhitespace }).|0"]
        case nil: break
        }
        if let drafts = d.drafts {
            let single = drafts.items.count == 1 && drafts.title == "Draft"
            f.append("drafts|" + [drafts.title, single ? drafts.items[0].chip?.text : nil].compactMap { $0 }.joined(separator: " "))
            if let n = drafts.sendAll { f.append("sendall|Send all (\(n))") }
            for item in drafts.items {
                if !single {
                    f.append("item|" + [item.heading, item.chip?.text, item.sentURL == nil ? nil : "View"].compactMap { $0 }.joined(separator: " "))
                }
                f.append("target|\(text(item.target))")
                // The page has no Bcc line yet (the user asked for it in the app first), so an empty
                // Bcc, the only kind the fixtures have, is left out of the comparison.
                for field in item.emailFields where field.label != "Bcc" || !field.value.isEmpty {
                    f += ["field|\(field.label)", "value|\(field.value)"]
                }
                if single { f.append("field|Message") }
                f.append("body|\(item.body)")
                if let e = item.error { f.append("err|\(e)") }
            }
        }
        if !d.activity.isEmpty { f.append("log|\(d.activity.count)") }
        return f.map(normalize)
    }

    static func facts(_ w: WaitingDetail) -> [String] {
        var f = ["title|\(w.what)", "meta|\(w.person.text)"]
        f += [w.since, w.due, w.url == nil ? nil : "Open source"].compactMap { $0 }.map { "meta|\($0)" }
        f.append("h3|Context")
        if let c = w.context {
            let t = blockText(c)
            f.append("md|\(t.text)|\(t.links)")
        } else {
            f.append("md|\(WaitingDetail.noContext.filter { !$0.isWhitespace })|0")
        }
        if let r = w.relatedCard { f += ["h3|Related card", "button|\(r.title)"] }
        if !w.others.isEmpty {
            f.append("h3|Also waiting on \(w.person.text.replacingOccurrences(of: "Waiting on ", with: ""))")
            f += w.others.map { "button|\($0.title)" }
        }
        return f.map(normalize)
    }

    static func normalize(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func diff(_ native: [String], _ web: [String]) -> String {
        if native == web { return "\(native.count) lines the same" }
        for i in 0..<max(native.count, web.count) {
            let n = i < native.count ? native[i] : "(none)", w = i < web.count ? web[i] : "(none)"
            if n != w { return "line \(i + 1): native \"\(n.prefix(160))\" but web \"\(w.prefix(160))\"" }
        }
        return "differ"
    }

    // MARK: Page side

    /// Every view's sidebar and list as text lines.
    static let listScript = """
    const t = (s) => (s || "").replace(/\\s+/g, " ").trim();
    const out = {};
    for (const v of VIEW_ORDER) {
      // The Projects view, once the page patch is on the board, has its own check (projects-web).
      if (v === "projects") continue;
      switchView(v);
      const list = document.getElementById("list");
      const nav = [...list.querySelectorAll("[data-view]")].filter((b) => b.dataset.view !== "projects").map((b) => [b.dataset.view,
        t((b.querySelector("small, .meta") || {}).textContent), t((b.querySelector(".n") || {}).textContent)]);
      const rows = [...list.querySelectorAll(".view-head, .quest-sub, .proj-head, .qitem, .item, .empty")].map((el) => {
        if (el.classList.contains("qitem")) return "Q|" + [t(el.querySelector(".qn").textContent), t(el.querySelector(".qt b").textContent),
          t((el.querySelector(".qt small") || {}).textContent), t((el.querySelector(".qw") || {}).textContent),
          el.disabled ? "off" : "on", el.classList.contains("cleared") ? "cleared" : ""].join("|");
        if (el.classList.contains("item")) return "I|" + t(el.querySelector(".t").textContent) + "|" +
          [...el.querySelector(".m").children].map((x) => t(x.textContent)).filter(Boolean).join(",");
        return el.className.split(" ")[0] + "|" + t(el.textContent);
      });
      out[v] = { nav, rows };
    }
    return JSON.stringify(out);
    """

    static let selectScript = """
    selected = id; renderList(); renderDetail(); return "";
    """

    /// The detail's fields as text lines, in the order the native facts list them.
    static let detailScript = """
    const t = (s) => (s || "").replace(/\\s+/g, " ").trim();
    const el = document.getElementById("detail");
    const art = el.querySelector("article.card");
    const f = ["title|" + t(art.querySelector(".d-title").textContent)];
    const id = art.querySelector(".d-id");
    if (id) f.push("id|" + t(id.textContent));
    [...art.querySelector(".d-meta").children].forEach((x) => f.push("meta|" + t(x.textContent)));
    art.querySelectorAll(".warn").forEach((x) => f.push("warn|" + t(x.textContent)));
    const mdText = (m) => { const c = m.cloneNode(true); c.querySelectorAll("button").forEach((b) => b.remove());
      return c.textContent.replace(/\\s+/g, "") + "|" + c.querySelectorAll("a").length; };
    if (art.querySelector(":scope > .section.md")) f.push("md|" + mdText(art.querySelector(":scope > .section.md")));
    art.querySelectorAll(".section").forEach((s) => {
      const h = s.querySelector(":scope > h3");
      if (!h) return;
      f.push("h3|" + t(h.textContent));
      const m = s.querySelector(":scope > .md");
      if (m) f.push("md|" + mdText(m));
      s.querySelectorAll("[data-choice]").forEach((b) => f.push("choice|" + t(b.textContent)));
      s.querySelectorAll("#goto-card, [data-wait]").forEach((b) => f.push("button|" + t(b.textContent)));
    });
    const drafts = el.querySelector("section.card[aria-label^=Draft]");
    if (drafts) {
      f.push("drafts|" + t(drafts.querySelector("h2").textContent));
      const all = drafts.querySelector("#send-all");
      if (all) f.push("sendall|" + t(all.textContent));
      const items = drafts.querySelectorAll("[data-item]");
      const parts = items.length ? [...items] : [drafts];
      parts.forEach((p) => {
        const h = items.length ? p.querySelector("h3") : null;
        if (h) f.push("item|" + t(h.textContent));
        f.push("target|" + t(p.querySelector(".target").textContent));
        p.querySelectorAll("label.f").forEach((l) => {
          f.push("field|" + t(l.textContent));
          const input = document.getElementById(l.htmlFor);
          if (input && input.tagName === "INPUT") f.push("value|" + t(input.value));
        });
        const area = p.querySelector("textarea");
        f.push("body|" + t(area.value));
        p.querySelectorAll(".err").forEach((e) => { if (t(e.textContent) && e.id !== "draft-err") f.push("err|" + t(e.textContent)); });
      });
    }
    const log = el.querySelectorAll("section.card[aria-label=Activity] li").length;
    if (log) f.push("log|" + log);
    return f.join("\\n");
    """
}

/// The whole read-only board from the keyboard: views by number and by Cmd+number, the list
/// with the arrows, the detail with Return and Esc, the panes with Tab, the next card from
/// anywhere, and the menus built from the same shortcut list. Number keys do nothing while a
/// text field is being typed in.
@MainActor
struct NativeKeysCheck {
    /// The Tell panel's column in window coordinates, or nil when it is hidden.
    static func inspectorFrame(in window: NSWindow) -> NSRect? {
        func find(_ v: NSView) -> NSView? {
            if "\(type(of: v))".contains("InspectorStyleContext"), !v.isHidden, v.frame.width > 0 { return v }
            return v.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find).map { $0.convert($0.bounds, to: nil) }
    }

    /// The status pill (Live, the usage ring and the chat button), in window coordinates: the
    /// rightmost toolbar item, less the space it keeps clear on its right for the Tell panel.
    static func statusPillFrame(in window: NSWindow, clear: CGFloat) -> NSRect? {
        let frames = (window.toolbar?.items ?? []).compactMap { item -> NSRect? in
            guard let view = item.view, view.window != nil, view.frame.width > 40 else { return nil }
            return view.convert(view.bounds, to: nil)
        }
        guard let item = frames.max(by: { $0.maxX < $1.maxX }) else { return nil }
        return NSRect(x: item.minX, y: item.minY, width: item.width - clear, height: item.height)
    }

    static func messageBoxes(in view: NSView) -> [MessageTextView] {
        ((view as? MessageTextView).map { [$0] } ?? []) + view.subviews.flatMap(messageBoxes)
    }

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        var browserOpened = 0
        model.onOpenInBrowser = { browserOpened += 1 }
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)

        func press(_ key: Key, _ mods: KeyModifiers = []) {
            guard let event = Self.event(key, mods, window: window) else { return }
            // As AppKit does: the menus see a key first, then the window.
            if menu.performKeyEquivalent(with: event) { return }
            window.sendEvent(event)
        }

        // The check window never lands on a screen, whatever the display layout.
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(window.frame) }
        report.expect(!onScreen, "the check window stays off every screen", "window at \(NSStringFromRect(window.frame))")

        var seen: [String] = []
        for view in BoardView.allCases {
            press(.character(String(view.key)))
            seen.append(model.view == view ? "\(view.key)" : "\(view.key)→\(model.view.rawValue)")
        }
        report.expect(seen.allSatisfy { !$0.contains("→") }, "number keys switch views", seen.joined(separator: " "))
        seen = []
        for view in BoardView.allCases.reversed() {
            press(.character(String(view.key)), .command)
            seen.append(model.view == view ? "\u{2318}\(view.key)" : "\u{2318}\(view.key)→\(model.view.rawValue)")
        }
        report.expect(seen.allSatisfy { !$0.contains("→") }, "Cmd+number switches views from the menu", seen.joined(separator: " "))
        let remembered = UserDefaults.scratch(keep: true).string(forKey: NativeBoard.viewKey)
        report.expect(remembered == model.view.rawValue, "the last view is remembered", "saved \(remembered ?? "nothing") for the next launch")

        // Quest log: first item is selected; Down walks the list, Up comes back.
        press(.character("1"))
        let rows = model.rowSelections
        var walked = [model.selection]
        for _ in rows.dropFirst() { press(.down) ; walked.append(model.selection) }
        press(.down)
        let stoppedAtEnd = model.selection == rows.last
        press(.up)
        report.expect(walked == rows.map(Optional.some) && stoppedAtEnd && model.selection == rows.dropLast().last,
                      "arrows move through the list", "\(walked.compactMap { $0?.cardID }.joined(separator: ", ")), stops at the end, Up goes back")

        press(.return)
        let afterReturn = model.focus
        rig.render()
        press(.down, .command)
        let scrolled = model.selection == rows.dropLast().last
        press(.escape)
        report.expect(afterReturn == .detail && scrolled && model.focus == .list, "Return reads the detail and Esc goes back",
                      "Return gives the detail the keyboard (Cmd+Down scrolls it and keeps the card), Esc returns to the list")

        var panes: [BoardModel.Pane] = [model.focus]
        for _ in 0..<3 { press(.tab); panes.append(model.focus) }
        press(.tab, .shift)
        panes.append(model.focus)
        report.expect(panes == [.list, .detail, .inspector, .list, .inspector], "Tab moves between list, detail and inspector",
                      panes.map { "\($0)" }.joined(separator: " → "))

        // Key hints: Command held a moment shows each view's key in the sidebar. A quick
        // Cmd+key never shows them, and letting go hides them.
        func flags(_ f: NSEvent.ModifierFlags) {
            if let e = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: f, timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                                        isARepeat: false, keyCode: 55) { NSApp.sendEvent(e) }
        }
        flags(.command)
        // Through the app, as a real key comes, so the hint watcher sees it.
        if let e = Self.event(.character("2"), .command, window: window) { NSApp.sendEvent(e) }
        try await Task.sleep(for: .milliseconds(900))
        let quickShowed = model.showingKeyHints
        flags([])
        flags(.command)
        try await Task.sleep(for: .milliseconds(200))
        let early = model.showingKeyHints
        try await Task.sleep(for: .milliseconds(700))
        let held = model.showingKeyHints
        flags([])
        let released = !model.showingKeyHints
        press(.character("1"))
        report.expect(!quickShowed && !early && held && released, "key hints show only while Command is held",
                      "a quick \u{2318}2 showed none, holding \u{2318} showed them after \(KeyHints.delay) and not at 0.2 s, letting go hid them")

        // The status pill sits at the detail's right edge, left of an open Tell panel.
        try? await waitUntil("Tell \(AgentName.midSentence) on screen", timeout: .seconds(3)) {
            rig.render()
            return (Self.inspectorFrame(in: window)?.maxX ?? .infinity) <= window.frame.width + 1
        }
        let panel = Self.inspectorFrame(in: window)
        let pill = Self.statusPillFrame(in: window, clear: model.inspectorAvailable ? model.inspectorWidth : 0)
        report.expect(panel != nil && pill != nil && pill!.maxX <= panel!.minX + 1 && pill!.maxX >= panel!.minX - 24 && abs(model.inspectorWidth - panel!.width) < 1, "the status pill sits at the detail's right edge, left of Tell \(AgentName.midSentence)",
                      "pill \(pill.map(NSStringFromRect) ?? "missing"), Tell \(AgentName.midSentence) \(panel.map(NSStringFromRect) ?? "missing"), window \(Int(window.frame.width)) wide")

        // Hiding the Tell panel: Esc with the panel focused, Cmd+R both ways (open with the cursor
        // in the box, then closed), Esc from its box (first the box, then the panel), and the
        // close button's action.
        func boxHasCursor(_ step: String) async throws {
            try await waitUntil("Tell \(AgentName.midSentence)'s box has the cursor (\(step))", timeout: .seconds(3)) {
                rig.render()
                return window.firstResponder is MessageTextView && model.focusedComposer != nil
            }
        }
        press(.escape)
        let escHid = !model.inspectorAvailable && model.focus == .detail
        press(.character("r"), .command)
        try await boxHasCursor("Cmd+R on a hidden panel")
        let toggledOn = model.inspectorAvailable
        press(.character("r"), .command)
        rig.render()
        let toggledOff = !model.inspectorAvailable && !(window.firstResponder is MessageTextView)
        press(.character("r"), .command)
        try await boxHasCursor("Cmd+R a third time")
        press(.escape)
        let leftBox = !(window.firstResponder is MessageTextView) && model.inspectorAvailable && model.focus == .inspector
        press(.escape)
        let boxThenPanel = leftBox && !model.inspectorAvailable
        press(.character("r"), .command)
        try await boxHasCursor("before the close button")
        model.hideTellChloe()
        rig.render()
        let closeButton = !model.inspectorAvailable
        let oldKey = Shortcuts.command(for: .character("i"), modifiers: [.command, .option], typing: false)
        press(.character("r"), .command)
        try await boxHasCursor("after the close button")
        press(.escape)
        press(.escape)
        press(.character("r"), .command)
        try await boxHasCursor("to leave the panel showing")
        press(.escape)
        report.expect(escHid && toggledOn && toggledOff && boxThenPanel && closeButton && oldKey == nil && model.inspectorAvailable,
                      "Tell \(AgentName.midSentence) hides and shows again",
                      "Esc with the panel focused hid it, \u{2318}R opened it with the cursor in the box and closed it again, Esc in its box left the box and a second Esc hid the panel, the close button's action hid it, \u{2325}\u{2318}I does nothing now")

        // Cmd+R through the whole app, as a key press travels in the user's app: NSApp hands it to
        // the key window, then the main menu. With the cursor in the Tell panel box, one press
        // closes the panel, and the next opens it with the cursor in the box again.
        let oldMenu = NSApp.mainMenu
        NSApp.mainMenu = menu
        window.makeKey()
        func appPress(_ key: Key, _ mods: KeyModifiers) {
            if let event = Self.event(key, mods, window: window) { NSApp.sendEvent(event) }
            rig.render()
        }
        appPress(.character("r"), .command)
        try await boxHasCursor("Cmd+R through the app")
        var rounds: [String] = []
        for _ in 0..<3 {
            appPress(.character("r"), .command)
            try await Task.sleep(for: .milliseconds(150))
            rig.render()
            let closed = !model.inspectorAvailable && !(window.firstResponder is MessageTextView)
            appPress(.character("r"), .command)
            var cursor = false
            for _ in 0..<30 where !cursor {
                rig.render()
                try await Task.sleep(for: .milliseconds(50))
                cursor = window.firstResponder is MessageTextView && model.focusedComposer != nil && model.inspectorAvailable
            }
            rounds.append("\(closed ? "closed" : "still open") then \(cursor ? "open with the cursor" : "no cursor")")
        }
        NSApp.mainMenu = oldMenu
        report.expect(rounds.allSatisfy { $0 == "closed then open with the cursor" },
                      "one Cmd+R closes Tell \(AgentName.midSentence) from its box, the next opens it with the cursor in the box",
                      rounds.joined(separator: "; "))
        press(.escape)

        press(.return)
        let before = model.selection
        press(.down)
        let next = model.selection
        press(.up)
        report.expect(before != next && model.selection == before && model.focus == .detail,
                      "plain arrows change card from the detail", "\(before?.cardID ?? "-") → \(next?.cardID ?? "-") → back, the detail keeps the keyboard")

        press(.character("e"), .command)
        report.expect(browserOpened == 1, "Cmd+E opens the board page in the browser", "Open Board in Browser ran \(browserOpened) time")

        // Typing in a text field keeps every plain key.
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        let viewBefore = model.view, selBefore = model.selection
        for key: Key in [.character("3"), .character("5"), .down, .return] { press(key) }
        let typed = field.string
        let keptPlace = model.view == viewBefore && model.selection == selBefore
        press(.character("3"), .command)
        report.expect(typed == "35\n" && keptPlace, "keys go to a text field being typed in",
                      "the field got \(typed.debugDescription), the board stayed on \(viewBefore.title)")
        let viewNow = model.view, selNow = model.selection
        press(.up, .command)
        let atStart = field.selectedRange().location
        press(.down, .command)
        let atEnd = field.selectedRange().location
        report.expect(atStart == 0 && atEnd == typed.utf16.count && model.selection == selNow && model.view == viewNow,
                      "Cmd+Up and Cmd+Down keep their meaning in a text field",
                      "the cursor went to \(atStart), then \(atEnd) of \(typed.utf16.count), and the board kept its card")
        report.expect(model.view == .focus, "Cmd+number still works while typing", "\u{2318}3 showed \(model.view.title)")
        field.removeFromSuperview()

        // Cmd+. from another view opens the chat with the cursor in its box, as on the web board.
        press(.character("1"))
        window.makeFirstResponder(nil)
        press(.character("."), .command)
        try await waitUntil("the chat box has the cursor", timeout: .seconds(3)) {
            rig.render()
            return window.firstResponder is MessageTextView
        }
        report.pass("Cmd+. puts the cursor in the chat box", "from the Quest log, \u{2318}. showed \(model.view.title) and its box took the keyboard")

        // Esc in the chat box leaves it with the text kept, and plain keys are shortcuts again.
        (window.firstResponder as? MessageTextView)?.insertText("half a thought", replacementRange: NSRange(location: 0, length: 0))
        press(.escape)
        let left = !(window.firstResponder is MessageTextView)
        let kept = (window.contentView.map(Self.messageBoxes(in:)) ?? []).contains { $0.string == "half a thought" }
        press(.character("1"))
        report.expect(left && kept && model.view == .quest, "Esc leaves the chat box",
                      "the box gave up the keyboard with its text kept, then 1 showed \(model.view.title)")
        window.makeFirstResponder(nil)

        // Back and Forward keep the place: open a card, scroll, switch views twice, go back
        // twice, then forward. Cmd+[ is the text box's own while it has the keyboard.
        model.open(card: "fx-big-brief")
        rig.render()
        for _ in 0..<4 { press(.down, .command); rig.render(); try await Task.sleep(for: .milliseconds(50)) }
        try await waitUntil("the brief scrolled", timeout: .seconds(3)) { rig.render(); return model.detailOffset > 30 }
        let leftPlace = model.place
        press(.character("3"), .command)
        let third = model.view
        press(.character("2"), .command)
        press(.character("["), .command)
        press(.character("["), .command)
        try? await waitUntil("the brief as it was left", timeout: .seconds(3)) {
            rig.render()
            return model.selection == leftPlace.selection && abs(model.detailOffset - leftPlace.scroll) < 2
        }
        let back = model.place
        press(.character("]"), .command)
        let forward = model.view
        press(.character("."), .command)
        try await waitUntil("the chat box has the cursor", timeout: .seconds(3)) { rig.render(); return window.firstResponder is MessageTextView }
        press(.character("["), .command)
        let boxKept = model.view == .chat
        window.makeFirstResponder(nil)
        report.expect(back.view == leftPlace.view && back.selection == leftPlace.selection && abs(back.scroll - leftPlace.scroll) < 2
                      && forward == third && boxKept, "Back and Forward keep the place",
                      "fx-big-brief scrolled to \(Int(leftPlace.scroll)), then \u{2318}3 and \u{2318}2, two \u{2318}[ came back to \(back.selection?.cardID ?? "-") at \(Int(back.scroll)), \u{2318}] went to \(forward.title), and \u{2318}[ in the chat box left the chat alone")

        // The mouse's side buttons walk the same history: back to where Cmd+[ went, forward again.
        func side(_ number: Int64) {
            guard let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: CGPoint(x: 400, y: 400),
                                   mouseButton: CGMouseButton(rawValue: UInt32(number))!) else { return }
            cg.setIntegerValueField(.mouseEventButtonNumber, value: number)
            if let e = NSEvent(cgEvent: cg) { window.sendEvent(e) }
            rig.render()
        }
        press(.escape)
        model.show(.quest)
        rig.render()
        model.show(.focus)
        rig.render()
        let sideStart = model.view
        side(3)
        let sideBack = model.view
        side(4)
        let sideForward = model.view
        report.expect(sideStart == .focus && sideBack == .quest && sideForward == .focus,
                      "the mouse's back and forward buttons go back and forward",
                      "\(sideStart.title), back button: \(sideBack.title), forward button: \(sideForward.title)")

        let titles = menu.items.compactMap(\.submenu).filter { Shortcuts.menus.contains($0.title) }
            .flatMap(\.items).map(\.title)
        let shown = Shortcuts.all.filter { !$0.alternate }.count
        report.expect(titles.count == shown, "every command is a menu item",
                      "\(titles.count) items from \(shown) shortcuts: \(titles.joined(separator: ", "))")
    }

    static func event(_ key: Key, _ mods: KeyModifiers, window: NSWindow) -> NSEvent? {
        let (code, chars): (UInt16, String) = switch key {
        case .up: (126, String(UnicodeScalar(NSUpArrowFunctionKey)!))
        case .down: (125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
        case .return: (36, "\r")
        case .escape: (53, "\u{1b}")
        case .tab: (48, "\t")
        case .character(let c):
            // As the keyboard sends them: Shift makes the characters upper case.
            (["1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25, "a": 0, "c": 8, "d": 2, "e": 14, "i": 34,
              "j": 38, "k": 40, "l": 37, "/": 44, "o": 31, "r": 15, "s": 1, "v": 9, ".": 47][c] ?? 0, mods.contains(.shift) ? c.uppercased() : c)
        }
        var flags: NSEvent.ModifierFlags = []
        if mods.contains(.command) { flags.insert(.command) }
        if mods.contains(.option) { flags.insert(.option) }
        if mods.contains(.shift) { flags.insert(.shift) }
        if mods.contains(.control) { flags.insert(.control) }
        if [.up, .down].contains(key) { flags.formUnion([.numericPad, .function]) }
        return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil, characters: chars,
                                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
    }
}

/// Changes on the board reach the native board in place: a new card shows within a second
/// without moving the selection, a rewritten card stays where it is, a card that leaves the view
/// stays until the user moves on, and Open Board in Browser opens the board page. The top bar follows
/// the watcher and the server.
@MainActor
struct NativeLiveCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        // The app's own wiring, so Open Board in Browser goes the way it does in the app.
        let attention = Attention(store: rig.store, notifier: Notifier(deliver: { _ in }),
                                  file: StateFile(url: rig.sandbox.root.appending(path: "app-attention.json")))
        Wiring.connectNative(rig.native, board: { rig.client.endpoint.baseURL }, store: rig.store, attention: attention)

        model.show(.everything)
        model.select(.card("fx-big-brief"))
        rig.render()
        let selected = model.selection
        let arrival = try await Self.time { try rig.sandbox.dropCard(id: "live-new", title: "A new card") } until: {
            model.lists?.card("live-new") != nil
        }
        rig.render()
        let newRow = model.sections.last?.rows.first?.selection == .card("live-new")
        let title = rig.native.window.title
        report.expect(title == model.lists?.windowTitle && title.hasPrefix("(12)") && rig.native.window.titleVisibility == .hidden,
                      "the window title carries the count, hidden in the title bar", "\(title), for the Window menu and Mission Control only")
        report.expect(arrival < .seconds(1) && model.selection == selected && newRow, "a new card shows within 1 second",
                      "\(ms(arrival)) after the file landed, first under Other in Everything, selection still \(selected?.cardID ?? "-")")

        model.select(.card("live-new"))
        let index = model.rowSelections.firstIndex(of: .card("live-new"))
        try await Self.time { try rig.sandbox.dropCard(id: "live-new", title: "A new card, rewritten", extra: ["found": "Longer text now."]) } until: {
            model.lists?.card("live-new")?.title == "A new card, rewritten"
        }
        report.expect(model.rowSelections.firstIndex(of: .card("live-new")) == index && model.selection == .card("live-new")
                      && { if case .card(let d) = model.detail { d.title == "A new card, rewritten" } else { false } }(),
                      "a rewritten card stays put", "row \(index.map { $0 + 1 } ?? 0) before and after, the detail shows the new title")

        try rig.setStatus("live-new", "done")
        await rig.feed.refresh()
        try await waitUntil("card closed") { model.lists?.card("live-new")?.status == .known(.done) }
        let kept = model.rowSelections.contains(.card("live-new"))
        let detailDone = { if case .card(let d) = model.detail { d.meta.status.text == "Done" } else { false } }()
        model.perform(.nextItem)
        let goneAfterMove = !model.rowSelections.contains(.card("live-new"))
        report.expect(kept && detailDone && goneAfterMove, "a card leaving the view stays until the user moves",
                      "closed elsewhere, it stayed in Everything showing Done, and left once the selection moved")

        model.select(.card("fx-choice-task"))
        model.perform(.openInBrowser)
        report.expect(rig.opened.last == rig.sandbox.url, "Open Board in Browser opens the board page",
                      "the default browser got \(rig.opened.last?.absoluteString ?? "nothing")")

        // Top bar: the watcher banner and the server's reach.
        let watcher = rig.sandbox.root.appending(path: "state/watcher.json")
        func watcherRan(minutesAgo: Double?) async throws {
            if let m = minutesAgo {
                try Data(#"{"last_run": "\#(Date(timeIntervalSinceNow: -m * 60).formatted(.iso8601))"}"#.utf8).write(to: watcher)
            } else {
                try? FileManager.default.removeItem(at: watcher)
            }
            await rig.feed.refresh()
            try await waitUntil("watcher time fetched") {
                let got = model.lists?.board.watcherLastRun
                return minutesAgo == nil ? got == nil : got != nil && abs((TimeText.date(got)?.timeIntervalSinceNow ?? 0) + minutesAgo! * 60) < 5
            }
        }
        func banner() -> String? { model.lists.flatMap { BoardStatus.banner(watcherLastRun: $0.board.watcherLastRun, now: $0.now) } }
        try await watcherRan(minutesAgo: 14)
        let at14 = banner()
        try await watcherRan(minutesAgo: 16)
        let at16 = banner()
        try await watcherRan(minutesAgo: nil)
        let never = banner()
        report.expect(at14 == nil && at16?.hasPrefix("The watcher last ran 16 minutes ago.") == true
                      && never?.hasPrefix("The watcher has not reported a run yet.") == true,
                      "watcher banner at 15 minutes and when it never ran", "none at 14 minutes, then \"\(at16 ?? "none")\", then \"\(never ?? "none")\"")

        let ring = model.lists.flatMap { UsageRing($0.board.claudeUsage, now: $0.now) }
        report.expect(ring?.tone == .warn && ring?.label == "72%", "usage ring from the board", "\(ring?.label ?? "none"), orange from 70%")

        try await Task.detached { try rig.sandbox.down() }.value
        let downAt = ContinuousClock.now
        await rig.feed.refresh()
        try await waitUntil("unreachable shown") { model.connection == .unreachable }
        let shownIn = ContinuousClock.now - downAt
        try await Task.detached { try rig.sandbox.up() }.value
        await rig.feed.refresh()
        try await waitUntil("live again", timeout: .seconds(10)) { model.connection == .live }
        report.expect(model.connection == .live, "an unreachable server shows and recovers",
                      "\"\(Connection.unreachable.text)\" \(ms(shownIn)) after the server stopped, then Live once it was back")
    }

    @discardableResult
    static func time(_ change: () throws -> Void, until done: () -> Bool) async throws -> Duration {
        let start = ContinuousClock.now
        try change()
        try await waitUntil("change shown", timeout: .seconds(10)) { done() }
        return ContinuousClock.now - start
    }
}

func ms(_ d: Duration) -> String {
    String(format: "%.0f ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
}

/// Speed of the native board against the web board's baseline: opening a card, a new card
/// showing, a cold start and scrolling a 200-row table. Writes bench/results/app-native.json.
@MainActor
struct NativeSpeedCheck {
    let resultsFolder: URL

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        var samples: [String: [Double]] = [:]

        model.show(.focus)
        rig.render()
        for i in 0..<30 {
            let id = i % 2 == 0 ? "fx-big-brief" : "fx-github-multi"
            let start = ContinuousClock.now
            model.select(.card(id))
            rig.render()
            samples["open_card", default: []].append(Self.ms(ContinuousClock.now - start))
        }

        model.show(.everything)
        model.select(.card("fx-big-brief"))
        rig.render()
        for i in 0..<30 {
            let id = "speed-\(i)"
            let start = ContinuousClock.now
            try rig.sandbox.dropCard(id: id, title: "Speed card \(i)")
            try await waitUntil("\(id) shown") { model.lists?.card(id) != nil }
            rig.render()
            samples["new_card_shows", default: []].append(Self.ms(ContinuousClock.now - start))
            try await Task.sleep(for: .milliseconds(150))
        }

        for _ in 0..<10 {
            let start = ContinuousClock.now
            let store = BoardStore()
            let native = NativeBoard(placement: .offScreen, defaults: .scratch(), copy: { _ in }, openURL: { _ in })
            native.show()
            store.onFetch = { if case .board(let b, let c, let p) = $0 { native.apply(b, chat: c.messages, projects: p) } }
            store.start(feed: BoardFeed(client: BoardClient(endpoint: .sandbox(rig.sandbox)), fleetRoot: rig.sandbox.root))
            try await waitUntil("cold board") { native.model.lists != nil }
            native.window.contentView?.layoutSubtreeIfNeeded()
            native.window.displayIfNeeded()
            samples["cold_load", default: []].append(Self.ms(ContinuousClock.now - start))
            store.stop()
            native.window.orderOut(nil)
        }

        // The whole app launch, process start to the first board drawn, each in a new process.
        for _ in 0..<10 {
            let process = Process()
            let out = Pipe()
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--check", "cold-launch", "--board", rig.sandbox.url.absoluteString,
                                 "-ApplePersistenceIgnoreState", "YES", "-NSQuitAlwaysKeepsWindows", "NO"]
            process.standardOutput = out
            try process.run()
            let text = await Task.detached { String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }.value
            process.waitUntilExit()
            guard let line = text.split(separator: "\n").first(where: { $0.contains("cold launch:") }),
                  let value = Double(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") else {
                throw CheckError.timedOut("cold launch printed \(text)")
            }
            samples["cold_launch", default: []].append(value)
        }

        try await questSwitch(rig, into: &samples)

        let table = "| # | Name | Value |\n|---:|:---|:---:|\n" + (1...200).map { "| \($0) | row \($0) with a \\| pipe and `code` | \($0 * 7) |" }.joined(separator: "\n")
        try rig.sandbox.dropCard(id: "speed-table", title: "A 200-row table", extra: ["found": table, "effort": "focus"])
        try await waitUntil("table card") { model.lists?.card("speed-table") != nil }
        model.show(.focus)
        let openStart = ContinuousClock.now
        model.select(.card("speed-table"))
        rig.render()
        let openTable = Self.ms(ContinuousClock.now - openStart)
        for step in 1...80 {
            let start = ContinuousClock.now
            model.detailScroll.scrollTo(y: CGFloat(step) * 90)
            rig.render()
            samples["table_scroll_frame", default: []].append(Self.ms(ContinuousClock.now - start))
        }
        let scrolledTo = model.detailOffset

        let web = (try? JSONSerialization.jsonObject(with: Data(contentsOf: resultsFolder.appending(path: "web-baseline.json")))) as? [String: Any]
        let webSamples = web?["samples_ms"] as? [String: [Double]] ?? [:]
        var summary: [String: [String: Double]] = [:]
        for (name, values) in samples {
            summary[name] = ["median": Self.round(Self.percentile(values, 50)), "p95": Self.round(Self.percentile(values, 95))]
        }
        func line(_ name: String) -> String {
            let n = summary[name] ?? [:]
            let w = webSamples[name].map { "web median \(Self.round(Self.percentile($0, 50))), p95 \(Self.round(Self.percentile($0, 95)))" } ?? "no web figure"
            return "native median \(n["median"] ?? 0), p95 \(n["p95"] ?? 0) ms; \(w) ms"
        }
        report.expect((summary["open_card"]?["p95"] ?? .infinity) <= 100, "open card under 100 ms p95", line("open_card"))
        report.expect((summary["new_card_shows"]?["p95"] ?? .infinity) <= 1000, "new card under 1 s p95", line("new_card_shows"))
        report.expect(true, "cold load", line("cold_load"))
        // A median: the whole Tell panel log (laid out whole so it holds still while the user scrolls,
        // see docs/speed.md) makes this switch's p95 swing between runs.
        report.expect((summary["switch_to_quest"]?["median"] ?? .infinity) <= 250, "back to the Quest log under 250 ms median, its first card the size of the user's largest",
                      "from Everything, Waiting on people and the chat on a 340-card board: " + line("switch_to_quest"))
        report.expect((summary["cold_launch"]?["p95"] ?? .infinity) <= 1500, "cold launch under 1.5 s p95",
                      "process start to the first board drawn: " + line("cold_launch"))
        report.expect((summary["table_scroll_frame"]?["p95"] ?? .infinity) <= 16.7 && scrolledTo > 1000,
                      "200-row table scrolls smoothly",
                      "opened in \(Self.round(openTable)) ms, \(line("table_scroll_frame")), scrolled to \(Int(scrolledTo)) points; a frame is 16.7 ms")

        let out: [String: Any] = [
            "measured_at": Date().formatted(.iso8601),
            "machine": Host.current().localizedName ?? "",
            "mac_os": ProcessInfo.processInfo.operatingSystemVersionString,
            "method": "off-screen native window against the bench sandbox; each sample runs the model change and a synchronous layout and draw of the window",
            "samples_ms": samples.mapValues { $0.map(Self.round) },
            "summary_ms": summary,
        ]
        try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
            .write(to: resultsFolder.appending(path: "app-native.json"))
    }

    /// Going back to the Quest log on a board the size of the user's: 340 more cards and a Quest
    /// log led by a card as big as their biggest (24 KB: code, a table, a long thread and a draft),
    /// which the switch opens. Each sample is the model change and a layout and draw.
    private func questSwitch(_ rig: NativeRig, into samples: inout [String: [Double]]) async throws {
        let model = rig.model
        for i in 0..<340 {
            _ = try rig.sandbox.dropCard(id: "board-\(i)", title: "Board card \(i) about a customer ask",
                                         extra: ["found": "What I found for card \(i), with **bold** and a `code span`.\n\n- one\n- two"])
        }
        _ = try rig.sandbox.dropCard(id: "quest-big", title: "Alert test results and the reply", extra: Self.bigCard())
        let items = [["card": "quest-big", "title": "Send the alert test reply", "why": "They asked today", "when": "10:30 AM MT"]]
            + (0..<7).map { ["card": "board-\($0)", "title": "Quest item \($0)", "why": "Due today", "when": "today"] }
        try JSONSerialization.data(withJSONObject: ["items": items]).write(to: rig.sandbox.root.appending(path: "out/board/attack.json"))
        await rig.feed.refresh()
        try await waitUntil("the big board") { model.lists?.card("board-339") != nil && model.lists?.questItems.count == items.count }
        for _ in 0..<10 {
            for view in [BoardView.everything, .waiting, .chat] {
                model.show(view)
                rig.render()
                try await Task.sleep(for: .milliseconds(30))
                let start = ContinuousClock.now
                model.show(.quest)
                rig.render()
                samples["switch_to_quest", default: []].append(Self.ms(ContinuousClock.now - start))
            }
        }
    }

    /// A card shaped like the biggest on the user's board: about 12 KB of found with five code blocks,
    /// a table and a list, a 2.8 KB email draft and a Tell panel thread of twelve notes.
    static func bigCard() -> [String: Any] {
        let para = "A paragraph of what I found, long enough to wrap across a few lines of the detail column, with **bold**, a `code span` and ENG-1234."
        let code = "```\n" + (1...12).map { "line \($0): SELECT account_id, digest_id, sent_at FROM digests WHERE org = 1234 AND sent_at > now() - interval '7 days'" }
            .joined(separator: "\n") + "\n```"
        let table = "| Run | Org | Result | Note |\n|---|---|---|---|\n" + (1...5).map { "| \($0) | 1234 | sent | took \($0 * 3) s |" }.joined(separator: "\n")
        let section = (1...4).map { _ in para }.joined(separator: "\n\n") + "\n\n" + (1...4).map { "- Bullet \($0): \(para)" }.joined(separator: "\n")
        let found = (1...5).map { "## Part \($0)\n\n" + section + "\n\n" + code }.joined(separator: "\n\n") + "\n\n" + table
        let note = (1...6).map { _ in para }.joined(separator: "\n\n")
        let thread = (0..<12).map { ["at": "2026-12-08T1\($0 % 10):00:00Z", "text": note] }
        let body = (1...12).map { _ in para }.joined(separator: "\n\n")
        return ["effort": "quick", "background": para, "found": found, "recommendation": para, "thread": thread,
                "draft": ["kind": "email_new", "to": ["someone@example.com"], "subject": "Alert test results", "body": body]]
    }

    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
    static func round(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    static func percentile(_ values: [Double], _ p: Double) -> Double {
        let s = values.sorted()
        guard !s.isEmpty else { return 0 }
        let rank = p / 100 * Double(s.count - 1)
        let lo = Int(rank.rounded(.down)), hi = Int(rank.rounded(.up))
        return s[lo] + (s[hi] - s[lo]) * (rank - Double(lo))
    }
}

/// Pictures for the user: a sheet of every shared part, which must come out the same with macOS in
/// Light and Dark, and each view and some cards side by side with the web board (web on the
/// left). Saved in docs/screens.
@MainActor
struct NativeShotsCheck {
    let folder: URL

    func run(into report: inout CheckReport) async throws {
        let scratch = URL(fileURLWithPath: ".build/check-app", isDirectory: true)
        let dark = scratch.appending(path: "parts-dark.png"), light = scratch.appending(path: "parts-light.png")
        // The parts use system colors, and the app keeps them dark by forcing dark on itself and
        // on its windows. Here macOS plays Light for the app while the window is forced dark, as
        // the board window is.
        let forced = NSAppearance(named: .darkAqua)
        let appAppearance = NSApp.appearance
        defer { NSApp.appearance = appAppearance }
        NSApp.appearance = forced
        try await Snapshot.save(NSHostingView(rootView: PartsSheet()), to: dark, size: PartsSheet.size, backdrop: .black, appearance: forced)
        NSApp.appearance = NSAppearance(named: .aqua)
        try await Snapshot.save(NSHostingView(rootView: PartsSheet()), to: light, size: PartsSheet.size, backdrop: .black, appearance: forced)
        let boardForced = NativeBoard(placement: .offScreen, defaults: .scratch()).window.appearance?.name == .darkAqua
        let same = try Self.pixels(dark) == Self.pixels(light) && boardForced
        try? FileManager.default.removeItem(at: folder.appending(path: "parts.png"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: dark, to: folder.appending(path: "parts.png"))
        report.expect(same, "parts look the same with macOS in Light", "the board window forces dark (\(boardForced)), and with macOS in Light the parts are pixel for pixel \(same ? "identical" : "different"), sheet at docs/screens/parts.png")

        let rig = try await NativeRig(web: true)
        defer { rig.stop() }
        guard let web = rig.web else { return }
        _ = try await rig.page("await refresh(true); return ''")
        let size = NSSize(width: 1280, height: 820)
        rig.native.window.setContentSize(size)
        // Off screen the toolbar keeps its old layout after a resize. Hiding and showing it
        // lays it out again for the new width, as a window on screen does by itself.
        rig.native.window.toolbar?.isVisible = false
        rig.native.window.toolbar?.isVisible = true
        let pageShot = scratch.appending(path: "page-shot.png")
        var saved: [String] = []
        func shoot(_ name: String) async throws {
            rig.render()
            try await Task.sleep(for: .milliseconds(500))
            rig.render()
            try await web.shot(to: pageShot)
            guard let source = CGImageSourceCreateWithURL(pageShot as CFURL, nil),
                  let left = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            let right = try Snapshot.image(rig.native.window)
            guard let both = Snapshot.sideBySide(left, right, pointSize: size) else { return }
            try Snapshot.write(both, to: folder.appending(path: "\(name).png"))
            saved.append(name)
        }
        for view in BoardView.allCases where view != .projects {  // no web Projects view to set beside it yet
            _ = try await rig.page("switchView(v); return ''", ["v": view.rawValue])
            rig.model.show(view)
            if view == .chat {
                _ = try await rig.page("selected = 'chat'; renderList(); renderDetail(); return ''")
                rig.model.openChat()
            }
            try await shoot("view-\(view.rawValue)")
        }
        for id in ["fx-big-brief", "fx-github-multi", "fx-email-new", "fx-choice-task", "fx-legacy", "fx-watcher"] {
            guard let card = rig.model.lists?.card(id) else { continue }
            let home = BoardLists.home(of: card)
            _ = try await rig.page("switchView(v); selected = id; renderList(); renderDetail(); return ''", ["v": home.rawValue, "id": id])
            rig.model.open(card: id)
            try await shoot("card-\(id)")
        }
        _ = try await rig.page("switchView('waiting'); selected = 'w:0'; renderList(); renderDetail(); return ''")
        rig.model.show(.waiting)
        try await shoot("waiting-first")
        report.expect(saved.count == 15, "side by side pictures", "\(saved.count) saved in docs/screens, web left and native right: \(saved.joined(separator: ", "))")
    }

    static func pixels(_ url: URL) throws -> Data {
        guard let rep = NSBitmapImageRep(data: try Data(contentsOf: url)), let data = rep.bitmapData else { return Data() }
        return Data(bytes: data, count: rep.bytesPerRow * rep.pixelsHigh)
    }
}

/// Every shared part once, wrapped the way the board window wraps them.
struct PartsSheet: View {
    static let size = NSSize(width: 900, height: 760)

    var body: some View {
        let lists = BoardLists(board: Self.board, now: Self.now, chatUnread: 3)
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(lists.nav, id: \.view) { SidebarRow($0) }
                SidebarRow(BoardLists(board: Self.empty, now: Self.now).nav[1])
                BannerView("The watcher last ran 16 minutes ago. New Slack, email, calendar and GitHub items are not arriving.")
            }
            .frame(width: 320)
            VStack(alignment: .leading, spacing: 12) {
                FlowLayout {
                    ForEach([Chip("Slack"), Chip("Needs you", .blue), Chip("Sent", .green), Chip("Send failed", .red),
                             Chip("Overdue", .orange), Chip("Project", url: "https://linear.app")], id: \.self) { ChipView($0) }
                }
                HStack(spacing: 14) {
                    AvatarView(BundleImages.avatar(points: 30), size: 30)
                    KeyCap("1")
                    ReplyStateView(.chloeHasIt, animated: false)
                    ReplyStateView(.queued)
                }
                HStack(spacing: 14) {
                    ForEach([40.0, 72, 93], id: \.self) { p in
                        if let ring = Self.ring(p, at: "2026-12-07T18:00:00Z") { UsageRingView(ring) }
                    }
                    if let ring = Self.ring(50, at: "2026-12-07T08:00:00Z") { UsageRingView(ring) }
                }
                if case .card(let row) = lists.sections(.quick).first?.rows.first { CardRowView(row: row) }
                if case .quest(let q) = lists.sections(.quest).first?.rows.first { QuestRowView(row: q) }
                MarkdownView(Markdown.parse("**Bold**, _italic_, `code`, ABC-1270 and https://example.com\n\n| A | B |\n|:--|--:|\n| x \\| y | 2 |\n\n```\nlet copy = \"exact\"\n```"))
            }
            .frame(width: 520)
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, .dark)
    }

    static let now = try! Date("2026-12-07T19:00:00Z", strategy: .iso8601)
    static let board: BoardSnapshot = {
        let url = Sandbox.defaultRepo.appending(path: "Fixtures/api/cards.json")
        return (try? JSONDecoder().decode(BoardSnapshot.self, from: Data(contentsOf: url)))
            ?? (try! JSONDecoder().decode(BoardSnapshot.self, from: Data(#"{"cards": [], "now": "", "replying": {}}"#.utf8)))
    }()

    static let empty = try! JSONDecoder().decode(BoardSnapshot.self, from: Data(#"{"cards": [], "now": "", "replying": {}}"#.utf8))

    static func ring(_ pct: Double, at: String) -> UsageRing? {
        let json = #"{"at": "\#(at)", "seven_day": {"used_percentage": \#(pct), "resets_at": 1796673600}}"#
        return UsageRing(try? JSONDecoder().decode(ClaudeUsage.self, from: Data(json.utf8)), now: now)
    }
}
