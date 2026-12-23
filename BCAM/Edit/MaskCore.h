#ifndef MaskCore_h
#define MaskCore_h
#include <stdint.h>
// Masks of the EDIT page, the same on the iPhone and on Safelight PC (osmk_core.dll).
// Lengths are parts of the photo's height: u = x · width / height, v = y (0 at the top).
// p: kind, centre u v, angle (rad), rx, ry, spread (rad), reach / brush radius, edge 0…1, amount 0…1, inverted,
//    expand −1…1 (the soft edge moves out / in), falloff −1…1 (the soft edge leans full / empty), round 0…1 (RADIAL: ellipse → squircle)
// kinds: 0 linear · 1 radial · 2 cone · 3 brush · 4 person (not here) · 5 band · 6 lasso
enum { MC_KIND = 0, MC_U, MC_V, MC_A, MC_RX, MC_RY, MC_S, MC_R, MC_EDGE, MC_AMT, MC_INV, MC_EXPAND, MC_FALLOFF, MC_ROUND, MC_COUNT };
enum { MK_LINEAR = 0, MK_RADIAL, MK_CONE, MK_BRUSH, MK_PERSON, MK_BAND, MK_LASSO };
/// Rows y0 ..< y1 of a w-wide picture. `t`: pixel → (u, v): u = t0·x + t2·y + t4, v = t1·x + t3·y + t5.
/// `pts`: brush and lasso, n × (u, v, 1 = a new stroke starts here). A lasso is one closed ring.
void bc_mask(const float *p, const float *pts, int n, const float *t, int w, int y0, int y1, uint8_t *out);
/// Strength 0…1 at one point (without amount).
float bc_mask_at(const float *p, const float *pts, int n, float u, float v);

/// SNAP: the path along the strongest edges from (x0, y0) to (x1, y1) in a w × h grey picture (no AI: least cost path,
/// cost low where brightness changes a lot). Writes up to `max` points (x, y pairs, from start to end); returns how many.
int bc_snap(const uint8_t *grey, int w, int h, int x0, int y0, int x1, int y1, int *out, int max);

/// RANGE: limits a mask to some brightness or some colour of the photo. rp: mode (0 off · 1 brightness · 2 colour),
/// low 0…1, high 0…1, softness 0…1, hue (degrees), width 0…1. Values are display (sRGB) 0…1.
enum { MR_MODE = 0, MR_LOW, MR_HIGH, MR_SOFT, MR_HUE, MR_WIDTH, MR_COUNT };
float bc_range_at(const float *rp, float r, float g, float b);
/// The same as a colour cube (n³ RGBA floats, red fastest; the weight in r, g and b) for Core Image.
void bc_range_cube(const float *rp, int n, float *out);
/// Safelight PC: mask[i] ×= weight of the pixel (BGRA bytes, w × h).
void bc_range_apply(const uint8_t *bgra, int w, int h, const float *rp, uint8_t *mask);
#endif
