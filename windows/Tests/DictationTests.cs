using NotchKit;

static class DictationTests
{
    public static void Run(Action<bool, string> check)
    {
        var devices = DictationCore.Microphones("""
            [in#0 @ 01] "HD Webcam" (video)
            [in#0 @ 01]   Alternative name "@device_pnp_\\?\usb#vid"
            [in#0 @ 01] "Micrófono (HD "Pro": C920)" (audio)
            [in#0 @ 01]   Alternative name "@device_cm_{33D9}\wave_{76A3}"
            [in#0 @ 01] "Capture card" (audio, video)
            [in#0 @ 01]   Alternative name "@device_pnp_x"
            [in#0 @ 01] "Virtual" (none)
            [in#0 @ 01]   Alternative name "@device_sw_y"
            Error opening input file dummy.
            """.ReplaceLineEndings("\r\n"));
        check(devices.SequenceEqual([new("Micrófono (HD \"Pro\": C920)", @"@device_cm_{33D9}\wave_{76A3}"), new("Capture card", "@device_pnp_x")]), "dictation microphones");
        check(DictationCore.Microphones("Could not enumerate audio only devices").Count == 0, "no microphones");

        var record = DictationCore.RecordArguments(DictationCore.MicrophoneInput(@"@device_cm_{1}\wave_{2}"), @"C:\t\a.wav");
        check(record[^1] == @"C:\t\a.wav" && record.Contains(@"audio=@device_cm_{1}\wave_{2}") && record[record.IndexOf("-t") + 1] == "300"
              && record.IndexOf("-t") > record.IndexOf("-i") && !record.Contains("-nostdin"), "dictation record arguments");
        var transcribe = DictationCore.TranscribeArguments(@"C:\t\a.wav", DictationCore.Models[0], "es", false);
        check(transcribe.Contains("whisper=model=ggml-base.bin:language=es:queue=310:use_gpu=false:format=text:destination=-"), "dictation filter");
        check(DictationCore.HasWhisper("Filter whisper\nwhisper AVOptions:") && !DictationCore.HasWhisper("Unknown filter 'whisper'."), "whisper filter present");
        check(DictationCore.Models.All(m => m.Sha256.Length == 64) && DictationCore.Models[0].Size == "148 MB" && DictationCore.Models[1].Size == "488 MB"
              && DictationCore.Models[0].Url.AbsoluteUri.EndsWith("/ggml-base.bin"), "dictation models");

        check(DictationCore.Clean("Hola,  Juan.\r\n [Música]\n¿Vienes (o no)?\n\n") == "Hola, Juan. ¿Vienes (o no)?", "clean joins segments");
        check(DictationCore.Clean("[BLANK_AUDIO]\n(applause)\n*laughs*\n♪ ♪\n[Música].") == "", "clean drops markers");
        check(DictationCore.Clean("(yes) and (no)\n[1] is a citation") == "(yes) and (no) [1] is a citation", "clean keeps brackets within speech");

        byte[] Wav(int bytes, short sample)
        {
            var wav = new byte[78 + bytes];
            for (var i = 78; i < wav.Length; i += 2) BitConverter.TryWriteBytes(wav.AsSpan(i), sample);
            return wav;
        }
        check(DictationCore.Listen([]) == DictationCore.Sound.TooShort && DictationCore.Listen(Wav(8000, 5000)) == DictationCore.Sound.TooShort
              && DictationCore.Listen(Wav(32000, 3)) == DictationCore.Sound.Silent
              && DictationCore.Listen(Wav(32000, short.MinValue)) == DictationCore.Sound.Ok, "dictation too short, silent, fine");

        check(DictationCore.Pick(devices, "")?.Id == devices[0].Id && DictationCore.Pick(devices, devices[1].Id) == devices[1]
              && DictationCore.Pick(devices, "unplugged") == null && DictationCore.Pick([], "") == null, "the chosen microphone or none");

        DictationCore.Field a = new([1, 2], false, true), same = new([1, 2], false, true), b = new([1, 3], false, true);
        check(DictationCore.WhyNotType(a, same) == null, "typed into the same field");
        foreach (var (start, now, what) in new (DictationCore.Field?, DictationCore.Field?, string)[]
                 { (a, b, "another field"), (a, null, "unknown now"), (null, a, "unknown at the start"), (null, null, "unknown"), (a, a with { Password = true }, "a password"),
                   (a with { Password = true }, a, "a password at the start"), (a with { Text = false }, a with { Text = false }, "no text field"), (new([], false, true), new([], false, true), "no id") })
            check(DictationCore.WhyNotType(start, now) != null, "not typed: " + what);

        check(DictationCore.CanPutBack(0, [], false) && DictationCore.CanPutBack(3, ["FileContents"], true) && !DictationCore.CanPutBack(3, ["FileContents"], false)
              && !DictationCore.CanPutBack(3, ["Preferred DropEffect"], true) && DictationCore.CanPutBack(2, ["System.Drawing.Bitmap"], false)
              && !DictationCore.CanPutBack(0, ["System.Drawing.Bitmap"], false), "what can be put back on the clipboard");

        // Downloading
        var received = new MemoryStream();
        Task Take(ReadOnlyMemory<byte> bytes) { received.Write(bytes.Span); return Task.CompletedTask; }
        string Receive(Stream source, CancellationToken cancel = default)
        {
            try { DictationCore.Receive(source, TimeSpan.FromMilliseconds(200), Take, cancel).GetAwaiter().GetResult(); return "end"; }
            catch (IOException) { return "stalled"; }
            catch (OperationCanceledException) { return "cancelled"; }
        }
        check(Receive(new MemoryStream(new byte[300_000])) == "end" && received.Length == 300_000, "a download arrives whole");
        check(Receive(new Silent()) == "stalled", "a download that stops arriving is an error");
        using var quit = new CancellationTokenSource(50);
        check(Receive(new Silent(), quit.Token) == "cancelled", "cancelling isn't an error");

        check(DictationCore.Time(0) == "0:00" && DictationCore.Time(65.9) == "1:05" && DictationCore.Time(300) == "5:00", "dictation time");
    }

    /// Ten bytes and then nothing, like a connection that died.
    sealed class Silent : MemoryStream
    {
        bool sent;
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancel = default)
        {
            if (sent) await Task.Delay(Timeout.Infinite, cancel);
            sent = true;
            return 10;
        }
    }
}
