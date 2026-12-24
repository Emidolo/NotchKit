import SwiftUI

/// One tool in the expanded notch. Each feature defines its own `static let` in an extension,
/// next to its view and view model, and is listed in `WidgetStore.registry` below.
struct Widget: Identifiable {
    let id: String
    let title: String
    /// SF Symbol name for the tab.
    let icon: String
    /// What has to be set up before it works, said before anyone picks it.
    var needs: String? = nil
    /// Small view shown beside the collapsed notch while the widget has something going on; nil when idle.
    var indicator: (@MainActor () -> AnyView?)? = nil
    let view: () -> AnyView
}

/// The standard indicator: a ring that fills as work completes.
struct ProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
            Circle().trim(from: 0, to: max(0.03, min(fraction, 1)))
                .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 14, height: 14)
        .accessibilityLabel("\(Int(fraction * 100)) percent")
    }
}

/// Compact empty state; the panel is too short for ContentUnavailableView.
struct EmptyHint: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }
}

/// Small borderless icon button used in widget rows and toolbars.
@MainActor func iconButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: icon).frame(width: 18, height: 18).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(label)
    .accessibilityLabel(label)
}

/// Which widgets exist, which are switched on, and in what order.
@MainActor @Observable
final class WidgetStore {
    static let shared = WidgetStore()
    /// The central widget list: everything the app has, in default order. A new widget is added here.
    static let registry: [Widget] = [.music, .youTube, .converter, .keepAwake, .limits, .ask, .typer, .wallpaper]
        + (VoiceModel.available ? [.voice] : [])

    private(set) var order: [String] { didSet { UserDefaults.standard.set(order, forKey: "widgetOrder") } }
    private(set) var disabled: Set<String> { didSet { UserDefaults.standard.set(Array(disabled), forKey: "disabledWidgets") } }

    /// Ids of the widgets offered on Home. nil until the user chooses, so the default can follow what's installed.
    private(set) var home: [String]? { didSet { UserDefaults.standard.set(home, forKey: "homeWidgets") } }

    private init() {
        home = UserDefaults.standard.stringArray(forKey: "homeWidgets")
        order = WidgetStore.resolve(saved: UserDefaults.standard.stringArray(forKey: "widgetOrder") ?? [], known: WidgetStore.registry.map(\.id))
        disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledWidgets") ?? [])
    }

    /// The saved order, minus widgets that no longer exist, plus new ones at the end.
    nonisolated static func resolve(saved: [String], known: [String]) -> [String] {
        var kept: [String] = []
        for id in saved where known.contains(id) && !kept.contains(id) { kept.append(id) }
        return kept + known.filter { !kept.contains($0) }
    }

    /// Every widget in the user's order, for Settings.
    var all: [Widget] { order.compactMap { id in WidgetStore.registry.first { $0.id == id } } }
    /// The widgets shown as tabs.
    var visible: [Widget] { all.filter { !disabled.contains($0.id) } }

    static let homeLimit = 4

    /// What Home offers, in the user's order. Music has its own place there.
    var homeActions: [Widget] {
        let chosen = home ?? WidgetStore.defaultHome(hasAgents: WidgetStore.hasAgents)
        return Array(visible.filter { $0.id != Widget.music.id && chosen.contains($0.id) }.prefix(WidgetStore.homeLimit))
    }

    /// The three that need no account or permission, and the limits for those who have some.
    nonisolated static func defaultHome(hasAgents: Bool) -> [String] {
        ["youtube", "converter", "keepAwake"] + (hasAgents ? ["limits"] : [])
    }

    private static let hasAgents = Tool.find("claude") != nil || Tool.find("codex") != nil

    func isOnHome(_ id: String) -> Bool { homeActions.contains { $0.id == id } }

    /// Home holds four; a fifth is refused. Picking a switched-off widget switches it on.
    func setOnHome(_ id: String, _ on: Bool) {
        var ids = homeActions.map(\.id).filter { $0 != id }
        if on {
            guard ids.count < WidgetStore.homeLimit else { return }
            ids.append(id)
            if !isEnabled(id) { setEnabled(id, true) }
            // Home follows the general order, so the newest pick goes right after the others.
            order = WidgetStore.placing(id, after: ids.dropLast(), in: order)
        }
        home = ids
    }

    nonisolated static func placing(_ id: String, after others: [String], in order: [String]) -> [String] {
        var order = order.filter { $0 != id }
        let last = order.lastIndex(where: others.contains)
        order.insert(id, at: last.map { $0 + 1 } ?? min(1, order.count))
        return order
    }

    func isEnabled(_ id: String) -> Bool { !disabled.contains(id) }

    /// A switched-off widget also stops working in the background (no keep-awake, no clipboard prompts).
    func setEnabled(_ id: String, _ on: Bool) {
        if on { disabled.remove(id) } else { disabled.insert(id) }
        if id == Widget.voice.id, !on { VoiceModel.shared.setOn(false) }
        KeepAwake.shared.evaluate()
    }

    private var musicOnHome = UserDefaults.standard.object(forKey: "musicOnHome") as? Bool ?? true {
        didSet { UserDefaults.standard.set(musicOnHome, forKey: "musicOnHome") }
    }
    var showsMusicOnHome: Bool { musicOnHome && isEnabled(Widget.music.id) }

    func setMusicOnHome(_ on: Bool) {
        musicOnHome = on
        if on, !isEnabled(Widget.music.id) { setEnabled(Widget.music.id, true) }
    }
}
