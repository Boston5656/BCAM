using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Threading.Tasks;

namespace Safelight;

/// VHS and COMPACT, as on the phone: the picture is worked on small (that is where the softness comes from), then enlarged.
static class Tape
{
    static readonly Random rnd = new();

    public static void Run(Engine.Pix p, bool vhs)
    {
        int L = Math.Max(p.W, p.H);
        var s = Engine.Shrink(p, vhs ? 720 : 1000);
        if (s == p) s = p.Clone();
        if (vhs)
        {
            var luma = BlurX(s, 1);
            var chroma = BlurX(s, 8);
            var o = new Engine.Pix(s.W, s.H);
            for (int y = 0; y < s.H; y++)
                for (int x = 0; x < s.W; x++)
                {
                    int i = (y * s.W + x) * 4, cx = Math.Clamp(x - 3, 0, s.W - 1), cy = Math.Clamp(y + 1, 0, s.H - 1), j = (cy * s.W + cx) * 4;   // colour lags behind the picture
                    float yl = Y(luma.D, i), yc = Y(chroma.D, j);
                    for (int c = 0; c < 3; c++) o.D[i + c] = Engine.B8((yl + chroma.D[j + c] - yc) / 255f);
                    o.D[i + 3] = 255;
                }
            Engine.Crisp(o, 2, 0.6f);
            Controls(o, 1.15f, 0.9f);
            Tint(o, 1.05f, 0.99f, 0.94f, 0.035f, 0.03f, 0.05f);
            Grain(o, 3, 0.3f);
            Enlarge(o, p);
            // faint scan lines
            float pitch = p.H / 240f;
            Parallel.For(0, p.H, y =>
            {
                float t = (y % pitch) / pitch, k = t < 0.5f ? 1f : 0.82f;
                if (k >= 1) return;
                for (int x = 0; x < p.W; x++) { int i = (y * p.W + x) * 4; for (int c = 0; c < 3; c++) p.D[i + c] = (byte)(p.D[i + c] * k); }
            });
            // head-switching tear along the bottom, now and then a loose line somewhere else
            float u = p.W / 720f;
            Tear(p, p.H - (int)(p.H * 0.012f), (int)(p.H * 0.012f), (int)(rnd.Next(14, 34) * u));
            Tear(p, p.H - (int)(p.H * 0.022f), (int)(p.H * 0.01f), (int)(rnd.Next(3, 9) * u));
            if (rnd.Next(18) == 0) Tear(p, (int)(rnd.NextDouble() * 0.8 * p.H + 0.1 * p.H), Math.Max(1, (int)(p.H * 0.006f)), (int)(rnd.Next(-8, 8) * u));
        }
        else
        {
            var b = Engine.Blur(s, 1);
            var glow = b.Clone();
            for (int i = 0; i < glow.D.Length; i += 4)
                for (int c = 0; c < 3; c++) glow.D[i + c] = Engine.B8(((glow.D[i + c] / 255f - 0.5f) * 1.7f + 0.5f - 0.25f));
            glow = Engine.Blur(glow, 9);
            var gain = new[] { 0.36f, 0.33f, 0.34f };                   // b g r
            Engine.Crisp(b, 2, 0.55f);
            for (int i = 0; i < b.D.Length; i += 4)
                for (int c = 0; c < 3; c++) { float a = b.D[i + c] / 255f, g = glow.D[i + c] / 255f * gain[c]; b.D[i + c] = Engine.B8(1 - (1 - a) * (1 - g)); }
            Controls(b, 1.1f, 1f);
            Tint(b, 1.02f, 1f, 0.95f, 0.012f, 0.022f, 0.024f);
            Grain(b, 1, 0.16f);
            Enlarge(b, p);
        }
    }

    static float Y(byte[] d, int i) => d[i + 2] * 0.2126f + d[i + 1] * 0.7152f + d[i] * 0.0722f;

    static Engine.Pix BlurX(Engine.Pix s, int r)
    {
        var o = new Engine.Pix(s.W, s.H);
        Parallel.For(0, s.H, y =>
        {
            for (int c = 0; c < 3; c++)
            {
                int sum = 0, n = 2 * r + 1, row = y * s.W * 4;
                for (int k = -r; k <= r; k++) sum += s.D[row + Math.Clamp(k, 0, s.W - 1) * 4 + c];
                for (int x = 0; x < s.W; x++)
                {
                    o.D[row + x * 4 + c] = (byte)(sum / n);
                    sum += s.D[row + Math.Min(x + r + 1, s.W - 1) * 4 + c] - s.D[row + Math.Max(x - r, 0) * 4 + c];
                }
            }
            for (int x = 0; x < s.W; x++) o.D[(y * s.W + x) * 4 + 3] = 255;
        });
        return o;
    }

    static void Controls(Engine.Pix p, float sat, float con)
    {
        for (int i = 0; i < p.D.Length; i += 4)
        {
            float y = Y(p.D, i) / 255f;
            for (int c = 0; c < 3; c++) { float v = p.D[i + c] / 255f; v = y + (v - y) * sat; v = (v - 0.5f) * con + 0.5f; p.D[i + c] = Engine.B8(v); }
        }
    }

    static void Tint(Engine.Pix p, float gr, float gg, float gb, float lr, float lg, float lb)
    {
        for (int i = 0; i < p.D.Length; i += 4)
        {
            p.D[i + 2] = Engine.B8(p.D[i + 2] / 255f * gr + lr);
            p.D[i + 1] = Engine.B8(p.D[i + 1] / 255f * gg + lg);
            p.D[i] = Engine.B8(p.D[i] / 255f * gb + lb);
        }
    }

    static void Grain(Engine.Pix p, int stretch, float amount)
    {
        int seed = rnd.Next();
        for (int y = 0; y < p.H; y++)
            for (int x = 0; x < p.W; x++)
            {
                uint h = unchecked((uint)(x / stretch * 73856093) ^ (uint)(y * 19349663) ^ (uint)seed);
                h ^= h >> 13; h = unchecked(h * 0x5bd1e995); h ^= h >> 15;
                float n = ((h & 0xffff) / 65535f - 0.5f) * amount;
                int i = (y * p.W + x) * 4;
                for (int c = 0; c < 3; c++) { float v = p.D[i + c] / 255f; p.D[i + c] = Engine.B8(v + n * 2 * v * (1 - v) * 1.6f); }
            }
    }

    /// Small → the size of `to`, written into it.
    static void Enlarge(Engine.Pix s, Engine.Pix to)
    {
        using var b = Engine.ToBitmap(s);
        using var o = new Bitmap(to.W, to.H, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(o)) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.DrawImage(b, 0, 0, to.W, to.H); }
        var big = Engine.FromBitmap(o);
        Buffer.BlockCopy(big.D, 0, to.D, 0, to.D.Length);
    }

    static void Tear(Engine.Pix p, int y0, int h, int dx)
    {
        if (dx == 0) return;
        var row = new byte[p.W * 4];
        for (int y = Math.Max(0, y0); y < Math.Min(p.H, y0 + h); y++)
        {
            Buffer.BlockCopy(p.D, y * p.W * 4, row, 0, row.Length);
            for (int x = 0; x < p.W; x++) { int sx = Math.Clamp(x - dx, 0, p.W - 1); Buffer.BlockCopy(row, sx * 4, p.D, (y * p.W + x) * 4, 4); }
        }
    }
}

/// The phone's watermark: a bar under the photo with dot-matrix writing (BLACK / STEEL, with or without a frame).
static class Mark
{
    public sealed class Info { public string Line1 = "", Look = "", Date = ""; }
    public const string Name = "OSUMIKA";
    public const string Sub = "カメラシステム";
    /// STEEL materials, the same as the phone: the camera body's own surfaces.
    public static readonly string[] Themes = { "CARBON GLOSS", "CARBON MATTE", "BLACK", "WHITE", "METAL RED", "METAL BLUE", "LEATHER BLACK", "LEATHER BROWN" };
    static readonly string[] Tiles = { "carbon", "cmatte", null, null, "mred", "mblue", "lblack", "lbrown" };

    static Bitmap Load(string file)
    {
        try { return new Bitmap(System.IO.Path.Combine(AppContext.BaseDirectory, "Skins", file)); } catch { return null; }
    }

    static void Material(Graphics g, RectangleF area, int cw, int ch, int theme)
    {
        var st = g.Save(); g.SetClip(area);
        string t = Tiles[Math.Clamp(theme, 0, Tiles.Length - 1)];
        using var tile = t == null ? null : Load("skin_" + t + ".jpg");
        if (tile != null)
        {
            // the same surface as the camera body, at a size that keeps its grain fine on a big photo
            float T = Math.Max(64, MathF.Round(Math.Max(cw, ch) * 0.16f));
            using var tb = new TextureBrush(tile, WrapMode.Tile);
            tb.ScaleTransform(T / tile.Width, T / tile.Height);
            g.FillRectangle(tb, area);
            if (theme == 0) using (var coat = Load("coat_gloss.png")) if (coat != null) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.DrawImage(coat, 0, 0, cw, ch); }
        }
        else
        {
            bool dark = theme == 2;
            using var lg = new LinearGradientBrush(new PointF(0, 0), new PointF(cw, ch), Color.Black, Color.Black);
            lg.InterpolationColors = dark
                ? new ColorBlend { Colors = new[] { Color.FromArgb(33, 33, 33), Color.FromArgb(18, 18, 18), Color.FromArgb(13, 13, 13) }, Positions = new[] { 0f, 0.5f, 1f } }
                : new ColorBlend { Colors = new[] { Color.FromArgb(242, 242, 242), Color.FromArgb(227, 227, 227), Color.FromArgb(214, 214, 214) }, Positions = new[] { 0f, 0.5f, 1f } };
            g.FillRectangle(lg, area);
        }
        g.Restore(st);
    }

    public static Engine.Pix Render(Engine.Pix photo, int style, Info info, float scale, int theme = 0)
    {
        float W = photo.W, H = photo.H;
        bool portrait = H > W, frame = style == 2 || style == 4, steel = style == 3 || style == 4;
        float pad = frame ? MathF.Round(Math.Min(W, H) * 0.028f * Math.Min(1.2f, scale)) : 0;
        float barH = MathF.Round(W * (portrait ? (steel ? 0.15f : 0.13f) : (steel ? 0.10f : 0.085f)) * scale);
        int cw = (int)(W + pad * 2), ch = (int)(H + pad + barH);
        using var pic = Engine.ToBitmap(photo);
        using var o = new Bitmap(cw, ch, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(o))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            if (steel)
            {
                if (frame) Material(g, new RectangleF(0, 0, cw, ch), cw, ch, theme);
                else Material(g, new RectangleF(0, H, cw, barH), cw, ch, theme);
            }
            else g.Clear(Color.Black);
            if (steel && frame)
            {
                // a rounded window with a glass edge: hard white lip under it, the photo, a black rim, a faint light line round
                float rr = MathF.Round(Math.Min(W, H) * 0.03f), lw = Math.Max(2, Math.Min(W, H) * 0.0016f);
                var win = new RectangleF(pad, pad, W, H);
                using (var lip = Round(new RectangleF(pad, pad + Math.Max(2, lw * 1.6f), W, H), rr)) using (var b = new SolidBrush(Color.FromArgb(158, 255, 255, 255))) g.FillPath(b, lip);
                using (var wp = Round(win, rr))
                {
                    var st = g.Save(); g.SetClip(wp); g.DrawImage(pic, pad, pad, W, H); g.Restore(st);
                }
                using (var rim = Round(RectangleF.Inflate(win, -lw / 2, -lw / 2), rr - lw / 2)) using (var pen = new Pen(Color.FromArgb(191, 0, 0, 0), lw)) g.DrawPath(pen, rim);
                using (var ln = Round(RectangleF.Inflate(win, lw * 0.8f, lw * 0.8f), rr + lw * 0.8f)) using (var pen = new Pen(Color.FromArgb(56, 255, 255, 255), Math.Max(1, lw * 0.6f))) g.DrawPath(pen, ln);
            }
            else g.DrawImage(pic, pad, pad, W, H);
            float barY = pad + H;
            if (steel)
            {
                float mx = frame ? pad : MathF.Round(W * 0.018f), my = MathF.Round(barH * 0.16f), capH = barH - my * 2;
                var cap = new RectangleF(mx, barY + my, cw - mx * 2, capH);
                using (var lip = Round(new RectangleF(cap.X, cap.Y + Math.Max(2, capH * 0.03f), cap.Width, cap.Height), capH / 2)) using (var b = new SolidBrush(Color.FromArgb(191, 255, 255, 255))) g.FillPath(b, lip);
                using (var glass = Round(cap, capH / 2))
                {
                    using (var b = new SolidBrush(Color.FromArgb(5, 5, 5))) g.FillPath(b, glass);
                    var st = g.Save(); g.SetClip(glass);
                    Text(g, new RectangleF(mx + capH * 0.5f, barY + my, cw - mx * 2 - capH, capH), info, 0.62f, true);
                    g.Restore(st);
                }
            }
            else
            {
                float mx = frame ? pad + W * 0.02f : W * 0.035f;
                Text(g, new RectangleF(mx, barY, cw - mx * 2, barH), info, 0.6f, false);
            }
        }
        return Engine.FromBitmap(o);
    }

    static void Text(Graphics g, RectangleF a, Info info, float frac, bool grid)
    {
        string line2 = info.Look + " • " + info.Date;
        float left = Math.Max(Name.Length * 6 * 1.5f, Sub.Length * 6), right = Math.Max(info.Line1.Length, line2.Length) * 6;
        float p = Math.Min(a.Width / (left + 14 + right), a.Height * frac / 20.5f);
        if (p <= 0.3f) return;
        if (grid)
            using (var b = new SolidBrush(Color.FromArgb(14, 255, 255, 255)))
            {
                float r = p * 0.18f;
                for (float y = a.Y + p / 2; y < a.Bottom; y += p)
                    for (float x = a.X - a.Height * 0.3f; x < a.Right + a.Height * 0.3f; x += p) g.FillEllipse(b, x - r, y - r, r * 2, r * 2);
            }
        var white = Color.FromArgb(242, 242, 242); var grey = Color.FromArgb(140, 140, 140); var red = Color.FromArgb(255, 46, 46);
        float lh = 7 * 1.5f * p + 3 * p + 7 * p, ly = a.Y + (a.Height - lh) / 2;
        Dots(g, Name, a.X, ly, p * 1.5f, white);
        Dots(g, Sub, a.X, ly + 7 * 1.5f * p + 3 * p, p, grey);
        float ry = a.Y + (a.Height - 17 * p) / 2;
        Dots(g, info.Line1, a.Right - W(info.Line1, p), ry, p, white);
        string rest = " • " + info.Date;
        float x2 = a.Right - W(info.Look + rest, p);
        Dots(g, info.Look, x2, ry + 10 * p, p, red);
        Dots(g, rest, x2 + (Safelight.Dots.Measure(info.Look) + 1) * p, ry + 10 * p, p, grey);
    }

    static float W(string s, float p) => Safelight.Dots.Measure(s) * p;

    static void Dots(Graphics g, string s, float x, float y, float p, Color c)
    {
        using var b = new SolidBrush(c);
        float r = p * 0.4f;
        foreach (var (px, py) in Safelight.Dots.Points(s, out _))
            g.FillEllipse(b, x + (px + 0.5f) * p - r, y + (py + 0.5f) * p - r, r * 2, r * 2);
    }

    static GraphicsPath Round(RectangleF r, float rad)
    {
        var p = new GraphicsPath(); float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90); p.CloseFigure();
        return p;
    }

    /// What the camera wrote into the file: shutter • ISO • aperture.
    public static Info Read(string path, string look)
    {
        var i = new Info { Look = look, Date = File(path) };
        try
        {
            using var img = new ImageMagick.MagickImage();
            img.Ping(path);
            var ex = img.GetExifProfile();
            if (ex != null)
            {
                var parts = new System.Collections.Generic.List<string>();
                var t = ex.GetValue(ImageMagick.ExifTag.ExposureTime)?.Value;
                if (t != null && t.Value.Numerator > 0) { double s = t.Value.ToDouble(); parts.Add(s >= 1 ? $"{s:0.#}S" : $"1/{Math.Round(1 / s)}"); }
                var iso = ex.GetValue(ImageMagick.ExifTag.ISOSpeedRatings)?.Value;
                if (iso != null && iso.Length > 0) parts.Add("ISO" + iso[0]);
                var f = ex.GetValue(ImageMagick.ExifTag.FNumber)?.Value;
                if (f != null && f.Value.Numerator > 0) parts.Add("F" + f.Value.ToDouble().ToString("0.0", System.Globalization.CultureInfo.InvariantCulture));
                var d = ex.GetValue(ImageMagick.ExifTag.DateTimeOriginal)?.Value;
                if (!string.IsNullOrEmpty(d) && d.Length >= 16) i.Date = d[..4] + "." + d[5..7] + "." + d[8..10] + " " + d[11..16];
                i.Line1 = string.Join(" • ", parts);
            }
        }
        catch { }
        return i;
    }

    static string File(string path)
    {
        try { return System.IO.File.GetLastWriteTime(path).ToString("yyyy.MM.dd HH:mm"); } catch { return ""; }
    }
}
