import AppKit
import FleetModel
import FleetUI
import Foundation

/// The chat from Cmd+. and through a send, with a full chat of 200 messages (all the server
/// serves). Cmd+. shows the chat in the frame it is pressed, at the newest message, with the
/// cursor in its box. After Send the log stays on the newest message in every frame while
/// The user's message, the agent's dots and its reply arrive. Scrolled up, a new message leaves it put.
/// Scrolled up by a finger, a refresh and new notes never pull the log back toward the end.
/// The Tell panel keeps to its newest note the same way, on every card it shows.
@MainActor
struct ChatScrollCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        try await tellChloe(rig, into: &report)
        let model = rig.model
        let window = rig.native.window
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)

        let start = Date().addingTimeInterval(-86_400)
        for i in 0..<200 {
            try rig.sandbox.appendChat(Self.message(i, at: start.addingTimeInterval(Double(i) * 60)))
        }
        await rig.feed.refresh()
        try await waitUntil("a full chat") { model.chat.count >= 200 }

        // MARK: Cmd+. from a card

        var shown: [Double] = [], settled: [Double] = []
        var notAtBottom: [String] = [], notFocused = 0
        for run in 0..<12 {
            model.show(.focus)
            model.select(.card(run % 2 == 0 ? "fx-big-brief" : "fx-github-multi"))
            rig.render()
            guard let event = NativeKeysCheck.event(.character("."), .command, window: window) else { break }
            let pressed = ContinuousClock.now
            _ = menu.performKeyEquivalent(with: event)
            rig.render()
            let first = ContinuousClock.now
            if let log = Self.chatLog(in: window) {
                shown.append(NativeSpeedCheck.ms(first - pressed))
                if Self.gap(log) > 2 { notAtBottom.append("run \(run): first frame \(Int(Self.gap(log))) points above the end") }
            }
            // The box takes the keyboard on the next turn of the run loop.
            var focused = false
            for _ in 0..<40 where !focused {
                try await Task.sleep(for: .milliseconds(5))
                rig.render()
                focused = window.firstResponder is MessageTextView
            }
            settled.append(NativeSpeedCheck.ms(ContinuousClock.now - pressed))
            if !focused { notFocused += 1 }
            if let log = Self.chatLog(in: window), Self.gap(log) > 2 { notAtBottom.append("run \(run): settled \(Int(Self.gap(log))) points above the end") }
            else if Self.chatLog(in: window) == nil { notAtBottom.append("run \(run): no chat log on screen") }
        }
        report.expect(shown.count == 12 && NativeSpeedCheck.percentile(shown, 95) <= 100, "Cmd+. shows the chat in under 100 ms p95",
                      "\(shown.count) of 12 showed the chat in the frame of the key press, median \(NativeSpeedCheck.round(NativeSpeedCheck.percentile(shown, 50))), p95 \(NativeSpeedCheck.round(NativeSpeedCheck.percentile(shown, 95))) ms; with the box focused, median \(NativeSpeedCheck.round(NativeSpeedCheck.percentile(settled, 50))) ms")
        report.expect(notAtBottom.isEmpty, "the chat opens at the newest message", notAtBottom.isEmpty ? "12 of 12 at the end of the log, in the first frame and once settled" : notAtBottom.joined(separator: "; "))
        report.expect(notFocused == 0, "the chat box has the keyboard after Cmd+.", "\(12 - notFocused) of 12 focused")

        // MARK: Send, dots and reply

        var gaps: [CGFloat] = []
        // From Send to the agent's reply, whether the dots showed in each frame.
        var dotsFrames: [Bool] = [], counting = false
        func look() {
            rig.render()
            if let log = Self.chatLog(in: window) { gaps.append(Self.gap(log)) }
            if counting {
                dotsFrames.append(model.actions.replyState(model.chat.map(Message.init), for: .chat,
                                                           board: Conversation.chloeTyping(model.chat) ? .chloeHasIt : nil) != nil)
            }
        }
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); look() }
        gaps.removeAll()
        model.actions.setText("Is the chat steady after Send?", for: .chat)
        look()
        var finished = false
        Task { await model.sendComposer(); finished = true }
        try await waitUntil("the send under way") { model.actions.composer(.chat).sending || finished }
        counting = true
        while !finished { look(); try await Task.sleep(for: .milliseconds(2)) }
        // The send is back. The board's copy comes with the next fetch, a moment later as in the app.
        for _ in 0..<10 { look(); try await Task.sleep(for: .milliseconds(5)) }
        await rig.feed.refresh()
        try await waitUntil("The user's message") { model.chat.last?.text == "Is the chat steady after Send?" }
        let dots = Conversation.chloeTyping(model.chat)
        for _ in 0..<20 { look(); try await Task.sleep(for: .milliseconds(5)) }
        try rig.sandbox.appendChat(["id": "c-steady", "at": Date().formatted(.iso8601), "from": "chloe",
                                    "text": "Steady.\n\n```\nline one\nline two\nline three\n```\n\nA longer paragraph after the code, so the reply is taller than the dots it replaces."])
        await rig.feed.refresh()
        while model.chat.last?.text.hasPrefix("Steady.") != true { look(); try await Task.sleep(for: .milliseconds(2)) }
        counting = false
        let gapsInDots = dotsFrames.enumerated().filter { !$0.element }.map(\.offset)
        report.expect(!dotsFrames.isEmpty && gapsInDots.isEmpty, "\(AgentName.current)'s dots stay from Send to the reply",
                      gapsInDots.isEmpty ? "\(dotsFrames.count) frames, dots in every one" : "no dots in \(gapsInDots.count) of \(dotsFrames.count) frames (\(gapsInDots.prefix(10)))")
        for _ in 0..<30 { look(); try await Task.sleep(for: .milliseconds(5)) }
        let away = gaps.enumerated().filter { $0.element > 2 }
        report.expect(dots && !gaps.isEmpty && away.isEmpty, "the chat stays at the newest message through a send",
                      away.isEmpty ? "\(gaps.count) frames through the user's message, \(AgentName.midSentence)'s dots and the reply, every one at the end of the log"
                                   : "\(away.count) of \(gaps.count) frames left the end, by up to \(Int(away.map(\.element).max() ?? 0)) points (frames \(away.prefix(8).map(\.offset)))")

        // MARK: Scrolled up stays put

        if let log = Self.chatLog(in: window) {
            log.contentView.scroll(to: NSPoint(x: 0, y: 400))
            log.reflectScrolledClipView(log.contentView)
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        }
        let before = Self.chatLog(in: window)?.contentView.bounds.origin.y ?? -1
        let oldestBefore = model.chat.first?.id ?? ""
        try rig.sandbox.appendChat(["id": "c-later", "at": Date().formatted(.iso8601), "from": "chloe", "text": "A later note."])
        await rig.feed.refresh()
        try await waitUntil("the later note") { model.chat.last?.text == "A later note." }
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        let after = Self.chatLog(in: window)?.contentView.bounds.origin.y ?? -2
        // The server serves the last 200, so the app keeps the older messages: none drops off above the user.
        let oldest = model.chat.first?.id ?? ""
        report.expect(abs(after - before) < 2 && oldest == oldestBefore && model.chat.count > 200, "scrolled up, a new message leaves the log where it was",
                      "at \(Int(before)) before and \(Int(after)) after, \(model.chat.count) messages from \(oldest)")

        try await fingerScrollUp(rig, "the chat", log: { Self.chatLog(in: window) }, into: &report) {
            model.openChat()
        } during: { n in
            try rig.sandbox.appendChat(["id": "c-during-\(n)", "at": Date().formatted(.iso8601), "from": "chloe", "text": "A note while the user scrolls, \(n)."])
        }
        try await fingerScrollUp(rig, "Tell \(AgentName.midSentence)", log: { Self.tellChloeLog(in: window) }, into: &report) {
            model.show(.focus)
            model.select(.card("pin-b"))
            model.showInspector = true
        } during: { n in
            _ = try rig.sandbox.dropCard(id: "pin-b", title: "Long Tell \(AgentName.midSentence) thread pin-b",
                                         extra: ["thread": (0..<(30 + n)).map { ["at": Date().addingTimeInterval(Double($0 - 40) * 60).formatted(.iso8601), "text": Self.message($0 * 2 + 1, at: Date())["text"]!] }])
        }
    }

    /// The user scrolls up from the end of a log with a finger on the trackpad, a few points a step as a
    /// finger does, while the board refreshes and new notes arrive. Every frame must stay where
    /// their scroll put it: the log never pulls them back toward the end.
    private func fingerScrollUp(_ rig: NativeRig, _ name: String, log: () -> NSScrollView?, into report: inout CheckReport,
                            open: () -> Void, during: (Int) throws -> Void) async throws {
        open()
        for _ in 0..<15 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        guard let scroll = log(), let doc = scroll.documentView else { report.fail("scrolling up \(name) holds", "no log on screen"); return }
        // Start at the end, as the user does when they read the newest note.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, doc.frame.height - scroll.contentView.bounds.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        var pulled: [String] = []
        // Where the visible part starts, from the top of the log. The user's scroll moves it up 6
        // points a step. Rows the lazy log measures below the screen change the distance to the
        // end, never this, so only this moving down is the log pulling them back.
        var lastTop = Self.fromTop(scroll)
        let startTop = lastTop
        for step in 0..<60 {
            Self.liveScroll(log() ?? scroll, by: 6, step: step, of: 60)
            if step % 15 == 7 {
                try during(step / 15)
                await rig.feed.refresh()
            }
            rig.render()
            try await Task.sleep(for: .milliseconds(8))
            rig.render()
            let top = Self.fromTop(log() ?? scroll)
            if top > lastTop + 1 { pulled.append("step \(step): pulled down \(Int(top - lastTop)) points") }
            lastTop = top
        }
        for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
        let settled = Self.fromTop(log() ?? scroll)
        if settled > lastTop + 1 { pulled.append("after the scroll: pulled down \(Int(settled - lastTop)) points") }
        let moved = startTop - settled
        report.expect(pulled.isEmpty && moved > 300, "scrolling up \(name) holds through a refresh and new notes",
                      pulled.isEmpty ? "60 finger steps up through two refreshes with new notes, moved up \(Int(moved)) points and stayed" : pulled.prefix(8).joined(separator: "; "))
    }

    /// How far the visible part starts below the top of the content.
    static func fromTop(_ scroll: NSScrollView) -> CGFloat {
        guard let doc = scroll.documentView else { return 0 }
        let visible = scroll.contentView.bounds
        return doc.isFlipped ? visible.minY : doc.frame.height - visible.maxY
    }

    /// One step of a finger scroll, as AppKit runs it: the live scroll starts, the visible part
    /// moves `points` toward the top on each step with a live scroll notice, and the last step
    /// ends it. A synthesized scroll event reaches no window off screen, so this plays its effect.
    static func liveScroll(_ scroll: NSScrollView, by points: CGFloat, step: Int, of steps: Int) {
        let center = NotificationCenter.default
        if step == 0 { center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll) }
        let clip = scroll.contentView
        let flipped = scroll.documentView?.isFlipped ?? true
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: clip.bounds.origin.y + (flipped ? -points : points)))
        scroll.reflectScrolledClipView(clip)
        center.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        if step == steps - 1 { center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll) }
    }

    /// The Tell panel on two cards with long threads: it opens at the newest note, a switch to the
    /// other card lands at the end of that card's notes even when the first was scrolled up, and
    /// it stays at the end in every frame while the user's note, the dots and the agent's reply arrive.
    private func tellChloe(_ rig: NativeRig, into report: inout CheckReport) async throws {
        let model = rig.model, window = rig.native.window
        let start = Date().addingTimeInterval(-86_400)
        func thread(_ n: Int) -> [[String: Any]] {
            (0..<n).map { ["at": start.addingTimeInterval(Double($0) * 60).formatted(.iso8601), "text": Self.message($0 * 2 + 1, at: start)["text"]!] }
        }
        for id in ["pin-a", "pin-b"] {
            _ = try rig.sandbox.dropCard(id: id, title: "Long Tell \(AgentName.midSentence) thread \(id)", extra: ["thread": thread(30)])
        }
        await rig.feed.refresh()
        try await waitUntil("the two cards") { model.lists?.card("pin-a") != nil && model.lists?.card("pin-b") != nil }
        model.show(.focus)
        model.select(.card("pin-a"))
        model.showInspector = true
        var gaps: [String] = []
        func settle(_ what: String) async throws {
            for _ in 0..<15 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
            guard let log = Self.tellChloeLog(in: window) else { gaps.append("\(what): no Tell \(AgentName.midSentence) log"); return }
            if Self.gap(log) > 2 { gaps.append("\(what): \(Int(Self.gap(log))) points above the end") }
        }
        try await settle("opened on pin-a")
        var scrolledUp: CGFloat = 0
        if let log = Self.tellChloeLog(in: window) {
            log.contentView.scroll(to: .zero)
            log.reflectScrolledClipView(log.contentView)
            for _ in 0..<5 { try await Task.sleep(for: .milliseconds(20)); rig.render() }
            scrolledUp = Self.gap(log)
        }
        if scrolledUp < 200 { gaps.append("scrolling pin-a to the top left it \(Int(scrolledUp)) points above the end, so the switch proves nothing") }
        model.select(.card("pin-b"))
        try await settle("switched to pin-b after scrolling pin-a up")
        model.select(.card("pin-a"))
        try await settle("back on pin-a")
        report.expect(gaps.isEmpty, "Tell \(AgentName.midSentence) opens at the newest note, also after a card switch",
                      gaps.isEmpty ? "at the end on opening, after switching from a card scrolled to the top, and on switching back" : gaps.joined(separator: "; "))

        var frames: [CGFloat] = []
        func look() {
            rig.render()
            if let log = Self.tellChloeLog(in: window) { frames.append(Self.gap(log)) }
        }
        model.actions.setText("Is Tell \(AgentName.midSentence) steady after a note?", for: .card("pin-a"))
        var finished = false
        Task { await model.actions.sendMessage(.card("pin-a"), toCard: "pin-a"); finished = true }
        while !finished { look(); try await Task.sleep(for: .milliseconds(2)) }
        await rig.feed.refresh()
        try await waitUntil("The user's note") { model.lists?.card("pin-a")?.log?.contains { $0.what.hasPrefix("User: Is Tell \(AgentName.midSentence)") } == true }
        let noteEnd = frames.count
        for _ in 0..<20 { look(); try await Task.sleep(for: .milliseconds(5)) }
        let reply = "Steady.\n\n```\nline one\nline two\nline three\n```\n\nA longer paragraph after the code, so the reply is taller than the dots it replaces."
        _ = try rig.sandbox.dropCard(id: "pin-a", title: "Long Tell \(AgentName.midSentence) thread pin-a",
                                     extra: ["thread": thread(30) + [["at": Date().formatted(.iso8601), "text": reply]]])
        await rig.feed.refresh()
        while model.lists?.card("pin-a")?.thread?.last?.text.hasPrefix("Steady.") != true { look(); try await Task.sleep(for: .milliseconds(2)) }
        let replyAt = frames.count
        for _ in 0..<30 { look(); try await Task.sleep(for: .milliseconds(5)) }
        let away = frames.enumerated().filter { $0.element > 2 }
        report.expect(!frames.isEmpty && away.isEmpty, "Tell \(AgentName.midSentence) stays at the newest note through a note and a reply",
                      away.isEmpty ? "\(frames.count) frames through the user's note, the dots and \(AgentName.midSentence)'s reply, every one at the end of the log"
                                   : "\(away.count) of \(frames.count) frames left the end, by up to \(Int(away.map(\.element).max() ?? 0)) points (frames \(away.map(\.offset)); the note ended at \(noteEnd), the reply landed at \(replyAt))")
    }

    /// The Tell panel log: of the scroll views on screen that are not text boxes and do not sit
    /// inside another (code blocks do), the rightmost.
    static func tellChloeLog(in window: NSWindow) -> NSScrollView? {
        func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        let logs = window.contentView.map(all)?
            .filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor && $0.window != nil } ?? []
        return logs.filter { log in !logs.contains { $0 !== log && log.isDescendant(of: $0) } }
            .max { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// The chat's message log: the scroll view on screen that is not a text box, with the tallest content.
    static func chatLog(in window: NSWindow) -> NSScrollView? {
        func all(_ v: NSView) -> [NSScrollView] { ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
        return window.contentView.map(all)?
            .filter { !($0.documentView is NSTextView) && !$0.isHiddenOrHasHiddenAncestor && $0.window != nil }
            .max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// How far the visible part of a scroll view ends above the end of its content.
    static func gap(_ scroll: NSScrollView) -> CGFloat {
        guard let doc = scroll.documentView else { return .infinity }
        let visible = scroll.contentView.bounds
        let insets = scroll.contentView.contentInsets
        return doc.isFlipped ? doc.frame.height + insets.bottom - visible.maxY : visible.minY + insets.bottom
    }

    /// A chat message like the real ones: the agent's in Markdown with lists, code and card ids, the user's plain.
    static func message(_ i: Int, at date: Date) -> [String: Any] {
        let chloe = i % 2 == 1
        let text = chloe ? [
            "Done. The card **fx-big-brief** has the new numbers, and ABC-12\(i % 10) moved to In Review.",
            "Three things changed:\n\n- the digest card\n- the Quest log order\n- a waiting item for Robin\n\nNothing else needs you.",
            "The run failed with this:\n\n```\nTraceback (most recent call last):\n  File \"run.py\", line \(i), in <module>\n    main()\nValueError: bad row \(i)\n```\n\nI fixed the row and reran it.",
            "| Step | Result |\n|---|---|\n| build | passed |\n| tests | passed |\n| push | waiting on you |",
        ][i / 2 % 4] : "Message \(i) from the user, asking about the next step and whether it is done."
        return ["id": "c-\(i)", "at": date.formatted(.iso8601), "from": chloe ? "chloe" : "user", "text": text]
    }
}
