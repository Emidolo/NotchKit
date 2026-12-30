import Foundation
import Testing
@testable import NotchKit

private func summary(_ json: String) -> MonitorSummary? { MonitorSummary.parse(Data(json.utf8)) }
private func down(_ ids: Int...) -> MonitorSummary { MonitorSummary(total: 5, up: 5 - ids.count, down: ids.map { .init(id: $0, name: "m\($0)") }) }

@Test func summaryIsRead() {
    let read = summary(#"{"total":3,"up":2,"down":[{"id":13,"name":"NotchKit","message":"Falló Test en main","since":1798176572722}],"new":1}"#)
    #expect(read == MonitorSummary(total: 3, up: 2, down: [.init(id: 13, name: "NotchKit", message: "Falló Test en main", since: 1_798_176_572_722)]))
    #expect(summary(#"{"total":1,"up":0,"down":[{"id":1,"name":"a","message":"","since":null}],"unknown":1}"#)?.unknown == 1)
}

@Test(arguments: ["", "null", "[]", "{}", "<!doctype html>", #"{"total":3,"up":3}"#, #"{"total":3,"up":3,"down":null}"#, #"{"total":"x","up":3,"down":[]}"#,
                  #"{"total":3,"up":2,"down":[null]}"#, #"{"total":3,"up":2,"down":[{"id":1,"name":null}]}"#])
func otherAnswersArentVigia(_ json: String) { #expect(summary(json) == nil) }

@Test func monitorsAreRead() {
    let rows = MonitorRow.parse(Data(#"{"monitors":[{"id":9,"name":"ChessLab","kind":"http","enabled":true,"status":"up","message":"200","lastMs":12},{"id":2,"name":"b","enabled":false,"status":"pending"},{"id":3,"name":"c","enabled":true,"status":"up","stale":true}]}"#.utf8))
    #expect(rows?.map(\.word) == ["Up", "Paused", "Couldn’t be checked"] && MonitorRow.parse(Data(#"{"monitors":[{"id":1}]}"#.utf8)) == nil)
}

@Test func monitorAddresses() {
    #expect(MonitorState.address(" http://127.0.0.1:4880/ ") == "http://127.0.0.1:4880")
    #expect(MonitorState.address("https://casa.example/vigia//?a=b#c") == "https://casa.example/vigia")
    for bad in ["", "vigia", "127.0.0.1:4880", "localhost:4880", "ftp://a", "file:///a", "javascript:alert(1)", "http://", "http://a:99999"] {
        #expect(MonitorState.address(bad) == nil, "\(bad)")
    }
}

@Test func onlyWhatWentDownSinceIsNews() {
    var state = MonitorState()
    func news(_ answer: MonitorSummary?) -> [Int] { state.apply(answer).map(\.id) }
    #expect(news(down(1)) == [] && news(down(1)) == [] && news(down(1, 2)) == [2])
    #expect(news(nil) == [] && news(nil) == [] && !state.silent && state.last?.down.count == 2)
    #expect(news(nil) == [] && state.silent)
    #expect(news(down(2, 3)) == [3] && !state.silent && news(down()) == [] && news(down(2)) == [2])
    #expect(MonitorState.pollDelay(available: false, failures: 2) == 30 && MonitorState.pollDelay(available: false, failures: 3) == 300 && MonitorState.pollDelay(available: true, failures: 100) == 30)
}

@Test func monitorTexts() {
    let minute = 60_000.0, hour = 60 * minute
    #expect([-5 * hour, minute, hour - 1, hour, 3 * hour + 20 * minute, 24 * hour, 71 * hour].map(MonitorState.duration) == ["under a minute", "1 min", "59 min", "1 h", "3 h 20 min", "1 day", "2 days"])
    #expect(down().headline == "Everything is up" && down(1).headline == "1 is down" && down(1, 2).headline == "2 are down")
    #expect(MonitorSummary(total: 3, up: 2, down: []).headline == "Nothing is down, 1 not checked yet" && MonitorSummary(total: 0, up: 0, down: []).headline == "Nothing is being watched")
    #expect(MonitorSummary(total: 5, up: 2, down: [], unknown: 2).headline == "Nothing is known to be down, 2 couldn’t be checked, 1 not checked yet")
}
