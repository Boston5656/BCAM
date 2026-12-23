# OSMK•JP WIN — a rainy day in a Japanese street: the whole frame washed in a soft cyan-teal haze, low contrast,
# milky cyan-white highlights, greens and blues sunk into teal, yellows muted to ochre, reds left burning bright.
# All curves written for OSUMIKA; no outside LUT or preset is used.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    x = np.clip(rgb, 0, 1)
    def curve(v, lift, top, gam, k):
        v = v ** gam
        s = v + k * (v - 0.5) * (1 - np.abs(2 * v - 1))
        return lift + (top - lift) * np.clip(s, 0, 1)
    r = curve(x[..., 0], 0.050, 0.935, 1.04, 0.10)
    g = curve(x[..., 1], 0.078, 0.975, 0.94, 0.06)
    b = curve(x[..., 2], 0.088, 0.975, 0.92, 0.04)
    y = np.stack([r, g, b], -1)
    y = np.clip(y, 0, 1)
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.zeros_like(mx)
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h); h = np.where(mx == gg, (bb - rr) / d + 2, h); h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(2, 22), band(26, 16), band(50, 20)
    green, cyan, blue, mag = band(115, 50), band(180, 30), band(215, 40), band(300, 45)
    h = h + green * 40 * (h > 90) + blue * (-30) + yellow * (-8) + mag * (-20)
    sat = 0.78 + red * 0.55 - orange * 0.10 - yellow * 0.22 - green * 0.30 + cyan * 0.05 - blue * 0.20 - mag * 0.25
    s = np.clip(s * sat, 0, 1)
    v = np.clip(v * (1 + red * 0.04 - green * 0.06), 0, 1)
    skin = band(24, 16) * smooth(0.15, 0.35, s) * (1 - smooth(0.6, 0.85, s))
    s = s - skin * 0.08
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
        f.write('TITLE "OSMK JP WIN"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
