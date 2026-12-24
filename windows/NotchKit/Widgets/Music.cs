using System;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Windows.Media.Control;
using Windows.Storage.Streams;

namespace NotchKit;

/// Whatever Windows shows in its media flyout: Spotify, a browser tab, Media Player… through the system media session,
/// so no player needs a plugin and nothing is polled.
// ponytail: no volume slider. The session API has none; a per-app slider needs Core Audio's session COM interfaces.
sealed class MusicModel
{
    public static readonly MusicModel Shared = new();

    public bool HasSession { get; private set; }
    public string Title { get; private set; } = "";
    public string Artist { get; private set; } = "";
    public string Source { get; private set; } = "";
    public bool IsPlaying { get; private set; }
    public BitmapImage? Artwork { get; private set; }

    /// The song's length in seconds; null when the player doesn't say.
    public double? Duration => Timeline() is { } t && t.EndTime > t.StartTime ? (t.EndTime - t.StartTime).TotalSeconds : null;

    /// Seconds into the song. Players report it only now and then, so the time since is added.
    public double Position
    {
        get
        {
            if (Timeline() is not { } timeline) return 0;
            var since = IsPlaying ? DateTimeOffset.Now - timeline.LastUpdatedTime : TimeSpan.Zero;
            var position = timeline.Position - timeline.StartTime;
            // Some players never fill in when they last reported.
            return (since > TimeSpan.Zero && since < timeline.EndTime ? position + since : position).TotalSeconds;
        }
    }

    GlobalSystemMediaTransportControlsSessionTimelineProperties? Timeline()
    {
        try { return session?.GetTimelineProperties(); }
        catch (Exception) { return null; }   // the player quit
    }

    GlobalSystemMediaTransportControlsSessionManager? manager;
    GlobalSystemMediaTransportControlsSession? session;
    string artworkFor = "";
    bool started;

    public async void Start()
    {
        if (started) return;
        started = true;
        try { manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync(); }
        catch (Exception) { return; }
        // The session events arrive on a thread-pool thread.
        manager.CurrentSessionChanged += (_, _) => OnUi(Attach);
        Attach();
    }

    static void OnUi(Action action) => Application.Current.Dispatcher.InvokeAsync(action);

    void Attach()
    {
        if (session != null)
        {
            session.MediaPropertiesChanged -= Changed;
            session.PlaybackInfoChanged -= Changed;
        }
        session = manager?.GetCurrentSession();
        if (session != null)
        {
            session.MediaPropertiesChanged += Changed;
            session.PlaybackInfoChanged += Changed;
        }
        _ = Refresh();
    }

    void Changed<T>(GlobalSystemMediaTransportControlsSession sender, T args) => OnUi(() => _ = Refresh());

    async Task Refresh()
    {
        var current = session;
        HasSession = current != null;
        if (current != null)
        {
            try
            {
                IsPlaying = current.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
                Source = AppName(current.SourceAppUserModelId);
                var properties = await current.TryGetMediaPropertiesAsync();
                Title = properties.Title ?? "";
                Artist = properties.Artist ?? "";
                var key = Source + Title + Artist;
                if (key != artworkFor)
                {
                    artworkFor = key;
                    Artwork = properties.Thumbnail == null ? null : await Load(properties.Thumbnail);
                }
            }
            catch (Exception) { }   // the player quit while being read
        }
        Ui.Changed();
    }

    static async Task<BitmapImage> Load(IRandomAccessStreamReference reference)
    {
        using var stream = await reference.OpenReadAsync();
        var memory = new MemoryStream();
        await stream.AsStreamForRead().CopyToAsync(memory);
        memory.Position = 0;
        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.StreamSource = memory;
        image.EndInit();
        image.Freeze();
        return image;
    }

    /// "Spotify.exe" or "SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify" → "Spotify".
    static string AppName(string id)
    {
        var name = id.Split('!').Last();
        if (name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) name = name[..^4];
        return name.Split('.').Last();
    }

    public async void Send(string command)
    {
        if (session is not { } current) return;
        try
        {
            _ = command switch
            {
                "playpause" => await current.TryTogglePlayPauseAsync(),
                "next" => await current.TrySkipNextAsync(),
                _ => await current.TrySkipPreviousAsync(),
            };
        }
        catch (Exception) { }
    }
}

/// The words of the song on show, fetched only while the Music tab is open.
sealed class LyricsModel
{
    public static readonly LyricsModel Shared = new();
    static readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(15) };

    public static bool Enabled
    {
        get => Prefs.Get("showLyrics", true);
        set => Prefs.Set("showLyrics", value);
    }

    public SongLyrics? Current { get; private set; }
    /// Shown in place of the lyrics when there are none.
    public string Note { get; private set; } = "";
    (string, string) song;

    public async void Load(string title, string artist)
    {
        if (song == (title, artist)) return;
        var wanted = song = (title, artist);
        Current = null;
        Note = title.Length == 0 ? "" : "Looking for lyrics…";
        Ui.Changed();
        if (title.Length == 0) return;
        // Skipping through songs asks only for the last one, and the new song's length arrives just after its title.
        await Task.Delay(700);
        if (song != wanted) return;
        try
        {
            var json = await http.GetStringAsync(Lyrics.Url(title, artist));
            if (song != wanted) return;
            Current = Lyrics.Pick(json, MusicModel.Shared.Duration);
            Note = "No lyrics found";
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException)
        {
            if (song != wanted) return;
            Note = "Couldn't reach lrclib.net";
        }
        Ui.Changed();
    }

    /// Lets the next look at the tab try again after a failed request.
    public void Retry() { if (Current == null) song = default; }
}

/// The lyrics, gliding along with the song when they are timed; otherwise plain text to scroll.
sealed class LyricsView : Grid
{
    /// ScrollViewer's own offset can't be animated, so this one is, and passes it on.
    static readonly DependencyProperty OffsetProperty = DependencyProperty.Register("Offset", typeof(double), typeof(LyricsView),
        new PropertyMetadata(0.0, (view, e) => ((LyricsView)view).scroll.ScrollToVerticalOffset((double)e.NewValue)));

    readonly StackPanel lines = new();
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
    readonly TextBlock note = Ui.Label("", 12, Ui.Secondary);
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    (SongLyrics? Lyrics, double Size, bool Blur) shown;
    int current;

    public LyricsView()
    {
        scroll.Content = lines;
        note.HorizontalAlignment = HorizontalAlignment.Center;
        Children.Add(scroll);
        Children.Add(note);
        timer.Tick += (_, _) => Follow(true);
        IsVisibleChanged += (_, _) =>
        {
            timer.IsEnabled = IsVisible;
            if (IsVisible) LyricsModel.Shared.Retry();
            Update();
        };
        // The first and last lines can reach the middle too.
        scroll.SizeChanged += (_, _) => { Pad(); current = -2; Follow(false); };
        Ui.Refresh += Update;
    }

    void Pad() => lines.Margin = shown.Lyrics is { Synced: true } ? new Thickness(0, scroll.ActualHeight / 2, 0, scroll.ActualHeight / 2) : default;

    void Update()
    {
        if (!IsVisible) return;
        var music = MusicModel.Shared;
        var model = LyricsModel.Shared;
        model.Load(music.Title, music.Artist);
        note.Text = model.Current == null ? model.Note : "";
        var wanted = (model.Current, MusicLook.LyricsSize, MusicLook.BlurLyrics);
        if (wanted == shown) return;
        shown = wanted;
        current = -2;
        lines.Children.Clear();
        foreach (var line in shown.Lyrics?.Lines ?? [])
            lines.Children.Add(new TextBlock
            {
                Text = line.Text, FontSize = shown.Size, FontWeight = shown.Lyrics!.Synced ? FontWeights.Bold : FontWeights.Normal,
                TextWrapping = TextWrapping.Wrap, Foreground = Brushes.White, Padding = new Thickness(0, 4, 0, 4),
            });
        Pad();
        BeginAnimation(OffsetProperty, null);
        scroll.ScrollToTop();
        Follow(false);
    }

    void Follow(bool glide)
    {
        if (shown.Lyrics is not { Synced: true } lyrics) return;
        var index = Lyrics.Index(lyrics.Lines, MusicModel.Shared.Position);
        if (index == current) return;
        current = index;
        var time = TimeSpan.FromSeconds(glide && SystemParameters.ClientAreaAnimation ? 0.7 : 0);
        var ease = new QuinticEase { EasingMode = EasingMode.EaseOut };
        for (var i = 0; i < lines.Children.Count; i++) Focus((TextBlock)lines.Children[i], Math.Abs(i - index), time, ease);
        UpdateLayout();
        var line = (FrameworkElement)lines.Children[Math.Max(index, 0)];
        var middle = line.TranslatePoint(new Point(0, line.ActualHeight / 2), scroll).Y + scroll.VerticalOffset;
        var target = Math.Max(0, middle - scroll.ViewportHeight / 2);
        BeginAnimation(OffsetProperty, new DoubleAnimation(scroll.VerticalOffset, target, time) { EasingFunction = ease });
    }

    /// The line being sung is sharp and white; the others are dimmer and out of focus, more so further away.
    void Focus(TextBlock line, int distance, TimeSpan time, IEasingFunction ease)
    {
        line.BeginAnimation(OpacityProperty, new DoubleAnimation(distance == 0 ? 1 : 0.6, time) { EasingFunction = ease });
        // Only the lines around the current one can be seen, and blurring is the costly part.
        if (!shown.Blur || distance is 0 or > 8) line.Effect = null;
        else if (line.Effect is BlurEffect blur) blur.Radius = distance == 1 ? 2.5 : 5;
        else line.Effect = new BlurEffect { Radius = distance == 1 ? 2.5 : 5 };
    }
}

sealed class MusicView : Grid
{
    readonly Border artwork = new() { Width = 96, Height = 96, CornerRadius = new CornerRadius(10), Background = Ui.Faint };
    readonly TextBlock placeholder = Ui.Icon(G.Music, 30, Ui.Secondary);
    readonly TextBlock title = Ui.Label("", 15, bold: true);
    readonly TextBlock subtitle = Ui.Label("", 13, Ui.Secondary);
    readonly Button play;
    readonly DockPanel playing = new(), details = new() { Margin = new Thickness(16, 0, 0, 0) };
    readonly LyricsView lyrics = new() { Margin = new Thickness(16, 0, 0, 0) };
    readonly FrameworkElement idle = Ui.EmptyHint(G.Music, "Nothing playing", "Play something in Spotify, a browser or any media app to control it from here.");

    public MusicView()
    {
        MusicModel.Shared.Start();
        var model = MusicModel.Shared;
        artwork.Child = placeholder;
        DockPanel.SetDock(artwork, Dock.Left);
        play = Control(G.Play, "Play", 22, () => model.Send("playpause"));
        var text = Ui.Column(2, title, subtitle);
        DockPanel.SetDock(text, Dock.Top);
        details.Children.Add(text);
        var controls = Ui.Row(6, Control(G.Previous, "Previous", 16, () => model.Send("previous")), play, Control(G.Next, "Next", 16, () => model.Send("next")));
        controls.VerticalAlignment = VerticalAlignment.Bottom;
        details.Children.Add(controls);
        playing.Children.Add(artwork);
        DockPanel.SetDock(details, Dock.Left);
        playing.Children.Add(details);
        playing.Children.Add(lyrics);
        Children.Add(playing);
        Children.Add(idle);
        Ui.Refresh += Update;
        Update();
    }

    static Button Control(string glyph, string label, double size, Action action)
    {
        var button = Ui.IconButton(glyph, label, action, size);
        button.Width = 44;
        button.Height = 38;
        return button;
    }

    void Update()
    {
        var model = MusicModel.Shared;
        playing.Visibility = model.HasSession ? Visibility.Visible : Visibility.Collapsed;
        idle.Visibility = model.HasSession ? Visibility.Collapsed : Visibility.Visible;
        // With lyrics off, the title gets the whole width back.
        lyrics.Visibility = LyricsModel.Enabled ? Visibility.Visible : Visibility.Collapsed;
        details.Width = LyricsModel.Enabled ? 170 : 440;
        title.ToolTip = model.Title;
        title.Text = model.Title.Length == 0 ? "Nothing playing" : model.Title;
        subtitle.Text = string.Join(" · ", new[] { model.Artist, model.Source }.Where(s => s.Length > 0));
        artwork.Background = model.Artwork != null ? new ImageBrush(model.Artwork) { Stretch = Stretch.UniformToFill } : Ui.Faint;
        placeholder.Visibility = model.Artwork != null ? Visibility.Collapsed : Visibility.Visible;
        ((TextBlock)play.Content).Text = model.IsPlaying ? G.Pause : G.Play;
        play.ToolTip = model.IsPlaying ? "Pause" : "Play";
        System.Windows.Automation.AutomationProperties.SetName(play, model.IsPlaying ? "Pause" : "Play");
    }
}
