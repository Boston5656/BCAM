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
    EC_FREE = 63,            // 4 × 16 × (x, y), 0…1: a free curve per channel (RGB, R, G, B); x < 0 = no point.
                             // A channel with 2 or more points uses them instead of its five points.
    EC_LIGHTS = 191, EC_DARKS = 192,   // the upper and lower middle tones, −100…100
    EC_PRO = 193,            // 1: GRADING PRO — the seven wheels below are used instead of the three above
    EC_PGRADE = 194,         // 7 × 3: global, black, dark, shadow, light, highlight, specular — hue, amount, brightness
    EC_COUNT = 215
};

/// n³ RGBA floats, red fastest, in ordinary (sRGB) values.
void bc_edit_cube(const float *v, int n, float *out);
/// The tone curve through its five points (smooth, never overshoots). `p`: 5 offsets, −100…100.
float bc_edit_curve(const float *p, float x);
/// A free curve through up to 16 points (x, y pairs, 0…1, any order; x < 0 = unused). Smooth, never overshoots.
float bc_edit_curve_free(const float *xy, float x);
#endif
