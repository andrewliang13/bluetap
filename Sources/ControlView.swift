import SwiftUI

struct ControlView: View {
    @ObservedObject var watcher: Watcher
    @ObservedObject var approver: AutoApprover
    init(watcher: Watcher) {
        self.watcher = watcher
        approver = watcher.approver
    }
    private var running: Bool { watcher.active || approver.active }
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var accent: Color { dark ? Color(red: 0.26, green: 0.65, blue: 1) : Color(red: 0.02, green: 0.34, blue: 0.83) }
    private var green: Color { dark ? .mint : Color(red: 0, green: 0.46, blue: 0.31) }
    private var panel: Color { dark ? .white.opacity(0.055) : .white }
    private var state: String {
        if approver.active { return "Auto-approving" }
        if watcher.active {
            if watcher.practiceSelected { return watcher.automatic ? "Practicing" : "Watching" }
            return watcher.automatic ? "Auto-clicking" : "Watching"
        }
        if watcher.target != nil { return "Preview" }
        return watcher.picking ? "Selecting" : "Idle"
    }
    private var marker: Color { running ? green : watcher.target == nil ? .secondary : accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                if let image = NSImage(named: "AppIcon") {
                    Image(nsImage: image).resizable().frame(width: 42, height: 42)
                        .accessibilityHidden(true)
                }
                Text("BlueTap").font(.system(size: 23, weight: .bold, design: .rounded))
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(marker).frame(width: 7, height: 7)
                    Text(state).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(marker)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(marker.opacity(0.10), in: Capsule())
            }
            .padding(.leading, -4)

            if watcher.target == nil {
                VStack(alignment: .leading, spacing: 7) {
                    section("Apps to approve automatically")
                    VStack(spacing: 0) {
                        appRow(.muse, enabled: $watcher.museEnabled)
                        Divider().padding(.horizontal, 12)
                        appRow(.grok, enabled: $watcher.grokEnabled)
                    }
                    .background(panel, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.07)))
                }
            }

            if !approver.active { VStack(alignment: .leading, spacing: 7) {
                HStack {
                    section(watcher.target == nil ? "Or watch one other window" : "Window")
                    Spacer()
                    if watcher.target == nil {
                        Button("Open practice window", action: watcher.practice)
                            .font(.system(size: 12, weight: .medium)).buttonStyle(.link)
                            .disabled(watcher.picking)
                    }
                }
                Button(action: watcher.choose) {
                    HStack(spacing: 11) {
                        if let image = watcher.target?.icon {
                            Image(nsImage: image).resizable().frame(width: 33, height: 33)
                        } else {
                            Image(systemName: "macwindow.badge.plus")
                                .font(.system(size: 22, weight: .medium)).foregroundStyle(accent)
                                .frame(width: 33, height: 33)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(watcher.target?.appName ?? "Choose another window…")
                                .font(.system(size: 14, weight: .semibold))
                            Text(windowDescription).font(.system(size: 12)).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        if !watcher.active {
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "lock.fill").foregroundStyle(green)
                        }
                    }
                    .contentShape(Rectangle()).padding(13)
                    .background(panel, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(watcher.target == nil ? accent.opacity(0.36) : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain).disabled(watcher.active || watcher.picking)
                .help(watcher.active ? "Stop before choosing another window" : "Use the macOS window picker")
            } }

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    section("Buttons to click")
                    Spacer()
                    Label("Cursor stays put", systemImage: "cursorarrow")
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        choice("Accept request", enabled: $watcher.buttons.accept)
                        choice("Allow", enabled: $watcher.buttons.allow)
                    }
                    Divider().padding(.horizontal, 12)
                    HStack(spacing: 0) {
                        choice("Yes", enabled: $watcher.buttons.yes)
                        choice("Approve", enabled: $watcher.buttons.approve)
                    }
                    Divider().padding(.horizontal, 12)
                    HStack(spacing: 0) {
                        choice("Send", enabled: $watcher.buttons.send)
                        choice("Other", enabled: $watcher.buttons.other)
                            .help("Single-window mode only: also press other blue or white buttons.")
                            .disabled(watcher.practiceSelected)
                    }
                }
                .background(panel, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.07)))
                .disabled(running)
            }

            if watcher.target != nil { VStack(alignment: .leading, spacing: 6) {
                Toggle("Auto-press matching buttons automatically", isOn: $watcher.autoClick)
                    .toggleStyle(.checkbox).font(.system(size: 12, weight: .medium))
                    .disabled(watcher.active)
                if watcher.autoClick && !watcher.practiceSelected {
                    Toggle("Keep pressing queued / persistent buttons", isOn: $watcher.repeatUnchanged)
                        .toggleStyle(.checkbox).font(.system(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                        .disabled(watcher.active)
                        .help("Re-presses when an app swaps queued requests into the same button slot.")
                }
            } }
            accessPanel

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: running ? "waveform.path.ecg" : "viewfinder")
                        .foregroundStyle(running ? green : accent)
                    Text(note).font(.system(size: 12, weight: .medium))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.frame(minHeight: 20, alignment: .leading)
                if approver.active || approver.count > 0, watcher.target == nil {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(approver.count == 1 ? "1 press" : "\(approver.count) presses").monospacedDigit()
                        if let last = approver.last {
                            Text("\(last.app) · \(last.label) · \(last.date.formatted(date: .omitted, time: .standard))")
                                .lineLimit(1)
                        }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                } else if watcher.active || watcher.count > 0 {
                    HStack {
                        Text(watcher.count == 1 ? "1 press" : "\(watcher.count) presses")
                            .monospacedDigit()
                        Spacer()
                        if !watcher.last.isEmpty { Text("Last · " + watcher.last).lineLimit(1) }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if watcher.target != nil && !watcher.active {
                        Button(action: { watcher.stop() }) {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                .frame(width: 42, height: 42).background(panel, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).help("End preview").accessibilityLabel("End preview")
                    }
                    if watcher.active && !watcher.automatic {
                        let item = watcher.review
                        Button(action: { if let item { watcher.confirm(item.id) } }) {
                            Text(item.map { "Press “" + $0.hit.label + "”" } ?? "Waiting for button")
                                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                .frame(width: 250, height: 42)
                                .contentShape(Rectangle())
                        }
                        .id(item?.id)
                        .buttonStyle(ActionStyle(stop: false))
                        .disabled(item == nil)
                    }
                    Button(action: primaryAction) {
                        HStack(spacing: 8) {
                            Image(systemName: running ? "stop.fill" : "cursorarrow.click")
                            Text(primaryTitle)
                        }.font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ActionStyle(stop: running))
                    .disabled(!running && (watcher.target == nil ? !watcher.canApprove : !watcher.canStart))
                }
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 21).padding(.top, 7).padding(.bottom, 18)
        .frame(width: 430)
        .background(dark ? Color(red: 0.095, green: 0.102, blue: 0.12) : Color(red: 0.963, green: 0.969, blue: 0.982))
        .tint(accent)
    }

    private var accessPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: watcher.permission ? "checkmark.circle.fill" : "accessibility")
                    .foregroundStyle(watcher.permission ? green : accent)
                    .font(.system(size: 17))
                Text(watcher.permission ? "Accessibility granted" : "Accessibility required")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button(action: watcher.checkAccess) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless).help("Check Accessibility again")
                .accessibilityLabel("Recheck Accessibility")
                if !watcher.permission {
                    Button("Open Settings", action: watcher.openAccessSettings).controlSize(.small)
                }
            }
            if !watcher.permission && watcher.showAccessHelp {
                Text("Already enabled? Remove the old BlueTap entry in Accessibility, then add this copy with the + button.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show this copy in Finder", action: watcher.revealCopy)
                    .buttonStyle(.link).font(.system(size: 12, weight: .medium))
            }
        }
        .padding(12)
        .background((watcher.permission ? green : accent).opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
    }
    private func choice(_ name: String, enabled: Binding<Bool>) -> some View {
        HStack {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .lineLimit(1).padding(.horizontal, 12).frame(minWidth: 70, minHeight: 27)
                .background(Color(red: 0.02, green: 0.38, blue: 0.78), in: Capsule())
                .opacity(enabled.wrappedValue ? 1.0 : 0.52)
            Spacer()
            Toggle(name, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel("Find " + name)
        }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
    }
    private var windowDescription: String {
        guard let target = watcher.target else { return "Only this window will be watched." }
        return target.title.isEmpty ? "Window \(target.id)" : target.title
    }
    private var primaryTitle: String {
        if running { return "Stop" }
        if watcher.picking { return "Choosing…" }
        if !watcher.buttons.hasAny { return "Enable a button above" }
        if watcher.target == nil { return watcher.approvalApps.isEmpty ? "Turn on an app above" : "Start auto-approving" }
        if watcher.practiceSelected { return watcher.automatic ? "Start practice" : "Start watching" }
        return watcher.automatic ? "Start auto-clicking" : "Start watching"
    }
    private func primaryAction() {
        if running { watcher.stopAll() }
        else if watcher.target == nil { watcher.startApproving() }
        else { watcher.start() }
    }
    private var note: String {
        if approver.active { return "Watching for approval requests…" }
        if !watcher.permission { return "Turn on Accessibility for this copy of BlueTap." }
        if watcher.target == nil && !watcher.picking && !watcher.approvalApps.isEmpty {
            return watcher.note.hasPrefix("Choose") ? "Ready." : watcher.note
        }
        return watcher.note
    }
    private func appRow(_ app: ApprovalApp, enabled: Binding<Bool>) -> some View {
        HStack(spacing: 9) {
            Text(app.name).font(.system(size: 13, weight: .medium))
            Spacer()
            if approver.active, enabled.wrappedValue { Text(status(app)).font(.system(size: 12)).foregroundStyle(.secondary) }
            Toggle(app.name, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(running)
        }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 40)
    }
    private func status(_ app: ApprovalApp) -> String {
        switch approver.states[app.bundleID] {
        case .watching: return "Watching"
        case .notRunning: return "Not open"
        case .noWindow: return "No window on this Space"
        case .stuck(let label): return "“\(label)” is not responding"
        case nil: return "Starting…"
        }
    }
    private var footer: String {
        if approver.active || watcher.target == nil {
            let stop = watcher.shortcut ? " ⌃⌥⌘S to stop." : ""
            return "Approves every request in these apps, including sends, without asking you." + stop
        }
        if watcher.active {
            let stop = watcher.shortcut ? "⌃⌥⌘S to stop." : "Stop from the menu bar."
            return watcher.confirmShortcut ? "⌃⌥⌘Return to press the reviewed button. " + stop : stop
        }
        if watcher.automatic {
            return watcher.practiceSelected
                ? "Practice presses local sample buttons automatically."
                : "Automatically presses matching buttons, including Allow once, without moving your cursor."
        }
        return "Manual review mode. Turn on Auto-press above to click automatically."
    }
}

private struct ActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    let stop: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.white)
            .background(stop ? Color(red: 0.82, green: 0.17, blue: 0.19) : Color(red: 0.03, green: 0.36, blue: 0.86),
                        in: RoundedRectangle(cornerRadius: 12))
            .opacity(enabled ? (configuration.isPressed ? 0.77 : 1) : 0.47)
    }
}
