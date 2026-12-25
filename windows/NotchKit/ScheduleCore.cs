using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace NotchKit;

// Pure logic, free of WPF and Win32, so the tests in ../Tests run it on any OS.

/// One line of the timetable. Start and End are minutes after midnight; End can be 24:00.
public sealed record SchoolClass(int Line, DayOfWeek[] Days, int Start, int End, string Name, string? Room)
{
    public string Times => $"{ScheduleCore.Clock(Start)}-{ScheduleCore.Clock(End)}";
}

/// A class on one day, as real moments, so minutes left are right even when the clocks change.
public sealed record Session(SchoolClass Class, DateTimeOffset Start, DateTimeOffset End);

public static class ScheduleCore
{
    static readonly string[] days =
    [
        "domingo", "lunes", "martes", "miercoles", "jueves", "viernes", "sabado",
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
    ];
    static readonly HashSet<string> fillers = ["y", "e", "and", "los", "el", "de", "on", "every", "at", "from"];
    static readonly HashSet<string> through = ["a", "al", "hasta", "to", "through", "thru", "-", "–", "—"];

    const string Time = "[0-9]{1,2}(?:[:.][0-9]{2})?";
    static readonly Regex times = new($@"^(?<from>{Time})\s*h?\s*(?:[-–—]|(?:a|to|hasta)\s)\s*(?<to>{Time})\s*h?(?=[\s,;]|$)", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    /// Reads the timetable, one class per line. Lines that can't be read come back with their number and why.
    public static (List<SchoolClass> Classes, List<(int Line, string Why)> Problems) Parse(string text)
    {
        var classes = new List<SchoolClass>();
        var problems = new List<(int, string)>();
        var lines = text.ReplaceLineEndings("\n").Split('\n');
        for (var i = 0; i < lines.Length; i++)
        {
            if (string.IsNullOrWhiteSpace(lines[i])) continue;
            try { classes.Add(ParseLine(lines[i].Trim(), i + 1)); }
            catch (FormatException e) { problems.Add((i + 1, e.Message)); }
        }
        return (classes, problems);
    }

    static SchoolClass ParseLine(string line, int number)
    {
        var digit = line.IndexOfAny([.. "0123456789"]);
        var on = Days(digit < 0 ? line : line[..digit]);
        var match = digit < 0 ? Match.Empty : times.Match(line[digit..]);
        if (!match.Success) throw new FormatException("write the times after the days, like 7:00-8:30.");
        var rest = line[(digit + match.Length)..].TrimStart(' ', '\t', ',', ';');
        if (Regex.IsMatch(rest, @"^[ap]\.?m\b", RegexOptions.IgnoreCase)) throw new FormatException("use 24-hour times, like 13:00-14:00.");
        int start = Minutes(match.Groups["from"].Value), end = Minutes(match.Groups["to"].Value);
        if (end == 0) end = 24 * 60;
        if (end <= start) throw new FormatException("the class ends before it starts. Use 24-hour times, like 13:00-14:00.");
        var at = rest.IndexOf('@');
        var name = (at < 0 ? rest : rest[..at]).Trim();
        var room = at < 0 ? "" : rest[(at + 1)..].Trim();
        if (name.Length == 0) throw new FormatException("the name of the class is missing.");
        return new SchoolClass(number, on, start, end, name, room.Length > 0 ? room : null);
    }

    static DayOfWeek[] Days(string text)
    {
        var found = new SortedSet<DayOfWeek>();
        int? last = null;
        var range = false;
        foreach (Match token in Regex.Matches(text, @"[-–—]|[^\s,;:./&+–—-]+"))
        {
            var word = Plain(token.Value);
            if (fillers.Contains(word)) continue;
            if (last != null && through.Contains(word)) { range = true; continue; }
            var day = word.Length < 3 ? -1 : Array.FindIndex(days, d => d.StartsWith(word, StringComparison.Ordinal) || word == d + "s");
            if (day < 0) throw new FormatException($"\"{token.Value}\" isn't a day. Start with the days, like \"lun mié\" or \"mon wed\".");
            day %= 7;
            // "viernes a lunes" goes over the weekend.
            for (var d = range ? last!.Value : day; d != day; d = (d + 1) % 7) found.Add((DayOfWeek)d);
            found.Add((DayOfWeek)day);
            last = day;
            range = false;
        }
        return found.Count > 0 ? [.. found] : throw new FormatException("start with the days, like \"lun mié\" or \"mon wed\".");
    }

    /// Without surrogates: Normalize throws on half an emoji.
    internal static string Plain(string word) =>
        string.Concat(string.Concat(word.Where(c => !char.IsSurrogate(c))).Normalize(NormalizationForm.FormD).Where(c => char.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark)).ToLowerInvariant();

    static int Minutes(string time)
    {
        var parts = time.Split(':', '.');
        int hour = int.Parse(parts[0], CultureInfo.InvariantCulture), minute = parts.Length > 1 ? int.Parse(parts[1], CultureInfo.InvariantCulture) : 0;
        var total = hour * 60 + minute;
        return minute < 60 && total <= 24 * 60 ? total : throw new FormatException($"\"{time}\" isn't a time.");
    }

    public static string Clock(int minutes) => $"{minutes / 60 % 24}:{minutes % 60:00}";

    /// "Lines 1 and 3 overlap on Monday and Friday."
    public static List<string> Overlaps(List<SchoolClass> classes)
    {
        var found = new List<string>();
        for (var i = 0; i < classes.Count; i++)
            for (var j = i + 1; j < classes.Count; j++)
            {
                SchoolClass a = classes[i], b = classes[j];
                var shared = a.Days.Intersect(b.Days).ToList();
                if (shared.Count > 0 && a.Start < b.End && b.Start < a.End)
                    found.Add($"Lines {a.Line} and {b.Line} overlap on {string.Join(", ", shared)}.");
            }
        return found;
    }

    static DateTimeOffset Moment(DateOnly day, int minutes, TimeZoneInfo zone)
    {
        var local = day.ToDateTime(TimeOnly.MinValue).AddMinutes(minutes);
        // An hour that happens twice means the first one. In an hour that is skipped, GetUtcOffset gives the offset before the change.
        return new DateTimeOffset(local, zone.IsAmbiguousTime(local) ? zone.GetAmbiguousTimeOffsets(local).Max() : zone.GetUtcOffset(local));
    }

    static DateOnly Today(DateTimeOffset now, TimeZoneInfo zone) => DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(now, zone).DateTime);

    static List<Session> On(List<SchoolClass> classes, DateOnly day, TimeZoneInfo zone) =>
        classes.Where(c => c.Days.Contains(day.DayOfWeek)).OrderBy(c => c.Start).ThenBy(c => c.End)
            .Select(c => new Session(c, Moment(day, c.Start, zone), Moment(day, c.End, zone))).ToList();

    /// Today's classes until the last one ends, then those of the next day that has any. Null without classes.
    public static (DateOnly Day, List<Session> Sessions)? Page(List<SchoolClass> classes, DateTimeOffset now, TimeZoneInfo zone)
    {
        var today = Today(now, zone);
        for (var ahead = 0; ahead <= 7; ahead++)
        {
            var sessions = On(classes, today.AddDays(ahead), zone);
            if (sessions.Any(s => s.End > now)) return (today.AddDays(ahead), sessions);
        }
        return null;
    }

    /// Today's and tomorrow's: a class just after midnight is announced the day before.
    static IEnumerable<Session> Near(List<SchoolClass> classes, DateTimeOffset now, TimeZoneInfo zone)
    {
        var today = Today(now, zone);
        return On(classes, today, zone).Concat(On(classes, today.AddDays(1), zone));
    }

    /// The class that starts within ten minutes, for the closed notch.
    public static Session? Soon(List<SchoolClass> classes, DateTimeOffset now, TimeZoneInfo zone) =>
        Near(classes, now, zone).FirstOrDefault(s => s.Start > now && s.Start - now <= TimeSpan.FromMinutes(10));

    /// The class to open the notch for: five minutes before, or up to two minutes later than that.
    public static Session? Announce(List<SchoolClass> classes, DateTimeOffset now, TimeZoneInfo zone) =>
        Near(classes, now, zone).LastOrDefault(s => now - s.Start.AddMinutes(-5) is var late && late >= TimeSpan.Zero && late <= TimeSpan.FromMinutes(2));

    /// Whether today's homework reminder is still to come and its time (minutes after midnight, negative for off) has been reached.
    public static bool ReminderDue(DateTime now, int time, DateOnly? handled) =>
        time >= 0 && handled != DateOnly.FromDateTime(now) && now.TimeOfDay >= TimeSpan.FromMinutes(time);

    /// "1 due today, 2 due tomorrow, 1 overdue", or null when nothing presses.
    public static string? Summary(IEnumerable<StudyTask> tasks, DateOnly today)
    {
        var due = tasks.Where(t => t.Done == null && t.Due != null).Select(t => t.Due!.Value.DayNumber - today.DayNumber).ToList();
        var parts = new[] { (due.Count(d => d == 0), "due today"), (due.Count(d => d == 1), "due tomorrow"), (due.Count(d => d < 0), "overdue") }
            .Where(p => p.Item1 > 0).Select(p => $"{p.Item1} {p.Item2}").ToList();
        return parts.Count > 0 ? string.Join(", ", parts) : null;
    }

    /// Reads the timetable as it was typed. A damaged file is moved aside, never written over; CanSave is false
    /// when the file is there but could be neither read nor moved.
    public static (string Text, bool CanSave, string? Error) Load(string path)
    {
        try
        {
            try
            {
                var text = File.ReadAllText(path, new UTF8Encoding(false, true));
                // A power cut can leave a file full of zeros.
                if (!text.Contains('\0')) return (text, true, null);
            }
            catch (DecoderFallbackException) { }
            var aside = Formats.FreePath(Path.GetDirectoryName(path)!, Path.GetFileNameWithoutExtension(path) + " damaged", "txt");
            File.Move(path, aside);
            return ("", true, $"Your saved timetable couldn't be read. The file was kept as \"{Path.GetFileName(aside)}\".");
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException)
        {
            return ("", true, null);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return ("", false, "Your saved timetable couldn't be opened, so changes aren't being saved. Restart NotchKit to try again.");
        }
    }

    public static void Save(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, text);
        File.Move(temporary, path, true);
    }
}
