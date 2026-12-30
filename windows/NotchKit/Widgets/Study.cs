using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Media;
using System.Text;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace NotchKit;

/// One Markdown file per day in Documents\NotchKit Notes. Any widget can add to it.
static class StudyNotes
{
    static string Folder
    {
        get
        {
            var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            return documents.Length > 0 ? Path.Combine(documents, "NotchKit Notes") : throw new DirectoryNotFoundException("Windows has no Documents folder.");
        }
    }
    /// What went wrong last, for the panel. A read that works again must not hide that a note wasn't saved.
    public static string? Error => actionError ?? readError;
    static string? actionError, readError;

    /// Adds a timestamped line to today's notes. False if there was nothing to add or the file can't be written.
    public static bool Append(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return false;
        return Try("The note wasn't saved", () => StudyCore.AppendNote(Folder, text, DateTime.Now));
    }

    /// Today's notes, read again only when the file has changed; null when there are none.
    public static string? Today()
    {
        try
        {
            var path = StudyCore.NotePath(Folder, DateTime.Now);
            var stamp = (path, File.GetLastWriteTimeUtc(path));
            if (stamp != read)
            {
                today = File.Exists(path) ? Read(path) : "";
                read = stamp;
            }
            readError = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { readError = $"Today's notes can't be read: {e.Message}"; }
        return string.IsNullOrEmpty(today) ? null : today;
    }

    static string Read(string path)
    {
        using var reader = new StreamReader(new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
        return reader.ReadToEnd().Trim();
    }
    static (string, DateTime) read;
    static string? today;

    public static void OpenFolder() => Try("The notes folder can't be opened", () =>
    {
        Directory.CreateDirectory(Folder);
        Process.Start(new ProcessStartInfo(Folder) { UseShellExecute = true });
    });

    public static async void Snip()
    {
        // The open panel would be in the picture.
        NotchWindow.Shared.Collapse();
        await Task.Delay(350);
        Try("Screen snipping can't be started", () => Process.Start(new ProcessStartInfo("ms-screenclip:") { UseShellExecute = true }));
    }

    static bool Try(string failed, Action action)
    {
        try
        {
            action();
            actionError = null;
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception)
        {
            actionError = $"{failed}: {e.Message}";
            return false;
        }
        finally { Ui.Changed(); }
    }
}

sealed class StudyModel
{
    // Before Shared, whose constructor reads it.
    static readonly string file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NotchKit", "study.json");
    public static readonly StudyModel Shared = new();

    readonly StudyData data;
    readonly bool canSave;
    readonly DispatcherTimer ticker = new() { Interval = TimeSpan.FromSeconds(1) };
    readonly DispatcherTimer forget = new() { Interval = TimeSpan.FromSeconds(6) };
    readonly Stack<(StudyTask Task, int Index)> deleted = new();
    int minutesShown;

    public string? Error { get; private set; }
    public StudyTimer Timer => data.Timer;
    public List<StudyTask> Tasks => StudyCore.Sorted(data.Tasks);
    /// The task just added with a date read from its text, for a moment, so a date that was misread is noticed.
    public StudyTask? Dated { get; private set; }
    /// The last deleted task, while it can still be brought back.
    public StudyTask? Deleted => deleted.TryPeek(out var last) ? last.Task : null;
    static DateOnly Today => DateOnly.FromDateTime(DateTime.Now);

    StudyModel()
    {
        (data, canSave, Error) = StudyCore.Load(file);
        ticker.Tick += (_, _) => Tick();
        forget.Tick += (_, _) => { forget.Stop(); deleted.Clear(); Dated = null; Ui.Changed(); };
        // A phase that ended while NotchKit was closed is finished by the first tick.
        ticker.IsEnabled = Timer.Status == StudyStatus.Running;
    }

    public void Start() => Change(Timer.Start);
    public void Pause() => Change(Timer.Pause);
    public void Skip() => Change(Timer.Skip);
    public void Stop() => Change(Timer.Stop);

    public void SetPreset(int focus, int rest)
    {
        (Timer.FocusMinutes, Timer.BreakMinutes) = (focus, rest);
        Save();
    }

    void Change(Action<DateTimeOffset> change)
    {
        var now = DateTimeOffset.Now;
        // Time may have run out just before the click; then the phase is over and there is nothing to pause or skip.
        if (Timer.Tick(now)) Finished();
        else change(now);
        ticker.IsEnabled = Timer.Status == StudyStatus.Running;
        Save();
    }

    void Tick()
    {
        var now = DateTimeOffset.Now;
        if (Timer.Tick(now))
        {
            ticker.Stop();
            Save();
            Finished();
            return;
        }
        // The closed notch only shows minutes.
        var minutes = StudyCore.MinutesLeft(Timer.Remaining(now));
        if (!NotchWindow.Shared.Expanded && minutes == minutesShown) return;
        minutesShown = minutes;
        Ui.Changed();
    }

    static void Finished()
    {
        if (!WidgetStore.IsEnabled(Widget.Study.Id)) return;
        SystemSounds.Asterisk.Play();
        // Already open: leave whatever is being used there alone, since Peek would also close it.
        // Not visible: it is hidden over a fullscreen app, as asked in Settings. The sound is enough.
        if (NotchWindow.Shared.Expanded || !NotchWindow.Shared.IsVisible) return;
        NotchWindow.Shared.Selected = Widget.Study.Id;
        NotchWindow.Shared.Peek();
    }

    public void Add(string text)
    {
        if (StudyCore.NewTask(text, Today) is not StudyTask task) return;
        data.Tasks.Add(task);
        Dated = task.Due == null ? null : task;
        forget.Stop();
        forget.Start();
        Save();
    }

    /// The date was misread or isn't wanted: back to the text as it was typed.
    public void ClearDue(StudyTask task)
    {
        task.ClearDue();
        if (Dated == task) Dated = null;
        Save();
    }

    public void SetDone(StudyTask task, bool done)
    {
        task.Done = done ? Today : null;
        Save();
    }

    public void Delete(StudyTask task)
    {
        var index = data.Tasks.IndexOf(task);
        if (index < 0) return;
        data.Tasks.RemoveAt(index);
        deleted.Push((task, index));
        Dated = null;
        forget.Stop();
        forget.Start();
        Save();
    }

    public void Undo()
    {
        if (!deleted.TryPop(out var last)) return;
        data.Tasks.Insert(Math.Min(last.Index, data.Tasks.Count), last.Task);
        forget.Stop();
        if (deleted.Count > 0) forget.Start();
        Save();
    }

    public void RemoveOldDone()
    {
        if (StudyCore.RemoveOldDone(data.Tasks, Today)) Save();
    }

    void Save()
    {
        if (canSave)
            try
            {
                StudyCore.Save(file, data);
                Error = null;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Error = $"Homework wasn't saved: {e.Message}"; }
        Ui.Changed();
    }
}

sealed class StudyView : DockPanel
{
    readonly TextBlock phase = Ui.Label("", 12, Ui.Secondary);
    readonly TextBlock clock = Ui.Label("", 32, bold: true);
    readonly TextBlock today = Ui.Label("", 12, Ui.Secondary);
    readonly Button start, pause, skip, stop;
    readonly ComboBox preset;

    readonly Button homeworkTab, notesTab;
    readonly StackPanel noteTools;
    readonly TextBox input = new() { VerticalContentAlignment = VerticalAlignment.Center };
    readonly TextBlock placeholder = Ui.Label("", 13, Ui.Secondary);
    readonly StackPanel list = new();
    readonly TextBlock notes = new() { FontSize = 13, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 14, 0) };
    readonly ScrollViewer listScroller, notesScroller;
    readonly TextBlock hint = Ui.Label("", 12, Ui.Secondary);
    readonly TextBlock message = Ui.Label("", 12, Ui.Secondary);
    readonly Button undo, noDate;
    readonly DockPanel footer = new() { Margin = new Thickness(0, 4, 0, 0) };
    readonly Button scheduleTab;
    readonly ScheduleView schedule = new();
    readonly Grid entry, pages;
    bool showNotes, showSchedule;
    /// Why the notch opened by itself, until it closes.
    string? reminder;
    string otherText = "", listShown = "-";

    public static FrameworkElement? Indicator()
    {
        var timer = StudyModel.Shared.Timer;
        if (timer.Status == StudyStatus.Ready) return ScheduleView.Indicator(null);
        var minutes = StudyCore.MinutesLeft(timer.Remaining(DateTimeOffset.Now));
        var paused = timer.Status == StudyStatus.Paused;
        var label = Ui.Label($"{minutes}m", 11, paused ? Ui.Secondary : timer.Phase == StudyPhase.Focus ? Brushes.White : Ui.Green, bold: true);
        AutomationProperties.SetName(label, $"{PhaseName(timer.Phase)}, {minutes} minutes left{(paused ? ", paused" : "")}");
        return ScheduleView.Indicator(label);
    }

    static string PhaseName(StudyPhase phase) => phase switch { StudyPhase.Focus => "Focus", StudyPhase.Break => "Break", _ => "Longer break" };

    public StudyView()
    {
        var model = StudyModel.Shared;
        start = Ui.TextButton("Start", model.Start, accent: true);
        pause = Ui.TextButton("Pause", model.Pause);
        skip = Ui.IconButton(G.Next, "Skip to the next phase", model.Skip);
        stop = Ui.IconButton(G.Stop, "Stop and go back to the first focus", model.Stop);
        preset = Ui.Picker("Focus and break minutes", value =>
        {
            var chosen = StudyTimer.Presets.First(p => $"{p.Focus}/{p.Break}" == value);
            model.SetPreset(chosen.Focus, chosen.Break);
        });
        preset.ToolTip = "Minutes of focus / break";
        var controls = Ui.Row(4, start, pause, skip, stop);
        controls.Children.Add(preset);
        preset.Margin = new Thickness(6, 0, 0, 0);
        controls.Height = 32;
        var timer = Ui.Column(1, phase, clock, controls, today);
        today.Margin = new Thickness(0, 5, 0, 0);
        timer.Width = 176;
        SetDock(timer, Dock.Left);
        Children.Add(timer);

        var right = new DockPanel { Margin = new Thickness(14, 0, 0, 0) };
        homeworkTab = Ui.IconButton(G.Check, "Homework", () => Show(false));
        notesTab = Ui.IconButton(G.Document, "Notes", () => Show(true));
        scheduleTab = Ui.IconButton(ScheduleView.Glyph, "Timetable", ShowSchedule);
        noteTools = Ui.Row(2, Ui.IconButton(G.Photo, "Snip the screen to the clipboard", StudyNotes.Snip), Ui.IconButton(G.Folder, "Open the notes folder", StudyNotes.OpenFolder));
        noteTools.Margin = new Thickness(6, 0, 0, 0);
        var tabs = Ui.Row(2, homeworkTab, notesTab, scheduleTab);
        tabs.Margin = new Thickness(0, 0, 8, 0);
        placeholder.IsHitTestVisible = false;
        placeholder.Margin = new Thickness(11, 0, 8, 1);
        input.TextChanged += (_, _) => placeholder.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        input.KeyDown += (_, e) => { if (e.Key == Key.Return) Submit(); };
        var top = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
        SetDock(tabs, Dock.Left);
        SetDock(noteTools, Dock.Right);
        top.Children.Add(tabs);
        top.Children.Add(noteTools);
        entry = new Grid { Children = { input, placeholder } };
        top.Children.Add(new Grid { Children = { entry, schedule.Header } });
        SetDock(top, Dock.Top);
        right.Children.Add(top);

        undo = Ui.TextButton("Undo", model.Undo);
        SetDock(undo, Dock.Right);
        footer.Children.Add(undo);
        noDate = Ui.TextButton("No date", () => { if (model.Dated is StudyTask task) model.ClearDue(task); }, "Keep the text as you typed it, without a date");
        SetDock(noDate, Dock.Right);
        footer.Children.Add(noDate);
        footer.Children.Add(message);
        SetDock(footer, Dock.Bottom);
        right.Children.Add(footer);

        hint.HorizontalAlignment = HorizontalAlignment.Center;
        listScroller = new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        notesScroller = new ScrollViewer { Content = notes, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        pages = new Grid { Children = { hint, listScroller, notesScroller } };
        right.Children.Add(new Grid { Children = { pages, schedule } });
        Children.Add(right);

        Ui.Refresh += () => { if (IsVisible) Update(); };
        // Opening the panel isn't a change, but the clock has moved on and it may be another day.
        IsVisibleChanged += (_, _) => { if (IsVisible) { model.RemoveOldDone(); Update(); } else reminder = null; };
        Show(false);
    }

    public void ShowSchedule() => Show(showNotes, true);

    public void ShowReminder(string summary)
    {
        reminder = summary;
        Show(false);
    }

    /// Homework or notes, or the timetable over them. Each keeps its own half-typed text.
    void Show(bool notesWanted, bool scheduleWanted = false)
    {
        showSchedule = scheduleWanted;
        if (notesWanted != showNotes) (input.Text, otherText) = (otherText, input.Text);
        showNotes = notesWanted;
        placeholder.Text = showNotes ? "Add a note" : "Add homework: Essay due monday, Mate 15/01";
        AutomationProperties.SetName(input, showNotes ? "Add a note" : "Add homework");
        homeworkTab.Background = showNotes || showSchedule ? Brushes.Transparent : Ui.Selected;
        notesTab.Background = showNotes && !showSchedule ? Ui.Selected : Brushes.Transparent;
        scheduleTab.Background = showSchedule ? Ui.Selected : Brushes.Transparent;
        Update();
    }

    void Submit()
    {
        // A note that couldn't be written stays in the field.
        if (showNotes) { if (!StudyNotes.Append(input.Text)) return; }
        else StudyModel.Shared.Add(input.Text);
        input.Clear();
    }

    static void Visible(UIElement element, bool on) => element.Visibility = on ? Visibility.Visible : Visibility.Collapsed;

    void Update()
    {
        var model = StudyModel.Shared;
        var timer = model.Timer;
        var now = DateTimeOffset.Now;
        phase.Text = PhaseName(timer.Phase) + (timer.Phase == StudyPhase.Focus ? $" {timer.Completed % 4 + 1} of 4" : "") + (timer.Status == StudyStatus.Paused ? ", paused" : "");
        clock.Text = StudyCore.Clock(timer.Remaining(now));
        clock.Foreground = timer.Status == StudyStatus.Paused ? Ui.Secondary : timer.Phase == StudyPhase.Focus ? Brushes.White : Ui.Green;
        today.Text = $"{(int)timer.FocusedToday(now).TotalMinutes} min focused today";
        var ready = timer.Status == StudyStatus.Ready;
        start.Content = ready ? "Start" : "Resume";
        Visible(start, timer.Status != StudyStatus.Running);
        Visible(pause, timer.Status == StudyStatus.Running);
        Visible(preset, ready && timer.Phase == StudyPhase.Focus);
        Visible(skip, !ready || timer.Phase != StudyPhase.Focus);
        Visible(stop, !ready || timer.Phase != StudyPhase.Focus);
        Ui.SetOptions(preset, StudyTimer.Presets.Select(p => ($"{p.Focus}/{p.Break}", $"{p.Focus}/{p.Break}")), $"{timer.FocusMinutes}/{timer.BreakMinutes}");

        // Hidden rather than collapsed, so the row keeps its height.
        entry.Visibility = pages.Visibility = showSchedule ? Visibility.Hidden : Visibility.Visible;
        Visible(schedule, showSchedule);
        Visible(schedule.Header, showSchedule);
        if (showSchedule) schedule.Update();
        Visible(noteTools, showNotes && !showSchedule);
        Visible(notesScroller, showNotes);
        Visible(listScroller, !showNotes);
        var empty = showNotes ? !ShowNotes() : !ShowTasks(model.Tasks, DateOnly.FromDateTime(now.DateTime));
        hint.Text = showNotes ? "No notes today." : "No homework.";
        Visible(hint, empty);

        var error = showSchedule ? ScheduleModel.Shared.Error : showNotes ? StudyNotes.Error : model.Error;
        var homework = !showNotes && !showSchedule;
        // Adding is always the later of the two: deleting clears Dated.
        var dated = homework && error == null ? model.Dated : null;
        var deleted = homework && dated == null ? model.Deleted : null;
        var remind = homework ? reminder : null;
        (message.Text, message.Foreground) = dated?.Due is DateOnly due ? ($"Due {StudyCore.LongDate(due)}", Ui.Secondary)
            : deleted != null ? ($"Deleted \"{deleted.Title}\"", Ui.Secondary)
            : error != null ? (error, Ui.Red) : (remind ?? "", Ui.Yellow);
        message.ToolTip = message.Text;
        Visible(noDate, dated != null);
        Visible(undo, deleted != null);
        Visible(footer, message.Text.Length > 0);
    }

    bool ShowNotes()
    {
        var text = StudyNotes.Today() ?? "";
        if (text != notes.Text)
        {
            notes.Text = text;
            notesScroller.ScrollToEnd();
        }
        return text.Length > 0;
    }

    /// Rows are rebuilt only when they change, so a click in progress isn't lost to the timer's redraw.
    bool ShowTasks(List<StudyTask> tasks, DateOnly day)
    {
        var key = new StringBuilder(day.ToString("O"));
        foreach (var task in tasks) key.Append('\n').Append(task.Title).Append('\t').Append(task.Due).Append('\t').Append(task.Done);
        if (key.ToString() == listShown) return tasks.Count > 0;
        listShown = key.ToString();
        list.Children.Clear();
        foreach (var task in tasks) list.Children.Add(Row(task, day));
        return tasks.Count > 0;
    }

    static FrameworkElement Row(StudyTask task, DateOnly day)
    {
        var model = StudyModel.Shared;
        var row = new DockPanel { Height = 26, Margin = new Thickness(0, 0, 14, 0) };
        var done = task.Done != null;
        var box = new CheckBox { IsChecked = done, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0), Margin = new Thickness(2, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(box, task.Title);
        box.Click += (_, _) => model.SetDone(task, box.IsChecked == true);
        row.Children.Add(box);
        var delete = Ui.IconButton(G.Delete, "Delete", () => model.Delete(task), 12);
        SetDock(delete, Dock.Right);
        row.Children.Add(delete);
        if (task.Due is DateOnly due)
        {
            var label = Ui.IconButton("", $"Due {StudyCore.LongDate(due)}. Click to remove the date." + (task.Typed == null ? "" : $"\nYou typed: {task.Typed}"), () => model.ClearDue(task));
            label.Content = Ui.Label(StudyCore.DueLabel(due, day), 12, StudyCore.IsOverdue(task, day) ? Ui.Red : Ui.Secondary);
            label.Padding = new Thickness(4, 2, 4, 2);
            label.Margin = new Thickness(4, 0, 0, 0);
            SetDock(label, Dock.Right);
            row.Children.Add(label);
        }
        var title = Ui.Label(task.Title, 13, done ? Ui.Secondary : null);
        title.ToolTip = task.Title;
        if (done) title.TextDecorations = TextDecorations.Strikethrough;
        row.Children.Add(title);
        return row;
    }
}
