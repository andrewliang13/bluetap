import AppKit
import ApplicationServices

enum PressResult {
    case pressed(AXUIElement)
    case uncertain(AXUIElement) // Do not retry an action that may already have succeeded.
    case available(AXUIElement, String) // Inspection only.
    case blocked(String)
}

enum WindowPress {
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
        case practice
        case confirm(AXUIElement, shortcut: Bool)
    }

    /// A nil label is valid only for inspecting a named blue control.
    static func attempt(windowID: CGWindowID, pid: pid_t, bounds: CGRect, point: CGPoint,
                        label: String?, intent: Intent) -> PressResult {
        guard Thread.isMainThread, pid > 0, pid != getpid(), bounds.contains(point) else {
            return .blocked("Invalid target")
        }
        guard AXIsProcessTrusted() else { return .blocked("Enable Accessibility for BlueTap") }
        guard let owner = NSRunningApplication(processIdentifier: pid),
              owner.activationPolicy == .regular, let bundle = owner.bundleIdentifier,
              !["com.apple.systempreferences", "com.apple.SecurityAgent",
                "com.apple.UserNotificationCenter", "com.apple.CoreServicesUIAgent",
                "com.apple.SystemUIServer", "com.apple.controlcenter"].contains(bundle) else {
            return .blocked("Review system permissions yourself.")
        }
        switch intent {
        case .inspect: break
        case .practice:
            guard isPractice(pid), let label, ButtonSelection.canonical(label) == label else {
                return .blocked("Automatic presses are available in Practice only.")
            }
        case .confirm:
            guard let label, !label.isEmpty else { return .blocked("Review the button again.") }
        }
        let start = ProcessInfo.processInfo.systemUptime
        func stillVisible() -> Bool {
            guard let live = currentBounds(windowID: windowID, pid: pid),
                  abs(live.minX - bounds.minX) <= 0.5, abs(live.minY - bounds.minY) <= 0.5,
                  abs(live.width - bounds.width) <= 0.5, abs(live.height - bounds.height) <= 0.5,
                  live.contains(point) else { return false }
            // AppKit uses the primary display's *bottom* left, including on mixed-scale desktops.
            let location = NSPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
            return NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == Int(windowID)
        }
        guard stillVisible() else { return .blocked("Keep the selected button visible") }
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
            if case .inspect = intent { return true }
            guard NSEvent.pressedMouseButtons == 0 else { return false }
            let keys = NSEvent.modifierFlags.intersection([.control, .command, .option, .shift])
            if case .confirm(_, true) = intent { return keys.subtracting([.control, .command, .option]).isEmpty }
            return keys.isEmpty
        }
        guard inputIsClear() else { return .blocked("Waiting for you to release the mouse or modifier keys.") }
        func ready() -> Bool {
            guard let current = hitTest() else { return false }
            return CFEqual(current, hit)
        }
        let changed = PressResult.blocked("Waiting for a stable button")
        var element = hit
        var childText: AXUIElement?
        for _ in 0..<8 {
            AXUIElementSetMessagingTimeout(element, 0.12)
            guard belongsTo(element, pid), let role = attribute(element, kAXRoleAttribute) as? String else {
                return changed
            }
            let enabled = attribute(element, kAXEnabledAttribute) as? Bool
            if enabled == false { return .blocked("Button is disabled") }
            if role == kAXButtonRole {
                guard enabled == true else { return .blocked("Button state is unknown") }
                func readName() -> String? {
                    let child = childText.flatMap { firstText($0, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]) }
                    let name = firstText(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]) ?? child
                    guard let name, name.count <= 48,
                          !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                          child == nil || child?.lowercased() == name.lowercased() else { return nil }
                    return ButtonSelection.canonical(name) ?? name
                }
                guard let name = readName(), label == nil || label == name else {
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
                guard ready(), attribute(element, kAXEnabledAttribute) as? Bool == true,
                      readName() == name, stillVisible(), inputIsClear(),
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
            } else if ![kAXGroupRole, kAXScrollAreaRole, kAXSheetRole, "AXWebArea"].contains(role) {
                // Do not treat an image, link, text input, or other control as a button.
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
