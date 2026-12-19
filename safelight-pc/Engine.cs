using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows.Media.Imaging;
using ImageMagick;

namespace Safelight;

/// The same colour maths as the iPhone EDIT page (EditCore.c, built into osmk_core.dll).
static class Core
{
    public const int Count = 63;

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void bc_edit_cube(float[] v, int n, float[] output);

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern float bc_edit_curve(float[] p, float x);

    public static bool Ready = true;

    /// The tone curve through its five points, exactly as on the phone.
    public static float Curve(float[] p, float x)
    {
        try { return bc_edit_curve(p, x); } catch { return x; }
    }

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

    /// Trilinear sample of a cube with `step` floats per point.
    public static void Tri(float[] d, int step, int n, float r, float g, float b, float[] o)
    {
        float fr = Math.Clamp(r, 0, 1) * (n - 1), fg = Math.Clamp(g, 0, 1) * (n - 1), fb = Math.Clamp(b, 0, 1) * (n - 1);
        int r0 = Math.Min((int)fr, n - 2), g0 = Math.Min((int)fg, n - 2), b0 = Math.Min((int)fb, n - 2);
        float tr = fr - r0, tg = fg - g0, tb = fb - b0;
        int i000 = ((b0 * n + g0) * n + r0) * step, dr = step, dg = n * step, db = n * n * step;
        for (int c = 0; c < 3; c++)
        {
            int i = i000 + c;
            float c00 = d[i] * (1 - tr) + d[i + dr] * tr;
            float c10 = d[i + dg] * (1 - tr) + d[i + dg + dr] * tr;
            float c01 = d[i + db] * (1 - tr) + d[i + db + dr] * tr;
            float c11 = d[i + db + dg] * (1 - tr) + d[i + db + dg + dr] * tr;
            o[c] = (c00 * (1 - tg) + c10 * tg) * (1 - tb) + (c01 * (1 - tg) + c11 * tg) * tb;
        }
    }
}

/// Everything done to one photo, with the same keys as the iPhone's EditRecipe.
sealed class Recipe
{
    public Dictionary<string, int> V = new();
    public int Look = -1, Mist, Fx, Ratio, Rot;
    public bool Flip;

    public static readonly Dictionary<string, int> Defaults = new() { ["BLEND"] = 50, ["RADIUS"] = 25, ["GRAIN SIZE"] = 30, ["LOOKA"] = 100, ["FILA"] = 100, ["FXA"] = 100, ["CSIZE"] = 100 };
    public static int Def(string k) => Defaults.TryGetValue(k, out var d) ? d : 0;

    public int this[string k]
    {
        get => V.TryGetValue(k, out var x) ? x : Def(k);
        set { if (value == Def(k)) V.Remove(k); else V[k] = value; }
    }
    public Recipe Copy() => new() { V = new Dictionary<string, int>(V), Look = Look, Mist = Mist, Fx = Fx, Ratio = Ratio, Rot = Rot, Flip = Flip };
    public bool Same(Recipe o) => o != null && o.Look == Look && o.Mist == Mist && o.Fx == Fx && o.Ratio == Ratio && o.Rot == Rot && o.Flip == Flip
                                  && V.Count == o.V.Count && V.All(p => o.V.TryGetValue(p.Key, out var x) && x == p.Value);
    public bool Empty => V.Count == 0 && Look < 0 && Mist == 0 && Fx == 0 && Ratio == 0 && Rot == 0 && !Flip;
    public bool Geometry => Ratio != 0 || Rot != 0 || Flip || this["ANG"] != 0 || this["CSIZE"] != 100;

    public Dictionary<string, int> Save()
    {
        var d = new Dictionary<string, int>(V);
        if (Look >= 0) d["#LOOK"] = Look;
        if (Mist > 0) d["#MIST"] = Mist;
        if (Fx > 0) d["#FX"] = Fx;
        if (Ratio > 0) d["#RATIO"] = Ratio;
        if (Rot > 0) d["#ROT"] = Rot;
        if (Flip) d["#FLIP"] = 1;
        return d;
    }
    public static Recipe From(Dictionary<string, int> d)
    {
        var r = new Recipe();
        foreach (var kv in d)
            switch (kv.Key)
            {
                case "#LOOK": r.Look = kv.Value; break;
                case "#MIST": r.Mist = kv.Value; break;
                case "#FX": r.Fx = kv.Value; break;
                case "#RATIO": r.Ratio = kv.Value; break;
                case "#ROT": r.Rot = kv.Value; break;
                case "#FLIP": r.Flip = kv.Value != 0; break;
                default: r.V[kv.Key] = kv.Value; break;
            }
        return r;
    }
}

/// One slider, as on the phone.
sealed class Param
{
    public string Name, Key; public int Lo, Hi, Div; public int Hue;
    public Param(string name, string key = null, int lo = -100, int hi = 100, int div = 1, int hue = -1) { Name = name; Key = key ?? name; Lo = lo; Hi = hi; Div = div; Hue = hue; }
}

static class Engine
{
    public const int N = 33;
    public static readonly string[] Points = { "BLACK", "SHADOW", "MID", "LIGHT", "WHITE" };
    public static readonly string[] Hues = { "RED", "ORANGE", "YELLOW", "GREEN", "AQUA", "BLUE", "PURPLE", "MAGENTA" };
    public static readonly string[] MistNames = { "OFF", "BLACK 1/8", "BLACK 1/4", "BLACK 1/2", "WHITE 1/8", "WHITE 1/4", "WHITE 1/2" };
    public static readonly string[] FxNames = { "OFF", "8BIT", "16BIT" };
    public static readonly (string, double)[] Ratios = { ("ORIGINAL", 0), ("1:1", 1), ("5:4", 1.25), ("4:3", 4 / 3.0), ("3:2", 1.5), ("16:10", 1.6), ("16:9", 16 / 9.0),
        ("1.85:1", 1.85), ("21:9", 21 / 9.0), ("2.39:1", 2.39), ("4:5", 0.8), ("3:4", 0.75), ("2:3", 2 / 3.0), ("9:16", 9 / 16.0), ("CIRCLE", 1) };

    /// The phone's tool groups, in the phone's order.
    public static readonly string[] Groups = { "LIGHTING", "COLOR", "CURVE", "COLOR MIX", "GRADING", "DETAIL", "EFFECTS", "LUT", "FILTER", "FX", "CROP", "PRESETS" };
    public static string[] Modes(string g) => g switch
    {
        "CURVE" => new[] { "RGB", "RED", "GREEN", "BLUE" },
        "COLOR MIX" => new[] { "HUE", "SAT", "LUM" },
        "GRADING" => new[] { "SHADOW", "MID", "HIGH" },
        _ => Array.Empty<string>(),
    };
    public static Param[] Params(string g, int mode) => g switch
    {
        "LIGHTING" => new[] { new Param("EXPOSURE", "EXP", -100, 100, 20), new Param("CONTRAST"), new Param("HIGHLIGHT"), new Param("SHADOW"), new Param("WHITES"), new Param("BLACKS") },
        "COLOR" => new[] { new Param("TEMP"), new Param("TINT"), new Param("VIBRANCE"), new Param("SATURATION") },
        "CURVE" => Points.Select(p => new Param(p, mode + "C" + p)).ToArray(),
        "COLOR MIX" => Hues.Select((h, i) => new Param(h, mode + "X" + h, hue: i)).ToArray(),
        "GRADING" => new[] { new Param("HUE", mode + "GH", 0, 360), new Param("AMOUNT", mode + "GS", 0, 100), new Param("LUM", mode + "GL"), new Param("BLEND", "BLEND", 0, 100), new Param("BALANCE") },
        "DETAIL" => new[] { new Param("SHARPEN", lo: 0), new Param("RADIUS", lo: 0), new Param("MASKING", lo: 0), new Param("NOISE", lo: 0), new Param("COLOR NR", lo: 0) },
        "EFFECTS" => new[] { new Param("TEXTURE"), new Param("CLARITY"), new Param("DEHAZE"), new Param("VIGNETTE"), new Param("GRAIN", lo: 0), new Param("GRAIN SIZE", lo: 0) },
        "LUT" => new[] { new Param("AMOUNT", "LOOKA", 0, 100) },
        "FILTER" => new[] { new Param("AMOUNT", "FILA", 0, 100) },
        "FX" => new[] { new Param("AMOUNT", "FXA", 0, 100) },
        "CROP" => new[] { new Param("ANGLE", "ANG", -450, 450, 10), new Param("SIZE", "CSIZE", 30, 100), new Param("MOVE X", "CX"), new Param("MOVE Y", "CY") },
        _ => Array.Empty<Param>(),
    };

    static float[] CubeInput(Recipe r)
    {
        var o = new List<float>();
        foreach (var k in new[] { "CONTRAST", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "VIBRANCE", "SATURATION", "DEHAZE" }) o.Add(r[k]);
        for (int m = 0; m < 4; m++) foreach (var p in Points) o.Add(r[m + "C" + p]);
        for (int m = 0; m < 3; m++) foreach (var c in Hues) o.Add(r[m + "X" + c]);
        for (int z = 0; z < 3; z++) { o.Add(r[z + "GH"]); o.Add(r[z + "GS"]); o.Add(r[z + "GL"]); }
        o.Add(r["BLEND"]); o.Add(r["BALANCE"]);
        return o.ToArray();
    }

    static float Lin(float c) => c <= 0.04045f ? c / 12.92f : MathF.Pow((c + 0.055f) / 1.055f, 2.4f);
    static float Gam(float c) { c = Math.Clamp(c, 0, 1); return c <= 0.0031308f ? c * 12.92f : 1.055f * MathF.Pow(c, 1 / 2.4f) - 0.055f; }

    /// White balance and exposure (the phone's matrix, in light), then light / colour / curve / mix / grading.
    static float[] TableA(Recipe r)
    {
        var edit = Core.Cube(CubeInput(r), N);
        double t = r["TEMP"] / 100.0, n = r["TINT"] / 100.0, ev = r["EXP"] / 20.0;
        var g = new[] { Math.Pow(2, t * 0.45 + n * 0.12), Math.Pow(2, -n * 0.32), Math.Pow(2, -t * 0.6 + n * 0.12) };
        double y = 0.2126 * g[0] + 0.7152 * g[1] + 0.0722 * g[2], k = Math.Pow(2, ev) / y;
        float gr = (float)(g[0] * k), gg = (float)(g[1] * k), gb = (float)(g[2] * k);
        var o = new float[N * N * N * 3]; var a = new float[3];
        for (int z = 0, i = 0; z < N; z++) for (int yy = 0; yy < N; yy++) for (int x = 0; x < N; x++, i += 3)
        {
            Look.Tri(edit, 4, N, Gam(Lin(x / (N - 1f)) * gr), Gam(Lin(yy / (N - 1f)) * gg), Gam(Lin(z / (N - 1f)) * gb), a);
            o[i] = a[0]; o[i + 1] = a[1]; o[i + 2] = a[2];
        }
        return o;
    }

    /// The LUT, mixed by its amount.
    static float[] TableB(Look l, float amount)
    {
        var o = new float[N * N * N * 3]; var a = new float[3];
        for (int z = 0, i = 0; z < N; z++) for (int y = 0; y < N; y++) for (int x = 0; x < N; x++, i += 3)
        {
            float R = x / (N - 1f), G = y / (N - 1f), B = z / (N - 1f);
            Look.Tri(l.Data, 3, l.N, R, G, B, a);
            o[i] = R + (a[0] - R) * amount; o[i + 1] = G + (a[1] - G) * amount; o[i + 2] = B + (a[2] - B) * amount;
        }
        return o;
    }

    // MARK: pictures as BGRA bytes

    public sealed class Pix
    {
        public int W, H; public byte[] D;
        public Pix(int w, int h) { W = w; H = h; D = new byte[w * h * 4]; }
        public Pix Clone() { var p = new Pix(W, H); Buffer.BlockCopy(D, 0, p.D, 0, D.Length); return p; }
    }

    public static Pix FromBitmap(Bitmap b)
    {
        var p = new Pix(b.Width, b.Height);
        var d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        for (int y = 0; y < b.Height; y++) Marshal.Copy(d.Scan0 + y * d.Stride, p.D, y * b.Width * 4, b.Width * 4);
        b.UnlockBits(d);
        return p;
    }

    public static Bitmap ToBitmap(Pix p)
    {
        var b = new Bitmap(p.W, p.H, PixelFormat.Format32bppArgb);
        var d = b.LockBits(new Rectangle(0, 0, p.W, p.H), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        for (int y = 0; y < p.H; y++) Marshal.Copy(p.D, y * p.W * 4, d.Scan0 + y * d.Stride, p.W * 4);
        b.UnlockBits(d);
        return b;
    }

    static void Table(Pix p, float[] t)
    {
        int w = p.W; var D = p.D;
        Parallel.For(0, p.H, y =>
        {
            var o = new float[3];
            for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
            {
                Look.Tri(t, 3, N, D[i + 2] / 255f, D[i + 1] / 255f, D[i] / 255f, o);
                D[i + 2] = B8(o[0]); D[i + 1] = B8(o[1]); D[i] = B8(o[2]); D[i + 3] = 255;
            }
        });
    }

    static byte B8(float v) => (byte)(Math.Clamp(v, 0, 1) * 255 + 0.5f);

    /// Box blur, three times (close to a gaussian).
    static Pix Blur(Pix s, int r)
    {
        r = Math.Max(1, r);
        var a = s.Clone(); var b = new Pix(s.W, s.H);
        for (int pass = 0; pass < 3; pass++) { Box(a, b, r, true); Box(b, a, r, false); }
        return a;
    }

    static void Box(Pix s, Pix d, int r, bool horizontal)
    {
        int w = s.W, h = s.H, lines = horizontal ? h : w, len = horizontal ? w : h, step = horizontal ? 4 : w * 4;
        Parallel.For(0, lines, l =>
        {
            int start = horizontal ? l * w * 4 : l * 4;
            for (int c = 0; c < 3; c++)
            {
                int sum = 0, n = 2 * r + 1;
                for (int k = -r; k <= r; k++) sum += s.D[start + Math.Clamp(k, 0, len - 1) * step + c];
                for (int i = 0; i < len; i++)
                {
                    d.D[start + i * step + c] = (byte)(sum / n);
                    sum += s.D[start + Math.Min(i + r + 1, len - 1) * step + c] - s.D[start + Math.Max(i - r, 0) * step + c];
                }
            }
            for (int i = 0; i < len; i++) d.D[start + i * step + 3] = 255;
        });
    }

    /// a + (b − a)·t, per pixel.
    static void Mix(Pix a, Pix b, float t)
    {
        if (t <= 0.001f) return;
        var A = a.D; var B = b.D; int w = a.W;
        Parallel.For(0, a.H, y => { for (int i = y * w * 4, e = i + w * 4; i < e; i++) A[i] = (byte)Math.Clamp(A[i] + (B[i] - A[i]) * t + 0.5f, 0, 255); });
    }

    /// Unsharp mask: a + (a − blur)·amount (negative = softer).
    static void Crisp(Pix a, int r, float amount, Pix weight = null)
    {
        var bl = Blur(a, r);
        if (amount < 0) { Mix(a, bl, -amount * 0.85f); return; }
        var A = a.D; var B = bl.D; var W = weight?.D; int w = a.W;
        Parallel.For(0, a.H, y =>
        {
            for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
            {
                float k = amount * (W == null ? 1 : W[i] / 255f);
                for (int c = 0; c < 3; c++) A[i + c] = (byte)Math.Clamp(A[i + c] + (A[i + c] - B[i + c]) * k + 0.5f, 0, 255);
            }
        });
    }

    /// The whole edit, from an upright picture to the finished one.
    public static Pix Run(Pix src, Recipe r, IList<Look> looks)
    {
        var p = Geometry(src, r);
        int L = Math.Max(p.W, p.H), w = p.W;

        // noise first
        int nr = r["NOISE"], cn = r["COLOR NR"];
        if (nr > 0) Mix(p, Blur(p, Math.Max(1, (int)(L * 0.0009))), nr / 100f * 0.75f);
        if (cn > 0)
        {
            var soft = Blur(p, Math.Max(1, (int)(L * 0.004 * (0.4 + cn / 100.0))));
            float t = cn / 100f; var A = p.D; var S = soft.D;
            Parallel.For(0, p.H, y =>
            {
                for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
                {
                    float ya = (A[i + 2] * 54 + A[i + 1] * 183 + A[i] * 19) / 256f, ys = (S[i + 2] * 54 + S[i + 1] * 183 + S[i] * 19) / 256f;
                    for (int c = 0; c < 3; c++) { float clean = ya + (S[i + c] - ys); A[i + c] = (byte)Math.Clamp(A[i + c] + (clean - A[i + c]) * t + 0.5f, 0, 255); }
                }
            });
        }

        Table(p, TableA(r));

        // detail
        float tex = r["TEXTURE"] / 100f, cla = r["CLARITY"] / 100f, sha = r["SHARPEN"] / 100f, haze = Math.Max(0, r["DEHAZE"]) / 100f;
        float big = cla * 0.6f + haze * 0.25f;
        if (big != 0) Crisp(p, Math.Max(2, (int)(L * 0.018)), big);
        if (tex != 0) Crisp(p, Math.Max(1, (int)(L * 0.0017)), tex * 1.2f);
        if (sha > 0)
        {
            int rad = Math.Max(1, (int)((0.6 + r["RADIUS"] / 100.0 * 2.4) * L / 4000));
            Pix weight = null;
            float m = r["MASKING"] / 100f;
            if (m > 0)
            {
                var soft = Blur(p, Math.Max(1, (int)(L * 0.0008)));
                weight = new Pix(p.W, p.H);
                var A = p.D; var S = soft.D; var Wt = weight.D;
                Parallel.For(0, p.H, y =>
                {
                    for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
                    {
                        int edge = Math.Abs(A[i + 1] - S[i + 1]) * 7;
                        Wt[i] = (byte)Math.Clamp((1 - m) * 255 + m * Math.Min(255, edge), 0, 255);
                    }
                });
            }
            Crisp(p, rad, sha * 1.7f, weight);
        }

        if (r.Mist > 0) { var q = p.Clone(); MistGlow(q, r.Mist); Mix(p, q, r["FILA"] / 100f); }
        if (r.Look >= 0 && r.Look < looks.Count) Table(p, TableB(looks[r.Look], r["LOOKA"] / 100f));
        if (r.Fx > 0) { var q = p.Clone(); Pixel(q, r.Fx); Mix(p, q, r["FXA"] / 100f); }

        float vig = r["VIGNETTE"] / 100f;
        if (vig != 0) Vignette(p, vig);
        float gr = r["GRAIN"] / 100f;
        if (gr > 0) Grain(p, gr, r["GRAIN SIZE"] / 100f);
        if (r.Ratio == Ratios.Length - 1) Circle(p);
        return p;
    }

    /// Black / white mist: light taken from the picture and spread around it.
    static void MistGlow(Pix p, int level)
    {
        bool white = level > 3; int i0 = (level - 1) % 3;
        var set = white ? new[] { (0.06f, 0.24f, 0.002f), (0.11f, 0.44f, 0.004f), (0.18f, 0.72f, 0.008f) } : new[] { (0.02f, 0.28f, 0f), (0.04f, 0.52f, 0f), (0.07f, 0.90f, 0f) };
        var (take, spread, hz) = set[i0];
        float k = Math.Min(1, 512f / Math.Max(p.W, p.H));
        int sw = Math.Max(2, (int)(p.W * k)), sh = Math.Max(2, (int)(p.H * k));
        var small = new Pix(sw, sh);
        for (int y = 0; y < sh; y++) for (int x = 0; x < sw; x++)
        {
            int si = (Math.Min(p.H - 1, (int)(y / k)) * p.W + Math.Min(p.W - 1, (int)(x / k))) * 4, di = (y * sw + x) * 4;
            for (int c = 0; c < 3; c++)
            {
                float v = p.D[si + c] / 255f;
                v = white ? 0.9f * v + 0.6f * v * v * v : 0.3f * v + 1.7f * v * v * v;      // which parts glow
                small.D[di + c] = B8(v);
            }
            small.D[di + 3] = 255;
        }
        var r1 = Blur(small, 3); var r2 = Blur(small, 9); var r3 = Blur(small, 24);
        int W = p.W;
        Parallel.For(0, p.H, y =>
        {
            float fy = Math.Min(sh - 1.001f, y * k); int y0 = (int)fy; float ty = fy - y0;
            for (int x = 0; x < W; x++)
            {
                float fx = Math.Min(sw - 1.001f, x * k); int x0 = (int)fx; float tx = fx - x0;
                int i = (y * W + x) * 4, a0 = (y0 * sw + x0) * 4;
                for (int c = 0; c < 3; c++)
                {
                    int a = a0 + c;
                    float g1 = ((r1.D[a] * (1 - tx) + r1.D[a + 4] * tx) * (1 - ty) + (r1.D[a + sw * 4] * (1 - tx) + r1.D[a + sw * 4 + 4] * tx) * ty) / 255f;
                    float g2 = ((r2.D[a] * (1 - tx) + r2.D[a + 4] * tx) * (1 - ty) + (r2.D[a + sw * 4] * (1 - tx) + r2.D[a + sw * 4 + 4] * tx) * ty) / 255f;
                    float g3 = ((r3.D[a] * (1 - tx) + r3.D[a + 4] * tx) * (1 - ty) + (r3.D[a + sw * 4] * (1 - tx) + r3.D[a + sw * 4 + 4] * tx) * ty) / 255f;
                    float glow = (g1 * 0.45f + g2 * 0.33f + g3 * 0.22f) * spread;
                    p.D[i + c] = B8(glow + p.D[i + c] / 255f * (1 - take) + hz);
                }
            }
        });
    }

    /// 8BIT / 16BIT: big pixels and fewer colours.
    static void Pixel(Pix p, int level)
    {
        int blocks = level == 1 ? 120 : 240, cell = Math.Max(1, Math.Max(p.W, p.H) / blocks), steps = level == 1 ? 6 : 14;
        int cols = (p.W + cell - 1) / cell;
        Parallel.For(0, (p.H + cell - 1) / cell, by =>
        {
            var col = new byte[3];
            for (int bx = 0; bx < cols; bx++)
            {
                int cx = Math.Min(p.W - 1, bx * cell + cell / 2), cy = Math.Min(p.H - 1, by * cell + cell / 2), si = (cy * p.W + cx) * 4;
                for (int c = 0; c < 3; c++) col[c] = (byte)(Math.Round(p.D[si + c] / 255.0 * steps) / steps * 255);
                for (int y = by * cell; y < Math.Min(p.H, by * cell + cell); y++)
                    for (int x = bx * cell; x < Math.Min(p.W, bx * cell + cell); x++) { int i = (y * p.W + x) * 4; p.D[i] = col[0]; p.D[i + 1] = col[1]; p.D[i + 2] = col[2]; }
            }
        });
    }

    static void Vignette(Pix p, float v)
    {
        float half = MathF.Sqrt(p.W * (float)p.W + p.H * (float)p.H) / 2, a = Math.Min(1, Math.Abs(v)) * (v < 0 ? 0.92f : 0.8f), target = v < 0 ? 0 : 255;
        float k = MathF.Sqrt((float)p.W / p.H), sx = MathF.Sqrt(k), sy = 1 / MathF.Sqrt(k);
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < p.W; x++)
            {
                float dx = (x - p.W / 2f) / sx, dy = (y - p.H / 2f) / sy, d = MathF.Sqrt(dx * dx + dy * dy);
                float t = Math.Clamp((d - half * 0.38f) / (half * 0.68f), 0, 1) * a;
                int i = (y * p.W + x) * 4;
                for (int c = 0; c < 3; c++) p.D[i + c] = (byte)(p.D[i + c] + (target - p.D[i + c]) * t + 0.5f);
            }
        });
    }

    static void Grain(Pix p, float a, float size)
    {
        float cell = Math.Max(0.6f, Math.Max(p.W, p.H) / 2600f * (1 + size * 2.4f)), amount = a * 0.7f;
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < p.W; x++)
            {
                uint h = unchecked((uint)((int)(x / cell) * 73856093) ^ (uint)((int)(y / cell) * 19349663));
                h ^= h >> 13; h = unchecked(h * 0x5bd1e995); h ^= h >> 15;
                float n = ((h & 0xffff) / 65535f - 0.5f) * amount;                  // soft light around grey
                int i = (y * p.W + x) * 4;
                for (int c = 0; c < 3; c++) { float v = p.D[i + c] / 255f; v += n * 2 * v * (1 - v) * 1.6f; p.D[i + c] = B8(v); }
            }
        });
    }

    static void Circle(Pix p)
    {
        float cx = p.W / 2f, cy = p.H / 2f, r = Math.Min(p.W, p.H) / 2f;
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < p.W; x++)
            {
                float d = MathF.Sqrt((x + 0.5f - cx) * (x + 0.5f - cx) + (y + 0.5f - cy) * (y + 0.5f - cy)), t = Math.Clamp(r - d, 0, 1);
                int i = (y * p.W + x) * 4;
                for (int c = 0; c < 3; c++) p.D[i + c] = (byte)(p.D[i + c] * t);
            }
        });
    }

    /// Turn, mirror, straighten, crop to the ratio.
    static Pix Geometry(Pix src, Recipe r)
    {
        if (!r.Geometry) return src.Clone();
        using var b = ToBitmap(src);
        var rf = (r.Rot % 4) switch { 1 => RotateFlipType.Rotate90FlipNone, 2 => RotateFlipType.Rotate180FlipNone, 3 => RotateFlipType.Rotate270FlipNone, _ => RotateFlipType.RotateNoneFlipNone };
        b.RotateFlip(rf);
        if (r.Flip) b.RotateFlip(RotateFlipType.RotateNoneFlipX);
        double W = b.Width, H = b.Height, ang = r["ANG"] / 10.0 * Math.PI / 180;
        // straighten: zoom in so no corner is empty
        double c = Math.Abs(Math.Cos(ang)), s = Math.Abs(Math.Sin(ang));
        double fill = Math.Max((W * c + H * s) / W, (W * s + H * c) / H);
        double a = W / H, want = r.Ratio == 0 ? a : Ratios[Math.Min(r.Ratio, Ratios.Length - 1)].Item2;
        double cw = 1, ch = 1;
        if (want > a) ch = a / want; else cw = want / a;
        double size = r["CSIZE"] / 100.0;
        cw *= size; ch *= size;
        double ox = r["CX"] / 100.0 * (1 - cw) / 2, oy = r["CY"] / 100.0 * (1 - ch) / 2;
        int ow = Math.Max(2, (int)(W * cw)), oh = Math.Max(2, (int)(H * ch));
        using var o = new Bitmap(ow, oh, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(o))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.Clear(Color.Black);
            g.TranslateTransform(ow / 2f, oh / 2f);
            g.RotateTransform((float)(r["ANG"] / 10.0));
            g.ScaleTransform((float)fill, (float)fill);
            g.TranslateTransform((float)(-W / 2 - ox * W), (float)(-H / 2 - oy * H));
            g.DrawImage(b, 0, 0, (float)W, (float)H);
        }
        return FromBitmap(o);
    }

    /// 64 bins of brightness, 0…1.
    public static float[] Histogram(Pix p)
    {
        var h = new float[64];
        int step = Math.Max(1, p.W * p.H / 200000);
        for (int i = 0; i < p.W * p.H; i += step) { int j = i * 4; h[(p.D[j + 2] * 54 + p.D[j + 1] * 183 + p.D[j] * 19) >> 10]++; }
        float m = h.Max(); if (m > 0) for (int i = 0; i < 64; i++) h[i] = MathF.Sqrt(h[i] / m);
        return h;
    }

    // MARK: files

    static readonly string[] magickFirst = { ".heic", ".heif", ".dng", ".avif", ".cr2", ".cr3", ".nef", ".arw", ".raf", ".rw2", ".orf" };

    /// Any photo, turned upright. HEIC and RAW are read with the built-in decoder (no Windows extension needed).
    public static Bitmap Read(string path, int longest = 0)
    {
        var ext = Path.GetExtension(path).ToLowerInvariant();
        if (magickFirst.Contains(ext)) return ReadMagick(path, longest);
        try { return ReadWic(path, longest); }
        catch { return ReadMagick(path, longest); }
    }

    static Bitmap ReadMagick(string path, int longest)
    {
        using var img = new MagickImage(path);
        img.AutoOrient();
        if (longest > 0 && Math.Max(img.Width, img.Height) > longest) img.Thumbnail(new MagickGeometry((uint)longest, (uint)longest));
        img.Alpha(AlphaOption.Remove);
        int w = (int)img.Width, h = (int)img.Height;
        var bytes = img.ToByteArray(MagickFormat.Bgra);
        var bmp = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        var d = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        for (int y = 0; y < h; y++) Marshal.Copy(bytes, y * w * 4, d.Scan0 + y * d.Stride, w * 4);
        bmp.UnlockBits(d);
        return bmp;
    }

    static Bitmap ReadWic(string path, int longest)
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

    /// "4032×3024" without decoding the picture.
    public static string Size(string path)
    {
        try { var i = new MagickImageInfo(path); return $"{i.Width}×{i.Height}"; } catch { return ""; }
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
