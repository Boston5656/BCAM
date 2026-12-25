// POUR: the DYNAMIC intro's dot-matrix paint (OSUMIKA, Safelight for Mac). Same pattern as LiquidIntro.swift / Intro.cs,
// worked in plain C on flat arrays so a frame takes a few milliseconds instead of most of one.
#ifndef POURCORE_H
#define POURCORE_H
#include <stdint.h>

/// Bytes for the sheets of a grid: pour_sheet fills one of four.
int pour_sheet_size(int cols, int rows);
/// Sheet k (0…3) of the paint at time t; drain < 0: not draining.
void pour_sheet(uint8_t *sheet, int cols, int rows, double t, double drain, int k);
/// The four sheets (one after another) → dot sizes 0…1 for the grid.
void pour_combine(const uint8_t *sheets, float *out, int cols, int rows, double drain);
/// Draws rows y0…y1 of the dots into premultiplied RGBA on black: dot spacing `pitch` pixels, sizes × `grow`.
void pour_raster(uint8_t *px, int stride, int w, int h, int y0, int y1, const float *f, int cols, int rows,
                 float pitch, float grow, uint8_t r, uint8_t g, uint8_t b);
#endif
