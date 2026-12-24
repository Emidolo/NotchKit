import Foundation
import Testing
@testable import NotchKit

@Test func readsClaudeLimits() {
    let answer = LimitsAPI.claude(#"{"num_turns":0,"result":"You are currently using your subscription\n\nCurrent session: 4% used · 29m of 5h · resets Dec 21, 7pm (America/Mexico_City)\nCurrent week (all models): 27.5% used · resets Dec 22, 5am (America/Mexico_City)\nCurrent week (Fable): 0% used\n\n  64%  Start fresh"}"#)
    #expect(answer == LimitsAnswer(limits: [Limit(name: "Session", used: 4, resets: "Dec 21, 7pm"),
                                            Limit(name: "Week", used: 27.5, resets: "Dec 22, 5am"),
                                            Limit(name: "Week · Fable", used: 0, resets: "")]))
    #expect(LimitsAPI.claude(#"{"num_turns":0,"result":"Not logged in\nmore"}"#) == LimitsAnswer(error: "Not logged in"))
    #expect(LimitsAPI.claude(#"{"num_turns":1,"result":"Current session: 4% used"}"#)?.outdated == true)
    #expect(LimitsAPI.claude("") == nil)
    #expect(LimitsAPI.claude("[]") == nil)
}

@Test func readsCodexLimits() throws {
    let answer = try #require(LimitsAPI.codex(#"{"id":2,"result":{"rateLimits":{},"rateLimitsByLimitId":{"codex":{"limitName":null,"primary":{"usedPercent":12,"windowDurationMins":300,"resetsAt":null},"secondary":{"usedPercent":80,"windowDurationMins":10080,"resetsAt":1798489687}},"x":{"limitName":"Mini","primary":{"usedPercent":1,"windowDurationMins":120},"secondary":null}}}}"#))
    #expect(answer.limits.map(\.name) == ["Session", "Week", "2 hours · Mini"])
    #expect(answer.limits.map(\.used) == [12, 80, 1])
    #expect(answer.limits[0].resets.isEmpty)
    #expect(answer.limits[1].resets.hasPrefix("Dec 2"))
    #expect(LimitsAPI.codex(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":5,"windowDurationMins":300}}}}"#)?.limits.count == 1)
    #expect(LimitsAPI.codex(#"{"id":1,"result":{}}"#) == nil)
    #expect(LimitsAPI.codex("log") == nil)
    #expect(LimitsAPI.codex(#"{"id":2,"error":{"code":1,"message":"Sign in"}}"#)?.error == "Sign in")
}

@Test func serverToolRunsUntilAnswered() async {
    // cat only ends once its input is closed, which happens when a line is accepted.
    let result = await runTool(URL(fileURLWithPath: "/bin/cat"), [], input: "one\ntwo\n", answered: { $0 == "two" })
    #expect(result.status == 0)
    #expect(result.output == "one\ntwo")
}

@Test func homeShowsTheSessionLimit() {
    let answer = LimitsAnswer(limits: [Limit(name: "Session", used: 12, resets: ""), Limit(name: "Week", used: 64, resets: "")])
    #expect(answer.main?.name == "Session")
    let weekly = LimitsAnswer(limits: [Limit(name: "Week", used: 12, resets: ""), Limit(name: "Week · Mini", used: 64, resets: "")])
    #expect(weekly.main?.name == "Week · Mini")
    #expect(LimitsAnswer().main == nil)
}
