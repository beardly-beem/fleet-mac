import FleetAPI
import FleetModel
import Foundation

/// Runs the native board's card actions and chat messages through the board client. Sends and
/// outward choices ask for Touch ID through the signer when the server checks approvals, with
/// unsaved edits saved first, as the web board does. Every action ends with a refetch, so the
/// board shows what the server now holds. The one-request-per-action rule is the caller's
/// (`InFlight`), since the buttons read it.
@MainActor
final class ActionStore {
    private let client: BoardClient
    private let signer: any ApprovalSigner
    private let refresh: () async -> Void
    /// The board as the app shows it. A send signs the hashes of the drafts the user saw, so the
    /// server refuses one that changed under him. After saving edits it reads the board again,
    /// since the saved text is what he saw in the boxes.
    var seen: () -> BoardSnapshot? = { nil }
    /// Told each action as it starts and ends, for hang reports.
    var onRun: (String) -> Void = { _ in }

    init(client: BoardClient, signer: any ApprovalSigner, refresh: @escaping () async -> Void) {
        self.client = client
        self.signer = signer
        self.refresh = refresh
    }

    func run(_ action: CardAction, on cardID: String) async -> ActionOutcome {
        onRun("\(action.kind.rawValue) on \(cardID)")
        let outcome = await Self.outcome {
            switch action {
            case .send(_, let saves):
                for save in saves {
                    let saved = try await self.client.act(cardID: cardID, .save(save))
                    if !saved.ok { return saved }
                }
                return try await self.approved(action, on: cardID, seen: saves.isEmpty ? self.seen() : nil)
            case .choose:
                return try await self.approved(action, on: cardID, seen: self.seen())
            default:
                return try await self.client.act(cardID: cardID, action)
            }
        }
        onRun("\(action.kind.rawValue) on \(cardID) answered, refetching")
        await refresh()
        return outcome
    }

    func postChat(text: String, files: [Attachment]) async -> ActionOutcome {
        onRun("chat message")
        let outcome = await Self.outcome { try await self.client.postChat(text: text, files: files) }
        await refresh()
        return outcome
    }

    /// Stops the agent's chat turn or cancels a queued note, then reads the board again.
    func stop(_ target: StopTarget) async -> String? {
        let line: String?
        do {
            line = target.line(for: try await client.stop(target))
        } catch let error as BoardError {
            line = error.shortMessage
        } catch {
            line = error.localizedDescription
        }
        await refresh()
        return line
    }

    /// Signed when the server asks for it, posted as usual when it does not.
    private func approved(_ action: CardAction, on cardID: String, seen: BoardSnapshot?) async throws -> ActionResult {
        guard let answer = try await client.approved(cardID: cardID, action: action.kind.rawValue, body: action.body,
                                                     signer: signer, seen: seen) else {
            return try await client.act(cardID: cardID, action)
        }
        return try JSONDecoder().decode(ActionResult.self, from: answer)
    }

    private static func outcome(_ work: () async throws -> ActionResult) async -> ActionOutcome {
        do {
            return .done(try await work())
        } catch let refusal as ApprovalRefusal {
            return .failed(refusal.message)
        } catch let error as BoardError {
            return .failed(error.shortMessage)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
