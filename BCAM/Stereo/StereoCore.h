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

/// Depth for "sheet" drawing: objects keep their shape (and a little margin), the change of depth is spread over the background next to them.
void bc_sheet_depth(const float *d, int w, int h, int grow, int blur, float *out);

/// The picture from another point of view, drawn as one stretched sheet: nothing is cut, so no torn edges.
/// `off`: distance from this eye to the new viewpoint (+ = to the right). Things at depth d0 move by shift·d0 only.
void bc_sheet(const uint8_t *im, int w, int h, const float *d, int dw, int dh, float off, float shift, float d0, float zoom, uint8_t *out);

/// Softens whichever picture is crisper until both look alike (RGBA8, same size).
void bc_match_sharpness(uint8_t *a, uint8_t *b, int w, int h);

/// RGBA8 → grey 0…1, averaged down to ow × oh.
void bc_grey(const uint8_t *in, int w, int h, float *out, int ow, int oh);

/// p-th percentile (0…1) of a float list.
float bc_percentile(const float *v, int n, float p);


/// Evens out what is left after bc_match_colour: region by region, `b` gets the brightness and tint of `a` (RGBA8, same size).
void bc_match_local(const uint8_t *a, uint8_t *b, int w, int h);
#endif
