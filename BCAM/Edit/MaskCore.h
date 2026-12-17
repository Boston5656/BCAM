#ifndef MaskCore_h
#define MaskCore_h
#include <stdint.h>
// Masks of the EDIT page. Lengths are parts of the photo's height: u = x · width / height, v = y (0 at the top).
// p: kind (0 linear · 1 radial · 2 cone · 3 brush), centre u v, angle (rad), rx, ry, spread (rad), reach, edge 0…1, amount 0…1, inverted
enum { MC_KIND = 0, MC_U, MC_V, MC_A, MC_RX, MC_RY, MC_S, MC_R, MC_EDGE, MC_AMT, MC_INV, MC_COUNT };
/// Rows y0 ..< y1 of a w-wide picture. `t`: pixel → (u, v): u = t0·x + t2·y + t4, v = t1·x + t3·y + t5.
/// `pts`: brush only, n × (u, v, 1 = a new stroke starts here).
void bc_mask(const float *p, const float *pts, int n, const float *t, int w, int y0, int y1, uint8_t *out);
/// Strength 0…1 at one point (without amount).
float bc_mask_at(const float *p, const float *pts, int n, float u, float v);
#endif
