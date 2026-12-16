import FleetAPI
import FleetModel
import Foundation

/// A software key that plays the Touch ID key in checks: it counts its signatures, as the
/// Touch ID prompt would appear, keeps each prompt's text, can play a cancelled Touch ID once,
/// and can take its time, as a finger does.
actor CountingSigner: ApprovalSigner {
    let key: SoftwareSigner
    private(set) var count = 0
    private(set) var reasons: [String] = []
    private var cancel = false
    private var delay: Duration = .zero

    init(key: SoftwareSigner) {
        self.key = key
    }

    func cancelNext() {
        cancel = true
    }

    func setDelay(_ delay: Duration) {
        self.delay = delay
    }

    func sign(_ message: Data, reason: String) async throws -> Data {
        count += 1
        reasons.append(reason)
        if delay > .zero { try await Task.sleep(for: delay) }
        if cancel {
            cancel = false
            throw ApprovalRefusal.touchIDCancelled
        }
        return try await key.sign(message, reason: reason)
    }
}
