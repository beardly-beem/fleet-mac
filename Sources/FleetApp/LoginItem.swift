import Foundation
import ServiceManagement

/// Starts Chloe at login: the system login item service, or a launch agent in
/// ~/Library/LaunchAgents when the service refuses an ad hoc signed app.
@MainActor
protocol LoginItem {
    /// Turns starting at login on or off. Returns how it is done, for the Settings window.
    func set(_ on: Bool) throws -> String
}

@MainActor
struct SystemLoginItem: LoginItem {
    static let label = "com.kadebeem.chloe.login"
    var agentFile: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/LaunchAgents/\(label).plist")
    var executable: URL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])

    func set(_ on: Bool) throws -> String {
        let service = SMAppService.mainApp
        if on {
            do {
                try service.register()
                try? FileManager.default.removeItem(at: agentFile)
                return service.status == .requiresApproval
                    ? "Waiting for your approval in System Settings > General > Login Items."
                    : "Starts at login (login item)."
            } catch {
                try Self.agent(executable).write(to: agentFile)
                return "Starts at login (launch agent, because the login item service said: \(error.localizedDescription))."
            }
        }
        try? service.unregister()
        if FileManager.default.fileExists(atPath: agentFile.path) { try FileManager.default.removeItem(at: agentFile) }
        return "Does not start at login."
    }

    /// The launch agent: runs the app once at login, and never again if it quits.
    static func agent(_ executable: URL) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "Label": label,
            "ProgramArguments": [executable.path],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
        ], format: .xml, options: 0)
    }
}
