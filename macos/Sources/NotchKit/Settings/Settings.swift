import AppKit
import ServiceManagement
import SwiftUI

/// App-wide preferences that aren't owned by a widget.
@MainActor @Observable
final class Preferences {
    static let shared = Preferences()
    private static let defaults = UserDefaults.standard

    /// The Settings page on show.
    var page = SettingsPage.main
    /// Seconds the cursor must rest on the notch before it opens.
    var hoverDelay = defaults.double(forKey: "hoverDelay") {
        didSet { Preferences.defaults.set(hoverDelay, forKey: "hoverDelay") }
    }
    var hideInFullscreen = defaults.bool(forKey: "hideInFullscreen") {
        didSet {
            Preferences.defaults.set(hideInFullscreen, forKey: "hideInFullscreen")
            NotchController.shared.updateVisibility()
        }
    }
    var shortcutEnabled = defaults.object(forKey: "shortcutEnabled") as? Bool ?? true {
        didSet {
            Preferences.defaults.set(shortcutEnabled, forKey: "shortcutEnabled")
            applyShortcut()
        }
    }
    var shortcut = defaults.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard {
        didSet {
            Preferences.defaults.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut")
            applyShortcut()
        }
    }
    /// The system refused the shortcut, usually because another app has it.
    private(set) var shortcutRefused = false
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var launchAtLoginError: String?

    func applyShortcut() {
        shortcutRefused = !HotKey.set(shortcutEnabled ? shortcut : nil)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// Asks for a folder. The app has to come forward for the dialog to take keys.
@MainActor
func chooseFolder(startingAt directory: URL? = nil) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = directory
    NSApp.activate(ignoringOtherApps: true)
    return panel.runModal() == .OK ? panel.url : nil
}

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(_ page: SettingsPage = .main) {
        Preferences.shared.page = page
        if window == nil {
            let created = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            created.title = "NotchKit Settings"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            // Opens on the Space you're in, including over a fullscreen app, instead of back on the desktop.
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.center()
            window = created
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// One short page, and a few more behind it.
enum SettingsPage: String {
    case main, home, keepAwake, keepAwakeAdvanced

    var title: String {
        switch self {
        case .main: "Settings"
        case .home: "In your notch"
        case .keepAwake: "Keep Awake"
        case .keepAwakeAdvanced: "Advanced"
        }
    }
    var parent: SettingsPage? {
        switch self {
        case .main: nil
        case .home, .keepAwake: .main
        case .keepAwakeAdvanced: .keepAwake
        }
    }
}

struct SettingsView: View {
    private let preferences = Preferences.shared

    var body: some View {
        VStack(spacing: 0) {
            if let parent = preferences.page.parent {
                HStack {
                    Button { preferences.page = parent } label: {
                        Label(parent.title, systemImage: "chevron.left").contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .keyboardShortcut("[", modifiers: .command)
                    .accessibilityLabel("Back to \(parent.title)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(preferences.page.title).font(.headline)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
                .padding(.horizontal, 20).padding(.top, 14)
            }
            switch preferences.page {
            case .main: MainSettings()
            case .home: HomeSettings()
            case .keepAwake: KeepAwakeSettings()
            case .keepAwakeAdvanced: KeepAwakeAdvancedSettings()
            }
        }
        .frame(width: 460, height: 560)
    }
}

/// A row that leads to another page.
struct PageLink: View {
    let title: String
    var detail = ""
    let page: SettingsPage

    var body: some View {
        Button { Preferences.shared.page = page } label: {
            HStack(spacing: 6) {
                Text(title)
                Spacer()
                Text(detail).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MainSettings: View {
    @Bindable private var preferences = Preferences.shared
    @Bindable private var notch = NotchController.shared
    @Bindable private var youTube = YouTubeModel.shared
    @Bindable private var lyrics = LyricsModel.shared
    private let store = WidgetStore.shared
    private let look = MusicLook.shared
    /// The notch now stays quiet over fullscreen apps by itself. Whoever had hidden it completely can still bring it back.
    @State private var hadHidden = Preferences.shared.hideInFullscreen

    var body: some View {
        Form {
            Section {
                PageLink(title: "In your notch", detail: "\(store.homeActions.count) of \(WidgetStore.homeLimit)", page: .home)
                PageLink(title: "Keep awake automatically", detail: KeepAwake.shared.automaticSummary, page: .keepAwake)
            }

            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { preferences.launchAtLogin }, set: { preferences.setLaunchAtLogin($0) }))
                if let error = preferences.launchAtLoginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                } else if !Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    Text("Move NotchKit to Applications first, so your Mac can find it at login.").font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Shortcut") { ShortcutRecorder() }
                if preferences.shortcutEnabled, preferences.shortcutRefused {
                    Text("macOS refused this shortcut. Another app is probably using it; record a different one.")
                        .font(.caption).foregroundStyle(.red)
                }
                Picker("Position", selection: $notch.edge) {
                    Text("Top").tag(NotchGeometry.Edge.top)
                    Text("Bottom").tag(NotchGeometry.Edge.bottom)
                    Text("Left").tag(NotchGeometry.Edge.left)
                    Text("Right").tag(NotchGeometry.Edge.right)
                }
                if hadHidden { Toggle("Hide completely over fullscreen apps", isOn: $preferences.hideInFullscreen) }
            }

            Section("Music") {
                Toggle(isOn: $lyrics.enabled) {
                    Text("Lyrics")
                    Text("Sends the title and artist to lrclib.net.")
                }
                Toggle("Glow", isOn: Binding(get: { look.glow != .off }, set: { look.glow = $0 ? .cover : .off }))
            }

            Section("Downloads") {
                Toggle("Offer when I copy a YouTube link", isOn: $youTube.detectClipboard)
                LabeledContent("Save to") {
                    Button(youTube.directory.lastPathComponent) {
                        if let url = chooseFolder(startingAt: youTube.directory) { youTube.directory = url }
                    }
                    .help(youTube.directory.path)
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Click, then press the new combination. Delete turns the shortcut off, Esc cancels.
private struct ShortcutRecorder: View {
    private let preferences = Preferences.shared
    @State private var monitor: Any?

    var body: some View {
        Button(monitor != nil ? "Press a shortcut…" : preferences.shortcutEnabled ? preferences.shortcut.label : "None") {
            monitor == nil ? start() : stop()
        }
        .help("Click, then press the keys. Needs ⌘, ⌥ or ⌃. Delete turns it off, Esc cancels.")
        .onDisappear(perform: stop)
    }

    private func start() {
        // Only sees keys while this window has focus, and swallows them so they don't type anywhere.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                let shortcut = Shortcut(event: event)
                if let shortcut {
                    preferences.shortcut = shortcut
                    preferences.shortcutEnabled = true
                } else if event.keyCode == 51 {
                    preferences.shortcutEnabled = false
                }
                if shortcut != nil || [51, 53].contains(event.keyCode) { stop() }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Picks and orders what Home offers. The rest stays in the notch's tools menu.
private struct HomeSettings: View {
    @Bindable private var store = WidgetStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { store.showsMusicOnHome }, set: { store.setMusicOnHome($0) })) {
                Label("Now playing", systemImage: Widget.music.icon).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            List {
                ForEach(store.actions) { widget in
                    let on = store.isOnHome(widget.id)
                    let full = !on && store.homeActions.count >= WidgetStore.homeLimit
                    HStack(spacing: 10) {
                        Image(systemName: widget.icon).frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(widget.title)
                            if let needs = widget.needs { Text(needs).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Toggle(widget.title, isOn: Binding(get: { on }, set: { store.setOnHome(widget.id, $0) }))
                            .labelsHidden().toggleStyle(.switch).disabled(full)
                            .help(full ? "Turn one off first" : "")
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 34)
                }
                .onMove { store.moveActions(from: $0, to: $1) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            Text("Choose up to \(WidgetStore.homeLimit) and drag to order them. The others stay in the notch’s tools menu.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
    }
}
