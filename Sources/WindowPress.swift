import AppKit
import ApplicationServices

enum PressResult {
    case pressed(AXUIElement)
    case uncertain(AXUIElement) // Do not retry an action that may already have succeeded.
    case available     // Dry run only.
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

    /// Call on the main thread after confirming the same button on consecutive frames.
    /// A dry run performs identical checks, without prompting, activating, or posting input.
    static func attempt(windowID: CGWindowID, pid: pid_t, bounds: CGRect, point: CGPoint,
                        label: String, dryRun: Bool) -> PressResult {
        guard Thread.isMainThread, pid > 0, pid != getpid(), bounds.contains(point),
              label == "Send" || label == "Accept request" else {
            return .blocked("Invalid target")
        }
        guard AXIsProcessTrusted() else { return .blocked("Allow Accessibility for BlueTap") }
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
            NSEvent.pressedMouseButtons == 0 &&
            NSEvent.modifierFlags.intersection([.control, .command, .option, .shift]).isEmpty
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
                func matchesLabel() -> Bool {
                    if let name = firstText(element, [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]) {
                        return name == label.lowercased()
                    }
                    guard let text = childText else { return false }
                    return firstText(text, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]) == label.lowercased()
                }
                guard matchesLabel() else { return .blocked("Button label does not match") }
                var actions: CFArray?
                guard AXUIElementCopyActionNames(element, &actions) == .success,
                      (actions as? [String])?.contains(kAXPressAction) == true else {
                    return .blocked("Button does not support pressing")
                }
                guard ready(), attribute(element, kAXEnabledAttribute) as? Bool == true,
                      matchesLabel(), stillVisible(), inputIsClear(),
                      ProcessInfo.processInfo.systemUptime - start < 0.35 else { return changed }
                if dryRun { return .available }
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
                guard firstText(element, [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute])
                        == label.lowercased() else { return .blocked("Text does not match") }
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
                if !text.isEmpty { return text.lowercased() }
            }
        }
        return nil
    }
}
