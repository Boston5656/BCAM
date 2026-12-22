using System;
using System.Drawing;
using System.Drawing.Drawing2D;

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

    static float[] Field(int cols, int rows, double t, double drain)
    {
        const double ca = 0.82, sa = 0.57; const int n = 4, pad = 4;
        int W = cols + pad * 2, H = rows + pad * 2;
        var sheets = new byte[n][];
        double span = cols * ca + rows * sa;
        for (int k = 0; k < n; k++)
        {
            var m = sheets[k] = new byte[W * H];
            double sp = 0.05 + k * 0.035, o = k * 17.3;
            for (int y = 0; y < H; y++)
                for (int x = 0; x < W; x++)
                {
                    double X = x - pad, Y = y - pad, A = (X * ca + Y * sa) * 0.012 - t * sp + o, B = (-X * sa + Y * ca) * 0.05 + o * 0.3;
                    double f = Sm(A + Sm(A * 0.7 + o, B * 0.4 + t * 0.01) * 2, B * 0.6 + Sm(A * 0.5 - o, B * 0.3) * 2.6);
                    double band = Math.Abs((f * 2.4) % 1 - 0.5);
                    double life = N2(A * 0.9 + k * 3.7, B * 0.25 + Math.Sin(t * 0.25 + k * 1.9) * 0.8 + t * 0.06);
                    double th = (0.19 - k * 0.012) * Math.Clamp((life - 0.25) * 2.6, 0, 1);
                    if (drain >= 0)
                    {
                        double pos = (X * ca + Y * sa) / span + (N2(X * 0.08, Y * 0.08 + k) - 0.5) * 0.25;
                        th *= Math.Clamp((pos - drain) * 5, 0, 1);
                    }
                    if (band < th) m[y * W + x] = (byte)Math.Min(255, (th - band) * 4000);
                }
        }
        byte At(int k, int x, int y) => sheets[k][(y + pad) * W + x + pad];
        var outp = new float[cols * rows];
        double[] bas = { 0.32, 0.48, 0.64, 0.82 };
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
                    v = Math.Max(0.18, 0.26 - shadow * 0.1);
                    if (drain >= 0 && (i * ca + j * sa) / span < drain + 0.1) v = 0;
                }
                else if (At(top, i - 1, j - 1) == 0 || At(top, i - 1, j) == 0 || At(top, i, j - 1) == 0) v = 1;
                else v = Math.Max(0.18, bas[top] * (0.6 + 0.4 * Math.Min(1, At(top, i, j) / 255.0 * 3.5)) * (1 - shadow * 0.55));
                outp[j * cols + i] = (float)v;
            }
        return outp;
    }

    /// One frame at `e` seconds. `pitch` = dot spacing in pixels.
    public static void Draw(Graphics g, float w, float h, double e, float pitch, Color dot, Color red)
    {
        g.Clear(Color.Black);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        double u = Math.Clamp((e - 0.8) / 1.2, 0, 1);
        if (u < 1)
        {
            int cols = (int)(w / pitch) + 1, rows = (int)(h / pitch) + 1;
            double grow = Math.Min(1, e / 0.5), gr = grow * grow * (3 - 2 * grow);
            var f = Field(cols, rows, e * 4.8 + u * u * 3, u > 0 ? u * u * 1.4 - 0.2 : -1);
            var paths = new GraphicsPath[5];
            for (int b = 0; b < 5; b++) paths[b] = new GraphicsPath();
            float R = pitch * 0.5f;
            for (int j = 0; j < rows; j++)
                for (int i = 0; i < cols; i++)
                {
                    double k = f[j * cols + i] * gr;
                    if (k < 0.06) continue;
                    float r = R * (float)Math.Min(1, k), x = i * pitch + pitch / 2, y = j * pitch + pitch / 2;
                    paths[Math.Min(4, (int)(k * 5))].AddEllipse(x - r, y - r, r * 2, r * 2);
                }
            for (int b = 0; b < 5; b++)
            {
                int a = (int)(255 * (0.3 + 0.7 * Math.Pow((b + 1) / 5.0, 2)));
                using var br = new SolidBrush(Color.FromArgb(a, dot));
                g.FillPath(br, paths[b]); paths[b].Dispose();
            }
        }
        // the small line, letters locking left to right
        double te = e - 1.95;
        if (te > 0)
        {
            const string line = "OSMK • SAFELIGHT";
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
