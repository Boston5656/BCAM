# OSMK•JP SEPIA — warm vintage print, still in colour: cream highlights, faded warm-brown floor, soft contrast,
# dusty coral reds, khaki-olive greens, blues faded to grey-teal, everything sitting in a gentle sepia warmth.
# All curves written for OSUMIKA; no outside LUT or preset is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    def curve(v, lift, top, k):
        s = v + k * (v - 0.5) * (1 - np.abs(2 * v - 1))
        return lift + (top - lift) * np.clip(s, 0, 1)
    r = curve(x[..., 0], 0.070, 0.975, 0.10)
    g = curve(x[..., 1], 0.058, 0.945, 0.10)
    b = curve(x[..., 2], 0.040, 0.865, 0.08)              # blue held down at both ends: the sepia warmth
    y = np.clip(np.stack([r, g, b], -1), 0, 1)
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(4, 22), band(26, 18), band(50, 20)
    green, cyan, blue, mag = band(110, 50), band(180, 30), band(215, 40), band(300, 45)
    h = h + red * 6 + green * (-28) * (h > 60) + yellow * (-4) + blue * (-18) + mag * 14
    sat = 0.78 + red * 0.08 - green * 0.32 - cyan * 0.35 - blue * 0.40 - mag * 0.25
    s = np.clip(s * sat, 0, 1)
    h = h % 360
    c = v * s; hp = h / 60; xx = c * (1 - np.abs(hp % 2 - 1)); m = v - c
    z = np.zeros_like(c); i = np.floor(hp).astype(int) % 6
    out = np.select([i[..., None] == k for k in range(6)],
                    [np.stack(t, -1) for t in [(c, xx, z), (xx, c, z), (z, c, xx), (z, xx, c), (xx, z, c), (c, z, xx)]])
    out = out + m[..., None]
    # a gentle sepia wash over everything, most in the mids
    L = (0.2126 * out[..., 0] + 0.7152 * out[..., 1] + 0.0722 * out[..., 2])[..., None]
    sep = np.concatenate([L * 1.07 + 0.02, L * 0.98 + 0.01, L * 0.80], -1)
    w = (0.18 + 0.10 * (1 - np.abs(2 * L - 1)))
    return np.clip(out * (1 - w) + sep * w, 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK JP SEPIA"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
