#include "PourCore.h"
#include <math.h>
#include <string.h>

#define PAD 4
static int perm[512];
static int ready = 0;
static void setup(void) {
    if (ready) return;
    int p[256]; for (int i = 0; i < 256; i++) p[i] = i;
    long long s = 1234567;
    for (int i = 255; i > 0; i--) { s = s * 16807 % 2147483647; int j = (int)(s % (i + 1)); int t = p[i]; p[i] = p[j]; p[j] = t; }
    for (int i = 0; i < 512; i++) perm[i] = p[i & 255];
    ready = 1;
}
static inline double n2(double x, double y) {
    double fx = floor(x), fy = floor(y); int xi = (int)fx & 255, yi = (int)fy & 255;
    double xf = x - fx, yf = y - fy, u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf);
    double h00 = perm[perm[xi] + yi] / 255.0, h10 = perm[perm[xi + 1] + yi] / 255.0;
    double h01 = perm[perm[xi] + yi + 1] / 255.0, h11 = perm[perm[xi + 1] + yi + 1] / 255.0;
    double top = h00 + (h10 - h00) * u, bot = h01 + (h11 - h01) * u;
    return top + (bot - top) * v;
}
static inline double sm(double x, double y) { return n2(x, y) * 0.72 + n2(x * 2.03 + 5.3, y * 2.03 + 1.7) * 0.28; }
static inline double clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }

int pour_sheet_size(int cols, int rows) { return (cols + PAD * 2) * (rows + PAD * 2); }

void pour_sheet(uint8_t *m, int cols, int rows, double t, double drain, int k) {
    setup();
    const double ca = 0.82, sa = 0.57;
    int W = cols + PAD * 2, H = rows + PAD * 2;
    double span = cols * ca + rows * sa, sp = 0.05 + k * 0.035, o = k * 17.3;
    double lifeY = sin(t * 0.25 + k * 1.9) * 0.8 + t * 0.06;
    memset(m, 0, (size_t)W * H);
    for (int y = 0; y < H; y++) {
        double Y = y - PAD;
        for (int x = 0; x < W; x++) {
            double X = x - PAD;
            double A = (X * ca + Y * sa) * 0.012 - t * sp + o, B = (-X * sa + Y * ca) * 0.05 + o * 0.3;
            double f = sm(A + sm(A * 0.7 + o, B * 0.4 + t * 0.01) * 2, B * 0.6 + sm(A * 0.5 - o, B * 0.3) * 2.6);
            double band = fabs(fmod(f * 2.4, 1.0) - 0.5);
            double th = (0.19 - k * 0.012) * clamp01((n2(A * 0.9 + k * 3.7, B * 0.25 + lifeY) - 0.25) * 2.6);
            if (drain >= 0) {
                double pos = (X * ca + Y * sa) / span + (n2(X * 0.08, Y * 0.08 + k) - 0.5) * 0.25;
                th *= clamp01((pos - drain) * 5);
            }
            if (band < th) { double v = (th - band) * 4000; m[y * W + x] = (uint8_t)(v > 255 ? 255 : v); }
        }
    }
}

void pour_combine(const uint8_t *sheets, float *out, int cols, int rows, double drain) { pour_combine_bg(sheets, out, cols, rows, drain, -1); }

void pour_combine_bg(const uint8_t *sheets, float *out, int cols, int rows, double drain, double bg) {
    const double ca = 0.82, sa = 0.57, base[4] = {0.32, 0.48, 0.64, 0.82};
    int W = cols + PAD * 2, H = rows + PAD * 2, n = 4;
    double span = cols * ca + rows * sa;
    #define AT(k, x, y) sheets[(size_t)(k) * W * H + ((y) + PAD) * W + (x) + PAD]
    for (int j = 0; j < rows; j++) for (int i = 0; i < cols; i++) {
        int top = -1;
        for (int k = n - 1; k >= 0; k--) if (AT(k, i, j) > 0) { top = k; break; }
        double shadow = 0;
        for (int k = top + 1; k < n; k++) { if (AT(k, i - 1, j - 1) > 0) { shadow = 1; break; } if (AT(k, i - 2, j - 2) > 0) { shadow = 0.6; break; } }
        double v;
        if (top < 0) {
            v = bg >= 0 ? bg : fmax(0.18, 0.26 - shadow * 0.1);
            if (drain >= 0 && (i * ca + j * sa) / span < drain + 0.1) v = 0;
        } else if (AT(top, i - 1, j - 1) == 0 || AT(top, i - 1, j) == 0 || AT(top, i, j - 1) == 0) v = 1;
        else {
            double d = AT(top, i, j) / 255.0;
            v = fmax(0.18, base[top] * (0.6 + 0.4 * fmin(1, d * 3.5)) * (1 - shadow * 0.55));
        }
        out[j * cols + i] = (float)v;
    }
    #undef AT
}

void pour_raster(uint8_t *px, int stride, int w, int h, int y0, int y1, const float *f, int cols, int rows,
                 float pitch, float grow, uint8_t r, uint8_t g, uint8_t b) {
    if (y1 > h) y1 = h;
    float R = pitch * 0.5f;
    for (int y = y0; y < y1; y++) {
        uint8_t *row = px + (size_t)y * stride;
        memset(row, 0, (size_t)w * 4);
        int j = (int)(y / pitch); if (j >= rows) continue;
        float cy = j * pitch + pitch * 0.5f, dy = y + 0.5f - cy;
        for (int i = 0; i < cols; i++) {
            float k = f[j * cols + i] * grow;
            if (k < 0.06f) continue;
            float rr = R * (k < 1 ? k : 1);
            int bucket = (int)(k * 5); if (bucket > 4) bucket = 4;
            float q = (bucket + 1) / 5.0f, op = 0.3f + 0.7f * q * q;
            if (fabsf(dy) > rr + 1) continue;
            float cx = i * pitch + pitch * 0.5f;
            int xa = (int)(cx - rr - 1), xb = (int)(cx + rr + 1); if (xa < 0) xa = 0; if (xb >= w) xb = w - 1;
            for (int x = xa; x <= xb; x++) {
                float dx = x + 0.5f - cx, d = sqrtf(dx * dx + dy * dy), cov = rr - d + 0.5f;
                if (cov <= 0) continue;
                if (cov > 1) cov = 1;
                float a = cov * op;
                uint8_t *p = row + x * 4;
                int A = (int)(a * 255 + 0.5f);
                if (A > p[3]) { p[0] = (uint8_t)(r * a + 0.5f); p[1] = (uint8_t)(g * a + 0.5f); p[2] = (uint8_t)(b * a + 0.5f); p[3] = (uint8_t)A; }
            }
        }
    }
}

void pour_dots(uint8_t *px, int stride, int w, int h, int y0, int y1, const uint8_t *a, const uint8_t *b, const uint8_t *pick,
               int cols, int rows, float pitch, float rad) {
    if (y1 > h) y1 = h;
    for (int y = y0; y < y1; y++) {
        uint8_t *row = px + (size_t)y * stride;
        memset(row, 0, (size_t)w * 4);
        int j = (int)(y / pitch); if (j >= rows) continue;
        float cy = j * pitch + pitch * 0.5f, dy = y + 0.5f - cy;
        if (fabsf(dy) > rad + 1) continue;
        for (int i = 0; i < cols; i++) {
            const uint8_t *c = ((b && pick && pick[j * cols + i]) ? b : a) + ((size_t)j * cols + i) * 4;
            float cx = i * pitch + pitch * 0.5f;
            int xa = (int)(cx - rad - 1), xb = (int)(cx + rad + 1); if (xa < 0) xa = 0; if (xb >= w) xb = w - 1;
            for (int x = xa; x <= xb; x++) {
                float dx = x + 0.5f - cx, d = sqrtf(dx * dx + dy * dy), cov = rad - d + 0.5f;
                if (cov <= 0) continue;
                if (cov > 1) cov = 1;
                uint8_t *p = row + x * 4;
                int A = (int)(cov * 255 + 0.5f);
                if (A > p[3]) { p[0] = (uint8_t)(c[0] * cov + 0.5f); p[1] = (uint8_t)(c[1] * cov + 0.5f); p[2] = (uint8_t)(c[2] * cov + 0.5f); p[3] = (uint8_t)A; }
            }
        }
    }
}
