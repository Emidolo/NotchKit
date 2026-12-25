using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using Path = System.IO.Path;

namespace NotchKit;

/// Records the microphone with ffmpeg and turns it into text with ffmpeg's whisper filter, all on this PC.
sealed class DictationModel
{
    /// Marks what NotchKit itself puts on the clipboard, so Typer and YouTube don't take it for something the user copied.
    public const string ClipboardMark = "NotchKit.Own";
    static readonly string models = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NotchKit", "models");
    static readonly string recordings = Path.Combine(Path.GetTempPath(), "NotchKit-dictation");
    static readonly HttpClient http = new();

    public static readonly DictationModel Shared = new();
    /// Adds text to the study notes; false when it couldn't. The button is hidden while this is null.
    public static Func<string, bool>? SaveNote = null;

    public enum Steps { Idle, Starting, Recording, Transcribing }
    public enum Needs { Nothing, Checking, Ffmpeg, Filter, Model, Microphone }

    public Steps Step { get; private set; }
    /// The microphone is, or is about to be, open.
    public bool Recording => Step is Steps.Starting or Steps.Recording;
    public double Elapsed { get; private set; }
    /// The last dictation, with the user's edits.
    public string Text = "";
    public string? Message { get; private set; }
    public bool Failed { get; private set; }

    public string? Ffmpeg { get; private set; }
    bool? whisper;
    string? probed;
    Task check = Task.CompletedTask;
    public List<DictationCore.Microphone> Microphones { get; private set; } = [];
    public DictationCore.Microphone? Microphone => Microphones.FirstOrDefault(m => m.Id == Prefs.Get("dictationMicrophone", "")) ?? Microphones.FirstOrDefault();

    public DictationCore.Model Model => DictationCore.Models.FirstOrDefault(m => m.Id == Prefs.Get("dictationModel", "base")) ?? DictationCore.Models[0];
    public string Language => Prefs.Get("dictationLanguage", "auto");
    public static bool TypeAtCursor => Prefs.Get("dictationType", false);
    public void Choose(string setting, string value) { Prefs.Set(setting, value); Ui.Changed(); }

    public DictationCore.Model? Downloading { get; private set; }
    public double Progress { get; private set; }
    public string? DownloadError { get; private set; }
    CancellationTokenSource? download;

    CancellationTokenSource? cancel;
    Process? running;
    string? wav;

    DictationModel()
    {
        // Left behind only if NotchKit was killed.
        try
        {
            if (Directory.Exists(recordings)) Directory.Delete(recordings, true);
            if (Directory.Exists(models)) foreach (var part in Directory.GetFiles(models, "*.part")) File.Delete(part);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        Application.Current.Exit += (_, _) => Quit();
        // Switched off in Settings: its red dot is gone from the notch, so the microphone must be too.
        Ui.Refresh += () => { if (Recording && !WidgetStore.IsEnabled(Widget.Dictation.Id)) Cancel(); };
    }

    void Quit()
    {
        try
        {
            running?.Kill(true);
            running?.WaitForExit(2000);
        }
        catch (Exception e) when (e is InvalidOperationException or Win32Exception) { }
        Delete(wav);
    }

    static void Delete(string? file)
    {
        try { if (file != null) File.Delete(file); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    // MARK: What is there

    public static bool Installed(DictationCore.Model model) => new FileInfo(Path.Combine(models, model.File)) is { Exists: true } file && file.Length == model.Bytes;

    public Needs Missing => Ffmpeg == null ? (probed == null ? Needs.Checking : Needs.Ffmpeg) : whisper == null ? Needs.Checking : whisper == false ? Needs.Filter
        : !Installed(Model) ? Needs.Model : Microphones.Count == 0 ? Needs.Microphone : Needs.Nothing;

    /// Looks at ffmpeg again if it changed, and at the microphones if asked. Listing them doesn't open them.
    public Task Check(bool microphones) => check.IsCompleted ? check = CheckNow(microphones) : check;

    async Task CheckNow(bool microphones)
    {
        var path = Tool.Find("ffmpeg");
        var stamp = path == null ? "none" : path + File.GetLastWriteTimeUtc(path).Ticks;
        if (stamp != probed)
        {
            (Ffmpeg, whisper, probed) = (path, null, stamp);
            if (path != null) whisper = DictationCore.HasWhisper((await Tool.Run(path, DictationCore.ProbeArguments)).Output);
            microphones = true;
            Ui.Changed();
        }
        if (whisper != true || !microphones) return;
        var found = DictationCore.Microphones((await Tool.Run(path!, DictationCore.ListArguments)).Error);
        if (found.SequenceEqual(Microphones)) return;
        Microphones = found;
        Ui.Changed();
    }

    // MARK: Dictating

    /// The microphone button, and the shortcut. Does nothing while the last dictation is still being transcribed.
    public void Toggle()
    {
        if (Step == Steps.Idle) Start();
        else if (Recording) Stop();
    }

    async void Start()
    {
        var window = GetForegroundWindow();
        cancel = new CancellationTokenSource();
        (Step, Elapsed, Message, Failed) = (Steps.Starting, 0, null, false);
        Ui.Changed();
        var show = true;
        try { show = !await Dictate(window, cancel.Token); }
        catch (OperationCanceledException) { show = false; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception or InvalidOperationException) { Fail(e.Message); }
        finally
        {
            Delete(wav);
            wav = null;
            Step = Steps.Idle;
            Ui.Changed();
        }
        if (!show || NotchWindow.Shared.Expanded) return;
        NotchWindow.Shared.Selected = Widget.Dictation.Id;
        NotchWindow.Shared.Peek();
    }

    /// One dictation from start to end. True when the text was typed, so there is nothing to show.
    async Task<bool> Dictate(IntPtr window, CancellationToken token)
    {
        await Check(Microphones.Count == 0);
        token.ThrowIfCancellationRequested();
        if (Missing != Needs.Nothing) return false;   // the panel says what
        var (model, language, ffmpeg) = (Model, Language, Ffmpeg!);

        Directory.CreateDirectory(recordings);
        wav = Path.Combine(recordings, Guid.NewGuid() + ".wav");
        var (status, _, error) = await Run(ffmpeg, DictationCore.RecordArguments(DictationCore.MicrophoneInput(Microphone!.Id), wav), recordings, token, line =>
        {
            if (Formats.ProgressSeconds(line) is not double seconds || seconds <= 0) return;
            (Step, Elapsed) = (Steps.Recording, seconds);
            Ui.Changed();
        });
        Step = Steps.Transcribing;
        Ui.Changed();

        // A microphone unplugged halfway still leaves what was said until then.
        var sound = DictationCore.Listen(File.Exists(wav) ? await File.ReadAllBytesAsync(wav, token) : []);
        if (sound == DictationCore.Sound.TooShort)
            Fail(status == 0 ? "That was too short."
                : "Couldn't open the microphone. It may be in use, or blocked in Windows. " + error.Split('\n')[^1].Trim());
        else if (sound == DictationCore.Sound.Silent) Fail("The microphone gave only silence. Is it muted?");
        else if (DictationCore.Clean(await Transcribe(ffmpeg, wav, model, language, token)) is var text && text == "") Fail("No speech heard.");
        else
        {
            Text = text;
            return await Deliver(text, window);
        }
        return false;
    }

    void Fail(string message) => (Message, Failed) = (message, true);

    async Task<string> Transcribe(string ffmpeg, string file, DictationCore.Model model, string language, CancellationToken token)
    {
        var result = await Run(ffmpeg, DictationCore.TranscribeArguments(file, model, language, gpu: true), models, token);
        // Without a usable GPU whisper takes the CPU by itself; a graphics driver that fails halfway needs this.
        if (result.Status != 0) result = await Run(ffmpeg, DictationCore.TranscribeArguments(file, model, language, gpu: false), models, token);
        return result.Status == 0 ? result.Output : throw new IOException(Tool.LastError(result, "ffmpeg couldn't transcribe this."));
    }

    /// Asks ffmpeg to finish the file; the rest happens in Start.
    async void Stop()
    {
        if (running is not Process process) { Cancel(); return; }
        try
        {
            process.StandardInput.Write("q");
            process.StandardInput.Flush();
            await Task.Delay(4000);
            if (process == running && Recording) process.Kill(true);   // stuck on a dead microphone
        }
        catch (Exception e) when (e is IOException or InvalidOperationException or Win32Exception) { }   // it already ended
    }

    public void Cancel() => cancel?.Cancel();

    /// Like Tool.Run, but in a chosen folder, with stdin left open for the "q", and tied to NotchKit's own life.
    async Task<ToolResult> Run(string ffmpeg, IEnumerable<string> arguments, string directory, CancellationToken token, Action<string>? onLine = null)
    {
        token.ThrowIfCancellationRequested();
        var info = new ProcessStartInfo(ffmpeg, arguments)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = directory,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
        };
        using var process = Process.Start(info)!;
        AssignProcessToJobObject(job, process.Handle);
        running = process;
        try
        {
            using var registration = token.Register(() => { try { process.Kill(true); } catch (Exception e) when (e is InvalidOperationException or Win32Exception) { } });
            var errors = process.StandardError.ReadToEndAsync();
            var output = new StringBuilder();
            while (await process.StandardOutput.ReadLineAsync() is string line)
                if (onLine != null) onLine(line); else output.Append(line).Append('\n');
            await process.WaitForExitAsync();
            token.ThrowIfCancellationRequested();
            return new(process.ExitCode, output.ToString(), (await errors).Trim());
        }
        finally { running = null; }
    }

    // MARK: Handing over the text

    /// True when it was typed into the window the dictation started from; otherwise it is on the clipboard.
    async Task<bool> Deliver(string text, IntPtr window)
    {
        GetWindowThreadProcessId(window, out var owner);
        var type = TypeAtCursor && window != IntPtr.Zero && owner != Environment.ProcessId;
        var before = type ? await Clip(Snapshot) : null;
        if (!await Copy(text)) return false;
        if (!type) return false;

        // The shortcut's own keys would turn Ctrl+V into something else.
        for (var i = 0; i < 40 && KeyHeld; i++) await Task.Delay(50);
        if (KeyHeld || GetForegroundWindow() != window)
        {
            Message = KeyHeld ? "Copied. Not typed, because a key was held down." : "Copied. Not typed, because another window is in front now.";
            return false;
        }
        var sequence = GetClipboardSequenceNumber();
        // ponytail: Windows drops keys sent to an app running as administrator (UIPI); the text is still in the panel.
        foreach (var (key, up) in new (byte, uint)[] { (0x11, 0), (0x56, 0), (0x56, 2), (0x11, 2) }) keybd_event(key, 0, up, IntPtr.Zero);
        Message = "Typed at the cursor.";
        // The app reads the clipboard in its own time. If somebody copied meanwhile, that stays.
        await Task.Delay(800);
        if (before != null && GetClipboardSequenceNumber() == sequence) await Clip(() => { Clipboard.SetDataObject(before, true); return true; });
        return true;
    }

    public async Task<bool> Copy(string text)
    {
        var data = Marked();
        data.SetText(text);
        var copied = await Clip(() => { Clipboard.SetDataObject(data, true); return true; });
        if (copied) (Message, Failed) = ("Copied.", false); else Fail("Another app is holding the clipboard. Try Copy again.");
        Ui.Changed();
        return copied;
    }

    public void Note()
    {
        if (SaveNote?.Invoke(Text) == true) (Message, Failed) = ("Saved to your notes.", false); else Fail("Couldn't save the note.");
        Ui.Changed();
    }

    static DataObject Marked()
    {
        var data = new DataObject();
        data.SetData(ClipboardMark, new MemoryStream([1]));
        return data;
    }

    /// The clipboard's text with its formatting, to put back later; null when it holds none.
    static DataObject? Snapshot()
    {
        if (!Clipboard.ContainsText()) return null;
        var data = Marked();
        foreach (var format in new[] { DataFormats.UnicodeText, DataFormats.Rtf, DataFormats.Html })
            if (Clipboard.GetData(format) is string text) data.SetData(format, text);
        return data;
    }

    /// Only one app can have the clipboard open, so it takes a few tries.
    static async Task<T?> Clip<T>(Func<T> use)
    {
        for (var attempt = 0; attempt < 5; attempt++)
        {
            try { return use(); }
            catch (ExternalException) { await Task.Delay(100); }
        }
        return default;
    }

    static bool KeyHeld => new[] { 0x10, 0x11, 0x12, 0x5B, 0x5C }.Any(key => (GetAsyncKeyState(key) & 0x8000) != 0);   // Shift, Ctrl, Alt, Win

    // MARK: Speech models

    public async void Download()
    {
        if (Downloading != null) return;
        var model = Model;
        var token = (download = new CancellationTokenSource()).Token;
        (Downloading, Progress, DownloadError) = (model, 0, null);
        Ui.Changed();
        var file = Path.Combine(models, model.File);
        var part = file + ".part";
        try
        {
            Directory.CreateDirectory(models);
            using var response = await http.GetAsync(model.Url, HttpCompletionOption.ResponseHeadersRead, token);
            response.EnsureSuccessStatusCode();
            using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var source = await response.Content.ReadAsStreamAsync(token))
            await using (var target = File.Create(part))
            {
                long done = 0;
                await DictationCore.Receive(source, TimeSpan.FromSeconds(30), async bytes =>
                {
                    hash.AppendData(bytes.Span);
                    await target.WriteAsync(bytes, token);
                    done += bytes.Length;
                    if ((double)done / model.Bytes is var now && now - Progress < 0.01) return;
                    Progress = now;
                    Ui.Changed();
                }, token);
            }
            if (!Convert.ToHexString(hash.GetHashAndReset()).Equals(model.Sha256, StringComparison.OrdinalIgnoreCase))
                throw new IOException("The download arrived damaged. Try again.");
            File.Move(part, file, true);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (OperationCanceledException) { DownloadError = DictationCore.Stalled; }   // HttpClient's own timeout
        catch (Exception e) when (e is HttpRequestException or IOException or UnauthorizedAccessException) { DownloadError = e.Message; }
        finally
        {
            Delete(part);
            Downloading = null;
            Ui.Changed();
        }
    }

    public void CancelDownload() => download?.Cancel();

    public void DeleteModel()
    {
        Delete(Path.Combine(models, Model.File));
        Ui.Changed();
    }

    // MARK: Windows

    /// Windows ends everything in this job when NotchKit goes, even in a crash, so ffmpeg can't be left listening.
    static readonly IntPtr job = MakeJob();

    static IntPtr MakeJob()
    {
        var handle = CreateJobObject(IntPtr.Zero, null);
        // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, all zero but LimitFlags (at 16) = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE.
        var limits = new byte[IntPtr.Size == 8 ? 144 : 112];
        BitConverter.TryWriteBytes(limits.AsSpan(16), 0x2000);
        SetInformationJobObject(handle, 9, limits, limits.Length);
        return handle;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr security, string? name);
    [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(IntPtr job, int kind, byte[] information, int length);
    [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int process);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
}

sealed class DictationView : DockPanel
{
    readonly Border circle = new() { Width = 60, Height = 60, CornerRadius = new CornerRadius(30) };
    readonly TextBlock glyph = Ui.Icon(G.Mic, 24), headline = Ui.Label("", 15, bold: true), detail = Ui.Label("", 12, Ui.Secondary);
    readonly Button toggle, cancel, copy, note;
    readonly ComboBox language;
    readonly TextBox text = new() { TextWrapping = TextWrapping.Wrap, AcceptsReturn = true, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(0, 6, 0, 6) };
    readonly DockPanel main = new() { Margin = new Thickness(14, 0, 0, 0) };

    readonly StackPanel setup;
    readonly TextBlock need = Ui.Label("", 14, bold: true), why = Ui.Label("", 12, Ui.Secondary);
    readonly ContentControl install = new() { HorizontalAlignment = HorizontalAlignment.Center };
    readonly FrameworkElement download;
    readonly Button again;

    /// The red dot and the time stay on the closed notch for as long as the microphone is open.
    public static FrameworkElement? Indicator()
    {
        var model = DictationModel.Shared;
        if (model.Recording)
        {
            var row = Ui.Row(5, new Ellipse { Width = 10, Height = 10, Fill = Ui.Red, VerticalAlignment = VerticalAlignment.Center },
                             Ui.Label(DictationCore.Time(model.Elapsed), 11, bold: true));
            AutomationProperties.SetName(row, "Recording");
            return row;
        }
        if (model.Step == DictationModel.Steps.Transcribing) return Ui.Icon(G.Mic, 12);
        return model.Downloading != null ? Ui.ProgressRing(model.Progress) : null;
    }

    public DictationView()
    {
        var model = DictationModel.Shared;
        circle.Child = glyph;
        // Not focusable, so a click leaves the cursor in the app the text is for.
        toggle = new Button { Content = circle, Padding = new Thickness(0), Background = Brushes.Transparent, BorderThickness = new Thickness(0), VerticalAlignment = VerticalAlignment.Center, Focusable = false };
        toggle.Click += (_, _) => model.Toggle();
        DockPanel.SetDock(toggle, Dock.Left);

        language = Ui.Picker("Language", v => model.Choose("dictationLanguage", v));
        language.ToolTip = "Language you speak. Choosing one works better than Auto for short phrases.";
        cancel = Ui.TextButton("Cancel", model.Cancel, "Throw this recording away");
        cancel.Focusable = false;
        copy = Ui.TextButton("Copy", async () => await model.Copy(text.Text));
        note = Ui.TextButton("Save as note", model.Note);
        text.TextChanged += (_, _) =>
        {
            model.Text = text.Text;
            copy.IsEnabled = note.IsEnabled = text.Text.Trim() != "";
        };
        AutomationProperties.SetName(text, "Dictated text");

        main.Children.Add(Bar(Dock.Top, headline, Ui.Row(6, cancel, language)));
        main.Children.Add(Bar(Dock.Bottom, detail, Ui.Row(6, copy, note)));
        main.Children.Add(text);

        why.TextWrapping = TextWrapping.Wrap;
        why.TextAlignment = TextAlignment.Center;
        download = ModelRow();
        again = Ui.TextButton("Look again", () => _ = model.Check(true));
        setup = Ui.Column(6, need, why, install, download, again);
        foreach (FrameworkElement child in setup.Children) child.HorizontalAlignment = HorizontalAlignment.Center;

        Children.Add(toggle);
        Children.Add(new Grid { Children = { main, setup } });
        IsVisibleChanged += (_, _) => { if (IsVisible) _ = model.Check(true); };
        Ui.Refresh += Update;
        Update();
    }

    static DockPanel Bar(Dock side, FrameworkElement left, FrameworkElement right)
    {
        var bar = new DockPanel();
        DockPanel.SetDock(bar, side);
        DockPanel.SetDock(right, Dock.Right);
        right.Margin = new Thickness(8, 0, 0, 0);
        bar.Children.Add(right);
        bar.Children.Add(left);
        return bar;
    }

    void Update()
    {
        var model = DictationModel.Shared;
        // ffmpeg may just have been installed.
        if (IsVisible && model.Missing is DictationModel.Needs.Ffmpeg or DictationModel.Needs.Filter) _ = model.Check(false);
        var ready = model.Step != DictationModel.Steps.Idle || model.Missing == DictationModel.Needs.Nothing;
        toggle.Visibility = main.Visibility = ready ? Visibility.Visible : Visibility.Collapsed;
        setup.Visibility = ready ? Visibility.Collapsed : Visibility.Visible;
        if (ready) UpdateMain(model); else UpdateSetup(model);
    }

    void UpdateMain(DictationModel model)
    {
        var busy = model.Step == DictationModel.Steps.Transcribing;
        circle.Background = model.Recording ? Ui.Red : Ui.Faint;
        glyph.Text = model.Recording ? G.Stop : G.Mic;
        toggle.IsEnabled = !busy;
        toggle.ToolTip = model.Recording ? "Stop and transcribe" : "Start dictating";
        AutomationProperties.SetName(toggle, (string)toggle.ToolTip);
        cancel.Visibility = model.Step == DictationModel.Steps.Idle ? Visibility.Collapsed : Visibility.Visible;
        language.Visibility = model.Step == DictationModel.Steps.Idle ? Visibility.Visible : Visibility.Collapsed;
        Ui.SetOptions(language, DictationCore.Languages, model.Language);
        note.Visibility = DictationModel.SaveNote == null ? Visibility.Collapsed : Visibility.Visible;
        if (text.Text != model.Text) text.Text = model.Text;
        copy.IsEnabled = note.IsEnabled = model.Text.Trim() != "";

        headline.Text = model.Step switch
        {
            DictationModel.Steps.Starting => "Starting…",
            DictationModel.Steps.Recording => $"Recording {DictationCore.Time(model.Elapsed)} of {DictationCore.Time(DictationCore.LimitSeconds)}",
            DictationModel.Steps.Transcribing => "Transcribing…",
            _ => "Dictation",
        };
        detail.Text = model.Recording ? model.Microphone?.Name ?? ""
            : busy ? "The first time can take a minute." : model.Message ?? "Click the microphone and speak. Nothing leaves this PC.";
        detail.ToolTip = detail.Text;
        detail.Foreground = model.Failed ? Ui.Red : Ui.Secondary;
    }

    void UpdateSetup(DictationModel model)
    {
        var missing = model.Missing;
        (need.Text, why.Text) = missing switch
        {
            DictationModel.Needs.Ffmpeg => ("Dictation needs ffmpeg", "It is free and does the listening on this PC. Nothing is sent anywhere."),
            DictationModel.Needs.Filter => ("This ffmpeg can't transcribe", $"{model.Ffmpeg} was built without whisper. Install the full build, version 8 or later."),
            DictationModel.Needs.Model => ("Dictation needs a speech model", "Downloaded once from Hugging Face. After that it works offline."),
            DictationModel.Needs.Microphone => ("No microphone found", "Connect one, or turn it on in Windows sound settings."),
            _ => ("Checking…", ""),
        };
        install.Content = missing is DictationModel.Needs.Ffmpeg or DictationModel.Needs.Filter ? ToolInstaller.Button("ffmpeg") : null;
        download.Visibility = missing == DictationModel.Needs.Model ? Visibility.Visible : Visibility.Collapsed;
        again.Visibility = missing == DictationModel.Needs.Microphone ? Visibility.Visible : Visibility.Collapsed;
    }

    /// Pick a model and download it. Its controls stay put while the progress moves, so Cancel can be clicked.
    static FrameworkElement ModelRow()
    {
        var model = DictationModel.Shared;
        var picker = Ui.Picker("Speech model", v => model.Choose("dictationModel", v));
        var button = Ui.TextButton("", () => { if (model.Downloading != null) model.CancelDownload(); else model.Download(); });
        var delete = Ui.TextButton("Delete", model.DeleteModel, "Frees the disk space. It can be downloaded again.");
        var bar = new ProgressBar { Width = 90, Height = 4, Maximum = 1, VerticalAlignment = VerticalAlignment.Center };
        var status = Ui.Label("", 12, Ui.Secondary);
        status.MaxWidth = 180;
        void Show()
        {
            var installed = DictationModel.Installed(model.Model);
            var busy = model.Downloading != null;
            Ui.SetOptions(picker, DictationCore.Models.Select(m => ($"{m.Label}, {m.Size}", m.Id)), model.Model.Id);
            picker.IsEnabled = !busy;
            button.Content = busy ? "Cancel" : $"Download ({model.Model.Size})";
            button.Visibility = busy || !installed ? Visibility.Visible : Visibility.Collapsed;
            delete.Visibility = installed && !busy && model.Step == DictationModel.Steps.Idle ? Visibility.Visible : Visibility.Collapsed;
            bar.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
            bar.Value = model.Progress;
            status.Text = busy ? $"{(int)(model.Progress * 100)}%" : model.DownloadError ?? "";
            status.ToolTip = model.DownloadError;
            status.Foreground = busy ? Ui.Secondary : Ui.Red;
        }
        var row = Ui.Row(6, picker, button, delete, bar, status);
        WhileLoaded(row, Show);
        return row;
    }

    /// Listens for changes only while on screen, because the Settings window is made anew each time.
    static void WhileLoaded(FrameworkElement element, Action show)
    {
        element.Loaded += (_, _) => { Ui.Refresh -= show; Ui.Refresh += show; show(); };
        element.Unloaded += (_, _) => Ui.Refresh -= show;
        show();
    }

    /// This widget's page in Settings.
    public static FrameworkElement Settings()
    {
        var model = DictationModel.Shared;
        var microphone = Ui.Picker("Microphone", v => model.Choose("dictationMicrophone", v));
        var none = SettingsWindow.Note("No microphone found, or ffmpeg isn't installed yet.");
        var language = Ui.Picker("Language", v => model.Choose("dictationLanguage", v));
        foreach (var box in new[] { microphone, language }) box.HorizontalAlignment = HorizontalAlignment.Left;
        void Show()
        {
            Ui.SetOptions(microphone, model.Microphones.Select(m => (m.Name, m.Id)), model.Microphone?.Id ?? "");
            microphone.Visibility = model.Microphone == null ? Visibility.Collapsed : Visibility.Visible;
            none.Visibility = model.Microphone == null ? Visibility.Visible : Visibility.Collapsed;
            Ui.SetOptions(language, DictationCore.Languages, model.Language);
        }
        var page = Ui.Column(14,
            SettingsWindow.Section("Microphone", microphone, none),
            SettingsWindow.Section("Language", language, SettingsWindow.Note("Auto works out the language by itself. For short phrases, choosing one is more accurate.")),
            SettingsWindow.Section("Shortcut", SettingsWindow.Note(AppHost.DictationShortcutRefused
                ? "Ctrl+Alt+D is taken by another app, so dictation starts only from the notch."
                : "Ctrl+Alt+D starts and stops dictation from any app.")),
            SettingsWindow.Section("Speech model", ModelRow(), SettingsWindow.Note("Small makes fewer mistakes but takes longer. Both run on this PC, on the graphics card when there is one.")),
            SettingsWindow.Section("When it is done",
                SettingsWindow.Check("Type it where the cursor is", DictationModel.TypeAtCursor, on => Prefs.Set("dictationType", on)),
                SettingsWindow.Note("Pastes into the window you were in when you started, then puts back the text you had copied. If another window is in front by then, the text is only copied.")));
        WhileLoaded(page, Show);
        page.Loaded += (_, _) => _ = model.Check(true);
        return page;
    }
}
