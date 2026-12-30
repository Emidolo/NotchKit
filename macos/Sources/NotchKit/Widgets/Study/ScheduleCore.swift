import Foundation

// Pure logic, free of AppKit, so it can be tested. The Windows app has the same rules in ScheduleCore.cs.

/// One line of the timetable. `start` and `end` are minutes after midnight; `end` can be 24:00.
struct SchoolClass: Hashable {
    let line: Int
    /// 0 is Sunday.
    let days: [Int]
    let start: Int
    let end: Int
    let name: String
    let room: String?
    var times: String { "\(Schedule.clock(start))-\(Schedule.clock(end))" }
}

/// A class on one day, as real moments, so minutes left are right even when the clocks change.
struct ClassSession: Hashable {
    let lesson: SchoolClass
    let start: Date
    let end: Date
}

enum Schedule {
    struct Problem: Error, Equatable {
        var line = 0
        let why: String
    }

    private static let days = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado",
                               "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let fillers: Set = ["y", "e", "and", "los", "el", "de", "on", "every", "at", "from"]
    private static let through: Set = ["a", "al", "hasta", "to", "through", "thru", "-", "–", "—"]
    private static let time = "[0-9]{1,2}(?:[:.][0-9]{2})?"

    /// Reads the timetable, one class per line. Lines that can't be read come back with their number and why.
    static func parse(_ text: String) -> (classes: [SchoolClass], problems: [Problem]) {
        var classes: [SchoolClass] = [], problems: [Problem] = []
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            do { classes.append(try read(line, number: index + 1)) } catch {
                problems.append(Problem(line: index + 1, why: (error as? Problem)?.why ?? "it can’t be read."))
            }
        }
        return (classes, problems)
    }

    private static func read(_ line: String, number: Int) throws -> SchoolClass {
        let digit = line.firstIndex { ("0"..."9").contains($0) } ?? line.endIndex
        let on = try days(in: String(line[..<digit]))
        let rest = String(line[digit...])
        let pattern = #"^(\#(time))\s*h?\s*(?:[-–—]|(?:a|to|hasta)\s)\s*(\#(time))\s*h?(?=[\s,;]|$)"#
        guard let match = try NSRegularExpression(pattern: pattern, options: .caseInsensitive).firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
              let whole = Range(match.range, in: rest), let from = Range(match.range(at: 1), in: rest), let to = Range(match.range(at: 2), in: rest)
        else { throw Problem(why: "write the times after the days, like 7:00-8:30.") }
        let after = String(rest[whole.upperBound...].drop { $0.isWhitespace || $0 == "," || $0 == ";" })
        if after.range(of: #"^[ap]\.?m\b"#, options: [.regularExpression, .caseInsensitive]) != nil { throw Problem(why: "use 24-hour times, like 13:00-14:00.") }
        let start = try minutes(rest[from]), given = try minutes(rest[to]), end = given == 0 ? 24 * 60 : given
        guard end > start else { throw Problem(why: "the class ends before it starts. Use 24-hour times, like 13:00-14:00.") }
        let parts = after.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.first, !name.isEmpty else { throw Problem(why: "the name of the class is missing.") }
        return SchoolClass(line: number, days: on, start: start, end: end, name: name, room: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil)
    }

    private static func days(in text: String) throws -> [Int] {
        var found = Set<Int>(), last: Int?, range = false
        // Dashes are words of their own; every other separator only separates.
        let dashes = "-–—", separators = ",;:./&+"
        var words: [String] = [], word = ""
        for character in text + " " {
            guard character.isWhitespace || dashes.contains(character) || separators.contains(character) else { word.append(character); continue }
            if !word.isEmpty { words.append(word) }
            word = ""
            if dashes.contains(character) { words.append(String(character)) }
        }
        for typed in words {
            let word = StudyDates.plain(typed)
            if fillers.contains(word) { continue }
            if last != nil, through.contains(word) { range = true; continue }
            guard word.count >= 3, let index = days.firstIndex(where: { $0.hasPrefix(word) || word == $0 + "s" }) else {
                throw Problem(why: "“\(typed)” isn’t a day. Start with the days, like “lun mié” or “mon wed”.")
            }
            let day = index % 7
            // "viernes a lunes" goes over the weekend.
            var step = range ? last! : day
            while step != day { found.insert(step); step = (step + 1) % 7 }
            found.insert(day)
            last = day
            range = false
        }
        guard !found.isEmpty else { throw Problem(why: "start with the days, like “lun mié” or “mon wed”.") }
        return found.sorted()
    }

    private static func minutes(_ time: Substring) throws -> Int {
        let parts = time.split { $0 == ":" || $0 == "." }.compactMap { Int($0) }
        let minute = parts.count > 1 ? parts[1] : 0, total = parts[0] * 60 + minute
        guard minute < 60, total <= 24 * 60 else { throw Problem(why: "“\(time)” isn’t a time.") }
        return total
    }

    static func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60 % 24, minutes % 60) }

    /// "Lines 1 and 3 overlap on Monday, Friday."
    static func overlaps(_ classes: [SchoolClass]) -> [String] {
        classes.indices.flatMap { i in
            classes[(i + 1)...].compactMap { b in
                let a = classes[i], shared = a.days.filter(b.days.contains)
                guard !shared.isEmpty, a.start < b.end, b.start < a.end else { return nil }
                return "Lines \(a.line) and \(b.line) overlap on \(shared.map { Day.weekdays[$0] }.joined(separator: ", "))."
            }
        }
    }

    private static func sessions(_ classes: [SchoolClass], on day: Day, in zone: TimeZone) -> [ClassSession] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // An hour that happens twice means the first one; one that is skipped, the moment the clocks jump over.
        func moment(_ minutes: Int) -> Date? {
            let day = minutes == 24 * 60 ? day + 1 : day, minutes = minutes % (24 * 60)
            return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: minutes / 60, minute: minutes % 60))
        }
        return classes.filter { $0.days.contains(day.weekday) }.sorted { ($0.start, $0.end, $0.line) < ($1.start, $1.end, $1.line) }
            .compactMap { lesson in
                guard let start = moment(lesson.start), let end = moment(lesson.end) else { return nil }
                return ClassSession(lesson: lesson, start: start, end: end)
            }
    }

    /// Today's classes until the last one ends, then those of the next day that has any. nil without classes.
    static func page(_ classes: [SchoolClass], now: Date, in zone: TimeZone = .current) -> (day: Day, sessions: [ClassSession])? {
        let today = Day(now, in: zone)
        for day in (0...7).map({ today + $0 }) {
            let sessions = sessions(classes, on: day, in: zone)
            if sessions.contains(where: { $0.end > now }) { return (day, sessions) }
        }
        return nil
    }

    /// Today's and tomorrow's: a class just after midnight is announced the day before.
    private static func near(_ classes: [SchoolClass], _ now: Date, _ zone: TimeZone) -> [ClassSession] {
        let today = Day(now, in: zone)
        return sessions(classes, on: today, in: zone) + sessions(classes, on: today + 1, in: zone)
    }

    /// The class that starts within ten minutes, for the closed notch.
    static func soon(_ classes: [SchoolClass], now: Date, in zone: TimeZone = .current) -> ClassSession? {
        near(classes, now, zone).first { $0.start > now && $0.start.timeIntervalSince(now) <= 600 }
    }

    /// The class to speak up for: five minutes before, or up to two minutes later than that.
    static func announce(_ classes: [SchoolClass], now: Date, in zone: TimeZone = .current) -> ClassSession? {
        near(classes, now, zone).last { (0...120).contains(now.timeIntervalSince($0.start) + 300) }
    }
}
