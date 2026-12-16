import FleetModel
import Observation
import SwiftUI

/// The Settings window's state. Every change goes to `apply` at once, and what it answers
/// shows under the setting it is about.
@MainActor
@Observable
public final class SettingsModel {
    public struct Feedback: Equatable, Sendable {
        public var hotkey: String?
        public var hotkeyFailed = false
        public var login: String?
        public var loginFailed = false
        public var board: String?
        public var boardFailed = false
        public init() {}
    }

    public private(set) var settings: AppSettings
    public private(set) var feedback = Feedback()
    /// The next key press becomes the quick command's hotkey.
    public var recording = false
    public var boardText: String
    private let apply: (AppSettings, AppSettings) -> Feedback
    /// Plays a sound for the Play buttons.
    public let play: (NoticeSound) -> Void

    /// `apply` gets the old and the new settings and makes the change take effect.
    public init(settings: AppSettings, play: @escaping (NoticeSound) -> Void = { _ in }, apply: @escaping (_ old: AppSettings, _ new: AppSettings) -> Feedback) {
        self.settings = settings
        boardText = settings.boardAddress.absoluteString
        self.play = play
        self.apply = apply
    }

    public func change(_ edit: (inout AppSettings) -> Void) {
        var next = settings
        edit(&next)
        guard next != settings else { return }
        let old = settings
        settings = next
        let answer = apply(old, next)
        feedback = answer
        // A hotkey the system refused stays as it was.
        if answer.hotkeyFailed { settings.quickCommand = old.quickCommand }
    }

    /// Shows settings changed elsewhere (a zoom from the board) without applying them again.
    public func show(_ changed: AppSettings) {
        settings = changed
    }

    /// A key press while recording.
    public func record(_ key: Hotkey?) {
        recording = false
        guard let key else { return }
        if let clash = key.clash {
            feedback.hotkey = clash
            feedback.hotkeyFailed = true
            return
        }
        change { $0.quickCommand = key }
    }

    public func commitBoard() {
        guard let url = AppSettings.boardURL(boardText) else {
            feedback.board = "That is not an http or https address, like http://127.0.0.1:4317."
            feedback.boardFailed = true
            return
        }
        boardText = url.absoluteString
        change { $0.boardAddress = url }
    }

    public func noticeBinding(_ kind: NoticeKind) -> Binding<Bool> {
        Binding(get: { self.settings.notices.contains(kind) },
                set: { on in self.change { if on { $0.notices.insert(kind) } else { $0.notices.remove(kind) } } })
    }
}

public struct SettingsView: View {
    @Bindable var model: SettingsModel

    public init(model: SettingsModel) { self.model = model }

    public var body: some View {
        Form {
            Section("Quick command") {
                LabeledContent("Hotkey") {
                    Button(model.recording ? "Press the new keys\u{2026}" : model.settings.quickCommand.display) {
                        model.recording.toggle()
                    }
                    .help("Click, then press the keys. Esc cancels.")
                }
                note(model.feedback.hotkey, failed: model.feedback.hotkeyFailed)
            }
            Section("Notifications") {
                ForEach(NoticeKind.allCases, id: \.self) { kind in
                    Toggle(kind.title, isOn: model.noticeBinding(kind))
                }
            }
            Section("Sound") {
                Picker("Notification sound", selection: Binding(get: { model.settings.sound }, set: { s in model.change { $0.sound = s } })) {
                    ForEach(NoticeSound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Hear it") {
                    Button("Play") { model.play(model.settings.sound) }.accessibilityLabel("Play \(model.settings.sound.title)")
                }
            }
            Section("Text") {
                LabeledContent("Text size") {
                    HStack {
                        Slider(value: Binding(get: { Double(model.settings.textSize) }, set: { v in model.change { $0.textSize = Int(v.rounded()) } }),
                               in: Double(TextSize.steps.lowerBound)...Double(TextSize.steps.upperBound), step: 1) {
                            Text("Text size")
                        } minimumValueLabel: { Text("A").font(.system(size: 11)) } maximumValueLabel: { Text("A").font(.system(size: 17)) }
                        .labelsHidden().frame(width: 180)
                        Text(TextSize.label(model.settings.textSize)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                    }
                }
                Text("Cmd+= and Cmd+- change it from the board, Cmd+0 goes back to the default.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Startup") {
                Toggle("Start Chloe at login", isOn: Binding(get: { model.settings.launchAtLogin },
                                                             set: { on in model.change { $0.launchAtLogin = on } }))
                note(model.feedback.login, failed: model.feedback.loginFailed)
            }
            Section("Board") {
                TextField("Board address", text: $model.boardText, prompt: Text(AppSettings.defaultBoard.absoluteString))
                    .onSubmit { model.commitBoard() }
                note(model.feedback.board, failed: model.feedback.boardFailed)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func note(_ text: String?, failed: Bool) -> some View {
        if let text {
            Text(text).font(Fonts.small).foregroundStyle(failed ? Color.red : Color.secondary)
        }
    }
}
