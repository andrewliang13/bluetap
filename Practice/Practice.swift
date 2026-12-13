import AppKit

// This separate local process only changes its own controls. It has no
// capture, accessibility, network, or external messaging functionality.
private final class TopDownView: NSView {
    override var isFlipped: Bool { true }
}

private final class PracticeButton: NSButton {
    var primary = true
    override func draw(_ dirtyRect: NSRect) {
        let fill = primary
            ? NSColor(srgbRed: 8/255, green: 100/255, blue: 199/255, alpha: 1)
            : NSColor(srgbRed: 0.27, green: 0.28, blue: 0.31, alpha: 1)
        fill.withAlphaComponent(isHighlighted ? 0.7 : 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 15, yRadius: 15).fill()
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5),
            .foregroundColor: NSColor.white
        ]
        let size = (title as NSString).size(withAttributes: style)
        (title as NSString).draw(at: NSPoint(x: bounds.midX - size.width/2,
                                            y: bounds.midY - size.height/2),
                                 withAttributes: style)
    }
}

@main
private final class Practice: NSObject, NSApplicationDelegate {
    private let root = TopDownView(frame: NSRect(x: 0, y: 0, width: 450, height: 310))
    private var window: NSWindow!
    private var step: NSTextField!
    private var heading: NSTextField!
    private var detail: NSTextField!
    private var confirm: PracticeButton!
    private var decline: PracticeButton!
    private var reset: PracticeButton!
    private var stage = Stage.send
    private enum Stage { case send, waiting, accept, done, declined }

    static func main() {
        let app = NSApplication.shared
        let delegate = Practice()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Practice", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Practice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        NSApp.mainMenu = menu

        window = NSWindow(contentRect: root.bounds, styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = "BlueTap Practice"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 0.086, green: 0.09, blue: 0.10, alpha: 1)
        window.contentView = root
        let muted = NSColor(white: 0.74, alpha: 1)
        label("Practice window", 23, 18, 285, 29, 22, .bold)
        label("LOCAL ONLY", 335, 25, 95, 18, 11, .semibold, .systemMint).alignment = .right
        label("In BlueTap, choose this window and start auto-clicking.", 24, 54, 407, 22, 13, .regular, muted)

        let card = NSView(frame: NSRect(x: 20, y: 90, width: 410, height: 172))
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor(srgbRed: 0.15, green: 0.155, blue: 0.17, alpha: 1).cgColor
        card.layer?.cornerRadius = 18
        root.addSubview(card)
        step = label("", 38, 108, 372, 18, 11, .semibold, .systemTeal)
        heading = label("", 38, 132, 372, 24, 17, .semibold)
        detail = label("", 38, 162, 372, 23, 13, .regular, muted)
        confirm = button(38, 95, true, #selector(press))
        decline = button(143, 105, false, #selector(declinePress))
        reset = button(38, 105, false, #selector(restart))
        reset.title = "Try again"
        label("Nothing is sent or accepted outside this window.", 24, 278, 402, 18, 12, .regular, muted).alignment = .center
        restart()
        if let screen = NSScreen.main {
            let available = screen.visibleFrame
            let size = window.frame.size
            let x = min(available.maxX - size.width, available.midX + 160 - size.width/2)
            let y = min(available.maxY - size.height, available.midY - size.height/2)
            window.setFrameOrigin(NSPoint(x: max(available.minX, x), y: max(available.minY, y)))
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @discardableResult
    private func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                       _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor = .white) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = NSRect(x: x, y: y, width: width, height: height)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        root.addSubview(field)
        return field
    }

    private func button(_ x: CGFloat, _ width: CGFloat, _ primary: Bool, _ action: Selector) -> PracticeButton {
        let b = PracticeButton(frame: NSRect(x: x, y: 207, width: width, height: 30))
        b.isBordered = false
        b.primary = primary
        b.setButtonType(.momentaryPushIn)
        b.target = self
        b.action = action
        root.addSubview(b)
        return b
    }

    private func render(_ next: Stage, _ status: String, _ title: String, _ hint: String) {
        stage = next
        step.stringValue = status
        heading.stringValue = title
        detail.stringValue = hint
        confirm.isHidden = next != .send && next != .accept
        decline.isHidden = confirm.isHidden
        reset.isHidden = next != .done && next != .declined
        if !confirm.isHidden {
            let first = next == .send
            confirm.title = first ? "Send" : "Accept request"
            confirm.setAccessibilityLabel(confirm.title)
            confirm.frame.size.width = first ? 95 : 144
            decline.title = first ? "Don’t send" : "Decline"
            decline.frame.origin.x = confirm.frame.maxX + 10
        }
    }

    @objc private func restart() {
        render(.send, "STEP 1 OF 2", "Send a sample message", "BlueTap should press only the blue button.")
    }

    @objc private func press() {
        switch stage {
        case .send:
            render(.waiting, "STEP 1 COMPLETE", "Send was pressed", "The next button will appear in a moment.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.stage == .waiting else { return }
                self.render(.accept, "STEP 2 OF 2", "Accept a sample request", "Watch for a second press from BlueTap.")
            }
        case .accept:
            render(.done, "PRACTICE COMPLETE", "Both buttons were pressed", "Stop BlueTap before choosing a different window.")
        default: break
        }
    }

    @objc private func declinePress() {
        guard stage == .send || stage == .accept else { return }
        render(.declined, "PRACTICE STOPPED", "The gray button was pressed", "Try again with both BlueTap switches on.")
    }
}
