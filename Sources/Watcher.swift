import AppKit
import ScreenCaptureKit
import SwiftUI

/// All state transitions and presses happen on the main run loop. A stale
/// stream callback cannot arm the watcher or dispatch to a new selection.
final class Watcher: NSObject, ObservableObject, SCContentSharingPickerObserver {
    @Published private(set) var target: TargetWindow?
    @Published private(set) var active = false
    @Published private(set) var picking = false
    @Published private(set) var permission = false
    @Published private(set) var showAccessHelp = false
    @Published private(set) var note = "Choose the window you want to watch."
    @Published private(set) var count = 0
    @Published private(set) var last = ""
    @Published private(set) var ready = false
    @Published var buttons = ButtonSelection()
    @Published var museEnabled = true
    @Published var grokEnabled = true
    let approver = AutoApprover()
    var approvalApps: [ApprovalApp] {
        (museEnabled ? [.muse] : []) + (grokEnabled ? [.grok] : [])
    }
    var canApprove: Bool {
        permission && target == nil && !picking && !approvalApps.isEmpty && buttons.hasAny
    }
    func startApproving() {
        guard access.refresh(), canApprove else { return }
        approver.start(apps: approvalApps, selection: buttons)
    }
    @Published var shortcut = false
    @Published var confirmShortcut = false
    struct Review {
        let id = UUID()
        let hit: ButtonHit
        let bounds: CGRect
        let point: CGPoint
        let element: AXUIElement
    }
    @Published private(set) var review: Review?
    private var skipped: [(hit: ButtonHit, until: TimeInterval)] = []
    private var inspected: [(rect: CGRect, label: String?, until: TimeInterval)] = []
    private var axHits: [ButtonHit] = []
    private var axScanAt: TimeInterval = 0
    private var previewOrder = ButtonOrder()
    private(set) var practiceSelected = false
    @Published var autoClick = true
    @Published var repeatUnchanged = true
    var automatic: Bool { autoClick }
    private var feed: WindowFeed?
    private var gate = ClickGate()
    private var lastBounds: CGRect?
    private var ticker: Timer?
    private let access = AccessibilityMonitor()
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
    var canStart: Bool { permission && target != nil && ready && buttons.hasAny && !picking }

    override init() {
        super.init()
        permission = access.granted
        access.onChange = { [weak self] granted in
            guard let self else { return }
            self.permission = granted
            self.showAccessHelp = false
            if !granted { self.approver.stop() }
            if !granted && self.active {
                self.stop("Stopped because Accessibility was turned off.")
            } else if granted && self.target == nil && !self.picking {
                self.update("Choose the window you want to watch.")
            }
        }
        access.start()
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
        approver.stop()
        ticker?.invalidate()
        access.stop()
        picker.remove(self)
        picker.isActive = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    func choose() {
        guard !active, !picking, !approver.active else { return }
        stop("Pick one window in the macOS window picker.")
        picking = true
        picker.present(using: .window)
    }
    func practice() {
        guard !active, !picking, target == nil, !approver.active else { return }
        let url = WindowPress.practiceURL
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] app, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.active, self.target == nil else { return }
                self.update(app == nil ? "Couldn’t open the practice window." : "Choose BlueTap Practice to try the buttons locally.")
            }
        }
    }
    func checkAccess() {
        showAccessHelp = !access.refresh()
    }
    func revealCopy() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    func openAccessSettings() {
        guard !access.refresh() else { return }
        showAccessHelp = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    func start() {
        guard access.refresh(), canStart, !active else { return }
        count = 0
        last = ""
        if automatic && !practiceSelected {
            gate = ClickGate(order: previewOrder,
                             mirrorGrace: 0.70,
                             repressInterval: repeatUnchanged ? 1.25 : nil)
        } else {
            gate = ClickGate(order: previewOrder)
        }
        retryTime = 0
        previousControl = nil
        uncertain = false
        active = true
        checkBoundsAt = 0
        setTimer()
        note = automatic ? "Auto-clicking matching buttons…" : "Watching for a matching button."
        changed?()
    }
    /// The shortcut and menu command stop whichever mode is running.
    func stopAll() {
        if approver.active { approver.stop() } else { stop() }
    }
    func stop(_ message: String = "Stopped. Choose a window to start again.") {
        active = false
        picking = false
        ready = false
        let old = feed
        feed = nil
        old?.stop()
        review = nil
        skipped = []
        inspected = []
        axHits = []
        axScanAt = 0
        practiceSelected = false
        previewOrder = ButtonOrder()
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
            self.practiceSelected = WindowPress.isPractice(target.pid)
            if !self.practiceSelected { WindowPress.prepare(target.pid) }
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
                self.interrupt()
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
        guard let target, let feed else { return }
        // Poll button stability frequently. Query WindowServer less often
        // between actions, and always recheck geometry inside the live press.
        guard time >= checkBoundsAt else {
            if hiddenSince == nil { feed.tick() }
            return
        }
        checkBoundsAt = time + 0.1
        guard let bounds = WindowPress.currentBounds(windowID: target.id, pid: target.pid) else {
            interrupt()
            if WindowPress.windowExists(windowID: target.id, pid: target.pid) {
                hiddenSince = nil
                update("Paused while the window is hidden or on another Space.")
                return
            }
            if hiddenSince == nil { hiddenSince = now }
            if now - (hiddenSince ?? now) > 1.4 {
                stop("Window closed. Restore or reopen it and choose it again.")
            } else { update("Waiting for the window to return.") }
            return
        }
        if abs(bounds.width - target.size.width) > 1 || abs(bounds.height - target.size.height) > 1 {
            stop("Window resized. Choose it again to align the buttons.")
            return
        }
        hiddenSince = nil
        if bounds != lastBounds {
            interrupt()
            lastBounds = bounds
        }
        feed.tick()
    }

    private func interrupt() {
        retryTime = 0
        review = nil
        inspected = []
        skipped = []
        axHits = []
        axScanAt = 0
        gate.interrupt()
    }

    /// Inspect candidate regions through Accessibility so both icon+text
    /// buttons and app-specific labels can be matched accurately. Also collect
    /// named Accessibility buttons so white “Allow once” controls are found
    /// even when they are not blue.
    private func matches(_ scan: FrameScanner.Scan, target: TargetWindow, bounds: CGRect) -> [ButtonHit] {
        var hits = scan.hits.filter { buttons.includes($0.label) }
        guard !practiceSelected, permission else { return hits }
        let extra = scan.candidates.filter { rect in !scan.hits.contains { $0.rect == rect } }
        let time = now
        inspected.removeAll { !extra.contains($0.rect) }
        var checked = 0
        for rect in extra where checked < 4 {
            guard !inspected.contains(where: { $0.rect == rect && $0.until > time }),
                  let point = Mapping.center(of: rect, pixels: scan.size, bounds: bounds) else { continue }
            checked += 1
            let result = WindowPress.attempt(windowID: target.id, pid: target.pid, bounds: bounds,
                                             point: point, label: nil, intent: .inspect)
            var label: String?
            if case .available(_, let name) = result { label = name }
            inspected.removeAll { $0.rect == rect }
            inspected.append((rect, label, now + (label == nil ? 0.5 : 0.25)))
        }
        for item in inspected {
            if let name = item.label, buttons.includes(name) {
                let label = ButtonSelection.canonical(name) ?? ButtonSelection.cleaned(name)
                hits.append(ButtonHit(label: label, rect: item.rect, pressX: 0.38))
            }
        }
        if time >= axScanAt {
            axScanAt = time + 0.4
            axHits = WindowPress.visibleButtons(windowID: target.id, pid: target.pid, bounds: bounds,
                                                pixels: scan.size, selection: buttons)
        }
        for hit in axHits {
            if !hits.contains(where: { $0.label == hit.label && ($0.matches(hit) || $0.rect.intersects(hit.rect)) }) {
                hits.append(hit)
            }
        }
        return hits
    }

    private func evaluate(_ scan: FrameScanner.Scan) {
        guard let target, let bounds = lastBounds, hiddenSince == nil else { return }
        if !ready { ready = true }
        let hits = matches(scan, target: target, bounds: bounds)
        if !active {
            if let first = previewOrder.update(hits).first {
                update("Preview · “\(first.label)”" + (hits.count > 1 ? " first of \(hits.count) matches." : ""))
            } else { update("Preview only. Waiting for a matching button.") }
            return
        }
        let time = now
        skipped.removeAll { skip in
            !hits.contains(where: { skip.hit.matches($0) }) ||
                (skip.until <= time && review == nil)
        }
        let decision = gate.observe(hits, candidates: scan.candidates, skipping: skipped.map(\.hit), at: time)
        if decision != .ready {
            review = nil
            retryTime = 0
        }
        switch decision {
        case .none: update(automatic ? "Auto-clicking matching buttons…" : "Watching for a matching button.")
        case .settling:
            if let hit = gate.candidate { update("Checking “\(hit.label)”…") }
        case .held:
            if let previousControl, time >= checkReplacementAt {
                checkReplacementAt = time + 0.12
                if WindowPress.isDestroyed(previousControl) {
                    self.previousControl = nil
                    gate.previousControlDestroyed()
                    return
                }
            }
            if skipped.isEmpty {
                update(uncertain ? "Press unconfirmed. Waiting for a new button." : "Waiting for the next button.")
            }
        case .ready:
            guard let hit = gate.candidate,
                  let point = Mapping.press(of: hit, pixels: scan.size, bounds: bounds) else { return }
            if let review, !review.hit.matches(hit) { self.review = nil }
            guard time >= retryTime, access.refresh() else { return }
            let result = WindowPress.attempt(windowID: target.id, pid: target.pid, bounds: bounds,
                                             point: point, label: hit.label, intent: automatic ? .auto : .inspect)
            if case .available(let element, _) = result {
                retryTime = now + 0.15
                if review.map({ !CFEqual($0.element, element) }) ?? true {
                    review = Review(hit: hit, bounds: bounds, point: point, element: element)
                }
                let x = Int(100 * hit.rect.midX / scan.size.width)
                let y = Int(100 * hit.rect.midY / scan.size.height)
                update("Review “\(hit.label)” in \(target.appName) · \(x)% across, \(y)% down.")
            } else {
                finish(result, hit: hit)
            }
        }
    }

    /// Confirm exactly the element displayed for this gesture. Never queue
    /// a keystroke for a future frame, window or replacement control.
    func confirm(_ id: UUID, shortcut: Bool = false) {
        guard let item = review, item.id == id, active, !automatic,
              let target, hiddenSince == nil, item.bounds == lastBounds,
              feed?.hasCurrentScan == true, gate.candidate?.matches(item.hit) == true,
              buttons.includes(item.hit.label), access.refresh() else { return }
        if shortcut {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            guard front == target.pid || front == getpid() else { return }
        }
        review = nil
        let result = WindowPress.attempt(windowID: target.id, pid: target.pid, bounds: item.bounds,
                                         point: item.point, label: item.hit.label,
                                         intent: .confirm(item.element, shortcut: shortcut))
        finish(result, hit: item.hit)
    }

    private func finish(_ result: PressResult, hit: ButtonHit) {
        review = nil
        switch result {
        case .blocked(let why):
            skipped.append((hit, now + 0.4))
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
                update("Pressed “\(hit.label)”.")
                changed?()
            } else {
                uncertain = true
                update("Press unconfirmed. Waiting for a new button.")
            }
        }
    }
    private func update(_ message: String) { if message != note { note = message } }
}
