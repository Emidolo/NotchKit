import SwiftUI

/// What the notch opens to: the song on the left, and up to four things you can do from here, each a plain sentence
/// that turns into its live state (a download's progress, the limits in numbers).
struct HomeView: View {
    let notch: NotchController
    private let store = WidgetStore.shared
    private let music = MusicModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The very first time, things arrive one by one; from then on everything is simply there.
    @State private var revealed = UserDefaults.standard.bool(forKey: "seenHome")

    var body: some View {
        let actions = store.homeActions, scale = notch.homeScale
        HStack(spacing: 20 * scale) {
            if showsMusic { NowPlaying(notch: notch).frame(width: HomeRow.musicWidth(home: notch.expandedSize.width, scale: scale), alignment: .leading).modifier(arrival(0)) }
            VStack(alignment: .leading, spacing: 3 * scale) {
                ForEach(Array(actions.enumerated()), id: \.element.id) { index, widget in
                    HomeRow(widget: widget, notch: notch).modifier(arrival(index + 1))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                if actions.isEmpty {
                    EmptyHint(icon: "square.grid.2x2", title: "Nothing here yet", detail: "Choose what shows up in Settings → In your notch.")
                }
            }
        }
        .padding(.horizontal, 4 * scale)
        .task {
            guard !revealed else { return }
            revealed = true
            // Closing it halfway doesn't count as having seen it.
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { UserDefaults.standard.set(true, forKey: "seenHome") }
        }
        .task {
            while store.showsMusicOnHome, !Task.isCancelled {
                await music.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private var showsMusic: Bool { store.showsMusicOnHome && music.player != nil && !music.title.isEmpty }

    private func arrival(_ index: Int) -> Arrival {
        Arrival(shown: revealed || reduceMotion, delay: 0.2 + 0.14 * Double(index))
    }
}

private struct Arrival: ViewModifier {
    let shown: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : -6)
            .animation(.smooth(duration: 0.35).delay(delay), value: shown)
    }
}

/// The cover and the song, which open the Music widget, and the controls you reach for most.
private struct NowPlaying: View {
    let notch: NotchController
    private let music = MusicModel.shared

    var body: some View {
        let scale = notch.homeScale
        VStack(alignment: .leading, spacing: 2 * scale) {
            Button { notch.show(.music) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Group {
                        if let artwork = music.artwork {
                            Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "music.note").font(.system(size: 24 * scale)).foregroundStyle(.tertiary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.08))
                        }
                    }
                    .frame(width: 76 * scale, height: 76 * scale)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * scale, style: .continuous))
                    .padding(.bottom, 5 * scale)
                    Text(music.title).font(.system(size: 13 * scale, weight: .semibold))
                    Text(music.artist).font(.system(size: 11.5 * scale)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Music")
            .accessibilityLabel("Now playing: \(music.title), \(music.artist)")

            HStack(spacing: 4 * scale) {
                control("backward.fill", "Previous song", "previous track")
                control(music.isPlaying ? "pause.fill" : "play.fill", music.isPlaying ? "Pause" : "Play", "playpause")
                control("forward.fill", "Next song", "next track")
            }
            // Lines the first arrow up with the cover, whatever its button's padding.
            .padding(.leading, -6 * scale)
        }
    }

    private func control(_ icon: String, _ label: String, _ command: String) -> some View {
        let scale = notch.homeScale
        return Button { music.send(command) } label: {
            Image(systemName: icon).font(.system(size: 14 * scale)).frame(width: 32 * scale, height: 25 * scale).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct HomeRow: View {
    let widget: Widget
    let notch: NotchController
    @State private var hovering = false

    static let fontSize: CGFloat = 15
    /// Everything in a line of Home but its two columns: the padding, the gap, and a row's icon and insets.
    private static func fixed(_ scale: CGFloat) -> CGFloat { 2 * (16 + 4 * scale) + (20 + 2 * 10 + 20 + 10) * scale }
    /// The song gets what the longest sentence (262 points at scale 1) leaves, so long titles fit.
    static func musicWidth(home: CGFloat, scale: CGFloat) -> CGFloat {
        min(max(home - fixed(scale) - 262 * scale, 116 * scale), 210 * scale)
    }
    static func textWidth(home: CGFloat, scale: CGFloat) -> CGFloat {
        home - fixed(scale) - musicWidth(home: home, scale: scale)
    }

    var body: some View {
        let scale = notch.homeScale
        let highlighted = widget.id == Widget.youTube.id && YouTubeModel.shared.prompt != nil
        Button(action: act) {
            HStack(spacing: 10 * scale) {
                Image(systemName: widget.icon).font(.system(size: 14 * scale, weight: .medium)).frame(width: 20 * scale)
                if widget.id == Widget.limits.id {
                    LimitsSummary(scale: scale)
                } else {
                    Text(HomeRow.phrase(widget)).font(.system(size: HomeRow.fontSize * scale, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10 * scale)
            .frame(height: 33 * scale)
            .foregroundStyle(highlighted ? .black : .white)
            .background(highlighted ? Color.white : .white.opacity(hovering ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 10 * scale, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.smooth(duration: 0.15), value: hovering)
    }

    /// Keep Awake is a switch you flip right here; everything else opens its widget.
    private func act() {
        let keepAwake = KeepAwake.shared
        guard widget.id == Widget.keepAwake.id else { return notch.show(widget) }
        if keepAwake.manualUntil != nil {
            keepAwake.turnOff()
        } else if keepAwake.isActive {
            // A rule is keeping it awake, which there is no switching off from here.
            notch.show(widget)
        } else {
            keepAwake.turnOn(minutes: nil)
        }
    }

    @MainActor static func phrase(_ widget: Widget) -> String {
        switch widget.id {
        case Widget.youTube.id:
            if let prompt = YouTubeModel.shared.prompt { return prompt.title.map { "Download “\($0)”" } ?? "Download the link you copied" }
            if let progress = YouTubeModel.shared.progress { return "Downloading, \(Int(progress * 100))%" }
            return "Copy a YouTube link to download it"
        case Widget.converter.id:
            return ConverterModel.shared.progress.map { "Converting, \(Int($0 * 100))%" } ?? "Drop a file to convert it"
        case Widget.keepAwake.id:
            let keepAwake = KeepAwake.shared
            guard keepAwake.isActive else { return "Keep your Mac awake" }
            guard let until = keepAwake.manualUntil, until != .distantFuture else { return "Your Mac is staying awake" }
            return "Awake until \(until.formatted(date: .omitted, time: .shortened))"
        case Widget.ask.id: return "Ask a question"
        case Widget.typer.id: return "Type out what you copied"
        case Widget.wallpaper.id: return "Change your wallpaper"
        case Widget.voice.id: return "Hear Claude’s replies"
        default: return widget.title
        }
    }
}

/// The limits themselves, no click needed: for each subscription, the window closest to running out.
private struct LimitsSummary: View {
    let scale: CGFloat
    private let model = LimitsModel.shared

    var body: some View {
        let known = [("Claude", model.claude.tightest), ("Codex", model.codex.tightest)].compactMap { name, limit in limit.map { (name, $0) } }
        HStack(spacing: 14 * scale) {
            if known.isEmpty {
                Text(model.updated == nil ? "Checking your limits…" : "See your Claude and Codex limits")
                    .font(.system(size: HomeRow.fontSize * scale, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            ForEach(known, id: \.0) { name, limit in
                HStack(spacing: 6 * scale) {
                    Text(name).font(.system(size: 14 * scale, weight: .semibold))
                    LimitBar(limit: limit).frame(width: 30 * scale)
                    Text("\(Int(limit.used.rounded()))%").font(.system(size: 14 * scale, weight: .semibold)).monospacedDigit()
                }
                .fixedSize()
                .help("\(limit.name)" + (limit.resets.isEmpty ? "" : ", resets \(limit.resets)"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(name): \(Int(limit.used.rounded())) percent of its \(limit.name.lowercased()) limit used")
            }
        }
        .task { await model.watch() }
    }
}
