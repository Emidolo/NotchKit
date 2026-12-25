import Foundation
import Testing
@testable import NotchKit

private let today = Day(2026, 12, 24)!   // a Thursday
private let zone = TimeZone(secondsFromGMT: -6 * 3600)!
private let t0 = Date(timeIntervalSince1970: 1_798_128_000)   // 2026-12-24 10:00 in `zone`
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

@Test(arguments: [
    ("Leer hoy", "Leer", "2026-12-24"), ("Read TODAY.", "Read", "2026-12-24"), ("Leer mañana", "Leer", "2026-12-25"), ("Leer manana", "Leer", "2026-12-25"),
    ("Leer man\u{303}ana", "Leer", "2026-12-25"), ("Read for tomorrow", "Read", "2026-12-25"), ("Leer pasado mañana", "Leer", "2026-12-26"),
    ("Read the day after tomorrow", "Read", "2026-12-26"), ("Tarea de mañana", "Tarea", "2026-12-25"),
    ("Mate viernes", "Mate", "2026-12-25"), ("Mate jueves", "Mate", "2026-12-31"), ("Mate MIÉRCOLES", "Mate", "2026-12-30"), ("Mate el sabado", "Mate", "2026-12-26"),
    ("Ensayo para el lunes", "Ensayo", "2026-12-28"), ("Essay due: Monday", "Essay", "2026-12-28"), ("Essay due on next Tuesday", "Essay", "2026-12-29"),
    ("Examen el viernes que viene", "Examen", "2026-12-25"), ("Examen - domingo", "Examen", "2026-12-27"), ("Examen (domingo)", "Examen", "2026-12-27"),
    ("Proyecto 24/12", "Proyecto", "2026-12-24"), ("Proyecto 23/12", "Proyecto", "2027-12-23"), ("Proyecto para el 05/01", "Proyecto", "2027-01-05"),
    ("Proyecto 5/1/27", "Proyecto", "2027-01-05"), ("Proyecto 1/12/2026", "Proyecto", "2026-12-01"),
    ("Examen 15 de enero", "Examen", "2027-01-15"), ("Examen el viernes 15 de enero", "Examen", "2027-01-15"), ("Examen para el 31 de Diciembre", "Examen", "2026-12-31"),
    ("Examen 1 de mayo de 2028", "Examen", "2028-05-01"), ("Exam January 15th", "Exam", "2027-01-15"), ("Exam on 15 january 2027", "Exam", "2027-01-15"),
    ("Hoy mañana", "Hoy", "2026-12-25"), ("Ensayo para el día después de mañana", "Ensayo", "2026-12-26"),
    ("Entregar este jueves", "Entregar", "2026-12-24"), ("Essay due this thursday", "Essay", "2026-12-24"), ("Entregar el próximo jueves", "Entregar", "2026-12-31"),
    ("Entregar este jueves que viene", "Entregar", "2026-12-31"), ("Essay due next thursday", "Essay", "2026-12-31"),
    ("Examen hoy jueves", "Examen", "2026-12-24"), ("Examen mañana viernes", "Examen", "2026-12-25"), ("Leer para el día de hoy", "Leer", "2026-12-24"),
    ("Ensayo antes del lunes", "Ensayo", "2026-12-28"), ("Mate 15/01", "Mate", "2027-01-15"), ("Mate 5/1", "Mate", "2027-01-05"),
    ("Ejercicio para el 3/4", "Ejercicio", "2027-04-03"), ("Ejercicio 5 lunes", "Ejercicio 5", "2026-12-28"), ("Actividad 15/01/2027", "Actividad", "2027-01-15"),
    ("Leer  \"El día\"  ,  lunes", "Leer  \"El día\"", "2026-12-28"), ("Grupo A lunes", "Grupo A", "2026-12-28"),
]) func homeworkWithADate(_ text: String, _ title: String, _ due: String) {
    let got = StudyDates.parse(text, today: today)
    #expect(got.title == title && got.due?.description == due)
}

/// No date rather than a wrong one.
@Test(arguments: [
    "Leer Hoy en la historia", "Mañana leer", "Estudiar por la mañana", "Terminar esta mañana", "Club los lunes", "Club every monday", "Leer Mondays", "Ver Robinson-Viernes",
    "Ejercicios 1/2/3/4", "Página 15", "Comprar pan", "Leer enero", "Leer frİday", "Leer ١/٢", "", "mañana", "para el lunes",
    "Proyecto 12/31", "Proyecto 31/02", "Proyecto 0/5", "Proyecto 29/02", "Examen 31 de abril",
    "Essay due a week from monday", "Essay two days before monday", "Ensayo el día antes del lunes", "Ensayo dos días después de mañana", "Essay the day after the day after tomorrow",
    "Read last friday", "Leer el pasado viernes", "Practicar desde el lunes", "Practicar a partir de mañana", "Essay next friday", "Essay next week monday", "Club every other monday",
    "Club de lunes a viernes", "Gym monday to friday", "Gym lunes y martes", "Gym lunes, martes", "Viaje del 5 al 15 de enero", "Examen el lunes 15 de enero", "Examen mañana lunes",
    "Biografía de Santo Domingo", "Biografía de Domingo", "Essay about Black Friday", "Ensayo sobre la España de hoy", "El mundo de mañana", "The world of today", "Historia de México hasta hoy",
    "Resolver ejercicio 3/4", "Leer pág. 10/12", "Chapter 3/4", "Sumar 1/2 y 3/4", "Tarea 3/4", "Essay about 9/11", "Tienda abierta 24/7",
]) func homeworkWithoutADate(_ text: String) {
    let got = StudyDates.parse(text, today: today)
    #expect(got.title == text && got.due == nil)
}

@Test func longRunsOfSeparatorsDontFreezeTheNotch() {
    let start = Date()
    for filler in [" ", ",", "-", "(", "\t"] { _ = StudyDates.parse("Leer" + String(repeating: filler, count: 300) + "x", today: today) }
    let long = StudyDates.parse("Leer" + String(repeating: " ", count: 5000) + "lunes", today: today)
    #expect(long.title == "Leer" && long.due == today + 4)
    #expect(Date().timeIntervalSince(start) < 2)
}

@Test func daysAreRealDays() throws {
    #expect(Day(2026, 4, 31) == nil && Day(2027, 2, 29) == nil && Day(2028, 2, 29) != nil && Day(2026, 13, 1) == nil)
    #expect(today.weekday == 4 && (today + 8).description == "2027-01-01")
    #expect(StudyDates.parse("x 29/02", today: Day(2027, 12, 1)!).due == Day(2028, 2, 29))
    #expect(Day(t0, in: zone) == today && Day(at(14 * 60 - 1), in: zone) == today && Day(at(14 * 60), in: zone) == today + 1)
    #expect(try JSONDecoder().decode([Day].self, from: JSONEncoder().encode([today])) == [today])
    #expect(throws: DecodingError.self) { try JSONDecoder().decode([Day].self, from: Data(#"["2026-02-30"]"#.utf8)) }
}

@Test func focusTimerPausesAndEndsOnce() {
    var timer = StudyTimer()
    #expect(!timer.tick(at(999), in: zone) && timer.remaining(t0) == 25 * 60)
    timer.start(t0)
    timer.start(at(5))
    #expect(timer.end == at(25) && timer.remaining(at(10)) == 15 * 60)
    timer.pause(at(10), in: zone)
    let pausedEnds = timer.tick(at(500), in: zone)
    #expect(!pausedEnds && timer.remaining(at(500)) == 15 * 60 && timer.focusedToday(at(30), in: zone) == 600)
    timer.start(at(60))
    #expect(timer.end == at(75) && timer.focusedToday(at(65), in: zone) == 15 * 60)
    let ended = timer.tick(at(75), in: zone), again = timer.tick(at(76), in: zone)
    #expect(ended && !again && timer.phase == .rest && timer.status == .ready && timer.completed == 1)
    // Slept for hours past the end.
    timer.start(at(80))
    _ = timer.tick(at(400), in: zone)
    timer.start(at(410))
    #expect(timer.focusedToday(at(800), in: zone) == 50 * 60)
}

@Test func everyFourthFocusEarnsALongerBreak() {
    var timer = StudyTimer(), clock = t0, phases: [StudyTimer.Phase] = []
    for _ in 0..<9 {
        timer.start(clock)
        clock = timer.end
        _ = timer.tick(clock, in: zone)
        phases.append(timer.phase)
    }
    #expect(phases == [.rest, .focus, .rest, .focus, .rest, .focus, .longRest, .focus, .rest])
    timer = StudyTimer(completed: 4)
    timer.start(t0)
    timer.skip(at(7), in: zone)
    #expect(timer.phase == .rest && timer.completed == 4 && timer.focusedToday(at(8), in: zone) == 7 * 60)
}

@Test func focusedMinutesStartOverAtMidnight() {
    var timer = StudyTimer()
    timer.start(at(14 * 60 - 10))
    #expect(timer.focusedToday(at(14 * 60 - 1), in: zone) == 9 * 60 && timer.focusedToday(at(14 * 60 + 5), in: zone) == 5 * 60)
    _ = timer.tick(at(14 * 60 + 15), in: zone)
    #expect(timer.focusedToday(at(14 * 60 + 15), in: zone) == 15 * 60 && timer.focusedToday(at(38 * 60), in: zone) == 0)
}

@Test func homeworkIsSortedAndLabelled() {
    func task(_ title: String, _ due: Int?, done: Int? = nil) -> StudyTask { StudyTask(title: title, due: due.map { today + $0 }, done: done.map { today + $0 }) }
    let tasks = [task("none", nil), task("done", -5, done: 0), task("later", 3), task("late", -1), task("none 2", nil), task("today", 0), task("today 2", 0)]
    #expect(Study.sorted(tasks).map(\.title) == ["late", "today", "today 2", "later", "none", "none 2", "done"])
    #expect(tasks.filter { Study.isOverdue($0, today: today) }.map(\.title) == ["late"])
    #expect([-1, 0, 1, 6, 7, -2, 20].map { Study.dueLabel(today + $0, today: today) } == ["Yesterday", "Today", "Tomorrow", "Wednesday", "Thu 31 Dec", "Tue 22 Dec", "13 Jan 2027"])
    #expect(Study.longDate(today) == "Thursday 24 December 2026")
    #expect(Study.summary([task("a", 1), task("b", 1), task("c", -3), task("d", 2), task("e", nil), task("f", 0, done: 0)], today: today) == "2 due tomorrow, 1 overdue")
    #expect(Study.summary([task("a", 2)], today: today) == nil)
    var misread = StudyDates.task(" Leer Cumbres  viernes ", today: today)!
    #expect(misread.title == "Leer Cumbres" && misread.due == today + 1)
    misread.clearDue()
    #expect(misread.title == "Leer Cumbres  viernes" && misread.due == nil && StudyDates.task("  ", today: today) == nil)
}

@Test func homeworkReminderComesOnceADay() {
    func due(_ minutes: Double, at time: Int = 18 * 60, handled: Int? = nil) -> Bool { Study.reminderDue(at(minutes), at: time, handled: handled.map { today + $0 }, in: zone) }
    #expect(!due(8 * 60 - 0.1) && due(8 * 60) && due(13 * 60, handled: -1) && !due(9 * 60, handled: 0) && due(32 * 60, handled: 0) && !due(15 * 60, handled: -1))
    #expect(!due(9 * 60, at: -1))
}

@Test func timerTexts() {
    #expect([1500, 61, 1, 0].map(Study.minutes) == [25, 2, 1, 0] && [3000, 64.2, 0].map(Study.clock) == ["50:00", "1:05", "0:00"])
}

private func inTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

@Test func damagedFilesAreKept() throws {
    try inTemporaryFolder { folder in
        let url = folder.appendingPathComponent("new/study.json")
        func load() -> (value: StudyData?, canSave: Bool, error: String?) { Study.load(url, what: "homework") { try? JSONDecoder().decode(StudyData.self, from: $0) } }
        #expect(load().canSave && load().error == nil)
        var data = StudyData(tasks: [StudyTask(title: "Ñandú", due: today)])
        data.timer.start(t0)
        try Study.save(try JSONEncoder().encode(data), to: url)
        #expect(load().value == data)
        for text in ["", #"{"tasks": ["#, "[]", #"{"tasks":[null]}"#] {
            try Data(text.utf8).write(to: url)
            let damaged = load()
            #expect(damaged.value == nil && damaged.canSave && damaged.error != nil && !FileManager.default.fileExists(atPath: url.path))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).count == 4)
    }
}

@Test func notesAreAppended() throws {
    try inTemporaryFolder { folder in
        let file = Study.noteFile(in: folder, t0, in: zone)
        #expect(file.lastPathComponent == "2026-12-24.md")
        try Study.appendNote("  Año nuevo ", in: folder, t0, in: zone)
        try Study.appendNote("two\r\n\r\n  lines", in: folder, at(240), in: zone)
        #expect(try String(contentsOf: file, encoding: .utf8) == "- 10:00 Año nuevo\n- 14:00 two lines\n")
        try Data("# Mine".utf8).write(to: file)
        try Study.appendNote("x", in: folder, t0, in: zone)
        #expect(try String(contentsOf: file, encoding: .utf8) == "# Mine\n- 10:00 x\n")
        // Two at once don't land on top of each other.
        DispatchQueue.concurrentPerform(iterations: 100) { try? Study.appendNote("n\($0)", in: folder, t0, in: zone) }
        #expect(try String(contentsOf: file, encoding: .utf8).split(separator: "\n").count == 102)
    }
}
