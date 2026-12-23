#include "EditCore.h"
#include <math.h>
#include <string.h>

static inline float cl(float x) { return x < 0 ? 0 : (x > 1 ? 1 : x); }
static inline float luma(const float *c) { return 0.2126f * c[0] + 0.7152f * c[1] + 0.0722f * c[2]; }

typedef struct { float y[5], d[5]; int flat; } Curve;

static void setup(const float *p, Curve *c) {
    float s[4];
    c->flat = 1;
    for (int i = 0; i < 5; i++) { c->y[i] = cl(i / 4.0f + p[i] / 200); if (fabsf(p[i]) > 0.01f) c->flat = 0; }
    for (int i = 0; i < 4; i++) s[i] = (c->y[i + 1] - c->y[i]) * 4;
    c->d[0] = s[0]; c->d[4] = s[3];
    for (int i = 1; i < 4; i++) c->d[i] = s[i - 1] * s[i] <= 0 ? 0 : 2 * s[i - 1] * s[i] / (s[i - 1] + s[i]);
}

static float run(const Curve *c, float x) {
    if (c->flat) return x;
    x = cl(x);
    int i = (int)(x * 4); if (i > 3) i = 3;
    float t = x * 4 - i, a = t * t, b = a * t;
    return cl((2 * b - 3 * a + 1) * c->y[i] + (b - 2 * a + t) * c->d[i] / 4 + (3 * a - 2 * b) * c->y[i + 1] + (b - a) * c->d[i + 1] / 4);
}

float bc_edit_curve(const float *p, float x) { Curve c; setup(p, &c); return run(&c, x); }

// A free curve: up to 16 points anywhere, joined smoothly without overshooting (monotone cubic, Fritsch–Carlson).
typedef struct { int n; float x[16], y[16], m[16]; } Free;

static void setupFree(const float *p, Free *f) {
    f->n = 0;
    for (int k = 0; k < 16; k++) {
        float x = p[k * 2], y = p[k * 2 + 1];
        if (x < 0) continue;
        x = cl(x); y = cl(y);
        int i = f->n;
        while (i > 0 && f->x[i - 1] > x) { f->x[i] = f->x[i - 1]; f->y[i] = f->y[i - 1]; i--; }
        if (i > 0 && x - f->x[i - 1] < 0.002f) { // the same place twice: keep one
            for (int j = i; j < f->n; j++) { f->x[j] = f->x[j + 1]; f->y[j] = f->y[j + 1]; }
            continue;
        }
        f->x[i] = x; f->y[i] = y; f->n++;
    }
    int n = f->n;
    if (n < 2) return;
    float d[16];
    for (int k = 0; k < n - 1; k++) d[k] = (f->y[k + 1] - f->y[k]) / (f->x[k + 1] - f->x[k]);
    f->m[0] = d[0]; f->m[n - 1] = d[n - 2];
    for (int k = 1; k < n - 1; k++) f->m[k] = d[k - 1] * d[k] <= 0 ? 0 : (d[k - 1] + d[k]) / 2;
    for (int k = 0; k < n - 1; k++) {
        if (fabsf(d[k]) < 1e-6f) { f->m[k] = 0; f->m[k + 1] = 0; continue; }
        float a = f->m[k] / d[k], b = f->m[k + 1] / d[k], s = a * a + b * b;
        if (s > 9) { float t = 3 / sqrtf(s); f->m[k] = t * a * d[k]; f->m[k + 1] = t * b * d[k]; }
    }
}

static float runFree(const Free *f, float x) {
    if (x <= f->x[0]) return f->y[0];
    if (x >= f->x[f->n - 1]) return f->y[f->n - 1];
    int k = 0; while (k < f->n - 2 && x > f->x[k + 1]) k++;
    float h = f->x[k + 1] - f->x[k], t = (x - f->x[k]) / h, a = t * t, b = a * t;
    return cl((2 * b - 3 * a + 1) * f->y[k] + (b - 2 * a + t) * h * f->m[k] + (3 * a - 2 * b) * f->y[k + 1] + (b - a) * h * f->m[k + 1]);
}

float bc_edit_curve_free(const float *xy, float x) { Free f; setupFree(xy, &f); return f.n < 2 ? x : runFree(&f, cl(x)); }

static float tone(float x, float con, float hi, float sh, float wh, float bl, float hz, float lt, float dk) {
    if (hz > 0) x = (x - hz * 0.13f) / (1 - hz * 0.13f);
    else if (hz < 0) x += (0.82f - x) * -hz * 0.42f;
    x = cl(x);
    float k = con * 0.9f + (hz > 0 ? hz * 0.25f : 0);
    x += k * (x - 0.45f) * 4 * x * (1 - x) * 0.5f;
    float q = 1 - x;
    x += (sh > 0 ? 1.45f : 0.92f) * sh * x * q * q * q;
    x += (hi > 0 ? 0.9f : 1.28f) * hi * x * x * (1 - x);
    // LIGHTS and DARKS: soft humps around 60 % and 40 %, at most ±0.12, never turning the line back
    x = cl(x); q = 1 - x;
    x += lt * 3.47f * x * x * x * q * q;
    x += dk * 3.47f * x * x * q * q * q;
    x += wh * 0.22f * x * x;
    q = 1 - cl(x);
    x += bl * 0.12f * q * q * q * q;
    return cl(x);
}

static void hueColour(float h, float *c) {          // pure hue minus its own brightness → only tints
    float k[3] = {5, 3, 1};
    for (int i = 0; i < 3; i++) { float a = fmodf(k[i] + h / 60, 6), m = fminf(fminf(a, 4 - a), 1); c[i] = 1 - fmaxf(0, m); }
    float l = luma(c); for (int i = 0; i < 3; i++) c[i] -= l;
}

void bc_edit_cube(const float *v, int n, float *out) {
    static const float at[9] = {0, 30, 58, 120, 180, 228, 272, 315, 360};
    float con = v[EC_CONTRAST] / 100, hi = v[EC_HIGHLIGHT] / 100, sh = v[EC_SHADOW] / 100, wh = v[EC_WHITES] / 100, bl = v[EC_BLACKS] / 100;
    float lt = v[EC_LIGHTS] / 100, dk = v[EC_DARKS] / 100;
    float vib = v[EC_VIBRANCE] / 100, sat = v[EC_SATURATION] / 100, hz = v[EC_DEHAZE] / 100;
    Curve cv[4]; Free fr[4];
    for (int i = 0; i < 4; i++) { setup(v + EC_CURVE + i * 5, &cv[i]); setupFree(v + EC_FREE + i * 32, &fr[i]); }
#define CURVE(i, x) (fr[i].n >= 2 ? runFree(&fr[i], cl(x)) : run(&cv[i], (x)))
    int mix = 0; for (int i = EC_HUE; i < EC_GRADE; i++) if (v[i] != 0) mix = 1;
    float tint[3][3], gl[3], amt[3]; int grade = 0;
    for (int z = 0; z < 3; z++) {
        const float *g = v + EC_GRADE + z * 3;
        hueColour(g[0], tint[z]); amt[z] = g[1] / 100; gl[z] = g[2] / 100;
        if (g[1] != 0 || g[2] != 0) grade = 1;
    }
    float pw = 3.0f - 2.0f * v[EC_BLEND] / 100, bal = v[EC_BALANCE] / 100;
    // PRO: one wheel for the whole picture, then six zones from black to the brightest glints
    int pro = v[EC_PRO] > 0.5f;
    float ptint[7][3], pamt[7], pgl[7];
    if (pro) {
        grade = 0;
        for (int z = 0; z < 7; z++) {
            const float *g = v + EC_PGRADE + z * 3;
            hueColour(g[0], ptint[z]); pamt[z] = g[1] / 100; pgl[z] = g[2] / 100;
            if (g[1] != 0 || g[2] != 0) grade = 1;
        }
    }
    static const float zc[6] = {0.03f, 0.16f, 0.33f, 0.55f, 0.78f, 0.96f};
    float zs = 0.06f + 0.10f * v[EC_BLEND] / 100, zk = 1 / (2 * zs * zs);         // BLEND: how far each zone reaches into the next
    int colour = vib != 0 || sat != 0 || hz != 0;

    for (int b = 0; b < n; b++) for (int g = 0; g < n; g++) for (int r = 0; r < n; r++) {
        float c[3] = {(float)r / (n - 1), (float)g / (n - 1), (float)b / (n - 1)};
        // light: half per channel (rich), half on brightness only (true colours)
        float y = luma(c), ty = tone(y, con, hi, sh, wh, bl, hz, lt, dk), k = ty / fmaxf(y, 0.02f), sw = cl((y - 0.06f) / 0.3f);
        for (int i = 0; i < 3; i++) {
            float a = tone(c[i], con, hi, sh, wh, bl, hz, lt, dk), q = cl((c[i] + ty - y) * (1 - sw) + c[i] * k * sw);   // deep shadows are lifted, not multiplied (that would turn them blue)
            c[i] = 0.5f * (a + q);
        }
        for (int i = 0; i < 3; i++) c[i] = CURVE(i + 1, CURVE(0, c[i]));

        if (mix) {
            float mx = fmaxf(c[0], fmaxf(c[1], c[2])), mn = fminf(c[0], fminf(c[1], c[2])), d = mx - mn;
            if (d > 0.001f) {
                float h = mx == c[0] ? fmodf((c[1] - c[2]) / d + 6, 6) : (mx == c[1] ? (c[2] - c[0]) / d + 2 : (c[0] - c[1]) / d + 4);
                h *= 60;
                int z = 0; while (z < 7 && h >= at[z + 1]) z++;
                float t = (h - at[z]) / (at[z + 1] - at[z]); t = t * t * (3 - 2 * t);
                int z2 = (z + 1) % 8;
                float dh = (v[EC_HUE + z] * (1 - t) + v[EC_HUE + z2] * t) / 100, ds = (v[EC_SAT + z] * (1 - t) + v[EC_SAT + z2] * t) / 100,
                      dl = (v[EC_LUM + z] * (1 - t) + v[EC_LUM + z2] * t) / 100;
                float w = cl(d * 6); w = w * w * (3 - 2 * w);                        // greys stay out of it
                float y0 = luma(c);
                h = fmodf(h + dh * 32 * w + 360, 360);
                float k3[3] = {5, 3, 1};
                for (int i = 0; i < 3; i++) { float a = fmodf(k3[i] + h / 60, 6), m = fminf(fminf(a, 4 - a), 1); c[i] = mx - d * fmaxf(0, m); }
                float y1 = luma(c), shift = y0 - y1;                                // turning the hue keeps the brightness
                float s = 1 + ds * w, up = dl * w * 0.32f * (dl > 0 ? 1 - y0 : y0 + 0.15f);
                for (int i = 0; i < 3; i++) c[i] = cl(y0 + (c[i] + shift - y0) * s + up);
            }
        }
        if (colour) {
            float mx = fmaxf(c[0], fmaxf(c[1], c[2])), mn = fminf(c[0], fminf(c[1], c[2]));
            float s0 = mx > 0.001f ? (mx - mn) / mx : 0, y0 = luma(c);
            float s = (1 + sat) * (1 + vib * (vib > 0 ? (1 - s0) * 0.9f : 0.7f * (0.4f + 0.6f * s0))) * (1 + hz * 0.18f);
            for (int i = 0; i < 3; i++) c[i] = cl(y0 + (c[i] - y0) * s);
        }
        if (grade && pro) {
            float q = cl(luma(c)); q = powf(q, powf(2, -bal));
            float w[6], sum = 0;
            for (int z = 0; z < 6; z++) { float d = q - zc[z]; w[z] = expf(-d * d * zk); sum += w[z]; }
            for (int i = 0; i < 3; i++) {
                float add = ptint[0][i] * pamt[0] * 0.34f + pgl[0] * 0.2f;
                for (int z = 0; z < 6; z++) add += w[z] / sum * (ptint[z + 1][i] * pamt[z + 1] * 0.34f + pgl[z + 1] * 0.2f);
                c[i] = cl(c[i] + add);
            }
        } else if (grade) {
            float q = cl(luma(c)); q = powf(q, powf(2, -bal));
            float w[3] = {powf(1 - q, pw), 0, powf(q, pw)}; w[1] = fmaxf(0, 4 * q * (1 - q)) * (0.55f + 0.15f * pw);
            for (int z = 0; z < 3; z++) for (int i = 0; i < 3; i++) c[i] += w[z] * (tint[z][i] * amt[z] * 0.34f + gl[z] * 0.2f);
            for (int i = 0; i < 3; i++) c[i] = cl(c[i]);
        }
        *out++ = c[0]; *out++ = c[1]; *out++ = c[2]; *out++ = 1;
    }
}
