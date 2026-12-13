import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Registered only during active clicking, never used to start the app.
private final class StopKey {
    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }

    func register() -> Bool {
        if key != nil { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return OSStatus(eventNotHandledErr) }
            let stop = Unmanaged<StopKey>.fromOpaque(pointer).takeUnretainedValue()
            DispatchQueue.main.async { stop.action() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        let keyID = EventHotKeyID(signature: 0x42544150, id: 1)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(controlKey | optionKey | cmdKey),
                                         keyID, GetApplicationEventTarget(), 0, &key)
        if result != noErr { clear() }
        return result == noErr
    }
    func clear() {
        if let key { UnregisterEventHotKey(key) }
        if let handler { RemoveEventHandler(handler) }
        key = nil
        handler = nil
    }
    deinit { clear() }
}

@main
final class BlueTapApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var watcher: Watcher!
    private var tray: NSStatusItem?
    private lazy var key = StopKey { [weak self] in self?.stopNow() }

    static func main() {
        let app = NSApplication.shared
        let delegate = BlueTapApp()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        watcher = Watcher()
        watcher.changed = { [weak self] in self?.syncMenu() }
        watcher.show = { [weak self] in self?.show() }
        let top = NSMenu()
        let item = NSMenuItem()
        top.addItem(item)
        let menu = NSMenu(title: "BlueTap")
        menu.addItem(withTitle: "Show BlueTap", action: #selector(show), keyEquivalent: "0").target = self
        menu.addItem(withTitle: "Stop watching", action: #selector(stopNow), keyEquivalent: ".").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        menu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "Quit BlueTap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = menu
        NSApp.mainMenu = top

        let view = NSHostingController(rootView: ControlView(watcher: watcher))
        view.sizingOptions = [.preferredContentSize, .intrinsicContentSize]
        window = NSWindow(contentViewController: view)
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.title = "BlueTap"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        if let screen = window.screen {
            let screenFrame = screen.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: screenFrame.minX + 28,
                                                y: min(screenFrame.maxY - 22, screenFrame.midY + window.frame.height / 2)))
        }
        show()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { watcher?.shutDown() }
    @objc private func stopNow() { watcher.stop() }
    @objc private func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncMenu() {
        if !watcher.active { key.clear(); watcher.shortcut = false }
        else if !watcher.shortcut { watcher.shortcut = key.register() }
        guard watcher.target != nil else {
            if let tray { NSStatusBar.system.removeStatusItem(tray) }
            tray = nil
            return
        }
        if tray == nil { tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        let active = watcher.active
        let symbol = active ? "cursorarrow.click.2" : "viewfinder"
        tray?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BlueTap")
        tray?.button?.toolTip = active ? "BlueTap is clicking" : "BlueTap preview"
        let menu = NSMenu()
        let text = active ? "BlueTap · \(watcher.count) presses" : "BlueTap · Preview"
        menu.addItem(withTitle: text, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: active ? "Stop auto-clicking" : "End preview",
                     action: #selector(stopNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show BlueTap", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit BlueTap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        tray?.menu = menu
    }
}
