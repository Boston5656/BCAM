using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace Safelight;

/// Small pictures for the strip and the LIBRARY, fast:
/// 1) our own cache on the PC's drive (instant the second time), 2) Windows' thumbnail (already made by Explorer),
/// 3) decode the photo (HEIC is slow). A few at a time, the newest request first (the ones on screen).
static class Thumbs
{
    public const int Size = 400;
    static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OSMK", "Safelight", "thumbs");
    static readonly LinkedList<(string path, Action<Bitmap> done)> queue = new();
    static readonly object gate = new();
    static int running;
    static readonly int most = Math.Clamp(Environment.ProcessorCount - 1, 2, 6);

    static Thumbs()
    {
        // we already decode a few photos side by side: don't let each one also take every core (that froze the window)
        try { ImageMagick.ResourceLimits.Thread = (ulong)Math.Max(2, Environment.ProcessorCount / 2); } catch { }
    }

    /// Newest first. Requests that fell far behind (scrolled past long ago) are dropped: `dropped` lets the caller ask again later.
    public static void Ask(string path, Action<Bitmap> done, Action dropped = null)
    {
        List<Action> gone = null;
        lock (gate)
        {
            queue.AddFirst((path, done));
            drops[path] = dropped;
            while (queue.Count > 160)
            {
                var old = queue.Last.Value; queue.RemoveLast();
                if (drops.Remove(old.path, out var d) && d != null) (gone ??= new()).Add(d);
            }
            if (running < most) { running++; Task.Run(Work); }
        }
        if (gone != null) foreach (var d in gone) try { d(); } catch { }
    }
    static readonly Dictionary<string, Action> drops = new();

    static void Work()
    {
        while (true)
        {
            (string path, Action<Bitmap> done) job;
            lock (gate)
            {
                if (queue.Count == 0) { running--; return; }
                job = queue.First.Value; queue.RemoveFirst();
                drops.Remove(job.path);
            }
            Bitmap b = null;
            try { b = Load(job.path); } catch { }
            try { job.done(b); } catch { }
        }
    }

    static Bitmap Load(string p)
    {
        var fi = new FileInfo(p);
        var key = Hash(p + "|" + fi.Length + "|" + fi.LastWriteTimeUtc.Ticks);
        var cached = Path.Combine(Dir, key + ".jpg");
        if (File.Exists(cached))
            try { using var s = File.OpenRead(cached); using var im = Image.FromStream(s); return new Bitmap(im); } catch { }
        using var big = Shell(p) ?? Engine.Read(p, Size);
        if (big == null) return null;
        var b = Fit(big);
        try
        {
            Directory.CreateDirectory(Dir);
            var tmp = cached + ".tmp";
            b.Save(tmp, ImageFormat.Jpeg);
            File.Move(tmp, cached, true);
        }
        catch { }
        return b;
    }

    static Bitmap Fit(Bitmap b)
    {
        float k = Math.Min(1f, Size / (float)Math.Max(b.Width, b.Height));
        var o = new Bitmap(Math.Max(1, (int)(b.Width * k)), Math.Max(1, (int)(b.Height * k)), PixelFormat.Format24bppRgb);
        using var g = Graphics.FromImage(o);
        g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
        g.DrawImage(b, 0, 0, o.Width, o.Height);
        return o;
    }

    static string Hash(string s)
    {
        var h = SHA1.HashData(Encoding.UTF8.GetBytes(s));
        return Convert.ToHexString(h, 0, 12);
    }

    // Windows' own thumbnail (works for HEIC when the HEIF extension is installed; otherwise we decode it ourselves)
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr bitmap); }
    [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx, cy; }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr bind, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory item);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);

    static Bitmap Shell(string p)
    {
        IntPtr h = IntPtr.Zero;
        try
        {
            SHCreateItemFromParsingName(p, IntPtr.Zero, typeof(IShellItemImageFactory).GUID, out var f);
            // BIGGERSIZEOK | THUMBNAILONLY (no file-type icons)
            if (f.GetImage(new SIZE { cx = Size, cy = Size }, 0x1 | 0x8, out h) != 0 || h == IntPtr.Zero) return null;
            using var raw = Image.FromHbitmap(h);
            if (raw.Width < 96 && raw.Height < 96) return null;      // too small to be a real picture
            return new Bitmap(raw);
        }
        catch { return null; }
        finally { if (h != IntPtr.Zero) DeleteObject(h); }
    }
}
