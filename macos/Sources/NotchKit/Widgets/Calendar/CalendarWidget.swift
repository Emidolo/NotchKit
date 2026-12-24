import EventKit
import SwiftUI

@MainActor extension Widget {
    static let calendar = Widget(id: "calendar", title: "Calendar", icon: "calendar", needs: "Asks to see your calendar", indicator: {
        guard let event = CalendarModel.shared.soon else { return nil }
        return AnyView(HStack(spacing: 4) {
            Image(systemName: "calendar")
            Text(timerInterval: min(Date(), event.start)...event.start, countsDown: true).monospacedDigit()
        }
        .font(.system(size: 10, weight: .medium))
        .accessibilityElement(children: .combine).accessibilityLabel("\(event.title) starts soon"))
    }) {
        AnyView(CalendarView())
    }
}

/// Today's and tomorrow's events, read from the Mac's own calendar. Nothing is stored or sent.
@MainActor @Observable
final class CalendarModel {
    static let shared = CalendarModel()

    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    /// Those that haven't ended, in order.
    private(set) var events: [Upcoming] = []
    /// When the calendar was last looked at, which is whenever something in it is due.
    private(set) var checked = Date()
    /// Starts within minutes: counted down beside the closed notch.
    private(set) var soon: Upcoming?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var announced = Set<String>()
    @ObservationIgnored private var wait: Task<Void, Never>?
    @ObservationIgnored private var observer: Any?

    /// Follows the calendar, if it was allowed before. Never asks.
    func start() {
        access = EKEventStore.authorizationStatus(for: .event)
        if observer == nil {
            // Also sent when access is given or taken away in System Settings.
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
                MainActor.assumeIsolated { CalendarModel.shared.start() }
            }
        }
        guard access == .fullAccess else {
            wait?.cancel()
            events = []
            soon = nil
            return
        }
        refresh()
    }

    func allow() {
        guard access == .notDetermined else {
            // Once refused, only System Settings can change it.
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        Task {
            NSApp.activate(ignoringOtherApps: true)
            _ = try? await store.requestFullAccessToEvents()
            start()
            // The notch closed when the cursor left for the question.
            NotchController.shared.show(.calendar)
            NotchController.shared.peek()
        }
    }

    private func refresh() {
        let now = Date(), calendar = Calendar.current
        let dayAfterTomorrow = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now))!
        checked = now
        events = Agenda.sorted(store.events(matching: store.predicateForEvents(withStart: now, end: dayAfterTomorrow, calendars: nil))
            .filter { event in
                !event.isAllDay && event.status != .canceled && event.endDate > now
                    && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }
            .map { Upcoming(title: ($0.title ?? "").isEmpty ? "Event" : $0.title, start: $0.startDate, end: $0.endDate, link: Agenda.call(in: [$0.url?.absoluteString, $0.location, $0.notes])) })
        let close = events.filter { Agenda.isSoon($0, now: now) }
        soon = close.first
        let new = close.filter { !announced.contains($0.id) }
        if let event = new.first {
            let title = event.title + (new.count > 1 ? " and \(new.count - 1) more" : "")
            Notices.post(Notice(icon: event.link == nil ? "calendar" : "video", title: title, detail: Agenda.when(event, now: now), page: Widget.calendar.id))
        }
        announced = Set(close.map(\.id))

        // Nothing runs until something changes. Every half hour at the latest, for days that go by without an event.
        let pause = min(Agenda.nextChange(events, now: now)?.timeIntervalSince(now) ?? .infinity, 1800)
        wait?.cancel()
        wait = Task {
            try? await Task.sleep(for: .seconds(pause + 0.1))
            if !Task.isCancelled { refresh() }
        }
    }

    func join(_ event: Upcoming) {
        guard let link = event.link else { return }
        NSWorkspace.shared.open(link)
        NotchController.shared.collapse()
    }
}

/// Home's line: what comes next and when. When its video call is about to start, the line joins it.
struct NextEvent: View {
    let scale: CGFloat
    private let model = CalendarModel.shared

    var body: some View {
        // The minutes have to go down while it is on show.
        TimelineView(.everyMinute) { _ in
            let now = Date()
            HStack(spacing: 6 * scale) {
                if let event = Agenda.next(model.events, now: now) {
                    Text(Agenda.canJoin(event, now: now) ? "Join \(event.title)" : event.title).truncationMode(.tail)
                    Text(Agenda.when(event, now: now)).opacity(0.65).fixedSize()
                } else {
                    Text(model.access == .fullAccess ? "Nothing coming up" : "See your next event")
                }
            }
            .font(.system(size: HomeRow.fontSize * scale, weight: .semibold)).lineLimit(1)
        }
    }
}

private struct CalendarView: View {
    private let model = CalendarModel.shared

    var body: some View {
        page.onAppear { model.start() }
    }

    @ViewBuilder private var page: some View {
        let scale = NotchController.shared.homeScale
        if model.access != .fullAccess {
            let refused = model.access != .notDetermined
            TileGrid(tiles: [Tile(title: refused ? "Allow it in System Settings" : "Show my calendar", icon: "calendar") { model.allow() }],
                     scale: scale, note: "Your events never leave this Mac")
        } else if model.events.isEmpty {
            EmptyHint(icon: "calendar", title: "Nothing coming up", detail: "Today and tomorrow are free.")
        } else {
            TimelineView(.everyMinute) { _ in
                let now = Date()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.events.filter { $0.end > now }) { row($0, now: now, scale: scale) }
                    }
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func row(_ event: Upcoming, now: Date, scale: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text(event.title).font(.system(size: 14 * scale, weight: .semibold))
            Spacer(minLength: 0)
            Text(Agenda.when(event, now: now)).font(.system(size: 13 * scale)).foregroundStyle(.white.opacity(0.65)).fixedSize()
            if event.link != nil {
                let lit = Agenda.canJoin(event, now: now)
                Button { model.join(event) } label: {
                    Label("Join", systemImage: "video").font(.system(size: 12 * scale, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 24 * scale)
                        .foregroundStyle(lit ? .black : .white)
                        .background(.white.opacity(lit ? 1 : 0.16), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Join \(event.title)")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14).frame(height: 38 * scale)
        .tile(lit: false)
    }
}
