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

/// Stay awake for how long. The tile in use is white; pressing it again stops.
struct KeepAwakeView: View {
    private let keepAwake = KeepAwake.shared

    var body: some View {
        let notch = NotchController.shared
        TileGrid(tiles: [until("Until I stop", "infinity", nil), until("15 min", "clock", 15), until("30 min", "clock", 30), until("1 hour", "clock", 60),
                         until("2 hours", "clock", 120), until("5 hours", "clock", 300),
                         Tile(title: "Screen off", icon: "moon", on: keepAwake.rules.allowDisplaySleep, hint: "The Mac stays awake, but its screen can turn off") {
                             keepAwake.rules.allowDisplaySleep.toggle()
                         },
                         Tile(title: "Automatic", icon: "wand.and.stars", leads: true, hint: "Choose when your Mac stays awake by itself") {
                             notch.show(SettingsPage.keepAwake)
                         }],
                 scale: notch.homeScale, note: status, problem: keepAwake.blocked)
    }

    private func until(_ title: String, _ icon: String, _ minutes: Int?) -> Tile {
        let on = keepAwake.manualUntil != nil && keepAwake.manualMinutes == minutes
        return Tile(title: title, icon: icon, on: on) { if on { keepAwake.turnOff() } else { keepAwake.turnOn(minutes: minutes) } }
    }

    private var status: String {
        if let until = keepAwake.manualUntil, until != .distantFuture { return "Awake until \(until.formatted(date: .omitted, time: .shortened))" }
        if let claude = keepAwake.claude?.event, claude != .working { return claude.label }
        guard let first = keepAwake.reasons.first else { return "Your Mac sleeps as usual" }
        return "Awake: " + first + (keepAwake.reasons.count > 1 ? " and \(keepAwake.reasons.count - 1) more" : "")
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
