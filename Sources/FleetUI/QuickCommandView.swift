import AppKit
import FleetModel
import SwiftUI

/// The floating "ask the agent" panel, in the style of Spotlight: one large field on glass.
/// Return sends, Shift+Return adds a line, Cmd+V pastes text or attaches an image or files,
/// dropped files attach, the paperclip (or Shift+Cmd+A) picks files, Esc closes.
public struct QuickCommandView: View {
    @Bindable var model: QuickCommandModel
    let avatar: NSImage?
    /// The clipboard, files dropped and the file picker. The app passes the real pasteboard and
    /// open panel, checks a private pasteboard.
    let actions: BoardActions
    let pickFiles: () -> Void

    public static let width: CGFloat = 640

    let openChat: () -> Void

    public init(model: QuickCommandModel, avatar: NSImage?, actions: BoardActions, pickFiles: @escaping () -> Void,
                openChat: @escaping () -> Void = {}) {
        self.model = model
        self.avatar = avatar
        self.actions = actions
        self.pickFiles = pickFiles
        self.openChat = openChat
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                AvatarView(avatar, size: 30).padding(.top, 1)
                ZStack(alignment: .topLeading) {
                    if model.text.isEmpty {
                        Text("Ask \(AgentName.midSentence)").font(.system(size: MessageField.Style.quick.fontSize)).foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                    }
                    MessageField(text: $model.text, height: $model.fieldHeight, style: .quick,
                                 onReturn: { shift in
                                     guard QuickCommandModel.returnAction(shift: shift) == .send else { return false }
                                     Task { await model.send() }
                                     return true
                                 },
                                 onPaste: {
                                     let clip = actions.clipboard()
                                     if !clip.files.isEmpty { model.attach(clip.files) }
                                     return clip.text
                                 },
                                 onCancel: { model.cancel() },
                                 onDrop: { model.attach(actions.readFiles($0)) })
                        .frame(height: model.fieldHeight)
                }
                if model.sending { ProgressView().controlSize(.small).padding(.top, 8) }
                Button(action: pickFiles) { Image(systemName: "paperclip").font(.system(size: 17)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 4)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .help("Attach files (\u{21E7}\u{2318}A)").accessibilityLabel("Attach files")
                Button(action: openChat) { Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(.top, 8)
                    .keyboardShortcut("o", modifiers: .command)
                    .help("Open the chat in Fleet (\u{2318}O)").accessibilityLabel("Open the chat")
            }
            if !model.files.isEmpty {
                AttachmentChips(files: model.files) { model.removeFile(at: $0) }.padding(.leading, 42)
            }
            if let error = model.error {
                ErrorLine(error)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(width: Self.width, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}
