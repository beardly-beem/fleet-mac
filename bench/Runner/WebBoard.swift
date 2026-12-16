import AppKit
import WebKit

/// The web board in a WKWebView, driven through the page's benchmark hooks.
@MainActor
final class WebBoard {
    let view: WKWebView
    private let window: NSWindow

    /// A fresh page with its own empty data store, so every load is cold.
    init(url: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: config)
        // A window far off every screen, so nothing shows on the desktop.
        window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: 1280, height: 820),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.ignoresMouseEvents = true
        // WebKit would treat an off-screen window as hidden and slow the page down. This WebKit
        // setting (not public API) turns that check off, so the page runs as if on screen.
        let occlusion = Selector(("_setWindowOcclusionDetectionEnabled:"))
        if view.responds(to: occlusion) { view.perform(occlusion, with: nil) }
        window.orderBack(nil)
        view.load(URLRequest(url: url))
    }

    func resize(to size: NSSize) {
        window.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    func call(_ body: String, _ arguments: [String: any Sendable] = [:]) async throws -> Any? {
        try await view.callAsyncJavaScript(body, arguments: arguments, contentWorld: .page)
    }

    func number(_ body: String, _ arguments: [String: any Sendable] = [:]) async throws -> Double {
        guard let value = try await call(body, arguments) as? Double else { throw BenchError.badResult(body) }
        return value
    }

    /// Polls a page expression until it is true.
    func waitFor(_ expression: String, timeout: Duration = .seconds(30)) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if (try? await call("return Boolean(\(expression))") as? Bool) == true { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw BenchError.timedOut(expression)
    }

    /// Saves a picture of the page as PNG, at the screen's scale.
    func shot(to url: URL) async throws {
        let image = try await view.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw BenchError.badResult("snapshot")
        }
        try png.write(to: url)
    }

    /// Polls a page expression until it returns a number, then returns it.
    func waitForNumber(_ expression: String, timeout: Duration = .seconds(60)) async throws -> Double {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let value = try? await call("const h = window.__bench; return h ? \(expression) : null") as? Double {
                return value
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw BenchError.timedOut(expression)
    }
}
