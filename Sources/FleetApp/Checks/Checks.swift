import AppKit
import FleetAPI
import Foundation
import Sandbox

/// Headless checks: `Fleet --check <name>`. Each starts its own sandbox copy of the board
/// server, works off screen, prints one line per result and quits with status 0 when all pass.
/// None of them asks for a permission or posts a real notification.
@MainActor
enum Checks {
    /// A check never outlives the script that started it, and never runs past this.
    static let limit: Duration = .seconds(300)

    static func run(_ name: String, config: AppConfig) {
        quitWhenOrphaned()
        Task {
            var report = CheckReport()
            do {
                switch name {
                case "store": try await StoreCheck().run(into: &report)
                case "notify": try await NotifyCheck().run(into: &report)
                case "menubar": try await MenuBarCheck().run(into: &report)
                case "status-item": try await StatusItemCheck().run(into: &report)
                case "bad-records": try await BadRecordsCheck().run(into: &report)
                case "text-size": try await TextSizeCheck().run(into: &report)
                case "card-rewrite": try await CardRewriteCheck().run(into: &report)
                case "draft-sync": try await DraftSyncCheck().run(into: &report)
                case "sound-log": try await SoundLogCheck().run(into: &report)
                case "tell-chloe-panel": try await TellChloePanelCheck().run(into: &report)
                case "real-card-scroll": try await RealCardScrollCheck().run(into: &report)
                case "quick": try await QuickCheck().run(into: &report)
                case "approval-key": try ApprovalKeyCheck().run(into: &report)
                case "native-parity": try await NativeParityCheck().run(into: &report)
                case "native-keys": try await NativeKeysCheck().run(into: &report)
                case "projects": try await ProjectsCheck().run(into: &report)
                case "search": try await SearchCheck().run(into: &report)
                case "help": try await HelpCheck().run(into: &report)
                case "settings": try await SettingsCheck().run(into: &report)
                case "dots": try await DotsCheck().run(into: &report)
                case "activity": try await ActivityCheck().run(into: &report)
                case "effort-line": try await EffortLineCheck(folder: Sandbox.defaultRepo.appending(path: ".build/effort-line")).run(into: &report)
                case "beeps": try await BeepCheck().run(into: &report)
                case "stop": try await StopCheck().run(into: &report)
                case "layout": try await LayoutCheck().run(into: &report)
                case "wide-table": try await WideTableCheck().run(into: &report)
                case "links": try await LinksCheck().run(into: &report)
                case "chat-scroll": try await ChatScrollCheck().run(into: &report)
                case "meeting-alerts": try await MeetingAlertsCheck().run(into: &report)
                case "prep-banner": try await PrepBannerCheck().run(into: &report)
                case "list-clipping": try await ListClippingCheck().run(into: &report)
                case "bell": try await BellCheck().run(into: &report)
                case "rerender-settles": try await RerenderSettlesCheck().run(into: &report)
                case "citations": try await CitationsCheck().run(into: &report)
                case "main-thread-cost": try await MainThreadCostCheck().run(into: &report)
                case "choice-hang": try await ChoiceHangCheck().run(into: &report)
                case "hang-report": try await HangReportCheck().run(into: &report)
                case "projects-web": try await ProjectsWebCheck(folder: Sandbox.defaultRepo.appending(path: "docs/screens")).run(into: &report)
                case "cold-launch": try await ColdLaunch(endpoint: config.endpoint).run(into: &report)
                case "native-actions": try await NativeActionsCheck().run(into: &report)
                case "native-live": try await NativeLiveCheck().run(into: &report)
                case "native-speed": try await NativeSpeedCheck(resultsFolder: Sandbox.defaultRepo.appending(path: "bench/results")).run(into: &report)
                case "screens": try await ScreensCheck(folder: Sandbox.defaultRepo.appending(path: "docs/screens/glass")).run(into: &report)
                case "live-screens": try await LiveScreensCheck().run(into: &report)
                case "native-shots": try await NativeShotsCheck(folder: Sandbox.defaultRepo.appending(path: "docs/screens")).run(into: &report)
                default: report.fail("check", "no check named \(name)")
                }
            } catch {
                report.fail("check", "stopped early: \(error)")
            }
            report.print()
            exit(report.passed ? 0 : 1)
        }
    }
}

extension Checks {
    /// Quits when the parent shell goes away (the script was stopped) or the time limit passes,
    /// so a check copy of the app is never left running next to the user's.
    static func quitWhenOrphaned() {
        let parent = getppid()
        let limit = Self.limit
        let deadline = ContinuousClock.now + limit
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 0.5)
                if getppid() != parent {
                    exit(3)
                }
                if ContinuousClock.now > deadline {
                    print("FAIL  check: still running after \(limit), quitting")
                    exit(4)
                }
            }
        }
    }
}

struct CheckReport {
    private(set) var lines: [(name: String, pass: Bool, detail: String)] = []
    var passed: Bool { !lines.isEmpty && lines.allSatisfy(\.pass) }

    mutating func pass(_ name: String, _ detail: String) { lines.append((name, true, detail)) }
    mutating func fail(_ name: String, _ detail: String) { lines.append((name, false, detail)) }
    mutating func expect(_ ok: Bool, _ name: String, _ detail: String) {
        ok ? pass(name, detail) : fail(name, detail)
    }

    func print() {
        for line in lines {
            Swift.print("\(line.pass ? "PASS" : "FAIL")  \(line.name): \(line.detail)")
        }
        Swift.print("\(lines.filter(\.pass).count) of \(lines.count) passed")
    }
}

/// Polls until `condition` holds, or throws after `timeout`.
@MainActor
func waitUntil(_ what: String, timeout: Duration = .seconds(10), _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(25))
    }
    throw CheckError.timedOut(what)
}

enum CheckError: Error {
    case timedOut(String)
    /// Something a check needs to go on is not there. The run fails with its name.
    case missing(String)
}

/// The value, or a failed run naming what is missing.
func need<T>(_ value: T?, _ what: String) throws -> T {
    guard let value else { throw CheckError.missing(what) }
    return value
}

extension BoardEndpoint {
    static func sandbox(_ sandbox: Sandbox) -> BoardEndpoint {
        BoardEndpoint(baseURL: sandbox.url, tokenFile: sandbox.tokenFile)
    }
}

extension UserDefaults {
    /// The checks' own defaults domain, emptied unless `keep`, so they never read or change the app's own settings.
    static func scratch(keep: Bool = false) -> UserDefaults {
        let name = "chloe-checks"
        let defaults = UserDefaults(suiteName: name)!
        if !keep { defaults.removePersistentDomain(forName: name) }
        return defaults
    }
}
