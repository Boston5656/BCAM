# OSMK•HS DEEP — warm, deep, earthy: dense shadows with a brown floor, amber mids, creamy highlights,
# rich ochre/rust, greens pulled to muted olive-teal, blues quietened. All curves written here, no outside LUT.
import numpy as np, sys
N = 33
def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1); return t * t * (3 - 2 * t)

def grade(rgb):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    x = np.stack([r, g, b], -1)
    # 1. tone: a gentle toe that sinks the shadows, an S through the mids, a soft shoulder for highlights
    def tone(v):
        v = np.clip(v, 0, 1)
        toe = v ** 1.3                                   # denser shadows
        s = toe + 0.22 * (toe - 0.45) * (1 - np.abs(2 * toe - 0.9).clip(0, 1))   # mid contrast around 0.45
        sh = np.where(s > 0.82, 0.82 + (s - 0.82) * 0.62 / (1 + (s - 0.82) * 1.2), s)   # shoulder
        return np.clip(sh, 0, 1)
    y = tone(x)
    L = 0.2126 * y[..., 0] + 0.7152 * y[..., 1] + 0.0722 * y[..., 2]
    # 2. split warmth: brown in the shadows, amber in the mids, cream in the highlights
    shw = (1 - smooth(0.0, 0.35, L))[..., None]
    mid = (smooth(0.15, 0.45, L) * (1 - smooth(0.55, 0.85, L)))[..., None]
    hiw = smooth(0.6, 1.0, L)[..., None]
    y = y + shw * np.array([0.040, 0.016, -0.012]) * (L[..., None] * 2.2).clip(0, 1) \
          + mid * np.array([0.050, 0.020, -0.050]) \
          + hiw * np.array([0.028, 0.012, -0.055])
    y = np.clip(y, 0, 1)
    # 3. hue work in HSV
    mx, mn = y.max(-1), y.min(-1); d = mx - mn + 1e-9
    h = np.zeros_like(mx)
    rr, gg, bb = y[..., 0], y[..., 1], y[..., 2]
    h = np.where(mx == rr, ((gg - bb) / d) % 6, h)
    h = np.where(mx == gg, (bb - rr) / d + 2, h)
    h = np.where(mx == bb, (rr - gg) / d + 4, h)
    h = h * 60.0; s = np.where(mx > 0, d / (mx + 1e-9), 0); v = mx
    def band(c, w): dd = np.abs(((h - c + 180) % 360) - 180); return np.clip(1 - dd / w, 0, 1) ** 1.5
    red, orange, yellow = band(5, 28), band(32, 22), band(55, 22)
    green, teal, blue, mag = band(115, 55), band(180, 35), band(225, 40), band(300, 45)
    # hue pulls: reds toward rust, yellows toward ochre, greens toward olive-teal, blues toward slate teal
    h = h + red * 6 + yellow * (-9) + green * np.where(h < 120, -14, 22) * 0.6 + blue * (-16) + mag * (-12)
    # saturation: rich earth tones, quiet greens and blues, everything a touch denser
    sat = 0.90 + orange * 0.16 + red * 0.08 + yellow * 0.04 - green * 0.42 - teal * 0.38 - blue * 0.40 - mag * 0.35
    s = np.clip(s * sat, 0, 1)
    # value: greens and blues sit lower, reds a little deeper (maroon cloth)
    v = np.clip(v * (1 - green * 0.07 - blue * 0.09 - teal * 0.05 - red * 0.04 * smooth(0.0, 0.6, v)), 0, 1)
    # skin guard: keep faces from going orange
    skin = band(24, 16) * smooth(0.15, 0.35, s) * (1 - smooth(0.6, 0.85, s))
    s = s - skin * 0.05
    h = h % 360
    c = v * s; hp = h / 60; xx = c * (1 - np.abs(hp % 2 - 1)); m = v - c
    z = np.zeros_like(c); i = np.floor(hp).astype(int) % 6
    out = np.select([i[..., None] == k for k in range(6)],
                    [np.stack(t, -1) for t in [(c, xx, z), (xx, c, z), (z, c, xx), (z, xx, c), (xx, z, c), (c, z, xx)]])
    out = out + m[..., None]
    # 4. floor: never pure black, a warm brown-black; highlights never pure white
    out = 0.010 + out * (0.972 - 0.010)
    out = out + np.array([0.004, 0.0, -0.004]) * (1 - out.mean(-1, keepdims=True))
    return np.clip(out, 0, 1)

if __name__ == "__main__":
    g = np.linspace(0, 1, N)
    b, gg, r = np.meshgrid(g, g, g, indexing="ij")          # red changes fastest
    lut = grade(np.stack([r, gg, b], -1)).reshape(-1, 3)
    with open(sys.argv[1], "w") as f:
        f.write('TITLE "OSMK HS DEEP"\nLUT_3D_SIZE 33\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n')
        for p in lut: f.write(f"{p[0]:.6f} {p[1]:.6f} {p[2]:.6f}\n")
