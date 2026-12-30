using System.Text;
using NotchKit;

static class ScheduleTests
{
    // Clocks go forward on 8 March 2026 at 2:00 and back on 1 November at 2:00.
    static readonly TimeZoneInfo zone = TimeZoneInfo.FindSystemTimeZoneById("America/New_York");
    static DateTimeOffset At(string local, int offset = -5) => new(DateTime.Parse(local, System.Globalization.CultureInfo.InvariantCulture), TimeSpan.FromHours(offset));
    static List<SchoolClass> Classes(string text) => ScheduleCore.Parse(text).Classes;

    public static void Run(Action<bool, string> check)
    {
        Lines(check);
        Moments(check);
        Reminders(check);
        Files(check);
    }

    static void Lines(Action<bool, string> check)
    {
        void Good(string line, string expected)
        {
            var (classes, problems) = ScheduleCore.Parse(line);
            var got = classes.Count == 1 ? $"{string.Concat(classes[0].Days.Select(d => (int)d))} {classes[0].Times} {classes[0].Name}|{classes[0].Room}" : string.Join(";", problems);
            check(got == expected, $"class \"{line}\", got {got}");
        }
        Good("lun mié vie 7:00-8:30 Cálculo A-204", "135 7:00-8:30 Cálculo A-204|");
        Good("lun mié vie 7:00-8:30 Cálculo @ A-204", "135 7:00-8:30 Cálculo|A-204");
        Good("mar jue 9-10:30 Física @Lab 3", "24 9:00-10:30 Física|Lab 3");
        Good("mon wed 13:00-14:00 History", "13 13:00-14:00 History|");
        Good("lunes a viernes 7:00-7:50 Tutoría", "12345 7:00-7:50 Tutoría|");
        Good("LUNES, MIERCOLES Y SÁBADO 07.00 – 08.30, Álgebra 2 @", "136 7:00-8:30 Álgebra 2|");
        Good("mie\u0301 7-8 X", "3 7:00-8:00 X|");
        Good("Mon-Fri 9:00 to 10:00 Maths", "12345 9:00-10:00 Maths|");
        Good("de lunes a jueves de 7:00 a 8:30 Arte", "1234 7:00-8:30 Arte|");
        Good("vie a lun 7-8 X", "0156 7:00-8:00 X|");
        Good("tues/thurs 9-10 history", "24 9:00-10:00 history|");
        Good("los sábados y sundays 9h-10h 3D @ b @ c", "06 9:00-10:00 3D|b @ c");
        Good("dom 22:00-24:00 Astro", "0 22:00-0:00 Astro|");
        Good("dom 22:00-0:00 Astro", "0 22:00-0:00 Astro|");
        Good("\u00a0lun\t7:00-8:00\tX ", "1 7:00-8:00 X|");

        foreach (var (line, why) in new[]
        {
            ("Física 9-10", "\"Física\" isn't a day"), ("lun foo 9-10 X", "\"foo\" isn't a day"), ("9-10 X", "start with the days"), ("ma 9-10 X", "\"ma\" isn't a day"),
            ("lun Física", "\"Física\" isn't a day"), ("lun", "write the times"), ("lun 9 Física", "write the times"), ("lun 9:5-10 X", "write the times"),
            ("lun 25:00-26:00 X", "\"25:00\" isn't a time"), ("lun 9:60-10 X", "\"9:60\" isn't a time"), ("lun 12:00-1:30 X", "ends before"), ("lun 9-9 X", "ends before"),
            ("mon 1:00-2:00 pm X", "24-hour"), ("mon 1pm-2pm X", "write the times"), ("lun 9-10", "name of the class"), ("lun 9-10 @ A", "name of the class"), ("lun 99999999999-3 X", "write the times"), ("lun ٩-١٠ X", "isn't a day"),
        })
        {
            var (classes, problems) = ScheduleCore.Parse("mon 7-8 ok\r\n\r\n" + line);
            check(classes.Count == 1 && problems.Count == 1 && problems[0].Line == 3 && problems[0].Why.Contains(why), $"problem in \"{line}\", got {string.Join(";", problems)}");
        }

        check(ScheduleCore.Overlaps(Classes("lun mie 7-9 a\n\nmon to wed 8-10 b\nlun 9-10 c\nmar 7-8 d")).SequenceEqual(
            ["Lines 1 and 3 overlap on Monday, Wednesday.", "Lines 3 and 4 overlap on Monday."]), "overlaps, and classes back to back");
    }

    static void Moments(Action<bool, string> check)
    {
        var classes = Classes("lun mie vie 9:00-10:00 Fisica\nlun 7:00-8:00 Calculo\nlun 10-11 Arte");
        string Page(string now)
        {
            var page = ScheduleCore.Page(classes, At(now), zone)!.Value;
            return $"{page.Day.DayOfWeek} {page.Day.Day} {string.Join(",", page.Sessions.Select(s => s.Class.Name))}";
        }
        // 5 January 2026 is a Monday.
        check(Page("2026-01-05 00:00") == "Monday 5 Calculo,Fisica,Arte" && Page("2026-01-05 10:59") == "Monday 5 Calculo,Fisica,Arte", "today until the last class ends");
        check(Page("2026-01-05 11:00") == "Wednesday 7 Fisica" && Page("2026-01-09 10:00") == "Monday 12 Calculo,Fisica,Arte", "next school day, over a weekend too");
        classes = Classes("lun 7-8 a");
        check(Page("2026-01-05 09:00") == "Monday 12 a" && ScheduleCore.Page([], At("2026-01-05 09:00"), zone) == null, "one class a week, and none");

        classes = Classes("lun 9:00-10:00 a\nlun 9:01-10 b\nmar 0:00-1:00 night");
        string? Soon(string now) => ScheduleCore.Soon(classes, At(now), zone)?.Class.Name;
        check(Soon("2026-01-05 08:49:59") == null && Soon("2026-01-05 08:50") == "a" && Soon("2026-01-05 08:59:59") == "a" && Soon("2026-01-05 09:00") == "b" && Soon("2026-01-05 09:01") == null, "ten minutes before until the start");
        check(Soon("2026-01-05 23:52") == "night", "a class just after midnight");
        string? Announce(string now) => ScheduleCore.Announce(classes, At(now), zone)?.Class.Name;
        check(Announce("2026-01-05 08:54:59") == null && Announce("2026-01-05 08:55") == "a" && Announce("2026-01-05 08:56") == "b" && Announce("2026-01-05 08:58") == "b"
              && Announce("2026-01-05 08:58:01") == null && Announce("2026-01-05 23:55") == "night", "five minutes before, at most two late");

        // Clocks change.
        classes = Classes("dom 1:30-3:30 a\ndom 9-10 b");
        var spring = ScheduleCore.Page(classes, At("2026-03-08 00:00"), zone)!.Value.Sessions;
        check(spring[0].End - spring[0].Start == TimeSpan.FromHours(1) && spring[1].Start == At("2026-03-08 09:00", -4), "spring forward");
        check(ScheduleCore.Announce(classes, At("2026-03-08 08:55", -4), zone)?.Class.Name == "b" && ScheduleCore.Announce(classes, At("2026-03-08 08:55"), zone) == null, "announced by the new clock");
        var autumn = ScheduleCore.Page(classes, At("2026-11-01 00:00", -4), zone)!.Value.Sessions;
        check(autumn[0].Start == At("2026-11-01 01:30", -4) && autumn[0].End - autumn[0].Start == TimeSpan.FromHours(3), "fall back");
        check(ScheduleCore.Page(Classes("dom 2:15-2:45 gap"), At("2026-03-08 00:00"), zone)!.Value.Sessions[0].Start == At("2026-03-08 02:15"), "a class in the skipped hour");
    }

    static void Reminders(Action<bool, string> check)
    {
        check(ScheduleCore.Parse("lun \ud83d 7-8 X").Problems.Count == 1 && ScheduleCore.Plain("Mi\ud83dé") == "mie", "half an emoji is only a line that can't be read");

        var day = new DateOnly(2026, 1, 5);
        bool Due(string now, int time = 18 * 60, int? handled = null) => ScheduleCore.ReminderDue(DateTime.Parse(now), time, handled is int d ? day.AddDays(d) : null);
        check(!Due("2026-01-05 17:59:59") && Due("2026-01-05 18:00") && Due("2026-01-05 23:59", handled: -1), "reminder from its time on, late if asleep");
        check(!Due("2026-01-05 18:01", handled: 0) && Due("2026-01-06 18:00", handled: 0) && !Due("2026-01-06 00:10", handled: -1), "once a day, and not after midnight");
        check(!Due("2026-01-05 18:00", -1), "reminder off");

        StudyTask Task(int? due, bool done = false) => new() { Title = "x", Due = due is int d ? day.AddDays(d) : null, Done = done ? day : null };
        check(ScheduleCore.Summary([Task(1), Task(1), Task(-3), Task(2), Task(null), Task(0, true)], day) == "2 due tomorrow, 1 overdue", "reminder summary");
        check(ScheduleCore.Summary([Task(0)], day) == "1 due today" && ScheduleCore.Summary([Task(2), Task(null), Task(-1, true)], day) == null, "nothing pressing, no reminder");
    }

    static void Files(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var path = Path.Combine(folder, "new", "schedule.txt");
            check(ScheduleCore.Load(path) == ("", true, null), "no timetable yet");
            const string typed = "lun 7-8 Cálculo\r\n\r\nwrong line\r\n";
            ScheduleCore.Save(path, typed);
            ScheduleCore.Save(path, typed);
            check(ScheduleCore.Load(path) == (typed, true, null), "the timetable comes back as typed, wrong lines too");
            foreach (var bytes in new[] { new byte[64], Encoding.Latin1.GetBytes("mié 7-8 X") })
            {
                File.WriteAllBytes(path, bytes);
                check(ScheduleCore.Load(path) is { Text: "", CanSave: true, Error: not null } && !File.Exists(path), "a damaged timetable is moved aside");
            }
            check(Directory.GetFiles(Path.GetDirectoryName(path)!, "schedule damaged*.txt").Length == 2, "every damaged timetable is kept");
            ScheduleCore.Save(path, typed);
            if (OperatingSystem.IsWindows())
                using (new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None))
                    check(ScheduleCore.Load(path) is { CanSave: false, Error: not null }, "a locked timetable turns saving off");
        }
        finally { Directory.Delete(folder, true); }
    }
}
