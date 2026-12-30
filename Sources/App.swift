import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Carbon delivers only the registered shortcuts. Ignore repeated key-down
/// events until Return is released, including when a new review appears.
private final class WatchKeys {
    private var handler: EventHandlerRef?
    private var stopKey: EventHotKeyRef?
    private var confirmKey: EventHotKeyRef?
    private var held = false
    private weak var watcher: Watcher?

    func register(_ watcher: Watcher) {
        guard handler == nil else { return }
        self.watcher = watcher
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let code = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                         EventParamType(typeEventHotKeyID), nil,
                                         MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard code == noErr, key.signature == 0x42544150 else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<WatchKeys>.fromOpaque(pointer).takeUnretainedValue()
            keys.receive(key.id, down: GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, 2, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return }
        let mods = UInt32(controlKey | optionKey | cmdKey)
        watcher.shortcut = RegisterEventHotKey(UInt32(kVK_ANSI_S), mods,
            EventHotKeyID(signature: 0x42544150, id: 1), GetApplicationEventTarget(), 0, &stopKey) == noErr
        if watcher.active && !watcher.automatic {
            watcher.confirmShortcut = RegisterEventHotKey(UInt32(kVK_Return), mods,
                EventHotKeyID(signature: 0x42544150, id: 2), GetApplicationEventTarget(), 0, &confirmKey) == noErr
        }
    }

    private func receive(_ id: UInt32, down: Bool) {
        guard let watcher else { return }
        if id == 1 {
            if down { DispatchQueue.main.async { watcher.stopAll() } }
        } else if id == 2 {
            defer { held = down }
            guard watcher.active, down, !held, let token = watcher.review?.id else { return }
            DispatchQueue.main.async { watcher.confirm(token, shortcut: true) }
        }
    }

    func clear() {
        if let stopKey { UnregisterEventHotKey(stopKey) }
        if let confirmKey { UnregisterEventHotKey(confirmKey) }
        if let handler { RemoveEventHandler(handler) }
        stopKey = nil
        confirmKey = nil
        handler = nil
        held = false
        watcher?.shortcut = false
        watcher?.confirmShortcut = false
        watcher = nil
    }
    deinit { clear() }
}

@main
final class BlueTapApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var watcher: Watcher!
    private var tray: NSStatusItem?
    private let keys = WatchKeys()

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
        watcher.approver.changed = { [weak self] in self?.syncMenu() }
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
    @objc private func stopNow() { watcher.stopAll() }
    @objc private func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func syncMenu() {
        let approving = watcher.approver.active
        if watcher.active || approving { keys.register(watcher) }
        else { keys.clear() }
        guard watcher.target != nil || approving else {
            if let tray { NSStatusBar.system.removeStatusItem(tray) }
            tray = nil
            return
        }
        if tray == nil { tray = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        let active = watcher.active || approving
        let presses = approving ? watcher.approver.count : watcher.count
        let symbol = active ? "cursorarrow.click.2" : "viewfinder"
        tray?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BlueTap")
        tray?.button?.toolTip = active ? (approving || watcher.automatic ? "BlueTap is auto-clicking" : "BlueTap is watching") : "BlueTap preview"
        let menu = NSMenu()
        let text = active ? "BlueTap · \(presses) presses" : "BlueTap · Preview"
        menu.addItem(withTitle: text, action: nil, keyEquivalent: "")
        menu.addItem(withTitle: active ? "Stop watching" : "End preview",
                     action: #selector(stopNow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Show BlueTap", action: #selector(show), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit BlueTap", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        tray?.menu = menu
    }
}
