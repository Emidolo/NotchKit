import AppKit
import SwiftUI

@MainActor extension Widget {
    static let study = Widget(id: "study", title: "Study", icon: "graduationcap", indicator: {
        let model = StudyModel.shared, now = model.checked
        let timer = model.timer.status == .ready ? nil : model.timer, soon = model.soon
        guard timer != nil || soon != nil else { return nil }
        return AnyView(HStack(spacing: 5) {
            // The ears are narrow: the class about to start goes before the timer's icon.
            if let soon {
                HStack(spacing: 2) {
                    Image(systemName: "book.fill")
                    Text("\(Study.minutes(soon.start.timeIntervalSince(now)))m")
                }
                .foregroundStyle(.yellow)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(soon.lesson.name) starts in \(Study.minutes(soon.start.timeIntervalSince(now))) minutes")
            }
            if let timer {
                HStack(spacing: 2) {
                    if soon == nil { Image(systemName: timer.phase == .focus ? "timer" : "cup.and.saucer.fill") }
                    Text("\(Study.minutes(timer.remaining(now)))m")
                }
                .foregroundStyle(timer.status == .paused ? .gray : timer.phase == .focus ? .white : .green)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(timer.phase.title), \(Study.minutes(timer.remaining(now))) minutes left\(timer.status == .paused ? ", paused" : "")")
            }
        }
        .font(.system(size: 10, weight: .semibold)).monospacedDigit().fixedSize())
    }) {
        AnyView(StudyView())
    }
}

extension StudyTimer.Phase {
    var title: String {
        switch self {
        case .focus: "Focus"
        case .rest: "Break"
        case .longRest: "Longer break"
        }
    }
}

/// One Markdown file per day in Documents/NotchKit Notes. Any widget can add to it.
enum StudyNotes {
    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchKit Notes")

    /// Adds a line with the time to today's notes. Off the main thread: the first time, macOS asks whether NotchKit may use Documents.
    /// Returns what went wrong, or nil.
    static func append(_ text: String) async -> String? {
        await Task.detached {
            do { try Study.appendNote(text, in: folder, Date()) } catch { return "The note wasn’t saved: \(error.localizedDescription)" }
            return nil
        }.value
    }

    static func today() async -> (text: String, error: String?) {
        await Task.detached {
            let file = Study.noteFile(in: folder, Date())
            do { return (try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), nil) } catch CocoaError.fileReadNoSuchFile {
                return ("", nil)
            } catch { return ("", "Today’s notes can’t be read: \(error.localizedDescription)") }
        }.value
    }
}

/// The focus timer, homework, notes and classes, and the notices they send.
@MainActor @Observable
final class StudyModel {
    static let shared = StudyModel()
    enum Page: String, CaseIterable { case homework, notes, classes }

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchKit")
    private static let homeworkFile = folder.appendingPathComponent("study.json"), timetableFile = folder.appendingPathComponent("schedule.txt")

    // The view goes away whenever the notch closes; what was half typed stays here.
    var page = Page.homework
    var homeworkDraft = ""
    var noteDraft = ""
    var editingTimetable = false

    private var data = StudyData()
    var timer: StudyTimer { data.timer }
    var tasks: [StudyTask] { Study.sorted(data.tasks) }
    private(set) var homeworkError: String?
    /// The task just added with a date read from its text, for a moment, so a date that was misread is noticed.
    private(set) var dated: StudyTask?
    /// Deleted a moment ago, with their places, while they can still be brought back.
    private(set) var deleted: [(task: StudyTask, index: Int)] = []

    private(set) var notes = ""
    private(set) var notesError: String?

    /// As typed, wrong lines included.
    private(set) var timetable = ""
    private(set) var classes: [SchoolClass] = []
    private(set) var problems: [Schedule.Problem] = []
    private(set) var timetableError: String?
    /// Starts within ten minutes.
    private(set) var soon: ClassSession?
    /// When the clock was last looked at: every minute, and when a phase ends.
    private(set) var checked = Date()

    var classNotices = UserDefaults.standard.object(forKey: "classNotices") as? Bool ?? true {
        didSet { UserDefaults.standard.set(classNotices, forKey: "classNotices") }
    }
    /// Minutes after midnight; negative is off.
    var reminderTime = UserDefaults.standard.object(forKey: "homeworkReminder") as? Int ?? 18 * 60 {
        didSet { UserDefaults.standard.set(reminderTime, forKey: "homeworkReminder") }
    }

    @ObservationIgnored private var canSaveHomework = true
    @ObservationIgnored private var canSaveTimetable = true
    @ObservationIgnored private var announced: Date?
    @ObservationIgnored private var reminded = UserDefaults.standard.string(forKey: "homeworkReminded")
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var forget: Task<Void, Never>?

    /// Reads what was saved and starts the clock. A phase that ended while NotchKit was closed is finished right away.
    func start() {
        let homework = Study.load(Self.homeworkFile, what: "homework") { try? JSONDecoder().decode(StudyData.self, from: $0) }
        data = homework.value ?? StudyData()
        (canSaveHomework, homeworkError) = (homework.canSave, homework.error)
        // A power cut can leave a file full of zeros.
        let saved = Study.load(Self.timetableFile, what: "timetable") { data in String(data: data, encoding: .utf8).flatMap { $0.contains("\0") ? nil : $0 } }
        timetable = saved.value ?? ""
        (canSaveTimetable, timetableError) = (saved.canSave, saved.error)
        (classes, problems) = Schedule.parse(timetable)
        keepTime()
    }

    /// Everything here happens on a whole minute or at the end of a phase. Never waiting longer also notices waking up and a changed clock.
    private func keepTime() {
        clock?.cancel()
        clock = Task {
            while !Task.isCancelled {
                update()
                let now = Date(), minute = 60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                let phase = timer.status == .running ? max(0, timer.end.timeIntervalSince(now)) : .infinity
                try? await Task.sleep(for: .seconds(min(minute, phase) + 0.05))
            }
        }
    }

    private func update() {
        // The Mac may have travelled.
        NSTimeZone.resetSystemTimeZone()
        let now = Date()
        checked = now
        if data.timer.tick(now) { finished() }
        soon = Schedule.soon(classes, now: now)
        if let next = Schedule.announce(classes, now: now), next.start != announced {
            announced = next.start
            if classNotices {
                // Not while something may be being written on another page.
                if !NotchController.shared.expanded { page = .classes }
                let detail = ["in \(Study.minutes(next.start.timeIntervalSince(now))) min", next.lesson.room].compactMap { $0 }.joined(separator: " · ")
                Notices.post(Notice(icon: "book.fill", title: next.lesson.name, detail: detail, page: Widget.study.id))
            }
        }
        remind(now)
    }

    private func remind(_ now: Date) {
        let today = Day(now), notch = NotchController.shared
        guard Study.reminderDue(now, at: reminderTime, handled: reminded == today.description ? today : nil) else { return }
        // Not now; the next minute asks again.
        guard !notch.expanded, !notch.overFullscreen, notch.notice == nil, !DictationModel.shared.recording, timer.phase != .focus || timer.status != .running else { return }
        // Also when nothing is due, or homework added later in the evening would bring the notice at once.
        reminded = today.description
        UserDefaults.standard.set(reminded, forKey: "homeworkReminded")
        guard let summary = Study.summary(data.tasks, today: today) else { return }
        page = .homework
        Notices.post(Notice(icon: "checklist", title: "Homework", detail: summary, page: Widget.study.id))
    }

    // MARK: Timer

    func resume() { change { $0.start($1) } }
    func pause() { change { $0.pause($1) } }
    func skip() { change { $0.skip($1) } }
    func stop() { change { $0.stop($1) } }

    func choose(_ preset: StudyTimer.Preset) {
        data.timer.focusMinutes = preset.focus
        data.timer.restMinutes = preset.rest
        saveHomework()
    }

    private func change(_ change: (inout StudyTimer, Date) -> Void) {
        let now = Date()
        // Time may have run out just before the click; then the phase is over and there is nothing to pause or skip.
        if data.timer.tick(now) { finished() } else { change(&data.timer, now) }
        saveHomework()
        keepTime()
    }

    private func finished() {
        saveHomework()
        NSSound(named: "Glass")?.play()
        let focus = timer.phase == .focus
        Notices.post(Notice(icon: focus ? "timer" : "cup.and.saucer.fill", title: focus ? "Break’s over" : "Focus done",
                            detail: focus ? "\(timer.focusMinutes) min focus next" : "Take \(Int(timer.length / 60)) min", page: Widget.study.id))
    }

    // MARK: Homework

    func addHomework() {
        guard let task = StudyDates.task(homeworkDraft, today: Day(Date())) else { return }
        homeworkDraft = ""
        data.tasks.append(task)
        dated = task.due == nil ? nil : task
        forgetSoon()
        saveHomework()
    }

    /// The date was misread or isn't wanted: back to the text as it was typed.
    func clearDue(_ task: StudyTask) {
        if dated?.id == task.id { dated = nil }
        edit(task) { $0.clearDue() }
    }

    func setDone(_ task: StudyTask, _ done: Bool) { edit(task) { $0.done = done ? Day(Date()) : nil } }

    private func edit(_ task: StudyTask, _ change: (inout StudyTask) -> Void) {
        guard let index = data.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        change(&data.tasks[index])
        saveHomework()
    }

    func delete(_ task: StudyTask) {
        guard let index = data.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        deleted.append((data.tasks.remove(at: index), index))
        dated = nil
        forgetSoon()
        saveHomework()
    }

    func undoDelete() {
        guard let last = deleted.popLast() else { return }
        data.tasks.insert(last.task, at: min(last.index, data.tasks.count))
        saveHomework()
    }

    /// What was done before today has been seen enough.
    func removeOldDone() {
        let today = Day(Date())
        guard data.tasks.contains(where: { $0.done.map { $0 < today } == true }) else { return }
        data.tasks.removeAll { $0.done.map { $0 < today } == true }
        saveHomework()
    }

    private func forgetSoon() {
        forget?.cancel()
        forget = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            deleted = []
            dated = nil
        }
    }

    private func saveHomework() {
        guard canSaveHomework else { return }
        do {
            try Study.save(JSONEncoder().encode(data), to: Self.homeworkFile)
            homeworkError = nil
        } catch { homeworkError = "Homework wasn’t saved: \(error.localizedDescription)" }
    }

    // MARK: Notes and classes

    func addNote() async {
        let text = noteDraft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        noteDraft = ""
        let error = await StudyNotes.append(text)
        await readNotes()
        guard let error else { return }
        // A note that couldn't be written goes back to the field.
        notesError = error
        if noteDraft.isEmpty { noteDraft = text }
    }

    func readNotes() async { (notes, notesError) = await StudyNotes.today() }

    func setTimetable(_ text: String) {
        timetable = text
        (classes, problems) = Schedule.parse(text)
        soon = Schedule.soon(classes, now: Date())
        guard canSaveTimetable else { return }
        do {
            try Study.save(Data(text.utf8), to: Self.timetableFile)
            timetableError = nil
        } catch { timetableError = "The timetable wasn’t saved: \(error.localizedDescription)" }
    }

    /// Its line on Home.
    var phrase: String {
        let minutes = Study.minutes(timer.remaining(checked))
        if timer.status == .running { return "\(timer.phase.title), \(minutes) min left" }
        if timer.status == .paused { return "\(timer.phase.title) paused, \(minutes) min left" }
        if let soon { return "\(soon.lesson.name) at \(Schedule.clock(soon.lesson.start))" }
        return Study.summary(data.tasks, today: Day(checked)).map { "Homework: \($0)" } ?? "Start studying"
    }
}
