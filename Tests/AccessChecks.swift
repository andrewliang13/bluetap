import AppKit

/// Inject a permission source so the test never modifies the Mac's settings.
@main
enum AccessChecks {
    static func main() {
        var granted = false
        var changes = [Bool]()
        let notifications = NotificationCenter()
        let monitor = AccessibilityMonitor(check: { granted }, notifications: notifications)
        monitor.onChange = { changes.append($0) }
        monitor.start()
        monitor.start()
        precondition(!monitor.granted && changes.isEmpty)
        granted = true
        let start = ProcessInfo.processInfo.systemUptime
        while !monitor.granted && ProcessInfo.processInfo.systemUptime - start < 1 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        precondition(monitor.granted && changes == [true])
        granted = false
        notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        precondition(!monitor.granted && changes == [true, false])
        granted = true
        notifications.post(name: NSWindow.didBecomeKeyNotification, object: nil)
        precondition(monitor.granted && changes == [true, false, true])
        precondition(monitor.refresh() && changes.count == 3)
        granted = false
        precondition(!monitor.refresh() && changes == [true, false, true, false])
        monitor.stop()
        granted = true
        notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
        precondition(!monitor.granted && changes.count == 4)
        monitor.start()
        precondition(monitor.granted && changes.count == 5)
        monitor.stop()
        print("Simulated background grant in \(elapsed) ms. Passed activation, revocation, recheck, stop and restart checks.")
    }
}
