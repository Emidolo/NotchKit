import Foundation

/// An event as NotchKit needs it. A repeating one has the same calendar id every time, so its start is part of who it is.
struct Upcoming: Identifiable, Equatable {
    let title: String
    let start: Date
    let end: Date
    var link: URL? = nil
    var id: String { "\(title) \(start.timeIntervalSince1970)" }
}

/// What to say about the calendar, and when.
enum Agenda {
    /// How long before an event the notch speaks up and offers its video call. The call stays on offer as long after the start.
    static let notice: TimeInterval = 10 * 60

    /// In order, and first those with a call when two start together. An event that is in two calendars counts once.
    static func sorted(_ events: [Upcoming]) -> [Upcoming] {
        var seen = Set<String>()
        return events.sorted { $0.start == $1.start ? $0.link != nil && $1.link == nil : $0.start < $1.start }.filter { seen.insert($0.id).inserted }
    }

    /// The event to get ready for. One that began a while ago makes way, so a long one doesn't hide what follows it.
    static func next(_ events: [Upcoming], now: Date) -> Upcoming? {
        events.filter { $0.end > now && $0.start.addingTimeInterval(notice) > now }.min { $0.start < $1.start }
    }

    static func isSoon(_ event: Upcoming, now: Date) -> Bool {
        event.start > now && event.start.timeIntervalSince(now) <= notice
    }

    static func canJoin(_ event: Upcoming, now: Date) -> Bool {
        event.link != nil && event.end > now && event.start.timeIntervalSince(now) <= notice
    }

    static func when(_ event: Upcoming, now: Date, calendar: Calendar = .current) -> String {
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        let time = event.start.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        return calendar.isDate(event.start, inSameDayAs: now) ? "at \(time)" : "tomorrow, \(time)"
    }

    /// When something here changes next: a notice is due, an event starts, makes way or ends.
    static func nextChange(_ events: [Upcoming], now: Date) -> Date? {
        events.flatMap { [$0.start.addingTimeInterval(-notice), $0.start, $0.start.addingTimeInterval(notice), $0.end] }.filter { $0 > now }.min()
    }

    private static let calls = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com"]

    /// The video call in an event's link, place or notes. Anyone can send an invitation, so only known services count.
    static func call(in texts: [String?]) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        // Some calendars send notes as HTML, and nobody reads past the first pages.
        for text in texts.compactMap({ $0?.prefix(20_000).replacingOccurrences(of: "<", with: " ") }) {
            for match in detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                guard let url = match.url, url.scheme == "https", let host = url.host()?.lowercased(), url.path().count > 1,
                      // Zoom's invitations also link to a calendar file and to its help pages.
                      !host.contains("%"), host != "support.zoom.us", !url.path().hasSuffix("/ics") else { continue }
                if calls.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
