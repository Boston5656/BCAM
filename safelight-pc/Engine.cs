using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Drawing;
using System.Drawing.Imaging;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows.Media.Imaging;

namespace Safelight;

/// The same colour maths as the iPhone EDIT page (EditCore.c, built into osmk_core.dll).
static class Core
{
    public const int Count = 63;
    public const int Contrast = 0, Highlight = 1, Shadow = 2, Whites = 3, Blacks = 4, Vibrance = 5, Saturation = 6, Dehaze = 7;

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void bc_edit_cube(float[] v, int n, float[] output);

    public static bool Ready = true;

    public static float[] Cube(float[] v, int n)
    {
        var o = new float[n * n * n * 4];
        try { bc_edit_cube(v, n, o); }
        catch (Exception) { Ready = false; for (int i = 0, b = 0; b < n; b++) for (int g = 0; g < n; g++) for (int r = 0; r < n; r++, i += 4) { o[i] = r / (n - 1f); o[i + 1] = g / (n - 1f); o[i + 2] = b / (n - 1f); o[i + 3] = 1; } }
        return o;
    }
}

/// A .cube LUT (same files as the phone).
sealed class Look
{
    public string Name;
    public int N;
    public float[] Data;          // r fastest, 3 floats

    public static Look Load(string path)
    {
        int n = 0; var list = new List<float>();
        float[] lo = { 0, 0, 0 }, hi = { 1, 1, 1 };
        foreach (var raw in File.ReadLines(path))
        {
            var l = raw.Trim();
            if (l.Length == 0 || l[0] == '#') continue;
            var p = l.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            if (p[0] == "LUT_3D_SIZE") { n = int.Parse(p[1], CultureInfo.InvariantCulture); continue; }
            if (p[0] == "DOMAIN_MIN") { for (int i = 0; i < 3; i++) lo[i] = float.Parse(p[i + 1], CultureInfo.InvariantCulture); continue; }
            if (p[0] == "DOMAIN_MAX") { for (int i = 0; i < 3; i++) hi[i] = float.Parse(p[i + 1], CultureInfo.InvariantCulture); continue; }
            if (p.Length >= 3 && (char.IsDigit(p[0][0]) || p[0][0] == '-' || p[0][0] == '.'))
                for (int i = 0; i < 3; i++) list.Add((float.Parse(p[i], CultureInfo.InvariantCulture) - lo[i]) / (hi[i] - lo[i]));
        }
        if (n < 2 || list.Count < n * n * n * 3) return null;
        return new Look { Name = Pretty(Path.GetFileNameWithoutExtension(path)), N = n, Data = list.ToArray() };
    }

    static readonly Dictionary<string, string> names = new()
    {
        ["GR_Positive"] = "POSI", ["GR_Negative"] = "NEGA", ["GR_HighContrast_BW"] = "HC MONO", ["GR_Night"] = "NIGHT",
        ["HS_Natural"] = "NATURAL", ["HS_Portrait"] = "PORTRAIT", ["HS_Mono"] = "MONO", ["TOY_Lomo"] = "LO-FI",
        ["8BIT_Color"] = "8BIT", ["16BIT_Color"] = "16BIT",
    };
    static string Pretty(string f) => names.TryGetValue(f, out var n) ? n : f.Replace('_', ' ').ToUpperInvariant();

    public void Sample(float r, float g, float b, float[] o)
    {
        Tri(Data, 3, N, r, g, b, o);
    }

    /// Trilinear sample of a cube with `step` floats per point.
    public static void Tri(float[] d, int step, int n, float r, float g, float b, float[] o)
    {
        float fr = Math.Clamp(r, 0, 1) * (n - 1), fg = Math.Clamp(g, 0, 1) * (n - 1), fb = Math.Clamp(b, 0, 1) * (n - 1);
        int r0 = Math.Min((int)fr, n - 2), g0 = Math.Min((int)fg, n - 2), b0 = Math.Min((int)fb, n - 2);
        float tr = fr - r0, tg = fg - g0, tb = fb - b0;
        for (int c = 0; c < 3; c++)
        {
            float At(int R, int G, int B) => d[((B * n + G) * n + R) * step + c];
            float c00 = At(r0, g0, b0) * (1 - tr) + At(r0 + 1, g0, b0) * tr;
            float c10 = At(r0, g0 + 1, b0) * (1 - tr) + At(r0 + 1, g0 + 1, b0) * tr;
            float c01 = At(r0, g0, b0 + 1) * (1 - tr) + At(r0 + 1, g0, b0 + 1) * tr;
            float c11 = At(r0, g0 + 1, b0 + 1) * (1 - tr) + At(r0 + 1, g0 + 1, b0 + 1) * tr;
            o[c] = (c00 * (1 - tg) + c10 * tg) * (1 - tb) + (c01 * (1 - tg) + c11 * tg) * tb;
        }
    }
}

/// Sliders of one photo (−100…100, exposure in tenths of a stop ×2: 20 = +1 EV like the phone).
sealed class Recipe
{
    public Dictionary<string, int> V = new();
    public int Look = -1;
    public int this[string k] { get => V.TryGetValue(k, out var x) ? x : 0; set { if (value == 0) V.Remove(k); else V[k] = value; } }
    public Recipe Copy() => new() { V = new Dictionary<string, int>(V), Look = Look };
    public bool Same(Recipe o) => o != null && o.Look == Look && V.Count == o.V.Count && V.All(p => o.V.TryGetValue(p.Key, out var x) && x == p.Value);
}

static class Engine
{
    public const int N = 33;
    public static readonly string[] Light = { "EXP", "CON", "HIGH", "SHAD", "WHITE", "BLACK", "HAZE" };
    public static readonly string[] Colour = { "TEMP", "TINT", "VIB", "SAT" };
    public static readonly Dictionary<string, string> Title = new()
    {
        ["EXP"] = "EXPOSURE", ["CON"] = "CONTRAST", ["HIGH"] = "HIGHLIGHT", ["SHAD"] = "SHADOW", ["WHITE"] = "WHITE", ["BLACK"] = "BLACK",
        ["HAZE"] = "DEHAZE", ["TEMP"] = "TEMP", ["TINT"] = "TINT", ["VIB"] = "VIBRANCE", ["SAT"] = "SATURATION",
    };

    /// Everything in one 33³ table: exposure and white balance, then the EDIT tone and colour, then the LUT.
    public static float[] Table(Recipe r, IList<Look> looks)
    {
        var v = new float[Core.Count];
        v[Core.Contrast] = r["CON"]; v[Core.Highlight] = r["HIGH"]; v[Core.Shadow] = r["SHAD"]; v[Core.Whites] = r["WHITE"];
        v[Core.Blacks] = r["BLACK"]; v[Core.Vibrance] = r["VIB"]; v[Core.Saturation] = r["SAT"]; v[Core.Dehaze] = r["HAZE"];
        var edit = Core.Cube(v, N);
        var look = r.Look >= 0 && r.Look < looks.Count ? looks[r.Look] : null;
        float gain = MathF.Pow(2, r["EXP"] / 20f);
        float t = r["TEMP"] / 100f, k = r["TINT"] / 100f;
        float wr = 1 + t * 0.18f + k * 0.06f, wg = 1 - k * 0.12f, wb = 1 - t * 0.18f + k * 0.06f;
        var o = new float[N * N * N * 3];
        var a = new float[3]; var b = new float[3];
        for (int z = 0, i = 0; z < N; z++) for (int y = 0; y < N; y++) for (int x = 0; x < N; x++, i += 3)
        {
            float R = Lin(x / (N - 1f)) * gain * wr, G = Lin(y / (N - 1f)) * gain * wg, B = Lin(z / (N - 1f)) * gain * wb;
            Look.Tri(edit, 4, N, Gam(R), Gam(G), Gam(B), a);
            if (look != null) { look.Sample(a[0], a[1], a[2], b); a[0] = b[0]; a[1] = b[1]; a[2] = b[2]; }
            o[i] = a[0]; o[i + 1] = a[1]; o[i + 2] = a[2];
        }
        return o;
    }

    static float Lin(float c) => c <= 0.04045f ? c / 12.92f : MathF.Pow((c + 0.055f) / 1.055f, 2.4f);
    static float Gam(float c) { c = Math.Clamp(c, 0, 1); return c <= 0.0031308f ? c * 12.92f : 1.055f * MathF.Pow(c, 1 / 2.4f) - 0.055f; }

    /// Applies the table to a 32bpp picture (new bitmap).
    public static unsafe Bitmap Apply(Bitmap src, float[] table)
    {
        var dst = new Bitmap(src.Width, src.Height, PixelFormat.Format32bppArgb);
        var rect = new Rectangle(0, 0, src.Width, src.Height);
        var s = src.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var d = dst.LockBits(rect, ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        // 8-bit in → a 64³ grid would be overkill; sample the 33³ table per pixel
        IntPtr sp = s.Scan0, dp = d.Scan0; int ss = s.Stride, ds = d.Stride, w = src.Width;
        Parallel.For(0, src.Height, y =>
        {
            var o = new float[3];
            byte* a = (byte*)sp + y * ss, b = (byte*)dp + y * ds;
            for (int x = 0; x < w; x++, a += 4, b += 4)
            {
                Look.Tri(table, 3, N, a[2] / 255f, a[1] / 255f, a[0] / 255f, o);
                b[2] = (byte)(Math.Clamp(o[0], 0, 1) * 255 + 0.5f); b[1] = (byte)(Math.Clamp(o[1], 0, 1) * 255 + 0.5f); b[0] = (byte)(Math.Clamp(o[2], 0, 1) * 255 + 0.5f); b[3] = 255;
            }
        });
        src.UnlockBits(s); dst.UnlockBits(d);
        return dst;
    }

    /// 64 bins of brightness, 0…1.
    public static unsafe float[] Histogram(Bitmap bmp)
    {
        var h = new float[64];
        var d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        byte* p = (byte*)d.Scan0;
        int step = Math.Max(1, bmp.Width * bmp.Height / 200000);
        for (int y = 0; y < bmp.Height; y += step) { byte* q = p + y * d.Stride; for (int x = 0; x < bmp.Width; x += step, q += 4 * step) h[(q[2] * 54 + q[1] * 183 + q[0] * 19) >> 10]++; }
        bmp.UnlockBits(d);
        float m = h.Max(); if (m > 0) for (int i = 0; i < 64; i++) h[i] = MathF.Sqrt(h[i] / m);
        return h;
    }

    /// Any picture Windows can read (HEIC needs the free "HEIF Image Extensions" from the Microsoft Store), turned upright.
    public static Bitmap Read(string path, int longest = 0)
    {
        using var fs = File.OpenRead(path);
        var dec = BitmapDecoder.Create(fs, BitmapCreateOptions.IgnoreColorProfile | BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        BitmapSource f = dec.Frames[0];
        ushort orient = 1;
        try { if (f.Metadata is BitmapMetadata md && md.GetQuery("System.Photo.Orientation") is ushort o) orient = o; } catch { }
        if (longest > 0 && Math.Max(f.PixelWidth, f.PixelHeight) > longest)
        {
            double k = (double)longest / Math.Max(f.PixelWidth, f.PixelHeight);
            f = new TransformedBitmap(f, new System.Windows.Media.ScaleTransform(k, k));
        }
        var rot = orient switch { 3 => 180, 6 => 90, 8 => 270, _ => 0 };
        if (rot != 0) f = new TransformedBitmap(f, new System.Windows.Media.RotateTransform(rot));
        var c = new FormatConvertedBitmap(f, System.Windows.Media.PixelFormats.Bgra32, null, 0);
        var bmp = new Bitmap(c.PixelWidth, c.PixelHeight, PixelFormat.Format32bppArgb);
        var d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        c.CopyPixels(System.Windows.Int32Rect.Empty, d.Scan0, d.Stride * d.Height, d.Stride);
        bmp.UnlockBits(d);
        return bmp;
    }

    public static void SaveJpeg(Bitmap b, string path)
    {
        var enc = ImageCodecInfo.GetImageEncoders().First(e => e.FormatID == ImageFormat.Jpeg.Guid);
        using var p = new EncoderParameters(1);
        p.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 95L);
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        b.Save(path, enc, p);
    }
}
