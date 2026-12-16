import CryptoKit
import Foundation
import LocalAuthentication

/// A Secure Enclave signing key that needs Touch ID. CryptoKit returns the key as an
/// encrypted blob that only this Mac's Secure Enclave can use, so it lives in a plain file
/// and needs no keychain entitlement.
enum SecureEnclaveTrial {
    static func run(mode: TrialMode) async -> TrialCheck {
        await Task.detached { check(mode: mode) }.value
    }

    private static func check(mode: TrialMode) -> TrialCheck {
        guard SecureEnclave.isAvailable else {
            return TrialCheck(name: "secure_enclave", result: .fail, detail: "no Secure Enclave on this Mac")
        }
        let blob = TrialFiles.folder.appending(path: "signing-key.blob")
        do {
            let existing = try? Data(contentsOf: blob)
            if mode == .rebuild && existing == nil {
                return TrialCheck(name: "secure_enclave", result: .fail, detail: "the key file is gone after the rebuild")
            }
            let key: SecureEnclave.P256.Signing.PrivateKey
            let context = LAContext()
            context.localizedReason = "sign a test message for the Chloe trial"
            if let existing {
                key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: existing, authenticationContext: context)
            } else {
                var error: Unmanaged<CFError>?
                guard let access = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryAny], &error)
                else {
                    throw error!.takeRetainedValue() as Error
                }
                key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access, authenticationContext: context)
                try key.dataRepresentation.write(to: blob)
            }
            let origin = existing == nil ? "created a new key" : "reloaded the saved key"
            guard mode != .quiet else {
                // Signing would show Touch ID, so a quiet run stops at the key itself.
                let pub = key.publicKey.compressedRepresentation.base64EncodedString()
                return TrialCheck(name: "secure_enclave", result: .pass,
                                  detail: "\(origin), public key \(pub.prefix(16))…, \(touchIDState()), not signed in a quiet run")
            }
            let message = Data("chloe trial \(Date())".utf8)
            let signature = try key.signature(for: message)
            guard key.publicKey.isValidSignature(signature, for: message) else {
                return TrialCheck(name: "secure_enclave", result: .fail, detail: "\(origin), signature did not verify")
            }
            return TrialCheck(name: "secure_enclave", result: .pass, detail: "\(origin), signed with Touch ID and verified")
        } catch {
            return TrialCheck(name: "secure_enclave", result: .fail, detail: "\(error), \(touchIDState())")
        }
    }

    /// Whether Touch ID can be used right now. Asking shows no prompt.
    private static func touchIDState() -> String {
        var error: NSError?
        if LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            return "Touch ID available"
        }
        return "Touch ID not available (\(error?.localizedDescription ?? "no reason given"))"
    }
}
