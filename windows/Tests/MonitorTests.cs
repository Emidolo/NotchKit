using NotchKit;

static class MonitorTests
{
    public static void Run(Action<bool, string> check)
    {
        // Summary
        var s = MonitorCore.ParseSummary("""{"total":3,"up":2,"down":[{"id":13,"name":"NotchKit","message":"Falló Test en main","since":1798176572722}],"new":1}""");
        check(s is { Total: 3, Up: 2, Down.Count: 1 } && s.Down[0] == new DownMonitor(13, "NotchKit", "Falló Test en main", 1798176572722), "summary is read");
        check(MonitorCore.ParseSummary("""{"total":1,"up":0,"down":[{"id":1,"name":"a","message":"","since":null}]}""")?.Down[0].Since == null
              && MonitorCore.ParseSummary("""{"total":1,"up":0,"down":[{"id":1,"name":"a","message":"","since":null}]}""") != null, "since may be null");
        check(MonitorCore.ParseSummary("""{"total":3,"up":2,"down":[],"unknown":1}""")?.Unknown == 1 && s!.Unknown == null
              && MonitorCore.ParseSummary("""{"total":3,"up":2,"down":[],"unknown":null}""") is { Unknown: null }, "unknown is optional");
        foreach (var bad in new[] { null, "", "null", "[]", "3", "{}", "<!doctype html><title>Router</title>", """{"total":3,"up":2""", """{"total":3,"up":3}""",
                     """{"total":3,"up":3,"down":null}""", """{"total":3,"up":3,"down":0}""", """{"total":"x","up":3,"down":[]}""", """{"total":1.5,"up":1,"down":[]}""",
                     """{"total":3,"up":2,"down":[null]}""", """{"total":3,"up":2,"down":[{}]}""", """{"total":3,"up":2,"down":[{"id":1,"name":null}]}""",
                     """{"total":3,"up":2,"down":[{"id":1,"name":"\ud800"}]}""" })
            check(MonitorCore.ParseSummary(bad) == null, $"not a summary: {bad ?? "no body"}");

        // Monitors
        var m = MonitorCore.ParseMonitors("""{"monitors":[{"id":9,"name":"ChessLab","kind":"http","enabled":true,"status":"up","message":"200","lastMs":12,"days":[]},{"id":2,"name":"b","enabled":false,"status":"pending","message":"","lastMs":null}],"incidents":[]}""");
        check(m is { Count: 2 } && m[0] == new MonitorRow(9, "ChessLab", true, "up", "200", 12) && m[1] is { Enabled: false, LastMs: null }, "monitors are read");
        check(MonitorCore.ParseMonitors("""{"monitors":[{"id":9,"name":"a","enabled":true,"status":"up","stale":true},{"id":2,"name":"b","enabled":true,"status":"up","stale":false}]}""")
              is [{ Stale: true }, { Stale: false }] && m![0].Stale == null, "stale is optional");
        foreach (var bad in new[] { null, "<html>", "[]", "{}", """{"monitors":[null]}""", """{"monitors":[{"id":1}]}""" })
            check(MonitorCore.ParseMonitors(bad) == null, $"not a monitor list: {bad ?? "no body"}");

        // Address
        check(MonitorCore.NormalizeUrl(" http://127.0.0.1:4880/ ") == "http://127.0.0.1:4880", "trailing slash and spaces");
        check(MonitorCore.NormalizeUrl("https://casa.example/vigia//") == "https://casa.example/vigia", "a path is kept");
        check(MonitorCore.NormalizeUrl("http://h:1/?a=b#c") == "http://h:1", "query and fragment are dropped");
        foreach (var bad in new[] { "", "vigia", "127.0.0.1:4880", "localhost:4880", "ftp://a", "file:///C:/a", "javascript:alert(1)", "http://", "http://a:99999", @"C:\a" })
            check(MonitorCore.NormalizeUrl(bad) == null, $"not an address: {bad}");

        // Going down
        static MonitorSummary Down(params long[] ids) => new(5, 5 - ids.Length, ids.Select(i => new DownMonitor(i, "m" + i)).ToList());
        static bool Is(List<DownMonitor> found, params long[] ids) => found.Select(d => d.Id).SequenceEqual(ids);
        var state = new MonitorState();
        check(Is(state.Apply(Down(1))), "the first answer is no news");
        check(Is(state.Apply(Down(1))), "still down is no news");
        check(Is(state.Apply(Down(1, 2)), 2), "a second one is");
        check(Is(state.Apply(null)) && state.Failures == 1 && !state.Silent && state.Last!.Down.Count == 2, "a failed poll keeps the last answer");
        state.Apply(null);
        check(!state.Silent, "two failures are not silence");
        state.Apply(null);
        check(state.Silent, "three are");
        check(Is(state.Apply(Down(2, 3)), 3) && !state.Silent && state.Failures == 0, "what changed during the silence is news");
        check(Is(state.Apply(Down())) && Is(state.Apply(Down(2)), 2), "down again after recovering");
        state.Forget();
        check(Is(state.Apply(Down(4))), "after not looking for a while, a fresh start");
        var late = new MonitorState();
        late.Apply(null);
        check(Is(late.Apply(Down(1))), "failures before the first answer don't make it news");

        // Backoff
        check(MonitorCore.PollDelay(false, 2).TotalSeconds == 30 && MonitorCore.PollDelay(false, 3).TotalMinutes == 5, "without Vigía it asks rarely");
        check(MonitorCore.PollDelay(true, 100).TotalSeconds == 30, "with Vigía it keeps asking");

        // Words
        const long minute = 60_000, hour = 60 * minute;
        check(MonitorCore.Duration(-5 * hour) == "under a minute" && MonitorCore.Duration(minute - 1) == "under a minute", "short, or clocks that disagree");
        check(MonitorCore.Duration(minute) == "1 min" && MonitorCore.Duration(hour - 1) == "59 min", "minutes");
        check(MonitorCore.Duration(hour) == "1 h" && MonitorCore.Duration(3 * hour + 20 * minute) == "3 h 20 min", "hours");
        check(MonitorCore.Duration(24 * hour) == "1 day" && MonitorCore.Duration(71 * hour) == "2 days", "days");
        check(MonitorCore.Headline(Down()) == "Everything is up" && MonitorCore.Headline(Down(1)) == "1 is down" && MonitorCore.Headline(Down(1, 2)) == "2 are down", "headline");
        check(MonitorCore.Headline(new(3, 2, [])) == "Nothing is down, 1 not checked yet" && MonitorCore.Headline(new(0, 0, [])) == "Nothing is being watched", "not checked isn't up");
        check(MonitorCore.Headline(new(3, 2, [], 1)) == "Nothing is known to be down, 1 couldn't be checked"
              && MonitorCore.Headline(new(5, 2, [], 2)) == "Nothing is known to be down, 2 couldn't be checked, 1 not checked yet"
              && MonitorCore.Headline(new(3, 3, [], 1)) == "Nothing is known to be down, 1 couldn't be checked"
              && MonitorCore.Headline(new(3, 1, [new(1, "a")], 1)) == "1 is down, 1 couldn't be checked"
              && MonitorCore.Headline(new(3, 3, [], 0)) == "Everything is up", "what couldn't be checked isn't up");
    }
}
