#include "CoatCore.h"
#include <math.h>
#include <stdlib.h>

static float toL[256], toS[4097];
static int ready = 0;
static void tables(void) {
    if (ready) return;
    for (int k = 0; k < 256; k++) { float v = k / 255.f; toL[k] = v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); }
    for (int k = 0; k <= 4096; k++) { float v = k / 4096.f; toS[k] = 255 * (v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - 0.055f); }
    ready = 1;
}
static inline float cl(float v, float a, float b) { return v < a ? a : (v > b ? b : v); }
// rounded box: signed distance (inside < 0)
static inline float sdr(float px, float py, float x, float y, float w, float h, float r) {
    float cx = x + w / 2, cy = y + h / 2, qx = fabsf(px - cx) - (w / 2 - r), qy = fabsf(py - cy) - (h / 2 - r);
    float ax = qx > 0 ? qx : 0, ay = qy > 0 ? qy : 0, m = qx > qy ? qx : qy;
    return sqrtf(ax * ax + ay * ay) + (m < 0 ? m : 0) - r;
}
static inline float sf(float v, float lo, float hi, float e) { return cl((v - lo) / e, 0, 1) * cl((hi - v) / e, 0, 1); }

static float height(float px, float py, float ox, float oy, float ow, float oh, float orad, const float *holes, int n, float U) {
    float dO = -sdr(px, py, ox, oy, ow, oh, orad), dH = 1e9f;
    for (int k = 0; k < n; k++) { const float *b = holes + k * 5; float d = sdr(px, py, b[0], b[1], b[2], b[3], b[4]); if (d < dH) dH = d; }
    if (dO <= 0 || dH <= 0) return 0;
    float RO = U * 2.2f, RH = U * 1.4f, DOME = U * 5;
    float ta = cl(dO / RO, 0, 1), tb = cl(dH / RH, 0, 1);
    float a = sqrtf(fmaxf(0, 1 - (1 - ta) * (1 - ta))) * RO, b = sqrtf(fmaxf(0, 1 - (1 - tb) * (1 - tb))) * RH;
    float ux = (px - ox) / ow * 2 - 1, uy = (py - oy) / oh * 2 - 1;
    return fminf(a, b) + DOME * (1 - ux * ux) * (1 - uy * uy) * fminf(ta, tb);
}

void bc_coat(uint8_t *px, int stride, int w, int h, int y0, int y1,
             float ox, float oy, float ow, float oh, float orad, const float *holes, int n, float U, int gloss) {
    tables();
    int X0 = (int)fmaxf(0, floorf(ox)), X1 = (int)fminf((float)w, ceilf(ox + ow));
    int Y0 = (int)fmaxf(0, floorf(oy)), Y1 = (int)fminf((float)h, ceilf(oy + oh));
    if (y0 < Y0) y0 = Y0;
    if (y1 > Y1) y1 = Y1;
    if (y0 >= y1 || X1 - X0 < 3) return;
    int ya = y0 - 1 < 0 ? 0 : y0 - 1, yb = y1 + 1 > h ? h : y1 + 1, W = X1 - X0, R = yb - ya;
    float *H = malloc(sizeof(float) * (size_t)W * R);
    if (!H) return;
    for (int j = 0; j < R; j++) for (int i = 0; i < W; i++) H[j * W + i] = height(X0 + i + 0.5f, ya + j + 0.5f, ox, oy, ow, oh, orad, holes, n, U);
    for (int y = y0; y < y1; y++) {
        int j = y - ya;
        if (j < 1 || j >= R - 1) continue;
        uint8_t *row = px + (size_t)y * stride;
        for (int i = 1; i < W - 1; i++) {
            float hk = H[j * W + i];
            if (hk == 0) continue;
            float gx = (H[j * W + i + 1] - H[j * W + i - 1]) / 2, gy = (H[(j + 1) * W + i] - H[(j - 1) * W + i]) / 2;
            float nl = sqrtf(gx * gx + gy * gy + 1), nx = -gx / nl, ny = -gy / nl, nz = 1 / nl;
            // the weave: darker where it rolls away, a little brighter where it faces the light
            float shade = (0.55f + 0.45f * nz * nz * nz) * (1 + (gloss ? 1.6f : 0.7f) * fmaxf(-0.4f, -0.2f * nx - 0.9f * ny));
            float refl;
            if (gloss) {
                float rx = 2 * nz * nx, ry = 2 * nz * ny;
                float env = sf(rx, -.70f, .22f, .03f) * sf(ry, -.95f, -.07f, .02f) * 2.6f + sf(rx, -.70f, .22f, .25f) * sf(ry, -.95f, -.07f, .2f) * .6f
                          + sf(rx, .52f, .58f, .012f) * sf(ry, -.9f, .9f, .1f) * 9 + sf(rx, -.80f, -.76f, .012f) * sf(ry, -.9f, .6f, .1f) * 4
                          + .10f * cl(-ry, 0, 1) + .02f;
                float f = 1 - nz, f5 = f * f * f * f * f;
                refl = fminf(1, env * (0.04f + 0.96f * f5));
            } else refl = 0.002f + 0.012f * cl(-ny * 4, 0, 1) * nz;
            uint8_t *p = row + (size_t)(X0 + i) * 4;
            for (int c = 0; c < 3; c++) {
                float L = toL[p[c]] * shade, v = 1 - (1 - L) * (1 - refl);
                p[c] = (uint8_t)(toS[(int)(cl(v, 0, 1) * 4096 + 0.5f)] + 0.5f);
            }
        }
    }
    free(H);
}
