using NotchKit;

static class StudyTests
{
    public static void Run(Action<bool, string> check)
    {
        Dates(check);
        Timer(check);
        Tasks(check);
        Files(check);
    }

    static void Dates(Action<bool, string> check)
    {
        var today = new DateOnly(2026, 12, 24);   // a Thursday
        void Due(string text, string title, string? due)
        {
            var got = StudyCore.ParseTask(text, today);
            check(got == (title, due == null ? null : DateOnly.ParseExact(due, "yyyy-MM-dd")), $"due date in \"{text}\", got {got}");
        }
        Due("Leer hoy", "Leer", "2026-12-24");
        Due("Read TODAY.", "Read", "2026-12-24");
        Due("Leer mañana", "Leer", "2026-12-25");
        Due("Leer manana", "Leer", "2026-12-25");
        Due("Read for tomorrow", "Read", "2026-12-25");
        Due("Leer pasado mañana", "Leer", "2026-12-26");
        Due("Leer para pasado manana", "Leer", "2026-12-26");
        Due("Read the day after tomorrow", "Read", "2026-12-26");
        Due("Tarea de mañana", "Tarea", "2026-12-25");

        Due("Mate viernes", "Mate", "2026-12-25");
        Due("Mate jueves", "Mate", "2026-12-31");           // today's weekday
        Due("Mate Miércoles", "Mate", "2026-12-30");
        Due("Mate MIÉRCOLES", "Mate", "2026-12-30");
        Due("Mate el sabado", "Mate", "2026-12-26");
        Due("Ensayo para el lunes", "Ensayo", "2026-12-28");
        Due("Essay due monday", "Essay", "2026-12-28");
        Due("Essay due: Monday", "Essay", "2026-12-28");
        Due("Quiz on friday", "Quiz", "2026-12-25");
        Due("Essay due on next Tuesday", "Essay", "2026-12-29");
        Due("Examen el viernes que viene", "Examen", "2026-12-25");
        Due("Examen - domingo", "Examen", "2026-12-27");
        Due("Examen (domingo)", "Examen", "2026-12-27");

        Due("Proyecto 24/12", "Proyecto", "2026-12-24");    // today isn't past
        Due("Proyecto 23/12", "Proyecto", "2027-12-23");
        Due("Proyecto para el 05/01", "Proyecto", "2027-01-05");
        Due("Proyecto 5/1/2028", "Proyecto", "2028-01-05");
        Due("Proyecto 5/1/27", "Proyecto", "2027-01-05");
        Due("Proyecto 1/12/2026", "Proyecto", "2026-12-01"); // a year was given, so it is late
        Due("Proyecto 12/31", "Proyecto 12/31", null);      // day first: there is no month 31
        Due("Proyecto 31/02", "Proyecto 31/02", null);
        Due("Proyecto 0/5", "Proyecto 0/5", null);
        Due("Proyecto 29/02", "Proyecto 29/02", null);      // neither 2026 nor 2027 has one
        check(StudyCore.ParseTask("x 29/02", new(2027, 12, 1)).Due == new DateOnly(2028, 2, 29), "29/02 in the coming leap year");
        Due("Examen 15 de enero", "Examen", "2027-01-15");
        Due("Examen el viernes 15 de enero", "Examen", "2027-01-15");
        Due("Examen para el 31 de Diciembre", "Examen", "2026-12-31");
        Due("Examen 1 de mayo de 2028", "Examen", "2028-05-01");
        Due("Exam January 15th", "Exam", "2027-01-15");
        Due("Exam on 15 january 2027", "Exam", "2027-01-15");
        Due("Examen 31 de abril", "Examen 31 de abril", null);

        // Not a date, or not at the end.
        foreach (var text in new[] { "Leer Hoy en la historia", "Mañana leer", "Estudiar por la mañana", "Terminar esta mañana", "Club los lunes",
                                     "Club every monday", "Leer Mondays", "Ver Robinson-Viernes", "Ejercicios 1/2/3/4", "Página 15", "Comprar pan", "Leer enero", "Leer frİday", "Leer ١/٢", "" })
            Due(text, text, null);
        // Nothing but a date: the words are the task.
        Due(" mañana ", "mañana", null);
        Due("para el lunes", "para el lunes", null);
        Due("Hoy mañana", "Hoy", "2026-12-25");

        // The day after, today itself, and the words that go with it.
        Due("Ensayo para el día después de mañana", "Ensayo", "2026-12-26");
        Due("Ensayo el dia despues de manana", "Ensayo", "2026-12-26");
        Due("Entregar este jueves", "Entregar", "2026-12-24");
        Due("Essay due this thursday", "Essay", "2026-12-24");
        Due("Entregar este viernes", "Entregar", "2026-12-25");
        Due("Entregar el jueves", "Entregar", "2026-12-31");
        Due("Entregar el próximo jueves", "Entregar", "2026-12-31");
        Due("Entregar este jueves que viene", "Entregar", "2026-12-31");
        Due("Essay due next thursday", "Essay", "2026-12-31");
        Due("Examen hoy jueves", "Examen", "2026-12-24");
        Due("Examen mañana viernes", "Examen", "2026-12-25");
        Due("Tarea de hoy", "Tarea", "2026-12-24");
        Due("Leer para el día de hoy", "Leer", "2026-12-24");
        Due("Examen del lunes", "Examen", "2026-12-28");
        Due("Ensayo antes del lunes", "Ensayo", "2026-12-28");
        // Numbers that say they are a date.
        Due("Mate 15/01", "Mate", "2027-01-15");
        Due("Mate 5/1", "Mate", "2027-01-05");
        Due("Ejercicio para el 3/4", "Ejercicio", "2027-04-03");
        Due("Ejercicio 5 lunes", "Ejercicio 5", "2026-12-28");
        Due("Actividad 15/01/2027", "Actividad", "2027-01-15");
        Due("Ejercicio 2 para el 15/01", "Ejercicio 2", "2027-01-15");

        // No date rather than a wrong one.
        foreach (var text in new[]
        {
            "Essay due a week from monday", "Essay two weeks from friday", "Essay due a week after monday", "Essay two days before monday", "Ensayo el día antes del lunes",
            "Ensayo dos días después de mañana", "Essay the day after the day after tomorrow", "Ensayo el día después de pasado mañana", "Read after tomorrow",
            "Read last friday", "Leer el pasado viernes", "Repasar lo del último lunes", "Practicar desde el lunes", "Practicar a partir de mañana", "Practice since monday",
            "Essay next friday",                                // tomorrow, or in eight days?
            "Essay next week monday", "Club every other monday", "Club cada segundo lunes", "Club first monday",
            "Club de lunes a viernes", "Gym monday to friday", "Gym lunes y martes", "Gym lunes, martes", "Gym monday or tuesday", "Viaje del 5 al 15 de enero",
            "Examen el lunes 15 de enero", "Examen mañana lunes",   // the 15th and tomorrow are Fridays
            "Biografía de Santo Domingo", "Escuchar a Plácido Domingo", "Biografía de Domingo", "Essay about Black Friday", "Write about Good Friday", "Watch Bloody Sunday",
            "Ensayo sobre la España de hoy", "El mundo de mañana", "The world of today", "Historia de México hasta hoy", "Essay about monday", "Ensayo sobre el 2 de octubre",
            "Resolver ejercicio 3/4", "Ejercicios 12/5", "Leer páginas 3/4", "Leer pág. 10/12", "Chapter 3/4", "Simplificar 7/12", "Sumar 1/2 + 3/4", "Sumar 1/2 y 3/4", "Compás de 3/4",
            "Tarea 3/4", "Essay about 9/11", "Tienda abierta 24/7",
        })
            Due(text, text, null);

        // A pasted wall of spaces or commas must not freeze the notch.
        var clock = System.Diagnostics.Stopwatch.StartNew();
        foreach (var filler in " ,-(\t")
            StudyCore.ParseTask("Leer" + new string(filler, 300) + "x", today);
        Due("Leer" + new string(' ', 5000) + "lunes", "Leer", "2026-12-28");
        check(clock.Elapsed.TotalSeconds < 2, $"long runs of separators took {clock.Elapsed.TotalSeconds:0.0} s");

        Due("Leer  \"El día\"  ,  lunes", "Leer  \"El día\"", "2026-12-28");
        check(StudyCore.ParseTask("x mañana", DateOnly.ParseExact("2026-12-31", "yyyy-MM-dd")).Due == new DateOnly(2027, 1, 1), "tomorrow crosses the year");
    }

    static void Timer(Action<bool, string> check)
    {
        var zone = TimeSpan.FromHours(-6);
        var t0 = new DateTimeOffset(2026, 12, 24, 10, 0, 0, zone);
        DateTimeOffset At(double minutes) => t0.AddMinutes(minutes);
        TimeSpan Min(double minutes) => TimeSpan.FromMinutes(minutes);

        var timer = new StudyTimer();
        check(!timer.Tick(At(999)) && timer.Remaining(t0) == Min(25), "an idle timer never ends");
        timer.Start(t0);
        timer.Start(At(5));
        check(timer.End == At(25) && timer.Remaining(At(10)) == Min(15) && !timer.Tick(At(24.99)), "start sets the end once");
        timer.Pause(At(10));
        check(timer.Remaining(At(500)) == Min(15) && !timer.Tick(At(500)) && timer.FocusedToday(At(30)) == Min(10), "pause freezes the time left");
        timer.Start(At(60));
        check(timer.End == At(75) && timer.FocusedToday(At(65)) == Min(15), "resume moves the end, and the pause isn't focus");
        check(timer.Tick(At(75)) && timer is { Phase: StudyPhase.Break, Status: StudyStatus.Ready, Completed: 1 }, "focus ends in a waiting break");
        check(!timer.Tick(At(76)) && timer.FocusedToday(At(76)) == Min(25), "a phase ends once");

        // Slept for hours past the end.
        timer.Start(At(80));
        check(timer.Tick(At(400)) && !timer.Tick(At(401)) && timer is { Phase: StudyPhase.Focus, Status: StudyStatus.Ready }, "sleep past the end doesn't chain");
        timer.Start(At(410));
        check(timer.FocusedToday(At(800)) == Min(50) && timer.Tick(At(800)) && timer.FocusedToday(At(800)) == Min(50), "sleep past the end isn't focus");

        // The fourth focus earns the longer break; skipping one doesn't.
        timer = new StudyTimer { FocusMinutes = 50, BreakMinutes = 10 };
        var clock = t0;
        var phases = new List<StudyPhase>();
        for (var i = 0; i < 9; i++)
        {
            timer.Start(clock);
            clock = timer.End;
            timer.Tick(clock);
            phases.Add(timer.Phase);
        }
        check(phases.Select(p => (int)p).SequenceEqual([1, 0, 1, 0, 1, 0, 2, 0, 1]), "longer break after every fourth focus");
        timer = new StudyTimer { Completed = 4 };
        timer.Start(t0);
        timer.Skip(At(7));
        check(timer is { Phase: StudyPhase.Break, Status: StudyStatus.Ready, Completed: 4 } && timer.FocusedToday(At(8)) == Min(7), "a skipped focus keeps its minutes only");
        timer.Skip(At(9));
        check(timer.Phase == StudyPhase.Focus && timer.FocusedToday(At(9)) == Min(7), "a waiting break can be skipped");
        timer.Start(At(10));
        timer.Pause(At(12));
        timer.Stop(At(30));
        check(timer is { Phase: StudyPhase.Focus, Status: StudyStatus.Ready, Completed: 0 } && timer.FocusedToday(At(30)) == Min(9), "stop while paused counts nothing extra");
        check(new StudyTimer { Phase = StudyPhase.LongBreak }.Length == Min(15), "longer break length");

        // Local midnight, 14 hours after t0.
        timer = new StudyTimer();
        timer.Start(At(14 * 60 - 10));
        check(timer.FocusedToday(At(14 * 60 - 1)) == Min(9) && timer.FocusedToday(At(14 * 60 + 5)) == Min(5), "only today's part of a phase across midnight");
        check(timer.Tick(At(14 * 60 + 15)) && timer.FocusedToday(At(14 * 60 + 15)) == Min(15), "finishing after midnight");
        check(timer.FocusedToday(At(38 * 60)) == TimeSpan.Zero, "minutes roll over at midnight");
        timer.Stop(At(38 * 60));
        check(timer.Focused == TimeSpan.Zero, "stop on another day starts from zero");
        timer.Start(At(38 * 60));
        check(timer.Tick(At(100 * 60)) && timer.FocusedToday(At(100 * 60)) == TimeSpan.Zero, "a phase that ended days ago isn't today's");

        check(StudyCore.MinutesLeft(Min(25)) == 25 && StudyCore.MinutesLeft(TimeSpan.FromSeconds(61)) == 2 && StudyCore.MinutesLeft(TimeSpan.FromSeconds(1)) == 1
              && StudyCore.MinutesLeft(TimeSpan.Zero) == 0, "minutes on the closed notch");
        check(StudyCore.Clock(Min(50)) == "50:00" && StudyCore.Clock(TimeSpan.FromSeconds(64.2)) == "1:05" && StudyCore.Clock(TimeSpan.Zero) == "0:00", "clock text");
    }

    static void Tasks(Action<bool, string> check)
    {
        var today = new DateOnly(2026, 12, 24);
        var misread = StudyCore.NewTask(" Leer Cumbres  viernes ", today)!;
        check(misread is { Title: "Leer Cumbres", Typed: "Leer Cumbres  viernes" } && misread.Due == today.AddDays(1), "the typed text stays with its date");
        misread.ClearDue();
        check(misread is { Title: "Leer Cumbres  viernes", Due: null, Typed: null }, "clearing the date brings the typed text back");
        check(StudyCore.NewTask("Leer", today) is { Title: "Leer", Due: null, Typed: null } && StudyCore.NewTask("  ", today) == null, "tasks without a date, or without text");
        check(StudyCore.LongDate(today) == "Thursday 24 December 2026", "the date in full");
        StudyTask Task(string title, int? due, int? done = null) =>
            new() { Title = title, Due = due is int d ? today.AddDays(d) : null, Done = done is int e ? today.AddDays(e) : null };
        var tasks = new List<StudyTask> { Task("none", null), Task("done", -5, 0), Task("later", 3), Task("late", -1), Task("none 2", null), Task("today", 0), Task("today 2", 0), Task("old", 0, -1) };
        check(StudyCore.RemoveOldDone(tasks, today) && !StudyCore.RemoveOldDone(tasks, today) && tasks.Count == 7, "done tasks go the day after");
        check(string.Join(",", StudyCore.Sorted(tasks).Select(t => t.Title)) == "late,today,today 2,later,none,none 2,done", "task order");
        check(tasks.Where(t => StudyCore.IsOverdue(t, today)).Select(t => t.Title).SequenceEqual(["late"]), "only open past tasks are overdue");
        string Label(int days) => StudyCore.DueLabel(today.AddDays(days), today);
        check((Label(-1), Label(0), Label(1), Label(6), Label(7), Label(-2)) == ("Yesterday", "Today", "Tomorrow", "Wednesday", "Thu 31 Dec", "Tue 22 Dec")
              && Label(20) == "13 Jan 2027", "due labels");
    }

    static void Files(Action<bool, string> check)
    {
        var folder = Directory.CreateTempSubdirectory().FullName;
        try
        {
            var path = Path.Combine(folder, "new", "study.json");
            check(StudyCore.Load(path) is { CanSave: true, Error: null, Data.Tasks.Count: 0 }, "no saved file yet");
            var now = new DateTimeOffset(2026, 12, 24, 10, 0, 0, TimeSpan.FromHours(-6));
            var data = new StudyData { Tasks = [new() { Title = "Ñandú", Due = new(2027, 1, 5) }, new() { Title = "b", Done = new(2026, 12, 24) }] };
            data.Timer.Start(now);
            StudyCore.Save(path, data);
            StudyCore.Save(path, data);
            var back = StudyCore.Load(path).Data;
            check(back.Tasks[0] is { Title: "Ñandú", Done: null } && back.Tasks[0].Due == new DateOnly(2027, 1, 5) && back.Tasks[1].Done == new DateOnly(2026, 12, 24), "tasks survive a restart");
            check(back.Timer.Status == StudyStatus.Running && back.Timer.Remaining(now.AddMinutes(5)) == TimeSpan.FromMinutes(20), "a running timer survives a restart");

            var damaged = new[] { "", "{\"Tasks\": [", "null", "[]", "{\"Tasks\":null}", "{\"Tasks\":[null]}" };
            foreach (var text in damaged)
            {
                File.WriteAllText(path, text);
                check(StudyCore.Load(path) is { CanSave: true, Error: not null, Data.Tasks.Count: 0 } && !File.Exists(path), $"damaged file \"{text}\" is moved aside");
            }
            check(Directory.GetFiles(Path.GetDirectoryName(path)!, "study damaged*.json").Select(File.ReadAllText).Order().SequenceEqual(damaged.Order()), "every damaged file is kept");

            StudyCore.Save(path, data);
            if (OperatingSystem.IsWindows())
                using (new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.None))
                    check(StudyCore.Load(path) is { CanSave: false, Error: not null }, "a locked file turns saving off");

            var notes = Path.Combine(folder, "NotchKit Notes");
            var note = StudyCore.NotePath(notes, now.DateTime);
            check(Path.GetFileName(note) == "2026-12-24.md", "one notes file a day");
            StudyCore.AppendNote(notes, "  Año nuevo ", now.DateTime);
            StudyCore.AppendNote(notes, "two\r\n\r\n  lines", now.DateTime.AddHours(4));
            check(File.ReadAllText(note) == "- 10:00 Año nuevo\n- 14:00 two lines\n", "notes are appended");
            File.WriteAllText(note, "# Mine");
            StudyCore.AppendNote(notes, "x", now.DateTime);
            check(File.ReadAllText(note) == "# Mine\n- 10:00 x\n", "a note starts on its own line and keeps what is there");
        }
        finally { Directory.Delete(folder, true); }
    }
}
