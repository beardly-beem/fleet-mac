import CryptoKit
import FleetAPI
import FleetModel
import Foundation
import LocalAuthentication

/// The Secure Enclave key that approves sends. It needs the user's current Touch ID for every
/// signature: the key is bound to the enrolled fingerprints, and each signature gets a new
/// authentication context, so no earlier touch is reused.
///
/// CryptoKit hands the key out as an encrypted blob that only this Mac's Secure Enclave can
/// use. It lives in a plain file in the app's support folder, so a rebuilt or re-signed app
/// keeps it and no keychain entitlement is needed.
struct ApprovalKey: ApprovalSigner {
    let file: URL

    static let standard = ApprovalKey(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: Bundle.main.bundleIdentifier ?? "Chloe").appending(path: "approval-key.blob"))

    /// The public key, in the form the server pins: base64 of its DER (SubjectPublicKeyInfo).
    /// Creates the key on first use. Neither creating nor loading asks for Touch ID.
    func publicKeyBase64() throws -> String {
        try loadOrCreate(context: LAContext()).publicKey.derRepresentation.base64EncodedString()
    }

    /// Signs with a given context. A context with `interactionNotAllowed` fails instead of
    /// asking, which is how the headless check proves a signature needs Touch ID.
    func sign(_ message: Data, context: LAContext) throws -> Data {
        try loadOrCreate(context: context).signature(for: message).derRepresentation
    }

    /// A DER ECDSA P-256 signature over SHA-256 of `message`, after Touch ID shows `reason`.
    /// Runs off the main thread, since the Secure Enclave waits for the finger.
    func sign(_ message: Data, reason: String) async throws -> Data {
        try await Task.detached {
            let context = LAContext()
            context.localizedReason = reason
            do {
                return try sign(message, context: context)
            } catch {
                throw Self.refusal(for: error)
            }
        }.value
    }

    static func refusal(for error: any Error) -> ApprovalRefusal {
        let error = error as NSError
        let cancels = [LAError.userCancel, .systemCancel, .appCancel, .userFallback].map(\.rawValue)
        if error.domain == LAErrorDomain && cancels.contains(error.code) { return .touchIDCancelled }
        return .touchIDFailed(error.localizedDescription)
    }

    private func loadOrCreate(context: LAContext) throws -> SecureEnclave.P256.Signing.PrivateKey {
        if let blob = try? Data(contentsOf: file) {
            return try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: blob, authenticationContext: context)
        }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error)
        else {
            throw error!.takeRetainedValue() as Error
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access, authenticationContext: context)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.dataRepresentation.write(to: file, options: .atomic)
        return key
    }
}
