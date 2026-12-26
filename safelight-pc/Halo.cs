using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace Safelight;

/// HALO: what is picked sits in a glow of fine LEDs; a new pick buds off the old one like liquid glass (a soft neck between
/// the two, the old end shrinking and drawn in), about a third of a second. Same as the Mac (Oscillo.swift).
sealed class HaloAnim { public int Id = int.MinValue; public RectangleF To, From; public double T0, Dur = 0.3, Seen; }

/// POUR: the change of photo, as the intro's paint. Same as the Mac (Intro.swift).
sealed class PourState
{
    public double At, Seed, Ready = -1;
    public int[] Old, New;            // the old and new photo, fitted in the box as on the screen (premultiplied ARGB)
    public int W, H, Cols, Rows;
    public int[] OldCells, NewCells, Dots, Paint, Out;
    public byte[] Pick;
    public Bitmap Frame;
}

sealed partial class MainForm
{
    readonly Dictionary<string, HaloAnim> halos = new();
    readonly HashSet<L> haloLive = new();
    static readonly System.Diagnostics.Stopwatch fxClock = System.Diagnostics.Stopwatch.StartNew();
    static double FxNow => fxClock.Elapsed.TotalSeconds;
    int[] haloBuf = Array.Empty<int>();

    // MARK: HALO

    /// Draws the halo of `key` round `r` (the item `id`); a new `id` moves it there. `layer` is drawn again while it moves.
    /// Drawn before the items, so the photos and films paint over its inside and stay clear.
    void Halo(Graphics g, string key, int id, RectangleF r, float rad, L layer)
    {
        if (!halos.TryGetValue(key, out var h)) { h = new HaloAnim(); halos[key] = h; }
        double now = FxNow;
        if (h.Id == int.MinValue || now - h.Seen > 0.4) { h.Id = id; h.To = r; h.From = r; h.T0 = now - 10; }
        else if (id != h.Id)
        {
            var cur = HaloLerp(h.From, h.To, HaloEase((float)Math.Min(1, (now - h.T0) / h.Dur)));
            double dist = Math.Sqrt(Math.Pow(r.X + r.Width / 2 - cur.X - cur.Width / 2, 2) + Math.Pow(r.Y + r.Height / 2 - cur.Y - cur.Height / 2, 2)) / Math.Max(0.5, S(1f));
            h.From = cur; h.To = r; h.Id = id; h.T0 = now; h.Dur = Math.Min(0.45, 0.28 + dist / 2000);
        }
        else if (r != h.To)
        {
            // the same pick, scrolled: everything moves with it
            float dx = r.X - h.To.X, dy = r.Y - h.To.Y;
            h.From = new RectangleF(h.From.X + dx, h.From.Y + dy, h.From.Width, h.From.Height); h.To = r;
        }
        h.Seen = now;
        float u = (float)Math.Min(1, (now - h.T0) / h.Dur);
        if (u < 1) haloLive.Add(layer);
        DrawHalo(g, h, u, rad);
    }

    static float HaloEase(float u) => u <= 0 ? 0 : u >= 1 ? 1 : (u < 0.5f ? 4 * u * u * u : 1 - MathF.Pow(-2 * u + 2, 3) / 2);
    static RectangleF HaloLerp(RectangleF a, RectangleF b, float p) =>
        new(a.X + (b.X - a.X) * p, a.Y + (b.Y - a.Y) * p, a.Width + (b.Width - a.Width) * p, a.Height + (b.Height - a.Height) * p);
    static float RSdf(float x, float y, RectangleF r, float rad0)
    {
        float rad = Math.Min(rad0, Math.Min(r.Width / 2, r.Height / 2));
        float qx = Math.Abs(x - (r.X + r.Width / 2)) - (r.Width / 2 - rad), qy = Math.Abs(y - (r.Y + r.Height / 2)) - (r.Height / 2 - rad);
        float mx = Math.Max(qx, 0), my = Math.Max(qy, 0);
        return MathF.Sqrt(mx * mx + my * my) + Math.Min(Math.Max(qx, qy), 0) - rad;
    }
    static float SMin(float a, float b, float k) { float hh = Math.Max(k - Math.Abs(a - b), 0) / k; return Math.Min(a, b) - hh * hh * k * 0.25f; }

    void DrawHalo(Graphics g, HaloAnim h, float u, float rad)
    {
        float e = HaloEase(u), k = 1 - HaloEase(Math.Min(1, u / 0.9f));
        var head = HaloLerp(h.From, h.To, e);
        var tail = head;
        if (k > 0.02f)
        {
            var t0 = HaloLerp(h.From, head, e * 0.55f); float s = 0.35f + 0.65f * k;
            tail = new RectangleF(t0.X + t0.Width * (1 - s) / 2, t0.Y + t0.Height * (1 - s) / 2, t0.Width * s, t0.Height * s);
        }
        float p = S(2.6f), B = S(14f), edge = S(1.8f), neck = S(34f), radT = rad * Math.Max(0.6f, k), unit = S(0.95f);
        var box = RectangleF.Union(head, tail); box.Inflate(B + p * 2, B + p * 2);
        int bx = (int)MathF.Floor(box.X), by = (int)MathF.Floor(box.Y), W = (int)MathF.Ceiling(box.Width) + 1, H = (int)MathF.Ceiling(box.Height) + 1;
        if (W < 2 || H < 2) return;
        if (haloBuf.Length < W * H) haloBuf = new int[W * H];
        var buf = haloBuf; Array.Clear(buf, 0, W * H);
        int i0 = (int)MathF.Floor(box.X / p), i1 = (int)MathF.Ceiling(box.Right / p), j0 = (int)MathF.Floor(box.Y / p), j1 = (int)MathF.Ceiling(box.Bottom / p);
        var lit = Lit;
        // one LED: its soft glow, then its core (each pixel keeps the brightest)
        void Stamp(float cx, float cy, float r, float al)
        {
            int xa = Math.Max(0, (int)(cx - r - 1) - bx), xb = Math.Min(W - 1, (int)(cx + r + 1) - bx);
            int ya = Math.Max(0, (int)(cy - r - 1) - by), yb = Math.Min(H - 1, (int)(cy + r + 1) - by);
            for (int yy = ya; yy <= yb; yy++)
                for (int xx = xa; xx <= xb; xx++)
                {
                    float dx = xx + bx + 0.5f - cx, dy = yy + by + 0.5f - cy, cov = r - MathF.Sqrt(dx * dx + dy * dy) + 0.5f;
                    if (cov <= 0) continue;
                    float a = Math.Min(1f, cov) * al;
                    int A = (int)(a * 255 + 0.5f), o = yy * W + xx;
                    if (A > (int)((uint)buf[o] >> 24))
                        buf[o] = (A << 24) | ((int)(lit.R * a + 0.5f) << 16) | ((int)(lit.G * a + 0.5f) << 8) | (int)(lit.B * a + 0.5f);
                }
        }
        for (int j = j0; j <= j1; j++)
        {
            float y = j * p;
            for (int i = i0; i <= i1; i++)
            {
                float x = i * p;
                float ds = RSdf(x, y, head, rad), dt = RSdf(x, y, tail, radT), dd = SMin(ds, dt, neck), v = 0;
                if (dd < -S(0.6f))
                {
                    // inside: over either end (the photos) nothing; between them, the neck: a soft body of light
                    if (ds < -S(2f) || dt < -S(2f) || RSdf(x, y, h.To, rad) < -S(2f) || RSdf(x, y, h.From, rad) < -S(2f)) continue;
                    v = 0.28f + 0.22f * Math.Min(1, -dd / S(8f));
                }
                else if (dd < edge) v = 1;
                else if (dd < B) v = MathF.Pow(1 - (dd - edge) / (B - edge), 1.6f);
                if (v < 0.03f) continue;
                float al = 0.2f + 0.8f * (Math.Min(11, (int)(v * 12)) + 0.5f) / 12, r0 = (0.22f + 0.62f * v) * unit;
                Stamp(x, y, r0 * 1.9f, al * 0.22f);
                Stamp(x, y, r0, al);
            }
        }
        using var bmp = new Bitmap(W, H, PixelFormat.Format32bppPArgb);
        var bd = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
        try { for (int y = 0; y < H; y++) Marshal.Copy(buf, y * W, bd.Scan0 + y * bd.Stride, W); }
        finally { bmp.UnlockBits(bd); }
        g.DrawImageUnscaled(bmp, bx, by);
    }

    // MARK: POUR

    PourState pour;

    /// The photo as it sits in the box on the screen (fitted, black round it), as premultiplied ARGB.
    static int[] Fitted(Bitmap img, int w, int h)
    {
        using var bmp = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.Black);
            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBilinear;
            float k = Math.Min((float)w / img.Width, (float)h / img.Height), iw = img.Width * k, ih = img.Height * k;
            g.DrawImage(img, (w - iw) / 2, (h - ih) / 2, iw, ih);
        }
        var px = new int[w * h];
        var bd = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppPArgb);
        try { for (int y = 0; y < h; y++) Marshal.Copy(bd.Scan0 + y * bd.Stride, px, y * w, w); }
        finally { bmp.UnlockBits(bd); }
        return px;
    }
    static int[] Cells(int[] img, int w, int h, int cols, int rows, float pitch)
    {
        var c = new int[cols * rows];
        for (int j = 0; j < rows; j++)
            for (int i = 0; i < cols; i++)
            {
                int x = Math.Min(w - 1, (int)(i * pitch + pitch / 2)), y = Math.Min(h - 1, (int)(j * pitch + pitch / 2));
                c[j * cols + i] = img[y * w + x];
            }
        return c;
    }

    /// Starts the change from the photo shown now (nothing when there is none, or while cropping).
    void StartPour(Bitmap old)
    {
        if (old == null || introAt != null || screen != "edit" || Cropping || photoRect.Width < S(80f) || photoRect.Height < S(60f)) return;
        int w = (int)photoRect.Width, h = (int)photoRect.Height;
        var p = new PourState { At = FxNow, Seed = Random.Shared.NextDouble() * 40, W = w, H = h };
        p.Old = pour?.New != null && pour.W == w && pour.H == h ? pour.New : Fitted(old, w, h);
        float pitch = MathF.Max(6, MathF.Round(S(4.5f)));
        p.Cols = (int)(w / pitch) + 1; p.Rows = (int)(h / pitch) + 1;
        p.OldCells = Cells(p.Old, w, h, p.Cols, p.Rows, pitch);
        p.Pick = new byte[p.Cols * p.Rows];
        p.Dots = new int[w * h]; p.Paint = new int[w * h]; p.Out = new int[w * h];
        p.Frame = new Bitmap(w, h, PixelFormat.Format32bppPArgb);
        pour?.Frame?.Dispose();
        pour = p;
    }

    void EndPour() { pour?.Frame?.Dispose(); pour = null; Dirty(L.Photo); }

    void PourTick()
    {
        var p = pour;
        if (p == null) return;
        if (Cropping || screen != "edit" || (int)photoRect.Width != p.W || (int)photoRect.Height != p.H) { EndPour(); return; }
        double e = FxNow - p.At;
        int w = p.W, h = p.H, cols = p.Cols, rows = p.Rows;
        float pitch = MathF.Max(6, MathF.Round(S(4.5f)));
        // the new photo, as soon as it is drawn
        if (p.New == null && (shown ?? original) is Bitmap nb) { p.New = Fitted(nb, w, h); p.NewCells = Cells(p.New, w, h, cols, rows, pitch); p.Ready = e; }
        if (p.New == null && e > 3) { EndPour(); return; }
        double drainAt = p.Ready >= 0 ? Math.Max(0.36, p.Ready + 0.05) : 1e9;
        double du = Math.Clamp((e - drainAt) / 0.42, 0, 1), fadeOut = Math.Clamp((e - drainAt - 0.42) / 0.15, 0, 1);
        if (fadeOut >= 1) { EndPour(); return; }
        double g0 = Math.Clamp((e - 0.03) / 0.2, 0, 1); float grow = (float)(g0 * g0 * (3 - 2 * g0));
        double drain = du > 0 ? du * du * 1.4 - 0.2 : -1, inA = Math.Clamp(1 - e / 0.16, 0, 1);
        // which cells the paint has drained from: there the new photo shows
        if (drain >= 0 && p.NewCells != null)
        {
            double ca = 0.82, sa = 0.57, span = cols * ca + rows * sa;
            for (int j = 0; j < rows; j++) for (int i = 0; i < cols; i++) p.Pick[j * cols + i] = (byte)((i * ca + j * sa) / span < drain + 0.06 ? 1 : 0);
        }
        // the paint, then the photo in dots, then all of it together, on every core
        LiquidIntro.Field(cols, rows, p.Seed + e * 3.6, drain, 0);
        LiquidIntro.Raster(p.Paint, w, h, cols, rows, pitch, grow, Lit);
        float rad = pitch * 0.42f, dA = (float)(1 - Math.Max(inA, fadeOut)), oA = (float)inA, nA = (float)fadeOut;
        var oldC = p.OldCells; var newC = p.NewCells; var pick = p.Pick; bool useNew = drain >= 0 && newC != null;
        var outp = p.Out; var paint = p.Paint; var oldPx = p.Old; var newPx = p.New;
        int bands = Math.Max(1, Environment.ProcessorCount * 2);
        Parallel.For(0, bands, bi =>
        {
            int y0 = h * bi / bands, y1 = h * (bi + 1) / bands;
            for (int y = y0; y < y1; y++)
            {
                int j = Math.Min(rows - 1, (int)(y / pitch));
                float cy = j * pitch + pitch * 0.5f, dy = y + 0.5f - cy;
                for (int x = 0; x < w; x++)
                {
                    int i = Math.Min(cols - 1, (int)(x / pitch)), o = y * w + x;
                    float cx = i * pitch + pitch * 0.5f, dx = x + 0.5f - cx;
                    float cov = Math.Clamp(rad - MathF.Sqrt(dx * dx + dy * dy) + 0.5f, 0, 1) * dA;
                    int c = (useNew && pick[j * cols + i] == 1 ? newC : oldC)[j * cols + i];
                    // the whole old photo (fading), the dot over it, the paint over that, the whole new photo (coming back)
                    float r = 0, gg = 0, b = 0;
                    if (oA > 0) { int q = oldPx[o]; r = ((q >> 16) & 255) * oA; gg = ((q >> 8) & 255) * oA; b = (q & 255) * oA; }
                    r = ((c >> 16) & 255) * cov + r * (1 - cov); gg = ((c >> 8) & 255) * cov + gg * (1 - cov); b = (c & 255) * cov + b * (1 - cov);
                    int pp = paint[o]; float pa = ((uint)pp >> 24) / 255f;
                    if (pa > 0) { r = ((pp >> 16) & 255) + r * (1 - pa); gg = ((pp >> 8) & 255) + gg * (1 - pa); b = (pp & 255) + b * (1 - pa); }
                    if (nA > 0 && newPx != null) { int q = newPx[o]; r = ((q >> 16) & 255) * nA + r * (1 - nA); gg = ((q >> 8) & 255) * nA + gg * (1 - nA); b = (q & 255) * nA + b * (1 - nA); }
                    outp[o] = (255 << 24) | (Math.Min(255, (int)(r + 0.5f)) << 16) | (Math.Min(255, (int)(gg + 0.5f)) << 8) | Math.Min(255, (int)(b + 0.5f));
                }
            }
        });
        var bd = p.Frame.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
        try { for (int y = 0; y < h; y++) Marshal.Copy(outp, y * w, bd.Scan0 + y * bd.Stride, w); }
        finally { p.Frame.UnlockBits(bd); }
    }
}
