import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor extension Widget {
    static let keepAwake = Widget(id: "keepAwake", title: "Keep Awake", icon: "cup.and.saucer", indicator: {
        let keepAwake = KeepAwake.shared
        guard keepAwake.isActive || keepAwake.claude != nil else { return nil }
        return AnyView(HStack(spacing: 4) {
            if let claude = keepAwake.claude?.event {
                Image(systemName: claude.symbol).foregroundStyle(claude.color).accessibilityLabel(claude.label)
            }
            if let until = keepAwake.manualUntil, until != .distantFuture {
                Text(until, style: .timer).monospacedDigit().accessibilityLabel("Keep awake time left")
            } else if keepAwake.isActive {
                Image(systemName: "cup.and.saucer.fill").accessibilityLabel("Keeping awake")
            }
        }
        .font(.system(size: 10, weight: .medium)))
    }) {
        AnyView(KeepAwakeView())
    }
}

extension ClaudeEvent {
    var label: String {
        switch self {
        case .working: "Claude is working…"
        case .finished, .ended: "Claude finished"
        case .input: "Claude needs input"
        }
    }
    var symbol: String {
        switch self {
        case .working: "sparkles"
        case .finished, .ended: "checkmark.circle.fill"
        case .input: "exclamationmark.bubble.fill"
        }
    }
    var color: Color {
        switch self {
        case .working: .orange
        case .finished, .ended: .green
        case .input: .yellow
        }
    }
}

struct KeepAwakeView: View {
    @Bindable private var keepAwake = KeepAwake.shared
    @State private var customMinutes = ""

    var body: some View {
        HStack(spacing: 14) {
            Button {
                if keepAwake.manualUntil == nil { keepAwake.turnOn(minutes: nil) } else { keepAwake.turnOff() }
            } label: {
                Image(systemName: keepAwake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 24))
                    .frame(width: 60, height: 60)
                    .background(keepAwake.isActive ? Color.orange.opacity(0.85) : Color.white.opacity(0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(keepAwake.manualUntil == nil ? "Keep awake until turned off" : "Stop keeping awake")
            .accessibilityLabel(keepAwake.manualUntil == nil ? "Keep awake" : "Stop keeping awake")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(keepAwake.isActive ? "Keeping awake" : "Sleep allowed").font(.headline)
                    if let until = keepAwake.manualUntil, until != .distantFuture {
                        Text(until, style: .timer).font(.headline.monospacedDigit()).foregroundStyle(.orange)
                    }
                }
                Text(detail).font(.caption).foregroundStyle(keepAwake.blocked == nil ? Color.secondary : Color.orange).lineLimit(1)
                    .help(keepAwake.reasons.joined(separator: "\n"))
                HStack(spacing: 4) {
                    ForEach([15, 30, 60, 120], id: \.self) { minutes in
                        Button(minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h") { keepAwake.turnOn(minutes: minutes) }
                            .help("Keep awake for \(minutes) minutes")
                    }
                    TextField("min", text: $customMinutes)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 44)
                        .onSubmit {
                            if let minutes = Int(customMinutes), (1...1440).contains(minutes) { keepAwake.turnOn(minutes: minutes) }
                            customMinutes = ""
                        }
                        .help("Custom duration in minutes, then Return")
                }
                if let claude = keepAwake.claude?.event {
                    Label(claude.label, systemImage: claude.symbol).font(.caption).foregroundStyle(claude.color)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                Toggle("Allow display sleep", isOn: $keepAwake.rules.allowDisplaySleep)
                    .help("Keep the system awake but let the screen turn off.")
                Button("Rules…") { NotchController.shared.show(SettingsPage.keepAwake) }
                    .help("Automatic rules, closed-lid mode, Claude Code and the session log")
            }
        }
        .controlSize(.small)
    }

    private var detail: String {
        if let blocked = keepAwake.blocked { return blocked }
        guard let first = keepAwake.reasons.first else { return "Turn on, or pick a duration." }
        return keepAwake.reasons.count > 1 ? "\(first) (+\(keepAwake.reasons.count - 1) more)" : first
    }
}

// MARK: - Rules

/// The hooks that let Claude Code report to the notch, added and removed by the bundled Scripts/claude-hooks.py,
/// the same script the README describes running by hand.
@MainActor @Observable
final class ClaudeHooks {
    static let shared = ClaudeHooks()

    private(set) var installed = false
    private(set) var error: String?

    private init() { check() }

    func check() {
        let settings = try? String(contentsOfFile: NSHomeDirectory() + "/.claude/settings.json", encoding: .utf8)
        installed = settings?.contains("\"_notchkit\"") ?? false
    }

    func run(_ action: String) async {
        guard let script = Bundle.main.url(forResource: "claude-hooks", withExtension: "py") else { return error = "The hook script is missing from the app." }
        let result = await runTool(URL(fileURLWithPath: "/usr/bin/python3"), [script.path, action])
        error = result.status == 0 ? nil : Tool.lastError(result, fallback: "The script failed.")
        check()
    }
}

extension ClaudeHooks {
    /// Changing another app's settings takes a clear yes.
    func offer() async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Let Claude Code report to NotchKit?"
        alert.informativeText = "This adds hooks to ~/.claude/settings.json and keeps a backup of the file next to it. New Claude Code sessions will use them."
        alert.addButton(withTitle: "Add Hooks")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let yes = alert.runModal() == .alertFirstButtonReturn
        NotchController.shared.expand()
        if yes { await run("install") }
        return installed
    }
}

/// When the Mac stays awake by itself.
struct KeepAwakeSettings: View {
    let notch: NotchController
    @Bindable private var keepAwake = KeepAwake.shared
    private let hooks = ClaudeHooks.shared

    var body: some View {
        TileGrid(tiles: [
            rule("Downloads", "arrow.down.circle", \.whileBusy, "Stays awake while NotchKit downloads or converts"),
            Tile(title: "Claude Code", icon: "terminal", on: keepAwake.rules.whileClaude && hooks.installed, hint: "Stays awake while Claude Code is working") {
                if keepAwake.rules.whileClaude || hooks.installed {
                    keepAwake.rules.whileClaude = !(keepAwake.rules.whileClaude && hooks.installed)
                }
                if !hooks.installed { Task { keepAwake.rules.whileClaude = await hooks.offer() } }
            },
            Tile(title: "Apps", icon: "macwindow", on: keepAwake.rules.whileApps, hint: "Stays awake while the apps you pick in Advanced are open") {
                keepAwake.rules.whileApps.toggle()
                if keepAwake.rules.whileApps, keepAwake.rules.apps.isEmpty {
                    keepAwake.addApp()
                    if keepAwake.rules.apps.isEmpty { keepAwake.rules.whileApps = false }
                }
            },
            rule("Plugged in", "powerplug", \.whileOnAC, "Stays awake while the Mac is charging"),
            rule("Display", "display", \.whileExternalDisplay, "Stays awake while an external display is connected"),
            rule("Low battery", "battery.25percent", \.batteryFloorEnabled, "Lets it sleep below \(keepAwake.rules.batteryFloor)%, whatever else is on"),
            rule("Screen off", "moon", \.allowDisplaySleep, "The Mac stays awake, but its screen can turn off"),
            Tile(title: "Advanced", icon: "slider.horizontal.3", leads: true, hint: "Your apps, processes, closed lid and recent sessions") { notch.show(SettingsPage.keepAwakeAdvanced) },
        ], scale: notch.homeScale, note: "When your Mac stays awake by itself", problem: hooks.error)
        .onAppear { hooks.check() }
    }

    private func rule(_ title: String, _ icon: String, _ key: WritableKeyPath<KeepAwakeRules, Bool>, _ hint: String) -> Tile {
        Tile(title: title, icon: icon, on: keepAwake.rules[keyPath: key], hint: hint) { keepAwake.rules[keyPath: key].toggle() }
    }
}

extension KeepAwake {
    func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        let ok = panel.runModal() == .OK
        // The notch closes when the cursor leaves for the dialog.
        NotchController.shared.expand()
        guard ok, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier,
              !rules.apps.contains(where: { $0.bundleID == bundleID }) else { return }
        rules.apps.append(.init(bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent))
    }
}

@MainActor private func ruleRow(_ toggle: some View, remove: @escaping () -> Void) -> some View {
    HStack {
        toggle
        Spacer()
        iconButton("minus.circle", "Remove", action: remove)
    }
    .padding(.leading, 16)
}

/// Everything that is there for the few who need it.
struct KeepAwakeAdvancedSettings: View {
    @Bindable private var keepAwake = KeepAwake.shared
    private let hooks = ClaudeHooks.shared
    @State private var newProcess = ""

    var body: some View {
        Form {
            Section("Also stay awake") {
                Toggle("While certain apps are open", isOn: $keepAwake.rules.whileApps)
                if keepAwake.rules.whileApps {
                    ForEach($keepAwake.rules.apps) { $app in
                        ruleRow(Toggle(app.name, isOn: $app.enabled)) { keepAwake.rules.apps.removeAll { $0.id == app.id } }
                    }
                    Button("Add App…") { keepAwake.addApp() }
                }
                Toggle("While certain processes are running", isOn: $keepAwake.rules.whileProcesses)
                if keepAwake.rules.whileProcesses {
                    ForEach($keepAwake.rules.processes) { $process in
                        ruleRow(Toggle(process.name, isOn: $process.enabled)) { keepAwake.rules.processes.removeAll { $0.id == process.id } }
                    }
                    TextField("Add a process name, then Return", text: $newProcess).onSubmit {
                        let name = newProcess.trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty, !keepAwake.rules.processes.contains(where: { $0.name == name }) {
                            keepAwake.rules.processes.append(.init(name: name))
                        }
                        newProcess = ""
                    }
                }
            }

            Section("Claude Code") {
                Toggle("Play a sound when it finishes or needs you", isOn: $keepAwake.rules.claudeSound)
                if hooks.installed {
                    LabeledContent("Hooks in ~/.claude/settings.json") { Button("Remove") { Task { await hooks.run("remove") } } }
                }
                if let error = hooks.error { Text(error).font(.caption).foregroundStyle(.red) }
            }

            Section("Closed lid") {
                Text("""
                    With the lid closed, macOS only stays awake when it is on power with an external display attached. \
                    To stay awake with the lid closed and nothing attached, NotchKit can switch system sleep off entirely \
                    while keep-awake is active.
                    """).font(.callout)
                Label("""
                    A closed MacBook cannot cool itself well. Never put it in a bag like this. NotchKit switches sleep back on \
                    when keep-awake ends, on battery below \(max(keepAwake.rules.batteryFloor, 10))%, when the Mac runs hot, and when it quits.
                    """, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                if keepAwake.closedLid.helperInstalled {
                    Toggle("Stay awake with the lid closed", isOn: Binding(get: { keepAwake.closedLid.enabled }, set: { keepAwake.closedLid.setEnabled($0) }))
                    Button("Remove Helper…") { Task { await keepAwake.closedLid.removeHelper() } }
                } else {
                    Button("Install Helper…") { Task { await keepAwake.closedLid.installHelper() } }
                    Text("Asks for your password once to add a rule to \(ClosedLid.rulePath) that lets NotchKit run “pmset -a disablesleep” and nothing else.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let note = keepAwake.closedLid.note { Text(note).font(.caption).foregroundStyle(.red) }
            }

            Section("Recent sessions") {
                if keepAwake.log.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                ForEach(keepAwake.log.prefix(20)) { session in
                    HStack {
                        Text(session.start.formatted(date: .abbreviated, time: .shortened))
                        Text(Duration.seconds(session.end.timeIntervalSince(session.start)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(session.reason).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
        }
        .formStyle(.grouped)
        // The glass is the background.
        .scrollContentBackground(.hidden)
        .onAppear { hooks.check() }
    }
}
