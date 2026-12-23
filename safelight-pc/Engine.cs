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
using System.Text.Json.Serialization;

namespace Safelight;

/// The same colour maths as the iPhone EDIT page (EditCore.c, built into osmk_core.dll).
static class Core
{
    public const int Count = 215;

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void bc_edit_cube(float[] v, int n, float[] output);

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern float bc_edit_curve(float[] p, float x);

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern float bc_edit_curve_free(float[] xy, float x);

    /// A free curve through its points (x, y pairs, x < 0 = none), exactly as on the phone.
    public static float CurveFree(float[] xy, float x)
    {
        try { return bc_edit_curve_free(xy, x); } catch { return x; }
    }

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
        ["GR_Positive"] = "OSMK•G POSI", ["GR_Negative"] = "OSMK•G NEX", ["GR_HighContrast_BW"] = "OSMK•G HC MONO", ["GR_Night"] = "OSMK•G NIGHT", ["PT_Red"] = "OSMK•PT RED", ["PT_Green"] = "OSMK•PT GREEN", ["PT_Blue"] = "OSMK•PT BLUE", ["PT_Yellow"] = "OSMK•PT YELLOW",
        ["HS_Natural"] = "OSMK•H NATURAL", ["HS_Portrait"] = "OSMK•H PORTRAIT", ["HS_Deep"] = "OSMK•H DEEP", ["HS_Mono"] = "OSMK•H MONO",
        ["DK_Film"] = "OSMK•DK FILM", ["JP_Clear"] = "OSMK•JP CLEAR", ["JP_Moss"] = "OSMK•JP MOSS", ["JP_Nex"] = "OSMK•JP NEX", ["JP_Toy"] = "OSMK•JP TOY", ["JP_Win"] = "OSMK•JP WIN", ["JP_Sepia"] = "OSMK•JP SEPIA", ["JP_Koyo"] = "OSMK•JP KOYO", ["8BIT_GameBoy"] = "TOYBOY", ["8BIT_Color"] = "TOY 8BIT", ["16BIT_Color"] = "TOY 16BIT",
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

/// A local adjustment, as on the phone: where (shape) and what (its own sliders).
sealed class Mask
{
    /// Kinds as on the phone: 0 LINEAR · 1 RADIAL · 2 CONE · 3 BRUSH · 5 BAND · 6 LASSO (4 PERSON is phone only).
    public static string Name(int t) => t switch { 0 => "LINEAR", 1 => "RADIAL", 2 => "CONE", 3 => "BRUSH", 5 => "BAND", 6 => "LASSO", _ => "MASK" };
    public static readonly int[] Shown = { 0, 1, 5, 2, 3, 6 };
    public static readonly string[] Ops = { "OWN", "ADD", "SUBTRACT", "INTERSECT" };
    public int Type;
    // lengths are parts of the picture's height; U = x / height, V = y / height (finished picture)
    public double U = 0.5, V = 0.5, A, Rx = 0.22, Ry = 0.22, S = 26, Reach = 0.6, R = 0.06;
    public int Edge = 50, Amt = 100;
    public bool Inv;
    public int Ex, Fo, Rd, Op;                    // EXPAND, FALLOFF, ROUND (RADIAL), how it joins the mask before it
    public int Rg, Rl = 50, Rhi = 100, Rs = 30, Rh = 30, Rw = 30;   // RANGE: 0 off · 1 LUM · 2 COLOR; low, high, soft, hue, width
    public static readonly string[] Ranges = { "OFF", "LUM", "COLOR" };
    public float[] RangeParams() => new float[] { Rg, Rl / 100f, Rhi / 100f, Rs / 100f, Rh, Rw / 100f };
    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void bc_range_apply(byte[] bgra, int w, int h, float[] rp, byte[] mask);
    /// RANGE: the mask only where the picture has that brightness or colour (the phone's C).
    public void Range(byte[] bgra, int w, int h, byte[] mask) { if (Rg == 0) return; try { bc_range_apply(bgra, w, h, RangeParams(), mask); } catch { } }
    public List<List<double>> Pts = new();        // brush strokes / the lasso ring: u, v, u, v …
    public Dictionary<string, int> Set = new();

    public int this[string k, int d]
    {
        get => k switch { "EDGE" => Edge, "AMT" => Amt, "SIZE" => (int)Math.Round(R * 500), "EXPAND" => Ex, "FALLOFF" => Fo, "ROUND" => Rd,
                       "RLOW" => Rl, "RHIGH" => Rhi, "RSOFT" => Rs, "RHUE" => Rh, "RWIDTH" => Rw, _ => Set.TryGetValue(k, out var x) ? x : d };
        set
        {
            switch (k)
            {
                case "EDGE": Edge = value; break; case "AMT": Amt = value; break; case "SIZE": R = value / 500.0; break;
                case "EXPAND": Ex = value; break; case "FALLOFF": Fo = value; break; case "ROUND": Rd = value; break;
                case "RLOW": Rl = value; break; case "RHIGH": Rhi = value; break; case "RSOFT": Rs = value; break; case "RHUE": Rh = value; break; case "RWIDTH": Rw = value; break;
                default: if (value == d) Set.Remove(k); else Set[k] = value; break;
            }
        }
    }
    /// It has a shape at all.
    [JsonIgnore] public bool Shaped => Amt > 0 && (Type != 3 || Pts.Count > 0) && (Type != 6 || (Pts.Count > 0 && Pts[0].Count >= 6));
    [JsonIgnore] public bool Works => Shaped && Set.Count > 0;
    public Mask Copy() => new() { Type = Type, U = U, V = V, A = A, Rx = Rx, Ry = Ry, S = S, Reach = Reach, R = R, Edge = Edge, Amt = Amt, Inv = Inv,
        Ex = Ex, Fo = Fo, Rd = Rd, Op = Op, Rg = Rg, Rl = Rl, Rhi = Rhi, Rs = Rs, Rh = Rh, Rw = Rw, Pts = Pts.Select(p => p.ToList()).ToList(), Set = new Dictionary<string, int>(Set) };

    /// LASSO: its middle (where the move knob sits).
    public void Centre()
    {
        if (Type != 6 || Pts.Count == 0 || Pts[0].Count < 2) return;
        double su = 0, sv = 0; int n = 0;
        for (int i = 0; i + 1 < Pts[0].Count; i += 2) { su += Pts[0][i]; sv += Pts[0][i + 1]; n++; }
        U = su / n; V = sv / n;
    }

    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern void bc_mask(float[] p, float[] pts, int n, float[] t, int w, int y0, int y1, byte[] o);
    [DllImport("osmk_core.dll", CallingConvention = CallingConvention.Cdecl)]
    static extern int bc_snap(byte[] grey, int w, int h, int x0, int y0, int x1, int y1, int[] o, int max);

    /// SNAP (no AI): the path along the strongest edges between two points of a grey picture. Pixels, start to end.
    public static List<(int x, int y)> Snap(byte[] grey, int w, int h, int x0, int y0, int x1, int y1)
    {
        var o = new int[1200]; var l = new List<(int, int)>();
        try { int n = bc_snap(grey, w, h, x0, y0, x1, y1, o, 600); for (int i = 0; i < n; i++) l.Add((o[i * 2], o[i * 2 + 1])); } catch { }
        return l;
    }

    /// The numbers the C core takes (MaskCore.h), the same as the phone's.
    public float[] Params(float amount)
    {
        float k = (float)(Math.PI / 180);
        return new float[] { Type, (float)U, (float)V, (float)A * k, (float)Rx, (float)Ry, (float)S * k, (float)(Type == 3 ? R : Reach), Edge / 100f, amount, Inv ? 1 : 0,
                             Ex / 100f, Fo / 100f, Rd / 100f };
    }
    public float[] Flat()
    {
        var o = new List<float>();
        var rings = Type == 6 ? Pts.Take(1) : Pts;
        foreach (var st in rings) for (int i = 0; i + 1 < st.Count; i += 2) { o.Add((float)st[i]); o.Add((float)st[i + 1]); o.Add(i == 0 ? 1 : 0); }
        if (o.Count == 0) o.AddRange(new float[] { 0, 0, 1 });
        return o.ToArray();
    }

    /// The mask as bytes for a picture w × h (strength × AMOUNT, inverted if asked), by the phone's C (MaskCore.c).
    public byte[] Picture(int w, int h, float amount = -1)
    {
        var o = new byte[w * h];
        var p = Params(amount < 0 ? Math.Clamp(Amt / 100f, 0, 1) : amount); var pts = Flat(); int n = Type == 3 || Type == 6 ? pts.Length / 3 : 0;
        var t = new float[] { 1f / h, 0, 0, 1f / h, 0, 0 };
        int bands = Math.Max(1, Math.Min(h, 12));
        try { System.Threading.Tasks.Parallel.For(0, bands, i => bc_mask(p, pts, n, t, w, h * i / bands, h * (i + 1) / bands, o)); } catch { }
        return o;
    }
}

/// Everything done to one photo, with the same keys as the iPhone's EditRecipe.
sealed class Recipe
{
    public Dictionary<string, int> V { get; set; } = new();
    public int Look { get; set; } = -1;
    public int Mist { get; set; }
    public int Fx { get; set; }
    public int Mark { get; set; }
    public int Ratio { get; set; }
    public int Rot { get; set; }
    public bool Flip { get; set; }
    public double Cx { get; set; } = 0.5;
    public double Cy { get; set; } = 0.5;
    public double Size { get; set; } = 1;
    public double Fw { get; set; } = -1;           // FREE frame: part of the width and height (-1 = one of the ratios)
    public double Fh { get; set; } = -1;
    public bool Lock { get; set; }
    public List<Mask> Masks { get; set; } = new();

    public static readonly Dictionary<string, int> Defaults = new() { ["BLEND"] = 50, ["RADIUS"] = 25, ["GRAIN SIZE"] = 30, ["LOOKA"] = 100, ["FILA"] = 100, ["FXA"] = 100, ["MKS"] = 50 };
    public static int Def(string k) => Defaults.TryGetValue(k, out var d) ? d : 0;

    public int this[string k]
    {
        get
        {
            if (k.Length > 0 && k[0] == '@') { var (i, q) = Part(k); return i >= 0 && i < Masks.Count ? Masks[i][q, MaskDef(q)] : MaskDef(q); }
            return V.TryGetValue(k, out var x) ? x : Def(k);
        }
        set
        {
            if (k.Length > 0 && k[0] == '@') { var (i, q) = Part(k); if (i >= 0 && i < Masks.Count) Masks[i][q, MaskDef(q)] = value; return; }
            if (value == Def(k)) V.Remove(k); else V[k] = value;
        }
    }
    // free curve: up to 16 points per channel, kept as mFXk / mFYk (0…1000), as on the phone
    public bool IsFree(int m) => V.ContainsKey(m + "FX0");
    public List<PointF> FreePoints(int m)
    {
        var o = new List<PointF>();
        for (int k = 0; k < 16; k++) if (V.TryGetValue(m + "FX" + k, out var x)) o.Add(new PointF(x / 1000f, (V.TryGetValue(m + "FY" + k, out var y) ? y : x) / 1000f));
        return o.OrderBy(p => p.X).ToList();
    }
    public void SetFree(int m, IEnumerable<PointF> pts)
    {
        for (int k = 0; k < 16; k++) { V.Remove(m + "FX" + k); V.Remove(m + "FY" + k); }
        int i = 0;
        foreach (var p in pts.OrderBy(p => p.X).Take(16))
        {
            V[m + "FX" + i] = (int)MathF.Round(Math.Clamp(p.X, 0, 1) * 1000); V[m + "FY" + i] = (int)MathF.Round(Math.Clamp(p.Y, 0, 1) * 1000); i++;
        }
    }
    public float[] FreeInput(int m)
    {
        var o = Enumerable.Repeat(-1f, 32).ToArray();
        var pts = FreePoints(m);
        for (int k = 0; k < Math.Min(16, pts.Count); k++) { o[k * 2] = pts[k].X; o[k * 2 + 1] = pts[k].Y; }
        return o;
    }
    public static int MaskDef(string q) => q switch { "EDGE" => 50, "AMT" => 100, "SIZE" => 30, _ => 0 };
    static (int, string) Part(string k) { var p = k[1..].Split(':', 2); return p.Length == 2 && int.TryParse(p[0], out var i) ? (i, p[1]) : (-1, ""); }

    public Recipe Copy()
    {
        var r = (Recipe)MemberwiseClone();
        r.V = new Dictionary<string, int>(V); r.Masks = Masks.Select(m => m.Copy()).ToList();
        return r;
    }
    [JsonIgnore] public string Json => System.Text.Json.JsonSerializer.Serialize(this, Opt);
    public static readonly System.Text.Json.JsonSerializerOptions Opt = new() { IncludeFields = true };
    public bool Same(Recipe o) => o != null && o.Json == Json;
    [JsonIgnore] public bool Empty => Json == new Recipe().Json;
    [JsonIgnore] public bool Circle => Fw < 0 && Ratio == Engine.Ratios.Length - 1;
    [JsonIgnore] public bool Cropped => Fw >= 0 ? Fw < 0.999 || Fh < 0.999 : Ratio > 0 || Size < 0.999;
    [JsonIgnore] public bool Geometry => Cropped || Rot != 0 || Flip || this["ANG"] != 0;

    /// Crop frame in a picture of the given size, top-left based (the phone's own maths).
    public RectangleF Frame(float W, float H)
    {
        if (W <= 0 || H <= 0) return RectangleF.Empty;
        double a = W / H, want = Ratio == 0 ? a : Engine.Ratios[Math.Min(Ratio, Engine.Ratios.Length - 1)].Item2;
        double w = 1, h = 1;
        if (want > a) h = a / want; else w = want / a;
        if (Fw >= 0) { w = Math.Clamp(Fw, 0.03, 1); h = Math.Clamp(Fh, 0.03, 1); }
        else { var k = Math.Clamp(Size, 0.08, 1); w *= k; h *= k; }
        double x = Math.Clamp(Cx, w / 2, 1 - w / 2), y = Math.Clamp(Cy, h / 2, 1 - h / 2);
        return new RectangleF((float)((x - w / 2) * W), (float)((y - h / 2) * H), (float)(w * W), (float)(h * H));
    }

    /// Puts the frame there (same kind of frame as now).
    public void Place(RectangleF f, float W, float H)
    {
        Cx = (f.X + f.Width / 2) / W; Cy = (f.Y + f.Height / 2) / H;
        if (Fw >= 0) { Fw = f.Width / W; Fh = f.Height / H; return; }
        var one = Copy(); one.Size = 1;
        Size = Math.Clamp(f.Width / Math.Max(1, one.Frame(W, H).Width), 0.08, 1);
    }

    public void Loosen(float W, float H, bool lk)
    {
        var f = Frame(W, H);
        Fw = f.Width / W; Fh = f.Height / H; Cx = (f.X + f.Width / 2) / W; Cy = (f.Y + f.Height / 2) / H;
        Ratio = 0; Size = 1; Lock = lk;
    }
    public void SquareUp() { Ratio = 0; Size = 1; Cx = 0.5; Cy = 0.5; Fw = -1; Fh = -1; Lock = false; }
    [JsonIgnore] public bool ShapeHeld => Fw < 0 || Lock;
    public void Turn() { Rot = (Rot + (Flip ? 3 : 1)) % 4; var x = Cx; Cx = 1 - Cy; Cy = x; (Fw, Fh) = (Fh, Fw); }
    public void Mirror() { Flip = !Flip; Cx = 1 - Cx; }

    /// The look without what belongs to one picture (presets, COPY).
    public Recipe Style()
    {
        var r = Copy(); r.SquareUp(); r.Rot = 0; r.Flip = false; r.V.Remove("ANG"); r.Masks = new();
        return r;
    }
    /// Puts a look on, keeping this picture's own frame and masks.
    public Recipe Wear(Recipe s)
    {
        var r = s.Copy();
        r.Ratio = Ratio; r.Rot = Rot; r.Flip = Flip; r.Cx = Cx; r.Cy = Cy; r.Size = Size; r.Fw = Fw; r.Fh = Fh; r.Lock = Lock;
        r.Masks = Masks.Select(m => m.Copy()).ToList();
        if (V.TryGetValue("ANG", out var a)) r.V["ANG"] = a; else r.V.Remove("ANG");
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
    public static readonly string[] MistNames = { "OFF", "BLACK 1/8", "BLACK 1/4", "BLACK 1/2", "WHITE 1/8", "WHITE 1/4", "WHITE 1/2", "CHROMIUM 1/8", "CHROMIUM 1/4", "CHROMIUM 1/2" };
    public static readonly string[] FxNames = { "OFF", "8BIT", "16BIT", "VHS", "COMPACT", "FILM" };
    public static readonly string[] MarkNames = { "OFF", "BLACK", "BLK FRAME", "STEEL", "STL FRAME" };
    public static readonly (string, double)[] Ratios = { ("ORIGINAL", 0), ("1:1", 1), ("5:4", 1.25), ("4:3", 4 / 3.0), ("3:2", 1.5), ("16:10", 1.6), ("16:9", 16 / 9.0),
        ("1.85:1", 1.85), ("21:9", 21 / 9.0), ("2.39:1", 2.39), ("4:5", 0.8), ("3:4", 0.75), ("2:3", 2 / 3.0), ("9:16", 9 / 16.0), ("CIRCLE", 1) };

    /// The phone's tool groups, in the phone's order.
    public static readonly string[] Groups = { "LIGHTING", "CURVE", "COLOR", "GRADING", "DETAIL", "EFFECTS", "TONE FX", "STYLE", "MASK", "CROP", "WATERMARK", "SAVE" };
    public static string[] Modes(string g) => g switch
    {
        "CURVE" => new[] { "RGB", "RED", "GREEN", "BLUE" },
        "COLOR" => new[] { "HUE", "SAT", "LUM" },
        "GRADING" => new[] { "SHADOW", "MID", "HIGH" },
        _ => Array.Empty<string>(),
    };
    public static Param[] Params(string g, int mode) => g switch
    {
        "LIGHTING" => new[] { new Param("EXPOSURE", "EXP", -100, 100, 20), new Param("CONTRAST"), new Param("HIGHLIGHT"), new Param("LIGHTS"), new Param("DARKS"), new Param("SHADOW"), new Param("WHITES"), new Param("BLACKS") },
        "COLOR" => new[] { new Param("TEMP"), new Param("TINT"), new Param("VIBRANCE"), new Param("SATURATION") }
                     .Concat(Hues.Select((h, i) => new Param(h, mode + "X" + h, hue: i))).ToArray(),
        "CURVE" => Points.Select(p => new Param(p, mode + "C" + p)).ToArray(),
        "GRADING" => new[] { new Param("HUE", mode + "GH", 0, 360), new Param("AMOUNT", mode + "GS", 0, 100), new Param("LUM", mode + "GL"), new Param("BLEND", "BLEND", 0, 100), new Param("BALANCE") },
        "DETAIL" => new[] { new Param("SHARPEN", lo: 0), new Param("RADIUS", lo: 0), new Param("MASKING", lo: 0), new Param("NOISE", lo: 0), new Param("COLOR NR", lo: 0) },
        "EFFECTS" => new[] { new Param("TEXTURE"), new Param("CLARITY"), new Param("DEHAZE"), new Param("VIGNETTE"), new Param("VIG SIZE", "VIGS"), new Param("VIG FEATHER", "VIGF"), new Param("VIG SHAPE", "VIGR"), new Param("GRAIN", lo: 0), new Param("GRAIN SIZE", lo: 0) },
        "TONE FX" => new[] { new Param("FILTER", "FILA", 0, 100), new Param("LUT", "LOOKA", 0, 100) },
        "STYLE" => new[] { new Param("AMOUNT", "FXA", 0, 100) },
        "CROP" => new[] { new Param("ANGLE", "ANG", -450, 450, 10) },
        "WATERMARK" => new[] { new Param("SIZE", "MKS", 0, 100) },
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
        for (int m = 0; m < 4; m++) o.AddRange(r.FreeInput(m));
        o.Add(r["LIGHTS"]); o.Add(r["DARKS"]);
        o.Add(r["GPRO"]);
        for (int z = 3; z <= 9; z++) { o.Add(r[z + "GH"]); o.Add(r[z + "GS"]); o.Add(r[z + "GL"]); }       // PRO wheels live at 3…9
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

    internal static byte B8(float v) => (byte)(Math.Clamp(v, 0, 1) * 255 + 0.5f);

    /// Box blur, three times (close to a gaussian).
    internal static Pix Blur(Pix s, int r)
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
    internal static void Mix(Pix a, Pix b, float t)
    {
        if (t <= 0.001f) return;
        var A = a.D; var B = b.D; int w = a.W;
        Parallel.For(0, a.H, y => { for (int i = y * w * 4, e = i + w * 4; i < e; i++) A[i] = (byte)Math.Clamp(A[i] + (B[i] - A[i]) * t + 0.5f, 0, 255); });
    }

    /// Unsharp mask: a + (a − blur)·amount (negative = softer).
    /// Detail that only changes brightness (no coloured fringes), as on the phone: + amount × (brightness − brightness of the blur).
    /// limit > 0 (0…1) holds back the big steps (strong edges) so CLARITY leaves no glow around them: d / (1 + |d| / limit).
    internal static void Crisp(Pix a, int r, float amount, Pix weight = null, float limit = 0)
    {
        var bl = Blur(a, r);
        if (amount < 0) { Mix(a, bl, -amount * 0.85f); return; }
        var A = a.D; var B = bl.D; var W = weight?.D; int w = a.W; float lim = limit * 255;
        Parallel.For(0, a.H, y =>
        {
            for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
            {
                float k = amount * (W == null ? 1 : W[i] / 255f);
                float d = (A[i + 2] - B[i + 2]) * 0.2126f + (A[i + 1] - B[i + 1]) * 0.7152f + (A[i] - B[i]) * 0.0722f;
                if (lim > 0) d /= 1 + Math.Abs(d) / lim;
                float add = d * k;
                for (int c = 0; c < 3; c++) A[i + c] = (byte)Math.Clamp(A[i + c] + add + 0.5f, 0, 255);
            }
        });
    }

    /// CLIP view (screen only, as on the phone): where a colour is at its very top it is lit red-orange,
    /// where all three are at the very bottom it is lit blue.
    public static void Clip(Pix p)
    {
        var A = p.D; int w = p.W;
        Parallel.For(0, p.H, y =>
        {
            for (int i = y * w * 4, e = i + w * 4; i < e; i += 4)
            {
                if (A[i] >= 254 || A[i + 1] >= 254 || A[i + 2] >= 254) { A[i + 2] = 255; A[i + 1] = 64; A[i] = 26; }
                else if (A[i] <= 1 && A[i + 1] <= 1 && A[i + 2] <= 1) { A[i + 2] = 26; A[i + 1] = 102; A[i] = 255; }
            }
        });
    }

    static float Ease(float v) => v == 0 ? 0 : MathF.Sign(v) * MathF.Pow(MathF.Abs(v), 1.6f);

    /// The whole edit, from an upright picture to the finished one.
    public static Pix Run(Pix src, Recipe r, IList<Look> looks, bool crop = true, Mark.Info mark = null)
    {
        var p = Geometry(src, r, crop);
        int L = Math.Max(p.W, p.H), w = p.W;

        // the sliders are fine at the start and strong only near the end (as on the phone): value^1.6
        int nr = (int)MathF.Round(Ease(r["NOISE"] / 100f) * 100), cn = (int)MathF.Round(Ease(r["COLOR NR"] / 100f) * 100);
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
        float tex = Ease(r["TEXTURE"] / 100f), cla = Ease(r["CLARITY"] / 100f), sha = Ease(r["SHARPEN"] / 100f), haze = Ease(Math.Max(0, r["DEHAZE"]) / 100f);
        float big = cla * 0.6f + haze * 0.25f;
        if (big > 0) Crisp(p, Math.Max(2, (int)(L * 0.018)), big * 1.3f, null, 0.12f);
        else if (big < 0) Crisp(p, Math.Max(2, (int)(L * 0.009)), big);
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

        if (crop)
            for (int i = 0; i < r.Masks.Count;)
            {
                // a mask and the ones joined to it (ADD / SUBTRACT / INTERSECT) make one shape, with the first one's sliders
                int j = i + 1; while (j < r.Masks.Count && r.Masks[j].Op != 0) j++;
                var mk = r.Masks[i];
                if (mk.Works)
                {
                    var a = mk.Picture(p.W, p.H);
                    mk.Range(p.D, p.W, p.H, a);
                    for (int q = i + 1; q < j; q++)
                    {
                        var o = r.Masks[q]; if (!o.Shaped) continue;
                        var b = o.Picture(p.W, p.H); int op = o.Op;
                        o.Range(p.D, p.W, p.H, b);
                        System.Threading.Tasks.Parallel.For(0, p.H, y =>
                        {
                            for (int x = y * p.W, e = x + p.W; x < e; x++)
                                a[x] = op == 1 ? Math.Max(a[x], b[x]) : op == 2 ? (byte)(a[x] * (255 - b[x]) / 255) : Math.Min(a[x], b[x]);
                        });
                    }
                    Masked(p, mk, a);
                }
                i = j;
            }

        if (r.Mist > 0) { var q = p.Clone(); if (r.Mist >= 7) Chroma(q, new[] { 0.0028f, 0.0055f, 0.010f }[Math.Min(2, r.Mist - 7)]); else MistGlow(q, r.Mist); Mix(p, q, r["FILA"] / 100f); }
        if (r.Look >= 0 && r.Look < looks.Count) Table(p, TableB(looks[r.Look], r["LOOKA"] / 100f));
        if (r.Fx > 0) { var q = p.Clone(); if (r.Fx <= 2) Pixel(q, r.Fx); else if (r.Fx == 5) Grain(q, 0.5f, 0.38f); else Tape.Run(q, r.Fx == 3); Mix(p, q, r["FXA"] / 100f); }

        float vig = Ease(r["VIGNETTE"] / 100f);
        if (vig != 0) Vignette(p, vig, r["VIGS"] / 100f, r["VIGF"] / 100f, r["VIGR"] / 100f);
        float gr = r["GRAIN"] / 100f;
        if (gr > 0) Grain(p, gr, r["GRAIN SIZE"] / 100f);
        if (crop && r.Circle) Circle(p);
        if (crop && mark != null && r.Mark > 0) p = Mark.Render(p, r.Mark, mark, 0.55f + r["MKS"] / 100f * 0.9f, r["MKT"]);
        return p;
    }

    /// One mask: the picture with the mask's own sliders, laid over where the mask is.
    static void Masked(Pix p, Mask m, byte[] a)
    {
        var mr = new Recipe(); foreach (var kv in m.Set) if (kv.Key != "BLUR") mr.V[kv.Key] = kv.Value;
        var q = p.Clone();
        Table(q, TableA(mr));
        int L = Math.Max(p.W, p.H);
        float cla = Ease(m.Set.GetValueOrDefault("CLARITY") / 100f), sha = Ease(m.Set.GetValueOrDefault("SHARPEN") / 100f), bl = m.Set.GetValueOrDefault("BLUR") / 100f;
        if (cla > 0) Crisp(q, Math.Max(2, (int)(L * 0.018)), cla * 0.6f * 1.3f, null, 0.12f);
        else if (cla < 0) Crisp(q, Math.Max(2, (int)(L * 0.009)), cla * 0.6f);
        if (sha > 0) Crisp(q, Math.Max(1, L / 2000), sha * 1.7f);
        if (bl > 0) q = Blur(q, Math.Max(1, (int)(L * 0.014 * bl * (0.4 + 0.6 * bl) / 1.7)));
        var P = p.D; var Qd = q.D; int w = p.W;
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < w; x++)
            {
                int t = a[y * w + x]; if (t == 0) continue;
                int i = (y * w + x) * 4;
                for (int c = 0; c < 3; c++) P[i + c] = (byte)((P[i + c] * (255 - t) + Qd[i + c] * t + 127) / 255);
            }
        });
    }

    /// Small copy (for the screen while a slider moves).
    public static Pix Shrink(Pix s, int longest)
    {
        if (Math.Max(s.W, s.H) <= longest) return s;
        using var b = ToBitmap(s);
        float k = longest / (float)Math.Max(s.W, s.H);
        using var t = new Bitmap(b, Math.Max(1, (int)(s.W * k)), Math.Max(1, (int)(s.H * k)));
        return FromBitmap(t);
    }

    /// CHROMIUM: red spreads out and blue pulls in from the centre, so edges get a rainbow (as on the phone).
    static void Chroma(Pix p, float k)
    {
        var s = p.Clone(); float cx = (p.W - 1) / 2f, cy = (p.H - 1) / 2f;
        float Sample(int c, float x, float y)
        {
            x = Math.Clamp(x, 0, p.W - 1.001f); y = Math.Clamp(y, 0, p.H - 1.001f);
            int x0 = (int)x, y0 = (int)y; float fx = x - x0, fy = y - y0;
            int i00 = (y0 * p.W + x0) * 4 + c, i10 = i00 + 4, i01 = i00 + p.W * 4, i11 = i01 + 4;
            return (s.D[i00] * (1 - fx) + s.D[i10] * fx) * (1 - fy) + (s.D[i01] * (1 - fx) + s.D[i11] * fx) * fy;
        }
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < p.W; x++)
            {
                int i = (y * p.W + x) * 4; float dx = x - cx, dy = y - cy;
                p.D[i + 2] = B8(Sample(2, cx + dx / (1 + k), cy + dy / (1 + k)) / 255f);   // red: drawn larger
                p.D[i + 0] = B8(Sample(0, cx + dx / (1 - k), cy + dy / (1 - k)) / 255f);   // blue: drawn smaller
            }
        });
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

    /// v: how deep (− dark, + light). size: − thicker band / + thinner (starts further out).
    /// feather: − hard edge / + very soft. shape: − round circle, 0 = follows the photo, + towards a rounded rectangle.
    static void Vignette(Pix p, float v, float size = 0, float feather = 0, float shape = 0)
    {
        float half = MathF.Sqrt(p.W * (float)p.W + p.H * (float)p.H) / 2, a = Math.Min(1, Math.Abs(v)) * (v < 0 ? 0.92f : 0.8f), target = v < 0 ? 0 : 255;
        float k = MathF.Sqrt((float)p.W / p.H), round = Math.Clamp(-shape, 0, 1);
        k = k + (1 - k) * round;                                     // − : the oval becomes a circle
        float sx = MathF.Sqrt(k), sy = 1 / MathF.Sqrt(k);
        float pw = 2 + Math.Max(0, shape) * 6;                       // + : towards a rounded rectangle
        float start = half * Math.Clamp(0.38f + size * 0.3f, 0.02f, 0.9f);
        float width = half * 0.68f * (feather >= 0 ? 1 + feather * 0.9f : 1 + feather * 0.88f);
        width = Math.Max(half * 0.03f, width);
        if (pw > 2.01f)
        {
            // a rectangle-ish shape measures the edge with its own aspect
            sx = p.W / 2f; sy = p.H / 2f;
            start = Math.Clamp(0.55f + size * 0.35f, 0.05f, 0.98f); width = Math.Max(0.02f, 0.5f * (feather >= 0 ? 1 + feather * 0.9f : 1 + feather * 0.88f));
        }
        Parallel.For(0, p.H, y =>
        {
            for (int x = 0; x < p.W; x++)
            {
                float dx = (x - p.W / 2f) / sx, dy = (y - p.H / 2f) / sy, d;
                if (pw > 2.01f) d = MathF.Pow(MathF.Pow(Math.Abs(dx), pw) + MathF.Pow(Math.Abs(dy), pw), 1 / pw);
                else d = MathF.Sqrt(dx * dx + dy * dy);
                float t = Math.Clamp((d - start) / width, 0, 1) * a;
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

    /// Turn, mirror, straighten (zoomed so no corner is empty), then the crop frame.
    public static Pix Geometry(Pix src, Recipe r, bool crop)
    {
        if (!r.Geometry) return src.Clone();
        using var b = ToBitmap(src);
        var rf = (r.Rot % 4) switch { 1 => RotateFlipType.Rotate90FlipNone, 2 => RotateFlipType.Rotate180FlipNone, 3 => RotateFlipType.Rotate270FlipNone, _ => RotateFlipType.RotateNoneFlipNone };
        b.RotateFlip(rf);
        if (r.Flip) b.RotateFlip(RotateFlipType.RotateNoneFlipX);
        float W = b.Width, H = b.Height;
        double deg = r["ANG"] / 10.0, ang = deg * Math.PI / 180;
        double grow = Math.Cos(Math.Abs(ang)) + Math.Sin(Math.Abs(ang)) * Math.Max(W / H, H / W);
        var f = crop && r.Cropped ? r.Frame(W, H) : new RectangleF(0, 0, W, H);
        int ow = Math.Max(2, (int)Math.Round(f.Width)), oh = Math.Max(2, (int)Math.Round(f.Height));
        using var o = new Bitmap(ow, oh, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(o))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.Clear(Color.Black);
            g.TranslateTransform(-f.X, -f.Y);
            g.TranslateTransform(W / 2, H / 2);
            g.RotateTransform((float)deg);
            g.ScaleTransform((float)grow, (float)grow);
            g.TranslateTransform(-W / 2, -H / 2);
            g.DrawImage(b, 0, 0, W, H);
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

    /// 64 bins each for red, green and blue (0…63, 64…127, 128…191), 0…1 against the tallest.
    public static float[] HistogramRGB(Pix p)
    {
        var h = new float[192];
        int step = Math.Max(1, p.W * p.H / 200000);
        for (int i = 0; i < p.W * p.H; i += step) { int j = i * 4; h[p.D[j + 2] >> 2]++; h[64 + (p.D[j + 1] >> 2)]++; h[128 + (p.D[j] >> 2)]++; }
        float m = 0; for (int i = 0; i < 192; i++) if (i % 64 != 0 && i % 64 != 63) m = Math.Max(m, h[i]);
        if (m <= 0) m = Math.Max(1, h.Max());
        for (int i = 0; i < 192; i++) h[i] = MathF.Min(1, MathF.Sqrt(h[i] / m));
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
        // a smaller picture is decoded small (JPEG / HEIC decoders scale while they read: much faster than reading it whole)
        var dec = BitmapDecoder.Create(fs, BitmapCreateOptions.IgnoreColorProfile | BitmapCreateOptions.PreservePixelFormat, longest > 0 ? BitmapCacheOption.None : BitmapCacheOption.OnLoad);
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
