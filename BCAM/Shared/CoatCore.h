#ifndef CoatCore_h
#define CoatCore_h
#include <stdint.h>
// Raised carbon for the STEEL watermarks and the photo widget, the same on the iPhone, in the widget and on Safelight PC.
// The surface rolls down at its outline and into every window, with a gentle dome over it; GLOSS adds a clear coat that
// mirrors a studio (a soft box up-left, strip lights at the sides), stronger at grazing angles. Our own maths, no one's look.
// px: 4 bytes a pixel (any order: all three colours get the same treatment), top row first. Works on rows y0 ..< y1.
// Outline: ox oy ow oh with corner radius orad. holes: n × (x, y, w, h, r) — windows the surface rolls into (left alone).
// U: one hundredth of the photo's short side (sets how wide the rolls are). gloss: 1 gloss, 0 matte.
void bc_coat(uint8_t *px, int stride, int w, int h, int y0, int y1,
             float ox, float oy, float ow, float oh, float orad, const float *holes, int n, float U, int gloss);
#endif
