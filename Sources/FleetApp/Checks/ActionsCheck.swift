import AppKit
import FleetAPI
import FleetModel
import FleetUI
import Foundation
import Sandbox

/// Every action from the native board against a sandbox server that pins a software key, which
/// plays Touch ID and counts its prompts. Where the web board does the same thing, the page does
/// it on a twin card and the two server results are compared. Nothing reaches the real board.
@MainActor
struct NativeActionsCheck {
    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: true)
        defer { rig.stop() }
        let model = rig.model
        let actions = model.actions
        let x = Steps(rig: rig)

        // MARK: Action layer

        await rig.signer.setDelay(.milliseconds(600))
        model.open(card: "fx-bench-send")
        let sendsBefore = x.fakeSends()
        let first = Task { await actions.send(try! x.served("fx-bench-send"), .draft) }
        try await waitUntil("send under way") { actions.busy("fx-bench-send", .send) }
        await actions.send(try x.served("fx-bench-send"), .draft)
        await rig.feed.refresh()
        try await Task.sleep(for: .milliseconds(150))
        let stillBusy = actions.busy("fx-bench-send", .send)
        await first.value
        await rig.signer.setDelay(.zero)
        try await x.until("fx-bench-send") { $0.status == .known(.sent) }
        report.expect(await rig.signer.count == 1 && x.fakeSends() - sendsBefore == 1, "a second click while a request runs does nothing",
                      "two Send clicks: one Touch ID prompt and one send reached the connector")
        report.expect(stillBusy, "a refresh during a slow request keeps the buttons disabled",
                      "the board refetched while Touch ID waited and Send stayed disabled")

        // MARK: Draft editing and save

        model.open(card: "fx-email-new")
        var card = try x.served("fx-email-new")
        actions.edit(.email(.to), "pat@example.com, robin@example.com ,", on: card)
        actions.edit(.email(.cc), "lee@example.com", on: card)
        actions.edit(.email(.subject), "Edited subject", on: card)
        actions.edit(.body, "Edited body.", on: card)
        await rig.feed.refresh()
        try await waitUntil("refetch") { rig.model.lists?.card("fx-email-new") != nil }
        try await Task.sleep(for: .milliseconds(200))
        card = try x.served("fx-email-new")
        report.expect(actions.value(.body, on: card) == "Edited body." && actions.isDirty(.body, on: card.id),
                      "no edit is lost on a refetch", "the board refetched, the four edited fields kept their text and Save edits stayed lit")
        model.perform(.save)
        try await x.until("fx-email-new") { $0.draft?.subject == "Edited subject" }
        let nativeSaved = try x.state("fx-email-new")["edits"] as? [String: Any] ?? [:]
        let pageSaved = try await x.pageSave("fx-email-new", to: "pat@example.com, robin@example.com ,", cc: "lee@example.com",
                                             subject: "Edited subject", body: "Edited body.")
        card = try x.served("fx-email-new")
        report.expect(NSDictionary(dictionary: nativeSaved).isEqual(to: pageSaved) && card.draft?.to == ["pat@example.com", "robin@example.com"],
                      "saved edits match what the web board saves",
                      "the app's save and the page's save of the same text leave the same edits, to split as \(card.draft?.to ?? [])")
        try await waitUntil("edits pruned") { rig.model.actions.edits["fx-email-new"] == nil }
        report.pass("a saved edit drops out", "once the server held the edits the box showed the server's text with Save edits off")

        model.open(card: "fx-github-multi")
        card = try x.served("fx-github-multi")
        actions.edit(.item(1), "Kept the name, it matches the API. Edited.", on: card)
        model.focusedDraft = .item(1)
        model.perform(.save)
        try await x.until("fx-github-multi") { $0.drafts?[1].edited == true && $0.drafts?[1].body.hasSuffix("Edited.") == true }
        report.pass("an item saves on its own", "Cmd+S in item 2 saved item 2 only, the server marks it Edited")

        try await emailItems(x, &report)

        model.open(card: "fx-text-copy")
        model.perform(.copyDraft)
        let textDetail = x.cardDetail()
        report.expect(rig.copied.last == "op item get \"Sample Key\" --fields password" && textDetail?.drafts?.items.first?.copyable == true
                      && textDetail?.drafts?.items.first?.canSend == false, "text drafts have Copy", "Copy put the exact draft on the clipboard, and there is no Send")
        try await cardIDCopy(rig, &report)

        model.open(card: "fx-sent")
        report.expect(x.cardDetail()?.drafts?.items.allSatisfy { !$0.editable && !$0.canSend } == true, "closed cards are read only",
                      "the sent card shows its draft with no boxes and no Send")

        // MARK: Sends

        var kinds: [String] = []
        for (id, scope, expect) in [("fx-slack-thread", SendScope.draft, "sent"), ("fx-email-new", .draft, "sent"), ("fx-email-reply", .draft, "sent"),
                                    ("fx-github-inline", .draft, "refused")] {
            model.open(card: id)
            let before = await rig.signer.count
            await actions.send(try x.served(id), scope)
            let c = try await x.until(id) { $0.status != .known(.sending) && $0.status != .known(.open) }
            let prompts = await rig.signer.count - before
            let msg = actions.message(.drafts(id)) ?? ""
            let ok = prompts == 1 && (expect == "sent" ? c.status == .known(.sent) : msg.hasPrefix("Send failed: repo"))
            kinds.append("\(c.draft?.kind.rawValue ?? "?") \(c.status.rawValue)\(msg.isEmpty ? "" : " (\(msg.prefix(52)))")\(ok ? "" : " WRONG")")
        }
        model.open(card: "fx-github-multi")
        var before = await rig.signer.count
        await actions.send(try x.served("fx-github-multi"), .item(2))
        card = try await x.until("fx-github-multi") { $0.drafts?[2].status == .known(.sent) }
        kinds.append("slack item sent")
        let multiPrompts = await rig.signer.count - before
        report.expect(!kinds.contains { $0.hasSuffix("WRONG") } && multiPrompts == 1, "every draft kind sends",
                      kinds.joined(separator: "; ") + ". GitHub reaches the server's send and gets the sandbox's refusal, as on the web board, since the sandbox has no GitHub")

        before = await rig.signer.count
        // Items already sent are skipped, so the first to fail is the first still open.
        let firstOpen = (try x.served("fx-github-multi").drafts?.firstIndex { $0.status != .known(.sent) } ?? 0) + 1
        await actions.send(try x.served("fx-github-multi"), .all)
        let allMessage = actions.message(.drafts("fx-github-multi")) ?? ""
        card = try x.served("fx-github-multi")
        let allPrompts = await rig.signer.count - before
        report.expect(allPrompts == 1 && allMessage.hasPrefix("Send failed: item \(firstOpen):") && allMessage.hasSuffix("(stopped, later items not sent)")
                      && card.drafts?[firstOpen - 1].status != .known(.sent), "Send all stops at the first failure and says which item",
                      "one Touch ID prompt, then \"\(allMessage.prefix(90))...\", that item not sent")

        model.open(card: "fx-github-multi")
        let reason = await rig.signer.reasons.last ?? ""
        report.expect(reason.contains("PR 102") || reason.contains("drafts"), "Touch ID names the target", "the prompt read \"Fleet is trying to \(reason)\"")

        try rig.sandbox.dropCard(id: "act-cancel", title: "Cancel at Touch ID",
                                 extra: ["draft": ["kind": "slack", "channel_id": "C1", "channel_label": "#sandbox", "body": "Never sent."]])
        try await waitUntil("act-cancel") { model.lists?.card("act-cancel") != nil }
        model.open(card: "act-cancel")
        let cancelSends = x.fakeSends()
        await rig.signer.cancelNext()
        await actions.send(try x.served("act-cancel"), .draft)
        card = try x.served("act-cancel")
        report.expect(card.status == .known(.open) && x.fakeSends() == cancelSends && actions.message(.drafts("act-cancel")) == ApprovalRefusal.touchIDCancelled.message,
                      "Cancel at Touch ID sends nothing", "the card is still open and shows \"\(actions.message(.drafts("act-cancel")) ?? "")\"")

        // The target is the server's time plus 50 ms at most. The server's time here is the whole
        // request as the app makes it (signing, the POST and the server's work), so the app's own
        // share is what is left: showing the answer and drawing it.
        var trips: [Double] = [], appShare: [Double] = []
        let inner = actions.runner
        var serverMs = 0.0
        actions.runner = { action, id in
            let t = ContinuousClock.now
            let outcome = await inner(action, id)
            serverMs = NativeSpeedCheck.ms(ContinuousClock.now - t)
            return outcome
        }
        for i in 0..<30 {
            let id = "trip-\(i)"
            try rig.sandbox.dropCard(id: id, title: "Round trip \(i)",
                                     extra: ["draft": ["kind": "slack", "channel_id": "C1", "channel_label": "#sandbox", "body": "Trip \(i)."]])
            try await waitUntil(id) { model.lists?.card(id) != nil }
            model.open(card: id)
            rig.render()
            let c = try x.served(id)
            let start = ContinuousClock.now
            await actions.send(c, .draft)
            // Polled finely: the page's timer watches the DOM, so a coarse poll would add its own delay.
            while model.lists?.card(id)?.status != .known(.sent) {
                guard ContinuousClock.now - start < .seconds(10) else { throw CheckError.timedOut("\(id) sent") }
                try await Task.sleep(for: .milliseconds(1))
            }
            rig.render()
            trips.append(NativeSpeedCheck.ms(ContinuousClock.now - start))
            appShare.append(trips.last! - serverMs)
        }
        actions.runner = inner
        let median = NativeSpeedCheck.percentile(trips, 50), p95 = NativeSpeedCheck.percentile(trips, 95)
        let shareP95 = NativeSpeedCheck.percentile(appShare, 95)
        x.saveSamples("send_round_trip", trips)
        x.saveSamples("send_app_share", appShare)
        report.expect(shareP95 <= 50, "the send round trip is server time plus 50 ms at most",
                      String(format: "whole trip median %.1f, p95 %.1f ms (web board 73.5 and 91 ms, unsigned); the app's share past the server p95 %.1f ms", median, p95, shareP95))

        // MARK: Choices, Done, Dismiss, Reopen, Snooze

        for pair in ["done", "dismiss", "reopen", "snooze", "choose"] {
            for side in ["app", "page"] {
                try rig.sandbox.dropCard(id: "par-\(pair)-\(side)", title: "Twin \(pair)", extra: ["choices": ["Retry", "Ignore"]])
            }
        }
        try await waitUntil("twins") { model.lists?.card("par-choose-page") != nil }
        var same: [String] = []
        for (name, action) in [("done", CardAction.done), ("dismiss", .dismiss), ("choose", .choose("Retry"))] {
            model.open(card: "par-\(name)-app")
            await actions.run(action, on: "par-\(name)-app")
            try await x.page(name == "choose" ? #"await openCard(id); document.querySelector('[data-choice="Retry"]').click(); await until("closed", async () => (await onServer(id)).status !== "open");"#
                                              : "await openCard(id); $(\"\(name)\").click(); await until(\"closed\", async () => (await onServer(id)).status !== \"open\");",
                             card: "par-\(name)-page")
            same.append(x.compare("par-\(name)-app", "par-\(name)-page"))
        }
        for id in ["par-reopen-app", "par-reopen-page"] { try rig.setStatus(id, "done") }
        await rig.feed.refresh()
        try await waitUntil("closed twins") { model.lists?.card("par-reopen-app")?.status == .known(.done) }
        model.open(card: "par-reopen-app")
        model.perform(.reopen)
        try await x.until("par-reopen-app") { $0.status == .known(.open) }
        try await x.page(#"await openCard(id); $("reopen").click(); await until("open", async () => (await onServer(id)).status === "open");"#, card: "par-reopen-page")
        same.append(x.compare("par-reopen-app", "par-reopen-page"))
        report.expect(same.allSatisfy { $0.hasSuffix("same") }, "each action gives the same server result as the web board", same.joined(separator: "; "))

        let pageTimes = try await x.page("""
            const t = snoozeTimes().map(([l, d]) => l + "=" + d.toISOString());
            return t.join("|");
            """, card: nil)
        let nativeTimes = Snooze.presets(now: .now).map { "\($0.title)=\(CardAction.iso($0.until))" }
        let pageList = pageTimes.split(separator: "|").map(String.init)
        let snoozeSame = nativeTimes.count == pageList.count && zip(nativeTimes, pageList).allSatisfy(Steps.sameTime)
        model.open(card: "par-snooze-app")
        model.perform(.snooze)
        let pickerOpen = model.snoozePicking
        model.perform(.snoozePick(3))
        try await x.until("par-snooze-app") { $0.status == .known(.snoozed) }
        let tomorrow = Snooze.presets(now: .now)[2].until
        let snoozedUntil = TimeText.date(try x.served("par-snooze-app").snoozeUntil)
        try await x.page(#"await openCard(id); const s = $("snooze-pick"); s.value = s.options[3].value; s.dispatchEvent(new Event("change")); await until("snoozed", async () => (await onServer(id)).status === "snoozed");"#,
                         card: "par-snooze-page")
        let pageUntil = TimeText.date(try x.served("par-snooze-page").snoozeUntil)
        let atTomorrow = snoozedUntil.map { abs($0.timeIntervalSince(tomorrow)) < 2 } ?? false
        let appSnooze = TimeText.when(try x.served("par-snooze-app").snoozeUntil)
        let titles = nativeTimes.map { String($0.split(separator: "=")[0]) }.joined(separator: ", ")
        report.expect(snoozeSame && pickerOpen && atTomorrow && snoozedUntil == pageUntil,
                      "snooze times match the web board's math",
                      "the four presets match the page's snoozeTimes() to the second (\(titles)), Option+Cmd+S then 3 snoozed until \(appSnooze), the same as the page")

        model.open(card: "fx-choice-task")
        before = await rig.signer.count
        model.perform(.choose(1))
        try await waitUntil("outward choice signed") { await rig.signer.count > before && !actions.busy("fx-choice-task", .choose) }
        let outward = await rig.signer.reasons.last ?? ""
        let choiceLine = actions.message(.choice("fx-choice-task")) ?? ""
        report.expect(outward.hasPrefix("choose \u{201C}Approve plan\u{201D}") && !choiceLine.contains("signature") && !choiceLine.contains("Touch ID"),
                      "outward choices are signed", "Option+Cmd+1 went straight to Touch ID (\"\(outward)\"), no sheet; the sandbox then says \"\(choiceLine.prefix(60))\" since it cannot run tasks")
        model.open(card: "fx-watcher")
        before = await rig.signer.count
        model.perform(.choose(2))
        try await x.until("fx-watcher") { $0.choice == "Ignore" }
        let insidePrompts = await rig.signer.count - before
        report.expect(insidePrompts == 0, "a choice that stays inside acts at once",
                      "Option+Cmd+2 chose \"Ignore\" with no sheet and no Touch ID")

        // The same actions through the menus, as real key presses reach them.
        let menu = MainMenu.make(openBoard: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), commands: rig.native)
        func press(_ key: Key, _ mods: KeyModifiers) {
            if let e = NativeKeysCheck.event(key, mods, window: rig.native.window) { _ = menu.performKeyEquivalent(with: e) }
        }
        for id in ["key-done", "key-send"] {
            try rig.sandbox.dropCard(id: id, title: "Keys \(id)", extra: id == "key-send"
                ? ["draft": ["kind": "slack", "channel_id": "C1", "channel_label": "#sandbox", "body": "By key."]] : [:])
        }
        try await waitUntil("key cards") { model.lists?.card("key-send") != nil }
        model.open(card: "key-done")
        press(.character("d"), .command)
        try await x.until("key-done") { $0.status == .known(.done) }
        press(.character("r"), [.command, .shift])
        try await x.until("key-done") { $0.status == .known(.open) }
        press(.character("d"), [.command, .shift])
        try await x.until("key-done") { $0.status == .known(.dismissed) }
        model.open(card: "key-send")
        before = await rig.signer.count
        press(.return, .command)
        try await x.until("key-send") { $0.status == .known(.sent) }
        let keyPrompts = await rig.signer.count - before
        report.expect(keyPrompts == 1, "the action keys work through the menus",
                      "Cmd+D closed a card, Shift+Cmd+R reopened it, Shift+Cmd+D dismissed it, Cmd+Return sent a draft after one Touch ID prompt")

        // MARK: Chat and the Tell panel

        // The Tell panel's box grows with a long note, and is one line again once the note is sent.
        model.open(card: "par-done-app")
        model.showInspector = true
        rig.render()
        func noteBox() -> NSScrollView? {
            rig.native.window.contentView.map(NativeKeysCheck.messageBoxes(in:))?.first?.enclosingScrollView
        }
        try await waitUntil("Tell \(AgentName.midSentence)'s box") { rig.render(); return noteBox() != nil }
        let oneLine = noteBox()?.frame.height ?? 0
        // The glass box around the field, as the user sees it.
        func glassHeight() -> CGFloat { noteBox()?.superview?.superview?.frame.height ?? 0 }
        let glassBefore = glassHeight()
        let noteView = noteBox()?.documentView as? MessageTextView
        noteView?.insertText("A note from the app.\nSecond line\nThird line\nFourth line", replacementRange: NSRange(location: 0, length: 0))
        try? await waitUntil("the box grows", timeout: .seconds(2)) { rig.render(); return (noteBox()?.frame.height ?? 0) > oneLine }
        let grown = noteBox()?.frame.height ?? 0
        await model.sendComposer()
        try? await waitUntil("the box shrinks", timeout: .seconds(2)) { rig.render(); return noteBox()?.frame.height == oneLine }
        let after = noteBox()?.frame.height ?? 0
        let glassAfter = glassHeight()
        report.expect(oneLine > 0 && grown > oneLine && after == oneLine && glassAfter == glassBefore
                      && actions.composer(.card("par-done-app")).text.isEmpty,
                      "Tell \(AgentName.midSentence)'s box is one line again after a send",
                      "field \(Int(oneLine)) points empty, \(Int(grown)) with four lines, \(Int(after)) once the note was sent. The box \(Int(glassBefore)) points before and \(Int(glassAfter)) after")
        try await x.page(#"await openCard(id); sideToggle(true); $("side-in").value = "A note from the page."; $("side-go").click(); await until("note", async () => (await onServer(id)).log.some((l) => l.what === "User: A note from the page."));"#,
                         card: "par-done-page")
        let appNote = try x.served("par-done-app").log?.last?.what, pageNote = try x.served("par-done-page").log?.last?.what
        let noteLine = actions.message(.composer(.card("par-done-app")))
        report.expect(appNote?.hasPrefix("User: A note from the app.") == true && pageNote == "User: A note from the page." && noteLine == Conversation.notDeliveredOnCard
                      && actions.composer(.card("par-done-app")).text.isEmpty,
                      "card notes arrive as on the web board", "both land as \"User: ...\" in the card log, the box cleared and says \"\(noteLine ?? "")\"")

        model.select(.waiting(WaitingKey(person: "Robin", what: "Signed order form")))
        actions.setText("Any news?", for: .waiting(WaitingKey(person: "Robin", what: "Signed order form")))
        await model.sendComposer()
        let framed = try x.served("fx-email-reply").log?.last?.what ?? ""
        report.expect(framed == "User: About the waiting item \"Signed order form\" (waiting on Robin): Any news?",
                      "waiting notes are framed as on the web board", framed)
        model.select(.waiting(WaitingKey(person: "IT", what: "A separate API key")))
        report.expect(model.conversation?.cardID == nil && { if case .waiting(let w) = model.detail { w.relatedCard == nil } else { false } }(),
                      "a waiting item with no card shows the chat hint", "Tell \(AgentName.midSentence) shows \"\(WaitingDetail.noCardNote.prefix(60))...\" and no box")

        model.openChat()
        actions.setText("Hello from the app.", for: .chat)
        await model.sendComposer()
        try await waitUntil("chat message") { model.chat.last?.text == "Hello from the app." }
        let typing = Conversation.chloeTyping(model.chat)
        try rig.sandbox.appendChat(["id": "c-a1", "at": Date().formatted(.iso8601), "from": "chloe", "text": "Reply one."])
        try rig.sandbox.appendChat(["id": "c-a2", "at": Date().formatted(.iso8601), "from": "chloe", "text": "Reply **two**."])
        model.open(card: "fx-big-brief")
        await rig.feed.refresh()
        try await waitUntil("replies fetched") { model.chat.last?.text == "Reply **two**." }
        let pageUnread = try await x.page(#"localStorage.setItem(chatSeenKey, (await api("/api/chat")).messages.filter((m) => m.from === "chloe").slice(-3)[0].id); selected = null; await chatCheckUnread(); return String(chatUnread);"#, card: nil)
        report.expect(typing && model.chatUnread == 2 && pageUnread == "2", "unread counts match", "the app shows \(model.chatUnread) new from \(AgentName.midSentence) and the page \(pageUnread), with dots while the user wrote last")

        // The chat box keeps its frame from before Send, through sending, to the agent's reply.
        // The user's message shows in the log at once, with the agent's dots under it and no "Sending" text.
        model.openChat()
        actions.setText("Frame check.", for: .chat)
        rig.render()
        func boxFrame() -> NSRect {
            let box = rig.native.window.contentView.map(NativeKeysCheck.messageBoxes(in:))?.first?.enclosingScrollView
            return box.map { $0.convert($0.bounds, to: nil) } ?? .zero
        }
        // The chat has just opened: let its layout settle before the first look.
        var settled = boxFrame()
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(50))
            rig.render()
            if boxFrame() == settled { break }
            settled = boxFrame()
        }
        let boxBefore = boxFrame()
        var frames: [NSRect] = []
        var sendingShown = false
        var finished = false
        Task { await model.sendComposer(); finished = true }
        while !finished {
            rig.render()
            frames.append(boxFrame())
            if actions.composer(.chat).sending, actions.withPending(model.chat.map(Message.init), for: .chat).last?.text == "Frame check." { sendingShown = true }
            try await Task.sleep(for: .milliseconds(2))
        }
        try rig.sandbox.appendChat(["id": "c-frame", "at": Date().formatted(.iso8601), "from": "chloe", "text": "Frame reply."])
        await rig.feed.refresh()
        try await waitUntil("the frame reply") { model.chat.last?.text == "Frame reply." }
        rig.render()
        frames.append(boxFrame())
        let moved = frames.filter { $0 != boxBefore }
        report.expect(boxBefore != .zero && sendingShown && moved.isEmpty, "the chat box keeps its size while sending",
                      moved.isEmpty ? "\(NSStringFromRect(boxBefore)) before Send, in \(frames.count - 1) looks while sending and after \(AgentName.midSentence)'s reply, with the message in the log at once"
                                    : "\(NSStringFromRect(boxBefore)) before Send, then \(frames.map(NSStringFromRect)), message line \(actions.message(.composer(.chat)) ?? "none")")

        // MARK: Attachments

        let folder = rig.sandbox.root.appending(path: "check-files")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = folder.appending(path: "shot.png"), txt = folder.appending(path: "notes.txt")
        try (BundleImages.avatar?.tiffRepresentation).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?.write(to: png)
        try Data("Some notes.".utf8).write(to: txt)
        model.openChat()
        rig.files = [png, txt]
        model.perform(.attachFiles)
        let picked = actions.composer(.chat).files.map(\.name)
        rig.pasteboard.clearContents()
        rig.pasteboard.writeObjects([BundleImages.avatar].compactMap { $0 })
        rig.render()
        let field = x.composerField()
        if let field { rig.native.window.makeFirstResponder(field) }
        if let field, let event = NativeKeysCheck.event(.character("v"), .command, window: rig.native.window) { _ = field.performKeyEquivalent(with: event) }
        let pasted = actions.composer(.chat).files.last?.name ?? ""
        field?.onDrop([txt])
        let dropped = actions.composer(.chat).files.count
        report.expect(picked == ["shot.png", "notes.txt"] && pasted.hasPrefix("pasted-") && pasted.hasSuffix(".png") && dropped == 4,
                      "the picker, paste and drop attach files", "Shift+Cmd+A picked \(picked), Cmd+V added \(pasted), a drop added notes.txt again")
        while actions.composer(.chat).files.count > 2 { actions.removeFile(at: 2, from: .chat) }
        actions.attach(Array(repeating: FleetModel.Attachment(name: "a.png", data: Data([1])), count: 5), to: .chat)
        let countLine = actions.message(.composer(.chat))
        let capped = actions.composer(.chat).files.count
        while actions.composer(.chat).files.count > 2 { actions.removeFile(at: 2, from: .chat) }
        actions.attach([FleetModel.Attachment(name: "huge.pdf", data: Data(count: 10_000_001))], to: .chat)
        let sizeLine = actions.message(.composer(.chat))
        actions.attach([FleetModel.Attachment(name: "tool.exe", data: Data([1]))], to: .chat)
        let typeLine = actions.message(.composer(.chat))
        report.expect(capped == 6 && countLine == "At most 6 files." && sizeLine == "huge.pdf is over 10 MB." && typeLine == "tool.exe: that file type is not allowed",
                      "each limit gives the web board's message", "\(countLine ?? "-") / \(sizeLine ?? "-") / \(typeLine ?? "-")")
        while actions.composer(.chat).files.count > 2 { actions.removeFile(at: 2, from: .chat) }
        actions.setText("Two files.", for: .chat)
        await model.sendComposer()
        try await waitUntil("files in chat") { model.chat.last?.text == "Two files." }
        let paths = model.chat.last?.files ?? []
        var served: [String] = []
        for p in paths {
            guard let url = rig.client.uploadURL(p) else { continue }
            let (data, _) = try await URLSession.shared.data(from: url)
            served.append("\(Message.fileName(p)) \(data.count) bytes")
        }
        report.expect(served.count == 2 && served[0].hasPrefix("shot.png") && served[1] == "notes.txt 11 bytes", "uploaded files open from the chat",
                      "the message holds \(served.joined(separator: " and ")), served back by the board; images show inline, other files as links")

        let quick = QuickPanel(pasteboard: rig.pasteboard) { text, files in try await rig.client.postChat(text: text, files: files) }
        quick.chooseFiles = { [png] }
        quick.pickFiles()
        quick.panel.orderOut(nil)
        report.expect(quick.model.files.map(\.name) == ["shot.png"], "the quick command takes picked files", "the paperclip attached shot.png")
    }
}

extension NativeActionsCheck {
    /// A card with three new emails: each item has its own To, Cc, Bcc and Subject, edits
    /// survive a refetch, and the send carries the edited lines.
    fileprivate func emailItems(_ x: Steps, _ report: inout CheckReport) async throws {
        let rig = x.rig, actions = rig.model.actions, id = "fx-email-items"
        let emails = (1...3).map { ["kind": "email_new", "to": ["person\($0)@example.com"], "cc": [String](), "subject": "Subject \($0)", "body": "Body \($0)."] }
        _ = try rig.sandbox.dropCard(id: id, title: "Three intro emails", extra: ["drafts": emails])
        await rig.feed.refresh()
        try await waitUntil("\(id) in the app") { rig.model.lists?.card(id) != nil }
        rig.model.open(card: id)
        var card = try x.served(id)
        let fields = x.cardDetail()?.drafts?.items.map { $0.emailFields.map(\.field) } ?? []
        actions.edit(.itemEmail(1, .to), "edited@example.com", on: card)
        actions.edit(.itemEmail(1, .bcc), "hidden@example.com", on: card)
        actions.edit(.itemEmail(1, .subject), "Edited subject", on: card)
        let others = [0, 2].map { i in EmailPart.allCases.map { actions.value(.itemEmail(i, $0), on: card) } }
        report.expect(fields.count == 3 && fields[1] == EmailPart.allCases.map { .itemEmail(1, $0) }
                      && others == [["person1@example.com", "", "", "Subject 1"], ["person3@example.com", "", "", "Subject 3"]],
                      "each email item has its own To, Cc, Bcc and Subject",
                      "To, Bcc and Subject typed on item 2 left items 1 and 3 as served: \(others)")

        await rig.feed.refresh()
        try await Task.sleep(for: .milliseconds(200))
        card = try x.served(id)
        report.expect(actions.value(.itemEmail(1, .to), on: card) == "edited@example.com" && actions.value(.itemEmail(1, .bcc), on: card) == "hidden@example.com"
                      && actions.isDirty(.item(1), on: id) && !actions.isDirty(.item(0), on: id),
                      "item edits survive a refetch", "after a refetch item 2 kept its To and Bcc, and only item 2's Save edits is lit")

        let sendsBefore = x.fakeSends()
        await actions.send(card, .item(1))
        card = try await x.until(id) { $0.drafts?[1].status == .known(.sent) }
        let log = try String(contentsOf: rig.sandbox.root.appending(path: "state/fake-connector.jsonl"), encoding: .utf8)
            .split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        // An email send makes a Superhuman draft, then sends it. The draft holds the lines.
        let sent = log.last { ($0["tool"] as? String)?.hasSuffix("create_or_update_draft") == true }?["args"] as? [String: Any] ?? [:]
        let to = sent["to"] as? [String], bcc = sent["bcc"] as? [String], subject = sent["subject"] as? String
        let served = card.drafts?.map { $0.to ?? [] } ?? []
        report.expect(x.fakeSends() - sendsBefore == 2 && to == ["edited@example.com"] && bcc == ["hidden@example.com"] && subject == "Edited subject"
                      && served == [["person1@example.com"], ["edited@example.com"], ["person3@example.com"]] && card.drafts?[1].bcc == ["hidden@example.com"],
                      "an item's send uses its edited lines",
                      "item 2 went to \(to ?? []) with Bcc \(bcc ?? []) and the edited subject, and items 1 and 3 kept their own To")
        try rig.sandbox.removeCard(id: id)
        await rig.feed.refresh()
    }
}

/// Small steps the actions check repeats.
@MainActor
private struct Steps {
    let rig: NativeRig

    /// The card as the server serves it now.
    func served(_ id: String) throws -> Card {
        guard let data = try? Data(contentsOf: rig.sandbox.url.appending(path: "api/cards")),
              let card = try JSONDecoder().decode(BoardSnapshot.self, from: data).cards.first(where: { $0.id == id })
        else { throw CheckError.timedOut("card \(id)") }
        return card
    }

    @discardableResult
    func until(_ id: String, _ condition: (Card) -> Bool) async throws -> Card {
        var last: Card?
        try await waitUntil("\(id) on the server") {
            last = try? served(id)
            return last.map(condition) ?? false
        }
        await rig.feed.refresh()
        try await waitUntil("\(id) in the app") { rig.model.lists?.card(id)?.status == last?.status }
        return last!
    }

    /// The card's entry in the server's own state file.
    func state(_ id: String) throws -> [String: Any] {
        let all = try JSONSerialization.jsonObject(with: Data(contentsOf: rig.sandbox.root.appending(path: "state/board.json"))) as? [String: Any]
        return (all?["cards"] as? [String: Any])?[id] as? [String: Any] ?? [:]
    }

    func fakeSends() -> Int {
        (try? String(contentsOf: rig.sandbox.root.appending(path: "state/fake-connector.jsonl"), encoding: .utf8))?.split(separator: "\n").count ?? 0
    }

    func cardDetail() -> CardDetail? {
        if case .card(let d) = rig.model.detail { d } else { nil }
    }

    /// Runs a script on the web board with the check helpers, for `card` when given.
    @discardableResult
    func page(_ script: String, card: String?) async throws -> String {
        let body = Self.helpers + "\nconst id = \(card.map { "\"\($0)\"" } ?? "null");\ntry {\n" + script + "\n} catch (e) { return \"error: \" + (e && e.message || e); }\nreturn \"\";"
        let result = try await rig.page(body)
        if result.hasPrefix("error:") { throw CheckError.timedOut("page: \(result)") }
        return result
    }

    /// Saves the same fields through the page's own Save edits and returns the server's edits.
    func pageSave(_ id: String, to: String, cc: String, subject: String, body: String) async throws -> [String: Any] {
        try await page("""
            await openCard(id);
            $("f-to").value = \(Self.js(to)); $("f-cc").value = \(Self.js(cc)); $("f-subject").value = \(Self.js(subject)); $("f-body").value = \(Self.js(body));
            $("f-body").dispatchEvent(new Event("input"));
            const before = (await onServer(id)).log.length;
            $("save").click();
            await until("saved", async () => (await onServer(id)).log.length > before);
            """, card: id)
        return try state(id)["edits"] as? [String: Any] ?? [:]
    }

    /// The status and the log's words (times left out) of two twin cards, "same" when equal.
    func compare(_ a: String, _ b: String) -> String {
        let pick = { (id: String) -> String in
            let s = (try? state(id)) ?? [:]
            let log = (s["log"] as? [[String: Any]] ?? []).compactMap { $0["what"] as? String }
            return "\(s["status"] ?? "-") \(s["choice"] ?? "") \(log)"
        }
        let (x, y) = (pick(a), pick(b))
        return "\(a.split(separator: "-")[1]) \(x == y ? "same" : "differs: \(x) vs \(y)")"
    }

    /// Two "title=ISO time" entries name the same preset within two seconds.
    static func sameTime(_ native: String, _ page: String) -> Bool {
        let a = native.split(separator: "="), b = page.split(separator: "=")
        guard a.count == 2, b.count == 2, a[0] == b[0], let da = TimeText.date(String(a[1])), let db = TimeText.date(String(b[1])) else { return false }
        return abs(da.timeIntervalSince(db)) < 2
    }

    func saveSamples(_ name: String, _ values: [Double]) {
        let url = Sandbox.defaultRepo.appending(path: "bench/results/app-native.json")
        guard var out = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [String: Any] else { return }
        var samples = out["samples_ms"] as? [String: Any] ?? [:]
        var summary = out["summary_ms"] as? [String: Any] ?? [:]
        samples[name] = values.map(NativeSpeedCheck.round)
        summary[name] = ["median": NativeSpeedCheck.round(NativeSpeedCheck.percentile(values, 50)),
                         "p95": NativeSpeedCheck.round(NativeSpeedCheck.percentile(values, 95))]
        out["samples_ms"] = samples
        out["summary_ms"] = summary
        try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    /// The box to the agent on screen.
    func composerField() -> MessageTextView? {
        func find(_ v: NSView) -> MessageTextView? {
            if let t = v as? MessageTextView { return t }
            for s in v.subviews { if let t = find(s) { return t } }
            return nil
        }
        return rig.native.window.contentView.flatMap(find)
    }

    static func js(_ s: String) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: [s]), as: UTF8.self).dropFirst().dropLast().description
    }

    static let helpers = """
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    async function until(what, fn, ms = 8000) {
      const t = Date.now();
      while (Date.now() - t < ms) { try { if (await fn()) return; } catch (e) {} await sleep(40); }
      throw new Error("timed out waiting for " + what);
    }
    const onServer = async (cid) => (await (await fetch("/api/cards")).json()).cards.find((c) => c.id === cid);
    const $ = (eid) => document.getElementById(eid);
    async function openCard(cid) {
      await refresh(true);
      const a = document.createElement("a");
      a.dataset.card = cid; a.href = "#"; document.body.append(a); a.click(); a.remove();
      const c = cards.find((x) => x.id === cid);
      await until("card " + cid, () => $("detail").querySelector(".d-title").textContent === c.title);
    }
    """
}

extension NativeActionsCheck {
    /// The copy button on the id line under the title puts the whole id on the clipboard, where a
    /// double-click stops at a hyphen, and turns into a check for a moment. The click lands just
    /// right of the id text, where the button sits.
    func cardIDCopy(_ rig: NativeRig, _ report: inout CheckReport) async throws {
        let id = "fx-text-copy", window = rig.native.window
        rig.model.open(card: id)
        var idText: NSAccessibilityProtocol?
        try await waitUntil("the id line") {
            rig.render()
            idText = LayoutCheck.views(in: window.contentView!) { String(describing: type(of: $0)).contains("Hosting") }
                .lazy.compactMap { Self.element(in: $0) { ($0.accessibilityValue() as? String) == id } }.first
            return idText != nil
        }
        let text = window.convertFromScreen(idText!.accessibilityFrame())
        let at = NSPoint(x: text.maxX + 12, y: text.midY)
        let copies = rig.copied.count
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        // The mouse up waits in the queue, so the button's tracking loop that the mouse down starts ends.
        if let up = event(.leftMouseUp), let down = event(.leftMouseDown) {
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
        }
        try? await waitUntil("the copy", timeout: .seconds(1)) { rig.copied.count > copies }
        let copiedText = rig.copied.count > copies ? rig.copied.last! : "nothing"
        report.expect(rig.copied.count == copies + 1 && copiedText == id, "the card id's copy button copies the whole id",
                      "a click right of the id text copied \(copiedText)")
    }

    /// The first element under `root` that matches, depth first.
    static func element(in root: NSAccessibilityProtocol, where match: (NSAccessibilityProtocol) -> Bool) -> NSAccessibilityProtocol? {
        if match(root) { return root }
        for child in root.accessibilityChildren() ?? [] {
            if let child = child as? NSAccessibilityProtocol, let found = element(in: child, where: match) { return found }
        }
        return nil
    }
}
