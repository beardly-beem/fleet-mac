import AppKit
import FleetModel
import SwiftUI

/// Files waiting to go with a message: a thumbnail for images, the name and a remove button.
struct AttachmentChips: View {
    let files: [Attachment]
    let remove: (Int) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(files.enumerated()), id: \.offset) { i, file in
                HStack(spacing: 8) {
                    if file.isImage, let image = NSImage(data: file.data) {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                            .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        Image(systemName: "doc").foregroundStyle(.secondary)
                    }
                    Text(file.name).font(Fonts.small).lineLimit(1).truncationMode(.middle).frame(maxWidth: 180, alignment: .leading)
                    Button { remove(i) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove \(file.name)")
                        .accessibilityLabel("Remove \(file.name)")
                }
                .padding(4).padding(.trailing, 2)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}

/// The box to the agent under the chat and in the Tell panel: the paperclip, the text and Send in one
/// row, as on the web board, with the box growing as the text grows. Return sends, Shift+Return adds a line,
/// Cmd+V pastes text or attaches images and files, files can be dropped on it, and the paperclip
/// opens the file picker. Text and files are kept per conversation until they are sent.
/// While a message sends, "Sending" shows in the message list above, and the status line sits
/// above the box, so the box never changes size or place.
struct ComposerView: View {
    let model: BoardModel
    let conversation: Conversation
    /// The card a note goes to. Nil for the chat.
    let cardID: String?
    @Environment(\.boardActions) private var actions
    @State private var height: CGFloat = MessageField.Style.board.lineHeight

    var body: some View {
        let box = model.actions.composer(conversation)
        VStack(alignment: .leading, spacing: 8) {
            // Above the box, as the chips are: the box sits at the bottom, so what comes and
            // goes here never moves it.
            if let line = model.actions.message(.composer(conversation)) {
                Text(line).font(Fonts.small).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !box.files.isEmpty {
                AttachmentChips(files: box.files) { model.actions.removeFile(at: $0, from: conversation) }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button { model.onAttach(conversation) } label: { Image(systemName: "paperclip") }
                    .buttonStyle(.borderless).frame(height: MessageField.Style.board.lineHeight)
                    .help("Attach files (\u{21E7}\u{2318}A)").accessibilityLabel("Attach files")
                // No placeholder: the box is one line tall until the user types more, so it never
                // changes size, and every part of it is the text view or its padding. The
                // placeholder's wrapped lines were neither, so a click there did nothing.
                MessageField(
                    text: Binding(get: { model.actions.composer(conversation).text },
                                  set: { model.actions.setText($0, for: conversation) }),
                    height: $height, style: .board,
                    onReturn: { shift in
                        guard QuickCommandModel.returnAction(shift: shift) == .send else { return false }
                        Task { await model.actions.sendMessage(conversation, toCard: cardID) }
                        return true
                    },
                    onPaste: {
                        let clip = actions.clipboard()
                        if !clip.files.isEmpty { model.actions.attach(clip.files, to: conversation) }
                        return clip.text
                    },
                    onDrop: { model.actions.attach(actions.readFiles($0), to: conversation) },
                    onFocus: {
                        model.focusedComposer = $0 ? conversation : (model.focusedComposer == conversation ? nil : model.focusedComposer)
                        if $0 { model.composerTookFocus(conversation) }
                    },
                    focusRequest: model.composerFocusRequest?.conversation == conversation ? model.composerFocusRequest!.serial : 0)
                .frame(height: height)
                .accessibilityLabel(conversation.placeholder)
                // The box takes the full width whatever it holds, so the text never changes its size.
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(size: MessageField.Style.board.fontSize))
                // Stop takes Send's place while the agent's dots or Queued show. Return in the box
                // still sends.
                if let target = model.stopTarget(conversation, cardID: cardID) {
                    Button("Stop") { Task { await model.actions.stop(conversation, target) } }
                        .buttonStyle(.glass).controlSize(.small).frame(height: MessageField.Style.board.lineHeight)
                        .disabled(model.actions.stopping.contains(conversation))
                        .help(target == .chat ? "Stop \(AgentName.midSentence)'s turn in the chat window (\u{21E7}\u{2318}.)"
                              : "Cancel this note before \(AgentName.midSentence) has it (\u{21E7}\u{2318}.)")
                        .accessibilityLabel("Stop")
                } else {
                    Button("Send") { Task { await model.actions.sendMessage(conversation, toCard: cardID) } }
                        .buttonStyle(.glassProminent).controlSize(.small).frame(height: MessageField.Style.board.lineHeight)
                        .disabled(!box.canSend)
                        .help("Send (Return)")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12).padding(.vertical, 8)
            // A click on the box's padding puts the cursor in it too. The buttons keep their
            // own clicks.
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { model.focusComposer(conversation) }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
