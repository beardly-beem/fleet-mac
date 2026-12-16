import AppKit

// `--approval-key` prints the public key for the server to pin, then quits. No window, no prompt.
if CommandLine.arguments.contains("--approval-key") {
    do {
        print(#"{"board_approval_key": "\#(try ApprovalKey.standard.publicKeyBase64())"}"#)
        exit(0)
    } catch {
        print("could not create or load the approval key: \(error)")
        exit(1)
    }
}

// Tooltips show after 0.75 seconds, half of AppKit's 1.5. AppKit reads this once, when its
// tooltip manager starts, so it is registered before the app exists.
UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 750])

// Scroll bars show only while scrolling, over the content, in every scroll area. macOS would
// keep them always shown with a mouse plugged in or "Always" picked in System Settings, and a
// bar that is always shown takes 17 points from its column. The launch arguments are the one
// place that wins over both, and AppKit reads the style before the first scroll view exists.
UserDefaults.standard.setVolatileDomain(
    (UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)).merging(["AppleShowScrollBars": "WhenScrolling"]) { _, ours in ours },
    forName: UserDefaults.argumentDomain)

let delegate = AppDelegate(arguments: CommandLine.arguments)
let app = NSApplication.shared
app.delegate = delegate
app.run()
