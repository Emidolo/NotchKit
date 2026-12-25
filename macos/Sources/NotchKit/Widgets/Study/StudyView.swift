import SwiftUI

/// The timer on the left; homework, notes or classes on the right.
struct StudyView: View {
    @Bindable private var model = StudyModel.shared
    @FocusState private var typing: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            FocusTimerView().frame(width: 168)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    tab(.homework, "checklist", "Homework")
                    tab(.notes, "note.text", "Notes")
                    tab(.classes, "calendar.day.timeline.left", "Classes")
                    header
                }
                .frame(height: 30)
                switch model.page {
                case .homework: HomeworkList()
                case .notes: NotesList()
                case .classes: if model.editingTimetable { TimetableEditor() } else { ClassList() }
                }
            }
        }
        .controlSize(.small)
        .onAppear { model.removeOldDone() }
    }

    private func tab(_ page: StudyModel.Page, _ icon: String, _ label: String) -> some View {
        let on = model.page == page
        return Button { model.page = page } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                .background(.white.opacity(on ? 0.24 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var header: some View {
        switch model.page {
        case .homework:
            field("Essay due monday, Mate 15/01", label: "Add homework", text: $model.homeworkDraft) { model.addHomework() }
        case .notes:
            field("Add a note", label: "Add a note", text: $model.noteDraft) { Task { await model.addNote() } }
            iconButton("folder", "Open the notes folder") {
                try? FileManager.default.createDirectory(at: StudyNotes.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(StudyNotes.folder)
            }
        case .classes:
            Text(model.editingTimetable ? "One class per line" : ClassList.heading(model.classes, now: model.checked))
                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if model.editingTimetable {
                Button("Done") { model.editingTimetable = false }
            } else {
                iconButton("pencil", "Edit your classes") { model.editingTimetable = true }
            }
        }
    }

    private func field(_ prompt: String, label: String, text: Binding<String>, submit: @escaping () -> Void) -> some View {
        TextField(label, text: text, prompt: Text(prompt).foregroundStyle(.white.opacity(0.5)))
            .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 11).frame(height: 30)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .focused($typing)
            .onSubmit {
                submit()
                // Return would otherwise leave the field, and homework often comes in twos.
                typing = true
            }
    }
}

private struct FocusTimerView: View {
    private let model = StudyModel.shared

    var body: some View {
        let timer = model.timer, ready = timer.status == .ready, started = !ready || timer.phase != .focus
        VStack(spacing: 6) {
            Text(timer.phase.title + (timer.phase == .focus ? " \(timer.completed % 4 + 1) of 4" : "") + (timer.status == .paused ? ", paused" : ""))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 2) {
                    Text(Study.clock(timer.remaining(context.date)))
                        .font(.system(size: 38, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(timer.status == .paused ? .gray : timer.phase == .focus ? .white : .green)
                    Text("\(Int(timer.focusedToday(context.date) / 60)) min focused today").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                if timer.status == .running {
                    main("Pause", lit: false) { model.pause() }
                } else {
                    main(ready ? "Start" : "Resume", lit: true) { model.resume() }
                }
                if started {
                    iconButton("forward.end.fill", "Skip to the next phase") { model.skip() }
                    iconButton("stop.fill", "Stop and go back to the first focus") { model.stop() }
                }
            }
            .padding(.top, 4)
            if !started {
                HStack(spacing: 4) {
                    ForEach(StudyTimer.presets, id: \.self) { preset in
                        let on = preset.focus == timer.focusMinutes && preset.rest == timer.restMinutes
                        Button { model.choose(preset) } label: {
                            Text(preset.title).font(.system(size: 11, weight: .medium)).monospacedDigit()
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(.white.opacity(on ? 0.24 : 0), in: Capsule()).contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("\(preset.focus) minutes of focus, \(preset.rest) of break")
                        .accessibilityLabel("\(preset.focus) minutes of focus, \(preset.rest) of break")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func main(_ title: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).frame(width: 92, height: 30).tile(lit: lit).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The line under a page: what just happened, with a way to take it back.
private struct Footer: View {
    let text: String
    var problem = false
    var button: (title: String, action: () -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Text(text).font(.system(size: 11.5)).foregroundStyle(problem ? .orange : .white.opacity(0.65)).lineLimit(1).help(text)
            Spacer(minLength: 0)
            if let button { Button(button.title, action: button.action) }
        }
        .frame(height: 20)
    }
}

private struct HomeworkList: View {
    private let model = StudyModel.shared

    var body: some View {
        let today = Day(model.checked), tasks = model.tasks
        if tasks.isEmpty {
            EmptyHint(icon: "checklist", title: "No homework", detail: "Type it with its date: “Ensayo para el lunes”.").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 2) { ForEach(tasks) { row($0, today) } }
            }
            .frame(maxHeight: .infinity)
        }
        // Adding is always the later of the two: deleting clears `dated`.
        if let error = model.homeworkError {
            Footer(text: error, problem: true)
        } else if let task = model.dated, let due = task.due {
            Footer(text: "Due \(Study.longDate(due))", button: ("No date", { model.clearDue(task) }))
        } else if let last = model.deleted.last {
            Footer(text: "Deleted “\(last.task.title)”", button: ("Undo", { model.undoDelete() }))
        }
    }

    private func row(_ task: StudyTask, _ today: Day) -> some View {
        HStack(spacing: 8) {
            Button { model.setDone(task, task.done == nil) } label: {
                Image(systemName: task.done == nil ? "circle" : "checkmark.circle.fill").font(.system(size: 14)).frame(width: 20, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.title)
            .accessibilityValue(task.done == nil ? "To do" : "Done")
            Text(task.title).font(.system(size: 13)).strikethrough(task.done != nil).foregroundStyle(task.done == nil ? .white : .gray).lineLimit(1).help(task.title)
            Spacer(minLength: 0)
            if let due = task.due {
                Button { model.clearDue(task) } label: {
                    Text(Study.dueLabel(due, today: today)).font(.system(size: 12)).fixedSize()
                        .foregroundStyle(Study.isOverdue(task, today: today) ? .red : .white.opacity(0.65)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Due \(Study.longDate(due)). Click to remove the date." + (task.typed.map { "\nYou typed: \($0)" } ?? ""))
            }
            iconButton("trash", "Delete \(task.title)") { model.delete(task) }.font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(height: 24)
    }
}

private struct NotesList: View {
    private let model = StudyModel.shared

    var body: some View {
        Group {
            if model.notes.isEmpty {
                EmptyHint(icon: "note.text", title: "No notes today", detail: "They go to a file per day in Documents.").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        Text(model.notes).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).id("notes")
                    }
                    // The newest are at the end.
                    .onAppear { scroller.scrollTo("notes", anchor: .bottom) }
                    .onChange(of: model.notes) { scroller.scrollTo("notes", anchor: .bottom) }
                }
                .frame(maxHeight: .infinity)
            }
            if let error = model.notesError { Footer(text: error, problem: true) }
        }
        .task { await model.readNotes() }
    }
}

/// Today's classes until the last one ends, then those of the next day that has any.
private struct ClassList: View {
    private let model = StudyModel.shared

    static func heading(_ classes: [SchoolClass], now: Date) -> String {
        guard let page = Schedule.page(classes, now: now), let first = page.sessions.first else { return "Classes" }
        let today = Day(now)
        return Study.dueLabel(page.day, today: today) + (page.day == today ? "" : ", first class at \(Schedule.clock(first.lesson.start))")
    }

    var body: some View {
        let now = model.checked
        if let page = Schedule.page(model.classes, now: now) {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing: 2) { ForEach(page.sessions, id: \.self) { row($0, now) } }
                }
                .onAppear { if let next = page.sessions.first(where: { $0.end > now }) { scroller.scrollTo(next, anchor: .top) } }
            }
            .frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                EmptyHint(icon: "calendar.day.timeline.left", title: "No classes yet", detail: "The notch tells you before each one.")
                Button("Add your classes") { model.editingTimetable = true }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        if let error = model.timetableError { Footer(text: error, problem: true) }
    }

    private func row(_ session: ClassSession, _ now: Date) -> some View {
        let past = session.end <= now, current = session.start <= now && !past
        return HStack(spacing: 8) {
            Text(session.lesson.times).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.65)).frame(width: 84, alignment: .leading)
            Text(session.lesson.name).font(.system(size: 13, weight: current ? .semibold : .regular)).help(session.lesson.name)
            Spacer(minLength: 0)
            if let room = session.lesson.room { Text(room).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).frame(maxWidth: 100, alignment: .trailing) }
            if current { Text("\(Study.minutes(session.end.timeIntervalSince(now))) min left").font(.system(size: 12)).foregroundStyle(.green).fixedSize() }
        }
        .lineLimit(1)
        .padding(.horizontal, 8).frame(height: 26)
        .background(.white.opacity(current ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(past ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }
}

private struct TimetableEditor: View {
    @Bindable private var model = StudyModel.shared
    private static let example = "lun mié vie 7:00-8:30 Cálculo @ A-204\nmonday to friday 13:00-14:00 History"

    var body: some View {
        TextEditor(text: Binding(get: { model.timetable }, set: { model.setTimetable($0) }))
            .font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden)
            .padding(6)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .topLeading) {
                if model.timetable.isEmpty {
                    Text(Self.example).font(.system(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.4)).padding(.leading, 11).padding(.top, 6).allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Classes, one per line")
        let warnings = [model.timetableError].compactMap { $0 } + model.problems.map { "Line \($0.line): \($0.why)" } + Schedule.overlaps(model.classes)
        if let first = warnings.first {
            Text(first + (warnings.count > 1 ? " And \(warnings.count - 1) more." : "")).font(.system(size: 11.5)).foregroundStyle(.orange)
                .lineLimit(2).help(warnings.joined(separator: "\n")).frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack(spacing: 12) {
            Toggle("Class notices", isOn: $model.classNotices).fixedSize().help("Five minutes before each class")
            Spacer(minLength: 0)
            Picker("Homework at", selection: $model.reminderTime) {
                Text("Off").tag(-1)
                ForEach(12..<48, id: \.self) { Text(Schedule.clock($0 * 30)).tag($0 * 30) }
            }
            .fixedSize()
        }
        .font(.system(size: 11.5))
    }
}
