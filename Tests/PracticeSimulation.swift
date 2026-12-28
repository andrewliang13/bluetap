import AppKit

// Fixture buttons are never shown. Only their own accessibilityPerformPress()
// implementation can invoke the local callback. No event posting, capture,
// other process or Accessibility permission is involved.
private final class FixtureButton: NSButton {
    var blue = true

    override func draw(_ dirtyRect: NSRect) {
        (blue ? NSColor(srgbRed: 8/255, green: 100/255, blue: 199/255, alpha: 1) : .darkGray).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 15, yRadius: 15).fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: NSColor.white]
        let text = title as NSString, size = text.size(withAttributes: style)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                  withAttributes: style)
    }
}

@main
private final class PracticeSimulation: NSObject, NSApplicationDelegate {
    private struct Trial {
        let name: String
        let blue: [String]
        let expected: [String]
        let hold: TimeInterval
        let held: Bool

        init(_ name: String, _ blue: [String], _ expected: [String], _ hold: TimeInterval = 0, held: Bool = false) {
            self.name = name
            self.blue = blue
            self.expected = expected
            self.hold = hold
            self.held = held
        }

        var chosen: String? { held ? nil : expected.first }
        var expectsPress: Bool { chosen != nil }
    }

    private let trials: [Trial] = [
        Trial("Persistent", ["Send"], ["Send"], 0.32),
        Trial("Unreadable", [""], [], 0.16),
        Trial("Text returns", ["Send"], ["Send"], 0.20, held: true),
        Trial("Swap 1", ["Accept request"], ["Accept request"]),
        Trial("Swap 2", ["Send"], ["Send"]),
        Trial("Swap 3", ["Accept request"], ["Accept request"]),
        Trial("Swap 4", ["Send"], ["Send"]),
        Trial("Clear", [], [], 0.16),
        Trial("Same label", ["Send"], ["Send"]),
        Trial("Mirrored", ["Accept request", "Accept request"], ["Accept request", "Accept request"], 0.20),
        Trial("Mirror left", ["Don’t send", "Accept request"], ["Accept request"], 0.2, held: true),
        Trial("Decoys", ["Resend", "Send later", "Don’t send"], [], 0.20),
        Trial("Allow", ["Allow"], ["Allow"], 0.24),
        Trial("Same place", ["Send"], ["Send"]),
        Trial("Allow again", ["Allow"], ["Allow"]),
        Trial("Allow decoys", ["Don’t Allow", "Allow access", "Disallow"], [], 0.16),
        Trial("Multiple", ["Send", "Allow"], ["Send", "Allow"]),
        Trial("Yes", ["Yes"], ["Yes"], 0.17),
        Trial("Approve", ["Approve"], ["Approve"], 0.17),
        Trial("Negatives", ["Yesterday", "Disapprove", "Approve all"], [], 0.16),
        Trial("Allow once", ["Allow once"], ["Allow"], 0.20)
    ]
    private let bounds = CGRect(x: 0, y: 0, width: 560, height: 192)
    private var sheet: NSWindow!
    private var panel: NSPanel!
    private var buttons = [FixtureButton]()
    private var gate = ClickGate()
    private let scanner = FrameScanner()
    private var candidates: [CGRect] = []
    private var index = 0, attempts = 0, cursorChanges = 0, falseReturns = 0
    private var calls = [String](), results = [String](), issues = [String]()
    private var presented: TimeInterval = 0, recognized: TimeInterval = 0
    private var attempted: TimeInterval?, callback: TimeInterval?
    private var latencies = [TimeInterval]()
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func main() {
        let app = NSApplication.shared
        let delegate = PracticeSimulation()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        sheet = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        nextFrame()
    }

    // The test uses the same rendering scale and rounded button style as Practice.
    // Convert AppKit bottom-left points to the top-left image origin only in hit testing.
    private func frame(_ trial: Trial) -> CGImage {
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        let context = CGContext(data: nil, width: Int(bounds.width) * 2, height: Int(bounds.height) * 2,
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor(white: 0.14, alpha: 1).setFill()
        bounds.fill()
        for (slot, title) in (trial.blue + ["Send"]).enumerated() {
            let gray = slot == trial.blue.count
            let rect = CGRect(x: gray ? 24 : 24 + 175 * slot, y: gray ? 124 : 53,
                              width: title == "Send" || title == "Allow" || title.isEmpty ? 95 : 144, height: 30)
            let button = FixtureButton(frame: rect)
            button.isBordered = false
            button.setButtonType(.momentaryPushIn)
            button.blue = !gray
            button.title = title
            button.setAccessibilityLabel(title)
            button.target = self
            button.action = #selector(received(_:))
            sheet.contentView?.addSubview(button)
            buttons.append(button)
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            button.draw(button.bounds)
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    private func nextFrame() {
        guard index < trials.count else { finish(); return }
        attempted = nil
        callback = nil
        let image = VisionChecks.paddedBuffer(frame(trials[index]))
        scanner.onFailure = { [weak self] _ in
            guard let self else { return }
            self.issues.append("Frame scanner failed")
            self.gate.interrupt()
            self.scanner.interrupt()
            self.advance()
        }
        scanner.onResult = { [weak self] scan in
            guard let self else { return }
            self.recognized = self.now
            let trial = self.trials[self.index]
            guard scan.hits.map(\.label).sorted() == trial.expected.sorted(),
                  scan.candidates.count == trial.blue.count else {
                self.issues.append("\(trial.name) recognition failed: \(scan.hits)")
                self.gate.interrupt()
                self.advance()
                return
            }
            self.candidates = scan.candidates
            self.sample(scan.hits, size: scan.size)
        }
        presented = now
        scanner.submit(image)
    }

    // Reuse the recognition result while the rendered frame remains unchanged.
    private func sample(_ hits: [ButtonHit], size: CGSize) {
        let trial = trials[index]
        let decision = gate.observe(hits, candidates: candidates, at: now)
        if decision == .ready {
            guard trial.expectsPress, attempted == nil, let hit = gate.candidate, hit.label == trial.chosen,
                  let point = Mapping.center(of: hit.rect, pixels: size, bounds: bounds),
                  let button = buttons.first(where: { $0.frame.contains(CGPoint(x: point.x, y: bounds.height - point.y)) }),
                  button.blue, ButtonSelection.same(button.title, hit.label),
                  button === buttons.first(where: { $0.blue && ButtonSelection.same($0.title, hit.label) }) else {
                issues.append("\(trial.name) duplicate or wrong target")
                advance()
                return
            }
            attempts += 1
            attempted = now
            let before = NSEvent.mouseLocation
            let accepted = button.accessibilityPerformPress()
            let after = NSEvent.mouseLocation
            if before != after { cursorChanges += 1 }
            // AppKit can invoke the NSButton action even when it returns false.
            // Never retry on that signal. Only the correct callback confirms delivery.
            if !accepted { falseReturns += 1 }
            gate.didPress(hit, at: now)
        }
        if !trial.expectsPress {
            if decision != (trial.held ? .held : .none) {
                issues.append("\(trial.name) unexpected decision")
                advance()
                return
            }
            if now - recognized >= trial.hold {
                results.append("\(trial.name)  no action for \(ms(now - recognized)) ms")
                advance()
                return
            }
        } else if let callback, now - callback >= trial.hold {
            latencies.append(callback - presented)
            results.append("\(trial.name)  \(hits[0].label)  \(ms(recognized - presented)) / \(ms(attempted! - presented)) / \(ms(callback - presented)) ms")
            advance()
            return
        } else if now - recognized > 1 {
            issues.append("\(trial.name) no action received")
            advance()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.020) { self.sample(hits, size: size) }
    }

    @objc private func received(_ sender: FixtureButton) {
        calls.append(sender.title)
        guard index < trials.count, attempted != nil, callback == nil,
              buttons.contains(where: { $0 === sender }), sender.blue,
              trials[index].chosen.map({ ButtonSelection.same($0, sender.title) }) == true else {
            issues.append("Unexpected callback")
            return
        }
        callback = now
    }

    private func advance() {
        index += 1
        DispatchQueue.main.async { self.nextFrame() }
    }

    private func ms(_ t: TimeInterval) -> Int { Int((t * 1000).rounded()) }

    private func finish() {
        let expected = trials.compactMap(\.chosen)
        if calls.map({ ButtonSelection.canonical($0) ?? $0 }) != expected || attempts != expected.count {
            issues.append("Unexpected callback sequence: \(calls)")
        }
        if cursorChanges != 0 { issues.append("Cursor location changed during \(cursorChanges) action(s)") }
        var lines = [
            "\(issues.isEmpty ? "PASS" : "FAIL")   \(calls.count)/\(expected.count) callbacks   \(attempts) presses   \(cursorChanges) cursor changes",
            "Local AppKit buttons only. Cursor sampled before and after each press.",
            "AppKit returned false \(falseReturns) times. Delivery is verified by callbacks.",
            "Elapsed from appearance to recognition / dispatch / callback"
        ] + results + issues
        if !latencies.isEmpty {
            let sorted = latencies.sorted(), n = sorted.count
            lines.append("Median to callback \(ms((sorted[(n - 1)/2] + sorted[n/2])/2)) ms   Max \(ms(sorted[n - 1])) ms")
        }
        let output = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("BlueTapSimulation.txt")
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: output, atomically: true, encoding: .utf8)
        } catch { lines.append("Could not write report: \(error.localizedDescription)") }
        let text = lines.joined(separator: "\n")
        print(text)
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 610, height: 560),
                        styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "BlueTap local test"
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 16, y: 16, width: 578, height: 528)
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        panel.contentView?.addSubview(label)
        panel.center()
        panel.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.terminate(nil) }
    }
}
