using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace NotchKit;

/// Puts text on the clipboard and what was there back, byte for byte. WPF's Clipboard blocks the UI thread while another
/// app holds the clipboard, and drops what it doesn't know, such as a password manager's "keep this out of the history".
static class ClipboardKeeper
{
    /// Marks what NotchKit itself puts on the clipboard, so Typer and YouTube don't take it for something the user copied.
    public const string Mark = "NotchKit.Own";

    public enum Result
    {
        Done, Busy,
        /// What is there couldn't be put back later, so it was left alone.
        CantSave,
        /// Somebody copied something else meanwhile, and that stays.
        Changed,
    }

    /// What was on the clipboard, and the token that tells whether our text is still there.
    public sealed record Saved(List<(uint Format, byte[] Data)> Formats, byte[] Token);

    public static async Task<Result> Copy(string text) => (await Replace(text, false)).Result;

    /// Like Copy, but gives back what was there for PutBack.
    public static Task<(Result Result, Saved? Saved)> Swap(string text) => Replace(text, true);

    static async Task<(Result Result, Saved? Saved)> Replace(string text, bool save)
    {
        var token = Guid.NewGuid().ToByteArray();
        // Whoever flips it first decides: a save that took too long must not touch the clipboard after we said it didn't.
        var decided = 0;
        var work = Task.Run(() => WhileOpen(20, () =>
        {
            var before = save ? Read() : [];
            if (before == null) return (Result.CantSave, null);
            if (Interlocked.Exchange(ref decided, 1) != 0) return (Result.Busy, null);
            return Write([(CF_UNICODETEXT, Encoding.Unicode.GetBytes(text + "\0")), (RegisterClipboardFormat(Mark), token)])
                ? (Result.Done, new Saved(before, token)) : (Result.Busy, null);
        }, (Result.Busy, (Saved?)null)));
        // Reading asks the app that copied for its data, and that app may hang.
        if (await Task.WhenAny(work, Task.Delay(4000)) != work && Interlocked.Exchange(ref decided, 1) == 0) return (save ? Result.CantSave : Result.Busy, null);
        return await work;
    }

    public static Task<Result> PutBack(Saved saved) => Task.Run(() => WhileOpen(100, () =>
    {
        var mark = RegisterClipboardFormat(Mark);
        if (!IsClipboardFormatAvailable(mark) || ReadOne(mark)?.Take(16).SequenceEqual(saved.Token) != true) return Result.Changed;
        return Write([.. saved.Formats, (mark, [1])]) ? Result.Done : Result.Busy;
    }, Result.Busy));

    /// Only one app can have the clipboard open, so it takes a few tries, 50 ms apart.
    static T WhileOpen<T>(int tries, Func<T> use, T busy)
    {
        // The clipboard needs an owner window to accept data; what is put there outlives it.
        var owner = CreateWindowEx(0, "STATIC", "", 0, 0, 0, 0, 0, new IntPtr(-3), IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        try
        {
            while (!OpenClipboard(owner))
            {
                if (--tries <= 0) return busy;
                Thread.Sleep(50);
            }
            try { return use(); }
            finally { CloseClipboard(); }
        }
        finally { DestroyWindow(owner); }
    }

    /// Everything on the clipboard, or null when some of it can't be kept.
    static List<(uint, byte[])>? Read()
    {
        var found = new List<(uint Format, byte[] Data)>();
        var lost = new List<string>();
        long size = 0;
        uint picture = 0;
        for (var format = EnumClipboardFormats(0); format != 0; format = EnumClipboardFormats(format))
        {
            var name = Name(format);
            // Of the three forms of a picture the first is the app's own, and Windows makes the others from it. Its DIBV5 is not
            // for keeping: put back as data it comes out shifted by the 12 bytes of its colour masks.
            if (format is CF_BITMAP or CF_DIB or CF_DIBV5)
            {
                if (picture == 0) picture = format;
                if (format != (picture == CF_DIBV5 ? CF_DIBV5 : CF_DIB)) continue;
            }
            // Made again from the metafile and the picture. The next two are OLE's notes to itself.
            if (format is CF_METAFILEPICT or CF_PALETTE || name is "DataObject" or "Ole Private Data" or Mark) continue;
            var data = ReadOne(format);
            // For these the presence says it all, and four zero bytes mean "no" to those that hold an answer.
            if (data == null && DictationCore.PrivacyFormats.Contains(name)) data = new byte[4];
            if (data == null) { lost.Add(name); continue; }
            if ((size += data.Length) > 256 << 20) return null;
            found.Add((format, data));
        }
        bool Has(uint format) => found.Any(f => f.Format == format);
        if (picture != 0 && !Has(CF_DIB) && !Has(CF_DIBV5)) return null;
        if (IsClipboardFormatAvailable(CF_METAFILEPICT) && !Has(CF_ENHMETAFILE)) return null;
        return DictationCore.CanPutBack(found.Count, lost, Has(CF_HDROP)) ? found : null;
    }

    static string Name(uint format)
    {
        var name = new StringBuilder(256);
        return GetClipboardFormatName(format, name, name.Capacity) > 0 ? name.ToString() : "#" + format;
    }

    static byte[]? ReadOne(uint format)
    {
        // Drawn by their owner, or handles only it understands.
        if (format is >= 0x80 and <= 0x8F or >= 0x200 and <= 0x3FF) return null;
        var handle = GetClipboardData(format);
        if (handle == IntPtr.Zero) return null;
        if (format == CF_ENHMETAFILE)
        {
            var bits = new byte[GetEnhMetaFileBits(handle, 0, null)];
            return bits.Length > 0 && GetEnhMetaFileBits(handle, (uint)bits.Length, bits) == bits.Length ? bits : null;
        }
        Marshal.SetLastSystemError(0);
        var size = (long)GlobalSize(handle);
        if (size == 0) return Marshal.GetLastSystemError() == 0 ? [] : null;
        if (size > 256 << 20) return null;
        var pointer = GlobalLock(handle);
        if (pointer == IntPtr.Zero) return null;
        var data = new byte[size];
        Marshal.Copy(pointer, data, 0, data.Length);
        GlobalUnlock(handle);
        return data;
    }

    /// Replaces what is on the open clipboard. Everything is made ready first, so running out of memory leaves it as it was.
    static bool Write(List<(uint Format, byte[] Data)> formats)
    {
        var ready = new List<(uint Format, IntPtr Handle)>();
        foreach (var (format, data) in formats)
        {
            var handle = format == CF_ENHMETAFILE ? SetEnhMetaFileBits((uint)data.Length, data) : Global(data);
            if (handle != IntPtr.Zero) { ready.Add((format, handle)); continue; }
            foreach (var item in ready) Free(item.Format, item.Handle);
            return false;
        }
        if (!EmptyClipboard())
        {
            foreach (var item in ready) Free(item.Format, item.Handle);
            return false;
        }
        var all = true;
        foreach (var (format, handle) in ready)
            if (SetClipboardData(format, handle) == IntPtr.Zero)
            {
                Free(format, handle);
                all = false;
            }
        return all;
    }

    static IntPtr Global(byte[] data)
    {
        var handle = GlobalAlloc(0x42, (nuint)Math.Max(1, data.Length));   // movable, zeroed
        if (handle == IntPtr.Zero) return handle;
        Marshal.Copy(data, 0, GlobalLock(handle), data.Length);
        GlobalUnlock(handle);
        return handle;
    }

    static void Free(uint format, IntPtr handle)
    {
        if (format == CF_ENHMETAFILE) DeleteEnhMetaFile(handle); else GlobalFree(handle);
    }

    const uint CF_BITMAP = 2, CF_METAFILEPICT = 3, CF_DIB = 8, CF_PALETTE = 9, CF_UNICODETEXT = 13, CF_ENHMETAFILE = 14, CF_HDROP = 15, CF_DIBV5 = 17;
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowEx(uint extended, string kind, string title, uint style, int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr extra);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern uint EnumClipboardFormats(uint format);
    [DllImport("user32.dll")] static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll")] static extern IntPtr GetClipboardData(uint format);
    [DllImport("user32.dll")] static extern IntPtr SetClipboardData(uint format, IntPtr handle);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterClipboardFormat(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClipboardFormatName(uint format, StringBuilder name, int length);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalAlloc(uint flags, nuint size);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr handle);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalLock(IntPtr handle);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr handle);
    [DllImport("kernel32.dll")] static extern nuint GlobalSize(IntPtr handle);
    [DllImport("gdi32.dll")] static extern uint GetEnhMetaFileBits(IntPtr metafile, uint size, byte[]? bits);
    [DllImport("gdi32.dll")] static extern IntPtr SetEnhMetaFileBits(uint size, byte[] bits);
    [DllImport("gdi32.dll")] static extern bool DeleteEnhMetaFile(IntPtr metafile);
}
