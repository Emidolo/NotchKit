import AppKit
import ServiceManagement
import SwiftUI

/// App-wide preferences that aren't owned by a widget.
@MainActor @Observable
final class Preferences {
    static let shared = Preferences()
    private static let defaults = UserDefaults.standard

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
    /// The closed notch says when something happens.
    var notices = defaults.object(forKey: "notices") as? Bool ?? true {
        didSet { Preferences.defaults.set(notices, forKey: "notices") }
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
    /// ⌃⌥D for dictation. Taken only once dictation is set up, as other apps use those keys too.
    var dictationShortcut = defaults.object(forKey: "dictationShortcut") as? Bool ?? true {
        didSet {
            Preferences.defaults.set(dictationShortcut, forKey: "dictationShortcut")
            applyShortcut()
        }
    }
    /// The system refused the shortcut, usually because another app has it.
    private(set) var shortcutRefused = false
    private(set) var dictationShortcutRefused = false
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var launchAtLoginError: String?

    func applyShortcut() {
        // The keys the user chose go first, in case they are the ones dictation uses.
        _ = HotKey.setDictation(false)
        shortcutRefused = !HotKey.set(shortcutEnabled ? shortcut : nil)
        dictationShortcutRefused = !HotKey.setDictation(dictationShortcut && DictationModel.shared.ready)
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

/// Asks for a folder.
@MainActor
func chooseFolder(startingAt directory: URL? = nil) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = directory
    return NotchController.shared.during { panel.runModal() == .OK } ? panel.url : nil
}

/// Settings are pages of the notch, made of the same tiles as everything else: white is on.
enum SettingsPage: String {
    case main, home, position, keepAwake, keepAwakeAdvanced

    var title: String {
        switch self {
        case .main: "Settings"
        case .home: "In your notch"
        case .position: "Position"
        case .keepAwake: "Keep awake"
        case .keepAwakeAdvanced: "Advanced"
        }
    }
    var parent: SettingsPage? {
        switch self {
        case .main: nil
        case .home, .position, .keepAwake: .main
        case .keepAwakeAdvanced: .keepAwake
        }
    }
}

struct SettingsView: View {
    let page: SettingsPage
    let notch: NotchController

    var body: some View {
        switch page {
        case .main: MainSettings(notch: notch)
        case .home: HomeSettings(notch: notch)
        case .position: PositionSettings(notch: notch)
        case .keepAwake: KeepAwakeSettings(notch: notch)
        case .keepAwakeAdvanced: KeepAwakeAdvancedSettings()
        }
    }
}

private struct MainSettings: View {
    let notch: NotchController
    private let preferences = Preferences.shared
    private let recorder = ShortcutRecorder.shared
    private let lyrics = LyricsModel.shared
    private let look = MusicLook.shared
    private let youTube = YouTubeModel.shared
    /// The notch now stays quiet over fullscreen apps by itself. Whoever had hidden it completely can still bring it back.
    @State private var hadHidden = Preferences.shared.hideInFullscreen

    var body: some View {
        TileGrid(tiles: tiles, scale: notch.homeScale, note: recorder.recording ? "Press the new keys. Delete for none, Esc to cancel" : "White is on",
                 problem: problem)
            .onDisappear { recorder.stop() }
    }

    private var problem: String? {
        if recorder.recording { return nil }
        if let error = preferences.launchAtLoginError { return error }
        return preferences.shortcutEnabled && preferences.shortcutRefused ? "Another app is probably using that shortcut. Record a different one" : nil
    }

    private var tiles: [Tile] {
        let installed = Bundle.main.bundlePath.hasPrefix("/Applications/")
        return [
            Tile(title: "In your notch", icon: "rectangle.grid.1x2", leads: true, hint: "Choose what Home offers") { notch.show(SettingsPage.home) },
            Tile(title: "Keep awake", icon: Widget.keepAwake.icon, leads: true, hint: "Choose when your Mac stays awake by itself") { notch.show(SettingsPage.keepAwake) },
            Tile(title: "Position", icon: notch.edge.icon, leads: true, hint: "Choose the side of the screen") { notch.show(SettingsPage.position) },
            Tile(title: "Shortcut", icon: "keyboard", symbols: recorder.recording ? "…" : preferences.shortcutEnabled ? preferences.shortcut.label : "None",
                 on: recorder.recording ? true : nil, hint: "Opens the notch from anywhere. Click to change it") {
                if recorder.recording { recorder.stop() } else { recorder.start() }
            },
            Tile(title: "Open at login", icon: "power", on: preferences.launchAtLogin,
                 hint: installed ? "NotchKit is there when you turn on your Mac" : "Move NotchKit to Applications first, so your Mac can find it") {
                preferences.setLaunchAtLogin(!preferences.launchAtLogin)
            },
            Tile(title: "Lyrics", icon: "quote.bubble", on: lyrics.enabled, hint: "Sends the title and artist to lrclib.net") { lyrics.enabled.toggle() },
            Tile(title: "Glow", icon: "sparkle", on: look.glow != .off, hint: "Colors the glass with the song’s cover") { look.glow = look.glow == .off ? .cover : .off },
            Tile(title: "Copied links", icon: "link", on: youTube.detectClipboard, hint: "Copy a YouTube link and the notch offers to download it") { youTube.detectClipboard.toggle() },
            Tile(title: "Notices", icon: "bell", on: preferences.notices, hint: "New songs, finished files, your next event, battery and headphones") { preferences.notices.toggle() },
        ] + (hadHidden ? [Tile(title: "Hide in fullscreen", icon: "arrow.up.left.and.arrow.down.right", on: preferences.hideInFullscreen,
                               hint: "Hides it completely over fullscreen apps") { preferences.hideInFullscreen.toggle() }] : [])
    }
}

private struct PositionSettings: View {
    let notch: NotchController

    var body: some View {
        TileGrid(tiles: NotchGeometry.Edge.allCases.map { edge in
            Tile(title: edge.rawValue.capitalized, icon: edge.icon, on: notch.edge == edge) {
                notch.edge = edge
                // It has moved out from under the cursor, so it closes by itself unless the cursor follows.
                notch.peek()
            }
        }, scale: notch.homeScale)
    }
}

extension NotchGeometry.Edge {
    var icon: String {
        switch self {
        case .top: "rectangle.topthird.inset.filled"
        case .bottom: "rectangle.bottomthird.inset.filled"
        case .left: "rectangle.leadingthird.inset.filled"
        case .right: "rectangle.trailingthird.inset.filled"
        }
    }
}

/// Picks what Home offers; the numbers are the order, which is the order of picking. The rest stays in All tools.
private struct HomeSettings: View {
    let notch: NotchController
    private let store = WidgetStore.shared

    var body: some View {
        let picked = store.chosenActions.map(\.id), full = picked.count >= WidgetStore.homeLimit
        TileGrid(tiles: [Tile(title: "Now playing", icon: Widget.music.icon, on: store.showsMusicOnHome, hint: "The song, beside the rest") {
            store.showsMusicOnHome.toggle()
        }] + WidgetStore.registry.filter { $0.id != Widget.music.id }.map { widget in
            let place = picked.firstIndex(of: widget.id)
            return Tile(title: widget.title, icon: widget.icon, on: place != nil, number: place.map { $0 + 1 }, enabled: place != nil || !full,
                        hint: place == nil && full ? "Turn one off first" : widget.needs ?? "") { store.setOnHome(widget.id, place == nil) }
        }, scale: notch.homeScale, note: "Up to \(WidgetStore.homeLimit), in the order you pick them")
    }
}

/// Listens for the next key combination. Delete turns the shortcut off, Esc cancels.
@MainActor @Observable
final class ShortcutRecorder {
    static let shared = ShortcutRecorder()
    private(set) var recording = false
    @ObservationIgnored private var monitor: Any?

    func start() {
        guard !recording else { return }
        recording = true
        NotchController.shared.takeKeys()
        // Otherwise pressing the current shortcut again would close the notch.
        _ = HotKey.set(nil)
        _ = HotKey.setDictation(false)
        // Only sees keys while the notch has the keyboard, and swallows them so they don't type anywhere.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { ShortcutRecorder.shared.take(event) }
            return nil
        }
    }

    private func take(_ event: NSEvent) {
        let preferences = Preferences.shared, shortcut = Shortcut(event: event)
        if let shortcut {
            preferences.shortcut = shortcut
            preferences.shortcutEnabled = true
        } else if event.keyCode == 51 {
            preferences.shortcutEnabled = false
        }
        if shortcut != nil || [51, 53].contains(event.keyCode) { stop() }
    }

    func stop() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Preferences.shared.applyShortcut()
    }
}
