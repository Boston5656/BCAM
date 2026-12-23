# OSMK•DK FILM — a consumer colour-negative print look: milky lifted blacks with a cool green-cyan cast, soft contrast,
# warm creamy skin and mids, pale yellow-tinted highlights, punchy reds, skies pulled to pale cyan, greens toward teal.
# Every curve here is written for OSUMIKA; no outside LUT or film data is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    # 1. a soft print curve per channel (the slight crossover gives the film colour)
    def curve(v, lift, gain, k, pivot):
        s = 1 / (1 + np.exp(-k * (v - pivot)))
        s0 = 1 / (1 + np.exp(k * pivot)); s1 = 1 / (1 + np.exp(-k * (1 - pivot)))
        s = (s - s0) / (s1 - s0)
        return lift + (gain - lift) * (0.55 * s + 0.45 * v)
    r = curve(x[..., 0], 0.068, 0.975, 4.8, 0.45)
    g = curve(x[..., 1], 0.080, 0.968, 4.5, 0.46)
    b = curve(x[..., 2], 0.088, 0.915, 4.2, 0.49)
    y = np.stack([r, g, b], -1)
    L = 0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2]
    # 2. warm the mids a touch (skin), keep the shadows cool
    mid = (smooth(0.25, 0.5, L) * (1 - smooth(0.6, 0.9, L)))[..., None]
    shd = (1 - smooth(0.05, 0.3, L))[..., None]
    y = y + mid * np.array([0.022, 0.010, -0.012]) + shd * np.array([-0.012, 0.004, 0.010])
    y = np.clip(y, 0, 1)
    # 3. hue and saturation in HSV
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(2, 26), band(28, 20), band(52, 20)
    green, cyan, blue, mag = band(115, 50), band(185, 30), band(222, 38), band(300, 45)
    h = h + red * (-4) + yellow * (-4) + green * 18 * (h > 100) + blue * (-20) + mag * (-15)
    sat = 0.86 + red * 0.20 + orange * 0.06 - green * 0.10 - blue * 0.25 - cyan * 0.05 - mag * 0.25
    s = np.clip(s * sat, 0, 1)
    v = np.clip(v * (1 + blue * 0.05 * smooth(0.4, 0.9, v) - red * 0.03), 0, 1)
    skin = band(24, 16) * smooth(0.15, 0.35, s) * (1 - smooth(0.6, 0.85, s))
    s = s - skin * 0.04
    h = h % 360
    c = v * s; hp = h / 60; xx = c * (1 - np.abs(hp % 2 - 1)); m = v - c
    z = np.zeros_like(c); i = np.floor(hp).astype(int) % 6
    out = np.select([i[..., None] == k for k in range(6)],
                    [np.stack(t, -1) for t in [(c, xx, z), (xx, c, z), (z, c, xx), (z, xx, c), (xx, z, c), (c, z, xx)]])
    out = out + m[..., None]
    return np.clip(out, 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK DK FILM"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
