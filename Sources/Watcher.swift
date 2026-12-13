import AppKit
import ScreenCaptureKit
import SwiftUI

/// All state transitions and presses happen on the main run loop. A stale
/// stream callback cannot arm the watcher or dispatch to a new selection.
final class Watcher: NSObject, ObservableObject, SCContentSharingPickerObserver {
    @Published private(set) var target: TargetWindow?
    @Published private(set) var active = false
    @Published private(set) var picking = false
    @Published private(set) var permission = AXIsProcessTrusted()
    @Published private(set) var note = "Choose the window you want to watch."
    @Published private(set) var count = 0
    @Published private(set) var last = ""
    @Published private(set) var ready = false
    @Published var send = true
    @Published var accept = true
    @Published var shortcut = false
    private var feed: WindowFeed?
    private var gate = ClickGate()
    private var lastBounds: CGRect?
    private var ticker: Timer?
    private var checkPermissionAt: TimeInterval = 0
    private var checkBoundsAt: TimeInterval = 0
    private var checkReplacementAt: TimeInterval = 0
    private var previousControl: AXUIElement?
    private var uncertain = false
    private var hiddenSince: TimeInterval?
    private var retryTime: TimeInterval = 0
    private let picker = SCContentSharingPicker.shared
    var changed: (() -> Void)?
    var show: (() -> Void)?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var canStart: Bool { permission && target != nil && ready && (send || accept) && !picking }

    override init() {
        super.init()
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.allowsChangingSelectedContent = false
        if let id = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [id] }
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        setTimer()
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            nc.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(suspend),
                           name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    }

    private func setTimer() {
        ticker?.invalidate()
        let interval = active ? 0.020 : target == nil ? 0.75 : 0.12
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    @objc private func suspend() {
        DispatchQueue.main.async { [weak self] in
            self?.stop("Stopped when the Mac locked or went to sleep.")
        }
    }
    func shutDown() {
        stop()
        ticker?.invalidate()
        picker.remove(self)
        picker.isActive = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    func choose() {
        guard !active, !picking else { return }
        stop("Pick one window in the macOS window picker.")
        picking = true
        picker.present(using: .window)
    }
    func practice() {
        guard !active, !picking, target == nil else { return }
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BlueTap Practice.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] app, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.active, self.target == nil else { return }
                self.update(app == nil ? "Couldn’t open the practice window." : "Choose BlueTap Practice to try both buttons locally.")
            }
        }
    }
    func allow() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    func start() {
        guard canStart, AXIsProcessTrusted() else { return }
        count = 0
        last = ""
        gate = ClickGate()
        retryTime = 0
        previousControl = nil
        uncertain = false
        active = true
        checkBoundsAt = 0
        setTimer()
        note = "Watching for a matching button."
        changed?()
    }
    func stop(_ message: String = "Stopped. Choose a window to start again.") {
        active = false
        picking = false
        ready = false
        let old = feed
        feed = nil
        old?.stop()
        target = nil
        gate = ClickGate()
        lastBounds = nil
        hiddenSince = nil
        previousControl = nil
        uncertain = false
        setTimer()
        note = message
        changed?()
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard self?.picking == true else { return }
            self?.stop("Choose the window you want to watch.")
            self?.show?()
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard self?.picking == true else { return }
            self?.stop("Window picker failed. " + error.localizedDescription)
            self?.show?()
        }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                              for stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // A selection is never an instruction to turn on clicking.
            guard self.picking, stream == nil else {
                self.stop("Selection changed. Choose the window again.")
                return
            }
            self.picking = false
            self.show?()
            guard let target = TargetWindow(filter) else {
                self.stop("Choose just one window in another app.")
                return
            }
            self.target = target
            self.count = 0
            self.last = ""
            self.note = "Checking the selected window…"
            let feed = WindowFeed(target: target)
            self.feed = feed
            self.checkBoundsAt = 0
            self.setTimer()
            feed.onResult = { [weak self, weak feed] scan in
                guard let self, let feed, self.feed === feed else { return }
                self.evaluate(scan)
            }
            feed.onInterrupted = { [weak self, weak feed] message in
                guard let self, let feed, self.feed === feed else { return }
                self.gate.interrupt()
                self.retryTime = 0
                self.ready = false
                self.update(message)
            }
            feed.onEnd = { [weak self, weak feed] message in
                guard let self, let feed, self.feed === feed else { return }
                self.stop(message)
            }
            do { try feed.start(filter) }
            catch { self.stop("Couldn’t start sharing. " + error.localizedDescription) }
            self.changed?()
        }
    }

    private func tick() {
        let time = now
        if time >= checkPermissionAt {
            checkPermissionAt = time + 0.60
            let allowed = AXIsProcessTrusted()
            if allowed != permission { permission = allowed }
            if !allowed && active { stop("Stopped because Accessibility was turned off.") }
        }
        guard let target, let feed else { return }
        // Poll button stability frequently. Query WindowServer less often
        // between actions, and always recheck geometry inside the live press.
        guard time >= checkBoundsAt else {
            if hiddenSince == nil { feed.tick() }
            return
        }
        checkBoundsAt = time + 0.1
        guard let bounds = WindowPress.currentBounds(windowID: target.id, pid: target.pid) else {
            gate.interrupt()
            if hiddenSince == nil { hiddenSince = now }
            if now - (hiddenSince ?? now) > 1.4 {
                stop("Window closed or hidden. Restore it and choose it again.")
            } else { update("Waiting for the window to return.") }
            return
        }
        if abs(bounds.width - target.size.width) > 1 || abs(bounds.height - target.size.height) > 1 {
            stop("Window resized. Choose it again to align the buttons.")
            return
        }
        hiddenSince = nil
        if bounds != lastBounds {
            gate.interrupt()
            lastBounds = bounds
        }
        feed.tick()
    }

    private func evaluate(_ scan: FrameScanner.Scan) {
        guard let target, let bounds = lastBounds, hiddenSince == nil else { return }
        if !ready { ready = true }
        let hits = scan.hits.filter { ($0.label == "Send" && send) || ($0.label == "Accept request" && accept) }
        if !active {
            if hits.isEmpty { update("Preview only. Waiting for a match.") }
            else if hits.count > 1 { update("Multiple matches. Show one button at a time.") }
            else { update("Found “" + hits[0].label + "”. Preview only.") }
            return
        }
        let time = now
        let decision = gate.observe(hits, candidates: scan.candidates, at: time)
        if decision != .ready { retryTime = 0 }
        switch decision {
        case .none: update("Watching for a matching button.")
        case .ambiguous: update("Multiple matches. Show one button at a time.")
        case .settling: update("Checking “" + hits[0].label + "”…")
        case .held:
            if let previousControl, time >= checkReplacementAt {
                checkReplacementAt = time + 0.12
                if WindowPress.isDestroyed(previousControl) {
                    self.previousControl = nil
                    gate.previousControlDestroyed()
                    update("Checking for a new button…")
                    return
                }
            }
            update(uncertain ? "Press unconfirmed. Waiting for a new button." : "Already pressed. Waiting for the next button.")
        case .ready:
            guard time >= retryTime, let hit = hits.first,
                  let point = Mapping.center(of: hit.rect, pixels: scan.size, bounds: bounds) else { return }
            let result = WindowPress.attempt(windowID: target.id, pid: target.pid, bounds: bounds,
                                             point: point, label: hit.label, dryRun: false)
            switch result {
            case .blocked(let why):
                retryTime = now + 0.12
                update(why)
            case .available: break
            case .pressed(let element), .uncertain(let element):
                let finished = now
                gate.didPress(hit, at: finished)
                previousControl = element
                checkReplacementAt = finished + 0.080
                if case .pressed = result {
                    uncertain = false
                    count += 1
                    last = hit.label
                    update("Pressed “" + hit.label + "”.")
                    changed?()
                } else {
                    uncertain = true
                    update("Press unconfirmed. Waiting for a new button.")
                }
            }
        }
    }
    private func update(_ message: String) { if message != note { note = message } }
}
