import Foundation
import Testing
@testable import NotchKit

private let now = Date(timeIntervalSince1970: 1_766_592_000) // 2025-12-24 16:00 UTC
private func event(_ title: String, in minutes: Double, lasting length: Double = 60, link: URL? = nil) -> Upcoming {
    Upcoming(title: title, start: now.addingTimeInterval(minutes * 60), end: now.addingTimeInterval((minutes + length) * 60), link: link)
}

@Test func aLongEventMakesWayForTheNextOne() {
    let school = event("School", in: -120, lasting: 300), math = event("Math", in: 30), art = event("Art", in: 90)
    #expect(Agenda.next([art, school, math], now: now) == math)
    #expect(Agenda.next([event("Just begun", in: -5), math], now: now)?.title == "Just begun")
    #expect(Agenda.next([event("Over", in: -8, lasting: 5)], now: now) == nil)
    #expect(Agenda.next([], now: now) == nil)
}

@Test func theOneWithACallGoesFirst() {
    let link = URL(string: "https://zoom.us/j/1")!
    let sorted = Agenda.sorted([event("Later", in: 60), event("Busy", in: 30), event("Standup", in: 30), event("Standup", in: 30, link: link)])
    #expect(sorted == [event("Standup", in: 30, link: link), event("Busy", in: 30), event("Later", in: 60)])
    #expect(Agenda.next(sorted, now: now)?.title == "Standup")
}

@Test func saysWhenAnEventIs() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    func when(_ minutes: Double) -> String { Agenda.when(event("", in: minutes), now: now, calendar: calendar) }
    #expect(when(-3) == "now")
    #expect(when(0) == "now")
    #expect(when(9.5) == "in 10 min")
    #expect(when(59) == "in 59 min")
    #expect(when(60).hasPrefix("at "))
    #expect(when(9 * 60).hasPrefix("tomorrow, "))
    // Within the hour it doesn't matter that midnight is in between.
    #expect(Agenda.when(event("", in: 8 * 60 + 5), now: now.addingTimeInterval(7.5 * 3600), calendar: calendar) == "in 35 min")
}

@Test func joiningIsOfferedAroundTheStart() {
    let link = URL(string: "https://meet.google.com/abc-defg-hij")!
    #expect(!Agenda.canJoin(event("", in: 11, link: link), now: now))
    #expect(Agenda.canJoin(event("", in: 10, link: link), now: now))
    #expect(Agenda.canJoin(event("", in: -30, link: link), now: now))
    #expect(!Agenda.canJoin(event("", in: 5), now: now))
    #expect(Agenda.isSoon(event("", in: 10), now: now) && !Agenda.isSoon(event("", in: 0), now: now))
}

@Test func wakesUpForTheNextThingToSay() {
    #expect(Agenda.nextChange([event("", in: 30)], now: now) == now.addingTimeInterval(20 * 60))
    #expect(Agenda.nextChange([event("", in: 10)], now: now) == now.addingTimeInterval(10 * 60))
    #expect(Agenda.nextChange([event("", in: -20), event("", in: 300)], now: now) == now.addingTimeInterval(40 * 60))
    #expect(Agenda.nextChange([], now: now) == nil)
}

@Test func findsOnlyRealVideoCalls() {
    func host(_ texts: String?...) -> String? { Agenda.call(in: texts)?.host() }
    #expect(host(nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x\nSee https://example.com") == "us02web.zoom.us")
    #expect(host("https://meet.google.com/abc-defg-hij") == "meet.google.com")
    #expect(host("https://example.com/a https://teams.microsoft.com/l/meetup-join/1") == "teams.microsoft.com")
    #expect(host("https://zoom.us.evil.com/j/1", "https://evilzoom.us/j/1", "http://zoom.us/j/1", "https://zoom.us@evil.com/j/1") == nil)
    #expect(host("https://evil.com%2F.zoom.us/j/1") == nil)
    let invitation = "https://us02web.zoom.us/meeting/tZabc/ics?icsToken=1 https://support.zoom.us/hc/en-us <a>https://zoom.us/j/1<br>Bye"
    #expect(Agenda.call(in: [invitation])?.absoluteString == "https://zoom.us/j/1")
    // The service's front page, as signatures have, is not a call.
    #expect(host("https://zoom.us", "https://zoom.us/") == nil)
}
