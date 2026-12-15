#ifndef StereoCore_h
#define StereoCore_h
#include <stdint.h>

// Two photos of the same moment from two lenses → one clean stereo pair + how near everything is.
// Plain C so it can be tested off the phone. All lengths are in units of the picture WIDTH unless they say px.

/// Where a pixel of picture A is found in picture B:  q = m · (p + (0, poly(p)))   with p, q centred, in widths.
typedef struct { float m[6]; float poly[6]; float score; int matches; } BCAlign;

/// grey images, same size, values 0…1. `zoomHint`: expected size ratio B : A (1 = same angle of view, 0.54 = ultra wide vs wide).
/// Returns 0 when the two pictures could not be matched.
int bc_align(const float *a, const float *b, int w, int h, float zoomHint, BCAlign *out);

/// Redraws B (RGBA8) so it lines up with A.
void bc_warp(const uint8_t *b, int bw, int bh, const BCAlign *al, uint8_t *out, int ow, int oh);

/// Gives `b` the overall colour and contrast of `a` (RGBA8, same size).
void bc_match_colour(const uint8_t *a, uint8_t *b, int w, int h);

/// Disparity (in widths, larger = nearer) on the grid of the left and of the right picture.
int bc_disparity(const float *left, const float *right, int w, int h, float *dl, float *dr);

/// The scene from a point between (0…1) or a little outside the two eyes. Things at disparity d0 stay where they are.
void bc_view(const uint8_t *l, const uint8_t *r, int w, int h,
             const float *dl, const float *dr, int dw, int dh,
             float t, float d0, float zoom, float dlo, float dhi, uint8_t *out);

/// Only one usable eye (phone held upright: the lenses sit above each other): invents the right eye from the left one and its depth.
void bc_second_eye(const uint8_t *l, int w, int h, const float *dl, int dw, int dh, float lo, float hi, uint8_t *r, float *dr);

/// RGBA8 → grey 0…1, averaged down to ow × oh.
void bc_grey(const uint8_t *in, int w, int h, float *out, int ow, int oh);

/// p-th percentile (0…1) of a float list.
float bc_percentile(const float *v, int n, float p);
#endif
