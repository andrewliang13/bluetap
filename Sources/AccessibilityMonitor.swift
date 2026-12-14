import AppKit
import ApplicationServices

/// Monitor the running executable, even if the user grants access while the
/// picker is visible or while another application is frontmost.
final class AccessibilityMonitor {
    private let check: () -> Bool
    private let notifications: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private let interval: TimeInterval
    private(set) var granted: Bool
    var onChange: ((Bool) -> Void)?

    init(check: @escaping () -> Bool = AXIsProcessTrusted,
         notifications: NotificationCenter = .default, interval: TimeInterval = 0.25) {
        self.check = check
        self.notifications = notifications
        self.interval = interval
        granted = check()
    }

    func start() {
        guard timer == nil else { return }
        for event in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(notifications.addObserver(forName: event, object: nil, queue: .main) {
                [weak self] _ in self?.refresh()
            })
        }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    @discardableResult
    func refresh() -> Bool {
        let current = check()
        if current != granted {
            granted = current
            onChange?(current)
        }
        return current
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        observers.forEach { notifications.removeObserver($0) }
        observers.removeAll()
    }

    deinit { stop() }
}
