import AppKit
import FleetModel
import FleetUI
import SwiftUI

/// The line along the top of the focused pane, in the real board window off screen: yellow on
/// a quick card, purple on a focus card, the accent on a card with no effort, and a sweeping
/// loading bar while an action runs on the card, which stops when the action ends. A card opened
/// from the list keeps its line, dimmed. The sidebar's Quick icon is yellow too. Pictures of each state go to `folder`.
@MainActor
struct EffortLineCheck {
    let folder: URL

    func run(into report: inout CheckReport) async throws {
        let rig = try await NativeRig(web: false)
        defer { rig.stop() }
        let model = rig.model
        let window = rig.native.window
        try rig.sandbox.dropCard(id: "line-quick", title: "A quick card", extra: ["effort": "quick", "choices": ["Yes", "No"]])
        try rig.sandbox.dropCard(id: "line-focus", title: "A focus card", extra: ["effort": "focus"])
        try rig.sandbox.dropCard(id: "line-plain", title: "A card with no effort", extra: ["effort": NSNull()])
        await rig.feed.refresh()
        try await waitUntil("the three cards") {
            ["line-quick", "line-focus", "line-plain"].allSatisfy { model.lists?.card($0) != nil }
        }

        let quick = Pixels.rgb(.systemYellow), focus = Pixels.rgb(.systemPurple), accent = Pixels.rgb(.controlAccentColor)
        var quickRow = 0
        // Purple left of the detail in Everything, where no row has a badge: the sidebar's Focus icon.
        var purpleOutsideQuest = 0
        // The top of the detail pane in each state, stacked into one picture.
        var strip = CGRect.zero
        var states: [CGImage] = []
        let cases: [(id: String, name: String, effort: Effort?, color: [Int], says: String)] = [
            ("line-quick", "quick", .quick, quick, "on a quick card is yellow"),
            ("line-focus", "focus", .focus, focus, "on a focus card is purple"),
            ("line-plain", "none", nil, accent, "on a card with no effort is the accent"),
        ]
        for (id, name, effort, color, says) in cases {
            model.open(card: id)
            rig.render()
            try await Task.sleep(for: .milliseconds(300))
            let picture = try Pixels(Snapshot.image(window))
            try Snapshot.write(picture.image, to: folder.appending(path: "line-\(name).png"))
            let line = picture.longestRun(of: color)
            if effort == .quick {
                quickRow = line.row
                strip = CGRect(x: line.start, y: max(0, line.row - 10), width: line.length, height: 40)
            }
            if let crop = picture.image.cropping(to: strip) { states.append(crop) }
            report.expect(model.focus == .detail && model.edgeLook == EdgeLook(effort: effort) && line.length > 200,
                          "the line \(says)",
                          "longest run of that color: \(line.length) px on row \(line.row)")
            if effort == nil {
                purpleOutsideQuest = picture.count(of: focus, left: Int(strip.minX))
                // The sidebar is left of the detail, and with the plain line on screen the only
                // yellow in it is the Quick icon.
                let icon = picture.count(of: quick, left: Int(240 * picture.scale(window)))
                report.expect(icon > 20, "the sidebar's Quick icon is yellow", "\(icon) yellow pixels in the sidebar")
            }
        }

        // The user opens a card with a click on its row, which selects it through the list's
        // selection (model.select) and leaves the keyboard on the list (Dec 10: no line showed).
        // The detail still shows the card's effort color, dimmed. Clicks played into the check
        // window do not reach the list, since it never becomes key off screen.
        model.perform(.focusList)
        for (id, name, color) in [("line-quick", "quick", quick), ("line-focus", "focus", focus)] {
            model.select(.card(id))
            rig.render()
            try await Task.sleep(for: .milliseconds(300))
            let picture = try Pixels(Snapshot.image(window))
            try Snapshot.write(picture.image, to: folder.appending(path: "line-\(name)-clicked.png"))
            let ground = picture.pixel(x: Int(strip.midX), y: quickRow + 8)
            let dimmed = zip(color, ground).map { Int((Double($0) * Palette.edgeDimmed + Double($1) * (1 - Palette.edgeDimmed)).rounded()) }
            let line = picture.longestRun(of: dimmed)
            report.expect(model.focus == .list && line.length > 200 && abs(line.row - quickRow) <= 2,
                          "opening the \(name) card from the list shows its line, dimmed, while the list keeps the keyboard",
                          "keyboard on \(model.focus), longest run of the dimmed color: \(line.length) px on row \(line.row) (the line is on row \(quickRow))")
        }

        // In the Quest log the line is the Quest log icon's color (the accent) on any card, and the
        // rows have no number badges, which were purple.
        model.show(.quest)
        let questCards = model.sections.flatMap(\.rows).compactMap { row -> String? in
            if case .quest(let q) = row, !q.cleared { q.cardID } else { nil }
        }
        let questCard = questCards.first { model.lists?.card($0)?.effort == .known(.quick) || model.lists?.card($0)?.effort == .known(.focus) }
        model.select(.card(questCard ?? "line-quick"))
        model.perform(.focusDetail)
        rig.render()
        try await Task.sleep(for: .milliseconds(300))
        let quest = try Pixels(Snapshot.image(window))
        try Snapshot.write(quest.image, to: folder.appending(path: "line-quest.png"))
        let questLine = quest.longestRun(of: accent)
        let badges = quest.count(of: focus, left: Int(strip.minX)) - purpleOutsideQuest
        report.expect(model.focus == .detail && questCard != nil && questLine.length > 200 && abs(questLine.row - quickRow) <= 2,
                      "in the Quest log the line on a quick or focus card is the Quest log icon's color",
                      "card \(questCard ?? "none") of \(questCards.count) open items, longest accent run \(questLine.length) px on row \(questLine.row)")
        report.expect(questCards.count > 0 && badges == 0, "Quest log rows show no number badges",
                      "\(badges) more purple pixels left of the card than in Everything, for \(questCards.count) open items")

        // An action that takes 4 s on the quick card: the line sweeps, then goes solid again.
        model.open(card: "line-quick")
        rig.render()
        try await Task.sleep(for: .milliseconds(300))
        let idleCPU = try await mainThreadCPU(for: .milliseconds(500))
        let original = model.actions.runner
        model.actions.runner = { action, id in
            try? await Task.sleep(for: .milliseconds(4000))
            return await original(action, id)
        }
        let choosing = Task { await model.actions.run(.choose("No"), on: "line-quick") }
        try await waitUntil("the choice runs", timeout: .seconds(2)) { model.edgeLook.working }
        rig.render()
        try await Task.sleep(for: .milliseconds(150))
        var strips: Set<Data> = []
        for i in 0..<6 {
            let picture = try Pixels(Snapshot.image(window))
            if i < 3, let crop = picture.image.cropping(to: strip) { states.append(crop) }
            strips.insert(picture.rows(quickRow - 3, quickRow + 3))
            try await Task.sleep(for: .milliseconds(110))
        }
        let sweepCPU = try await mainThreadCPU(for: .milliseconds(500))
        // A board fetch while the bar sweeps redraws the pane, and must not restart the sweep.
        let sweep = { Self.sweepView(in: window.contentView)?.layer?.sublayers?.last?.animation(forKey: "sweep") }
        let before = sweep()
        await rig.feed.refresh()
        rig.render()
        report.expect(before != nil && sweep() === before, "a board fetch while it sweeps does not restart the sweep",
                      before == nil ? "no sweep animation found" : "the same animation before and after the fetch: \(sweep() === before)")
        report.expect(model.edgeLook == EdgeLook(effort: .quick, working: true) && strips.count >= 3,
                      "the line sweeps as a loading bar while an action runs on the card",
                      "\(strips.count) different pictures of the line out of 6")
        // The sweep is one repeating animation: the main thread does about what it does idle.
        report.expect(sweepCPU - idleCPU < .milliseconds(20), "the sweep costs the main thread next to nothing",
                      "main thread CPU in 0.5 s: \(idleCPU.ms) ms idle, \(sweepCPU.ms) ms while sweeping")

        await choosing.value
        model.actions.runner = original
        try await waitUntil("the choice ends", timeout: .seconds(5)) { !model.edgeLook.working }
        rig.render()
        try await Task.sleep(for: .milliseconds(300))
        let first = try Pixels(Snapshot.image(window))
        try await Task.sleep(for: .milliseconds(400))
        let second = try Pixels(Snapshot.image(window))
        if let crop = second.image.cropping(to: strip), let stacked = Self.stack(states + [crop]) {
            try Snapshot.write(stacked, to: folder.appending(path: "line-states.png"))
        }
        report.expect(first.rows(quickRow - 3, quickRow + 3) == second.rows(quickRow - 3, quickRow + 3) && second.longestRun(of: quick).length > 200,
                      "the line stops and is solid yellow again when the action ends",
                      "longest yellow run \(second.longestRun(of: quick).length) px, the line unchanged over 0.4 s")

        try await reduceMotion(into: &report)
    }

    /// With Reduce Motion the bar pulses in place: it changes over time and never sweeps.
    private func reduceMotion(into report: inout CheckReport) async throws {
        let size = NSSize(width: 400, height: 24)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30_000, y: -30_000), size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: ZStack(alignment: .top) {
            Color(white: 0.16)
            LoadingBar(color: Palette.quick, calm: true).frame(height: 2)
        }.frame(width: size.width, height: size.height))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(200))
        var pictures: Set<Data> = []
        var evenAcross = true
        for i in 0..<6 {
            let picture = try Pixels(Snapshot.image(window))
            if i == 2 { try Snapshot.write(picture.image, to: folder.appending(path: "line-working-reduce-motion.png")) }
            pictures.insert(picture.rows(0, 4))
            // A pulse lights the whole track evenly: its left and right ends match.
            evenAcross = evenAcross && picture.pixel(x: 20, y: 1) == picture.pixel(x: picture.width - 20, y: 1)
            try await Task.sleep(for: .milliseconds(200))
        }
        report.expect(pictures.count >= 2 && evenAcross, "with Reduce Motion the bar pulses in place",
                      "\(pictures.count) different pictures out of 6, the track even end to end: \(evenAcross)")
    }

    private static func sweepView(in view: NSView?) -> SweepView? {
        guard let view else { return nil }
        if let found = view as? SweepView { return found }
        for child in view.subviews { if let found = sweepView(in: child) { return found } }
        return nil
    }

    /// The strips one under another at twice their size, on a grey ground with gaps between.
    private static func stack(_ strips: [CGImage]) -> CGImage? {
        guard let first = strips.first else { return nil }
        let w = first.width * 2, h = first.height * 2, gap = 8
        let total = strips.count * (h + gap) - gap
        guard let ctx = CGContext(data: nil, width: w, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(gray: 0.45, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: total))
        for (i, strip) in strips.enumerated() {
            ctx.draw(strip, in: CGRect(x: 0, y: total - (i + 1) * h - i * gap, width: w, height: h))
        }
        return ctx.makeImage()
    }

    /// CPU time the main thread used over `duration` while the run loop goes on, the lower of
    /// two tries, so a busy Mac does not make it look worse than it is.
    private func mainThreadCPU(for duration: Duration) async throws -> Duration {
        var best = Duration.seconds(60)
        for _ in 0..<2 {
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            try await Task.sleep(for: duration)
            best = min(best, .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)))
        }
        return best
    }
}

private extension Duration {
    var ms: Int { Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000) }
}

/// A window picture redrawn in sRGB, so its pixels compare with the system colors.
@MainActor
private struct Pixels {
    let image: CGImage
    let width: Int, height: Int
    private let bytes: [UInt8]

    init(_ source: CGImage) throws {
        let w = source.width, h = source.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let redrawn: CGImage? = data.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        guard let redrawn else { throw CheckError.timedOut("an sRGB copy of the picture") }
        width = w
        height = h
        bytes = data
        image = redrawn
    }

    /// A system color as the dark window draws it, in sRGB 0 to 255.
    static func rgb(_ color: NSColor) -> [Int] {
        var out = [0, 0, 0]
        NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance {
            if let c = color.usingColorSpace(.sRGB) {
                out = [c.redComponent, c.greenComponent, c.blueComponent].map { Int(($0 * 255).rounded()) }
            }
        }
        return out
    }

    func scale(_ window: NSWindow) -> CGFloat { CGFloat(width) / window.frame.width }

    /// Row 0 is the top, as the picture shows.
    func pixel(x: Int, y: Int) -> [Int] {
        let i = (y * width + x) * 4
        return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
    }

    private func near(_ x: Int, _ y: Int, _ color: [Int]) -> Bool {
        let p = pixel(x: x, y: y)
        return abs(p[0] - color[0]) < 40 && abs(p[1] - color[1]) < 40 && abs(p[2] - color[2]) < 40
    }

    /// The longest unbroken horizontal run of pixels close to `color`, and its row.
    func longestRun(of color: [Int]) -> (length: Int, row: Int, start: Int) {
        var best = (length: 0, row: 0, start: 0)
        for y in 0..<height {
            var run = 0
            for x in 0..<width {
                run = near(x, y, color) ? run + 1 : 0
                if run > best.length { best = (run, y, x - run + 1) }
            }
        }
        return best
    }

    /// Pixels close to `color` left of column `left`.
    func count(of color: [Int], left: Int) -> Int {
        var n = 0
        for y in 0..<height { for x in 0..<min(left, width) where near(x, y, color) { n += 1 } }
        return n
    }

    /// The raw pixels of rows `from` to `to`, to compare one strip across pictures.
    func rows(_ from: Int, _ to: Int) -> Data {
        let top = max(0, from), bottom = min(height - 1, to)
        guard top <= bottom else { return Data() }
        return Data(bytes[(top * width * 4)..<((bottom + 1) * width * 4)])
    }
}
