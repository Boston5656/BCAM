#include "StereoCore.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#define ROWS(n, y, ...) dispatch_apply((size_t)(n), DISPATCH_APPLY_AUTO, ^(size_t y##_) { const int y = (int)y##_; __VA_ARGS__ })
#else
#define ROWS(n, y, ...) for (int y = 0; y < (n); y++) { __VA_ARGS__ }
#endif

static inline int   imin(int a, int b) { return a < b ? a : b; }
static inline int   imax(int a, int b) { return a > b ? a : b; }
static inline float fmn(float a, float b) { return a < b ? a : b; }
static inline float fmx(float a, float b) { return a > b ? a : b; }

static int cmpf(const void *x, const void *y) { float a = *(const float *)x, b = *(const float *)y; return (a > b) - (a < b); }
float bc_percentile(const float *v, int n, float p) {
    if (n < 1) return 0;
    float *s = malloc(sizeof(float) * n);
    memcpy(s, v, sizeof(float) * n);
    qsort(s, n, sizeof(float), cmpf);
    float r = s[imax(0, imin(n - 1, (int)(p * (n - 1) + 0.5f)))];
    free(s);
    return r;
}

static inline float bil(const float *im, int w, int h, float x, float y) {
    x = fmx(0, fmn(w - 1.001f, x)); y = fmx(0, fmn(h - 1.001f, y));
    int xi = (int)x, yi = (int)y; float fx = x - xi, fy = y - yi;
    const float *p = im + yi * w + xi;
    return (p[0] * (1 - fx) + p[1] * fx) * (1 - fy) + (p[w] * (1 - fx) + p[w + 1] * fx) * fy;
}

static inline float poly2(const float *c, float x, float y) { return c[0] + c[1] * x + c[2] * y + c[3] * x * x + c[4] * x * y + c[5] * y * y; }

static inline void mapPoint(const BCAlign *al, float x, float y, float *qx, float *qy) {
    y += poly2(al->poly, x, y);
    *qx = al->m[0] * x + al->m[1] * y + al->m[2];
    *qy = al->m[3] * x + al->m[4] * y + al->m[5];
}

static void warpGrey(const float *b, int w, int h, const BCAlign *al, float *out) {
    ROWS(h, y, {
        for (int x = 0; x < w; x++) {
            float qx, qy;
            mapPoint(al, (x - w * 0.5f) / w, (y - h * 0.5f) / w, &qx, &qy);
            out[y * w + x] = bil(b, w, h, qx * w + w * 0.5f, qy * w + h * 0.5f);
        }
    });
}

/// Local contrast: brightness and exposure differences between the two lenses drop out.
static void normalise(const float *in, int w, int h, int r, float *out) {
    double *s = calloc((size_t)(w + 1) * (h + 1), sizeof(double)), *q = calloc((size_t)(w + 1) * (h + 1), sizeof(double));
    for (int y = 0; y < h; y++) {
        double a = 0, b = 0;
        for (int x = 0; x < w; x++) {
            double v = in[y * w + x]; a += v; b += v * v;
            s[(y + 1) * (w + 1) + x + 1] = s[y * (w + 1) + x + 1] + a;
            q[(y + 1) * (w + 1) + x + 1] = q[y * (w + 1) + x + 1] + b;
        }
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int x0 = imax(0, x - r), x1 = imin(w, x + r + 1), y0 = imax(0, y - r), y1 = imin(h, y + r + 1);
        double n = (double)(x1 - x0) * (y1 - y0);
        #define BOX(t) (t[y1 * (w + 1) + x1] - t[y0 * (w + 1) + x1] - t[y1 * (w + 1) + x0] + t[y0 * (w + 1) + x0])
        double m = BOX(s) / n, v = BOX(q) / n - m * m;
        out[y * w + x] = (float)((in[y * w + x] - m) / sqrt(fmax(v, 0) + 4e-4));
    }
    free(s); free(q);
}

static void shrink(const float *in, int w, int h, int k, float *out) {
    int W = w / k, H = h / k;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        float s = 0;
        for (int j = 0; j < k; j++) for (int i = 0; i < k; i++) s += in[(y * k + j) * w + x * k + i];
        out[y * W + x] = s / (k * k);
    }
}

typedef struct { float x, y, dx, dy, w; } Match;

/// Patches of A looked up in B (both already roughly aligned).
static int findMatches(const float *a, const float *b, int w, int h, int rx0, int rx1, int ry, Match *out, int maxN) {
    const int P = 7, gx = 36, gy = 27;
    int n = 0;
    for (int cy = 0; cy < gy; cy++) for (int cx = 0; cx < gx; cx++) {
        int x0 = cx * w / gx, x1 = (cx + 1) * w / gx, y0 = cy * h / gy, y1 = (cy + 1) * h / gy, bx = -1, by = -1; float bg = 0.02f;
        for (int y = imax(y0, P + 1); y < imin(y1, h - P - 1); y++) for (int x = imax(x0, P + 1); x < imin(x1, w - P - 1); x++) {
            float gX = a[y * w + x + 1] - a[y * w + x - 1], gY = a[(y + 1) * w + x] - a[(y - 1) * w + x];
            float g = fmn(fabsf(gX), fabsf(gY));                  // corners, not plain edges
            if (g > bg) { bg = g; bx = x; by = y; }
        }
        if (bx < 0 || n >= maxN) continue;
        float m = 0, v = 0;
        for (int j = -P; j <= P; j++) for (int i = -P; i <= P; i++) m += a[(by + j) * w + bx + i];
        m /= (2 * P + 1) * (2 * P + 1);
        for (int j = -P; j <= P; j++) for (int i = -P; i <= P; i++) { float d = a[(by + j) * w + bx + i] - m; v += d * d; }
        if (v < 0.02f) continue;
        int nx = rx1 - rx0 + 1, ny = 2 * ry + 1;
        float *sc = malloc(sizeof(float) * nx * ny), best = -1; int bi = 0, bj = 0;
        for (int j = 0; j < ny; j++) for (int i = 0; i < nx; i++) {
            int X = bx + rx0 + i, Y = by + j - ry;
            sc[j * nx + i] = -1;
            if (X < P || Y < P || X >= w - P || Y >= h - P) continue;
            float mb = 0, vb = 0, c = 0;
            for (int q = -P; q <= P; q++) { const float *r = b + (Y + q) * w + X; for (int p = -P; p <= P; p++) mb += r[p]; }
            mb /= (2 * P + 1) * (2 * P + 1);
            for (int q = -P; q <= P; q++) {
                const float *r = b + (Y + q) * w + X, *s = a + (by + q) * w + bx;
                for (int p = -P; p <= P; p++) { float d = r[p] - mb; vb += d * d; c += d * (s[p] - m); }
            }
            float z = c / sqrtf(v * vb + 1e-9f);
            sc[j * nx + i] = z;
            if (z > best) { best = z; bi = i; bj = j; }
        }
        float second = -1;
        for (int j = 0; j < ny; j++) for (int i = 0; i < nx; i++) if (abs(i - bi) > 3 || abs(j - bj) > 3) second = fmx(second, sc[j * nx + i]);
        if (best > 0.78f && second < best - 0.03f && bi > 0 && bi < nx - 1 && bj > 0 && bj < ny - 1) {
            float l = sc[bj * nx + bi - 1], r = sc[bj * nx + bi + 1], u = sc[(bj - 1) * nx + bi], d = sc[(bj + 1) * nx + bi];
            float sx = (l - r) / (2 * (l + r - 2 * best) + 1e-9f), sy = (u - d) / (2 * (u + d - 2 * best) + 1e-9f);
            Match t;
            t.x = (bx - w * 0.5f) / w; t.y = (by - h * 0.5f) / w;
            t.dx = (rx0 + bi + fmx(-0.5f, fmn(0.5f, sx))) / w; t.dy = (bj - ry + fmx(-0.5f, fmn(0.5f, sy))) / w;
            t.w = 1;
            out[n++] = t;
        }
        free(sc);
    }
    return n;
}

/// Robust least squares of dy on the first k terms of {1, x, y, x², xy, y²}.
static int fitDy(Match *m, int n, int k, float *c, int w) {
    for (int i = 0; i < 6; i++) c[i] = 0;
    if (n < k * 4) return 0;
    float *res = malloc(sizeof(float) * n);
    for (int it = 0; it < 8; it++) {
        double A[6][7] = {{0}};
        for (int i = 0; i < n; i++) {
            double t[6] = {1, m[i].x, m[i].y, m[i].x * m[i].x, m[i].x * m[i].y, m[i].y * m[i].y};
            for (int r = 0; r < k; r++) { for (int s = 0; s < k; s++) A[r][s] += m[i].w * t[r] * t[s]; A[r][6] += m[i].w * t[r] * m[i].dy; }
        }
        for (int r = 0; r < k; r++) A[r][r] += 1e-6 * n * (r >= 3 ? 40 : 1);
        for (int p = 0; p < k; p++) {
            int b = p; for (int r = p + 1; r < k; r++) if (fabs(A[r][p]) > fabs(A[b][p])) b = r;
            for (int s = 0; s < 7; s++) { double z = A[p][s]; A[p][s] = A[b][s]; A[b][s] = z; }
            if (fabs(A[p][p]) < 1e-12) { free(res); return 0; }
            for (int r = 0; r < k; r++) if (r != p) { double f = A[r][p] / A[p][p]; for (int s = p; s < 7; s++) A[r][s] -= f * A[p][s]; }
        }
        for (int r = 0; r < k; r++) c[r] = (float)(A[r][6] / A[r][r]);
        for (int i = 0; i < n; i++) res[i] = fabsf(m[i].dy - poly2(c, m[i].x, m[i].y));
        float sg = fmx(0.25f / w, 1.5f * bc_percentile(res, n, 0.5f));
        for (int i = 0; i < n; i++) { float u = res[i] / (3 * sg); m[i].w = u < 1 ? (1 - u * u) * (1 - u * u) : 0; }
    }
    int in = 0; for (int i = 0; i < n; i++) in += m[i].w > 0.2f;
    free(res);
    return in;
}

int bc_align(const float *a0, const float *b0, int w, int h, float hint, BCAlign *al) {
    memset(al, 0, sizeof *al);
    // 1. rough: size + shift on tiny, contrast-normalised pictures
    int k = imax(1, w / 128), W = w / k, H = h / k;
    size_t N = (size_t)w * h, n = (size_t)W * H;
    float *sa = malloc(sizeof(float) * n), *sb = malloc(sizeof(float) * n), *na = malloc(sizeof(float) * n), *nb = malloc(sizeof(float) * n), *wb = malloc(sizeof(float) * n);
    shrink(a0, w, h, k, sa); shrink(b0, w, h, k, sb);
    normalise(sa, W, H, 6, na);
    float best = -9, bs = 1, btx = 0, bty = 0;
    float sizes[40]; int ns = 0;
    if (hint > 0.9f) { for (float s = 0.96f; s <= 1.041f; s += 0.01f) sizes[ns++] = s; }
    else { for (float s = hint * 0.86f; s <= hint * 1.15f; s += hint * 0.015f) sizes[ns++] = s; sizes[ns++] = 1.0f; }   // 1.0: the lens may already deliver the zoomed picture
    int mx = W / 12, my = H / 12;
    for (int i = 0; i < ns; i++) {
        BCAlign t = {{sizes[i], 0, 0, 0, sizes[i], 0}, {0}, 0, 0};
        warpGrey(sb, W, H, &t, wb); normalise(wb, W, H, 6, nb);
        for (int dy = -my; dy <= my; dy++) for (int dx = -mx; dx <= mx; dx++) {
            float s = 0, p = 0, q = 0;
            for (int y = my; y < H - my; y++) { const float *r = na + y * W, *z = nb + (y + dy) * W + dx; for (int x = mx; x < W - mx; x++) { s += r[x] * z[x]; p += r[x] * r[x]; q += z[x] * z[x]; } }
            s /= sqrtf(p * q) + 1e-6f;
            if (s > best) { best = s; bs = sizes[i]; btx = (float)dx / W; bty = (float)dy / W; }
        }
    }
    free(sa); free(sb); free(na); free(nb); free(wb);
    al->m[0] = bs; al->m[4] = bs; al->m[2] = bs * btx; al->m[5] = bs * bty;
    al->score = best;
    // 2. fine: patches must end up on the same row; what is left sideways is depth
    float *a = malloc(sizeof(float) * N), *b = malloc(sizeof(float) * N), *g = malloc(sizeof(float) * N);
    normalise(a0, w, h, 12, a);
    Match *m = malloc(sizeof(Match) * 1200);
    int rx = w * 5 / 100, ry = w * 3 / 100, good = 0;
    for (int it = 0; it < 6; it++) {
        warpGrey(b0, w, h, al, g); normalise(g, w, h, 12, b);
        int c = findMatches(a, b, w, h, -rx, rx, ry, m, 1200);
        float f[6];
        int poly = it >= 4;
        int in = fitDy(m, c, poly ? 6 : 3, f, w);
        al->matches = in;
        if (in < 24) break;
        good = 1;
        if (!poly) {
            // p → p + (c·x − b·y, a + b·x + c·y): turn, size and height in one go
            float S[6] = {1 + f[2], -f[1], 0, f[1], 1 + f[2], f[0]}, o[6]; memcpy(o, al->m, sizeof o);
            al->m[0] = o[0] * S[0] + o[1] * S[3]; al->m[1] = o[0] * S[1] + o[1] * S[4]; al->m[2] = o[0] * S[2] + o[1] * S[5] + o[2];
            al->m[3] = o[3] * S[0] + o[4] * S[3]; al->m[4] = o[3] * S[1] + o[4] * S[4]; al->m[5] = o[3] * S[2] + o[4] * S[5] + o[5];
        } else for (int i = 0; i < 6; i++) al->poly[i] += f[i];
        ry = imax(3, w * (it == 0 ? 15 : 8) / 1000);
    }
    free(a); free(b); free(g); free(m);
    return good;
}

void bc_warp(const uint8_t *b, int bw, int bh, const BCAlign *al, uint8_t *out, int ow, int oh) {
    ROWS(oh, y, {
        for (int x = 0; x < ow; x++) {
            float qx, qy;
            mapPoint(al, (x - ow * 0.5f) / ow, (y - oh * 0.5f) / ow, &qx, &qy);
            float X = fmx(0, fmn(bw - 1.001f, qx * bw + bw * 0.5f)), Y = fmx(0, fmn(bh - 1.001f, qy * bw + bh * 0.5f));
            int xi = (int)X, yi = (int)Y; float fx = X - xi, fy = Y - yi;
            const uint8_t *p = b + ((size_t)yi * bw + xi) * 4, *q = p + (size_t)bw * 4; uint8_t *o = out + ((size_t)y * ow + x) * 4;
            for (int c = 0; c < 3; c++) o[c] = (uint8_t)((p[c] * (1 - fx) + p[c + 4] * fx) * (1 - fy) + (q[c] * (1 - fx) + q[c + 4] * fx) * fy + 0.5f);
            o[3] = 255;
        }
    });
}

void bc_match_colour(const uint8_t *a, uint8_t *b, int w, int h) {
    for (int c = 0; c < 3; c++) {                          // histogram matching, smoothed, per channel
        double ha[256] = {0}, hb[256] = {0}; size_t n = (size_t)w * h;
        for (size_t i = 0; i < n; i += 3) { ha[a[i * 4 + c]]++; hb[b[i * 4 + c]]++; }
        double ta = 0, tb = 0; for (int i = 0; i < 256; i++) { ta += ha[i]; tb += hb[i]; }
        double ca = 0, cb = 0; float lut[256], sm[256]; int j = 0; ca = ha[0] / ta;
        for (int i = 0; i < 256; i++) { double mid = cb + hb[i] / tb * 0.5; cb += hb[i] / tb; while (j < 255 && ca < mid) { j++; ca += ha[j] / ta; } lut[i] = j; }
        for (int i = 0; i < 256; i++) { float s = 0; int k = 0; for (int d = -9; d <= 9; d++) if (i + d >= 0 && i + d < 256) { s += lut[i + d]; k++; } sm[i] = s / k; }
        for (size_t i = 0; i < n; i++) b[i * 4 + c] = (uint8_t)fmx(0, fmn(255, sm[b[i * 4 + c]] + 0.5f));
    }
}

void bc_match_local(const uint8_t *a, uint8_t *b, int w, int h) {
    enum { GX = 28 };
    int gy = imax(4, (int)lroundf((float)GX * h / w));
    size_t n = (size_t)GX * gy;
    float *g = malloc(n * 3 * sizeof(float)), *t = malloc(n * 3 * sizeof(float));
    for (int cy = 0; cy < gy; cy++) for (int cx = 0; cx < GX; cx++) {
        int x0 = cx * w / GX, x1 = (cx + 1) * w / GX, y0 = cy * h / gy, y1 = (cy + 1) * h / gy;
        double sa[3] = {0}, sb[3] = {0}; int k = 0;
        for (int y = y0; y < y1; y += 2) for (int x = x0; x < x1; x += 2) {
            size_t i = ((size_t)y * w + x) * 4;
            for (int c = 0; c < 3; c++) { sa[c] += a[i + c]; sb[c] += b[i + c]; }
            k++;
        }
        // logarithm of the ratio; a little is added on both sides so dark regions don't swing
        for (int c = 0; c < 3; c++) g[(cy * GX + cx) * 3 + c] = fmx(-0.45f, fmn(0.45f, logf((float)((sa[c] / imax(1, k) + 10) / (sb[c] / imax(1, k) + 10)))));
    }
    // near things sit in slightly different places for the two lenses → smooth the map, so only lens differences remain
    for (int pass = 0; pass < 2; pass++) {
        for (int y = 0; y < gy; y++) for (int x = 0; x < GX; x++) for (int c = 0; c < 3; c++) {
            float s = 0, ws = 0;
            for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
                int X = imax(0, imin(GX - 1, x + i)), Y = imax(0, imin(gy - 1, y + j));
                float q = (i ? 1 : 2) * (j ? 1 : 2); s += q * g[(Y * GX + X) * 3 + c]; ws += q;
            }
            t[(y * GX + x) * 3 + c] = s / ws;
        }
        memcpy(g, t, n * 3 * sizeof(float));
    }
    for (size_t i = 0; i < n * 3; i++) g[i] = expf(g[i]);
    ROWS(h, y, {
        float fy = fmx(0, fmn(gy - 1.001f, (y + 0.5f) * gy / h - 0.5f)); int iy = (int)fy; fy -= iy;
        for (int x = 0; x < w; x++) {
            float fx = fmx(0, fmn(GX - 1.001f, (x + 0.5f) * GX / w - 0.5f)); int ix = (int)fx; fx -= ix;
            const float *p = g + (iy * GX + ix) * 3, *q = p + GX * 3;
            uint8_t *o = b + ((size_t)y * w + x) * 4;
            for (int c = 0; c < 3; c++) {
                float k = (p[c] * (1 - fx) + p[c + 3] * fx) * (1 - fy) + (q[c] * (1 - fx) + q[c + 3] * fx) * fy;
                o[c] = (uint8_t)fmn(255, o[c] * k + 0.5f);
            }
        }
    });
    free(g); free(t);
}

// MARK: - disparity (census + semi-global matching)

static void census(const float *g, int w, int h, uint64_t *out) {
    ROWS(h, y, {
        for (int x = 0; x < w; x++) {
            uint64_t v = 0; float c = g[y * w + x];
            for (int j = -3; j <= 3; j++) for (int i = -4; i <= 4; i++) {
                if (!i && !j) continue;
                int X = imax(0, imin(w - 1, x + i)), Y = imax(0, imin(h - 1, y + j));
                v = (v << 1) | (g[Y * w + X] > c + 0.004f);
            }
            out[y * w + x] = v;
        }
    });
}

static void sgmPath(const uint8_t *C, uint16_t *S, const float *g, int w, int h, int D, int dx, int dy) {
    const int P1 = 4, P2 = 46;
    uint16_t *prev = malloc(sizeof(uint16_t) * (size_t)w * D), *cur = malloc(sizeof(uint16_t) * (size_t)w * D);
    uint16_t *mp = malloc(sizeof(uint16_t) * w), *mc = malloc(sizeof(uint16_t) * w);
    for (int yy = 0; yy < h; yy++) {
        int y = dy >= 0 ? yy : h - 1 - yy;
        for (int xx = 0; xx < w; xx++) {
            int x = dx >= 0 ? xx : w - 1 - xx, px = x - dx;
            const uint8_t *c = C + ((size_t)y * w + x) * D; uint16_t *o = cur + (size_t)x * D, mn = 65535;
            int first = px < 0 || px >= w || (dy != 0 && yy == 0);
            if (first) { for (int d = 0; d < D; d++) { o[d] = c[d]; if (o[d] < mn) mn = o[d]; } }
            else {
                const uint16_t *p = (dy == 0 ? cur : prev) + (size_t)px * D; int m = dy == 0 ? mc[px] : mp[px];
                int py = y - dy; float e = fabsf(g[y * w + x] - g[py * w + px]);
                int p2 = imax(P1 + 3, (int)(P2 / (1 + e * 28)));            // depth may jump where brightness jumps
                for (int d = 0; d < D; d++) {
                    int v = p[d], t = m + p2;
                    if (d > 0 && p[d - 1] + P1 < v) v = p[d - 1] + P1;
                    if (d < D - 1 && p[d + 1] + P1 < v) v = p[d + 1] + P1;
                    if (t < v) v = t;
                    o[d] = (uint16_t)(c[d] + v - m); if (o[d] < mn) mn = o[d];
                }
            }
            mc[x] = mn;
            uint16_t *s = S + ((size_t)y * w + x) * D; for (int d = 0; d < D; d++) s[d] += o[d];
        }
        uint16_t *z = prev; prev = cur; cur = z; z = mp; mp = mc; mc = z;
    }
    free(prev); free(cur); free(mp); free(mc);
}

static inline float sub(const uint16_t *s, int d, int D) {
    if (d <= 0 || d >= D - 1) return d;
    int l = s[d - 1], c = s[d], r = s[d + 1], q = l + r - 2 * c;
    return q > 0 ? d + 0.5f * (l - r) / q : d;
}

static void median5(float *v, int w, int h) {
    float *o = malloc(sizeof(float) * (size_t)w * h);
    ROWS(h, y, {
        for (int x = 0; x < w; x++) {
            float b[25]; int n = 0;
            for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
                int X = imax(0, imin(w - 1, x + i)), Y = imax(0, imin(h - 1, y + j)); float t = v[Y * w + X];
                int k = n++; while (k > 0 && b[k - 1] > t) { b[k] = b[k - 1]; k--; } b[k] = t;
            }
            o[y * w + x] = b[12];
        }
    });
    memcpy(v, o, sizeof(float) * (size_t)w * h); free(o);
}

/// Small islands of odd depth are mistakes: mark them as unknown.
static void dropIslands(const float *v, uint8_t *ok, int w, int h, int minSize) {
    int N = w * h, *st = malloc(sizeof(int) * N), *mem = malloc(sizeof(int) * N); uint8_t *seen = calloc(N, 1);
    for (int s = 0; s < N; s++) {
        if (seen[s] || !ok[s]) continue;
        int top = 0, n = 0; st[top++] = s; seen[s] = 1;
        while (top) {
            int i = st[--top], x = i % w, y = i / w; mem[n++] = i;
            const int nb[4] = {x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1};
            for (int k = 0; k < 4; k++) { int j = nb[k]; if (j >= 0 && !seen[j] && ok[j] && fabsf(v[j] - v[i]) < 1.1f) { seen[j] = 1; st[top++] = j; } }
        }
        if (n < minSize) for (int k = 0; k < n; k++) ok[mem[k]] = 0;
    }
    free(st); free(mem); free(seen);
}

/// Pixels only one eye saw belong to whatever is further away next to them.
static void fillHoles(float *v, const uint8_t *ok, int w, int h) {
    for (int y = 0; y < h; y++) {
        int x = 0;
        while (x < w) {
            if (ok[y * w + x]) { x++; continue; }
            int s = x; while (x < w && !ok[y * w + x]) x++;
            float l = s > 0 ? v[y * w + s - 1] : INFINITY, r = x < w ? v[y * w + x] : INFINITY, f = fmn(l, r);
            if (!isfinite(f)) f = y > 0 ? v[(y - 1) * w + s] : 0;
            for (int i = s; i < x; i++) v[y * w + i] = f;
        }
    }
}

int bc_disparity(const float *L, const float *R, int w, int h, float *dl, float *dr) {
    size_t N = (size_t)w * h;
    // range of depths in this picture, from sure matches
    float *nl = malloc(sizeof(float) * N), *nr = malloc(sizeof(float) * N);
    normalise(L, w, h, 12, nl); normalise(R, w, h, 12, nr);
    Match *m = malloc(sizeof(Match) * 1200);
    int rx = w * 9 / 100, n = findMatches(nl, nr, w, h, -rx, rx, 2, m, 1200);
    free(nl); free(nr);
    if (n < 24) { free(m); return 0; }
    float *v = malloc(sizeof(float) * n);
    for (int i = 0; i < n; i++) v[i] = -m[i].dx * w;                      // near = further left in the right eye
    float lo = bc_percentile(v, n, 0.02f), hi = bc_percentile(v, n, 0.98f), pad = fmx(3, (hi - lo) * 0.3f);
    free(v); free(m);
    int d0 = (int)floorf(lo - pad), D = imin(128, imax(16, (int)ceilf(hi + pad) - d0 + 1));

    uint64_t *cl = malloc(8 * N), *cr = malloc(8 * N);
    census(L, w, h, cl); census(R, w, h, cr);
    uint8_t *C = malloc(N * D); uint16_t *S = calloc(N * D, 2);
    if (!C || !S) { free(cl); free(cr); free(C); free(S); return 0; }
    ROWS(h, y, {
        for (int x = 0; x < w; x++) for (int d = 0; d < D; d++) {
            int X = x - (d + d0);
            C[((size_t)y * w + x) * D + d] = (X < 0 || X >= w) ? 26 : (uint8_t)__builtin_popcountll(cl[y * w + x] ^ cr[y * w + X]);
        }
    });
    free(cl); free(cr);
    static const int dir[8][2] = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1}};
    for (int i = 0; i < 8; i++) sgmPath(C, S, L, w, h, D, dir[i][0], dir[i][1]);
    free(C);
    ROWS(h, y, {
        for (int x = 0; x < w; x++) {
            const uint16_t *s = S + ((size_t)y * w + x) * D; int b = 0;
            for (int d = 1; d < D; d++) if (s[d] < s[b]) b = d;
            dl[y * w + x] = sub(s, b, D) + d0;
            int br = -1; uint16_t vr = 65535;                              // same costs seen from the right eye
            for (int d = 0; d < D; d++) { int X = x + d + d0; if (X < 0 || X >= w) continue; uint16_t t = S[((size_t)y * w + X) * D + d]; if (t < vr) { vr = t; br = d; } }
            dr[y * w + x] = (br < 0 ? 0 : br) + d0;
        }
    });
    free(S);
    median5(dl, w, h); median5(dr, w, h);
    uint8_t *ol = malloc(N), *or_ = malloc(N);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int X = (int)lroundf(x - dl[y * w + x]); ol[y * w + x] = X >= 0 && X < w && fabsf(dr[y * w + X] - dl[y * w + x]) < 1.6f;
        X = (int)lroundf(x + dr[y * w + x]); or_[y * w + x] = X >= 0 && X < w && fabsf(dl[y * w + X] - dr[y * w + x]) < 1.6f;
    }
    dropIslands(dl, ol, w, h, (int)(N / 500)); dropIslands(dr, or_, w, h, (int)(N / 500));
    fillHoles(dl, ol, w, h); fillHoles(dr, or_, w, h);
    free(ol); free(or_);
    median5(dl, w, h); median5(dr, w, h);
    for (size_t i = 0; i < N; i++) { dl[i] /= w; dr[i] /= w; }
    return 1;
}

// MARK: - a new point of view

static inline void pix(const uint8_t *im, int w, int h, float x, float y, float *o) {
    float X = fmx(0, fmn(w - 1.001f, x * w - 0.5f)), Y = fmx(0, fmn(h - 1.001f, y * h - 0.5f));
    int xi = (int)X, yi = (int)Y; float fx = X - xi, fy = Y - yi;
    const uint8_t *p = im + ((size_t)yi * w + xi) * 4, *q = p + (size_t)w * 4;
    for (int c = 0; c < 3; c++) o[c] = (p[c] * (1 - fx) + p[c + 4] * fx) * (1 - fy) + (q[c] * (1 - fx) + q[c + 4] * fx) * fy;
}

void bc_grey(const uint8_t *in, int w, int h, float *out, int ow, int oh) {
    ROWS(oh, y, {
        int y0 = (int)((long)y * h / oh), y1 = imax(y0 + 1, (int)((long)(y + 1) * h / oh));
        for (int x = 0; x < ow; x++) {
            int x0 = (int)((long)x * w / ow), x1 = imax(x0 + 1, (int)((long)(x + 1) * w / ow)); float s = 0;
            for (int j = y0; j < y1; j++) for (int i = x0; i < x1; i++) { const uint8_t *p = in + ((size_t)j * w + i) * 4; s += 0.299f * p[0] + 0.587f * p[1] + 0.114f * p[2]; }
            out[y * ow + x] = s / (255.0f * (x1 - x0) * (y1 - y0));
        }
    });
}

void bc_sheet_depth(const float *d, int w, int h, int grow, int blur, float *out) {
    size_t N = (size_t)w * h; float *a = malloc(sizeof(float) * N), *b = malloc(sizeof(float) * N);
    ROWS(h, y, { for (int x = 0; x < w; x++) { float m = -INFINITY; for (int i = -grow; i <= grow; i++) m = fmx(m, d[y * w + imax(0, imin(w - 1, x + i))]); a[y * w + x] = m; } });
    ROWS(h, y, { for (int x = 0; x < w; x++) { float m = -INFINITY; for (int i = -grow; i <= grow; i++) m = fmx(m, a[imax(0, imin(h - 1, y + i)) * w + x]); b[y * w + x] = m; } });
    for (int it = 0; it < 3; it++) {                               // three box blurs ≈ one soft round one
        ROWS(h, y, { for (int x = 0; x < w; x++) { float s = 0; for (int i = -blur; i <= blur; i++) s += b[y * w + imax(0, imin(w - 1, x + i))]; a[y * w + x] = s / (2 * blur + 1); } });
        ROWS(h, y, { for (int x = 0; x < w; x++) { float s = 0; for (int i = -blur; i <= blur; i++) s += a[imax(0, imin(h - 1, y + i)) * w + x]; b[y * w + x] = s / (2 * blur + 1); } });
    }
    memcpy(out, b, sizeof(float) * N); free(a); free(b);
}

void bc_sheet(const uint8_t *im, int w, int h, const float *d, int dw, int dh, float off, float shift, float d0, float zoom, uint8_t *out) {
    ROWS(h, y, {
        for (int x = 0; x < w; x++) {
            float u = ((x + 0.5f) / w - 0.5f) / zoom + 0.5f - shift * d0, v = ((y + 0.5f) / h - 0.5f) / zoom + 0.5f, s = u, c[3];
            for (int k = 0; k < 8; k++) s = u + off * bil(d, dw, dh, s * dw - 0.5f, v * dh - 0.5f);
            pix(im, w, h, s, v, c);
            uint8_t *o = out + ((size_t)y * w + x) * 4; for (int k = 0; k < 3; k++) o[k] = (uint8_t)(c[k] + 0.5f);
            o[3] = 255;
        }
    });
}

static void blur3(uint8_t *im, int w, int h, float s) {
    float k[4]; float t = 0; for (int i = 0; i < 4; i++) { k[i] = expf(-i * i / (2 * s * s)); t += i ? 2 * k[i] : k[i]; }
    const float k0 = k[0] / t, k1 = k[1] / t, k2 = k[2] / t, k3 = k[3] / t;
    uint8_t *o = malloc((size_t)w * h * 4);
    for (int pass = 0; pass < 2; pass++) {
        const uint8_t *in = pass ? o : im; uint8_t *to = pass ? im : o;
        ROWS(h, y, {
            for (int x = 0; x < w; x++) for (int c = 0; c < 4; c++) {
                #define AT(i) in[((size_t)(pass ? imax(0, imin(h - 1, y + (i))) : y) * w + (pass ? x : imax(0, imin(w - 1, x + (i))))) * 4 + c]
                to[((size_t)y * w + x) * 4 + c] = (uint8_t)(k0 * AT(0) + k1 * (AT(1) + AT(-1)) + k2 * (AT(2) + AT(-2)) + k3 * (AT(3) + AT(-3)) + 0.5f);
            }
        });
    }
    free(o);
}

static float crisp(const uint8_t *im, int w, int h) {                // fine detail, middle of the picture
    double s = 0; long n = 0;
    for (int y = h / 8; y < h - h / 8; y += 3) for (int x = w / 8; x < w - w / 8; x++) {
        const uint8_t *p = im + ((size_t)y * w + x) * 4 + 1; s += abs(2 * p[0] - p[4] - p[-4]) + abs(2 * p[0] - p[w * 4] - p[-w * 4]); n++;
    }
    return (float)(s / n);
}

void bc_match_sharpness(uint8_t *a, uint8_t *b, int w, int h) {
    float ca = crisp(a, w, h), cb = crisp(b, w, h);
    uint8_t *s = ca > cb ? a : b; float want = fmn(ca, cb);
    uint8_t *keep = malloc((size_t)w * h * 4); memcpy(keep, s, (size_t)w * h * 4);
    static const float sig[6] = {0.45f, 0.6f, 0.75f, 0.95f, 1.2f, 1.5f};
    for (int i = 0; i < 6 && crisp(s, w, h) > want * 1.06f; i++) { memcpy(s, keep, (size_t)w * h * 4); blur3(s, w, h, sig[i]); }
    free(keep);
}
