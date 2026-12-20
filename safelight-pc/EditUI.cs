using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Linq;

namespace Safelight;

/// The iPhone's EPix: a fine bitmap of dots, one byte per dot = index into a list of inks. Everything on the edit screen is drawn with it.
sealed class EPix
{
    public const byte None = 0, On = 1, Mid = 2, Low = 3, Hi = 4, Fill = 5;
    public const int RunFrames = 14;
    public static readonly char[] Pool = "カメラフハッシホストンォョカメラフハッシホストン#?<>!ABCDEFGHJKMNPQRSTUVWXYZ0123456789".ToCharArray();
    public readonly int Cols, Rows;
    readonly byte[] a;
    public readonly List<Color> Inks;
    public int Run;                                     // > 0: letters run and lock in, left → right

    public EPix(int cols, int rows, Skin s)
    {
        Cols = Math.Max(1, cols); Rows = Math.Max(1, rows);
        a = new byte[Cols * Rows];
        Inks = new List<Color> { Color.Transparent, s.On, s.Mid, s.Low, s.Hi, s.On };
    }

    public byte Ink(Color c)
    {
        for (int i = 6; i < Inks.Count; i++) if (Inks[i].ToArgb() == c.ToArgb()) return (byte)i;
        if (Inks.Count >= 250) return On;
        Inks.Add(c); return (byte)(Inks.Count - 1);
    }

    public void Set(int x, int y, byte i) { if (x >= 0 && y >= 0 && x < Cols && y < Rows) a[y * Cols + x] = i; }
    public static int W(string s) => Dots.Measure(s);

    public void Text(string s, int x, int y, byte ink)
    {
        if (Run > 0)
        {
            int e = (RunFrames - Run) * 42, late = 60 + (Math.Abs(y) / 7) % 3 * 30;
            var a = s.ToCharArray();
            for (int n = 0; n < a.Length; n++)
                if (a[n] != ' ' && !ThaiDots.Glyphs.ContainsKey(a[n]) && e <= late + Math.Min(n, 9) * 45) a[n] = Pool[Math.Abs(Run * 7 + n * 13 + y * 5 + a[n]) % Pool.Length];
            s = new string(a);
        }
        foreach (var (px, py) in Dots.Points(s, out _)) Set(x + px, y + py, ink);
    }

    public void Icon(string[] rows, int x, int y, byte ink)
    {
        for (int j = 0; j < rows.Length; j++) for (int k = 0; k < rows[j].Length; k++) if (rows[j][k] == '#') Set(x + k, y + j, ink);
    }

    static int[] Inset(int w, int h)
    {
        double r = h / 2.0; var o = new int[h];
        for (int j = 0; j < h; j++) { double d = Math.Abs(j - (h - 1) / 2.0); o[j] = Math.Min(w / 2, Math.Max(0, (int)Math.Round(r - Math.Sqrt(Math.Max(0, r * r - d * d)) - 0.1))); }
        return o;
    }

    /// Solid capsule.
    public void Pill(int x, int y, int w, int h)
    {
        var e = Inset(w, h);
        for (int j = 0; j < h; j++) for (int k = e[j]; k < w - e[j]; k++) Set(x + k, y + j, Fill);
    }

    /// Outline of a capsule.
    public void Ring(int x, int y, int w, int h, byte ink)
    {
        var p = Inset(w, h);
        bool Inside(int k, int j) => j >= 0 && j < h && k >= p[j] && k < w - p[j];
        for (int j = 0; j < h; j++) for (int k = 0; k < w; k++)
            if (Inside(k, j) && !(Inside(k - 1, j) && Inside(k + 1, j) && Inside(k, j - 1) && Inside(k, j + 1))) Set(x + k, y + j, ink);
    }

    /// Round dots, `q` pixels apart; the fill of a pill is a little fatter so it reads as solid.
    public void Draw(Graphics g, float ox, float oy, float q, RectangleF? clip = null)
    {
        var paths = new GraphicsPath[Inks.Count];
        int y0 = 0, y1 = Rows;
        if (clip is RectangleF c) { y0 = Math.Max(0, (int)((c.Top - oy) / q) - 1); y1 = Math.Min(Rows, (int)((c.Bottom - oy) / q) + 2); }
        for (int y = y0; y < y1; y++)
            for (int x = 0; x < Cols; x++)
            {
                int i = a[y * Cols + x];
                if (i == 0) continue;
                float r = q * (i == Fill ? 0.62f : 0.5f);
                (paths[i] ??= new GraphicsPath()).AddEllipse(ox + (x + 0.5f) * q - r, oy + (y + 0.5f) * q - r, r * 2, r * 2);
            }
        for (int i = 1; i < Inks.Count; i++)
        {
            if (paths[i] == null) continue;
            using (var b = new SolidBrush(Inks[i])) g.FillPath(b, paths[i]);
            paths[i].Dispose();
        }
    }
}

/// Colours of the page: the dot colour, or black dots when the background is light (as on the phone).
sealed class Skin
{
    public Color On, Mid, Low, Hi;
    public static readonly Color[] Grounds = { Color.Black, Color.FromArgb(22, 22, 22), Color.FromArgb(128, 128, 128), Color.White };
    public static Color Dot = Color.FromArgb(245, 245, 245);    // the dot colour of the chosen skin
    public static Skin Of(int ground)
    {
        var lit = Dot;
        return ground switch
        {
            3 => new Skin { On = Gray(0.04), Mid = Gray(0.23), Low = Gray(0.74), Hi = Color.Black },
            2 => new Skin { On = Gray(0.03), Mid = Gray(0.08), Low = Gray(0.35), Hi = Color.Black },
            _ => new Skin { On = lit, Mid = Color.FromArgb(204, lit), Low = Color.FromArgb(92, lit), Hi = Gray(0.96) },
        };
    }
    static Color Gray(double v) { int c = (int)(v * 255); return Color.FromArgb(c, c, c); }
}

/// The phone's 9×9 icons.
static class EIcon
{
    public static readonly string[] Undo = { "..#......", ".##......", "######...", ".##...#..", "..#....#.", ".......#.", ".......#.", "......#..", "..####..." };
    public static readonly string[] Redo = { "......#..", "......##.", "...######", "..#...##.", ".#....#..", ".#.......", ".#.......", "..#......", "...####.." };
    public static readonly string[] Compare = { "#########", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#########" };
    public static readonly string[] Sides = { "####.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "####.####" };
    public static readonly string[] Min = { ".........", ".........", ".........", ".........", ".........", ".........", "#########", ".........", "........." };
    public static readonly string[] Max = { "#########", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#########" };
    public static readonly string[] Restore = { "..#######", "..#.....#", "#######.#", "#.....#.#", "#.....#.#", "#.....###", "#.....#..", "#.....#..", "#######.." };
    public static readonly string[] Close = { "#.......#", ".#.....#.", "..#...#..", "...#.#...", "....#....", "...#.#...", "..#...#..", ".#.....#.", "#.......#" };

    public static string[] Of(string g) => g switch
    {
        "LIGHTING" => new[] { "....#....", ".#.....#.", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".#.....#.", "....#...." },
        "COLOR" => new[] { "....#....", "....#....", "...###...", "..#####..", ".#######.", ".##.####.", ".##.####.", ".###.###.", "...###..." },
        "CURVE" => new[] { "#......##", "#.....#..", "#....#...", "#....#...", "#...#....", "#...#....", "#..#.....", "###......", "#########" },
        "GRADING" => new[] { "..##.##..", ".#..#..#.", "#...#...#", "#...#...#", "#########", "#..#.#..#", "#.#...#.#", ".#.....#.", "..#####.." },
        "DETAIL" => new[] { "....#....", "...###...", "...#.#...", "..##.##..", "..#...#..", ".##...##.", ".#.....#.", "##.....##", "#########" },
        "EFFECTS" => new[] { "...#.....", "...#.....", "..###...#", "#######..", "..###....", "...#...#.", "...#..###", ".......#.", ".#......." },
        "TONE FX" => new[] { "#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#########" },
        "STYLE" => new[] { ".......##", "......###", ".....###.", "....###..", "...###...", "..#.#....", ".###.....", "####.....", "##......." },
        "SAVE" => new[] { "....#....", "....#....", "....#....", "..#.#.#..", "...###...", "....#....", "#.......#", "#.......#", "#########" },
        "LIBRARY" => new[] { "##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", "........." },
        "BACKUP" => new[] { "..#####..", "..#...#..", "..#.#.#..", "..#.#.#..", "..#####..", "....#....", "..#.#.#..", "...###...", "....#...." },
        "MASK" => new[] { "..#.#.#..", ".........", "#...#...#", "...###...", "#..###..#", "...###...", "#...#...#", ".........", "..#.#.#.." },
        "WATERMARK" => new[] { "#########", "#.......#", "#.#...#.#", "#.##.##.#", "#.#.#.#.#", "#.#...#.#", "#.......#", "#########", "........." },
        "CROP" => new[] { "..#......", "..#......", "#######..", "..#...#..", "..#...#..", "..#...#..", "..#######", "......#..", "......#.." },
        _ => new[] { "....#....", "....#....", "...###...", "#########", ".#######.", "..#####..", "..#####..", ".##...##.", ".#.....#." },
    };
}

/// The colour wheel of GRADING, made of dots: hue runs counter-clockwise from the right, white in the middle.
static class Wheel
{
    public const int N = 49;
    static readonly Dictionary<int, Bitmap> cache = new();

    public static Bitmap Disc(int d)
    {
        if (cache.TryGetValue(d, out var b)) return b;
        b = new Bitmap(d, d, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(b))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var bg = new SolidBrush(Color.FromArgb(4, 4, 4))) g.FillEllipse(bg, 0, 0, d - 1, d - 1);
            float q = d / (float)N; double R = (N - 1) / 2.0;
            for (int y = 0; y < N; y++)
                for (int x = 0; x < N; x++)
                {
                    double dx = x - R, dy = R - y, z = Math.Sqrt(dx * dx + dy * dy);
                    if (z > R - 2.6) continue;
                    double h = (Math.Atan2(dy, dx) / (2 * Math.PI) + 1) % 1;
                    using var br = new SolidBrush(Tone(h, z / (R - 2.6)));
                    float r = q * 0.47f;
                    g.FillEllipse(br, (x + 0.5f) * q - r, (y + 0.5f) * q - r, r * 2, r * 2);
                }
        }
        cache[d] = b;
        return b;
    }

    /// Full colour at the rim, white in the middle.
    public static Color Tone(double h, double s)
    {
        double l = 1 - s * 0.46, a = Math.Min(l, 1 - l);
        int F(double n) { double k = (n + h * 12) % 12; return (int)Math.Round(255 * (l - a * Math.Max(-1, Math.Min(Math.Min(k - 3, 9 - k), 1)))); }
        return Color.FromArgb(Math.Clamp(F(0), 0, 255), Math.Clamp(F(8), 0, 255), Math.Clamp(F(4), 0, 255));
    }
}
