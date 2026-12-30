using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace NotchKit;

// Pure logic, free of WPF and Win32, so the tests in ../Tests run it on any OS.

public static class DictationCore
{
    public const int LimitSeconds = 300;

    /// A whisper.cpp speech model. The hash is Hugging Face's own (Git LFS) for the pinned revision.
    public sealed record Model(string Id, string Label, long Bytes, string Sha256)
    {
        public string File => $"ggml-{Id}.bin";
        public string Size => $"{Math.Round(Bytes / 1e6)} MB";
        public Uri Url => new($"https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/{File}");
    }

    public static readonly Model[] Models =
    [
        new("base", "Base (faster)", 147951465, "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"),
        new("small", "Small (more accurate)", 487601967, "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"),
    ];

    public static readonly (string Label, string Value)[] Languages = [("Auto", "auto"), ("Español", "es"), ("English", "en")];

    public sealed record Microphone(string Name, string Id);

    /// The chosen one, or the first when none was chosen. Null when the chosen one is gone: another may be listening to another room.
    public static Microphone? Pick(List<Microphone> connected, string chosen) =>
        chosen == "" ? connected.FirstOrDefault() : connected.FirstOrDefault(m => m.Id == chosen);

    /// Microphones in the output of `ffmpeg -list_devices true -f dshow -i dummy`, which looks like:
    ///   [in#0 @ 0…] "Microphone (USB)" (audio)
    ///   [in#0 @ 0…]   Alternative name "@device_cm_{…}\wave_{…}"
    /// The alternative name is the id: two microphones can share a name, and a name may contain ":", which dshow splits on.
    public static List<Microphone> Microphones(string output)
    {
        var found = new List<Microphone>();
        string? name = null;
        foreach (var line in output.Split('\n').Select(l => l.TrimEnd()))
        {
            if (Regex.Match(line, @"^\[[^\]]*\] ""(.+)"" \((.+)\)$") is { Success: true } device)
                name = device.Groups[2].Value.Contains("audio") ? device.Groups[1].Value : null;
            else if (name != null && Regex.Match(line, @"Alternative name ""(.+)""$") is { Success: true } id)
            {
                found.Add(new(name, id.Groups[1].Value));
                name = null;
            }
        }
        return found;
    }

    public static readonly string[] ListArguments = ["-hide_banner", "-list_devices", "true", "-f", "dshow", "-i", "dummy"];
    public static readonly string[] ProbeArguments = ["-hide_banner", "-h", "filter=whisper"];
    /// ffmpeg exits with 0 either way; without the filter it says "Unknown filter 'whisper'".
    public static bool HasWhisper(string output) => output.Contains("whisper AVOptions");

    /// Short buffers, so stopping doesn't cut off the last half second.
    public static string[] MicrophoneInput(string id) => ["-f", "dshow", "-audio_buffer_size", "50", "-i", "audio=" + id];

    /// No -nostdin: writing "q" to ffmpeg is what stops it with a finished file.
    public static List<string> RecordArguments(IEnumerable<string> input, string wav) =>
        ["-hide_banner", "-v", "error", "-nostats", "-stats_period", "0.2", "-progress", "pipe:1", .. input,
         "-t", LimitSeconds.ToString(), "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
         "-flush_packets", "1", wav];   // so what was said is in the file even if ffmpeg has to be killed

    /// To be run in the model's folder: a bare file name needs none of the escaping a Windows path does inside a filter.
    /// The queue holds a whole recording, so whisper never gets a sentence cut in two.
    public static List<string> TranscribeArguments(string wav, Model model, string language, bool gpu) =>
        ["-hide_banner", "-nostdin", "-v", "error", "-i", wav, "-af",
         $"whisper=model={model.File}:language={language}:queue={LimitSeconds + 10}:use_gpu={(gpu ? "true" : "false")}:format=text:destination=-",
         "-f", "null", "-"];

    public enum Sound { TooShort, Silent, Ok }

    /// Checks the 16 kHz mono 16-bit recording first: from silence or a stray click, whisper makes words up.
    public static Sound Listen(ReadOnlySpan<byte> wav)
    {
        const int header = 78, second = 32000;   // ffmpeg writes a 78-byte header
        if (wav.Length < header + second / 2) return Sound.TooShort;
        for (var i = header; i + 1 < wav.Length; i += 2)
            if (Math.Abs((int)BitConverter.ToInt16(wav[i..])) > 100) return Sound.Ok;
        return Sound.Silent;
    }

    /// Whisper prints one segment per line, and describes sounds that aren't speech: [Música], (applause), *laughs*, ♪.
    public static string Clean(string output) =>
        string.Join(" ", output.Split('\n').Select(l => Regex.Replace(l, @"\s+", " ").Trim())
            .Where(l => l.Length > 0 && !Regex.IsMatch(l, @"^(\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|[♪♫ ]+)\.?$")));

    /// What has the keyboard focus. `Text` is whether it is a place to write.
    public sealed record Field(int[] Id, bool Password, bool Text);

    /// Why the text must not be typed, given the focus when the dictation started and now; null when it may.
    /// Null fields are those Windows couldn't tell in time.
    public static string? WhyNotType(Field? start, Field? now)
    {
        if (start is { Password: true } || now is { Password: true }) return "because that is a password field";
        if (start is not { Text: true, Id.Length: > 0 } || now is not { Text: true, Id.Length: > 0 }) return "because it isn't clear where the cursor is";
        return start.Id.SequenceEqual(now.Id) ? null : "because the cursor is somewhere else now";
    }

    /// How password managers ask for a copy to stay out of the clipboard history and the cloud.
    public static readonly string[] PrivacyFormats =
        ["ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard", "Clipboard Viewer Ignore"];

    /// Whether the clipboard can be restored with `kept` formats read and `lost` ones that couldn't be. Two kinds may go missing:
    /// .NET apps name their own classes (System.Drawing.Bitmap) beside the real picture, and Explorer lists some it doesn't fill
    /// in beside the files. Of those only the effect matters, which tells a cut from a copy.
    public static bool CanPutBack(int kept, IReadOnlyCollection<string> lost, bool files) =>
        lost.Count == 0 || kept > 0 && lost.All(f => f.StartsWith("System.", StringComparison.Ordinal) || files && f != "Preferred DropEffect");

    /// Reads to the end. Throws an IOException when nothing arrives for as long as `patience`, and OperationCanceledException only for `cancel`.
    public static async Task Receive(Stream source, TimeSpan patience, Func<ReadOnlyMemory<byte>, Task> take, CancellationToken cancel)
    {
        using var stall = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        var buffer = new byte[1 << 17];
        while (true)
        {
            int count;
            stall.CancelAfter(patience);
            try { count = await source.ReadAsync(buffer, stall.Token); }
            catch (OperationCanceledException) when (!cancel.IsCancellationRequested) { throw new IOException(Stalled); }
            stall.CancelAfter(Timeout.Infinite);
            if (count == 0) return;
            await take(buffer.AsMemory(0, count));
        }
    }
    public const string Stalled = "The download stopped arriving. Check the connection and try again.";

    public static string Time(double seconds) => $"{(int)seconds / 60}:{(int)seconds % 60:00}";
}
