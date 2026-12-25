using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace NotchKit;

/// Follows a Vigía server, the self-hosted monitor, and opens the notch when something goes down.
sealed class MonitorModel
{
    public static readonly MonitorModel Shared = new();
    readonly DispatcherTimer timer = new();
    bool again, watching;

    MonitorModel() => timer.Tick += (_, _) => Refresh();

    static string Saved => Prefs.Get("monitorUrl", "");
    public string Url => MonitorCore.NormalizeUrl(Saved) ?? MonitorCore.DefaultUrl;
    public bool OpenOnDown
    {
        get => Prefs.Get("monitorOpenOnDown", true);
        set => Prefs.Set("monitorOpenOnDown", value);
    }

    /// Vigía was found or an address was set. Until then the widget stays out of the way.
    public bool Available => State.Last != null || Saved != "";
    public MonitorState State { get; private set; } = new();
    public DateTime? Answered { get; private set; }
    /// Every monitor, read only while the view is on show; null until then or when it couldn't be read.
    public List<MonitorRow>? Monitors { get; private set; }
    public bool IsRunning { get; private set; }
    /// Goes up when there is something new to draw.
    public int Version { get; private set; }

    public void Start() => Refresh();

    /// The view came on show or went away.
    public void Watch(bool on)
    {
        watching = on;
        if (on) Refresh();
    }

    /// Empty goes back to the default address.
    public void SetUrl(string url)
    {
        Prefs.Set("monitorUrl", url);
        State = new();
        Monitors = null;
        Answered = null;
        Refresh();
    }

    public async void Refresh()
    {
        // The poll under way may be for another address, or without the list the view needs.
        if (IsRunning) { again = true; return; }
        IsRunning = true;
        timer.Stop();
        Changed();
        do
        {
            again = false;
            await Poll();
        } while (again);
        IsRunning = false;
        timer.Interval = MonitorCore.PollDelay(Available, State.Failures);
        timer.Start();
        Changed();
    }

    async Task Poll()
    {
        if (!WidgetStore.IsEnabled("monitor")) { State.Forget(); return; }
        var (url, state, list) = (Url, State, watching);
        // Task.Run because HttpClient can look for a proxy before its first await.
        var (summary, monitors) = await Task.Run(async () =>
        {
            var answer = MonitorCore.ParseSummary((await MonitorClient.Get(url + "/api/summary")).Body);
            return (answer, answer != null && list ? MonitorCore.ParseMonitors((await MonitorClient.Get(url + "/api/monitors")).Body) : null);
        });
        if (state != State) return;   // the address changed meanwhile

        var news = state.Apply(summary);
        if (summary != null)
        {
            Answered = DateTime.Now;
            if (list) Monitors = monitors;
        }
        Changed();
        var notch = NotchWindow.Shared;
        // Not visible means it is hidden over a fullscreen app, as asked in Settings.
        if (news.Count == 0 || !OpenOnDown || WidgetStore.SchoolMode || notch.Expanded || !notch.IsVisible) return;
        notch.Selected = Widget.Monitor.Id;
        notch.Peek();
    }

    void Changed()
    {
        Version++;
        Ui.Changed();
    }
}

sealed class MonitorView : DockPanel
{
    readonly TextBlock headline = Ui.Label("", 15, bold: true);
    readonly Button refresh;
    readonly StackPanel rows = new();
    int shown = -1;

    public static FrameworkElement? Indicator()
    {
        var state = MonitorModel.Shared.State;
        FrameworkElement mark;
        string text;
        if (state.Silent)
        {
            mark = Ui.Icon(G.Warning, 12, Ui.Secondary);
            text = "Vigía isn't answering";
        }
        else if (state.Last is { Down.Count: > 0 } last)
        {
            mark = Ui.Row(4, Ui.Icon(G.Warning, 12, Ui.Red), Ui.Label(last.Down.Count.ToString(), 11, Ui.Red, bold: true));
            text = MonitorCore.Headline(last);
        }
        else return null;
        AutomationProperties.SetName(mark, text);
        return mark;
    }

    public MonitorView()
    {
        var model = MonitorModel.Shared;
        refresh = Ui.IconButton(G.Refresh, "Refresh", model.Refresh, 12);
        var open = Ui.TextButton("Open Vigía", () => Open(model.Url), "Open the full panel in the browser");
        var top = new DockPanel { Margin = new Thickness(0, 0, 0, 6) };
        var buttons = Ui.Row(6, open, refresh);
        SetDock(buttons, Dock.Right);
        top.Children.Add(buttons);
        top.Children.Add(headline);
        SetDock(top, Dock.Top);
        Children.Add(top);
        Children.Add(new ScrollViewer { Content = rows, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });

        IsVisibleChanged += (_, _) => { model.Watch(IsVisible); Update(); };
        Ui.Refresh += Update;
        Update();
    }

    static void Open(string url)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (System.ComponentModel.Win32Exception) { }   // no browser set
    }

    void Update()
    {
        var model = MonitorModel.Shared;
        // Other widgets raise Refresh many times a second; rebuilding then would drop tooltips.
        if (!IsVisible || shown == model.Version) return;
        shown = model.Version;
        refresh.IsEnabled = !model.IsRunning;
        rows.Children.Clear();

        var last = model.State.Last;
        var failing = model.State.Failures > 0;
        headline.Text = failing ? "Vigía isn't answering" : last == null ? "Checking…" : MonitorCore.Headline(last);
        headline.Foreground = failing ? Ui.Orange : last?.Down.Count > 0 ? Ui.Red : last?.Unknown > 0 ? Ui.Yellow : Brushes.White;
        // What was last seen stays, faded, so it isn't taken for the present.
        rows.Opacity = failing ? 0.6 : 1;
        if (failing)
            Note(last != null && model.Answered is DateTime at
                ? $"Tried {model.Url}. Last answer at {at:t}: {MonitorCore.Headline(last)}."
                : $"Tried {model.Url}. You can change the address in Settings.");
        if (last == null) return;

        foreach (var down in last.Down) rows.Children.Add(DownRow(down));
        if (model.Monitors is not { } all)
        {
            if (!failing) Note(model.IsRunning ? "Loading the rest…" : "Couldn't load the rest.");
            return;
        }
        var downIds = last.Down.Select(d => d.Id).ToHashSet();
        var rest = new UniformGrid { Columns = 2, Margin = new Thickness(0, 4, 0, 0) };
        foreach (var monitor in all.Where(m => !downIds.Contains(m.Id)).OrderBy(m => !m.Enabled)) rest.Children.Add(Cell(monitor));
        rows.Children.Add(rest);
    }

    void Note(string text)
    {
        var note = Ui.Label(text, 12, Ui.Secondary);
        note.TextWrapping = TextWrapping.Wrap;
        note.Margin = new Thickness(0, 0, 0, 4);
        rows.Children.Add(note);
    }

    static Ellipse Dot(Brush color) => new() { Width = 7, Height = 7, Fill = color, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center };

    static FrameworkElement DownRow(DownMonitor down)
    {
        var top = new DockPanel();
        var since = Ui.Label(down.Since is long at ? $"down for {MonitorCore.Duration(DateTimeOffset.Now.ToUnixTimeMilliseconds() - at)}" : "down", 11, Ui.Secondary);
        since.Margin = new Thickness(8, 0, 14, 0);
        SetDock(since, Dock.Right);
        top.Children.Add(since);
        top.Children.Add(Dot(Ui.Red));
        top.Children.Add(Ui.Label(down.Name, 13, bold: true));
        var row = new StackPanel { Margin = new Thickness(0, 0, 0, 6), Children = { top } };
        if (down.Message != "")
        {
            var message = Ui.Label(down.Message, 12, Ui.Secondary);
            message.TextWrapping = TextWrapping.Wrap;
            message.Margin = new Thickness(15, 0, 8, 0);
            row.Children.Add(message);
        }
        return row;
    }

    static FrameworkElement Cell(MonitorRow monitor)
    {
        // The last status Vigía got is too old to go by.
        var (color, word) = !monitor.Enabled ? (Ui.Selected, "Paused") : monitor.Stale == true ? (Ui.Yellow, "Couldn't be checked") : monitor.Status switch
        {
            "up" => (Ui.Green, "Up"), "down" => (Ui.Red, "Down"), _ => (Ui.Secondary, "Not checked yet"),
        };
        var name = Ui.Label(monitor.Name, 12);
        name.MaxWidth = 150;
        var detail = Ui.Label(monitor.Enabled && monitor.Stale != true && monitor.Message != "" ? monitor.Message : word, 11, Ui.Secondary);
        detail.Margin = new Thickness(6, 0, 12, 0);
        var tip = $"{monitor.Name}: {word}" + (monitor.Message != "" ? $"\n{monitor.Message}" : "") + (monitor.LastMs is double ms ? $"\n{ms:0} ms" : "");
        // The background makes the gaps between the texts show the tooltip too.
        var cell = new DockPanel { Height = 20, Background = Brushes.Transparent, ToolTip = tip, Children = { Dot(color), name, detail } };
        AutomationProperties.SetName(cell, tip);
        return cell;
    }

    /// This widget's page in Settings.
    public static FrameworkElement Settings()
    {
        var model = MonitorModel.Shared;
        var result = SettingsWindow.Note("");
        var box = new TextBox { Text = model.Url };
        AutomationProperties.SetName(box, "Address");

        // Saved when done typing, not on every key, so half an address is never contacted.
        bool Save()
        {
            var text = box.Text.Trim();
            var url = text == "" ? MonitorCore.DefaultUrl : MonitorCore.NormalizeUrl(text);
            if (url == null)
            {
                result.Text = "Use an address that starts with http:// or https://.";
                return false;
            }
            box.Text = url;
            if (url == model.Url && text != "") return true;
            result.Text = "";
            model.SetUrl(text == "" ? "" : url);
            return true;
        }
        box.LostKeyboardFocus += (_, _) => Save();

        Button test = null!;
        async void Test()
        {
            if (!test.IsEnabled || !Save()) return;
            test.IsEnabled = false;
            result.Text = "Looking…";
            var url = model.Url;
            var (found, text) = await Task.Run(() => MonitorClient.Test(url));
            result.Text = text;
            test.IsEnabled = true;
            // The next poll may be minutes away.
            if (found) model.Refresh();
        }
        test = Ui.TextButton("Test", Test);
        test.Margin = new Thickness(8, 0, 0, 0);
        box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Test(); };
        SetDock(test, Dock.Right);

        return SettingsWindow.Section("Vigía",
            SettingsWindow.Note("Shows the state of your Vigía server in the notch. The Monitor tab appears once Vigía answers or you set an address."),
            new TextBlock { Text = "Address" },
            new DockPanel { Children = { test, box } },
            result,
            SettingsWindow.Check("Open the notch when something goes down", model.OpenOnDown, on => model.OpenOnDown = on));
    }
}
