# OSMK•JP MOSS — moody street film: moss-green shadows, teal-grey sky and roofs, muted olive greens,
# warm wood, orange and red lanterns kept rich, clean cool whites, firm contrast with a soft lifted floor.
# All curves written for OSUMIKA; no outside LUT or preset is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    def curve(v, lift, top, k, pivot):
        s = 1 / (1 + np.exp(-k * (v - pivot)))
        s0 = 1 / (1 + np.exp(k * pivot)); s1 = 1 / (1 + np.exp(-k * (1 - pivot)))
        s = (s - s0) / (s1 - s0)
        return lift + (top - lift) * (0.6 * s + 0.4 * v)
    r = curve(x[..., 0], 0.036, 0.965, 6.6, 0.52)       # red a touch firmer: warm things stay alive
    g = curve(x[..., 1], 0.060, 0.960, 6.0, 0.49)       # green lifted in the toe: the moss floor
    b = curve(x[..., 2], 0.054, 0.945, 5.8, 0.51)
    y = np.stack([r, g, b], -1)
    L = 0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2]
    shd = (1 - smooth(0.08, 0.45, L))[..., None]
    mid = (smooth(0.25, 0.5, L) * (1 - smooth(0.55, 0.85, L)))[..., None]
    hi = smooth(0.7, 1.0, L)[..., None]
    y = y + shd * np.array([-0.032, 0.018, 0.004]) + mid * np.array([-0.014, 0.014, -0.006]) + hi * np.array([-0.004, 0.002, 0.008])
    y = np.clip(y, 0, 1)
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(4, 22), band(26, 18), band(52, 20)
    green, cyan, blue, mag = band(110, 50), band(180, 30), band(215, 38), band(300, 45)
    # greens to olive-moss, yellows a little toward olive, blues to slate teal, reds/oranges held
    h = h + yellow * (-6) + green * np.where(h < 110, -10, 8) + blue * (-24) + cyan * (-6) + mag * (-12)
    sat = 0.84 + red * 0.14 + orange * 0.18 - yellow * 0.10 - green * 0.34 - cyan * 0.20 - blue * 0.38 - mag * 0.30
    s = np.clip(s * sat, 0, 1)
    v = np.clip(v * (1 - green * 0.10 - blue * 0.06 + orange * 0.03), 0, 1)
    skin = band(24, 16) * smooth(0.15, 0.35, s) * (1 - smooth(0.6, 0.85, s))
    s = s - skin * 0.06
    h = h % 360
    c = v * s; hp = h / 60; xx = c * (1 - np.abs(hp % 2 - 1)); m = v - c
    z = np.zeros_like(c); i = np.floor(hp).astype(int) % 6
    out = np.select([i[..., None] == k for k in range(6)],
                    [np.stack(t, -1) for t in [(c, xx, z), (xx, c, z), (z, c, xx), (z, xx, c), (xx, z, c), (c, z, xx)]])
    return np.clip(out + m[..., None], 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK JP MOSS"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
