import AppKit
import FleetUI

/// Shows the sidebar's key hints while Command is held, as macOS menus hint their keys. They
/// wait a moment first, so a quick Cmd+key never flashes them, and any key or letting go of
/// Command hides them.
@MainActor
final class KeyHints {
    static let delay: Duration = .milliseconds(600)
    private weak var model: BoardModel?
    private weak var window: NSWindow?
    private var monitor: Any?
    private var pending: Task<Void, Never>?

    init(model: BoardModel, window: NSWindow) {
        self.model = model
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        cancel()
    }

    func handle(_ event: NSEvent) {
        let commandAlone = event.type == .flagsChanged
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        guard commandAlone, event.window === window else { return cancel() }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            guard !Task.isCancelled else { return }
            self?.model?.showingKeyHints = true
        }
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        if model?.showingKeyHints == true { model?.showingKeyHints = false }
    }
}
