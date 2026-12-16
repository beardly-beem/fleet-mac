import Foundation
import FleetModel
import Testing
@testable import FleetUI

@MainActor
struct QuickCommandModelTests {
    struct Refused: LocalizedError {
        var errorDescription: String? { "board server unreachable" }
    }

    @Test func aSentMessageClearsAndCloses() async {
        var sent: [(String, [FleetModel.Attachment])] = []
        var closed = 0
        let model = QuickCommandModel(submit: { sent.append(($0, $1)) }, close: { closed += 1 })
        model.opened()
        model.text = "  What is left today?  "
        let png = FleetModel.Attachment(name: "pasted.png", data: Data([1, 2, 3]))
        model.attach([png])
        await model.send()
        #expect(sent.count == 1 && sent[0].0 == "What is left today?" && sent[0].1 == [png])
        #expect(model.text.isEmpty && model.files.isEmpty && closed == 1 && model.error == nil)
    }

    @Test func anErrorShowsAndKeepsTheText() async {
        var closed = 0
        let model = QuickCommandModel(submit: { _, _ in throw Refused() }, close: { closed += 1 })
        model.opened()
        model.text = "Keep me"
        await model.send()
        #expect(model.text == "Keep me" && closed == 0)
        #expect(model.error == "Not sent: board server unreachable")
    }

    @Test func nothingToSendSendsNothing() async {
        var calls = 0
        let model = QuickCommandModel(submit: { _, _ in calls += 1 }, close: {})
        model.text = "   "
        await model.send()
        #expect(calls == 0 && !model.canSend)
    }

    @Test func filesFollowTheBoardsLimits() {
        let model = QuickCommandModel(submit: { _, _ in }, close: {})
        model.attach([FleetModel.Attachment(name: "run.sh", data: Data([1]))])
        #expect(model.files.isEmpty && model.error == "run.sh: that file type is not allowed")
        model.attach([FleetModel.Attachment(name: "a.png", data: Data([1]))])
        #expect(model.canSend && model.error == nil)
    }

    @Test func returnSendsAndShiftReturnAddsALine() {
        #expect(QuickCommandModel.returnAction(shift: false) == .send)
        #expect(QuickCommandModel.returnAction(shift: true) == .newLine)
    }
}
