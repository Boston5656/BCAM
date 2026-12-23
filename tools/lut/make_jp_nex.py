# OSMK•JP NEX — near-monochrome Japanese street look: colour drained almost away, bright clean whites,
# deep inky blacks, cool neutral greys, a little life kept in skin and lips.
# All curves written for OSUMIKA; no outside LUT or preset is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    # tone: inky toe, open bright top (windows go clean white, not grey)
    def tone(v):
        toe = v ** 1.25
        s = toe + 0.20 * (toe - 0.5) * (1 - np.abs(2 * toe - 1))
        lift = s + 0.10 * smooth(0.55, 1.0, s) * (1 - s)          # brighten the upper end
        return np.clip(0.012 + lift * 0.982, 0, 1)
    y = tone(x)
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    skin, red = band(22, 18), band(2, 18)
    keep = 0.22 + skin * 0.30 + red * 0.32                        # how much colour stays
    L = (0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2])[..., None]
    out = L + (y - L) * keep[..., None]
    # cool neutral greys, a breath of warmth in the brightest whites so they read as paper, not blue
    shd = (1 - smooth(0.05, 0.5, L[..., 0]))[..., None]; hi = smooth(0.8, 1.0, L[..., 0])[..., None]
    out = out + shd * np.array([-0.004, 0.0, 0.006]) + hi * np.array([0.004, 0.003, 0.0])
    return np.clip(out, 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK JP NEX"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
