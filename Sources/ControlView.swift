import SwiftUI

struct ControlView: View {
    @ObservedObject var watcher: Watcher
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var accent: Color { dark ? Color(red: 0.26, green: 0.65, blue: 1) : Color(red: 0.02, green: 0.34, blue: 0.83) }
    private var green: Color { dark ? .mint : Color(red: 0, green: 0.46, blue: 0.31) }
    private var panel: Color { dark ? .white.opacity(0.055) : .white }
    private var state: String {
        if watcher.active { return "Auto-clicking" }
        if watcher.target != nil { return "Preview" }
        return watcher.picking ? "Selecting" : "Idle"
    }
    private var marker: Color { watcher.active ? green : watcher.target == nil ? .secondary : accent }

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

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    section("Window")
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
                            Text(watcher.target?.appName ?? "Choose window…")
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
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    section("Blue buttons to click")
                    Spacer()
                    Label("Cursor stays put", systemImage: "cursorarrow")
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    choice("Send", enabled: $watcher.send)
                    Divider().padding(.horizontal, 14)
                    choice("Accept request", enabled: $watcher.accept)
                }
                .background(panel, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.07)))
                .disabled(watcher.active)
            }

            if !watcher.permission {
                HStack(spacing: 10) {
                    Image(systemName: "accessibility").font(.system(size: 19)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Accessibility required").font(.system(size: 13, weight: .semibold))
                        Text("Enable BlueTap to click.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Settings", action: watcher.allow).controlSize(.regular)
                }
                .padding(12).background(accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: watcher.active ? "waveform.path.ecg" : "viewfinder")
                        .foregroundStyle(watcher.active ? green : accent)
                    Text(watcher.note).font(.system(size: 12, weight: .medium))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.frame(minHeight: 20, alignment: .leading)
                if watcher.active || watcher.count > 0 {
                    HStack {
                        Text(watcher.count == 1 ? "1 press" : "\(watcher.count) presses")
                            .monospacedDigit()
                        Spacer()
                        if !watcher.last.isEmpty { Text("Last · " + watcher.last) }
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    if watcher.target != nil && !watcher.active {
                        Button(action: { watcher.stop() }) {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                                .frame(width: 42, height: 42).background(panel, in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).help("End preview").accessibilityLabel("End preview")
                    }
                    Button(action: primaryAction) {
                        HStack(spacing: 8) {
                            Image(systemName: watcher.active ? "stop.fill" : watcher.target == nil ? "macwindow" : "cursorarrow.click")
                            Text(primaryTitle)
                        }.font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ActionStyle(stop: watcher.active))
                    .disabled(watcher.picking || (watcher.target != nil && !watcher.active && !watcher.canStart))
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
        .frame(width: 390)
        .background(dark ? Color(red: 0.095, green: 0.102, blue: 0.12) : Color(red: 0.963, green: 0.969, blue: 0.982))
        .tint(accent)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
    }
    private func choice(_ name: String, enabled: Binding<Bool>) -> some View {
        HStack {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .padding(.horizontal, 18).frame(minWidth: 80, minHeight: 27)
                .background(Color(red: 0.02, green: 0.38, blue: 0.78), in: Capsule())
                .opacity(enabled.wrappedValue ? 1.0 : 0.52)
            Spacer()
            Toggle(name, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel("Click " + name)
        }.padding(.horizontal, 14).frame(height: 48)
    }
    private var windowDescription: String {
        guard let target = watcher.target else { return "Only this window will be watched." }
        return target.title.isEmpty ? "Window \(target.id)" : target.title
    }
    private var primaryTitle: String {
        if watcher.active { return "Stop" }
        if watcher.target == nil { return watcher.picking ? "Choosing…" : "Choose window" }
        if !watcher.send && !watcher.accept { return "Enable a button above" }
        return "Start auto-clicking"
    }
    private func primaryAction() {
        if watcher.active { watcher.stop() }
        else if watcher.target == nil { watcher.choose() }
        else { watcher.start() }
    }
    private var footer: String {
        if watcher.active {
            return watcher.shortcut ? "Press ⌃⌥⌘S or use the menu bar to stop." : "Use the BlueTap menu bar icon to stop."
        }
        return "Auto-clicking can send messages and approve requests without reviewing their contents."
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
