# HINATA map data, made at build time from Natural Earth (public domain): states / provinces, 1:10m.
# Writes BCAM/Geo/hinata.grid — one UInt16 per 0.06° cell (0 = sea, else province number + 1), raw DEFLATE —
# and BCAM/Geo/hinata.json — province names, their country, and boxes for the 1X / 2X map views.
import json, os, struct, sys, urllib.request, zlib
import numpy as np
from PIL import Image, ImageDraw

URL = "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_10m_admin_1_states_provinces.geojson"
W, H = 6000, 3000                    # 0.06°
out = sys.argv[1] if len(sys.argv) > 1 else "BCAM/Geo"
os.makedirs(out, exist_ok=True)
data = json.loads(urllib.request.urlopen(URL, timeout=300).read())
img = Image.new("I", (W, H), 0)
d = ImageDraw.Draw(img)
X = lambda lon: (lon + 180) / 360 * W
Y = lambda lat: (90 - lat) / 180 * H
provs, countries, cidx, rings = [], [], {}, []
def near(parts, reach):
    parts = sorted(parts, key=lambda a: -a[0]); B = list(parts[0][1]); box = list(B)
    for _, b in parts[1:]:
        if b[0] > B[0] - reach and b[2] < B[2] + reach and b[1] > B[1] - reach and b[3] < B[3] + reach:
            box = [min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3])]
    return box
for f in data["features"]:
    p, g = f["properties"], f["geometry"]
    if not g: continue
    polys = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
    cname = p.get("admin") or p.get("geonunit") or "?"
    if cname not in cidx: cidx[cname] = len(countries); countries.append({"n": cname, "parts": []})
    n = len(provs) + 1
    box = [180, 90, -180, -90]; mine = []
    for poly in polys:
        ring = poly[0]
        if len(ring) < 3: continue
        xs = [q[0] for q in ring]; ys = [q[1] for q in ring]
        b = [min(xs), min(ys), max(xs), max(ys)]
        box = [min(box[0], b[0]), min(box[1], b[1]), max(box[2], b[2]), max(box[3], b[3])]
        area = abs(sum(ring[i-1][0]*ring[i][1] - ring[i][0]*ring[i-1][1] for i in range(len(ring)))) / 2
        countries[cidx[cname]]["parts"].append((area, b)); mine.append((area, b))
        d.polygon([(X(q[0]), Y(q[1])) for q in ring], fill=n)
        for rg in poly: rings.append((n - 1, rg))                      # every ring, holes too, for the exact lookup     # holes are left filled: an enclave drawn earlier must not be erased
    if mine: box = near(mine, 2.5)                                   # far-off islands don't stretch the 2X view
    provs.append({"n": p.get("name_en") or p.get("name") or "?", "c": cidx[cname], "b": [round(v, 3) for v in box]})
# country box: its biggest piece plus every piece within 12° of it (so far islands don't shrink the map)
for c in countries:
    parts = c.pop("parts")
    c["b"] = [round(v, 3) for v in (near(parts, 12) if parts else [-12, -9, 12, 9])]
grid = np.asarray(img, dtype=np.int64).clip(0, 65535).astype("<u2")
z = zlib.compressobj(9, zlib.DEFLATED, -15)
raw = z.compress(grid.tobytes()) + z.flush()
open(f"{out}/hinata.grid", "wb").write(raw)
json.dump({"w": W, "h": H, "p": provs, "c": countries}, open(f"{out}/hinata.json", "w"), ensure_ascii=False, separators=(",", ":"))
print(len(provs), "provinces,", len(countries), "countries,", len(raw) // 1024, "KB")
# a small country-only grid (0.5°) for the widgets: country index + 1, 0 = sea
pc = np.array([0] + [p["c"] + 1 for p in provs], dtype=np.int64)
ys = ((np.arange(360) + .5) * H / 360).astype(int); xs = ((np.arange(720) + .5) * W / 720).astype(int)
small = pc[np.asarray(grid, dtype=np.int64)[np.ix_(ys, xs)].clip(0, len(pc) - 1)].astype("<u2")
zw = zlib.compressobj(9, zlib.DEFLATED, -15)                    # raw DEFLATE, as NSData .zlib expects
open(f"{out}/hinata_w.grid", "wb").write(zw.compress(small.tobytes()) + zw.flush())

# exact outlines for "which province am I in": the grid is 6 km a cell, too coarse near a border.
# hinata_poly.idx: per ring  UInt16 province, Int32 west south east north (1e-4 °), UInt32 offset, UInt32 points
# hinata_poly.bin: points as zig-zag varint deltas of 1e-4 ° (about 11 m). Read only around the place itself.
def zz(v): return (v << 1) ^ (v >> 63)
def varint(v, b):
    while v >= 0x80: b.append((v & 0x7f) | 0x80); v >>= 7
    b.append(v)
idx, blob = bytearray(), bytearray()
for pi, rg in rings:
    pts = [(round(q[0] * 1e4), round(q[1] * 1e4)) for q in rg]
    if len(pts) < 3: continue
    xs = [a for a, _ in pts]; ys = [b for _, b in pts]
    off = len(blob); px = py = 0
    for a, b in pts: varint(zz(a - px), blob); varint(zz(b - py), blob); px, py = a, b
    idx += struct.pack("<HiiiiII", pi, min(xs), min(ys), max(xs), max(ys), off, len(pts))
open(f"{out}/hinata_poly.idx", "wb").write(idx); open(f"{out}/hinata_poly.bin", "wb").write(blob)
print(len(idx) // 26, "rings,", len(blob) // 1024, "KB outlines")
