import FleetModel
import Foundation
import Observation

/// The quick command panel's state: what the user typed, the files he pasted, dropped or picked,
/// and the last error. Sending goes through `submit`, so the panel never talks to the server.
@MainActor
@Observable
public final class QuickCommandModel {
    public var text = ""
    /// The field's height. One line when empty, growing as text is typed, up to the field's limit.
    public var fieldHeight: CGFloat = QuickCommandModel.oneLine
    public static let oneLine = MessageField.Style.quick.lineHeight
    /// Files that go with the message, under the board's limits.
    public private(set) var files: [Attachment] = []
    public private(set) var error: String?
    public private(set) var sending = false

    private let submit: (String, [Attachment]) async throws -> Void
    private let close: () -> Void

    public init(submit: @escaping (String, [Attachment]) async throws -> Void, close: @escaping () -> Void) {
        self.submit = submit
        self.close = close
    }

    /// Called each time the panel opens. Text and files stay from last time if they were not sent.
    /// An empty field opens one line high, whatever height it had before.
    public func opened() {
        error = nil
        if text.isEmpty { fieldHeight = Self.oneLine }
    }

    public var canSend: Bool {
        !sending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty)
    }

    /// What Return does: Shift+Return starts a new line, Return alone sends.
    public enum ReturnAction: Equatable { case send, newLine }
    public static func returnAction(shift: Bool) -> ReturnAction {
        shift ? .newLine : .send
    }

    /// Adds files under the board's limits. One over a limit shows the web board's message.
    public func attach(_ more: [Attachment]) {
        let added = Attachments.add(more, to: files)
        files = added.list
        error = added.message
    }

    public func removeFile(at index: Int) {
        if files.indices.contains(index) { files.remove(at: index) }
    }

    /// On success the text and files clear and the panel closes. On failure both stay, with the error shown.
    public func send() async {
        guard canSend else { return }
        sending = true
        error = nil
        defer { sending = false }
        do {
            try await submit(text.trimmingCharacters(in: .whitespacesAndNewlines), files)
            text = ""
            files = []
            fieldHeight = Self.oneLine
            close()
        } catch {
            self.error = "Not sent: \(error.localizedDescription)"
        }
    }

    public func cancel() {
        close()
    }
}
