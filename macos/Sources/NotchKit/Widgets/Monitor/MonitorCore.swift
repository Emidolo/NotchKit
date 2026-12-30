import Foundation

// Pure logic, free of AppKit, so it can be tested. The Windows app has the same rules in MonitorCore.cs.

/// What Vigía's /api/summary says. Times are Unix milliseconds. Fields it always sends aren't optional,
/// so another server's JSON isn't taken for "nothing is down".
struct MonitorSummary: Decodable, Equatable {
    struct Down: Decodable, Equatable, Identifiable {
        let id: Int
        let name: String
        var message: String?
        var since: Double?
    }
    let total: Int
    let up: Int
    let down: [Down]
    /// How many it hasn't been able to check lately. They are neither up nor down, and an older Vigía doesn't say.
    var unknown: Int?

    /// nil when the data isn't an answer from Vigía.
    static func parse(_ data: Data?) -> MonitorSummary? { data.flatMap { try? JSONDecoder().decode(MonitorSummary.self, from: $0) } }

    var headline: String {
        let unknown = max(0, unknown ?? 0)
        // A monitor that hasn't been checked yet is neither up nor down.
        let waiting = total - up - down.count - unknown
        var unsure = unknown > 0 ? ", \(unknown) couldn’t be checked" : ""
        if !down.isEmpty { return (down.count == 1 ? "1 is down" : "\(down.count) are down") + unsure }
        if waiting > 0 { unsure += ", \(waiting) not checked yet" }
        if !unsure.isEmpty { return (unknown > 0 ? "Nothing is known to be down" : "Nothing is down") + unsure }
        return total == 0 ? "Nothing is being watched" : "Everything is up"
    }
}

/// One entry of Vigía's /api/monitors; only the fields the widget shows.
struct MonitorRow: Decodable, Equatable, Identifiable {
    let id: Int
    let name: String
    let enabled: Bool
    let status: String
    var message: String?
    var lastMs: Double?
    /// The last status is too old to go by.
    var stale: Bool?

    private struct List: Decodable { let monitors: [MonitorRow] }
    static func parse(_ data: Data?) -> [MonitorRow]? { data.flatMap { try? JSONDecoder().decode(List.self, from: $0).monitors } }

    var word: String {
        if !enabled { return "Paused" }
        if stale == true { return "Couldn’t be checked" }
        return ["up": "Up", "down": "Down"][status] ?? "Not checked yet"
    }
}

/// What the polls so far add up to.
struct MonitorState {
    static let defaultAddress = "http://127.0.0.1:4880"

    /// The last good answer, kept while later polls fail.
    private(set) var last: MonitorSummary?
    private(set) var failures = 0
    /// Long enough without an answer to be worth a mark on the closed notch.
    var silent: Bool { failures >= 3 }
    private var known: Set<Int>?

    /// Takes in one poll (nil: no valid answer) and returns what went down since the previous answer.
    mutating func apply(_ answer: MonitorSummary?) -> [MonitorSummary.Down] {
        guard let answer else { failures += 1; return [] }
        // Nothing is news on the first look, when there is no before.
        let news = known.map { known in answer.down.filter { !known.contains($0.id) } } ?? []
        known = Set(answer.down.map(\.id))
        last = answer
        failures = 0
        return news
    }

    /// Someone without Vigía is asked about it rarely; the first tries are quick because both may be starting at login.
    static func pollDelay(available: Bool, failures: Int) -> TimeInterval { available || failures < 3 ? 30 : 300 }

    /// The address without its trailing slash, or nil when it isn't an http(s) one.
    static func address(_ text: String) -> String? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), parts.host?.isEmpty == false, (0...65535).contains(parts.port ?? 0) else { return nil }
        parts.query = nil
        parts.fragment = nil
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        return parts.string
    }

    static func duration(_ milliseconds: Double) -> String {
        guard milliseconds >= 60_000, milliseconds < 1e15 else { return "under a minute" }
        let minutes = Int(milliseconds / 60_000), hours = minutes / 60, days = hours / 24
        if minutes < 60 { return "\(minutes) min" }
        if days > 0 { return days == 1 ? "1 day" : "\(days) days" }
        return minutes % 60 == 0 ? "\(hours) h" : "\(hours) h \(minutes % 60) min"
    }
}
