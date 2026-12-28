import Darwin
import Foundation

/// Watches the main thread from a background thread. Every half second it queues a ping on the
/// main queue. When a ping has waited longer than `limit`, it writes one report for that hang:
/// the main thread's stack, the app's version and commit, where the user was and the last things
/// the app did. A healthy app pays one tiny main-queue block every half second.
final class HangWatchdog: @unchecked Sendable {
    /// What the app was showing, as of the main thread's last answer.
    var place: @MainActor () -> String = { "" }

    private let folder: URL
    private let limit: Duration
    private let keep: Int
    private let mainThread: thread_act_t
    private let lock = NSLock()
    private var sentAt: ContinuousClock.Instant?
    private var reported = false
    private var lastPlace = ""
    private var trail: [String] = []
    private var stopped = false

    /// Starts watching. Call it on the main thread.
    @MainActor
    init(folder: URL, limit: Duration = .seconds(2), keep: Int = 20) {
        self.folder = folder
        self.limit = limit
        self.keep = keep
        mainThread = mach_thread_self()
        let thread = Thread { [weak self] in
            while let self, !self.lock.withLock({ self.stopped }) {
                self.tick()
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        thread.name = "chloe.hang-watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    /// Stops the background thread. The app's own watchdog runs for its whole life.
    func stop() {
        lock.withLock { stopped = true }
    }

    /// The default place: Application Support/<bundle id>/hangs.
    static var standardFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: Bundle.main.bundleIdentifier ?? "Chloe").appending(path: "hangs")
    }

    /// Remembers one thing the app did (a poll, an action, a view change), for the next report.
    func note(_ line: String) {
        let stamped = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(line)"
        lock.withLock {
            trail.append(stamped)
            if trail.count > 12 { trail.removeFirst(trail.count - 12) }
        }
    }

    private func tick() {
        let now = ContinuousClock.now
        let waiting: ContinuousClock.Instant? = lock.withLock {
            if let sentAt { return sentAt }
            sentAt = now
            return nil
        }
        guard let waiting else {
            DispatchQueue.main.async { [self] in
                let place = MainActor.assumeIsolated { self.place() }
                lock.withLock { sentAt = nil; reported = false; lastPlace = place }
            }
            return
        }
        let stalled = now - waiting
        let report = lock.withLock { () -> Bool in
            guard stalled > limit, !reported else { return false }
            reported = true
            return true
        }
        if report { write(stalled: stalled) }
    }

    private func write(stalled: Duration) {
        let frames = Self.stack(of: mainThread)
        let (place, trail) = lock.withLock { (lastPlace, self.trail) }
        let info = Bundle.main.infoDictionary ?? [:]
        var text = """
        Chloe main thread not answering for \(stalled.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))
        Time: \(Date().formatted(.iso8601))
        Version: \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))
        Commit: \(info["ChloeCommit"] as? String ?? "unknown")
        Place: \(place.isEmpty ? "unknown" : place)

        Last actions and polls:

        """
        text += trail.isEmpty ? "  none\n" : trail.map { "  \($0)\n" }.joined()
        text += "\nMain thread stack:\n"
        text += frames.isEmpty ? "  could not read the main thread\n" : Self.symbols(frames).joined(separator: "\n") + "\n"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = Date().formatted(.iso8601.year().month().day().dateTimeSeparator(.standard).time(includingFractionalSeconds: false).timeSeparator(.omitted))
            try text.write(to: folder.appending(path: "\(name).txt"), atomically: true, encoding: .utf8)
            prune()
        } catch {
            print("could not write a hang report to \(folder.path): \(error)")
        }
    }

    /// Keeps the newest `keep` reports.
    private func prune() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let reports = files.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in reports.dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
    }

    /// The return addresses on `thread`'s stack, read by walking its frame pointers while it is
    /// stopped. Nothing is allocated while it is stopped, since it may hold the allocator's lock.
    static func stack(of thread: thread_act_t, depth: Int = 128) -> [UInt] {
        let buffer = UnsafeMutablePointer<UInt>.allocate(capacity: depth)
        defer { buffer.deallocate() }
        guard thread_suspend(thread) == KERN_SUCCESS else { return [] }
        var count = 0
        var state = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let got = withUnsafeMutablePointer(to: &state) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(thread, ARM_THREAD_STATE64, $0, &size) }
        }
        if got == KERN_SUCCESS {
            buffer[0] = UInt(state.__pc)
            buffer[1] = UInt(state.__lr)
            count = 2
            var fp = UInt(state.__fp)
            var pair: (UInt, UInt) = (0, 0)
            while count < depth, fp != 0, fp % 8 == 0 {
                var read: vm_size_t = 0
                let ok = withUnsafeMutablePointer(to: &pair) {
                    vm_read_overwrite(mach_task_self_, vm_address_t(fp), vm_size_t(16), vm_address_t(UInt(bitPattern: $0)), &read)
                }
                guard ok == KERN_SUCCESS, read == 16, pair.1 != 0 else { break }
                buffer[count] = pair.1
                count += 1
                guard pair.0 > fp else { break }
                fp = pair.0
            }
        }
        thread_resume(thread)
        return Array(UnsafeBufferPointer(start: buffer, count: count))
    }

    /// One line a frame: image, address, symbol and offset, with Swift names demangled.
    static func symbols(_ frames: [UInt]) -> [String] {
        frames.enumerated().map { index, address in
            var info = Dl_info()
            let number = String(index).padding(toLength: 3, withPad: " ", startingAt: 0)
            guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else {
                return "  \(number) ?  0x\(String(address, radix: 16))"
            }
            let image = info.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?"
            let base = UInt(bitPattern: info.dli_fbase)
            var line = "  \(number) \(image)  0x\(String(address, radix: 16)) (image base 0x\(String(base, radix: 16)))"
            if let name = info.dli_sname {
                let offset = address - UInt(bitPattern: info.dli_saddr)
                line += "  \(demangle(String(cString: name))) + \(offset)"
            }
            return line
        }
    }

    private typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
    private static let swiftDemangle: Demangle? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle").map { unsafeBitCast($0, to: Demangle.self) }

    private static func demangle(_ name: String) -> String {
        guard let swiftDemangle, let out = swiftDemangle(name, name.utf8.count, nil, nil, 0) else { return name }
        defer { free(out) }
        return String(cString: out)
    }
}
