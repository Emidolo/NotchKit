using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

namespace NotchKit;

/// The timetable and the two things that open the notch by themselves: a class about to start and homework that is due.
sealed class ScheduleModel
{
    // Before Shared, whose constructor reads it.
    static readonly string file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NotchKit", "schedule.txt");
    /// First used by the Study indicator, which the notch asks for as soon as the widget is on. That starts the timer.
    public static readonly ScheduleModel Shared = new();

    readonly bool canSave;
    readonly DispatcherTimer timer = new();
    DateTimeOffset announced;
    DateOnly? reminded = DateOnly.TryParseExact(Prefs.Get("homeworkReminded", ""), "O", out var day) ? day : null;
    string? soonShown;

    /// As typed, wrong lines included.
    public string Text { get; private set; }
    public List<SchoolClass> Classes { get; private set; }
    public List<(int Line, string Why)> Problems { get; private set; }
    public string? Error { get; private set; }

    public static bool OpenBeforeClass { get => Prefs.Get("openBeforeClass", true); set => Prefs.Set("openBeforeClass", value); }
    /// Minutes after midnight; negative is off.
    public static int ReminderTime { get => Prefs.Get("homeworkReminder", 18 * 60); set => Prefs.Set("homeworkReminder", value); }

    public static DateTimeOffset Now => TimeProvider.System.GetLocalNow();

    ScheduleModel()
    {
        (Text, canSave, Error) = ScheduleCore.Load(file);
        (Classes, Problems) = ScheduleCore.Parse(Text);
        timer.Tick += (_, _) => { Tick(); Wait(); };
        Wait();
    }

    /// Everything here happens on a whole minute. Never waiting longer also notices waking up and a changed clock.
    void Wait()
    {
        timer.Interval = TimeSpan.FromMilliseconds(60_050 - Now.TimeOfDay.TotalMilliseconds % 60_000);
        timer.Start();
    }

    public void SetText(string text)
    {
        Text = text;
        (Classes, Problems) = ScheduleCore.Parse(text);
        if (canSave)
            try
            {
                ScheduleCore.Save(file, text);
                Error = null;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"The timetable wasn't saved: {e.Message}"; }
        Ui.Changed();
    }

    public void Tick()
    {
        if (!WidgetStore.IsOn(Widget.Study.Id)) return;
        // .NET remembers the time zone; the laptop may have travelled.
        TimeZoneInfo.ClearCachedData();
        var now = Now;
        var notch = NotchWindow.Shared;
        if (ScheduleCore.Announce(Classes, now, TimeZoneInfo.Local) is Session next && next.Start != announced)
        {
            announced = next.Start;
            // Not visible means it is hidden over a fullscreen app, as asked in Settings.
            if (OpenBeforeClass && !notch.Expanded && notch.IsVisible && !DictationModel.Shared.Recording) Open(view => view.ShowSchedule());
        }
        Remind(now);

        var soon = ScheduleView.SoonText(now);
        if (soon == soonShown && !notch.Expanded) return;
        soonShown = soon;
        Ui.Changed();
    }

    void Remind(DateTimeOffset now)
    {
        if (!ScheduleCore.ReminderDue(now.DateTime, ReminderTime, reminded)) return;
        // Not now; the next minute asks again.
        if (NotchWindow.Shared.Expanded || !NotchWindow.Shared.IsVisible || DictationModel.Shared.Recording
            || StudyModel.Shared.Timer is { Phase: StudyPhase.Focus, Status: StudyStatus.Running }) return;
        // Also when nothing is due, or homework added later in the evening would open the notch at once.
        var today = DateOnly.FromDateTime(now.DateTime);
        reminded = today;
        try { Prefs.Set("homeworkReminded", today.ToString("O", CultureInfo.InvariantCulture)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }   // remembered until the next restart
        if (ScheduleCore.Summary(StudyModel.Shared.Tasks, today) is string summary) Open(view => view.ShowReminder(summary));
    }

    static void Open(Action<StudyView> show)
    {
        show((StudyView)Widget.Study.View);
        NotchWindow.Shared.Selected = Widget.Study.Id;
        NotchWindow.Shared.Peek();
    }
}

/// The timetable page of the Study panel.
sealed class ScheduleView : Grid
{
    public const string Glyph = "\uE787";
    const double RowHeight = 26;

    /// Goes where the other pages have their text field.
    public readonly DockPanel Header = new();
    readonly TextBlock heading = Ui.Label("", 13, bold: true);
    readonly TextBlock hint = Ui.Label("No classes yet. Add them in Settings.", 12, Ui.Secondary);
    readonly StackPanel list = new();
    readonly ScrollViewer scroller;
    string shown = "";
    (DateOnly, int) scrolledTo;

    public ScheduleView()
    {
        var edit = Ui.IconButton(G.Settings, "Edit the timetable", () => SettingsWindow.Open("study"), 13);
        DockPanel.SetDock(edit, Dock.Right);
        Header.Children.Add(edit);
        Header.Children.Add(heading);
        hint.HorizontalAlignment = HorizontalAlignment.Center;
        scroller = new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Children.Add(hint);
        Children.Add(scroller);
    }

    static int MinutesTo(DateTimeOffset moment, DateTimeOffset now) => StudyCore.MinutesLeft(moment - now);

    public void Update()
    {
        var now = ScheduleModel.Now;
        var page = ScheduleCore.Page(ScheduleModel.Shared.Classes, now, TimeZoneInfo.Local);
        hint.Visibility = page == null ? Visibility.Visible : Visibility.Collapsed;
        var today = DateOnly.FromDateTime(now.DateTime);
        var (day, sessions) = page ?? (today, []);
        heading.Text = page == null ? "Timetable" : StudyCore.DueLabel(day, today) + (day == today ? "" : $", first class at {ScheduleCore.Clock(sessions[0].Class.Start)}");

        // The focus timer redraws every second; the rows change once a minute at most.
        var key = string.Join("\n", sessions.Select(s => $"{s.Class.Times}\t{s.Class.Name}\t{s.Class.Room}\t{s.End <= now}\t{(s.Start <= now ? MinutesTo(s.End, now) : -1)}"));
        if (key == shown) return;
        shown = key;
        list.Children.Clear();
        foreach (var session in sessions) list.Children.Add(Row(session, now));
        // Past classes scroll away as the day goes on, but not from under someone scrolling.
        var place = (day, sessions.TakeWhile(s => s.End <= now).Count());
        if (place != scrolledTo) scroller.ScrollToVerticalOffset(place.Item2 * RowHeight);
        scrolledTo = place;
    }

    static FrameworkElement Row(Session session, DateTimeOffset now)
    {
        var (past, current) = (session.End <= now, session.Start <= now && session.End > now);
        var row = new DockPanel();
        var time = Ui.Label(session.Class.Times, 12, current ? null : Ui.Secondary);
        time.Width = 80;
        row.Children.Add(time);
        if (current)
        {
            var left = Ui.Label($"{MinutesTo(session.End, now)} min left", 12, Ui.Green);
            left.Margin = new Thickness(8, 0, 0, 0);
            DockPanel.SetDock(left, Dock.Right);
            row.Children.Add(left);
        }
        if (session.Class.Room is string room)
        {
            var label = Ui.Label(room, 12, Ui.Secondary);
            label.Margin = new Thickness(8, 0, 0, 0);
            label.MaxWidth = 90;
            label.ToolTip = room;
            DockPanel.SetDock(label, Dock.Right);
            row.Children.Add(label);
        }
        var name = Ui.Label(session.Class.Name, 13, past ? Ui.Secondary : null, bold: current);
        name.ToolTip = session.Class.Name;
        row.Children.Add(name);
        return new Border
        {
            Child = row, Height = RowHeight, CornerRadius = new CornerRadius(6), Padding = new Thickness(6, 0, 6, 0), Margin = new Thickness(0, 0, 14, 0),
            Background = current ? Ui.Selected : Brushes.Transparent, Opacity = past ? 0.6 : 1,
        };
    }

    static Session? Soon(DateTimeOffset now) => ScheduleCore.Soon(ScheduleModel.Shared.Classes, now, TimeZoneInfo.Local);

    public static string? SoonText(DateTimeOffset now) =>
        Soon(now) is Session s ? $"{s.Class.Name} {ScheduleCore.Clock(s.Class.Start)} · {MinutesTo(s.Start, now)} min" : null;

    /// The closed notch: the focus timer, if it is going, and the class about to start.
    public static FrameworkElement? Indicator(FrameworkElement? timer)
    {
        var now = ScheduleModel.Now;
        if (Soon(now) is not Session session) return timer;
        var minutes = MinutesTo(session.Start, now);
        // On the left and right edges the notch is only wide enough for the minutes.
        var sideways = NotchWindow.Shared.Edge is "left" or "right";
        FrameworkElement soon;
        if (sideways) soon = Ui.Label($"{minutes}m", 11, Ui.Yellow, bold: true);
        else
        {
            var name = Ui.Label(session.Class.Name, 11, bold: true);
            name.MaxWidth = 80;
            soon = Ui.Row(4, name, Ui.Label($"{ScheduleCore.Clock(session.Class.Start)} · {minutes} min", 11));
        }
        AutomationProperties.SetName(soon, SoonText(now));
        return timer == null ? soon : sideways ? Ui.Column(4, timer, soon) : Ui.Row(10, timer, soon);
    }

    public static StackPanel Settings()
    {
        var model = ScheduleModel.Shared;
        var problems = new StackPanel();
        void ShowProblems()
        {
            problems.Children.Clear();
            void Add(string text, Brush color) => problems.Children.Add(new TextBlock { Text = text, FontSize = 12, Foreground = color, TextWrapping = TextWrapping.Wrap });
            if (model.Error != null) Add(model.Error, Ui.Red);
            foreach (var (line, why) in model.Problems) Add($"Line {line}: {why}", Ui.Red);
            foreach (var overlap in ScheduleCore.Overlaps(model.Classes)) Add(overlap, Ui.Orange);
        }
        // No wrapping, so the lines on screen are the numbered ones.
        var editor = new TextBox
        {
            Text = model.Text, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, Height = 200, VerticalContentAlignment = VerticalAlignment.Top,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
        };
        AutomationProperties.SetName(editor, "Timetable");
        editor.TextChanged += (_, _) => { model.SetText(editor.Text); ShowProblems(); };
        ShowProblems();

        var reminder = Ui.Picker("Homework reminder", value => ScheduleModel.ReminderTime = int.Parse(value, CultureInfo.InvariantCulture));
        Ui.SetOptions(reminder, Enumerable.Range(12, 36).Select(half => (ScheduleCore.Clock(half * 30), (half * 30).ToString(CultureInfo.InvariantCulture))).Prepend(("Off", "-1")),
                      ScheduleModel.ReminderTime.ToString(CultureInfo.InvariantCulture));

        return Ui.Column(0,
            SettingsWindow.Section("Timetable",
                SettingsWindow.Note("One class per line: days, times, name, and the room after @. Spanish or English.\nlun mié vie 7:00-8:30 Cálculo @ A-204\nmonday to friday 13:00-14:00 History"),
                editor, problems,
                SettingsWindow.Check("Open the notch 5 minutes before a class", ScheduleModel.OpenBeforeClass, on => ScheduleModel.OpenBeforeClass = on)),
            SettingsWindow.Section("Homework",
                Ui.Row(12, new TextBlock { Text = "Daily reminder", VerticalAlignment = VerticalAlignment.Center }, reminder),
                SettingsWindow.Note("Opens the notch if something is overdue or due today or tomorrow. Waits for a running focus to end.")));
    }
}
