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
    /// What was typed, when a date was read out of it. ClearDue goes back to it.
    public string? Typed { get; set; }
    /// The day it was ticked off.
    public DateOnly? Done { get; set; }

    public void ClearDue() => (Title, Due, Typed) = (Typed ?? Title, null, null);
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
        // The separator starts where its run does, so a long run is tried once and not from each of its characters.
        @"^(?<title>.*?)(?:^|(?<![\s,;:(–—-])[\s,;:(–—-]*[\s,;:(])" +
        @"(?<lead>(?:(?:para|antes|vence|hasta|del?|el|este|pr[oó]ximo|d[ií]a|due|by|before|until|for|on|the|this|next):?\s+)*)" +
        "(?:" +
        @"(?:(?<today>hoy|today)" +
        @"|(?<after>pasado\s+ma[nñ]ana|d[ií]a\s+despu[eé]s\s+de\s+ma[nñ]ana|(?:the\s+)?day\s+after\s+tomorrow)" +
        $@"|(?<tomorrow>ma[nñ]ana|tomorrow))(?:,?\s+(?<said>{Weekday}))?" +
        $@"|(?<weekday>{Weekday})(?<coming>\s+que\s+viene|\s+pr[oó]ximo)?" +
        $@"|(?:(?<said>{Weekday}),?\s+)?(?:" +
            @"(?<day>[0-9]{1,2})/(?<number>[0-9]{1,2})(?:/(?<year>[0-9]{4}|[0-9]{2}))?" +
            $@"|(?<day>[0-9]{{1,2}})(?:º|ro|st|nd|rd|th)?\s+(?:de\s+|of\s+)?(?<month>{month})(?:,?\s+(?:del?\s+)?(?<year>[0-9]{{4}}))?" +
            $@"|(?<month>{month})\s+(?<day>[0-9]{{1,2}})(?:st|nd|rd|th)?(?:,?\s+(?<year>[0-9]{{4}}))?" +
        ")" +
        @")\)?[\s.,;!]*$",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.Singleline, TimeSpan.FromMilliseconds(500));

    /// Right before a date, these make it another day, several days, or no day at all: "a week from monday", "last friday",
    /// "los lunes", "lunes y martes", "por la mañana", "sobre el lunes", "Santo Domingo". Written without accents.
    static readonly HashSet<string> notBefore =
    [
        "from", "since", "after", "of", "desde", "despues", "partir", "starting", "beginning", "about", "sobre", "acerca",
        "last", "past", "previous", "pasado", "ultimo", "anterior", "other", "otro", "first", "second", "third", "fourth", "primer", "segundo", "tercer",
        "every", "each", "cada", "los", "la", "esta", "un", "una", "no", "not", "y", "e", "o", "u", "a", "al", "and", "or", "to", "through", "thru", "+", "&",
        "day", "days", "dias", "week", "weeks", "semana", "semanas", "weekend", "eve", "vispera",
        "santo", "placido", "black", "good", "cyber", "bloody", "ash", "easter", "palm", "holy", "blue", "ruby",
    ];

    /// "Ejercicio 3/4" is about exercises, not about April.
    static readonly HashSet<string> numbered =
    [
        "ejercicio", "ejercicios", "ej", "problema", "problemas", "pagina", "paginas", "pag", "pags", "capitulo", "capitulos", "cap", "caps", "tema", "temas",
        "leccion", "lecciones", "unidad", "unidades", "seccion", "secciones", "parte", "partes", "pregunta", "preguntas", "inciso", "incisos", "hoja", "hojas",
        "actividad", "actividades", "serie", "numero", "num", "nº", "n°", "#", "fraccion", "fracciones", "compas", "resolver", "simplificar", "sumar", "restar", "calcular",
        "exercise", "exercises", "ex", "problem", "problems", "page", "pages", "p", "pp", "pg", "chapter", "chapters", "ch", "topic", "unit", "units", "lesson", "lessons",
        "section", "sections", "part", "parts", "question", "questions", "q", "number", "sheet", "sheets", "worksheet", "set", "fraction", "fractions", "simplify", "solve", "add",
    ];

    /// "Tarea de mañana" is due then; "El mundo de mañana" isn't due at all.
    static readonly HashSet<string> dayWork =
    [
        "tarea", "tareas", "deberes", "examen", "examenes", "prueba", "quiz", "entrega", "entregas", "proyecto", "trabajo", "ensayo", "reporte", "informe",
        "clase", "clases", "exposicion", "presentacion", "lectura", "practica", "laboratorio", "reunion",
    ];

    static readonly Regex endsInDate = new($@"(?:^|[\s,;:(-])(?:{Weekday}|{month}|[0-9]{{1,2}}/[0-9]{{1,4}})[\s,;:)-]*$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant | RegexOptions.RightToLeft);

    /// Splits "Ensayo para el lunes" into its title and due date. Text without a real date at its end stays whole,
    /// and so does text whose date could mean something else: a missing date is seen, a wrong one is believed.
    public static (string Title, DateOnly? Due) ParseTask(string text, DateOnly today)
    {
        text = text.Trim();
        Match match;
        try { match = dated.Match(Regex.Replace(text, @"\s+", " ")); }
        catch (RegexMatchTimeoutException) { return (text, null); }
        var title = match.Groups["title"].Value;
        // Only a date and nothing to do: keep the words.
        if (!match.Success || title.Length == 0 || Unsure(match, title) || DateOf(match, today) is not DateOnly due) return (text, null);
        // The title as it was typed, with its own spaces.
        int left = title.Count(c => c != ' '), end = 0;
        while (left > 0) if (!char.IsWhiteSpace(text[end++])) left--;
        return (text[..end], due);
    }

    /// Null for text with nothing in it.
    public static StudyTask? NewTask(string text, DateOnly today)
    {
        var (title, due) = ParseTask(text, today);
        return title.Length == 0 ? null : new() { Title = title, Due = due, Typed = due == null ? null : text.Trim() };
    }

    static bool Unsure(Match match, string title)
    {
        bool Has(string group) => match.Groups[group].Success;
        var last = title[(title.LastIndexOf(' ') + 1)..];
        var word = ScheduleCore.Plain(last).Trim('.', ',', ';', ':', '(', ')', '"');
        // "Grupo A lunes" is a name; "de lunes a viernes" isn't.
        if (notBefore.Contains(word) && !(last.Length == 1 && char.IsUpper(last[0]))) return true;
        // Two dates: which one?
        if (endsInDate.IsMatch(title)) return true;

        var lead = ScheduleCore.Plain(match.Groups["lead"].Value).Replace(":", "").Trim();
        if (lead.Contains("dia antes")) return true;
        var bare = lead is "" or "de" or "the";
        if (!Has("day")) return lead == "de" && !dayWork.Contains(word) || Has("today") && lead is "hasta" or "until";
        if (!Has("number") || Has("said") || Has("year")) return false;
        if (numbered.Contains(word) && (bare || lead is "del" or "el")) return true;
        // 3/4 by itself is more often a fraction than the third of April. 15/01 and 5/1 can't be proper fractions.
        string day = match.Groups["day"].Value, number = match.Groups["number"].Value;
        return bare && (day.Length == 1 && number.Length == 1 && day[0] < number[0] || (day, number) is ("24", "7") or ("9", "11"));
    }

    static DayOfWeek? Named(string weekday) =>
        // Case-insensitive matching also lets through letters like the Turkish İ.
        weekdays.TryGetValue(weekday.ToLowerInvariant().Replace('é', 'e').Replace('á', 'a'), out var day) ? day : null;

    static DateOnly? DateOf(Match match, DateOnly today)
    {
        bool Has(string group) => match.Groups[group].Success;
        if (Has("weekday")) return Next(match, today);
        DateOnly? date;
        if (Has("today")) date = today;
        else if (Has("tomorrow")) date = today.AddDays(1);
        else if (Has("after")) date = today.AddDays(2);
        else
        {
            var day = int.Parse(match.Groups["day"].Value, CultureInfo.InvariantCulture);
            var month = Has("number") ? int.Parse(match.Groups["number"].Value, CultureInfo.InvariantCulture)
                : Array.IndexOf(months, match.Groups["month"].Value.ToLowerInvariant()) % 12 + 1;
            if (Has("year"))
            {
                var year = int.Parse(match.Groups["year"].Value, CultureInfo.InvariantCulture);
                date = Date(year < 100 ? 2000 + year : year, month, day);
            }
            else date = Date(today.Year, month, day) is DateOnly soon && soon >= today ? soon : Date(today.Year + 1, month, day);
        }
        // "lunes 15 de enero" when the 15th is a Friday: one of the two is a slip.
        return Has("said") && date?.DayOfWeek != Named(match.Groups["said"].Value) ? null : date;
    }

    static DateOnly? Next(Match match, DateOnly today)
    {
        if (Named(match.Groups["weekday"].Value) is not DayOfWeek target) return null;
        var lead = ScheduleCore.Plain(match.Groups["lead"].Value).Split(' ', ':');
        var ahead = ((int)target - (int)today.DayOfWeek + 7) % 7;
        if (ahead == 0) return lead.Any(w => w is "este" or "this") && !lead.Contains("proximo") && !match.Groups["coming"].Success ? today : today.AddDays(7);
        // On a Thursday, "next friday" is tomorrow to some and in eight days to others.
        if (lead.Contains("next") && ahead < 7 - ((int)today.DayOfWeek + 6) % 7) return null;
        return today.AddDays(ahead);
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

    public static string LongDate(DateOnly date) => date.ToString("dddd d MMMM yyyy", CultureInfo.InvariantCulture);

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
