# OSMK•JP CLEAR — bright, airy, clean Japanese street film: lifted soft blacks with a cool mint cast, low contrast,
# open mids, clean (not yellow) highlights, gently muted colour, soft peach skin, pale mint greens, soft cyan blues.
# All curves written for OSUMIKA; no outside LUT is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    # 1. open the mids, soften contrast, lift the floor, keep highlights clean
    def curve(v, lift, top, gam):
        v = v ** gam
        s = v + 0.06 * np.sin(np.pi * v) * (v - 0.5)          # a whisper of S, mostly flat
        return lift + (top - lift) * np.clip(s, 0, 1)
    r = curve(x[..., 0], 0.060, 0.985, 0.88)
    g = curve(x[..., 1], 0.072, 0.990, 0.87)
    b = curve(x[..., 2], 0.080, 0.985, 0.90)
    y = np.stack([r, g, b], -1)
    L = 0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2]
    # 2. cool mint in the shadows, a touch of peach in the mids (skin), neutral clean highlights
    shd = (1 - smooth(0.1, 0.4, L))[..., None]
    mid = (smooth(0.35, 0.55, L) * (1 - smooth(0.6, 0.85, L)))[..., None]
    y = y + shd * np.array([-0.014, 0.004, 0.010]) + mid * np.array([0.012, 0.004, -0.004])
    y = np.clip(y, 0, 1)
    # 3. colour in HSV: gently muted, skin soft, greens minty, blues soft cyan
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, skin, yellow = band(2, 24), band(24, 16), band(52, 20)
    green, cyan, blue, mag = band(115, 50), band(185, 30), band(220, 38), band(300, 45)
    h = h + red * 4 + skin * (-3) + green * 14 * (h > 90) + blue * (-12) + mag * (-10)
    sat = 0.80 + yellow * 0.10 + red * 0.06 - green * 0.12 - blue * 0.08 - mag * 0.15 - skin * 0.06
    s = np.clip(s * sat, 0, 1)
    v = np.clip(v * (1 + green * 0.04 + skin * 0.03 * smooth(0.3, 0.8, v)), 0, 1)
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
        f.write('TITLE "OSMK JP CLEAR"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
