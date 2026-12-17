#ifndef EditCore_h
#define EditCore_h
#include <stdint.h>

// All colour work of the EDIT page as one function of (r, g, b), baked into a colour cube. Plain C: fast, and testable off the phone.
// `v` (EC_COUNT floats): sliders are −100…100 (or 0…100), hues in degrees.
enum {
    EC_CONTRAST = 0, EC_HIGHLIGHT, EC_SHADOW, EC_WHITES, EC_BLACKS, EC_VIBRANCE, EC_SATURATION, EC_DEHAZE,
    EC_CURVE = 8,            // 4 × 5: RGB, R, G, B — offset of the points at 0, ¼, ½, ¾, 1
    EC_HUE = 28,             // 8: red orange yellow green aqua blue purple magenta
    EC_SAT = 36,             // 8
    EC_LUM = 44,             // 8
    EC_GRADE = 52,           // 3 × 3: shadow, midtone, highlight — hue, amount, brightness
    EC_BLEND = 61, EC_BALANCE = 62,
    EC_COUNT = 63
};

/// n³ RGBA floats, red fastest, in ordinary (sRGB) values.
void bc_edit_cube(const float *v, int n, float *out);
/// The tone curve through its five points (smooth, never overshoots). `p`: 5 offsets, −100…100.
float bc_edit_curve(const float *p, float x);
#endif
