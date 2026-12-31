import AppKit

/// One Fleet at a time: a second copy (a check build, another install) quits at launch, so
/// The user never gets two menu bar items or two quick command panels.
enum SingleInstance {
    /// The process id of another running app with this bundle id, if there is one.
    @MainActor
    static func otherCopy() -> pid_t? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let me = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first { $0.processIdentifier != me && !$0.isTerminated }?.processIdentifier
    }
}
