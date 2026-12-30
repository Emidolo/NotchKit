import Foundation
import Testing
@testable import NotchKit

// Clocks go forward on 8 March 2026 at 2:00 and back on 1 November at 2:00.
private let zone = TimeZone(identifier: "America/New_York")!
private func at(_ text: String, _ offset: String = "-05:00") -> Date { ISO8601DateFormatter().date(from: text.replacingOccurrences(of: " ", with: "T") + offset)! }
private func classes(_ text: String) -> [SchoolClass] { Schedule.parse(text).classes }

@Test(arguments: [
    ("lun mié vie 7:00-8:30 Cálculo @ A-204", "135 7:00-8:30 Cálculo|A-204"), ("mar jue 9-10:30 Física @Lab 3", "24 9:00-10:30 Física|Lab 3"),
    ("lunes a viernes 7:00-7:50 Tutoría", "12345 7:00-7:50 Tutoría|"), ("LUNES, MIERCOLES Y SÁBADO 07.00 – 08.30, Álgebra 2 @", "136 7:00-8:30 Álgebra 2|"),
    ("mie\u{301} 7-8 X", "3 7:00-8:00 X|"), ("Mon-Fri 9:00 to 10:00 Maths", "12345 9:00-10:00 Maths|"), ("de lunes a jueves de 7:00 a 8:30 Arte", "1234 7:00-8:30 Arte|"),
    ("vie a lun 7-8 X", "0156 7:00-8:00 X|"), ("tues/thurs 9-10 history", "24 9:00-10:00 history|"), ("los sábados y sundays 9h-10h 3D @ b @ c", "06 9:00-10:00 3D|b @ c"),
    ("dom 22:00-24:00 Astro", "0 22:00-0:00 Astro|"), ("dom 22:00-0:00 Astro", "0 22:00-0:00 Astro|"), ("\u{a0}lun\t7:00-8:00\tX ", "1 7:00-8:00 X|"),
]) func timetableLines(_ line: String, _ expected: String) {
    let read = classes(line).first.map { "\($0.days.map(String.init).joined()) \($0.times) \($0.name)|\($0.room ?? "")" }
    #expect(read == expected)
}

@Test(arguments: [
    ("Física 9-10", "“Física” isn’t a day"), ("9-10 X", "start with the days"), ("ma 9-10 X", "“ma” isn’t a day"), ("lun", "write the times"), ("lun 9 Física", "write the times"),
    ("lun 9:5-10 X", "write the times"), ("lun 25:00-26:00 X", "“25:00” isn’t a time"), ("lun 9:60-10 X", "“9:60” isn’t a time"), ("lun 12:00-1:30 X", "ends before"),
    ("mon 1:00-2:00 pm X", "24-hour"), ("mon 1pm-2pm X", "write the times"), ("lun 9-10", "name of the class"), ("lun 9-10 @ A", "name of the class"),
    ("lun 99999999999-3 X", "write the times"), ("lun ٩-١٠ X", "isn’t a day"),
]) func timetableProblems(_ line: String, _ why: String) {
    let read = Schedule.parse("mon 7-8 ok\r\n\r\n" + line)
    #expect(read.classes.count == 1 && read.problems.count == 1 && read.problems.first?.line == 3 && read.problems.first?.why.contains(why) == true)
}

@Test func overlappingClasses() {
    #expect(Schedule.overlaps(classes("lun mie 7-9 a\n\nmon to wed 8-10 b\nlun 9-10 c\nmar 7-8 d"))
        == ["Lines 1 and 3 overlap on Monday, Wednesday.", "Lines 3 and 4 overlap on Monday."])
}

@Test func timetablePageMovesOnAfterTheLastClass() {
    let week = classes("lun mie vie 9:00-10:00 Fisica\nlun 7:00-8:00 Calculo\nlun 10-11 Arte")
    func page(_ now: String) -> String? { Schedule.page(week, now: at(now), in: zone).map { "\($0.day.day) " + $0.sessions.map(\.lesson.name).joined(separator: ",") } }
    // 5 January 2026 is a Monday.
    #expect(page("2026-01-05 00:00:00") == "5 Calculo,Fisica,Arte" && page("2026-01-05 10:59:00") == "5 Calculo,Fisica,Arte")
    #expect(page("2026-01-05 11:00:00") == "7 Fisica" && page("2026-01-09 10:00:00") == "12 Calculo,Fisica,Arte")
    #expect(Schedule.page([], now: at("2026-01-05 09:00:00"), in: zone) == nil)
}

@Test func classesAreAnnouncedInTime() {
    let day = classes("lun 9:00-10:00 a\nlun 9:01-10 b\nmar 0:00-1:00 night")
    func soon(_ now: String) -> String? { Schedule.soon(day, now: at("2026-01-05 " + now), in: zone)?.lesson.name }
    #expect(soon("08:49:59") == nil && soon("08:50:00") == "a" && soon("09:00:00") == "b" && soon("09:01:00") == nil && soon("23:52:00") == "night")
    func announce(_ now: String) -> String? { Schedule.announce(day, now: at("2026-01-05 " + now), in: zone)?.lesson.name }
    #expect(announce("08:54:59") == nil && announce("08:55:00") == "a" && announce("08:56:00") == "b" && announce("08:58:01") == nil && announce("23:55:00") == "night")
}

@Test func classesFollowTheClockChanges() {
    let sunday = classes("dom 1:30-3:30 a\ndom 9-10 b")
    let spring = Schedule.page(sunday, now: at("2026-03-08 00:00:00"), in: zone)!.sessions
    #expect(spring[0].end.timeIntervalSince(spring[0].start) == 3600 && spring[1].start == at("2026-03-08 09:00:00", "-04:00"))
    let autumn = Schedule.page(sunday, now: at("2026-11-01 00:00:00", "-04:00"), in: zone)!.sessions
    #expect(autumn[0].start == at("2026-11-01 01:30:00", "-04:00") && autumn[0].end.timeIntervalSince(autumn[0].start) == 3 * 3600)
}
