import AppKit
import ApplicationServices

struct ApprovalApp: Equatable {
    let name: String
    let bundleID: String
    static let muse = ApprovalApp(name: "Muse", bundleID: "com.meta.endo")
    static let grok = ApprovalApp(name: "Grok Bot", bundleID: "com.anysphere.sand")
}

/// Answers permission requests in several apps at once, by name and only
/// through Accessibility. It presses the element it found: some apps (Muse)
/// report an unlabeled layer for every coordinate hit test, so a press which
/// first looks up a screen position can never succeed there.
final class AutoApprover: ObservableObject {
    enum AppState: Equatable {
        case notRunning, noWindow, watching, stuck(String)
    }
    struct Press { let app, label, context: String; let date: Date }

    @Published private(set) var active = false
    @Published private(set) var count = 0
    @Published private(set) var last: Press?
    @Published private(set) var states: [String: AppState] = [:]
    var changed: (() -> Void)?

    private let performer: (AXUIElement) -> AXError
    private let queue = DispatchQueue(label: "BlueTap.Approvals", qos: .userInitiated)
    private let interval: TimeInterval
    // Main thread only. A scan from an earlier run can never press.
    private var run = 0
    private var activity: NSObjectProtocol?
    private var locked = false
    private var observers: [NSObjectProtocol] = []
    // Read on the scan queue, immediately before each press.
    private let lock = NSLock()
    private var liveRun: Int?

    init(interval: TimeInterval = 0.4,
         performer: @escaping (AXUIElement) -> AXError = { AXUIElementPerformAction($0, kAXPressAction as CFString) }) {
        self.interval = interval
        self.performer = performer
        let center = DistributedNotificationCenter.default()
        for (name, value) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) {
                [weak self] _ in self?.setLocked(value)
            })
        }
    }

    deinit { observers.forEach { DistributedNotificationCenter.default().removeObserver($0) } }

    func start(apps: [ApprovalApp], selection: ButtonSelection) {
        guard !active, !apps.isEmpty, AXIsProcessTrusted() else { return }
        run += 1
        active = true
        count = 0
        last = nil
        states = [:]
        setLive(locked ? nil : run)
        // App Nap would otherwise slow the scan to once every few seconds.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Watching for approval requests")
        let id = run
        for app in apps { scan(Worker(app: app, selection: selection), run: id) }
        changed?()
    }

    func stop() {
        guard active else { return }
        run += 1
        setLive(nil)
        active = false
        states = [:]
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        changed?()
    }

    private func setLocked(_ value: Bool) {
        locked = value
        if active { setLive(value ? nil : run) }
    }
    private func setLive(_ value: Int?) { lock.lock(); liveRun = value; lock.unlock() }
    private func isLive(_ id: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return liveRun == id }

    private func scan(_ worker: Worker, run id: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            var state: AppState?
            var press: Press?
            if self.isLive(id) {
                (state, press) = worker.step(isLive: { self.isLive(id) }, perform: self.performer)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.run == id, self.active else { return }
                if let state, self.states[worker.app.bundleID] != state { self.states[worker.app.bundleID] = state }
                if let press {
                    self.count += 1
                    self.last = press
                    self.changed?()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + self.interval) { [weak self] in
                    guard let self, self.run == id else { return }
                    self.scan(worker, run: id)
                }
            }
        }
    }

    /// Scan-queue state for one app.
    private final class Worker {
        let app: ApprovalApp
        private let selection: ButtonSelection
        private var pid: pid_t = 0
        private var pacer = ApprovalPacer<AXUIElement>()

        init(app: ApprovalApp, selection: ButtonSelection) {
            self.app = app
            self.selection = selection
        }

        func step(isLive: () -> Bool, perform: (AXUIElement) -> AXError) -> (AppState, Press?) {
            guard let owner = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                .first(where: { !$0.isTerminated && $0.processIdentifier != getpid() }) else {
                pid = 0
                return (.notRunning, nil)
            }
            let root = AXUIElementCreateApplication(owner.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 1)
            if pid != owner.processIdentifier {
                pid = owner.processIdentifier
                pacer = ApprovalPacer()
                // Chromium builds its accessibility tree only on request.
                AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            }
            guard let windows = AXTree.windows(of: root), !windows.isEmpty else { return (.noWindow, nil) }
            var stuck: String?
            for window in windows {
                let (nodes, elements) = AXTree.read(window)
                for pick in ApprovalRules.picks(nodes, selection: selection) {
                    let element = elements[pick.index]
                    let now = ProcessInfo.processInfo.systemUptime
                    guard pacer.allows(element, context: pick.context, at: now) else {
                        if pacer.isStuck(element, context: pick.context) { stuck = pick.label }
                        continue
                    }
                    // The app may have reused this element since the scan.
                    guard let fresh = AXTree.node(element), fresh.enabled, fresh.pressable,
                          fresh.names == nodes[pick.index].names, isLive() else { continue }
                    let result = perform(element)
                    pacer.record(element, context: pick.context, at: now)
                    // A slow app can time out after a press that worked, so only
                    // a definite success is counted. The pacer limits retries.
                    guard result == .success else { continue }
                    // One press per scan. Copies of a request (chat and side panel)
                    // get a chance to disappear before the next one.
                    return (.watching, Press(app: app.name, label: pick.label, context: pick.context, date: Date()))
                }
            }
            return (stuck.map(AppState.stuck) ?? .watching, nil)
        }
    }
}

enum AXTree {
    private static let maximumNodes = 8000
    private static let maximumDepth = 150
    private static let maximumTime: TimeInterval = 3
    private static let keys = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                               kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]

    static func windows(of app: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    /// Buttons and text in one window, including dialogs and sheets. Matching
    /// elements share an index with the returned nodes.
    static func read(_ window: AXUIElement) -> ([ApprovalNode], [AXUIElement]) {
        var nodes: [ApprovalNode] = [], elements: [AXUIElement] = []
        var stack: [(AXUIElement, Int)] = [(window, 0)]
        var visited = 0
        let start = ProcessInfo.processInfo.systemUptime
        while let (element, depth) = stack.popLast(), visited < maximumNodes,
              ProcessInfo.processInfo.systemUptime - start < maximumTime {
            visited += 1
            guard let raw = Raw(element) else { continue }
            if let node = node(element, raw) {
                nodes.append(node)
                elements.append(element)
            }
            if depth < maximumDepth { stack.append(contentsOf: raw.children.reversed().map { ($0, depth + 1) }) }
        }
        return (nodes, elements)
    }

    static func node(_ element: AXUIElement) -> ApprovalNode? {
        Raw(element).flatMap { node(element, $0) }
    }

    private static func node(_ element: AXUIElement, _ raw: Raw) -> ApprovalNode? {
        switch raw.role {
        case kAXStaticTextRole:
            let names = raw.names
            return names.isEmpty ? nil : ApprovalNode(kind: .text, names: [names.last!], frame: raw.frame)
        case kAXButtonRole:
            var names = raw.names
            if names.isEmpty {
                let text = text(in: raw.children, depth: 0)
                if !text.isEmpty { names = [text] }
            }
            guard !names.isEmpty else { return nil }
            var actions: CFArray?
            let pressable = AXUIElementCopyActionNames(element, &actions) == .success &&
                (actions as? [String])?.contains(kAXPressAction) == true
            return ApprovalNode(kind: .button, names: names, frame: raw.frame,
                                enabled: raw.enabled, pressable: pressable)
        default: return nil
        }
    }

    private static func text(in children: [AXUIElement], depth: Int) -> String {
        guard depth < 4 else { return "" }
        return children.prefix(8).compactMap { child -> String? in
            guard let raw = Raw(child) else { return nil }
            let own = raw.role == kAXStaticTextRole ? raw.names.last ?? "" : text(in: raw.children, depth: depth + 1)
            return own.isEmpty ? nil : own
        }.joined(separator: " ")
    }

    /// All needed attributes in a single round trip to the other app.
    private struct Raw {
        let role: String
        let names: [String]
        let enabled: Bool
        let frame: CGRect
        let children: [AXUIElement]

        init?(_ element: AXUIElement) {
            var result: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, AXTree.keys as CFArray, [], &result) == .success,
                  let values = result as? [AnyObject], values.count == AXTree.keys.count,
                  let role = values[0] as? String else { return nil }
            self.role = role
            var names: [String] = []
            for value in values[1...3] {
                guard let text = value as? String else { continue }
                let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !clean.isEmpty, !names.contains(clean) { names.append(clean) }
            }
            self.names = names
            enabled = values[4] as? Bool ?? true
            var origin = CGPoint.zero, size = CGSize.zero
            // A missing attribute arrives as an AXValue holding an error, which these reject.
            if CFGetTypeID(values[5]) == AXValueGetTypeID() { AXValueGetValue(values[5] as! AXValue, .cgPoint, &origin) }
            if CFGetTypeID(values[6]) == AXValueGetTypeID() { AXValueGetValue(values[6] as! AXValue, .cgSize, &size) }
            frame = CGRect(origin: origin, size: size)
            children = values[7] as? [AXUIElement] ?? []
        }
    }
}
