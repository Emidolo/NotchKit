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
                Button("Rules…") { SettingsWindow.show(.keepAwake) }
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

extension KeepAwake {
    /// How many of the automatic rules can act, for the row that leads to them.
    var automaticSummary: String {
        let on = [rules.whileBusy, rules.whileClaude && ClaudeHooks.shared.installed, rules.whileApps, rules.whileOnAC,
                  rules.whileExternalDisplay, rules.whileProcesses].filter { $0 }.count
        return on == 0 ? "Off" : "\(on) on"
    }
}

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

/// The rules most people want.
struct KeepAwakeSettings: View {
    @Bindable private var keepAwake = KeepAwake.shared
    private let hooks = ClaudeHooks.shared
    @State private var askingForHooks = false

    var body: some View {
        Form {
            Section("Stay awake") {
                Toggle("While downloading or converting", isOn: $keepAwake.rules.whileBusy)
                Toggle("While Claude Code is working", isOn: Binding(
                    get: { keepAwake.rules.whileClaude && hooks.installed },
                    set: { on in
                        if on, !hooks.installed { askingForHooks = true } else { keepAwake.rules.whileClaude = on }
                    }))
                if let error = hooks.error { Text(error).font(.caption).foregroundStyle(.red) }
                Toggle("While certain apps are open", isOn: $keepAwake.rules.whileApps)
                if keepAwake.rules.whileApps {
                    ForEach($keepAwake.rules.apps) { $app in
                        ruleRow(Toggle(app.name, isOn: $app.enabled)) { keepAwake.rules.apps.removeAll { $0.id == app.id } }
                    }
                    Button("Add App…") { addApp() }
                }
            }
            Section("Battery") {
                Toggle("Stop below \(keepAwake.rules.batteryFloor)%", isOn: $keepAwake.rules.batteryFloorEnabled)
            }
            Section {
                PageLink(title: "Advanced", page: .keepAwakeAdvanced)
            }
        }
        .formStyle(.grouped)
        .onAppear { hooks.check() }
        .alert("Let Claude Code report to NotchKit?", isPresented: $askingForHooks) {
            Button("Add Hooks") {
                Task {
                    await hooks.run("install")
                    if hooks.installed { keepAwake.rules.whileClaude = true }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This adds hooks to ~/.claude/settings.json and keeps a backup of the file next to it. New Claude Code sessions will use them.")
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier,
              !keepAwake.rules.apps.contains(where: { $0.bundleID == bundleID }) else { return }
        keepAwake.rules.apps.append(.init(bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent))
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
                Toggle("While plugged in", isOn: $keepAwake.rules.whileOnAC)
                Toggle("While an external display is connected", isOn: $keepAwake.rules.whileExternalDisplay)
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

            Section("Display") {
                Toggle("Let the screen turn off", isOn: $keepAwake.rules.allowDisplaySleep)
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
        .onAppear { hooks.check() }
    }
}
