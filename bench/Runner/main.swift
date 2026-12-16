import AppKit
import Foundation

/// Measures the web board's four latency numbers in a WKWebView against a sandbox copy of the
/// board server, prints the median and 95th percentile of each, and saves the results.
///
///   fleet-bench [--runs N] [--cold-runs N] [--out FILE]
///
/// `fleet-bench --page URL` instead serves the web board to the app's parity checks (PageDriver).
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if let i = CommandLine.arguments.firstIndex(of: "--page"), i + 1 < CommandLine.arguments.count,
   let url = URL(string: CommandLine.arguments[i + 1]) {
    Task { @MainActor in
        await PageDriver.run(url: url)
        exit(0)
    }
    app.run()
}
let options = Options(CommandLine.arguments)
Task { @MainActor in
    do {
        let results = try await WebBaseline(options: options).run()
        print(results.table())
        try results.save(to: options.out)
        print("saved \(options.out.path)")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("bench failed: \(error)\n".utf8))
        exit(1)
    }
}
app.run()
