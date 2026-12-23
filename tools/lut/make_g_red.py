# OSMK•G RED — black & white, except real reds keep their colour. Each colour is judged on its own:
# a red hue that is saturated and not too dark stays; skin (orange-red, softer) goes grey, so faces don't turn colour.
# Written for OSUMIKA; no outside LUT is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    r, g, b = x[..., 0], x[..., 1], x[..., 2]
    mx, mn = x.max(-1), x.min(-1); d = mx - mn + 1e-9
    h = np.zeros_like(mx)
    h = np.where(mx == r, ((g - b) / d) % 6, h); h = np.where(mx == g, (b - r) / d + 2, h); h = np.where(mx == b, (r - g) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    dist = np.abs(((h - 357 + 180) % 360) - 180)                     # how far from pure red (a touch toward crimson)
    hue_ok = 1 - smooth(12, 24, dist)                                # reds, crimson, scarlet; not orange
    sat_ok = smooth(0.38, 0.58, s)                                   # strong colour only: skin and wood stay grey
    val_ok = smooth(0.14, 0.26, v)                                   # not near black
    keep = (hue_ok * sat_ok * val_ok)[..., None]
    # mono: a punchy, clean B&W with a gentle S
    L = 0.30 * r + 0.59 * g + 0.11 * b
    m = np.clip(L, 0, 1)
    m = m + 0.18 * (m - 0.5) * (1 - np.abs(2 * m - 1))               # S around the mids
    m = 0.02 + m * 0.96
    mono = np.repeat(m[..., None], 3, -1)
    # the kept red: a little richer, same tone curve so it sits in the picture
    col = x.copy()
    lum = (0.30 * col[..., 0] + 0.59 * col[..., 1] + 0.11 * col[..., 2])[..., None]
    col = lum + (col - lum) * 1.12
    col = col + (m[..., None] - lum) * 0.5
    return np.clip(mono * (1 - keep) + col * keep, 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK G RED"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
