#include "MaskCore.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static inline float clampf(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
static inline float soft(float t) { t = clampf(t, 0, 1); return t * t * (3 - 2 * t); }

/// The soft edge: t runs 0 (outside) … 1 (inside) across it. EXPAND slides it, FALLOFF leans it.
static inline float ramp(float t, const float *p) {
    float a = soft(t + p[MC_EXPAND] * 0.5f);
    float f = p[MC_FALLOFF];
    if (f != 0 && a > 0 && a < 1) a = powf(a, exp2f(-f * 1.5f));
    return a;
}

static inline float seg(float u, float v, const float *a, const float *b) {
    float dx = b[0] - a[0], dy = b[1] - a[1], l = dx * dx + dy * dy;
    float t = l > 0 ? clampf(((u - a[0]) * dx + (v - a[1]) * dy) / l, 0, 1) : 0;
    float x = u - a[0] - dx * t, y = v - a[1] - dy * t;
    return sqrtf(x * x + y * y);
}

// LASSO: how far inside the ring (+) or outside (−)
static float ring(float u, float v, const float *pts, int n) {
    float d = 1e9f; int in = 0;
    for (int i = 0, j = n - 1; i < n; j = i++) {
        const float *a = pts + i * 3, *b = pts + j * 3;
        if ((a[1] > v) != (b[1] > v) && u < (b[0] - a[0]) * (v - a[1]) / (b[1] - a[1]) + a[0]) in = !in;
        float q = seg(u, v, a, b);
        if (q < d) d = q;
    }
    return in ? d : -d;
}

static inline float lassoFeather(const float *p) { return fmaxf(0.0015f, p[MC_EDGE] * 0.12f); }

// everything but the brush; ca, sa = direction
static inline float shape(int kind, const float *p, float ca, float sa, float u, float v, const float *pts, int n) {
    float dx = u - p[MC_U], dy = v - p[MC_V], e = p[MC_EDGE];
    switch (kind) {
    case MK_LINEAR: { float b = fmaxf(0.0006f, e * 0.42f); return ramp(((dx * ca + dy * sa) / b + 1) * 0.5f, p); }
    case MK_RADIAL: {
        float x = fabsf((dx * ca + dy * sa) / fmaxf(0.001f, p[MC_RX])), y = fabsf((-dx * sa + dy * ca) / fmaxf(0.001f, p[MC_RY]));
        float r;
        if (p[MC_ROUND] > 0.001f) { float k = 2 + p[MC_ROUND] * 6; r = powf(powf(x, k) + powf(y, k), 1 / k); }   // ROUND: ellipse → squircle
        else r = sqrtf(x * x + y * y);
        return ramp((1 - r) / fmaxf(0.004f, e), p);
    }
    case MK_BAND: {
        float d = fabsf(dx * ca + dy * sa) / fmaxf(0.001f, p[MC_RX]);
        return ramp((1 - d) / fmaxf(0.004f, e), p);
    }
    case MK_LASSO: {
        if (n < 3) return 0;
        return ramp((ring(u, v, pts, n) / lassoFeather(p) + 1) * 0.5f, p);
    }
    default: {
        float r = sqrtf(dx * dx + dy * dy), R = fmaxf(0.001f, p[MC_R]);
        if (r >= R * 1.6f) return 0;
        float g = fabsf(atan2f(dy * ca - dx * sa, dx * ca + dy * sa));
        float ang = soft((1 - g / fmaxf(0.001f, p[MC_S])) / fmaxf(0.008f, e) + p[MC_EXPAND] * 0.5f);
        float far = soft((1 - r / R) / fmaxf(0.006f, e * 0.8f) + p[MC_EXPAND] * 0.5f);
        float a = ang * far, f = p[MC_FALLOFF];
        if (f != 0 && a > 0 && a < 1) a = powf(a, exp2f(-f * 1.5f));
        return a;
    }
    }
}

float bc_mask_at(const float *p, const float *pts, int n, float u, float v) {
    int kind = (int)p[MC_KIND];
    float a = 0;
    if (kind == MK_BRUSH) {
        float d = 1e9f;
        for (int i = 0; i < n; i++) {
            const float *b = pts + i * 3, *c = (i + 1 < n && pts[i * 3 + 5] == 0) ? b + 3 : b;
            float q = seg(u, v, b, c);
            if (q < d) d = q;
        }
        a = ramp((1 - d / fmaxf(0.001f, p[MC_R])) / fmaxf(0.02f, p[MC_EDGE]), p);
    } else a = shape(kind, p, cosf(p[MC_A]), sinf(p[MC_A]), u, v, pts, n);
    return p[MC_INV] > 0 ? 1 - a : a;
}

void bc_mask(const float *p, const float *pts, int n, const float *t, int w, int y0, int y1, uint8_t *out) {
    int kind = (int)p[MC_KIND];
    float ca = cosf(p[MC_A]), sa = sinf(p[MC_A]), amt = clampf(p[MC_AMT], 0, 1) * 255;
    int inv = p[MC_INV] > 0;
    if (kind == MK_BRUSH) {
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
            float m = R * k * (1 + fmaxf(0, p[MC_EXPAND])) + 2;
            int xa = (int)clampf(floorf(fminf(x[0], x[1]) - m), 0, (float)w), xb = (int)clampf(ceilf(fmaxf(x[0], x[1]) + m), 0, (float)w);
            int ya = (int)clampf(floorf(fminf(y[0], y[1]) - m), (float)y0, (float)y1), yb = (int)clampf(ceilf(fmaxf(y[0], y[1]) + m), (float)y0, (float)y1);
            for (int j = ya; j < yb; j++) {
                uint8_t *o = out + (size_t)j * w;
                float fy = j + 0.5f;
                for (int z = xa; z < xb; z++) {
                    if (o[z] == 255) continue;
                    float fx = z + 0.5f, d = seg(t[0] * fx + t[2] * fy + t[4], t[1] * fx + t[3] * fy + t[5], b, c);
                    uint8_t a = (uint8_t)(ramp((1 - d / R) / e, p) * 255 + 0.5f);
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
    // LASSO: only the box round the ring needs working out
    float bu0 = -1e9f, bu1 = 1e9f, bv0 = -1e9f, bv1 = 1e9f;
    if (kind == MK_LASSO && n >= 3) {
        bu0 = bv0 = 1e9f; bu1 = bv1 = -1e9f;
        for (int i = 0; i < n; i++) { bu0 = fminf(bu0, pts[i * 3]); bu1 = fmaxf(bu1, pts[i * 3]); bv0 = fminf(bv0, pts[i * 3 + 1]); bv1 = fmaxf(bv1, pts[i * 3 + 1]); }
        float m = lassoFeather(p) * (1.2f + fmaxf(0, p[MC_EXPAND]) * 2);
        bu0 -= m; bu1 += m; bv0 -= m; bv1 += m;
    }
    for (int j = y0; j < y1; j++) {
        uint8_t *o = out + (size_t)j * w;
        float fy = j + 0.5f, u = t[2] * fy + t[4] + t[0] * 0.5f, v = t[3] * fy + t[5] + t[1] * 0.5f;
        for (int z = 0; z < w; z++) {
            float uu = u + t[0] * z, vv = v + t[1] * z, a;
            if (kind == MK_LASSO && (n < 3 || uu < bu0 || uu > bu1 || vv < bv0 || vv > bv1)) a = 0;
            else a = shape(kind, p, ca, sa, uu, vv, pts, n);
            o[z] = (uint8_t)((inv ? 1 - a : a) * amt + 0.5f);
        }
    }
}

// MARK: RANGE

float bc_range_at(const float *rp, float r, float g, float b) {
    int mode = (int)rp[MR_MODE];
    if (mode == 1) {
        float y = 0.2126f * r + 0.7152f * g + 0.0722f * b, s = 0.015f + rp[MR_SOFT] * 0.25f;
        float lo = rp[MR_LOW], hi = rp[MR_HIGH];
        if (hi < lo) { float t = lo; lo = hi; hi = t; }
        return soft((y - lo + s) / (2 * s)) * soft((hi + s - y) / (2 * s));
    }
    if (mode == 2) {
        float mx = fmaxf(r, fmaxf(g, b)), mn = fminf(r, fminf(g, b)), d = mx - mn;
        if (d < 0.0005f) return 0;
        float h = mx == r ? fmodf((g - b) / d + 6, 6) : (mx == g ? (b - r) / d + 2 : (r - g) / d + 4);
        h *= 60;
        float dh = fabsf(fmodf(h - rp[MR_HUE] + 540, 360) - 180);       // 0…180 away from the chosen hue
        float half = 8 + rp[MR_WIDTH] * 72, s = 4 + rp[MR_SOFT] * 40, sat = d / fmaxf(mx, 0.0005f);
        return soft((half + s - dh) / (2 * s)) * soft((sat - 0.05f) / 0.15f);   // greys stay out
    }
    return 1;
}

void bc_range_cube(const float *rp, int n, float *out) {
    for (int b = 0; b < n; b++) for (int g = 0; g < n; g++) for (int r = 0; r < n; r++) {
        float w = bc_range_at(rp, (float)r / (n - 1), (float)g / (n - 1), (float)b / (n - 1));
        *out++ = w; *out++ = w; *out++ = w; *out++ = 1;
    }
}

void bc_range_apply(const uint8_t *bgra, int w, int h, const float *rp, uint8_t *mask) {
    if ((int)rp[MR_MODE] == 0) return;
    // a small table first, looked up between its points: fast and smooth enough for a mask
    float *t = malloc(sizeof(float) * 33 * 33 * 33);
    if (!t) return;
    for (int b = 0; b < 33; b++) for (int g = 0; g < 33; g++) for (int r = 0; r < 33; r++) t[(b * 33 + g) * 33 + r] = bc_range_at(rp, r / 32.f, g / 32.f, b / 32.f);
    for (int i = 0, n = w * h; i < n; i++) {
        if (!mask[i]) continue;
        const uint8_t *p = bgra + (size_t)i * 4;
        float fr = p[2] / 255.f * 32, fg = p[1] / 255.f * 32, fb = p[0] / 255.f * 32;
        int r0 = (int)fr, g0 = (int)fg, b0 = (int)fb; if (r0 > 31) r0 = 31; if (g0 > 31) g0 = 31; if (b0 > 31) b0 = 31;
        float xr = fr - r0, xg = fg - g0, xb = fb - b0;
        #define T(a, c, d) t[((b0 + (d)) * 33 + g0 + (c)) * 33 + r0 + (a)]
        float c00 = T(0,0,0) * (1 - xr) + T(1,0,0) * xr, c10 = T(0,1,0) * (1 - xr) + T(1,1,0) * xr;
        float c01 = T(0,0,1) * (1 - xr) + T(1,0,1) * xr, c11 = T(0,1,1) * (1 - xr) + T(1,1,1) * xr;
        #undef T
        float wgt = (c00 * (1 - xg) + c10 * xg) * (1 - xb) + (c01 * (1 - xg) + c11 * xg) * xb;
        mask[i] = (uint8_t)(mask[i] * wgt + 0.5f);
    }
    free(t);
}

// MARK: SNAP — least cost path between two taps, cheap along edges

typedef struct { float d; int i; } Node;

static void push(Node *h, int *n, Node x) {
    int i = (*n)++;
    while (i > 0) { int p = (i - 1) / 2; if (h[p].d <= x.d) break; h[i] = h[p]; i = p; }
    h[i] = x;
}
static Node pop(Node *h, int *n) {
    Node top = h[0], x = h[--(*n)]; int i = 0;
    for (;;) {
        int a = i * 2 + 1, b = a + 1, m = i;
        float dm = x.d;
        if (a < *n && h[a].d < dm) { m = a; dm = h[a].d; }
        if (b < *n && h[b].d < dm) m = b;
        if (m == i) break;
        h[i] = h[m]; i = m;
    }
    h[i] = x;
    return top;
}

int bc_snap(const uint8_t *grey, int w, int h, int x0, int y0, int x1, int y1, int *out, int max) {
    if (w < 3 || h < 3 || max < 2) return 0;
    x0 = (int)clampf((float)x0, 1, (float)(w - 2)); y0 = (int)clampf((float)y0, 1, (float)(h - 2));
    x1 = (int)clampf((float)x1, 1, (float)(w - 2)); y1 = (int)clampf((float)y1, 1, (float)(h - 2));
    // a window round the two taps keeps it quick
    int dist = abs(x1 - x0) + abs(y1 - y0), mg = 10 + dist / 2;
    int wx0 = x0 < x1 ? x0 : x1, wx1 = x0 < x1 ? x1 : x0, wy0 = y0 < y1 ? y0 : y1, wy1 = y0 < y1 ? y1 : y0;
    wx0 = wx0 - mg < 1 ? 1 : wx0 - mg; wy0 = wy0 - mg < 1 ? 1 : wy0 - mg;
    wx1 = wx1 + mg > w - 2 ? w - 2 : wx1 + mg; wy1 = wy1 + mg > h - 2 ? h - 2 : wy1 + mg;
    int W = wx1 - wx0 + 1, H = wy1 - wy0 + 1, N = W * H;
    float *cost = malloc(sizeof(float) * N), *dd = malloc(sizeof(float) * N);
    int *from = malloc(sizeof(int) * N); uint8_t *done = calloc(N, 1);
    Node *heap = malloc(sizeof(Node) * (size_t)N * 8 + 16);
    if (!cost || !dd || !from || !done || !heap) { free(cost); free(dd); free(from); free(done); free(heap); return 0; }
    // brightness change (Sobel) → cost: strong edge ≈ 0.05, flat ≈ 1
    float gmax = 1;
    for (int j = 0; j < H; j++) for (int i = 0; i < W; i++) {
        int x = wx0 + i, y = wy0 + j;
        const uint8_t *r0 = grey + (y - 1) * w, *r1 = grey + y * w, *r2 = grey + (y + 1) * w;
        float gx = (r0[x + 1] + 2 * r1[x + 1] + r2[x + 1]) - (r0[x - 1] + 2 * r1[x - 1] + r2[x - 1]);
        float gy = (r2[x - 1] + 2 * r2[x] + r2[x + 1]) - (r0[x - 1] + 2 * r0[x] + r0[x + 1]);
        float g = sqrtf(gx * gx + gy * gy);
        cost[j * W + i] = g; if (g > gmax) gmax = g;
    }
    for (int i = 0; i < N; i++) { float g = cost[i] / gmax; cost[i] = 0.05f + powf(1 - g, 2) * 0.95f; dd[i] = 1e30f; from[i] = -1; }
    int s = (y0 - wy0) * W + (x0 - wx0), goal = (y1 - wy0) * W + (x1 - wx0), hn = 0;
    dd[s] = 0; { Node x0n; x0n.d = 0; x0n.i = s; push(heap, &hn, x0n); }
    static const int ox[8] = {1, -1, 0, 0, 1, 1, -1, -1}, oy[8] = {0, 0, 1, -1, 1, -1, 1, -1};
    while (hn > 0) {
        Node c = pop(heap, &hn);
        if (done[c.i]) continue;
        done[c.i] = 1;
        if (c.i == goal) break;
        int cx = c.i % W, cy = c.i / W;
        for (int k = 0; k < 8; k++) {
            int nx = cx + ox[k], ny = cy + oy[k];
            if (nx < 0 || ny < 0 || nx >= W || ny >= H) continue;
            int q = ny * W + nx;
            if (done[q]) continue;
            float nd = c.d + cost[q] * (k < 4 ? 1.0f : 1.4142f);
            if (nd < dd[q] && hn < N * 8) { dd[q] = nd; from[q] = c.i; { Node xn; xn.d = nd; xn.i = q; push(heap, &hn, xn); } }
        }
    }
    int count = 0;
    if (done[goal]) {
        // walk back, then turn round; keep every 2nd point so the ring stays light
        int len = 0; for (int q = goal; q >= 0; q = from[q]) len++;
        int step = len > max ? (len + max - 1) / max : 1, k = 0;
        int *tmp = malloc(sizeof(int) * (size_t)len * 2);
        if (tmp) {
            for (int q = goal; q >= 0; q = from[q]) { tmp[k * 2] = q % W + wx0; tmp[k * 2 + 1] = q / W + wy0; k++; }
            for (int i = len - 1; i >= 0 && count < max; i -= step) { out[count * 2] = tmp[i * 2]; out[count * 2 + 1] = tmp[i * 2 + 1]; count++; }
            if (count < max && (out[(count - 1) * 2] != x1 || out[(count - 1) * 2 + 1] != y1)) { out[count * 2] = x1; out[count * 2 + 1] = y1; count++; }
            free(tmp);
        }
    }
    free(cost); free(dd); free(from); free(done); free(heap);
    return count;
}
