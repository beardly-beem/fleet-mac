import CryptoKit
import FleetModel
import Foundation
import LocalAuthentication

/// The Touch ID key without Touch ID: a throwaway Secure Enclave key in a temp folder, made
/// like the real one, must refuse to sign when it may not ask. Nothing is shown on screen.
struct ApprovalKeyCheck {
    func run(into report: inout CheckReport) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "chloe-approval-key-check-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = ApprovalKey(file: folder.appending(path: "approval-key.blob"))

        let exported = try key.publicKeyBase64()
        let parsed = Data(base64Encoded: exported).flatMap { try? P256.Signing.PublicKey(derRepresentation: $0) }
        report.expect(parsed != nil && FileManager.default.fileExists(atPath: key.file.path), "key is created and exported",
                      "blob saved, public key \(exported.prefix(24))… parses as P-256 DER")
        report.expect(try key.publicKeyBase64() == exported, "key reloads from its file", "same public key on the second load")

        let cancel = NSError(domain: LAErrorDomain, code: LAError.userCancel.rawValue)
        report.expect(ApprovalKey.refusal(for: cancel) == .touchIDCancelled, "cancel reads as cancelled",
                      "Touch ID cancel shows \"\(ApprovalKey.refusal(for: cancel).message)\"")

        for attempt in 1...2 {
            let context = LAContext()
            context.interactionNotAllowed = true
            do {
                _ = try key.sign(Data("approval check \(attempt)".utf8), context: context)
                report.fail("signing needs Touch ID (attempt \(attempt))", "signed without asking")
            } catch {
                let error = error as NSError
                report.pass("signing needs Touch ID (attempt \(attempt))",
                            "refused without Touch ID (\(error.domain) \(error.code), \(error.localizedDescription))")
            }
        }
    }
}
