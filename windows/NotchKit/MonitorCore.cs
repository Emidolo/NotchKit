using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Text.Json;
using System.Threading.Tasks;

namespace NotchKit;

// Free of WPF and Win32, so the tests in ../Tests run it on any OS.

/// What Vigía's /api/summary says. Times are Unix milliseconds. `Unknown` is how many it hasn't been able to check
/// lately; those are neither up nor down, and an older Vigía doesn't say.
public record MonitorSummary(int Total, int Up, List<DownMonitor> Down, int? Unknown = null);
public record DownMonitor(long Id, string Name, string Message = "", long? Since = null);

/// One entry of Vigía's /api/monitors; only the fields the widget shows.
public record MonitorRow(long Id, string Name, bool Enabled, string Status, string Message = "", double? LastMs = null, bool? Stale = null);

public static class MonitorCore
{
    public const string DefaultUrl = "http://127.0.0.1:4880";

    // Missing and null fields are errors, so another server's JSON isn't taken for "nothing is down".
    static readonly JsonSerializerOptions strict = new(JsonSerializerDefaults.Web)
    {
        RespectRequiredConstructorParameters = true, RespectNullableAnnotations = true,
    };
    record MonitorList(List<MonitorRow> Monitors);

    /// Null when the text isn't an answer from Vigía.
    public static MonitorSummary? ParseSummary(string? json) =>
        Parse<MonitorSummary>(json) is { } s && !s.Down.Contains(null!) ? s : null;

    public static List<MonitorRow>? ParseMonitors(string? json) =>
        Parse<MonitorList>(json) is { } l && !l.Monitors.Contains(null!) ? l.Monitors : null;

    static T? Parse<T>(string? json) where T : class
    {
        try { return json == null ? null : JsonSerializer.Deserialize<T>(json, strict); }
        catch (Exception e) when (e is JsonException or InvalidOperationException) { return null; }
    }

    /// The address without its trailing slash, or null when it isn't an http(s) one.
    public static string? NormalizeUrl(string text) =>
        Uri.TryCreate(text.Trim(), UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https" && uri.Host != ""
            ? uri.GetLeftPart(UriPartial.Path).TrimEnd('/') : null;

    /// What is down now and wasn't before. Nothing on the first look, when there is no before.
    public static List<DownMonitor> NewlyDown(IReadOnlySet<long>? before, IEnumerable<DownMonitor> now) =>
        before == null ? [] : now.Where(d => !before.Contains(d.Id)).ToList();

    /// Someone without Vigía is asked about it rarely; the first tries are quick because both may be starting at login.
    public static TimeSpan PollDelay(bool available, int failures) =>
        available || failures < 3 ? TimeSpan.FromSeconds(30) : TimeSpan.FromMinutes(5);

    public static string Duration(long milliseconds)
    {
        var minutes = milliseconds / 60_000;
        if (minutes < 1) return "under a minute";
        if (minutes < 60) return $"{minutes} min";
        long hours = minutes / 60, days = hours / 24;
        if (days > 0) return days == 1 ? "1 day" : $"{days} days";
        return minutes % 60 == 0 ? $"{hours} h" : $"{hours} h {minutes % 60} min";
    }

    public static string Headline(MonitorSummary s)
    {
        var unknown = Math.Max(0, s.Unknown ?? 0);
        // A monitor that hasn't been checked yet is neither up nor down.
        var waiting = s.Total - s.Up - s.Down.Count - unknown;
        var unsure = unknown > 0 ? $", {unknown} couldn't be checked" : "";
        if (s.Down.Count > 0) return (s.Down.Count == 1 ? "1 is down" : $"{s.Down.Count} are down") + unsure;
        if (waiting > 0) unsure += $", {waiting} not checked yet";
        if (unsure != "") return (unknown > 0 ? "Nothing is known to be down" : "Nothing is down") + unsure;
        return s.Total == 0 ? "Nothing is being watched" : "Everything is up";
    }
}

/// What the polls so far add up to.
public sealed class MonitorState
{
    /// The last good answer, kept while later polls fail.
    public MonitorSummary? Last { get; private set; }
    public int Failures { get; private set; }
    /// Long enough without an answer to be worth a mark on the closed notch.
    public bool Silent => Failures >= 3;
    HashSet<long>? known;

    /// Takes in one poll (null: no valid answer) and returns what went down since the previous answer.
    public List<DownMonitor> Apply(MonitorSummary? answer)
    {
        if (answer == null) { Failures++; return []; }
        var news = MonitorCore.NewlyDown(known, answer.Down);
        known = answer.Down.Select(d => d.Id).ToHashSet();
        Last = answer;
        Failures = 0;
        return news;
    }

    /// The next answer counts as the first look: nobody was watching in between.
    public void Forget() => known = null;
}

public static class MonitorClient
{
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(5), MaxResponseContentBufferSize = 4 << 20 };

    /// `Answered` with no body means a server is there but refused the request.
    public static async Task<(bool Answered, string? Body)> Get(string url)
    {
        try
        {
            using var response = await http.GetAsync(url).ConfigureAwait(false);
            return (true, response.IsSuccessStatusCode ? await response.Content.ReadAsStringAsync().ConfigureAwait(false) : null);
        }
        catch (Exception) { return (false, null); }   // refused, timed out, too large, bad encoding
    }

    /// What the Test button says.
    public static async Task<(bool Found, string Text)> Test(string url)
    {
        var (answered, body) = await Get(url + "/api/summary").ConfigureAwait(false);
        if (!answered) return (false, "Nothing answers at that address.");
        if (MonitorCore.ParseSummary(body) is not { } summary) return (false, "Something answers there, but it isn't Vigía.");
        return (true, $"Found Vigía, watching {summary.Total}. {MonitorCore.Headline(summary)}.");
    }
}
