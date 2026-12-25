import Foundation

// Pure logic, free of AppKit, so it can be tested. The Windows app has the same rules in StudyCore.cs.

/// A calendar day, without a time or a time zone. Saved as "2026-12-24".
struct Day: Hashable, Comparable, Codable, CustomStringConvertible {
    /// Days since 1 January 1970.
    let number: Int

    /// Always Gregorian, whatever calendar the Mac shows, and at Greenwich, where no hour is skipped.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private init(number: Int) { self.number = number }

    /// nil for a day that doesn't exist, like 31 April.
    init?(_ year: Int, _ month: Int, _ day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = Day.calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        number = Int((date.timeIntervalSince1970 / 86400).rounded(.down))
        guard self.month == month else { return nil }
    }

    /// The day it is at `date` in `zone`.
    init(_ date: Date, in zone: TimeZone = .current) {
        number = Int(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86400).rounded(.down))
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self), parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let day = Day(parts[0], parts[1], parts[2]) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a day: \(text)"))
        }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    private var parts: DateComponents { Day.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(number) * 86400)) }
    var year: Int { parts.year! }
    var month: Int { parts.month! }
    var day: Int { parts.day! }
    /// 0 is Sunday. 1 January 1970 was a Thursday.
    var weekday: Int { ((number + 4) % 7 + 7) % 7 }

    var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
    static func < (a: Day, b: Day) -> Bool { a.number < b.number }
    static func + (day: Day, days: Int) -> Day { Day(number: day.number + days) }
    static func - (a: Day, b: Day) -> Int { a.number - b.number }

    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
}

/// The focus timer. It holds the moment a phase ends rather than a count of ticks, so sleep and lag don't matter.
struct StudyTimer: Codable, Equatable {
    enum Phase: String, Codable { case focus, rest, longRest }
    enum Status: String, Codable { case ready, running, paused }
    struct Preset: Hashable {
        let focus: Int, rest: Int
        var title: String { "\(focus)/\(rest)" }
    }
    static let presets = [Preset(focus: 25, rest: 5), Preset(focus: 50, rest: 10), Preset(focus: 15, rest: 3)]

    var focusMinutes = 25
    var restMinutes = 5
    var phase = Phase.focus
    var status = Status.ready
    /// When the running phase ends.
    var end = Date.distantPast
    /// Seconds a paused phase has left.
    var left: TimeInterval = 0
    /// Focus phases run to the end since the last stop.
    var completed = 0
    /// Focus time up to here is already in `focused`.
    var countedTo = Date.distantPast
    /// Seconds focused on `day`, without what the running phase has added since `countedTo`.
    var focused: TimeInterval = 0
    var day: Day?

    var length: TimeInterval {
        60 * Double(phase == .focus ? focusMinutes : phase == .rest ? restMinutes : 3 * restMinutes)
    }

    func remaining(_ now: Date) -> TimeInterval {
        switch status {
        case .ready: length
        case .paused: left
        case .running: max(0, end.timeIntervalSince(now))
        }
    }

    /// Seconds focused since midnight in `zone`.
    func focusedToday(_ now: Date, in zone: TimeZone = .current) -> TimeInterval {
        let total = day == Day(now, in: zone) ? focused : 0
        guard phase == .focus, status == .running else { return total }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return total + max(0, min(end, now).timeIntervalSince(max(countedTo, calendar.startOfDay(for: now))))
    }

    private mutating func count(_ now: Date, _ zone: TimeZone) {
        focused = focusedToday(now, in: zone)
        day = Day(now, in: zone)
        countedTo = now
    }

    /// Ends the phase if its time is up. True exactly once per phase, however late it is noticed; the next one waits for `start`.
    mutating func tick(_ now: Date, in zone: TimeZone = .current) -> Bool {
        guard status == .running, now >= end else { return false }
        count(now, zone)
        if phase == .focus {
            completed += 1
            phase = completed % 4 == 0 ? .longRest : .rest
        } else {
            phase = .focus
        }
        status = .ready
        return true
    }

    /// Starts the waiting phase or resumes the paused one.
    mutating func start(_ now: Date) {
        guard status != .running else { return }
        end = now.addingTimeInterval(remaining(now))
        countedTo = now
        status = .running
    }

    mutating func pause(_ now: Date, in zone: TimeZone = .current) {
        guard status == .running else { return }
        count(now, zone)
        left = remaining(now)
        status = .paused
    }

    /// On to the next phase. A skipped focus keeps its minutes but doesn't count towards the longer break.
    mutating func skip(_ now: Date, in zone: TimeZone = .current) {
        count(now, zone)
        phase = phase == .focus ? .rest : .focus
        status = .ready
    }

    /// Back to the first focus.
    mutating func stop(_ now: Date, in zone: TimeZone = .current) {
        count(now, zone)
        phase = .focus
        status = .ready
        completed = 0
    }
}

struct StudyTask: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var due: Day?
    /// What was typed, when a date was read out of it. `clearDue` goes back to it.
    var typed: String?
    /// The day it was ticked off.
    var done: Day?

    mutating func clearDue() {
        title = typed ?? title
        due = nil
        typed = nil
    }
}

struct StudyData: Codable, Equatable {
    var timer = StudyTimer()
    var tasks: [StudyTask] = []
}

/// Reads due dates out of homework typed in Spanish or English.
enum StudyDates {
    private static let weekdays = ["domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado",
                                   "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let months = ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
                                 "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let weekday = "(?:domingo|lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|(?:sun|mon|tues|wednes|thurs|fri|satur)day)"
    private static let month = "(?:" + months.joined(separator: "|") + ")"

    /// title, separator, words that belong to the date ("para el", "due on"), date, end of text.
    /// The separator starts where its run does, so a long run is tried once and not from each of its characters.
    /// A group's name can't repeat, so those that appear more than once end in a digit.
    private static let dated = expression(
        #"^(?<title>.*?)(?:^|(?<![\s,;:(–—\-])[\s,;:(–—\-]*[\s,;:(])"#
        + #"(?<lead>(?:(?:para|antes|vence|hasta|del?|el|este|pr[oó]ximo|d[ií]a|due|by|before|until|for|on|the|this|next):?\s+)*)"#
        + "(?:"
        + #"(?:(?<today>hoy|today)"#
        + #"|(?<after>pasado\s+ma[nñ]ana|d[ií]a\s+despu[eé]s\s+de\s+ma[nñ]ana|(?:the\s+)?day\s+after\s+tomorrow)"#
        + #"|(?<tomorrow>ma[nñ]ana|tomorrow))(?:,?\s+(?<said1>\#(weekday)))?"#
        + #"|(?<weekday>\#(weekday))(?<coming>\s+que\s+viene|\s+pr[oó]ximo)?"#
        + #"|(?:(?<said2>\#(weekday)),?\s+)?(?:"#
        + #"(?<day1>[0-9]{1,2})/(?<number>[0-9]{1,2})(?:/(?<year1>[0-9]{4}|[0-9]{2}))?"#
        + #"|(?<day2>[0-9]{1,2})(?:º|ro|st|nd|rd|th)?\s+(?:de\s+|of\s+)?(?<month2>\#(month))(?:,?\s+(?:del?\s+)?(?<year2>[0-9]{4}))?"#
        + #"|(?<month3>\#(month))\s+(?<day3>[0-9]{1,2})(?:st|nd|rd|th)?(?:,?\s+(?<year3>[0-9]{4}))?"#
        + ")"
        + #")\)?[\s.,;!]*$"#)
    private static let endsInDate = expression(#"(?:^|[\s,;:(\-])(?:\#(weekday)|\#(month)|[0-9]{1,2}/[0-9]{1,4})[\s,;:)\-]*$"#)

    private static func expression(_ pattern: String) -> NSRegularExpression {
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    /// Right before a date, these make it another day, several days, or no day at all: "a week from monday", "last friday",
    /// "los lunes", "lunes y martes", "por la mañana", "sobre el lunes", "Santo Domingo". Written without accents.
    private static let notBefore = words("""
        from since after of desde despues partir starting beginning about sobre acerca
        last past previous pasado ultimo anterior other otro first second third fourth primer segundo tercer
        every each cada los la esta un una no not y e o u a al and or to through thru + &
        day days dias week weeks semana semanas weekend eve vispera
        santo placido black good cyber bloody ash easter palm holy blue ruby
        """)

    /// "Ejercicio 3/4" is about exercises, not about April.
    private static let numbered = words("""
        ejercicio ejercicios ej problema problemas pagina paginas pag pags capitulo capitulos cap caps tema temas
        leccion lecciones unidad unidades seccion secciones parte partes pregunta preguntas inciso incisos hoja hojas
        actividad actividades serie numero num nº n° # fraccion fracciones compas resolver simplificar sumar restar calcular
        exercise exercises ex problem problems page pages p pp pg chapter chapters ch topic unit units lesson lessons
        section sections part parts question questions q number sheet sheets worksheet set fraction fractions simplify solve add
        """)

    /// "Tarea de mañana" is due then; "El mundo de mañana" isn't due at all.
    private static let dayWork = words("""
        tarea tareas deberes examen examenes prueba quiz entrega entregas proyecto trabajo ensayo reporte informe
        clase clases exposicion presentacion lectura practica laboratorio reunion
        """)

    private static func words(_ list: String) -> Set<String> { Set(list.split(whereSeparator: \.isWhitespace).map(String.init)) }

    /// Lowercase and without accents.
    static func plain(_ word: some StringProtocol) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: String(word).decomposedStringWithCanonicalMapping.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark })
        return String(scalars).lowercased()
    }

    /// The named groups of one match.
    private struct Match {
        let text: NSString
        let result: NSTextCheckingResult

        subscript(_ names: String...) -> String? {
            for name in names {
                let range = result.range(withName: name)
                if range.location != NSNotFound { return text.substring(with: range) }
            }
            return nil
        }
        var day: String? { self["day1", "day2", "day3"] }
        var year: String? { self["year1", "year2", "year3"] }
        var said: String? { self["said1", "said2"] }
        var lead: String { plain(self["lead"] ?? "") }
    }

    /// Splits "Ensayo para el lunes" into its title and due date. Text without a real date at its end stays whole,
    /// and so does text whose date could mean something else: a missing date is seen, a wrong one is believed.
    static func parse(_ typed: String, today: Day) -> (title: String, due: Day?) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // "mañana" with a loose tilde is the same word.
        let text = typed.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let result = dated.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return (typed, nil) }
        let match = Match(text: text as NSString, result: result), title = match["title"] ?? ""
        // Only a date and nothing to do: keep the words.
        guard !title.isEmpty, !unsure(match, title), let due = date(of: match, today) else { return (typed, nil) }
        // The title as it was typed, with its own spaces.
        var left = title.filter { !$0.isWhitespace }.count, end = typed.startIndex
        while left > 0, end < typed.endIndex {
            if !typed[end].isWhitespace { left -= 1 }
            end = typed.index(after: end)
        }
        return (String(typed[..<end]), due)
    }

    /// nil for text with nothing in it.
    static func task(_ text: String, today: Day) -> StudyTask? {
        let (title, due) = parse(text, today: today)
        return title.isEmpty ? nil : StudyTask(title: title, due: due, typed: due == nil ? nil : text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func unsure(_ match: Match, _ title: String) -> Bool {
        let last = title.split(separator: " ").last ?? ""
        let word = plain(last).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:()\""))
        // "Grupo A lunes" is a name; "de lunes a viernes" isn't.
        if notBefore.contains(word), !(last.count == 1 && last.first!.isUppercase) { return true }
        // Two dates: which one?
        if endsInDate.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil { return true }

        let lead = match.lead.replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces)
        if lead.contains("dia antes") { return true }
        let bare = ["", "de", "the"].contains(lead)
        guard let day = match.day else {
            return lead == "de" && !dayWork.contains(word) || match["today"] != nil && ["hasta", "until"].contains(lead)
        }
        guard let number = match["number"], match.said == nil, match.year == nil else { return false }
        if numbered.contains(word), bare || ["del", "el"].contains(lead) { return true }
        // 3/4 by itself is more often a fraction than the third of April. 15/01 and 5/1 can't be proper fractions.
        return bare && (day.count == 1 && number.count == 1 && day < number || (day, number) == ("24", "7") || (day, number) == ("9", "11"))
    }

    private static func date(of match: Match, _ today: Day) -> Day? {
        if match["weekday"] != nil { return next(match, today) }
        let date: Day?
        if match["today"] != nil { date = today } else if match["tomorrow"] != nil { date = today + 1 } else if match["after"] != nil { date = today + 2 } else {
            guard let day = match.day.flatMap({ Int($0) }),
                  let month = match["number"].flatMap({ Int($0) }) ?? match["month2", "month3"].flatMap({ months.firstIndex(of: $0.lowercased()) }).map({ $0 % 12 + 1 })
            else { return nil }
            if let year = match.year.flatMap({ Int($0) }) {
                date = Day(year < 100 ? 2000 + year : year, month, day)
            } else if let soon = Day(today.year, month, day), soon >= today {
                date = soon
            } else {
                date = Day(today.year + 1, month, day)
            }
        }
        // "lunes 15 de enero" when the 15th is a Friday: one of the two is a slip.
        if let said = match.said, date?.weekday != named(said) { return nil }
        return date
    }

    private static func named(_ weekday: String) -> Int? { weekdays.firstIndex(of: plain(weekday)).map { $0 % 7 } }

    private static func next(_ match: Match, _ today: Day) -> Day? {
        guard let target = match["weekday"].flatMap(named) else { return nil }
        let lead = Set(match.lead.split { $0 == " " || $0 == ":" }.map(String.init))
        let ahead = (target - today.weekday + 7) % 7
        if ahead == 0 {
            let thisOne = !lead.isDisjoint(with: ["este", "this"]) && !lead.contains("proximo") && match["coming"] == nil
            return thisOne ? today : today + 7
        }
        // On a Thursday, "next friday" is tomorrow to some and in eight days to others.
        if lead.contains("next"), ahead < 7 - (today.weekday + 6) % 7 { return nil }
        return today + ahead
    }
}

/// What the panel says, and what goes to disk.
enum Study {
    /// Open before done, then by due date with undated ones last, then in the order they were added.
    static func sorted(_ tasks: [StudyTask]) -> [StudyTask] {
        func key(_ task: StudyTask) -> (Int, Int) { (task.done == nil ? 0 : 1, task.due?.number ?? .max) }
        // `sorted` doesn't promise to keep equal ones in order.
        return tasks.enumerated().sorted { key($0.element) == key($1.element) ? $0.offset < $1.offset : key($0.element) < key($1.element) }.map(\.element)
    }

    static func isOverdue(_ task: StudyTask, today: Day) -> Bool { task.done == nil && task.due.map { $0 < today } == true }

    static func dueLabel(_ due: Day, today: Day) -> String {
        switch due - today {
        case -1: "Yesterday"
        case 0: "Today"
        case 1: "Tomorrow"
        case 2..<7: Day.weekdays[due.weekday]
        default:
            due.year == today.year ? "\(Day.weekdays[due.weekday].prefix(3)) \(due.day) \(Day.months[due.month - 1].prefix(3))"
                : "\(due.day) \(Day.months[due.month - 1].prefix(3)) \(due.year)"
        }
    }

    static func longDate(_ day: Day) -> String { "\(Day.weekdays[day.weekday]) \(day.day) \(Day.months[day.month - 1]) \(day.year)" }

    /// Rounded up, so a phase that has just started shows its full length and 0 means over.
    static func minutes(_ left: TimeInterval) -> Int { Int((left / 60).rounded(.up)) }

    static func clock(_ left: TimeInterval) -> String {
        let seconds = Int(left.rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// "1 due today, 2 due tomorrow, 1 overdue", or nil when nothing presses.
    static func summary(_ tasks: [StudyTask], today: Day) -> String? {
        let due = tasks.filter { $0.done == nil }.compactMap(\.due).map { $0 - today }
        let parts = [(due.filter { $0 == 0 }.count, "due today"), (due.filter { $0 == 1 }.count, "due tomorrow"), (due.filter { $0 < 0 }.count, "overdue")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Whether today's homework reminder is still to come and its time (minutes after midnight, negative for off) has been reached.
    static func reminderDue(_ now: Date, at time: Int, handled: Day?, in zone: TimeZone = .current) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return time >= 0 && handled != Day(now, in: zone) && calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) >= time
    }

    static func noteFile(in folder: URL, _ now: Date, in zone: TimeZone = .current) -> URL {
        folder.appendingPathComponent("\(Day(now, in: zone)).md")
    }

    private static let writingNote = NSLock()

    /// Adds "- 14:05 text" to the end of the day's file.
    static func appendNote(_ text: String, in folder: URL, _ now: Date, in zone: TimeZone = .current) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var line = String(format: "- %02d:%02d ", calendar.component(.hour, from: now), calendar.component(.minute, from: now)) + lines.joined(separator: " ") + "\n"
        // Two notes at once would land on top of each other.
        writingNote.lock()
        defer { writingNote.unlock() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = noteFile(in: folder, now, in: zone)
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url, options: .withoutOverwriting) }
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        if length > 0 {
            // Edited by hand, the last line may not have ended.
            try file.seek(toOffset: length - 1)
            if try file.read(upToCount: 1) != Data([10]) { line = "\n" + line }
            try file.seekToEnd()
        }
        try file.write(contentsOf: Data(line.utf8))
    }

    /// Reads a saved file. One that `read` can't make sense of is moved aside, never written over; `canSave` is false
    /// when the file is there but could be neither read nor moved.
    static func load<T>(_ url: URL, what: String, read: (Data) -> T?) -> (value: T?, canSave: Bool, error: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (nil, true, nil) }
        do {
            if let value = read(try Data(contentsOf: url)) { return (value, true, nil) }
            let folder = url.deletingLastPathComponent(), name = url.deletingPathExtension().lastPathComponent + " damaged"
            var aside = folder.appendingPathComponent("\(name).\(url.pathExtension)"), copy = 2
            while FileManager.default.fileExists(atPath: aside.path) {
                aside = folder.appendingPathComponent("\(name) \(copy).\(url.pathExtension)")
                copy += 1
            }
            try FileManager.default.moveItem(at: url, to: aside)
            return (nil, true, "Your saved \(what) couldn’t be read. The file was kept as “\(aside.lastPathComponent)”.")
        } catch {
            return (nil, false, "Your saved \(what) couldn’t be opened, so changes aren’t being saved. Restart NotchKit to try again.")
        }
    }

    static func save(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
