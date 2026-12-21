import SwiftUI

/// A line of a song and the second it is sung at; 0 for lyrics without timing.
struct LyricLine: Equatable, Sendable {
    let time: Double
    let text: String
}

struct SongLyrics: Equatable, Sendable {
    let lines: [LyricLine]
    let synced: Bool
}

/// Lyrics come from lrclib.net, a free database that needs no account.
enum Lyrics {
    /// Titles carry extras the database doesn't have: "(Official Video)", "[Remix]", " - Remastered 2011".
    static func query(title: String, artist: String) -> String {
        var song = title.replacing(#/\s*[\(\[][^\)\]]*[\)\]]/#, with: "").trimmingCharacters(in: .whitespaces)
        if song.isEmpty { song = title.trimmingCharacters(in: .whitespaces) }
        song = song.replacing(#/\s+-\s+[^-]*\b(?:remaster(?:ed)?|version|edit|mono|stereo)\b.*$/#.ignoresCase(), with: "")
        let first = artist.components(separatedBy: ", ")[0]
        return song.contains(" - ") ? song : "\(song) \(first)".trimmingCharacters(in: .whitespaces)
    }

    static func url(title: String, artist: String) -> URL {
        var parts = URLComponents(string: "https://lrclib.net/api/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query(title: title, artist: artist))]
        // URLComponents leaves "+" alone, which servers read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    private struct Entry: Decodable {
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    /// The best search result: timed before untimed, then the closest in length. nil when there are none.
    static func pick(_ json: Data, duration: Double?) -> SongLyrics? {
        guard let entries = try? JSONDecoder().decode([Entry].self, from: json) else { return nil }
        var best: (lyrics: SongLyrics, off: Double)?
        for entry in entries {
            var off = 0.0
            if let duration, let length = entry.duration { off = abs(length - duration) }
            guard let lyrics = lyrics(of: entry, timed: off <= 5) else { continue }
            if let best, lyrics.synced == best.lyrics.synced ? off >= best.off : best.lyrics.synced { continue }
            best = (lyrics, off)
        }
        return best?.lyrics
    }

    /// `timed` is false for a version of another length: it has the right words at the wrong moments.
    private static func lyrics(of entry: Entry, timed: Bool) -> SongLyrics? {
        let synced = parse(entry.syncedLyrics ?? "")
        if timed, !synced.isEmpty { return SongLyrics(lines: synced, synced: true) }
        var words = synced.map(\.text)
        if let plain = entry.plainLyrics, !plain.isEmpty { words = plain.components(separatedBy: "\n") }
        guard !words.isEmpty else { return nil }
        return SongLyrics(lines: words.map { LyricLine(time: 0, text: $0.trimmingCharacters(in: .whitespaces)) }, synced: false)
    }

    /// LRC: "[01:02.50] words", or several times for a repeated line. An empty line is an instrumental break.
    static func parse(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        for line in lrc.components(separatedBy: "\n") {
            let times = line.matches(of: #/\[(\d+):(\d+(?:\.\d+)?)\]/#)
            guard let last = times.last else { continue }
            let text = line[last.range.upperBound...].trimmingCharacters(in: .whitespaces)
            for time in times {
                let seconds = (Double(time.output.1) ?? 0) * 60 + (Double(time.output.2) ?? 0)
                lines.append(LyricLine(time: seconds, text: text.isEmpty ? "♪" : text))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// The line being sung at `position`; nil before the first one.
    static func index(_ lines: [LyricLine], at position: Double) -> Int? {
        lines.lastIndex { $0.time <= position }
    }
}

/// The words of the song on show, fetched only while the Music tab is open.
@MainActor @Observable
final class LyricsModel {
    static let shared = LyricsModel()

    var enabled = UserDefaults.standard.object(forKey: "showLyrics") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "showLyrics") }
    }
    private(set) var current: SongLyrics?
    /// Shown in place of the lyrics when there are none.
    private(set) var note = ""
    /// The song `current` belongs to. Stays empty after a failed request, so the next look at the tab tries again.
    @ObservationIgnored private var loaded: [String] = []

    /// Run from the view's task, which is cancelled when the song changes or the tab closes.
    func load(title: String, artist: String) async {
        guard loaded != [title, artist] else { return }
        loaded = []
        current = nil
        note = title.isEmpty ? "" : "Looking for lyrics…"
        guard !title.isEmpty else { return }
        // Skipping through songs asks only for the last one.
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: Lyrics.url(title: title, artist: artist))
            guard !Task.isCancelled else { return }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            current = Lyrics.pick(data, duration: MusicModel.shared.duration)
            note = "No lyrics found"
            loaded = [title, artist]
        } catch {
            if !Task.isCancelled { note = "Couldn't reach lrclib.net" }
        }
    }
}

/// The lyrics, gliding along with the song when they are timed; otherwise plain text to scroll.
struct LyricsView: View {
    private let model = LyricsModel.shared
    private let music = MusicModel.shared
    private let look = MusicLook.shared
    @State private var line: Int?

    var body: some View {
        Group {
            if let lyrics = model.current {
                words(lyrics)
            } else {
                Text(model.note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [music.title, music.artist]) { await model.load(title: music.title, artist: music.artist) }
    }

    private func words(_ lyrics: SongLyrics) -> some View {
        GeometryReader { space in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(lyrics.lines.indices, id: \.self) { index in
                            // The line being sung is sharp and white; the others are dimmer and out of focus, more so further away.
                            let distance = lyrics.synced ? abs(index - (line ?? -1)) : 0
                            Text(lyrics.lines[index].text)
                                .font(.system(size: look.lyricsSize, weight: lyrics.synced ? .bold : .regular))
                                .foregroundStyle(.white)
                                .opacity(distance == 0 ? 1 : 0.6)
                                .blur(radius: !look.blurLyrics || distance == 0 ? 0 : distance == 1 ? 1.2 : 2.6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    // The first and last lines can reach the middle too.
                    .padding(.vertical, lyrics.synced ? space.size.height / 2 : 0)
                    .animation(.easeOut(duration: 0.7), value: line)
                }
                .scrollIndicators(.never)
                .onChange(of: line) { _, line in
                    withAnimation(.easeOut(duration: 0.7)) { scroll.scrollTo(line ?? 0, anchor: .center) }
                }
            }
        }
        .task(id: lyrics) {
            line = nil
            while lyrics.synced, !Task.isCancelled {
                let now = Lyrics.index(lyrics.lines, at: music.position)
                if now != line { line = now }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}
