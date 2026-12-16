import AppKit

/// `--self-check`: print what the running bundle looks like to the system, then quit.
/// Used by the bundle script to confirm the installed app without anyone looking at it.
enum SelfCheck {
    @MainActor
    static func report(window: NSWindow?) {
        let appearance = window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let facts: [String: String] = [
            "bundle_id": Bundle.main.bundleIdentifier ?? "",
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "window_appearance": appearance?.rawValue ?? "none",
            "icon_file": Bundle.main.url(forResource: "AppIcon", withExtension: "icns") == nil ? "missing" : "present",
            "avatar": BundleImages.avatar == nil ? "missing" : "present",
        ]
        let data = try? JSONSerialization.data(withJSONObject: facts, options: [.sortedKeys])
        print(String(decoding: data ?? Data(), as: UTF8.self))
    }
}
