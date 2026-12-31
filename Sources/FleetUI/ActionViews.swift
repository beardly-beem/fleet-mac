import FleetModel
import SwiftUI

/// Your call: the choices on an open card (the first is the primary one), or the answer given.
/// A choice shows Working while it runs, and the others wait. A choice that goes out asks for
/// Touch ID, which is its only confirm. Every other choice acts at once.
struct DecisionView: View {
    let detail: CardDetail
    let model: BoardModel

    var body: some View {
        switch detail.decision {
        case .open(let choices):
            let busy = model.actions.busy(detail.id, .choose)
            let running = model.actions.inFlight.label(detail.id, .choose)
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Your call")
                FlowLayout(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { i, c in
                        let button = Button(running == c ? "Working\u{2026}" : c) { model.choose(c) }
                            .disabled(busy).help("\u{2325}\u{2318}\(i + 1)")
                        if i == 0 { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass) }
                    }
                }
                .controlSize(.large)
                Text("Your answer goes to the chief and closes the card.").font(Fonts.small).foregroundStyle(Color.secondary)
                if let error = model.actions.message(.choice(detail.id)) {
                    ErrorLine(error)
                }
            }
            .padding(.top, 20)
        case .chosen(let choice):
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Your call")
                InlineText([InlineRun("You chose "), InlineRun(choice, bold: true), InlineRun(".")])
            }
            .padding(.top, 20)
        case nil:
            EmptyView()
        }
    }
}

/// Done, Tell, Dismiss and Snooze on an open card, Reopen and Tell on a closed one.
/// Snooze is a menu, and Option+Cmd+S opens the same times as a list where 1 to 5 pick.
struct CardControls: View {
    let detail: CardDetail
    let model: BoardModel

    var body: some View {
        let id = detail.id
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 8) {
                if detail.closed {
                    Button("Reopen") { Task { await model.actions.run(.reopen, on: id) } }
                        .disabled(model.actions.busy(id, .reopen)).help("\u{21E7}\u{2318}R")
                    tellChloe
                } else {
                    Button("Done") { Task { await model.actions.run(.done, on: id) } }
                        .disabled(model.actions.busy(id, .done)).help("I handled this myself. Closes the card and tells the chief. \u{2318}D")
                    tellChloe
                    Button("Dismiss") { Task { await model.actions.run(.dismiss, on: id) } }
                        .disabled(model.actions.busy(id, .dismiss)).help("Not worth doing. Closes the card and tells the chief. \u{21E7}\u{2318}D")
                    Menu("Snooze") {
                        ForEach(Array(Snooze.presets(now: .now).enumerated()), id: \.offset) { _, p in
                            Button(p.title) { Task { await model.actions.run(.snooze(until: p.until), on: id) } }
                        }
                        Divider()
                        Button(Snooze.pickTitle + "\u{2026}") { model.openTimePicker() }
                    }
                    .fixedSize().disabled(model.actions.busy(id, .snooze)).help("\u{2325}\u{2318}S")
                }
            }
            .buttonStyle(.glass).controlSize(.large)
            if model.snoozePicking { picker }
            if model.pickingTime { timePicker }
            if let error = model.actions.message(.controls(id)) {
                ErrorLine(error)
            }
        }
    }

    private var tellChloe: some View {
        Button("Tell \(AgentName.midSentence)") { model.focusComposer(.card(detail.id)) }.help("\u{2318}R")
    }

    /// The keyboard's snooze list: press 1 to 5, or Esc.
    private var picker: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Shortcuts.snoozePicks, id: \.title) { s in
                Button { model.perform(s.command) } label: {
                    HStack(spacing: 12) {
                        if case .character(let k) = s.key { KeyCap(k) }
                        Text(s.title)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .frame(width: 240)
        .padding(8)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("Snooze until")
    }

    /// Pick a time: Return snoozes, Esc closes.
    private var timePicker: some View {
        HStack(spacing: 8) {
            DatePicker("Snooze until", selection: Binding(get: { model.snoozeTime }, set: { model.snoozeTime = $0 }),
                       in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.field).fixedSize()
            Button("Snooze") { model.snoozeAtPickedTime() }.buttonStyle(.glassProminent)
            Button("Cancel") { model.pickingTime = false }.buttonStyle(.glass)
        }
    }
}

/// The draft or drafts of a card. Open drafts take edits: To, Cc, Bcc and Subject for a new
/// email, each item its own, and the message. Save edits lights up only when something changed. Edits survive refetches
/// and are saved before a send. Send asks for Touch ID, which names the target, and is the only
/// confirm. Text drafts have Copy. Closed cards and sent items are read only.
struct DraftsView: View {
    let drafts: CardDetail.Drafts
    let card: Card
    let model: BoardModel
    @FocusState private var focused: DraftField?
    /// The card and draft whose Copy shows "Copied". Any other card or draft shows "Copy".
    @State private var copiedKey: String?

    var body: some View {
        let sending = model.actions.busy(card.id, .send)
        Panel {
            HStack(spacing: 12) {
                Text(drafts.title).font(Fonts.heading).foregroundStyle(Color.primary)
                if let n = drafts.sendAll {
                    Spacer()
                    Button(sending ? "Sending\u{2026}" : "Send all (\(n))") { Task { await model.actions.send(card, .all) } }
                        .buttonStyle(.glassProminent).help("\u{21E7}\u{2318}\u{21A9}")
                        .disabled(sending || drafts.items.contains { $0.editable && model.actions.changedOnBoard($0.index, on: card) })
                }
            }
            if let mine = model.actions.setAside(card.id) { setAsideNotice(mine) }
            ForEach(Array(drafts.items.enumerated()), id: \.offset) { _, item in
                itemView(item, sending: sending).padding(.top, drafts.items.count > 1 ? 20 : 12)
            }
            if let error = model.actions.message(.drafts(card.id)) {
                ErrorLine(error).padding(.top, 12)
            }
        }
        .onChange(of: focused) { _, f in model.focusedDraft = f?.messageBox }
        .onChange(of: card.id) { copiedKey = nil }
        .onDisappear { copiedKey = nil }
    }

    private func copyKey(_ item: CardDetail.DraftItem) -> String { "\(card.id)|\(item.field)" }

    private func itemView(_ item: CardDetail.DraftItem, sending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if drafts.items.count > 1 || item.chip != nil {
                HStack(spacing: 8) {
                    if drafts.items.count > 1 { Text(item.heading).font(Fonts.section).foregroundStyle(Color.secondary) }
                    if let chip = item.chip { ChipView(chip) }
                    if let url = item.sentURL.flatMap(URL.init(string:)) {
                        Link("View", destination: url).font(Fonts.small)
                    }
                }
            }
            InlineText(item.target, font: Fonts.small, color: Color.secondary)
            if item.editable && model.actions.changedOnBoard(item.index, on: card) { changedNotice(item) }
            ForEach(item.emailFields, id: \.label) { f in
                if item.editable {
                    TextField(f.label, text: binding(f.field)).textFieldStyle(.roundedBorder).focused($focused, equals: f.field)
                        .padding(.top, 4)
                } else {
                    Text(f.label).font(Fonts.small).foregroundStyle(Color.secondary).padding(.top, 8)
                    readOnly(f.value, minHeight: 0)
                }
            }
            if drafts.items.count == 1 { Text("Message").font(Fonts.small).foregroundStyle(Color.secondary).padding(.top, 8) }
            if item.editable {
                DraftEditor(text: binding(item.field))
                    .padding(8).frame(minHeight: 96, alignment: .top)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .focused($focused, equals: item.field)
            } else {
                readOnly(item.body, minHeight: 72)
            }
            if let error = item.error { ErrorLine(error) }
            buttons(item, sending: sending)
        }
    }

    /// The board's text moved on under the user's edits. Send and Save wait for his pick.
    private func changedNotice(_ item: CardDetail.DraftItem) -> some View {
        notice {
            Text("Draft changed on the board").font(Fonts.body.weight(.semibold))
            Text("\(AgentName.current) rewrote this draft while you had unsaved edits. Send and Save edits are off until you pick. The board now has:")
                .font(Fonts.small).foregroundStyle(Color.secondary)
            readOnly(DraftEdits.served(item.field, on: card), minHeight: 0)
            HStack(spacing: 8) {
                Button("Use new") { model.actions.useNew(card, index: item.index) }.buttonStyle(.glassProminent)
                Button("Keep mine") { model.actions.keepMine(card, index: item.index) }.buttonStyle(.glass)
            }
        }
    }

    /// The user's edits to a draft that is gone from the card. They are never saved.
    private func setAsideNotice(_ mine: String) -> some View {
        notice {
            Text("Draft changed on the board").font(Fonts.body.weight(.semibold))
            Text("\(AgentName.current) replaced this card's draft while you had unsaved edits, so they no longer fit it and were not saved. The boxes below show the board's drafts.")
                .font(Fonts.small).foregroundStyle(Color.secondary)
            HStack(spacing: 8) {
                Button("Copy my edits") { model.onCopy(mine) }.buttonStyle(.glass)
                Button("Discard") { model.actions.discardSetAside(card.id) }.buttonStyle(.glass)
            }
        }
        .padding(.top, 12)
    }

    private func notice(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.chip(.orange).fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.top, 4)
            .accessibilityElement(children: .contain).accessibilityLabel("Draft changed on the board")
    }

    @ViewBuilder
    private func buttons(_ item: CardDetail.DraftItem, sending: Bool) -> some View {
        let mustPick = item.editable && model.actions.changedOnBoard(item.index, on: card)
        if item.canSend || item.copyable || item.editable {
            HStack(spacing: 8) {
                if item.canSend {
                    Button(sending ? "Sending\u{2026}" : "Send") {
                        Task { await model.actions.send(card, item.index.map(SendScope.item) ?? .draft) }
                    }
                    .buttonStyle(.glassProminent).disabled(sending || mustPick).help("\u{2318}\u{21A9}")
                }
                if item.copyable {
                    Button(copiedKey == copyKey(item) ? "Copied" : "Copy") {
                        model.onCopy(model.actions.value(item.field, on: card))
                        copiedKey = copyKey(item)
                    }
                    .buttonStyle(.glass).help("\u{21E7}\u{2318}C")
                }
                if item.editable {
                    Button("Save edits") { Task { await model.actions.save(card, index: item.index) } }
                        .buttonStyle(.glass).help("\u{2318}S")
                        .disabled(!model.actions.isDirty(item.field, on: card.id) || model.actions.busy(card.id, .save) || mustPick)
                }
            }
            .controlSize(.large).padding(.top, 4)
        }
    }

    private func binding(_ field: DraftField) -> Binding<String> {
        Binding(get: { model.actions.value(field, on: card) }, set: { model.actions.edit(field, $0, on: card) })
    }

    private func readOnly(_ text: String, minHeight: CGFloat) -> some View {
        Text(text).font(Fonts.body).foregroundStyle(Color.primary).textSelection(.enabled)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The text box of an editable draft: as tall as its text, and it never scrolls.
///
/// The height comes from a full layout of the text at the box's width. The editor's own height
/// is an estimate for the lines it has not drawn yet: it came out one line short as the box
/// scrolled into view, which moved the whole card under a mouse wheel.
private struct DraftEditor: View {
    @Binding var text: String
    @State private var width: CGFloat = 0

    var body: some View {
        TextEditor(text: $text)
            .font(Fonts.body).scrollContentBackground(.hidden).scrollDisabled(true).scrollIndicators(.never)
            // Until the width is known the editor sizes itself, for one frame.
            .frame(height: width > 0 ? Self.height(of: text, size: Fonts.size(15), width: width) : nil)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
    }

    /// The height the editor needs for `text` in the system font: its lines at `width`, less
    /// the 5 points the editor keeps free on each side, with a last empty line counted.
    static func height(of text: String, size: CGFloat, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)])
        let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }
}
