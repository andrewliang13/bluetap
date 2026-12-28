import AppKit
import ApplicationServices

enum PressResult {
    case pressed(AXUIElement)
    case uncertain(AXUIElement) // Do not retry an action that may already have succeeded.
    case available(AXUIElement, String) // Inspection only.
    case blocked(String)
}

enum WindowPress {
    private static var awakenedPIDs: Set<pid_t> = []

    /// Quartz desktop coordinates in points, with the primary display's origin at top left.
    static func currentBounds(windowID: CGWindowID, pid: pid_t) -> CGRect? {
        guard windowID != 0, pid > 0,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let row = info.first,
              row[kCGWindowNumber as String] as? CGWindowID == windowID,
              row[kCGWindowOwnerPID as String] as? pid_t == pid,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let fields = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: fields),
              !frame.isEmpty else { return nil }
        return frame
    }

    /// True if the window still exists (even if minimized or on another Space).
    static func windowExists(windowID: CGWindowID, pid: pid_t) -> Bool {
        guard windowID != 0, pid > 0,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let row = info.first else { return false }
        return row[kCGWindowNumber as String] as? CGWindowID == windowID &&
            row[kCGWindowOwnerPID as String] as? pid_t == pid
    }

    /// A timeout, temporary failure or hidden window is not proof that the
    /// previous button has been replaced.
    static func isDestroyed(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    static let practiceURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/BlueTap Practice.app")

    static func isPractice(_ pid: pid_t) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let url = app.bundleURL, let executable = app.executableURL else { return false }
        return url.resolvingSymlinksInPath().path == practiceURL.resolvingSymlinksInPath().path &&
            executable.resolvingSymlinksInPath().path ==
            practiceURL.appendingPathComponent("Contents/MacOS/Practice").resolvingSymlinksInPath().path
    }

    enum Intent {
        case inspect
        case auto
        case confirm(AXUIElement, shortcut: Bool)
    }

    static func prepare(_ pid: pid_t) {
        guard pid > 0 else { return }
        if awakenedPIDs.contains(pid) { return }
        if awakenedPIDs.count > 32 { awakenedPIDs.removeAll() }
        awakenedPIDs.insert(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        // Wake Chromium/Electron apps that build their accessibility tree lazily.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// Buttons whose Accessibility names match the current selection, regardless of color.
    static func visibleButtons(windowID: CGWindowID, pid: pid_t, bounds: CGRect,
                               pixels: CGSize, selection: ButtonSelection) -> [ButtonHit] {
        guard Thread.isMainThread, pid > 0, pid != getpid(), AXIsProcessTrusted(),
              pixels.width > 0, pixels.height > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        prepare(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        let root = matchingWindow(app, bounds: bounds) ?? app
        var hits: [ButtonHit] = []
        var visited = 0
        walk(root, depth: 0, visited: &visited, bounds: bounds, pixels: pixels,
             selection: selection, hits: &hits)
        return hits
    }

    /// A nil label is valid only for inspecting a named control.
    static func attempt(windowID: CGWindowID, pid: pid_t, bounds: CGRect, point: CGPoint,
                        label: String?, intent: Intent) -> PressResult {
        guard Thread.isMainThread, pid > 0, pid != getpid(), bounds.contains(point) else {
            return .blocked("Invalid target")
        }
        guard AXIsProcessTrusted() else { return .blocked("Enable Accessibility for BlueTap") }
        guard let owner = NSRunningApplication(processIdentifier: pid),
              owner.activationPolicy != .prohibited, let bundle = owner.bundleIdentifier,
              !["com.apple.systempreferences", "com.apple.SecurityAgent",
                "com.apple.UserNotificationCenter", "com.apple.CoreServicesUIAgent",
                "com.apple.SystemUIServer", "com.apple.controlcenter"].contains(bundle) else {
            return .blocked("Review system permissions yourself.")
        }
        switch intent {
        case .inspect: break
        case .auto:
            guard let label, !label.isEmpty else { return .blocked("Button label is empty") }
        case .confirm:
            guard let label, !label.isEmpty else { return .blocked("Review the button again.") }
        }
        let start = ProcessInfo.processInfo.systemUptime
        func stillVisible() -> Bool {
            guard let live = currentBounds(windowID: windowID, pid: pid),
                  abs(live.minX - bounds.minX) <= 0.5, abs(live.minY - bounds.minY) <= 0.5,
                  abs(live.width - bounds.width) <= 0.5, abs(live.height - bounds.height) <= 0.5,
                  live.contains(point) else { return false }
            if case .confirm = intent {
                // AppKit uses the primary display's *bottom* left, including on mixed-scale desktops.
                let location = NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
                return NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == Int(windowID)
            }
            // In auto/inspect mode, allow another app's window to overlap the target
            // while still blocking if the target app itself placed a window or popup above this button.
            if let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements], windowID) as? [[String: Any]] {
                for row in above {
                    guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                          let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0.01,
                          let fields = row[kCGWindowBounds as String] as? NSDictionary,
                          let frame = CGRect(dictionaryRepresentation: fields),
                          frame.contains(point) else { continue }
                    return false
                }
            }
            return true
        }
        guard stillVisible() else { return .blocked("Keep the selected button visible") }
        prepare(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        func hitTest() -> AXUIElement? {
            var result: AXUIElement?
            guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &result) == .success,
                  let hit = result, belongsTo(hit, pid) else { return nil }
            return hit
        }
        guard let hit = hitTest() else { return .blocked("Unable to verify the control") }
        func inputIsClear() -> Bool {
            switch intent {
            case .inspect, .auto: return true
            case .confirm(_, let shortcut):
                guard NSEvent.pressedMouseButtons == 0 else { return false }
                let keys = NSEvent.modifierFlags.intersection([.control, .command, .option, .shift])
                if shortcut { return keys.subtracting([.control, .command, .option]).isEmpty }
                return keys.isEmpty
            }
        }
        guard inputIsClear() else { return .blocked("Waiting for you to release the mouse or modifier keys.") }
        func ready() -> Bool {
            guard let current = hitTest() else { return false }
            return CFEqual(current, hit)
        }
        let changed = PressResult.blocked("Waiting for a stable button")
        var element = hit
        var childText: AXUIElement?
        for _ in 0..<12 {
            AXUIElementSetMessagingTimeout(element, 0.12)
            guard belongsTo(element, pid), let role = attribute(element, kAXRoleAttribute) as? String else {
                return changed
            }
            let enabled = attribute(element, kAXEnabledAttribute) as? Bool
            if enabled == false { return .blocked("Button is disabled") }
            let isButton = role == kAXButtonRole || (role == "AXLink" && label != nil)
            if isButton {
                func readNames() -> [String] {
                    var names: [String] = []
                    func add(_ raw: String?) {
                        guard let raw, !raw.isEmpty, raw.count <= 64,
                              !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return }
                        let normalized = ButtonSelection.canonical(raw) ?? ButtonSelection.cleaned(raw)
                        if !names.contains(where: { ButtonSelection.same($0, normalized) }) {
                            names.append(normalized)
                        }
                    }
                    add(firstText(element, [kAXTitleAttribute]))
                    add(childText.flatMap { firstText($0, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]) })
                    if names.isEmpty { add(descendantText(of: element)) }
                    add(firstText(element, [kAXDescriptionAttribute, kAXValueAttribute]))
                    return names
                }
                func matchedName() -> String? {
                    let names = readNames()
                    if let expected = label {
                        if names.isEmpty { return expected }
                        if names.contains(where: { ButtonSelection.same($0, expected) }) {
                            return expected
                        }
                        return nil
                    }
                    return names.first
                }
                guard let name = matchedName() else {
                    return .blocked("Button label does not match")
                }
                if case .confirm(let reviewed, _) = intent, !CFEqual(element, reviewed) {
                    return .blocked("The button changed. Review it again.")
                }
                var actions: CFArray?
                guard AXUIElementCopyActionNames(element, &actions) == .success,
                      (actions as? [String])?.contains(kAXPressAction) == true else {
                    return .blocked("Button does not support pressing")
                }
                guard ready(), attribute(element, kAXEnabledAttribute) as? Bool != false,
                      matchedName() == name, stillVisible(), inputIsClear(),
                      ProcessInfo.processInfo.systemUptime - start < 0.35 else { return changed }
                guard AXIsProcessTrusted() else { return .blocked("Enable Accessibility for BlueTap") }
                if case .inspect = intent { return .available(element, name) }
                // A timeout can follow a successful press. Latch the attempt in either case,
                // and never follow an uncertain outcome with a second mouse action.
                switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
                case .success: return .pressed(element)
                case .actionUnsupported, .invalidUIElement: return .blocked("App declined the press")
                default: return .uncertain(element)
                }
            }
            if role == kAXWindowRole { break }
            if role == kAXStaticTextRole {
                childText = element
            } else if ![kAXGroupRole, kAXImageRole, kAXScrollAreaRole, kAXSheetRole,
                        "AXWebArea", "AXGenericElement", "AXUnknown"].contains(role) {
                // Do not treat a text input, checkbox, or other unrelated control as a button.
                return .blocked("Different control at this position")
            }
            guard let parent = attribute(element, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return changed }
            element = parent as! AXUIElement
        }
        // AXPress is the only input path. Never post, warp, or restore the
        // pointer, even for a canvas which only looks like a button.
        return .blocked("No accessible button here. Cursor-free clicking requires a button exposed by the app.")
    }

    private static func matchingWindow(_ app: AXUIElement, bounds: CGRect) -> AXUIElement? {
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        var best: (AXUIElement, CGFloat)?
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.12)
            guard let frame = frame(of: window) else { continue }
            let delta = abs(frame.minX - bounds.minX) + abs(frame.minY - bounds.minY)
                + abs(frame.width - bounds.width) + abs(frame.height - bounds.height)
            if delta <= 8, best == nil || delta < best!.1 { best = (window, delta) }
        }
        return best?.0
    }

    private static func walk(_ element: AXUIElement, depth: Int, visited: inout Int, bounds: CGRect,
                             pixels: CGSize, selection: ButtonSelection, hits: inout [ButtonHit]) {
        guard depth < 28, visited < 500, hits.count < 24 else { return }
        visited += 1
        AXUIElementSetMessagingTimeout(element, 0.08)
        let role = attribute(element, kAXRoleAttribute) as? String
        if role == kAXButtonRole || role == "AXMenuButton" || role == "AXPopUpButton" {
            if attribute(element, kAXEnabledAttribute) as? Bool != false,
               let name = controlName(element), selection.includes(name),
               let frame = frame(of: element), bounds.intersects(frame),
               frame.width >= 16, frame.height >= 12, frame.width <= bounds.width, frame.height <= 80 {
                let rect = CGRect(x: (frame.minX - bounds.minX) * pixels.width / bounds.width,
                                  y: (frame.minY - bounds.minY) * pixels.height / bounds.height,
                                  width: frame.width * pixels.width / bounds.width,
                                  height: frame.height * pixels.height / bounds.height)
                if CGRect(origin: .zero, size: pixels).insetBy(dx: -2, dy: -2).contains(rect) {
                    let label = ButtonSelection.canonical(name) ?? ButtonSelection.cleaned(name)
                    if !hits.contains(where: { $0.label == label && $0.matches(ButtonHit(label: label, rect: rect)) }) {
                        hits.append(ButtonHit(label: label, rect: rect, pressX: 0.38))
                    }
                }
            }
        }
        guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children {
            walk(child, depth: depth + 1, visited: &visited, bounds: bounds, pixels: pixels,
                 selection: selection, hits: &hits)
        }
    }

    private static func controlName(_ element: AXUIElement) -> String? {
        if let text = firstText(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]) {
            return text
        }
        return descendantText(of: element)
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func descendantText(of root: AXUIElement) -> String? {
        var parts: [String] = []
        var visited = 0
        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 4, visited < 16 else { return }
            guard let raw = attribute(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in raw {
                guard visited < 16 else { return }
                visited += 1
                AXUIElementSetMessagingTimeout(child, 0.08)
                let role = attribute(child, kAXRoleAttribute) as? String
                if role == kAXStaticTextRole {
                    if let text = firstText(child, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]) {
                        parts.append(text)
                    }
                } else if role == kAXGroupRole || role == "AXGenericElement" || role == "AXUnknown" {
                    walk(child, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
        let joined = parts.joined(separator: " ").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    private static func belongsTo(_ element: AXUIElement, _ pid: pid_t) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(element, &owner) == .success && owner == pid
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    private static func firstText(_ element: AXUIElement, _ keys: [String]) -> String? {
        for key in keys {
            if let raw = attribute(element, key) as? String {
                let text = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                if !text.isEmpty { return text }
            }
        }
        return nil
    }
}
