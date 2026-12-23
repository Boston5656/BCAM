# OSMK•JP TOY — poster-bright street: teal shadows and sky, cyan-grey steel, signs in punchy red, orange and yellow,
# a soft lifted floor, crisp mids. All curves written for OSUMIKA; no outside LUT or preset is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    def curve(v, lift, top, k, pivot):
        s = 1 / (1 + np.exp(-k * (v - pivot)))
        s0 = 1 / (1 + np.exp(k * pivot)); s1 = 1 / (1 + np.exp(-k * (1 - pivot)))
        return lift + (top - lift) * (0.55 * (s - s0) / (s1 - s0) + 0.45 * v)
    r = curve(x[..., 0], 0.030, 0.985, 6.0, 0.52)
    g = curve(x[..., 1], 0.052, 0.975, 5.4, 0.48)
    b = curve(x[..., 2], 0.068, 0.965, 5.0, 0.46)      # blue lifted low: teal shadows
    y = np.stack([r, g, b], -1)
    L = 0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2]
    shd = (1 - smooth(0.08, 0.45, L))[..., None]
    y = y + shd * np.array([-0.024, 0.010, 0.016])
    y = np.clip(y, 0, 1)
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(4, 22), band(26, 18), band(50, 18)
    green, cyan, blue, mag = band(110, 45), band(180, 30), band(215, 38), band(300, 45)
    # blues and greens to teal, everything warm made louder (skin held back)
    h = h + blue * (-22) + green * 26 * (h > 100) + yellow * (-4) + mag * (-14)
    sat = 1.0 + red * 0.24 + orange * 0.22 + yellow * 0.12 - green * 0.30 - blue * 0.18 + cyan * 0.06 - mag * 0.2
    s = np.clip(s * sat, 0, 1)
    v = np.clip(v * (1 + orange * 0.04 + yellow * 0.03 - blue * 0.04), 0, 1)
    skin = band(24, 16) * smooth(0.15, 0.35, s) * (1 - smooth(0.6, 0.85, s))
    s = s - skin * 0.16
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
        f.write('TITLE "OSMK JP TOY"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
