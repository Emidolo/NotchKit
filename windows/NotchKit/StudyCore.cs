using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace NotchKit;

// Pure logic, free of WPF and Win32, so the tests in ../Tests run it on any OS.

public enum StudyPhase { Focus, Break, LongBreak }
public enum StudyStatus { Ready, Running, Paused }

/// The focus timer. It holds the moment a phase ends rather than a count of ticks, so sleep and lag don't matter.
public sealed class StudyTimer
{
    public static readonly (int Focus, int Break)[] Presets = [(25, 5), (50, 10), (15, 3)];

    public int FocusMinutes { get; set; } = 25;
    public int BreakMinutes { get; set; } = 5;
    public StudyPhase Phase { get; set; }
    public StudyStatus Status { get; set; }
    /// When the running phase ends.
    public DateTimeOffset End { get; set; }
    /// What a paused phase has left.
    public TimeSpan Left { get; set; }
    /// Focus phases run to the end since the last Stop.
    public int Completed { get; set; }
    /// Focus time up to here is already in Focused.
    public DateTimeOffset CountedTo { get; set; }
    /// Time focused on Day, without what the running phase has added since CountedTo.
    public TimeSpan Focused { get; set; }
    public DateOnly Day { get; set; }

    public TimeSpan Length => TimeSpan.FromMinutes(Phase switch
    {
        StudyPhase.Focus => FocusMinutes, StudyPhase.Break => BreakMinutes, _ => 3 * BreakMinutes,
    });

    public TimeSpan Remaining(DateTimeOffset now) => Status switch
    {
        StudyStatus.Ready => Length,
        StudyStatus.Paused => Left,
        _ => End > now ? End - now : TimeSpan.Zero,
    };

    /// Time focused since local midnight. `now` carries the local offset.
    public TimeSpan FocusedToday(DateTimeOffset now)
    {
        var total = Day == DateOnly.FromDateTime(now.DateTime) ? Focused : TimeSpan.Zero;
        if (Phase != StudyPhase.Focus || Status != StudyStatus.Running) return total;
        var midnight = new DateTimeOffset(now.Date, now.Offset);
        var from = CountedTo > midnight ? CountedTo : midnight;
        var to = End < now ? End : now;
        return to > from ? total + (to - from) : total;
    }

    void Count(DateTimeOffset now)
    {
        Focused = FocusedToday(now);
        Day = DateOnly.FromDateTime(now.DateTime);
        CountedTo = now;
    }

    /// Ends the phase if its time is up. True exactly once per phase, however late it is noticed; the next one waits for Start.
    public bool Tick(DateTimeOffset now)
    {
        if (Status != StudyStatus.Running || now < End) return false;
        Count(now);
        if (Phase == StudyPhase.Focus) Phase = ++Completed % 4 == 0 ? StudyPhase.LongBreak : StudyPhase.Break;
        else Phase = StudyPhase.Focus;
        Status = StudyStatus.Ready;
        return true;
    }

    /// Starts the waiting phase or resumes the paused one.
    public void Start(DateTimeOffset now)
    {
        if (Status == StudyStatus.Running) return;
        End = now + Remaining(now);
        CountedTo = now;
        Status = StudyStatus.Running;
    }

    public void Pause(DateTimeOffset now)
    {
        if (Status != StudyStatus.Running) return;
        Count(now);
        Left = Remaining(now);
        Status = StudyStatus.Paused;
    }

    /// On to the next phase. A skipped focus keeps its minutes but doesn't count towards the longer break.
    public void Skip(DateTimeOffset now)
    {
        Count(now);
        Phase = Phase == StudyPhase.Focus ? StudyPhase.Break : StudyPhase.Focus;
        Status = StudyStatus.Ready;
    }

    /// Back to the first focus.
    public void Stop(DateTimeOffset now)
    {
        Count(now);
        Phase = StudyPhase.Focus;
        Status = StudyStatus.Ready;
        Completed = 0;
    }
}

public sealed class StudyTask
{
    public string Title { get; set; } = "";
    public DateOnly? Due { get; set; }
    /// The day it was ticked off.
    public DateOnly? Done { get; set; }
}

public sealed class StudyData
{
    public StudyTimer Timer { get; set; } = new();
    public List<StudyTask> Tasks { get; set; } = [];
}

public static class StudyCore
{
    static readonly Dictionary<string, DayOfWeek> weekdays = new()
    {
        ["domingo"] = DayOfWeek.Sunday, ["lunes"] = DayOfWeek.Monday, ["martes"] = DayOfWeek.Tuesday, ["miercoles"] = DayOfWeek.Wednesday,
        ["jueves"] = DayOfWeek.Thursday, ["viernes"] = DayOfWeek.Friday, ["sabado"] = DayOfWeek.Saturday,
        ["sunday"] = DayOfWeek.Sunday, ["monday"] = DayOfWeek.Monday, ["tuesday"] = DayOfWeek.Tuesday, ["wednesday"] = DayOfWeek.Wednesday,
        ["thursday"] = DayOfWeek.Thursday, ["friday"] = DayOfWeek.Friday, ["saturday"] = DayOfWeek.Saturday,
    };
    static readonly string[] months =
    [
        "enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
    ];

    const string Weekday = "(?:domingo|lunes|martes|mi[eé]rcoles|jueves|viernes|s[aá]bado|(?:sun|mon|tues|wednes|thurs|fri|satur)day)";
    static readonly string month = "(?:" + string.Join("|", months) + ")";

    /// title, separator, words that belong to the date ("para el", "due on"), date, end of text.
    static readonly Regex dated = new(
        @"^(?<title>.*?)(?:^|[\s,;:(–—-]*[\s,;:(])" +
        @"(?:(?:para|antes|vence|hasta|del?|el|este|pr[oó]ximo|d[ií]a|due|by|before|until|for|on|the|this|next):?\s+)*" +
        "(?:" +
        "(?<today>hoy|today)" +
        @"|(?<after>pasado\s+ma[nñ]ana|(?:the\s+)?day\s+after\s+tomorrow)" +
        // "por la mañana" and "esta mañana" are about the morning.
        @"|(?<!\b(?:la|esta)\s+)(?<tomorrow>ma[nñ]ana|tomorrow)" +
        // "cada lunes" and "los lunes" repeat; there is no one day to pick.
        $@"|(?<!\b(?:los|cada|every|each)\s+)(?<weekday>{Weekday})(?:\s+que\s+viene|\s+pr[oó]ximo)?" +
        $@"|(?:{Weekday},?\s+)?(?:" +
            @"(?<day>[0-9]{1,2})/(?<number>[0-9]{1,2})(?:/(?<year>[0-9]{4}|[0-9]{2}))?" +
            $@"|(?<day>[0-9]{{1,2}})(?:º|ro|st|nd|rd|th)?\s+(?:de\s+|of\s+)?(?<month>{month})(?:,?\s+(?:del?\s+)?(?<year>[0-9]{{4}}))?" +
            $@"|(?<month>{month})\s+(?<day>[0-9]{{1,2}})(?:st|nd|rd|th)?(?:,?\s+(?<year>[0-9]{{4}}))?" +
        ")" +
        @")\)?[\s.,;!]*$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Singleline);

    /// Splits "Ensayo para el lunes" into its title and due date. Text without a real date at its end stays whole.
    public static (string Title, DateOnly? Due) ParseTask(string text, DateOnly today)
    {
        text = text.Trim();
        var match = dated.Match(text);
        // Only a date and nothing to do: keep the words.
        if (!match.Success || match.Groups["title"].Value.Trim().Length == 0) return (text, null);
        return DateOf(match, today) is DateOnly due ? (match.Groups["title"].Value.Trim(), due) : (text, null);
    }

    static DateOnly? DateOf(Match match, DateOnly today)
    {
        bool Has(string group) => match.Groups[group].Success;
        if (Has("today")) return today;
        if (Has("tomorrow")) return today.AddDays(1);
        if (Has("after")) return today.AddDays(2);
        if (Has("weekday"))
        {
            var name = match.Groups["weekday"].Value.ToLowerInvariant().Replace('é', 'e').Replace('á', 'a');
            // Case-insensitive matching also lets through letters like the Turkish İ.
            if (!weekdays.TryGetValue(name, out var target)) return null;
            var ahead = ((int)target - (int)today.DayOfWeek + 7) % 7;
            return today.AddDays(ahead == 0 ? 7 : ahead);
        }
        var day = int.Parse(match.Groups["day"].Value, CultureInfo.InvariantCulture);
        var month = Has("number") ? int.Parse(match.Groups["number"].Value, CultureInfo.InvariantCulture)
            : Array.IndexOf(months, match.Groups["month"].Value.ToLowerInvariant()) % 12 + 1;
        if (Has("year"))
        {
            var year = int.Parse(match.Groups["year"].Value, CultureInfo.InvariantCulture);
            return Date(year < 100 ? 2000 + year : year, month, day);
        }
        return Date(today.Year, month, day) is DateOnly date && date >= today ? date : Date(today.Year + 1, month, day);
    }

    static DateOnly? Date(int year, int month, int day) =>
        year >= 1 && month is >= 1 and <= 12 && day >= 1 && day <= DateTime.DaysInMonth(year, month) ? new DateOnly(year, month, day) : null;

    /// Open before done, then by due date with undated ones last, then in the order they were added.
    public static List<StudyTask> Sorted(IEnumerable<StudyTask> tasks) =>
        tasks.OrderBy(t => t.Done != null).ThenBy(t => t.Due ?? DateOnly.MaxValue).ToList();

    public static bool IsOverdue(StudyTask task, DateOnly today) => task.Done == null && task.Due < today;

    /// Drops what was done before today. True if anything went.
    public static bool RemoveOldDone(List<StudyTask> tasks, DateOnly today) => tasks.RemoveAll(t => t.Done < today) > 0;

    public static string DueLabel(DateOnly due, DateOnly today) => (due.DayNumber - today.DayNumber) switch
    {
        -1 => "Yesterday",
        0 => "Today",
        1 => "Tomorrow",
        > 1 and < 7 => due.ToString("dddd", CultureInfo.InvariantCulture),
        _ => due.ToString(due.Year == today.Year ? "ddd d MMM" : "d MMM yyyy", CultureInfo.InvariantCulture),
    };

    /// Minutes are rounded up, so a phase that has just started shows its full length and 0 means over.
    public static int MinutesLeft(TimeSpan left) => (int)Math.Ceiling(left.TotalMinutes);

    public static string Clock(TimeSpan left)
    {
        var seconds = (int)Math.Ceiling(left.TotalSeconds);
        return $"{seconds / 60}:{seconds % 60:00}";
    }

    public static string NotePath(string folder, DateTime now) =>
        Path.Combine(folder, now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + ".md");

    /// Adds "- 14:05 text" to the end of the day's file. Throws when it can't be written.
    public static void AppendNote(string folder, string text, DateTime now)
    {
        var line = "- " + now.ToString("HH:mm", CultureInfo.InvariantCulture) + " " + Regex.Replace(text.Trim(), @"\s*[\r\n]+\s*", " ") + "\n";
        Directory.CreateDirectory(folder);
        using var file = new FileStream(NotePath(folder, now), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.Read);
        if (file.Length > 0)
        {
            // Edited by hand, the last line may not have ended.
            file.Seek(-1, SeekOrigin.End);
            if (file.ReadByte() != '\n') line = "\n" + line;
        }
        file.Write(System.Text.Encoding.UTF8.GetBytes(line));
    }

    /// Reads the saved tasks and timer. A damaged file is moved aside, never written over; CanSave is false
    /// when the file is there but could be neither read nor moved.
    public static (StudyData Data, bool CanSave, string? Error) Load(string path)
    {
        try
        {
            try
            {
                var data = JsonSerializer.Deserialize<StudyData>(File.ReadAllText(path));
                if (data is { Timer: not null, Tasks: not null } && data.Tasks.All(t => t is { Title: not null })) return (data, true, null);
            }
            catch (JsonException) { }
            var aside = Formats.FreePath(Path.GetDirectoryName(path)!, Path.GetFileNameWithoutExtension(path) + " damaged", "json");
            File.Move(path, aside);
            return (new StudyData(), true, $"Your saved homework couldn't be read. The file was kept as \"{Path.GetFileName(aside)}\".");
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException)
        {
            return (new StudyData(), true, null);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return (new StudyData(), false, "Your saved homework couldn't be opened, so changes aren't being saved. Restart NotchKit to try again.");
        }
    }

    public static void Save(string path, StudyData data)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, JsonSerializer.Serialize(data));
        File.Move(temporary, path, true);
    }
}
