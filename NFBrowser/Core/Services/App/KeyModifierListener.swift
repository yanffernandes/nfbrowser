import SwiftUI

/// Local monitors see events for the whole app. A browser window should only
/// consume its own shortcuts and must release every callback when it closes.
final class KeyModifierListener: ObservableObject {
    @Published private(set) var modifierFlags = NSEvent.ModifierFlags([])
    weak var window: NSWindow?

    typealias KeyDownHandler = (NSEvent) -> Bool
    private var keyDownHandlers: [KeyDownHandler] = []
    private var monitor: Any?
    private var observations: [NSObjectProtocol] = []

    func start(in window: NSWindow?) {
        stop()
        self.window = window
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .flagsChanged {
                modifierFlags = event.modifierFlags
                return event
            }
            return handleKeyDown(event, keyWindow: NSApp.keyWindow) ? nil : event
        }
    }

    func registerKeyDownHandler(_ handler: @escaping KeyDownHandler) {
        keyDownHandlers.append(handler)
    }

    func handleKeyDown(_ event: NSEvent, keyWindow: NSWindow?) -> Bool {
        guard let window, window === keyWindow, event.window == nil || event.window === window else { return false }
        return keyDownHandlers.contains { $0(event) }
    }

    func observe(_ name: Notification.Name, using action: @escaping (Notification) -> Void) {
        let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: action)
        observations.append(observer)
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        for observer in observations {
            NotificationCenter.default.removeObserver(observer)
        }
        observations.removeAll()
        keyDownHandlers.removeAll()
        window = nil
    }

    deinit {
        stop()
    }
}
