using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

namespace NotchKit;

/// How much of the Claude and Codex subscriptions is used up. Each CLI is asked for its own numbers, so NotchKit
/// never reads their logins, and asking uses none of the limits.
sealed class LimitsModel
{
    public static readonly LimitsModel Shared = new();

    /// The last good numbers stay on show when a later check fails. `Limits` is empty until the first answer.
    public sealed class Provider(string name, string tool, Func<string, Task<LimitsAnswer>> ask)
    {
        public string Name => name;
        public List<Limit> Limits { get; private set; } = [];
        public string? Error { get; private set; }
        /// The CLI is too old to ask for free; not asked again until NotchKit restarts.
        bool outdated;

        public async Task Refresh()
        {
            if (outdated) return;
            if (Tool.Find(tool) is not string path)
            {
                Limits = [];
                Error = $"{name} isn't installed.";
                return;
            }
            var answer = await ask(path);
            Error = answer.Error;
            outdated = answer.Outdated;
            if (answer.Error == null) Limits = answer.Limits;
        }
    }

    public Provider[] Providers { get; } = [new("Claude", "claude", AskClaude), new("Codex", "codex", AskCodex)];
    public bool IsRunning { get; private set; }
    public DateTime? Updated { get; private set; }

    public async void Refresh()
    {
        if (IsRunning) return;
        IsRunning = true;
        Ui.Changed();
        await Task.WhenAll(Providers.Select(p => p.Refresh()));
        Updated = DateTime.Now;
        IsRunning = false;
        Ui.Changed();
    }

    static async Task<LimitsAnswer> AskClaude(string tool)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var result = await Tool.Run(tool, LimitsApi.ClaudeArguments, cancel: timeout.Token);
        return LimitsApi.Claude(result.Output) ?? new([], Tool.LastError(result, "Claude Code didn't answer."));
    }

    static async Task<LimitsAnswer> AskCodex(string tool)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        LimitsAnswer? answer = null;
        var result = await Tool.Run(tool, ["app-server"], cancel: timeout.Token, input: LimitsApi.CodexRequest,
                                    answered: line => (answer = LimitsApi.Codex(line)) != null);
        return answer ?? new([], Tool.LastError(result, "Codex didn't answer."));
    }
}

sealed class LimitsView : Grid
{
    readonly StackPanel[] columns;
    readonly Button refresh;

    public LimitsView()
    {
        var model = LimitsModel.Shared;
        columns = model.Providers.Select(_ => new StackPanel()).ToArray();
        for (var i = 0; i < columns.Length; i++)
        {
            ColumnDefinitions.Add(new ColumnDefinition());
            var scroll = new ScrollViewer { Content = columns[i], VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(i == 0 ? 0 : 14, 0, i == 0 ? 14 : 0, 0) };
            SetColumn(scroll, i);
            Children.Add(scroll);
        }
        refresh = Ui.IconButton(G.Refresh, "Refresh", model.Refresh, 12);
        refresh.HorizontalAlignment = HorizontalAlignment.Right;
        refresh.VerticalAlignment = VerticalAlignment.Top;
        refresh.Padding = new Thickness(3);
        SetColumn(refresh, columns.Length - 1);
        Children.Add(refresh);

        // Only while on show: opening the tab checks (at most once a minute), and it keeps checking until it closes.
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(1) };
        timer.Tick += (_, _) => model.Refresh();
        IsVisibleChanged += (_, _) =>
        {
            timer.IsEnabled = IsVisible;
            if (IsVisible && !(DateTime.Now - model.Updated < timer.Interval)) model.Refresh();
        };
        Ui.Refresh += Update;
        Update();
    }

    void Update()
    {
        var model = LimitsModel.Shared;
        refresh.IsEnabled = !model.IsRunning;
        refresh.ToolTip = model.Updated is DateTime at ? $"Refresh (updated {at:t})" : "Refresh";
        for (var i = 0; i < columns.Length; i++)
        {
            var provider = model.Providers[i];
            var rows = columns[i].Children;
            rows.Clear();
            rows.Add(Ui.Label(provider.Name, 13, bold: true));
            foreach (var limit in provider.Limits) rows.Add(Row(limit));
            var note = provider.Error ?? (provider.Limits.Count > 0 ? null : model.IsRunning ? "Checking…" : "No limits reported.");
            if (note == null) continue;
            var label = Ui.Label(note, 12, provider.Error != null ? Ui.Orange : Ui.Secondary);
            label.TextWrapping = TextWrapping.Wrap;
            label.Margin = new Thickness(0, 6, 0, 0);
            rows.Add(label);
        }
    }

    static FrameworkElement Row(Limit limit)
    {
        var used = Math.Clamp(limit.Used, 0, 100);
        var text = new DockPanel();
        var detail = Ui.Label($"{limit.Used:0}% used" + (limit.Resets.Length > 0 ? $" · resets {limit.Resets}" : ""), 11, Ui.Secondary);
        DockPanel.SetDock(detail, Dock.Right);
        text.Children.Add(detail);
        text.Children.Add(Ui.Label(limit.Name, 12));

        var bar = new Grid { Height = 4, Margin = new Thickness(0, 3, 0, 0) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(used, GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(100 - used, GridUnitType.Star) });
        var track = new Border { Background = Ui.Selected, CornerRadius = new CornerRadius(2) };
        SetColumnSpan(track, 2);
        bar.Children.Add(track);
        bar.Children.Add(new Border { Background = used >= 90 ? Ui.Red : used >= 75 ? Ui.Orange : Brushes.White, CornerRadius = new CornerRadius(2) });

        return new StackPanel { Margin = new Thickness(0, 8, 0, 0), Children = { text, bar } };
    }
}
