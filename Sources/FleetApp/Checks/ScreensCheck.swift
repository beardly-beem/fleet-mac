import AppKit
import FleetModel
import FleetUI
import Sandbox

/// A picture of every screen of the app, for the user's sign-off on the look. Each window is drawn
/// far off every screen at the Mac's own scale and saved as `docs/screens/glass/<prefix>-<screen>.png`.
/// The prefix is `CHLOE_SHOTS_PREFIX` (default `after`). Off screen there is no desktop behind
/// the glass, so the blur shows only on a real screen.
@MainActor
struct ScreensCheck {
    let folder: URL
    var prefix = ProcessInfo.processInfo.environment["CHLOE_SHOTS_PREFIX"] ?? "after"

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        var saved: [String] = []

        func shoot(_ name: String, _ window: NSWindow) async throws {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            window.displayIfNeeded()
            try Snapshot.save(window, to: folder.appending(path: "\(prefix)-\(name).png"))
            saved.append(name)
        }

        for view in BoardView.allCases where view != .chat {
            model.show(view)
            try await shoot("view-\(view.rawValue)", rig.native.window)
        }
        try rig.sandbox.appendChat(["id": "c00000000010", "from": "user", "at": "2026-12-07T21:00:00Z",
                                    "text": "Build failed:\n```\nerror: type 'Palette' has no member 'fg'\n  230 |     Text(text).font(Fonts.body)\n      |                 ^\n```\nCan you look at **fx-big-brief** and ABC-1294?"])
        try rig.sandbox.appendChat(["id": "c00000000011", "from": "chloe", "at": "2026-12-07T21:01:00Z",
                                    "text": "Fixed in `Theme.swift`. The card is **fx-big-brief**:\n\n```\nswift build\n```"])
        try await waitUntil("the new chat lines") { rig.model.chat.count >= 2 && rig.model.chat.last?.text.hasPrefix("Fixed") == true }
        model.openChat()
        try await shoot("chat", rig.native.window)
        for id in ["fx-big-brief", "fx-email-new", "fx-choice-task"] {
            model.open(card: id)
            try await shoot("card-\(id)", rig.native.window)
        }
        model.show(.waiting)
        try await shoot("waiting", rig.native.window)
        model.openSearch()
        model.setSearchQuery("rollout")
        try await shoot("search", rig.native.window)
        model.closeSearch()
        model.showingHelp = true
        try await shoot("help", rig.native.window)
        model.showingHelp = false

        let settingsController = SettingsController(defaults: .scratch(), login: SettingsCheck.FakeLogin())
        let settings = SettingsWindow(controller: settingsController)
        settings.window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        settings.window.orderBack(nil)
        try await shoot("settings", settings.window)
        settings.window.orderOut(nil)

        let quick = QuickPanel { _, _ in }
        quick.model.opened()
        quick.model.text = "What is left today?"
        quick.panel.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        quick.panel.orderBack(nil)
        try await shoot("quick-command", quick.panel)
        quick.panel.orderOut(nil)

        report.expect(saved.count >= 13, "a picture of every screen",
                      "\(saved.count) in docs/screens/glass at the attached screens' scale: \(saved.joined(separator: ", "))")

        // This Mac's screens are 1x, so Retina is checked by drawing: the agent's 24 point avatar
        // drawn for a 2x screen must hold real detail, not a 1x picture blown up.
        if let avatar = BundleImages.avatar(points: 24) {
            let retina = Self.detail(Self.draw(avatar, pixels: 48))
            let upscaled = Self.detail(Self.draw(NSImage(cgImage: Self.draw(avatar, pixels: 24), size: NSSize(width: 24, height: 24)), pixels: 48))
            report.expect(retina > upscaled * 1.3, "\(AgentName.current)'s picture is sharp on Retina",
                          "drawn at 2x it has \(String(format: "%.1f", retina / upscaled))x the fine detail of a 1x picture scaled up")
        }
    }

    /// The image drawn into a square bitmap of `pixels` across.
    static func draw(_ image: NSImage, pixels: Int) -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    /// Mean difference between neighbouring pixels: how much fine detail a picture holds.
    static func detail(_ image: CGImage) -> Double {
        let rep = NSBitmapImageRep(cgImage: image)
        var total = 0.0, count = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 1..<rep.pixelsWide {
                guard let a = rep.colorAt(x: x, y: y), let b = rep.colorAt(x: x - 1, y: y) else { continue }
                total += abs(a.brightnessComponent - b.brightnessComponent)
                count += 1
            }
        }
        return count > 0 ? total / count : 0
    }
}
