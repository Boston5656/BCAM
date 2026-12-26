using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Threading.Tasks;

namespace Safelight;

/// DYNAMIC intro when Safelight opens: sheets of poured paint in dot matrix slide past each other (the upper sheet hides the
/// lower, throws a shadow, catches light on its top-left rim; patches swell and shrink), then the paint runs out along its
/// flow until the window is black, and one small line "OSMK • SAFELIGHT" locks in the middle. Same pattern as the iPhone.
static class LiquidIntro
{
    public const double Length = 3.3;
    static readonly int[] perm = MakePerm();
    static int[] MakePerm()
    {
        var p = new int[512]; for (int i = 0; i < 256; i++) p[i] = i;
        long s = 1234567;
        for (int i = 255; i > 0; i--) { s = s * 16807 % 2147483647; int j = (int)(s % (i + 1)); (p[i], p[j]) = (p[j], p[i]); }
        for (int i = 0; i < 256; i++) p[i + 256] = p[i];
        return p;
    }
    static double N2(double x, double y)
    {
        double fx = Math.Floor(x), fy = Math.Floor(y); int xi = (int)fx & 255, yi = (int)fy & 255;
        double xf = x - fx, yf = y - fy, u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf);
        double h(int a, int b) => perm[perm[xi + a] + yi + b] / 255.0;
        double top = h(0, 0) + (h(1, 0) - h(0, 0)) * u, bot = h(0, 1) + (h(1, 1) - h(0, 1)) * u;
        return top + (bot - top) * v;
    }
    static double Sm(double x, double y) => N2(x, y) * 0.72 + N2(x * 2.03 + 5.3, y * 2.03 + 1.7) * 0.28;

    // Flat arrays reused frame to frame; the four sheets and the drawing run on every core (as PourCore.c on the Mac / iPhone).
    static byte[] sheets = Array.Empty<byte>();
    static float[] field = Array.Empty<float>();
    static Bitmap frame;
    static int[] pixels = Array.Empty<int>();

    static void Sheet(int k, int cols, int rows, double t, double drain)
    {
        const double ca = 0.82, sa = 0.57; const int pad = 4;
        int W = cols + pad * 2, H = rows + pad * 2, off = k * W * H;
        double span = cols * ca + rows * sa, sp = 0.05 + k * 0.035, o = k * 17.3, lifeY = Math.Sin(t * 0.25 + k * 1.9) * 0.8 + t * 0.06;
        Array.Clear(sheets, off, W * H);
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++)
            {
                double X = x - pad, Y = y - pad, A = (X * ca + Y * sa) * 0.012 - t * sp + o, B = (-X * sa + Y * ca) * 0.05 + o * 0.3;
                double f = Sm(A + Sm(A * 0.7 + o, B * 0.4 + t * 0.01) * 2, B * 0.6 + Sm(A * 0.5 - o, B * 0.3) * 2.6);
                double band = Math.Abs((f * 2.4) % 1 - 0.5);
                double th = (0.19 - k * 0.012) * Math.Clamp((N2(A * 0.9 + k * 3.7, B * 0.25 + lifeY) - 0.25) * 2.6, 0, 1);
                if (drain >= 0)
                {
                    double pos = (X * ca + Y * sa) / span + (N2(X * 0.08, Y * 0.08 + k) - 0.5) * 0.25;
                    th *= Math.Clamp((pos - drain) * 5, 0, 1);
                }
                if (band < th) sheets[off + y * W + x] = (byte)Math.Min(255, (th - band) * 4000);
            }
    }

    /// The paint's dot sizes for the grid (0…1). `bg` ≥ 0: the size where there is no paint (the photo change: 0).
    public static float[] Field(int cols, int rows, double t, double drain, double bg = -1)
    {
        const double ca = 0.82, sa = 0.57; const int n = 4, pad = 4;
        int W = cols + pad * 2, H = rows + pad * 2;
        if (sheets.Length != n * W * H) sheets = new byte[n * W * H];
        if (field.Length != cols * rows) field = new float[cols * rows];
        Parallel.For(0, n, k => Sheet(k, cols, rows, t, drain));
        double span = cols * ca + rows * sa;
        double[] bas = { 0.32, 0.48, 0.64, 0.82 };
        var sh = sheets;
        byte At(int k, int x, int y) => sh[k * W * H + (y + pad) * W + x + pad];
        for (int j = 0; j < rows; j++)
            for (int i = 0; i < cols; i++)
            {
                int top = -1;
                for (int k = n - 1; k >= 0; k--) if (At(k, i, j) > 0) { top = k; break; }
                double shadow = 0;
                for (int k = top + 1; k < n; k++) { if (At(k, i - 1, j - 1) > 0) { shadow = 1; break; } if (At(k, i - 2, j - 2) > 0) { shadow = 0.6; break; } }
                double v;
                if (top < 0)
                {
                    v = bg >= 0 ? bg : Math.Max(0.18, 0.26 - shadow * 0.1);
                    if (drain >= 0 && (i * ca + j * sa) / span < drain + 0.1) v = 0;
                }
                else if (At(top, i - 1, j - 1) == 0 || At(top, i - 1, j) == 0 || At(top, i, j - 1) == 0) v = 1;
                else v = Math.Max(0.18, bas[top] * (0.6 + 0.4 * Math.Min(1, At(top, i, j) / 255.0 * 3.5)) * (1 - shadow * 0.55));
                field[j * cols + i] = (float)v;
            }
        return field;
    }

    /// The dots, drawn straight into pixels in bands on every core (no GraphicsPath: thousands of ellipses were the stutter).
    static void Raster(int w, int h, int cols, int rows, float pitch, float grow, Color dot)
    {
        if (pixels.Length != w * h) pixels = new int[w * h];
        Raster(pixels, w, h, cols, rows, pitch, grow, dot);
    }

    /// The paint's dots into `px` (premultiplied ARGB, w × h, transparent where there is none), on every core.
    public static void Raster(int[] px, int w, int h, int cols, int rows, float pitch, float grow, Color dot)
    {
        var f = field; float R = pitch * 0.5f;
        int bands = Math.Max(1, Environment.ProcessorCount * 2);
        Parallel.For(0, bands, bi =>
        {
            int y0 = h * bi / bands, y1 = h * (bi + 1) / bands;
            for (int y = y0; y < y1; y++)
            {
                int rowOff = y * w;
                Array.Clear(px, rowOff, w);
                int j = (int)(y / pitch); if (j >= rows) continue;
                float cy = j * pitch + pitch * 0.5f, dy = y + 0.5f - cy;
                for (int i = 0; i < cols; i++)
                {
                    float k = f[j * cols + i] * grow;
                    if (k < 0.06f) continue;
                    float rr = R * Math.Min(1f, k);
                    if (Math.Abs(dy) > rr + 1) continue;
                    int bucket = Math.Min(4, (int)(k * 5));
                    float q = (bucket + 1) / 5f, op = 0.3f + 0.7f * q * q;
                    float cx = i * pitch + pitch * 0.5f;
                    int xa = Math.Max(0, (int)(cx - rr - 1)), xb = Math.Min(w - 1, (int)(cx + rr + 1));
                    for (int x = xa; x <= xb; x++)
                    {
                        float dx = x + 0.5f - cx, cov = rr - MathF.Sqrt(dx * dx + dy * dy) + 0.5f;
                        if (cov <= 0) continue;
                        float a = Math.Min(1f, cov) * op;
                        int A = (int)(a * 255 + 0.5f);
                        if (A > (int)((uint)px[rowOff + x] >> 24))
                            px[rowOff + x] = (A << 24) | ((int)(dot.R * a + 0.5f) << 16) | ((int)(dot.G * a + 0.5f) << 8) | (int)(dot.B * a + 0.5f);
                    }
                }
            }
        });
    }

    /// One frame at `e` seconds. `pitch` = dot spacing in pixels.
    public static void Draw(Graphics g, float w, float h, double e, float pitch, Color dot, Color red)
    {
        g.Clear(Color.Black);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        double u = Math.Clamp((e - 0.8) / 1.2, 0, 1);
        if (u < 1)
        {
            int W = Math.Max(1, (int)w), H = Math.Max(1, (int)h);
            int cols = (int)(W / pitch) + 1, rows = (int)(H / pitch) + 1;
            double grow = Math.Min(1, e / 0.5), gr = grow * grow * (3 - 2 * grow);
            Field(cols, rows, e * 4.8 + u * u * 3, u > 0 ? u * u * 1.4 - 0.2 : -1);
            Raster(W, H, cols, rows, pitch, (float)gr, dot);
            if (frame == null || frame.Width != W || frame.Height != H) { frame?.Dispose(); frame = new Bitmap(W, H, PixelFormat.Format32bppPArgb); }
            var bd = frame.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            try
            {
                if (bd.Stride == W * 4) System.Runtime.InteropServices.Marshal.Copy(pixels, 0, bd.Scan0, W * H);
                else for (int y = 0; y < H; y++) System.Runtime.InteropServices.Marshal.Copy(pixels, y * W, bd.Scan0 + y * bd.Stride, W);
            }
            finally { frame.UnlockBits(bd); }
            g.CompositingMode = CompositingMode.SourceCopy;
            g.DrawImageUnscaled(frame, 0, 0);
            g.CompositingMode = CompositingMode.SourceOver;
        }
        // the small line, letters locking left to right
        double te = e - 1.95;
        if (te > 0)
        {
            const string line = "OSMK • BEWARE SAFELIGHT";
            float p = MathF.Max(2, MathF.Round(pitch * 0.32f));
            int shown = Math.Min(line.Length, (int)(te / 0.5 * line.Length) + 1);
            double fade = 1 - Math.Clamp((e - 2.95) / 0.35, 0, 1);
            float x = (w - Dots.Width(line, p)) / 2, y = (h - Dots.Height(p)) / 2;
            int alpha = (int)(255 * fade);
            string a = line.Substring(0, Math.Min(4, shown)), bullet = shown > 5 ? " •" : "", rest = shown > 6 ? line.Substring(6, shown - 6) : "";
            Dots.Draw(g, a, x, y, p, Color.FromArgb(alpha, 245, 245, 240));
            if (bullet != "") Dots.Draw(g, " •", x + Dots.Width("OSMK", p), y, p, Color.FromArgb(alpha, red));
            if (rest != "") Dots.Draw(g, rest, x + Dots.Width("OSMK • ", p), y, p, Color.FromArgb(alpha, 185, 185, 180));
        }
    }
}
