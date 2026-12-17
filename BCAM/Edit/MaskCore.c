#include "MaskCore.h"
#include <math.h>
#include <string.h>

static inline float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
static inline float soft(float t) { t = clampf(t, 0, 1); return t * t * (3 - 2 * t); }

static inline float seg(float u, float v, const float *a, const float *b) {
    float dx = b[0] - a[0], dy = b[1] - a[1], l = dx * dx + dy * dy;
    float t = l > 0 ? clampf(((u - a[0]) * dx + (v - a[1]) * dy) / l, 0, 1) : 0;
    float x = u - a[0] - dx * t, y = v - a[1] - dy * t;
    return sqrtf(x * x + y * y);
}

// everything but the brush; ca, sa = direction
static inline float shape(int kind, const float *p, float ca, float sa, float u, float v) {
    float dx = u - p[MC_U], dy = v - p[MC_V], e = p[MC_EDGE];
    if (kind == 0) { float b = fmaxf(0.0006f, e * 0.42f); return soft(((dx * ca + dy * sa) / b + 1) * 0.5f); }
    if (kind == 1) {
        float x = (dx * ca + dy * sa) / fmaxf(0.001f, p[MC_RX]), y = (-dx * sa + dy * ca) / fmaxf(0.001f, p[MC_RY]);
        return soft((1 - sqrtf(x * x + y * y)) / fmaxf(0.004f, e));
    }
    float r = sqrtf(dx * dx + dy * dy), R = fmaxf(0.001f, p[MC_R]);
    if (r >= R) return 0;
    float g = fabsf(atan2f(dy * ca - dx * sa, dx * ca + dy * sa));
    return soft((1 - g / fmaxf(0.001f, p[MC_S])) / fmaxf(0.008f, e)) * soft((1 - r / R) / fmaxf(0.006f, e * 0.8f));
}

float bc_mask_at(const float *p, const float *pts, int n, float u, float v) {
    int kind = (int)p[MC_KIND];
    float a = 0;
    if (kind == 3) {
        float d = 1e9f;
        for (int i = 0; i < n; i++) {
            const float *b = pts + i * 3, *c = (i + 1 < n && pts[i * 3 + 5] == 0) ? b + 3 : b;
            float q = seg(u, v, b, c);
            if (q < d) d = q;
        }
        a = soft((1 - d / fmaxf(0.001f, p[MC_R])) / fmaxf(0.02f, p[MC_EDGE]));
    } else a = shape(kind, p, cosf(p[MC_A]), sinf(p[MC_A]), u, v);
    return p[MC_INV] > 0 ? 1 - a : a;
}

void bc_mask(const float *p, const float *pts, int n, const float *t, int w, int y0, int y1, uint8_t *out) {
    int kind = (int)p[MC_KIND];
    float ca = cosf(p[MC_A]), sa = sinf(p[MC_A]), amt = clampf(p[MC_AMT], 0, 1) * 255;
    int inv = p[MC_INV] > 0;
    if (kind == 3) {
        memset(out + (size_t)y0 * w, 0, (size_t)(y1 - y0) * w);
        float R = fmaxf(0.001f, p[MC_R]), e = fmaxf(0.02f, p[MC_EDGE]);
        float det = t[0] * t[3] - t[1] * t[2];
        if (det == 0) return;
        float k = 1 / sqrtf(fabsf(det));                    // pixels per unit
        for (int i = 0; i < n; i++) {
            const float *b = pts + i * 3, *c = (i + 1 < n && pts[i * 3 + 5] == 0) ? b + 3 : b;
            // where the stroke lies in the picture
            float x[2], y[2];
            for (int q = 0; q < 2; q++) {
                const float *s = q ? c : b;
                float u = s[0] - t[4], v = s[1] - t[5];
                x[q] = (t[3] * u - t[2] * v) / det; y[q] = (t[0] * v - t[1] * u) / det;
            }
            float m = R * k + 1;
            int xa = (int)clampf(floorf(fminf(x[0], x[1]) - m), 0, (float)w), xb = (int)clampf(ceilf(fmaxf(x[0], x[1]) + m), 0, (float)w);
            int ya = (int)clampf(floorf(fminf(y[0], y[1]) - m), (float)y0, (float)y1), yb = (int)clampf(ceilf(fmaxf(y[0], y[1]) + m), (float)y0, (float)y1);
            for (int j = ya; j < yb; j++) {
                uint8_t *o = out + (size_t)j * w;
                float fy = j + 0.5f;
                for (int z = xa; z < xb; z++) {
                    if (o[z] == 255) continue;
                    float fx = z + 0.5f, d = seg(t[0] * fx + t[2] * fy + t[4], t[1] * fx + t[3] * fy + t[5], b, c);
                    if (d >= R) continue;
                    uint8_t a = (uint8_t)(soft((1 - d / R) / e) * 255 + 0.5f);
                    if (a > o[z]) o[z] = a;
                }
            }
        }
        for (int j = y0; j < y1; j++) {
            uint8_t *o = out + (size_t)j * w;
            for (int z = 0; z < w; z++) o[z] = (uint8_t)((inv ? 255 - o[z] : o[z]) * amt / 255 + 0.5f);
        }
        return;
    }
    for (int j = y0; j < y1; j++) {
        uint8_t *o = out + (size_t)j * w;
        float fy = j + 0.5f, u = t[2] * fy + t[4] + t[0] * 0.5f, v = t[3] * fy + t[5] + t[1] * 0.5f;
        for (int z = 0; z < w; z++) {
            float a = shape(kind, p, ca, sa, u + t[0] * z, v + t[1] * z);
            o[z] = (uint8_t)((inv ? 1 - a : a) * amt + 0.5f);
        }
    }
}
