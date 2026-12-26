import AppKit
import QuartzCore

/// TOY SKIN · OSCILLO ("BEWARE SAFELIGHT"): the same editor dressed as a bench instrument.
/// The photo screen on the left (62–78 % of the width), under it the GALLERY key, the photo picker and four LOOK knobs;
/// on the right the run keys, the menu keys, the module screen (curve, wheels, lists: the panel's own drawing)
/// and one knob for every value of the menu. Every key that is not a knob is a dot-matrix glass pill.
/// CLASSIC stays as it was; the title bar's SKIN pill switches between them.
extension MainView {
    static let ScreenSizes = [62, 66, 70, 74, 78]
    static var ToyFile: String { (Store.ConfigDir as NSString).appendingPathComponent("toyskin") }

    struct OscLayout { var run, menu, module, knobs, bottom: CGRect }

    // MARK: setting

    func LoadToy() {
        guard let s = try? String(contentsOfFile: MainView.ToyFile, encoding: .utf8) else { return }
        let p = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        oscillo = p.first == "OSCILLO"
        if p.count > 1, let n = Int(p[1]), MainView.ScreenSizes.contains(n) { screenPct = n }
        if oscillo { panelHidden = false }
    }

    func SaveToy() {
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        try? "\(oscillo ? "OSCILLO" : "CLASSIC"),\(screenPct)".write(toFile: MainView.ToyFile, atomically: true, encoding: .utf8)
    }

    func ToggleToy() {
        oscillo.toggle()
        folderMenu = false
        if oscillo { panelHidden = false; page = "tools"; panelIn = 1; panelVel = 0; stripScroll = 0; stripTarget = 0 }
        else { stripScroll = 0; stripTarget = 0 }
        layers[.Panel]!.Hits = []; layers[.Strip]!.Hits = []
        SaveToy()
        Glitch(oscillo ? "unfold" : "fold")
        Invalidate()
    }

    /// SCREEN 62 → 66 → 70 → 74 → 78 → 62 %.
    func NextScreenSize() {
        let all = MainView.ScreenSizes, i = all.firstIndex(of: screenPct) ?? 1
        screenPct = all[(i + 1) % all.count]
        Sound.Play("tab1")
        SaveToy(); Invalidate()
    }

    // MARK: layout

    func ArrangeOscillo(_ W: CGFloat, _ H: CGFloat) {
        let u = min(max(H / 780, 1), 1.6)
        if abs(u - U) > 0.01 { U = u; for l in layers.values { l.Dirty = true } }
        let m = S(14), top = TitleH + S(12), gap = S(18), rowH = S(98)
        let leftW = ((W - m * 2 - gap) * CGFloat(screenPct) / 100).rounded()
        screenRect = CGRect(m, top, leftW, H - m - rowH - S(12) - top)
        stripRect = CGRect(m, screenRect.maxY + S(12), leftW, rowH)
        barRect = CGRect(m + leftW + gap, top, W - m - (m + leftW + gap), H - m - top)
        photoRect = screenRect.insetBy(dx: S(10), dy: S(10))
        panelRect = OscLay(barRect).module.insetBy(dx: S(16), dy: S(12))
    }

    /// A narrow right side (a big screen): run keys in two rows, menu keys in three columns, fewer knobs a row.
    func OscNarrow(_ r: CGRect) -> Bool { r.width < S(400) }

    func OscLay(_ r: CGRect) -> OscLayout {
        let narrow = OscNarrow(r), gap = S(7)
        let runH = narrow ? S(30) * 2 + gap : S(36)
        let menuRows: CGFloat = narrow ? 4 : 3, cellH = S(27)
        let run = CGRect(r.minX, r.minY, r.width, runH)
        let menu = CGRect(r.minX, run.maxY + S(12), r.width, cellH * menuRows + gap * (menuRows - 1))
        let bottom = CGRect(r.minX, r.maxY - S(30), r.width, S(30))
        let rest: CGFloat = bottom.minY - S(12) - (menu.maxY + S(14))
        // the knobs get the room they need (one block, up to about 104 points each); the module screen gets the rest,
        // so CURVE, GRADING, MASK, SETTINGS... have a big screen when there are few knobs
        let n = OscKnobCount()
        var blockH: CGFloat = 0
        if OscPage { blockH = 0 }                                  // GRADING, CURVE: their own page takes all the room
        else if n > 0 {
            let maxCols = max(2, Int(r.width / S(100))), cols = min(n, maxCols), rows = (n + cols - 1) / cols
            let d: CGFloat = min(r.width / CGFloat(cols) * 0.86, S(104))
            blockH = CGFloat(rows) * (d + S(23)) + S(10) * CGFloat(rows - 1) + S(16)
            blockH = min(blockH, rest * 0.62)
        }
        let modH: CGFloat = OscPage ? rest : max(S(150), rest - blockH)
        let module = CGRect(r.minX, menu.maxY + S(14), r.width, modH.rounded())
        let knobs = CGRect(r.minX, module.maxY + S(8), r.width, max(0, bottom.minY - S(8) - module.maxY - S(8)))
        return OscLayout(run: run, menu: menu, module: module, knobs: knobs, bottom: bottom)
    }

    /// How many knobs the open menu has (from its last drawing; a change draws again at once).
    var OscKnobKey: String { "\(group)|\(Mode)|\(maskSel)|\(recipe.Masks.count)|\(maskPick)" }
    var OscGrading: Bool { screen == "edit" && page == "tools" && group == "GRADING" }
    func OscKnobCount() -> Int {
        if screen != "edit" || page != "tools" { return 0 }
        return oscKnobFor == OscKnobKey ? oscKnobN : 6
    }

    func OscRunRects(_ lay: OscLayout) -> [CGRect] {
        let gap = S(8), r = lay.run
        if OscNarrow(barRect) {
            let w = (r.width - gap) / 2, h = (r.height - S(7)) / 2
            var o: [CGRect] = []
            for i in 0..<4 { let x: CGFloat = r.minX + CGFloat(i % 2) * (w + gap), y: CGFloat = r.minY + CGFloat(i / 2) * (h + S(7)); o.append(CGRect(x, y, w, h)) }
            return o
        }
        let w = (r.width - gap * 3) / 4
        var o: [CGRect] = []
        for i in 0..<4 { let x: CGFloat = r.minX + CGFloat(i) * (w + gap); o.append(CGRect(x, r.minY, w, r.height)) }
        return o
    }

    func OscMenuRects(_ lay: OscLayout) -> [CGRect] {
        let gap = S(8), r = lay.menu, cols = OscNarrow(barRect) ? 3 : 4, rows = (Engine.Groups.count + cols - 1) / cols
        let w = (r.width - gap * CGFloat(cols - 1)) / CGFloat(cols), h = (r.height - S(7) * CGFloat(rows - 1)) / CGFloat(rows)
        var o: [CGRect] = []
        for i in Engine.Groups.indices {
            let x: CGFloat = r.minX + CGFloat(i % cols) * (w + gap), y: CGFloat = r.minY + CGFloat(i / cols) * (h + S(7))
            o.append(CGRect(x, y, w, h))
        }
        return o
    }

    func OscBottomRects(_ lay: OscLayout) -> [CGRect] {
        let gap = S(8), b = lay.bottom, w = (b.width - gap * 3) / 4
        var o: [CGRect] = []
        for i in 0..<4 { let x: CGFloat = b.minX + CGFloat(i) * (w + gap); o.append(CGRect(x, b.minY, w, b.height)) }
        return o
    }

    /// Under the screen: the GALLERY key, the picker, the four LOOK knobs (centres and size).
    func OscRowParts(_ r: CGRect) -> (gk: CGRect, pk: CGRect, looks: [CGPoint], d: CGFloat, cw: CGFloat) {
        let gk = CGRect(r.minX, r.minY + S(6), S(82), r.height - S(12))
        let cw = S(90), la = CGRect(r.maxX - cw * 4, r.minY, cw * 4, r.height)
        let d = min(S(80), r.height - S(16)), top = r.minY + (r.height - d - S(17)) / 2 - S(2)
        var looks: [CGPoint] = []
        for i in 0..<4 { let x: CGFloat = la.minX + cw * (CGFloat(i) + 0.5); looks.append(CGPoint(x, top + d / 2)) }
        let pk = CGRect(gk.maxX + S(14), r.minY + S(6), la.minX - S(10) - (gk.maxX + S(14)), r.height - S(12))
        return (gk, pk, looks, d, cw)
    }

    /// Where the folder list opens: on the strip (CLASSIC) or over the screen (OSCILLO).
    var MenuAnchor: CGRect { oscillo ? CGRect(screenRect.minX + S(16), screenRect.minY + S(8), S(300), screenRect.height - S(16)) : stripRect }

    // MARK: the body: carbon (or the chosen skin) raised round every screen and key, as the STEEL watermark (CoatCore.c)

    func OscHoles() -> [(CGRect, CGFloat)] {
        var o: [(CGRect, CGFloat)] = [(screenRect, S(24))]
        let row = OscRowParts(stripRect)
        o.append((row.gk, S(16)))
        if row.pk.width > S(60) { o.append((row.pk, S(14))) }
        for c in row.looks { let kr = row.d / 2 * 0.74; o.append((CGRect(c.x - kr, c.y - kr, kr * 2, kr * 2), kr)) }
        let lay = OscLay(barRect)
        for r in OscRunRects(lay) + OscMenuRects(lay) + OscBottomRects(lay) { o.append((r, r.height / 2)) }
        // GRADING's wheels and CURVE's keys and graph are set into the body too
        let pr = OscPageRect(lay)
        if OscGrading {
            let w = GradeWheels(pr)
            for c in w.c { o.append((CGRect(c.x - w.d / 2, c.y - w.d / 2, w.d, w.d), w.d / 2)) }
        } else if OscCurve {
            for r in CurveKeys(pr) { o.append((r, r.height / 2)) }
            o.append((CurveGraph(pr), S(18)))
        }
        return o
    }

    /// The body picture: drawn once for a window size (in the background), then handed to the body layer.
    func OscBodyImage() -> CGImage? {
        let W = bounds.width, H = bounds.height
        if W < 50 || H < 50 { return oscBody }
        let key = "\(Int(W))x\(Int(H))|\(px)|\(bodyIdx)|\(screenPct)|\(U)|\(OscGrading ? "G" : OscCurve ? "C" : "-")"
        if key == oscBodyKey || key == oscBodyBusy { return oscBody }
        if let c = oscBodyCache[key] { oscBody = c; oscBodyKey = key; return c }     // GRADING ↔ CURVE ↔ the rest, at once
        oscBodyBusy = key
        let scale = px, file = MainView.BodyFiles[bodyIdx], top = TitleH
        let gloss = file == "carbon"
        let tile: CGImage? = file == "carbon" ? Res.image("Skins/wm_cgloss.jpg") : file == "cmatte" ? Res.image("Skins/wm_cmatte.jpg") : bodyTile
        let T = file == "carbon" || file == "cmatte" ? S(200) : S(256), fill = BodyC, u = S(2.6)     // a tight roll: each screen keeps its own edge
        let holes = OscHoles()
        DispatchQueue.global(qos: .userInitiated).async {
            // worked at twice the screen's pixels, then brought down: the rolls and their edges come out smooth
            let ss: CGFloat = scale * 2
            guard let bm = GBitmap(Int(W * ss), Int(H * ss), scale: ss) else { return }
            let g = bm.graphics
            g.fillRect(fill, CGRect(0, 0, W, H))
            if let tile { g.tile(tile, CGRect(0, 0, W, H), size: T) }
            if let base = bm.ctx.data {
                var hs: [Float] = []
                for (hr, hrad) in holes {
                    let rr: CGFloat = min(hrad, hr.width / 2, hr.height / 2)
                    hs.append(Float(hr.minX * ss)); hs.append(Float(hr.minY * ss))
                    hs.append(Float(hr.width * ss)); hs.append(Float(hr.height * ss)); hs.append(Float(rr * ss))
                }
                let pxl = base.assumingMemoryBound(to: UInt8.self), st = Int32(bm.ctx.bytesPerRow), w = Int32(bm.width), h = Int32(bm.height), n = Int32(holes.count)
                let bands = 8
                let oy = Float(top * ss), ow = Float(W * ss), oh = Float((H - top) * ss), uu = Float(u * ss), gl: Int32 = gloss ? 1 : 0
                DispatchQueue.concurrentPerform(iterations: bands) { i in
                    let b32 = Int32(bands), y0: Int32 = h * Int32(i) / b32, y1: Int32 = h * Int32(i + 1) / b32
                    bc_coat(pxl, st, w, h, y0, y1, 0, oy, ow, oh, 0, hs, n, uu, gl)
                }
            }
            bm.touched()
            guard let big = bm.image, let out = GBitmap(Int(W * scale), Int(H * scale), scale: scale) else { return }
            out.graphics.drawImage(big, CGRect(0, 0, W, H), quality: .high)
            out.touched()
            let img = out.image
            DispatchQueue.main.async {
                if self.oscBodyCache.count > 8 { self.oscBodyCache.removeAll() }
                if let img { self.oscBodyCache[key] = img }
                guard self.oscBodyBusy == key else { return }
                self.oscBody = img; self.oscBodyKey = key; self.oscBodyBusy = ""
                self.needsDisplay = true
            }
        }
        return oscBody
    }

    // MARK: parts

    /// A light body needs dark print.
    var PrintInk: GColor { BodyC.R + BodyC.G + BodyC.B > 420 ? GColor(46, 46, 46) : GColor(160, 160, 160) }

    /// Dot-matrix text at any pitch: every dot a round LED with a gap around it, as on the phone's screens
    /// (the dots snap to the screen's pixels so they stay sharp).
    func DotsAt(_ g: Graphics, _ t: String, _ r: CGRect, _ k0: CGFloat, _ c: GColor) {
        let k: CGFloat = max(0.75, (k0 * px).rounded() / px)
        let (pts, w0) = Dots.points(t)
        let w: CGFloat = CGFloat(max(0, w0 - 1)) * k, h: CGFloat = 7 * k
        let ax: CGFloat = r.minX + (r.width - w) / 2, ay: CGFloat = r.minY + (r.height - h) / 2
        let x0: CGFloat = (ax * px).rounded() / px, y0: CGFloat = (ay * px).rounded() / px
        let dd: CGFloat = max(1 / px, k * 0.8), off: CGFloat = (k - dd) / 2
        let path = CGMutablePath()
        for (x, y) in pts {
            let ex: CGFloat = x0 + CGFloat(x) * k + off, ey: CGFloat = y0 + CGFloat(y) * k + off
            path.addEllipse(in: CGRect(ex, ey, dd, dd))
        }
        g.fillPath(c, path)
    }

    /// The biggest pitch that fits the box: no wider than it, and about `tall` of its height.
    func FitPitch(_ t: String, _ r: CGRect, tall: CGFloat = 0.36, most: CGFloat = 3) -> CGFloat {
        let byH = r.height * tall / Dots.height(1), byW = r.width / max(1, Dots.width(t, 1))
        return max(0.75, min(most, byH, byW))
    }

    /// The pitch a key's words get (one row of keys shares the smallest, so they read as one set).
    func KeyPitch(_ t: String, _ sz: CGSize) -> CGFloat {
        let box = CGRect(0, 0, sz.width - 2 * min(S(12), sz.height * 0.35), sz.height)
        return FitPitch(t, box, tall: 0.42)
    }

    /// Every screen and key: a drop shadow, the white lip under it, then pure black (no grid, no gradient).
    func Bezel(_ g: Graphics, _ r: CGRect, _ rad: CGFloat) {
        let ctx = g.ctx
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -S(3) * px), blur: S(7) * px, color: GColor(a: 170, 0, 0, 0).cg)
        g.fillPath(GColor(0, 0, 0), RoundPath(r, rad))
        ctx.restoreGState()
        g.fillPath(GColor(a: 165, 255, 255, 255), RoundPath(r.offsetBy(dx: 0, dy: S(1.3)), rad))
        g.fillPath(GColor(0, 0, 0), RoundPath(r, rad))
    }

    /// A dot-matrix key. Pills unless `rad` says otherwise. Lit: filled with its colour, dark letters.
    @discardableResult
    func OscKey(_ g: Graphics, _ r: CGRect, _ t: String, on: Bool = false, fill: GColor? = nil, ink: GColor? = nil, rad: CGFloat? = nil,
                dim: Bool = false, pitch: CGFloat? = nil, _ a: (() -> Void)?, right: (() -> Void)? = nil) -> CGRect {
        let rr = rad ?? r.height / 2
        Bezel(g, r, rr)
        let c = dim ? GColor(70, 70, 70) : (ink ?? GColor(232, 232, 232))
        let box = r.insetBy(dx: min(S(12), r.height * 0.35), dy: 0), k = pitch ?? FitPitch(t, box)
        // lit: the whole key a field of lit dots, the letters left dark (a negative of the dot text)
        if on { LitFace(g, r, rr, t, box, k, fill ?? GColor(242, 242, 242)) } else { DotsAt(g, t, box, k, c) }
        hits.append(Hit(r, click: dim ? nil : a, right: dim ? nil : right))
        return r
    }

    // MARK: the knob

    /// The knob's metal, worked out pixel by pixel once for a size: a knurled skirt whose teeth catch a light from above,
    /// a groove, a rounded edge, and a black cap brushed in circles (its highlight a soft cross, as brushed metal does).
    func KnobBody(_ n: Int) -> CGImage? {
        if let c = knobBodies[n] { return c }
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        let c = Float(n) / 2, teeth: Float = 72
        func nrm(_ v: (Float, Float, Float)) -> (Float, Float, Float) { let l = (v.0 * v.0 + v.1 * v.1 + v.2 * v.2).squareRoot(); return (v.0 / l, v.1 / l, v.2 / l) }
        let L = nrm((0, -0.55, 0.84)), Hh = nrm((L.0, L.1, L.2 + Float(1)))
        var seed: UInt32 = 12345
        for y in 0..<n {
            for x in 0..<n {
                let fx: Float = Float(x) + 0.5 - c, fy: Float = Float(y) + 0.5 - c
                let dx: Float = fx / c, dy: Float = fy / c
                let r: Float = (dx * dx + dy * dy).squareRoot() + 1e-6
                let edge: Float = (1 - r) * c + 0.5
                let a: Float = min(max(edge, 0), 1)
                if a <= 0 { continue }
                let th: Float = atan2f(dy, dx)
                let ux: Float = dx / r, uy: Float = dy / r
                let tx: Float = -uy, ty: Float = ux
                var nx: Float = 0, ny: Float = 0, base: Float = 0.055, sk: Float = 0.5, shin: Float = 40
                let skirt = r > 0.80, cap = r <= 0.73
                if skirt {
                    let t: Float = min(max((r - 0.8) / 0.2, 0), 1)
                    let tilt: Float = 0.35 + 0.9 * powf(t, 1.5)
                    let rid: Float = sinf(th * teeth)
                    let sg: Float = rid < 0 ? -1 : 1
                    let at: Float = 0.55 * sg * powf(abs(rid), 0.6)
                    nx = ux * tilt + tx * at
                    ny = uy * tilt + ty * at
                    base = rid > 0 ? 0.055 : 0.035
                    sk = 0.6; shin = 25
                } else if !cap {
                    let tb: Float = (r - 0.73) / 0.07 * 1.2
                    nx = ux * tb; ny = uy * tb; sk = 0.9; shin = 60
                }
                if r > 0.795 && r < 0.815 { base = 0; sk = 0.05 }
                let nn = nrm((nx, ny, 1))
                let dl: Float = nn.0 * L.0 + nn.1 * L.1 + nn.2 * L.2
                let dh: Float = nn.0 * Hh.0 + nn.1 * Hh.1 + nn.2 * Hh.2
                let diff: Float = max(0, dl)
                let spec: Float = powf(max(0, dh), shin)
                var col: Float
                if cap {
                    let tH: Float = tx * Hh.0 + ty * Hh.1
                    let sinTH: Float = max(0, 1 - tH * tH).squareRoot()
                    seed = seed &* 1664525 &+ 1013904223
                    let rnd: Float = Float(seed >> 8) / 16777216
                    let wave: Float = sinf(r * Float(n) * 1.7) * 0.5 + 0.5
                    let noise: Float = wave * 0.025 + rnd * 0.015
                    let tilt: Float = 0.6 + 0.4 * min(max(0.3 - dy, 0), 1)
                    let streak: Float = 0.16 * powf(sinTH, 90) * tilt
                    col = 0.018 + 0.02 * diff + streak + noise * 0.5
                } else {
                    let shade: Float = min(max(0.5 - 0.5 * dy, 0), 1)
                    let lit: Float = base * (0.4 + 1.2 * diff)
                    let gl: Float = sk * spec * 0.5 * (0.3 + 0.9 * shade)
                    col = lit + gl
                    if skirt {
                        let top: Float = 0.10 * powf(max(0, -nn.1), 4)
                        col += top - 0.03 * max(0, dy)
                    }
                }
                let g: Float = powf(min(max(col, 0), 1), 1 / 2.2) * 255 * a
                let v = UInt8(min(max(g, 0), 255))
                let i = (y * n + x) * 4
                buf[i] = v; buf[i + 1] = v; buf[i + 2] = v; buf[i + 3] = UInt8(a * 255)
            }
        }
        guard let prov = CGDataProvider(data: Data(buf) as CFData),
              let img = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        if knobBodies.count > 40 { knobBodies.removeAll() }
        knobBodies[n] = img
        return img
    }

    /// A knob: an LED ring of dots round it (lit from the knob's zero to its value), a soft shadow on the body,
    /// the metal (KnobBody) with a glowing mark on its knurled skirt, and a big round black screen set into the cap.
    func DrawKnob(_ g: Graphics, _ c: CGPoint, _ d: CGFloat, _ label: String, _ val: String, _ frac: CGFloat, _ moved: Bool, _ acc: GColor, zero: CGFloat = 0, hueRing: Bool = false) {
        let R = d / 2, kr = R * 0.74, f = min(max(frac, 0), 1), z = min(max(zero, 0), 1), ctx = g.ctx
        func At(_ deg: CGFloat, _ r: CGFloat) -> CGPoint {
            let a: CGFloat = deg * .pi / 180
            let x: CGFloat = c.x + sin(a) * r, y: CGFloat = c.y - cos(a) * r
            return CGPoint(x, y)
        }
        // the LED ring
        let n = 31, lo = min(f, z), hi = max(f, z)
        let off = CGMutablePath(), on = CGMutablePath(), glow = CGMutablePath()
        for i in 0..<n {
            let t: CGFloat = CGFloat(i) / CGFloat(n - 1)
            let p = At(-135 + 270 * t, R * 0.86)
            let lit = moved && t >= lo - 0.001 && t <= hi + 0.001
            if lit {
                let g1: CGFloat = R * 0.05, d1: CGFloat = R * 0.028
                glow.addEllipse(in: CGRect(p.x - g1, p.y - g1, g1 * 2, g1 * 2))
                on.addEllipse(in: CGRect(p.x - d1, p.y - d1, d1 * 2, d1 * 2))
            } else {
                let d0: CGFloat = R * 0.026
                off.addEllipse(in: CGRect(p.x - d0, p.y - d0, d0 * 2, d0 * 2))
            }
        }
        if hueRing {
            // a colour wheel round the knob: every LED its own hue, the one under the pointer lit
            let at = Int((f * CGFloat(n - 1)).rounded())
            for i in 0..<n {
                let t: CGFloat = CGFloat(i) / CGFloat(n - 1)
                let p = At(-135 + 270 * t, R * 0.86), col = Wheel.Tone(Double(t), 1)
                if i == at {
                    let g1: CGFloat = R * 0.07
                    g.fillEllipse(GColor(a: 110, col), CGRect(p.x - g1, p.y - g1, g1 * 2, g1 * 2))
                    g.fillEllipse(GColor(245, 245, 245), CGRect(p.x - R * 0.04, p.y - R * 0.04, R * 0.08, R * 0.08))
                } else {
                    g.fillEllipse(GColor(a: moved ? 200 : 120, col), CGRect(p.x - R * 0.03, p.y - R * 0.03, R * 0.06, R * 0.06))
                }
            }
        } else {
            g.fillPath(GColor(a: 150, PrintInk), off)
            g.fillPath(GColor(a: 85, acc), glow); g.fillPath(acc, on)
        }
        // shadows: a wide soft one and a tight dark one, then the metal
        let body = CGRect(c.x - kr, c.y - kr, kr * 2, kr * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -R * 0.10 * px), blur: R * 0.22 * px, color: GColor(a: 230, 0, 0, 0).cg)
        g.fillEllipse(GColor(0, 0, 0), body.insetBy(dx: S(1), dy: S(1)))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -R * 0.03 * px), blur: R * 0.05 * px, color: GColor(0, 0, 0).cg)
        g.fillEllipse(GColor(0, 0, 0), body.insetBy(dx: S(1), dy: S(1)))
        ctx.restoreGState()
        g.drawImage(KnobBody(max(8, Int((kr * 2 * px).rounded()))), body)
        // the mark on the skirt, glowing
        let deg: CGFloat = -135 + 270 * f
        let m0 = At(deg, kr * 0.84), m1 = At(deg, kr * 0.97)
        let mc = moved ? acc : GColor(235, 235, 235)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: kr * 0.12 * px, color: GColor(a: 200, mc).cg)
        ctx.setLineCap(.round)
        g.drawLine(mc, max(1.5, kr * 0.06), m0.x, m0.y, m1.x, m1.y)
        ctx.restoreGState()
        // the round screen: a dark bevel, pure black
        let lr = kr * 0.62, lcd = CGRect(c.x - lr, c.y - lr, lr * 2, lr * 2)
        g.fillEllipse(GColor(120, 120, 120), lcd.insetBy(dx: -S(2.2), dy: -S(2.2)).offsetBy(dx: 0, dy: S(0.6)))
        g.fillEllipse(GColor(0, 0, 0), lcd.insetBy(dx: -S(2.2), dy: -S(2.2)).offsetBy(dx: 0, dy: -S(0.4)))
        g.fillEllipse(GColor(0, 0, 0), lcd)
        let w: CGFloat = lr * 1.45, x0: CGFloat = c.x - w / 2
        let lw: CGFloat = max(1, Dots.width(label, 1)), vw: CGFloat = max(1, Dots.width(val, 1))
        let lk: CGFloat = min(lr * 0.055, w / lw), vk: CGFloat = min(lr * 0.11, w / vw)
        let vc: GColor = moved ? acc : GColor(235, 235, 235)
        // the value alone, big (the name is on the plate under the knob)
        _ = lk; _ = x0
        DotsAt(g, val, lcd, vk, vc)
    }

    func NamePill(_ g: Graphics, _ cx: CGFloat, _ y: CGFloat, _ t: String, _ c: GColor, _ maxW: CGFloat) {
        let h = S(15), k = min(1.25, max(0.75, (maxW - S(14)) / max(1, Dots.width(t, 1))))
        let w = Dots.width(t, 1) * k + S(14)
        let r = CGRect(cx - w / 2, y, w, h)
        g.fillPath(GColor(a: 120, 255, 255, 255), RoundPath(r.offsetBy(dx: 0, dy: S(1)), h / 2))
        g.fillPath(GColor(0, 0, 0), RoundPath(r, h / 2))
        DotsAt(g, t, r, k, c)
    }

    // MARK: the right column

    func DrawOscRight(_ g: Graphics, _ r: CGRect) {
        let lay = OscLay(r), lib = screen == "library"
        typealias Run = (String, Bool, GColor?, GColor?, () -> Void)
        let runs: [Run] = lib ? [
            ("IMPORT", true, Lit, nil, PickFiles),
            ("FOLDER", folderMenu, nil, nil, { self.folderMenu.toggle(); self.menuScroll = 0; Sound.Play(self.folderMenu ? "unfold" : "fold"); self.Invalidate() }),
            ("MAC PHOTOS", false, nil, nil, PickPhotos),
            ("BACKUP", false, nil, Green, { self.ShowScreen("backup") })]
          : [
            ("BEFORE", comparing, nil, nil, { self.split = false; self.comparing.toggle(); Sound.Play(self.comparing ? "before" : "after"); self.Dirty(.Photo, .Screen, .Bar) }),
            ("AUTO", true, Lit, nil, Auto),
            ("SAVE", page == "save", Green, Green, { if self.source == nil { return }; self.page = self.page == "save" ? "tools" : "save"; self.Glitch("ask"); self.Invalidate() }),
            ("CLEAR", false, nil, Red, { if self.source == nil { return }; self.Step("bin") { self.recipe = Recipe() } })]
        let rr = OscRunRects(lay)
        let rp = runs.map { KeyPitch($0.0, rr[0].size) }.min() ?? 1
        for (i, k) in runs.enumerated() { OscKey(g, rr[i], k.0, on: k.1, fill: k.2, ink: k.3, pitch: rp, k.4) }
        // menu keys
        let mr = OscMenuRects(lay), all = Engine.Groups
        let names = all.map { $0 == "WATERMARK" ? "MARK" : $0 }
        let mp = names.map { KeyPitch($0, mr[0].size) }.min() ?? 1
        for (i, gName) in all.enumerated() {
            let kr = mr[i], on = screen == "edit" && page == "tools" && gName == group
            OscKey(g, kr, names[i], on: on, pitch: mp, { self.OpenGroup(gName) })
            if !on && Touched(gName) { g.fillEllipse(Lit, CGRect(kr.maxX - S(10), kr.midY - S(2.5), S(5), S(5))) }
        }
        // the module screen (GRADING and CURVE draw their own page there)
        knobPs = []
        if !OscPage { Bezel(g, lay.module, S(16)) }
        if OscGrading { DrawGradePage(g, OscPageRect(lay)) }
        else if OscCurve { DrawCurvePage(g, OscPageRect(lay)) }
        else if screen == "edit" {
            DrawPanel(g, panelRect)
            let k = OscKnobKey, n = page == "tools" ? knobPs.count : 0
            if page == "tools" && (k != oscKnobFor || n != oscKnobN) {
                oscKnobFor = k; oscKnobN = n
                DispatchQueue.main.async { self.Invalidate() }      // lay the screen and the knobs out for this count
            }
        }
        else { DotsAt(g, lib ? "GALLERY • PICK A PHOTO" : "BACKUP", lay.module, 1.25, GColor(150, 150, 150)) }
        if !OscPage { DrawKnobs(g, lay.knobs) }
        // undo, redo, reset, screen size
        let br = OscBottomRects(lay)
        let labels = ["UNDO", "REDO", "RESET", OscNarrow(r) ? "\(screenPct)%" : "SCREEN \(screenPct)%"]
        let bp = labels.map { KeyPitch($0, br[0].size) }.min() ?? 1
        OscKey(g, br[0], labels[0], dim: undo.isEmpty, pitch: bp, Undo)
        OscKey(g, br[1], labels[1], dim: redo.isEmpty, pitch: bp, Redo)
        OscKey(g, br[2], labels[2], pitch: bp, ResetGroup)
        OscKey(g, br[3], labels[3], ink: Lit, pitch: bp, NextScreenSize)
    }

    func DrawKnobs(_ g: Graphics, _ area: CGRect) {
        let ks = knobPs, n = ks.count
        if n == 0 { return }
        // the number of columns that gives the biggest knobs; the rows sit together as one block in the middle
        let labH = S(19), rowGap = S(10)
        var cols = 1, d: CGFloat = 0
        for c in 1...min(n, 6) {
            let rows = (n + c - 1) / c
            let cw: CGFloat = area.width / CGFloat(c)
            let ch: CGFloat = (area.height - rowGap * CGFloat(rows - 1)) / CGFloat(rows)
            let dc: CGFloat = min(cw * 0.86, ch - labH - S(4), S(120))
            if dc > d + 0.5 { d = dc; cols = c }
        }
        d = max(S(30), d)
        let rows = (n + cols - 1) / cols
        let cw: CGFloat = area.width / CGFloat(cols), rowH: CGFloat = d + labH + S(4)
        let blockH: CGFloat = rowH * CGFloat(rows) + rowGap * CGFloat(rows - 1)
        let y0: CGFloat = area.minY + max(0, (area.height - blockH) / 2)
        for (i, (p, def)) in ks.enumerated() {
            let row = i / cols, col = i % cols
            // a short last row is centred
            let inRow = row == rows - 1 ? n - row * cols : cols
            let x0: CGFloat = area.minX + (area.width - cw * CGFloat(inRow)) / 2
            let cx: CGFloat = x0 + cw * (CGFloat(col) + 0.5)
            let top: CGFloat = y0 + CGFloat(row) * (rowH + rowGap)
            let c = CGPoint(cx, top + d / 2)
            let v = recipe[p.Key]
            let acc = p.Hue >= 0 ? MainView.Chips[p.Hue] : Lit
            let span = CGFloat(max(1, p.Hi - p.Lo))
            DrawKnob(g, c, d, p.Name, MainView.ValueText(p, v), CGFloat(v - p.Lo) / span, v != def, acc, zero: CGFloat(def - p.Lo) / span)
            NamePill(g, c.x, top + d + S(3), p.Name, v != def ? acc : GColor(200, 200, 200), cw - S(4))
            let h = Hit(CGRect(c.x - d / 2, c.y - d / 2, d, d), key: p.Key, kind: .Knob)
            h.P = p; h.Zone = def; h.Len = S(220)
            hits.append(h)
        }
    }

    // MARK: under the screen: GALLERY, the photo (or film) picker, the four LOOK knobs

    func DrawOscRow(_ g: Graphics, _ r: CGRect) {
        let lib = screen == "library", parts = OscRowParts(r), gk = parts.gk
        Bezel(g, gk, S(16))
        let dc = lib ? Lit : GColor(215, 215, 215), dd = S(5), dg = S(4)
        let n = lib ? 4 : 3, iw = CGFloat(n) * dd + CGFloat(n - 1) * dg, ix = gk.midX - iw / 2, iy = gk.minY + S(16)
        for j in 0..<n { for i in 0..<n where lib || (i + j) % 2 == 0 {
            let cr = CGRect(ix + CGFloat(i) * (dd + dg), iy + CGFloat(j) * (dd + dg), dd, dd)
            g.fillEllipse(GColor(a: 80, dc), cr.insetBy(dx: -S(1.5), dy: -S(1.5))); g.fillEllipse(dc, cr)
        } }
        DotsAt(g, lib ? "← EDIT" : "GALLERY", CGRect(gk.minX, gk.maxY - S(31), gk.width, S(13)), min(1.5, (gk.width - S(16)) / Dots.width("GALLERY", 1)), lib ? Lit : GColor(225, 225, 225))
        DotsAt(g, "\(files.count)", CGRect(gk.minX, gk.maxY - S(17), gk.width, S(10)), 1, GColor(110, 110, 110))
        hits.append(Hit(gk, click: { self.folderMenu = false; self.ShowScreen("library") }))

        // the four LOOK knobs (GRADING and CURVE: their own four), and the screen beside them
        if OscPage {
            DrawPageKnobs(g, parts)
            let pk = parts.pk
            guard pk.width > S(60) else { return }
            Bezel(g, pk, S(14))
            let pin = pk.insetBy(dx: S(3), dy: S(3))
            if OscGrading { DrawGradeValues(g, pin) } else { DrawCurveValues(g, pin) }
            return
        }
        let d = parts.d, film = recipe.Look, nl = looks.count
        typealias LookKnob = (String, String, Int, Int, GColor, (Int) -> Void)
        let ks: [LookKnob] = [
            ("FILM", film >= 0 && film < nl ? looks[film].Name : "OFF", film + 1, nl + 1, GColor(255, 209, 59), { i in self.Step("page") { self.recipe.Look = i - 1 } }),
            ("GLASS", Engine.MistNames[min(recipe.Mist, Engine.MistNames.count - 1)], recipe.Mist, Engine.MistNames.count, GColor(61, 232, 224), { i in self.Step("glass\(i % 4)") { self.recipe.Mist = i } }),
            ("STYLE", Engine.FxNames[min(recipe.Fx, Engine.FxNames.count - 1)], recipe.Fx, Engine.FxNames.count, GColor(255, 94, 196), { i in self.Step("bit\(i % 5)") { self.recipe.Fx = i } }),
            ("STAMP", Engine.MarkNames[min(recipe.Mark, Engine.MarkNames.count - 1)], recipe.Mark, Engine.MarkNames.count, GColor(74, 168, 255), { i in self.Step("stamp\(i % 5)") { self.recipe.Mark = i } })]
        for (i, k) in ks.enumerated() {
            let c = parts.looks[i]
            let frac = k.3 > 1 ? CGFloat(k.2) / CGFloat(k.3 - 1) : 0
            DrawKnob(g, c, d, k.0, k.1, frac, k.2 > 0, k.4)
            NamePill(g, c.x, c.y + d / 2 + S(2), "\(i + 1) \(k.0)", k.2 > 0 ? k.4 : GColor(200, 200, 200), parts.cw - S(4))
            let count = k.3, cur = k.2, set = k.5
            hits.append(Hit(CGRect(c.x - d / 2, c.y - d / 2, d, d), click: { if self.source == nil { return }; set((cur + 1) % count) },
                            right: { if self.source == nil { return }; set((cur + count - 1) % count) }))
        }

        // the picker: photos, or the films while TONE FX is open
        let pk = parts.pk
        guard pk.width > S(60) else { return }
        Bezel(g, pk, S(14))
        let pin = pk.insetBy(dx: S(3), dy: S(3))
        let list = CGRect(pin.minX + S(8), pin.minY + S(20), pin.width - S(16), pin.height - S(27))
        if screen == "edit" && page == "tools" && group == "TONE FX" { DrawFilmStrip(g, pin, list); return }
        Dots.draw(g, "PHOTOS \(sel + 1) / \(files.count)", pin.minX + S(10), pin.minY + S(7), 1, GColor(160, 160, 160))
        let th = list.height, tw = (th * 1.25).rounded(), tgap = S(7)
        let mx = max(0, CGFloat(files.count) * (tw + tgap) - tgap - list.width)
        stripTarget = min(max(stripTarget, 0), mx); stripScroll = min(max(stripScroll, 0), mx)
        hits.append(Hit(list, key: "hstrip"))
        g.save(); g.clip(RoundPath(list.inflated(S(3), S(3)), S(8)))
        if !files.isEmpty {
            let first = max(0, Int(stripScroll / (tw + tgap)) - 1), last = min(files.count - 1, Int((stripScroll + list.width) / (tw + tgap)) + 1)
            if sel >= 0 { Halo(g, "hstrip", sel, CGRect((list.minX + CGFloat(sel) * (tw + tgap) - stripScroll).rounded(), list.minY, tw, th), S(10), .Strip) }
            if first <= last {
                for i in first...last {
                    let cr = CGRect((list.minX + CGFloat(i) * (tw + tgap) - stripScroll).rounded(), list.minY, tw, th)
                    if i != sel { g.fillPath(GColor(30, 30, 30), RoundPath(cr.inflated(S(0.8), S(0.8)), S(10))) }
                    if !Cell(g, files[i], cr) { g.fillPath(GColor(12, 12, 12), RoundPath(cr, S(10))) }
                    if saved[files[i]] != nil { g.fillEllipse(Led, cr.maxX - S(11), cr.minY + S(5), S(6), S(6)) }
                    let k2 = i
                    hits.append(Hit(cr.intersection(list), key: "hstrip", click: { self.Open(k2); if self.screen != "edit" { self.screen = "edit"; self.Invalidate() } }))
                }
            }
        } else {
            DotsAt(g, "NO PHOTOS • GALLERY → IMPORT", list, 1, GColor(150, 150, 150))
        }
        g.restore()
    }

    /// TONE FX: the films side by side on the screen under the photo, each one the photo itself in that film.
    func DrawFilmStrip(_ g: Graphics, _ pin: CGRect, _ list0: CGRect) {
        LutThumbs()
        let cur = recipe.Look, n = looks.count + 1
        Dots.draw(g, "FILM  " + (cur >= 0 && cur < looks.count ? looks[cur].Name : "NONE") + "  \(cur + 1) / \(looks.count)", pin.minX + S(10), pin.minY + S(7), 1, Lit)
        let lab = S(11), list = list0, th = list.height - lab, tw = (th * 1.3).rounded(), gap = S(7)
        lutMax = max(0, CGFloat(n) * (tw + gap) - gap - list.width)
        lutScroll = min(max(lutScroll, 0), lutMax)
        hits.append(Hit(list, key: "hlut"))
        g.save(); g.clip(RoundPath(list.inflated(S(3), S(3)), S(8)))
        let first = max(0, Int(lutScroll / (tw + gap)) - 1), last = min(n - 1, Int((lutScroll + list.width) / (tw + gap)) + 1)
        Halo(g, "hlut", cur, CGRect((list.minX + CGFloat(cur + 1) * (tw + gap) - lutScroll).rounded(), list.minY, tw, th), S(8), .Strip)
        if first <= last {
            for k in first...last {
                let i = k - 1, on = cur == i
                let cr = CGRect((list.minX + CGFloat(k) * (tw + gap) - lutScroll).rounded(), list.minY, tw, th), path = RoundPath(cr, S(8))
                if let t = lutThumbs[i] {
                    g.save(); g.clip(path)
                    let kk = max(cr.width / CGFloat(t.width), cr.height / CGFloat(t.height))
                    g.drawImage(t, CGRect(cr.minX + (cr.width - CGFloat(t.width) * kk) / 2, cr.minY + (cr.height - CGFloat(t.height) * kk) / 2, CGFloat(t.width) * kk, CGFloat(t.height) * kk), quality: .medium)
                    g.restore()
                } else { g.fillPath(GColor(24, 24, 24), path) }
                let name = i < 0 ? "NONE" : looks[i].Name
                DotsAt(g, name, CGRect(cr.minX, cr.maxY + S(2), cr.width, lab - S(2)), min(1, cr.width / max(1, Dots.width(name, 1))), on ? Lit : GColor(170, 170, 170))
                let look = i
                hits.append(Hit(CGRect(cr.minX, cr.minY, cr.width, th + lab).intersection(list), key: "hlut", click: { self.Step("film\((look + 1) % 4)") { self.recipe.Look = look } }))
            }
        }
        g.restore()
    }

    /// Keeps the photo being edited in the picker's view.
    func OscShowSel() {
        guard oscillo, sel >= 0 else { return }
        let parts = OscRowParts(stripRect)
        let th = parts.pk.height - S(6) - S(27), tw = (th * 1.25).rounded() + S(7)
        let want = CGFloat(sel) * tw, visible = parts.pk.width - S(22)
        if want < stripTarget || want + tw > stripTarget + visible { stripTarget = max(0, want - visible / 2); Dirty(.Strip) }
    }

    // MARK: input for knobs

    /// A knob is turned by dragging: up or right turns it up, the whole way in about 220 points.
    func KnobDrag(_ down: Hit, _ dx: CGFloat, _ dy: CGFloat) {
        guard let pr = down.P else { return }
        let def = down.Zone, mv = dx - dy
        fineAcc += (mv - fineLast) / max(1, down.Len) * CGFloat(pr.Hi - pr.Lo); fineLast = mv
        if pr.Key.hasPrefix("~") {
            let n = min(max(v0 + Int(fineAcc.rounded()), pr.Lo), pr.Hi)
            if n != OscGet(pr.Key) { OscSet(pr.Key, n) }
            return
        }
        let n = min(max(v0 + Int(fineAcc.rounded()), pr.Lo), pr.Hi), old2 = recipe[pr.Key]
        if n == old2 { return }
        Keep()
        let part = max(1, (pr.Hi - pr.Lo) / 50)
        if n == def || ((n > def) != (old2 > def) && old2 != def) { Sound.Play("zero") }
        else if n == pr.Lo || n == pr.Hi { Sound.Play("end") }
        else if (n - pr.Lo) / part != (old2 - pr.Lo) / part { Sound.Step(Double(n - pr.Lo) / Double(pr.Hi - pr.Lo)) }
        recipe[pr.Key] = n; Changed(true)
    }

    /// The wheel or two fingers over a knob turn it.
    func KnobWheel(_ pr: Param, _ d: CGFloat, _ precise: Bool) {
        knobWheel += precise ? d : d * 8
        let step = max(1, (pr.Hi - pr.Lo) / 100)
        if pr.Key.hasPrefix("~") {
            let few = pr.Hi - pr.Lo < 10, size: CGFloat = few ? 30 : 6
            var n = OscGet(pr.Key)
            while knobWheel >= size { knobWheel -= size; n += step }
            while knobWheel <= -size { knobWheel += size; n -= step }
            n = min(max(n, pr.Lo), pr.Hi)
            if n != OscGet(pr.Key) { OscSet(pr.Key, n) }
            return
        }
        var n = recipe[pr.Key]
        while knobWheel >= 6 { knobWheel -= 6; n += step }
        while knobWheel <= -6 { knobWheel += 6; n -= step }
        n = min(max(n, pr.Lo), pr.Hi)
        if n != recipe[pr.Key] { Step(nil) { recipe[pr.Key] = n }; Sound.Step(Double(n - pr.Lo) / Double(pr.Hi - pr.Lo)) }
    }
}

// MARK: - OSCILLO GRADING and CURVE: their own pages
// GRADING: three round dot-matrix colour screens (SHADOW top right, MID left, HIGH bottom right); a tap or a drag inside
// one picks its colour (angle = hue, out from the middle = amount). The screen under the photo shows the values,
// the four knobs under the photo are LUM, SAT, BLEND and BALANCE.
// CURVE: RGB / RED / GREEN / BLUE keys over one big dot-matrix graph; the screen under the photo shows the points,
// the four knobs are POINT, OUT, CHANNEL and MODE (5 POINTS / FREE).
extension MainView {
    static let GradeZones = ["SHADOW", "MID", "HIGH"]

    var OscCurve: Bool { screen == "edit" && page == "tools" && group == "CURVE" }
    /// A menu that draws its own page on the right instead of the module screen and knobs.
    var OscPage: Bool { OscGrading || OscCurve }
    var GradeZone: Int { Mode >= 0 && Mode < 3 ? Mode : 0 }

    /// Dot text with its left edge at x, centred on cy.
    func DotsL(_ g: Graphics, _ t: String, _ x: CGFloat, _ cy: CGFloat, _ k: CGFloat, _ c: GColor) {
        let w: CGFloat = DotsW(t, k), h: CGFloat = 7 * k
        DotsAt(g, t, CGRect(x, cy - h / 2, w, h), k, c)
    }
    func DotsW(_ t: String, _ k: CGFloat) -> CGFloat { CGFloat(max(0, Dots.points(t).1 - 1)) * k }

    /// The page's room: from under the menu keys to over UNDO / REDO.
    func OscPageRect(_ lay: OscLayout) -> CGRect { lay.module }

    // MARK: GRADING · the wheels

    /// Centres and diameter of the three wheels in a zigzag, as big as the room allows without touching.
    func GradeWheels(_ r: CGRect) -> (c: [CGPoint], d: CGFloat) {
        let gap: CGFloat = S(16), side: CGFloat = S(78)
        var d: CGFloat = min(r.width - side, r.height)
        var dy: CGFloat = 0
        while d > S(60) {
            let dx: CGFloat = r.width - d - S(10)
            let reach: CGFloat = d + gap
            let byGap: CGFloat = reach > dx ? (reach * reach - dx * dx).squareRoot() : 0
            dy = max(byGap, reach / 2)
            if 2 * dy + d + S(10) <= r.height { break }
            d -= 2
        }
        let top: CGFloat = r.minY + (r.height - (2 * dy + d)) / 2 + d / 2
        let xr: CGFloat = r.maxX - d / 2 - S(5), xl: CGFloat = r.minX + d / 2 + S(5)       // room for the lit ring
        return ([CGPoint(xr, top), CGPoint(xl, top + dy), CGPoint(xr, top + 2 * dy)], d)
    }

    /// The colour disc of dots, drawn once for a size.
    func WheelImage(_ d: CGFloat) -> CGImage? {
        let n = max(8, Int((d * px).rounded()))
        if let c = wheelImgs[n] { return c }
        guard let bm = GBitmap(n, n, scale: px) else { return nil }
        let g = bm.graphics, rr: CGFloat = d / 2, pitch: CGFloat = max(S(3.4), d / 44), dot: CGFloat = pitch * 0.72
        var y: CGFloat = -rr + pitch / 2
        while y < rr {
            var x: CGFloat = -rr + pitch / 2
            while x < rr {
                let dist: CGFloat = (x * x + y * y).squareRoot()
                if dist <= rr - dot / 2 {
                    var h: Double = atan2(Double(-y), Double(x)) / (2 * .pi)
                    if h < 0 { h += 1 }
                    let c0 = Wheel.Tone(h, Double(dist / rr))
                    g.fillEllipse(GColor(a: 220, c0), CGRect(rr + x - dot / 2, rr + y - dot / 2, dot, dot))
                }
                x += pitch
            }
            y += pitch
        }
        bm.touched()
        let img = bm.image
        if wheelImgs.count > 12 { wheelImgs.removeAll() }
        wheelImgs[n] = img
        return img
    }

    func DrawGradePage(_ g: Graphics, _ r: CGRect) {
        let (cs, d) = GradeWheels(r), R: CGFloat = d / 2, rr: CGFloat = R - S(5), ctx = g.ctx
        if GradePro { DotsL(g, "PRO WHEELS ON • CLASSIC SKIN", r.minX + S(4), r.minY + S(6), 1, Red) }
        for z in 0..<3 {
            let c = cs[z], box = CGRect(c.x - R, c.y - R, d, d), on = z == GradeZone
            // set into the body: a shadow, the white lip, pure black
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -S(3) * px), blur: S(8) * px, color: GColor(a: 180, 0, 0, 0).cg)
            g.fillEllipse(GColor(0, 0, 0), box)
            ctx.restoreGState()
            g.fillEllipse(GColor(a: 165, 255, 255, 255), box.offsetBy(dx: 0, dy: S(1.3)))
            g.fillEllipse(GColor(0, 0, 0), box)
            g.drawImage(WheelImage(rr * 2), CGRect(c.x - rr, c.y - rr, rr * 2, rr * 2))
            // the pick
            let hue: CGFloat = CGFloat(recipe["\(z)GH"]) * .pi / 180, sat: CGFloat = CGFloat(recipe["\(z)GS"]) / 100
            let mx: CGFloat = c.x + cos(hue) * rr * sat, my: CGFloat = c.y - sin(hue) * rr * sat
            let tone = Wheel.Tone(Double(recipe["\(z)GH"]) / 360, 1)
            g.fillEllipse(GColor(0, 0, 0), CGRect(mx - S(9), my - S(9), S(18), S(18)))
            g.fillEllipse(GColor(245, 245, 245), CGRect(mx - S(7), my - S(7), S(14), S(14)))
            g.fillEllipse(sat > 0 ? tone : GColor(40, 40, 40), CGRect(mx - S(4.5), my - S(4.5), S(9), S(9)))
            if on { DotRing(g, c, R + S(4), Lit, pitch: S(4), dot: S(2.2)) }
            // the name beside the ring, level with its middle: left of the right-hand wheels, right of the middle one
            let nm = MainView.GradeZones[z], k: CGFloat = S(1.5), nw: CGFloat = DotsW(nm, k)
            let nx: CGFloat = z == 1 ? box.maxX + S(14) : box.minX - S(14) - nw
            DotsL(g, nm, nx, c.y, k, on ? Lit : GColor(200, 200, 200))
            let h = Hit(box, key: "oscwheel", kind: .Wheel)
            h.Zone = z; h.Len = rr
            hits.append(h)
            let zz = z
            hits.append(Hit(CGRect(nx - S(6), c.y - S(12), nw + S(12), S(24)), click: { self.mode["GRADING"] = zz; Sound.Play("ball\(zz)"); self.Dirty(.Panel) }))
        }
    }

    /// A tap or a drag inside a wheel: the colour under the pointer (the middle is no colour).
    func OscWheelAt(_ h: Hit, _ p: CGPoint) {
        let z = h.Zone, x: Double = Double(p.x - h.R.midX), y: Double = Double(h.R.midY - p.y)
        let dist: Double = (x * x + y * y).squareRoot() / Double(max(1, h.Len))
        var sat = Int((min(1, dist) * 100).rounded())
        if sat < 4 { sat = 0 }
        let hue = sat == 0 ? 0 : (Int((atan2(y, x) * 180 / .pi).rounded()) + 360) % 360
        let os = recipe["\(z)GS"], oh = recipe["\(z)GH"]
        if sat == os && hue == oh { return }
        if hue / 30 != oh / 30 || sat / 10 != os / 10 { Sound.Play("hue\(min(max(hue * 12 / 360, 0), 11))") }
        Keep(); recipe["\(z)GS"] = sat; recipe["\(z)GH"] = hue; Changed(true)
    }

    // MARK: GRADING · under the photo

    func GradeParams() -> [(Param, Int)] {
        let z = GradeZone, nm = MainView.GradeZones[z]
        return [(Param(nm + " LUM", "\(z)GL"), 0), (Param(nm + " SAT", "\(z)GS", 0, 100), 0), (Param("BLEND", "BLEND", 0, 100), 50), (Param("BALANCE"), 0)]
    }

    func DrawGradeValues(_ g: Graphics, _ pin: CGRect) {
        DotsL(g, "GRADING  •  TAP A WHEEL  •  KNOBS 1-4", pin.minX + S(10), pin.minY + S(10), 1, GColor(160, 160, 160))
        let x0: CGFloat = pin.minX + S(10), avail: CGFloat = pin.width - S(20)
        let bw: CGFloat = min(S(130), avail * 0.22), cw: CGFloat = (avail - bw) / 3
        let top: CGFloat = pin.minY + S(22), hgt: CGFloat = pin.maxY - S(6) - top
        let k: CGFloat = min(S(1.5), hgt / 30), lk: CGFloat = max(0.75, k * 0.72)
        Halo(g, "gvals", GradeZone, CGRect(x0 + cw * CGFloat(GradeZone), top, cw - S(8), hgt), S(8), .Strip)
        for z in 0..<3 {
            let cx: CGFloat = x0 + cw * CGFloat(z), on = z == GradeZone
            let hv = recipe["\(z)GH"], sv = recipe["\(z)GS"], lv = recipe["\(z)GL"]
            let box = CGRect(cx, top, cw - S(8), hgt)
            let tx: CGFloat = cx + S(6), rowH: CGFloat = (hgt - k * 9) / 3
            DotsL(g, MainView.GradeZones[z], tx, top + S(2) + k * 3.5, k, on ? Lit : GColor(230, 230, 230))
            let rows: [(String, String)] = [("HUE", "\(hv)°"), ("SAT", "\(sv)"), ("LUM", (lv > 0 ? "+" : "") + "\(lv)")]
            for (q, rw) in rows.enumerated() {
                let yy: CGFloat = top + k * 9 + rowH * (CGFloat(q) + 0.5)
                DotsL(g, rw.0, tx, yy, lk, GColor(130, 130, 130))
                DotsL(g, rw.1, tx + DotsW("HUE ", lk) + S(4), yy, lk * 1.2, on ? Lit : GColor(225, 225, 225))
            }
            // the colour itself
            let sw: CGFloat = min(box.width * 0.42, S(72)), sh: CGFloat = min(hgt * 0.45, S(30))
            let swr = CGRect(box.maxX - sw - S(6), box.midY - sh / 2 + k * 2, sw, sh)
            let col = sv > 0 ? Wheel.Tone(Double(hv) / 360, max(0.2, Double(sv) / 100)) : GColor(34, 34, 34)
            if box.width > S(120) { g.fillPath(col, RoundPath(swr, S(6))) }
            let zz = z
            hits.append(Hit(box, click: { self.mode["GRADING"] = zz; Sound.Play("ball\(zz)"); self.Dirty(.Panel) }))
        }
        let bx: CGFloat = x0 + cw * 3 + S(4)
        let more: [(String, Int)] = [("BLEND", recipe["BLEND"]), ("BALANCE", recipe["BALANCE"])]
        for (q, m) in more.enumerated() {
            let yy: CGFloat = top + hgt * (CGFloat(q) + 0.5) / 2
            DotsL(g, m.0, bx, yy, lk, GColor(130, 130, 130))
            DotsL(g, (m.0 == "BALANCE" && m.1 > 0 ? "+" : "") + "\(m.1)", bx + DotsW("BALANCE ", lk) + S(2), yy, lk * 1.2, GColor(225, 225, 225))
        }
    }

    // MARK: CURVE · the graph

    var CurveInk: GColor { [Lit, MainView.Chips[0], MainView.Chips[3], MainView.Chips[5]][min(max(Mode, 0), 3)] }

    func CurveKeys(_ r: CGRect) -> [CGRect] {
        let gap = S(8), w = (r.width - gap * 3) / 4
        var o: [CGRect] = []
        for i in 0..<4 { let x: CGFloat = r.minX + CGFloat(i) * (w + gap); o.append(CGRect(x, r.minY, w, S(28))) }
        return o
    }
    func CurveGraph(_ r: CGRect) -> CGRect { CGRect(r.minX, r.minY + S(40), r.width, r.height - S(40)) }
    func CurvePlot(_ gr: CGRect) -> CGRect { CGRect(gr.minX + S(22), gr.minY + S(44), gr.width - S(44), gr.height - S(44) - S(22)) }

    /// The grid and the histogram as dim dots: drawn once for a size and a histogram.
    func CurveBack(_ pl: CGRect) -> CGImage? {
        var sum: Float = 0
        for (i, v) in hist.enumerated() { sum += v * Float(i + 1) }
        let key = "\(Int(pl.width))x\(Int(pl.height))|\(px)|\(U)|\(sum)"
        if key == oscCurveBgKey, let c = oscCurveBg { return c }
        let pitch: CGFloat = S(4), pad: CGFloat = S(3)
        guard let bm = GBitmap(Int(((pl.width + pad * 2) * px).rounded()), Int(((pl.height + pad * 2) * px).rounded()), scale: px) else { return nil }
        let g = bm.graphics
        let cols = Int(pl.width / pitch), rows = Int(pl.height / pitch)
        let gridP = CGMutablePath(), histP = CGMutablePath()
        let gdot: CGFloat = pitch * 0.5, hdot: CGFloat = pitch * 0.62
        for c in 0...max(1, cols) {
            let u: CGFloat = CGFloat(c) / CGFloat(max(1, cols))
            let bb: Double = Double(u) * 63, i = Int(bb), zf = Float(bb - Double(i))
            let v: Float = hist[min(63, i)] * (1 - zf) + hist[min(63, i + 1)] * zf
            let hn = Int(CGFloat(v) * CGFloat(rows) * 0.8)
            let x: CGFloat = pad + pl.width * u
            for rIdx in 0...max(1, rows) {
                let y: CGFloat = pad + pl.height * CGFloat(rIdx) / CGFloat(max(1, rows))
                let onGrid = c % max(1, cols / 4) == 0 || rIdx % max(1, rows / 4) == 0
                if rows - rIdx <= hn { histP.addEllipse(in: CGRect(x - hdot / 2, y - hdot / 2, hdot, hdot)) }
                else if onGrid && (c + rIdx) % 2 == 0 { gridP.addEllipse(in: CGRect(x - gdot / 2, y - gdot / 2, gdot, gdot)) }
            }
        }
        g.fillPath(GColor(46, 46, 46), gridP)
        g.fillPath(GColor(72, 72, 72), histP)
        bm.touched()
        oscCurveBg = bm.image; oscCurveBgKey = key
        return oscCurveBg
    }

    func DrawCurvePage(_ g: Graphics, _ r: CGRect) {
        let md = Mode, names = Engine.Modes("CURVE")
        let inks: [GColor] = [GColor(242, 242, 242), MainView.Chips[0], MainView.Chips[3], MainView.Chips[5]]
        let kr = CurveKeys(r), kp = names.map { KeyPitch($0, kr[0].size) }.min() ?? 1
        for i in 0..<4 {
            let ii = i
            OscKey(g, kr[i], names[i], on: md == i, fill: inks[i], ink: i == 0 ? nil : inks[i], pitch: kp, { self.mode["CURVE"] = ii; self.Glitch("tab\(ii)") })
        }
        let gr = CurveGraph(r), pl = CurvePlot(gr)
        Bezel(g, gr, S(18))
        g.drawImage(CurveBack(pl), pl.insetBy(dx: -S(3), dy: -S(3)))
        // the line in dots, one every few points along its length
        let free = recipe.IsFree(md), fin = recipe.FreeInput(md)
        let five = Engine.Points.map { Float(recipe["\(md)C\($0)"]) }
        func Y(_ u: CGFloat) -> CGFloat {
            let x = Float(min(max(u, 0), 1))
            let v: Float = free ? Core.CurveFree(fin, x) : Core.Curve(five, x)
            return pl.minY + (1 - CGFloat(min(max(v, 0), 1))) * pl.height
        }
        let ink = CurveInk, line = CGMutablePath(), pitch: CGFloat = S(4), dot: CGFloat = S(3.8)
        var lx: CGFloat = pl.minX, ly: CGFloat = Y(0), acc: CGFloat = 0
        line.addEllipse(in: CGRect(lx - dot / 2, ly - dot / 2, dot, dot))
        let steps = Int(pl.width * 2)
        for s in 1...max(2, steps) {
            let u: CGFloat = CGFloat(s) / CGFloat(max(2, steps))
            let x: CGFloat = pl.minX + u * pl.width, y: CGFloat = Y(u)
            acc += ((x - lx) * (x - lx) + (y - ly) * (y - ly)).squareRoot(); lx = x; ly = y
            if acc >= pitch { acc = 0; line.addEllipse(in: CGRect(x - dot / 2, y - dot / 2, dot, dot)) }
        }
        g.fillPath(ink, line)
        // the points
        var spots: [(CGPoint, Bool)] = []
        if free {
            for (k, q) in recipe.FreePoints(md).enumerated() { spots.append((CGPoint(pl.minX + q.x * pl.width, pl.minY + (1 - q.y) * pl.height), k == freeSel)) }
        } else {
            for i in 0..<5 { let u: CGFloat = CGFloat(i) / 4; spots.append((CGPoint(pl.minX + u * pl.width, Y(u)), i == point)) }
        }
        for (c, on) in spots {
            if on {
                g.fillEllipse(GColor(0, 0, 0), CGRect(c.x - S(8), c.y - S(8), S(16), S(16)))
                DotRing(g, c, S(7), GColor(245, 245, 245), pitch: S(2.6), dot: S(1.7))
                g.fillEllipse(GColor(245, 245, 245), CGRect(c.x - S(2.4), c.y - S(2.4), S(4.8), S(4.8)))
            } else {
                g.fillEllipse(GColor(0, 0, 0), CGRect(c.x - S(5), c.y - S(5), S(10), S(10)))
                g.fillEllipse(ink, CGRect(c.x - S(3.6), c.y - S(3.6), S(7.2), S(7.2)))
            }
        }
        let gh = Hit(pl.insetBy(dx: -S(12), dy: 0), kind: .Curve)
        gh.Zone = Int(S(12).rounded()); gh.Len = pl.height
        hits.append(gh)
        // over the graph: the point being moved, FREE and RESET
        let k: CGFloat = S(1.4), hy: CGFloat = gr.minY + S(23)
        DotsL(g, CurveHead(), gr.minX + S(20), hy, k, Lit)
        let pk: CGFloat = S(1.3)
        var xr: CGFloat = gr.maxX - S(18)
        let pills: [(String, Bool, () -> Void)] = [
            ("RESET", false, { let m = md; self.Step("zero") { for p in Engine.Points { self.recipe.V.removeValue(forKey: "\(m)C\(p)") }; self.recipe.SetFree(m, []) } }),
            ("FREE", free, { self.ToggleFree() })]
        for (t, lit, a) in pills {
            let w: CGFloat = DotsW(t, pk) + S(18), pr = CGRect(xr - w, hy - S(9), w, S(18))
            if lit { LitFace(g, pr, S(9), t, pr, pk, Lit) }
            else { DotFrame(g, pr, S(9), GColor(120, 120, 120), pitch: S(2.6), dot: S(1.3)); DotsAt(g, t, pr, pk, GColor(220, 220, 220)) }
            hits.append(Hit(pr.insetBy(dx: -S(3), dy: -S(4)), click: a))
            xr = pr.minX - S(8)
        }
    }

    /// "MID  128 → 141": the point being moved, in and out of 255.
    func CurveHead() -> String {
        let md = Mode
        if recipe.IsFree(md) {
            let q = recipe.FreePoints(md)
            if q.isEmpty { return "FREE" }
            let i = min(max(freeSel, 0), q.count - 1)
            return "POINT \(i + 1)  \(Int((q[i].x * 255).rounded())) → \(Int((q[i].y * 255).rounded()))"
        }
        let i = min(max(point, 0), 4)
        return "\(Engine.Points[i])  \(CurveIn(i)) → \(CurveOut(md, i))"
    }
    func CurveIn(_ i: Int) -> Int { Int((Double(i) / 4 * 255).rounded()) }
    func CurveOut(_ md: Int, _ i: Int) -> Int {
        let five = Engine.Points.map { Float(recipe["\(md)C\($0)"]) }
        return Int((Double(min(max(Core.Curve(five, Float(i) / 4), 0), 1)) * 255).rounded())
    }

    // MARK: CURVE · under the photo

    func DrawCurveValues(_ g: Graphics, _ pin: CGRect) {
        let md = Mode, chan = Engine.Modes("CURVE")[min(max(md, 0), 3)], free = recipe.IsFree(md)
        DotsL(g, "CURVE  •  " + chan + (free ? "  •  FREE  •  CLICK TO ADD  •  DOUBLE-CLICK TO REMOVE" : "  •  DRAG A POINT  •  KNOBS 1-4"), pin.minX + S(10), pin.minY + S(10), 1, GColor(160, 160, 160))
        let x0: CGFloat = pin.minX + S(10), avail: CGFloat = pin.width - S(20)
        let top: CGFloat = pin.minY + S(22), hgt: CGFloat = pin.maxY - S(6) - top
        let k: CGFloat = min(S(1.5), hgt / 30), lk: CGFloat = max(0.75, k * 0.78)
        if free {
            let q = recipe.FreePoints(md), n = q.count
            let cw: CGFloat = avail / CGFloat(max(5, min(n, 8)))
            let first = max(0, min(freeSel - 3, n - 8))
            if freeSel >= first && freeSel < first + min(n, 8) { Halo(g, "cvals", 100 + freeSel, CGRect(x0 + cw * CGFloat(freeSel - first), top, cw - S(8), hgt), S(8), .Strip) }
            for j in 0..<min(n, 8) {
                let i = first + j, on = i == freeSel, cx: CGFloat = x0 + cw * CGFloat(j)
                let box = CGRect(cx, top, cw - S(8), hgt)
                CurveCell(g, box, "POINT \(i + 1)", Int((q[i].x * 255).rounded()), Int((q[i].y * 255).rounded()), on, k, lk)
                let ii = i
                hits.append(Hit(box, click: { self.freeSel = ii; Sound.Play("point\(ii % 5)"); self.Dirty(.Panel) }))
            }
            return
        }
        let cw: CGFloat = avail / 5
        Halo(g, "cvals", min(max(point, 0), 4), CGRect(x0 + cw * CGFloat(min(max(point, 0), 4)), top, cw - S(8), hgt), S(8), .Strip)
        for i in 0..<5 {
            let on = i == point, cx: CGFloat = x0 + cw * CGFloat(i)
            let box = CGRect(cx, top, cw - S(8), hgt)
            CurveCell(g, box, Engine.Points[i], CurveIn(i), CurveOut(md, i), on, k, lk)
            let ii = i
            hits.append(Hit(box, click: { self.point = ii; Sound.Play("point\(ii)"); self.Dirty(.Panel) }))
        }
    }

    func CurveCell(_ g: Graphics, _ box: CGRect, _ name: String, _ vin: Int, _ vout: Int, _ on: Bool, _ k: CGFloat, _ lk: CGFloat) {
        let tx: CGFloat = box.minX + S(6), rowH: CGFloat = (box.height - k * 9) / 2
        DotsL(g, name, tx, box.minY + S(2) + k * 3.5, min(k, (box.width - S(10)) / max(1, DotsW(name, 1))), on ? Lit : GColor(230, 230, 230))
        let rows: [(String, Int)] = [("IN", vin), ("OUT", vout)]
        for (q, rw) in rows.enumerated() {
            let yy: CGFloat = box.minY + k * 9 + rowH * (CGFloat(q) + 0.5)
            DotsL(g, rw.0, tx, yy, lk, GColor(130, 130, 130))
            DotsL(g, "\(rw.1)", tx + DotsW("OUT ", lk) + S(4), yy, lk * 1.2, on ? Lit : GColor(225, 225, 225))
        }
    }

    // MARK: the four knobs under the photo on these pages

    /// Knobs with a key that starts "~" are not in the recipe: they pick (a point, a channel, the mode) or move a FREE point.
    func CurveKnobs() -> [(Param, Int, String)] {
        let md = Mode, free = recipe.IsFree(md)
        let n = free ? max(1, recipe.FreePoints(md).count) : 5
        let pt: (Param, Int, String) = (Param("POINT", "~CPOINT", 0, max(1, n - 1)), -1, free ? "\(min(freeSel, n - 1) + 1)" : Engine.Points[min(max(point, 0), 4)])
        let out: (Param, Int, String) = free
            ? (Param("OUT", "~FREEOUT", 0, 255), -1, "\(OscGet("~FREEOUT"))")
            : (Param("OUT", "\(md)C\(Engine.Points[min(max(point, 0), 4)])"), 0, "")
        let ch: (Param, Int, String) = (Param("CHANNEL", "~CCHAN", 0, 3), -1, Engine.Modes("CURVE")[min(max(md, 0), 3)])
        let mo: (Param, Int, String) = (Param("MODE", "~CMODE", 0, 1), -1, free ? "FREE" : "5 PT")
        return [pt, out, ch, mo]
    }

    func DrawPageKnobs(_ g: Graphics, _ parts: (gk: CGRect, pk: CGRect, looks: [CGPoint], d: CGFloat, cw: CGFloat)) {
        let d = parts.d
        var ks: [(Param, Int, String)] = []
        if OscGrading { ks = GradeParams().map { ($0.0, $0.1, "") } } else { ks = CurveKnobs() }
        for (i, k) in ks.enumerated() where i < parts.looks.count {
            let (p, def, label) = k, c = parts.looks[i], pseudo = p.Key.hasPrefix("~")
            let v = pseudo ? OscGet(p.Key) : recipe[p.Key]
            let span = CGFloat(max(1, p.Hi - p.Lo))
            let moved = pseudo ? true : v != def
            let shown = label.isEmpty ? MainView.ValueText(p, v) : label
            DrawKnob(g, c, d, p.Name, shown, CGFloat(v - p.Lo) / span, moved, Lit, zero: pseudo ? 0 : CGFloat(def - p.Lo) / span)
            NamePill(g, c.x, c.y + d / 2 + S(2), "\(i + 1) \(p.Name)", moved ? Lit : GColor(200, 200, 200), parts.cw - S(4))
            let h = Hit(CGRect(c.x - d / 2, c.y - d / 2, d, d), key: p.Key, kind: .Knob)
            h.P = p; h.Zone = pseudo ? v : def; h.Len = S(220)
            if pseudo { h.Right = { self.OscBackKnob(p) } }
            hits.append(h)
        }
    }

    func OscGet(_ k: String) -> Int {
        let md = Mode
        switch k {
        case "~CPOINT": return recipe.IsFree(md) ? freeSel : point
        case "~CCHAN": return md
        case "~CMODE": return recipe.IsFree(md) ? 1 : 0
        case "~FREEOUT":
            let q = recipe.FreePoints(md)
            if q.isEmpty { return 0 }
            return Int((q[min(max(freeSel, 0), q.count - 1)].y * 255).rounded())
        default: return recipe[k]
        }
    }

    /// Turns a knob that is not in the recipe.
    func OscSet(_ k: String, _ n: Int) {
        let md = Mode
        switch k {
        case "~CPOINT":
            if recipe.IsFree(md) { freeSel = n } else { point = n }
            Sound.Play("point\(n % 5)"); Dirty(.Panel)
        case "~CCHAN": mode["CURVE"] = n; Glitch("tab\(n)")
        case "~CMODE": if n != OscGet(k) { ToggleFree() }
        case "~FREEOUT":
            var q = recipe.FreePoints(md)
            if q.isEmpty { return }
            let i = min(max(freeSel, 0), q.count - 1)
            q[i] = CGPoint(x: q[i].x, y: CGFloat(n) / 255)
            if n % 8 == 0 { Sound.Step(Double(n) / 255) }
            Keep(); recipe.SetFree(md, q); Changed(true)
        default: break
        }
    }

    /// A click on a picking knob: the next one round.
    func OscClickKnob(_ p: Param) {
        if p.Key == "~FREEOUT" { return }
        let cur = OscGet(p.Key)
        OscSet(p.Key, cur >= p.Hi ? p.Lo : cur + 1)
    }
    func OscBackKnob(_ p: Param) {
        if p.Key == "~FREEOUT" { return }
        let cur = OscGet(p.Key)
        OscSet(p.Key, cur <= p.Lo ? p.Hi : cur - 1)
    }
}

// MARK: - frames in dots: every lit frame, ring and key face of OSCILLO is made of LEDs, as its text is
extension MainView {
    /// Points evenly round a rounded rectangle, about `pitch` apart.
    func FramePoints(_ r: CGRect, _ rad0: CGFloat, _ pitch: CGFloat) -> [CGPoint] {
        let rad: CGFloat = max(0, min(rad0, r.width / 2, r.height / 2))
        let a: CGFloat = max(0, r.width - 2 * rad), b: CGFloat = max(0, r.height - 2 * rad), q: CGFloat = .pi * rad / 2
        let lens: [CGFloat] = [a, q, b, q, a, q, b, q]
        let total: CGFloat = lens.reduce(0, +)
        let n = max(4, Int((total / max(0.5, pitch)).rounded())), step: CGFloat = total / CGFloat(n)
        var o: [CGPoint] = []
        for i in 0..<n {
            var s: CGFloat = CGFloat(i) * step, seg = 0
            while seg < 7 && s > lens[seg] { s -= lens[seg]; seg += 1 }
            let t: CGFloat = lens[seg] > 0 ? min(1, s / lens[seg]) : 0
            var p = CGPoint.zero
            switch seg {
            case 0: p = CGPoint(r.minX + rad + a * t, r.minY)
            case 2: p = CGPoint(r.maxX, r.minY + rad + b * t)
            case 4: p = CGPoint(r.maxX - rad - a * t, r.maxY)
            case 6: p = CGPoint(r.minX, r.maxY - rad - b * t)
            default:
                let cx: CGFloat = seg == 1 || seg == 3 ? r.maxX - rad : r.minX + rad
                let cy: CGFloat = seg == 1 || seg == 7 ? r.minY + rad : r.maxY - rad
                let start: CGFloat = [CGFloat.pi * -0.5, 0, CGFloat.pi * 0.5, CGFloat.pi][(seg - 1) / 2]
                let th: CGFloat = start + t * .pi / 2
                p = CGPoint(cx + cos(th) * rad, cy + sin(th) * rad)
            }
            o.append(p)
        }
        return o
    }

    /// A frame of LEDs round a rounded rectangle.
    func DotFrame(_ g: Graphics, _ r: CGRect, _ rad: CGFloat, _ c: GColor, pitch: CGFloat? = nil, dot: CGFloat? = nil) {
        let pp: CGFloat = pitch ?? S(3.4), dd: CGFloat = dot ?? S(1.9)
        let path = CGMutablePath()
        for p in FramePoints(r, rad, pp) { path.addEllipse(in: CGRect(p.x - dd / 2, p.y - dd / 2, dd, dd)) }
        g.fillPath(GColor(a: 70, c), DotGlow(path, dd))
        g.fillPath(c, path)
    }

    /// A ring of LEDs round a centre.
    func DotRing(_ g: Graphics, _ c0: CGPoint, _ rad: CGFloat, _ c: GColor, pitch: CGFloat, dot: CGFloat) {
        let n = max(8, Int((2 * .pi * rad / max(0.5, pitch)).rounded()))
        let path = CGMutablePath()
        for i in 0..<n {
            let th: CGFloat = CGFloat(i) / CGFloat(n) * 2 * .pi
            let x: CGFloat = c0.x + cos(th) * rad, y: CGFloat = c0.y + sin(th) * rad
            path.addEllipse(in: CGRect(x - dot / 2, y - dot / 2, dot, dot))
        }
        g.fillPath(GColor(a: 70, c), DotGlow(path, dot))
        g.fillPath(c, path)
    }

    /// The same dots a little bigger: their soft glow.
    func DotGlow(_ p: CGPath, _ dd: CGFloat) -> CGPath {
        p.copy(strokingWithWidth: dd * 0.9, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    /// A lit key: lit dots on the text's own grid fill the key, the letters stay dark.
    func LitFace(_ g: Graphics, _ r: CGRect, _ rad: CGFloat, _ t: String, _ box: CGRect, _ k0: CGFloat, _ c: GColor) {
        let k: CGFloat = max(0.75, (k0 * px).rounded() / px)
        let (pts, w0) = Dots.points(t)
        let w: CGFloat = CGFloat(max(0, w0 - 1)) * k, h: CGFloat = 7 * k
        let x0: CGFloat = ((box.minX + (box.width - w) / 2) * px).rounded() / px
        let y0: CGFloat = ((box.minY + (box.height - h) / 2) * px).rounded() / px
        var letter = Set<Int>()
        for (x, y) in pts { letter.insert(x * 8 + y) }
        let edge: CGFloat = k * 0.9
        let shape = RoundPath(r.insetBy(dx: edge, dy: edge), max(0, rad - edge))
        let dd: CGFloat = max(1 / px, k * 0.8)
        let i0 = Int(floor((r.minX - x0) / k)) - 1, i1 = Int(ceil((r.maxX - x0) / k)) + 1
        let j0 = Int(floor((r.minY - y0) / k)) - 1, j1 = Int(ceil((r.maxY - y0) / k)) + 1
        let path = CGMutablePath()
        for j in j0...j1 {
            for i in i0...i1 {
                if i >= 0 && j >= 0 && j < 7 && letter.contains(i * 8 + j) { continue }
                let cx: CGFloat = x0 + (CGFloat(i) + 0.5) * k, cy: CGFloat = y0 + (CGFloat(j) + 0.5) * k
                if !shape.contains(CGPoint(cx, cy)) { continue }
                path.addEllipse(in: CGRect(cx - dd / 2, cy - dd / 2, dd, dd))
            }
        }
        g.fillPath(c, path)
    }
}

// MARK: - HALO: what is picked sits in a glow of fine LEDs; a new pick buds off the old one like liquid glass
// (a soft neck between the two, the old end shrinking and drawn in), about a third of a second.
// Drawn before the items themselves, so the photos and films paint over its inside and stay clear.
final class HaloAnim { var id = Int.min; var to = CGRect.zero; var from = CGRect.zero; var t0: Double = 0; var dur: Double = 0.3; var seen: Double = 0 }

extension MainView {
    /// Draws the halo of `key` round `r` (the item `id`); a new `id` moves it there. `layer` is drawn again while it moves.
    func Halo(_ g: Graphics, _ key: String, _ id: Int, _ r: CGRect, _ rad: CGFloat, _ layer: L) {
        let h: HaloAnim
        if let o = halos[key] { h = o } else { h = HaloAnim(); halos[key] = h }
        let now = CACurrentMediaTime()
        if h.id == Int.min || now - h.seen > 0.4 {
            // first time, or not shown for a while: no journey, it is simply there
            h.id = id; h.to = r; h.from = r; h.t0 = now - 10
        } else if id != h.id {
            let cur = HaloHead(h, now)
            h.from = cur; h.to = r; h.id = id; h.t0 = now
            let dist = Double(hypot(r.midX - cur.midX, r.midY - cur.midY) / max(U, 0.5))
            h.dur = min(0.45, 0.28 + dist / 2000)
        } else if r != h.to {
            // the same pick, scrolled: everything moves with it
            let dx = r.minX - h.to.minX, dy = r.minY - h.to.minY
            h.from = h.from.offsetBy(dx: dx, dy: dy); h.to = r
        }
        h.seen = now
        let u = min(1, (now - h.t0) / h.dur)
        if u < 1 { haloLive.insert(layer) }
        DrawHalo(g, h, CGFloat(u), rad)
    }

    private func HaloEase(_ u: CGFloat) -> CGFloat { u <= 0 ? 0 : u >= 1 ? 1 : (u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2) }
    private func Lerp(_ a: CGRect, _ b: CGRect, _ p: CGFloat) -> CGRect {
        CGRect(a.minX + (b.minX - a.minX) * p, a.minY + (b.minY - a.minY) * p, a.width + (b.width - a.width) * p, a.height + (b.height - a.height) * p)
    }
    private func HaloHead(_ h: HaloAnim, _ now: Double) -> CGRect {
        let u = CGFloat(min(1, (now - h.t0) / h.dur))
        return Lerp(h.from, h.to, HaloEase(u))
    }
    private func RSdf(_ x: CGFloat, _ y: CGFloat, _ r: CGRect, _ rad0: CGFloat) -> CGFloat {
        let rad = min(rad0, r.width / 2, r.height / 2)
        let qx: CGFloat = abs(x - r.midX) - (r.width / 2 - rad), qy: CGFloat = abs(y - r.midY) - (r.height / 2 - rad)
        let outside: CGFloat = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot()
        return outside + min(max(qx, qy), 0) - rad
    }
    private func SMin(_ a: CGFloat, _ b: CGFloat, _ k: CGFloat) -> CGFloat {
        let hh = max(k - abs(a - b), 0) / k
        return min(a, b) - hh * hh * k * 0.25
    }

    func DrawHalo(_ g: Graphics, _ h: HaloAnim, _ u: CGFloat, _ rad: CGFloat) {
        let e = HaloEase(u), head = Lerp(h.from, h.to, e)
        let k: CGFloat = 1 - HaloEase(min(1, u / 0.9))
        var tail = head
        if k > 0.02 {
            let t0 = Lerp(h.from, head, e * 0.55), s: CGFloat = 0.35 + 0.65 * k
            tail = CGRect(t0.midX - t0.width * s / 2, t0.midY - t0.height * s / 2, t0.width * s, t0.height * s)
        }
        let p: CGFloat = S(2.6), B: CGFloat = S(14), edge: CGFloat = S(1.8), neckK: CGFloat = S(34)
        let box = head.union(tail).insetBy(dx: -(B + p), dy: -(B + p))
        let i0 = Int(floor(box.minX / p)), i1 = Int(ceil(box.maxX / p)), j0 = Int(floor(box.minY / p)), j1 = Int(ceil(box.maxY / p))
        let radT: CGFloat = rad * max(0.6, k)
        let paths = (0..<12).map { _ in CGMutablePath() }
        let glows = (0..<12).map { _ in CGMutablePath() }
        let unit: CGFloat = S(0.95)
        for j in j0...j1 {
            let y = CGFloat(j) * p
            for i in i0...i1 {
                let x = CGFloat(i) * p
                let ds = RSdf(x, y, head, rad), dt = RSdf(x, y, tail, radT)
                let dd = SMin(ds, dt, neckK)
                var v: CGFloat = 0
                if dd < -S(0.6) {
                    // inside: over either end (the photos) nothing; between them, the neck: a soft body of light
                    if ds < -S(2) || dt < -S(2) || RSdf(x, y, h.to, rad) < -S(2) || RSdf(x, y, h.from, rad) < -S(2) { continue }
                    v = 0.28 + 0.22 * min(1, -dd / S(8))
                } else if dd < edge { v = 1 }
                else if dd < B { v = pow(1 - (dd - edge) / (B - edge), 1.6) }
                if v < 0.03 { continue }
                let b = min(11, Int(v * 12)), r0: CGFloat = (0.22 + 0.62 * v) * unit
                paths[b].addEllipse(in: CGRect(x - r0, y - r0, r0 * 2, r0 * 2))
                let r1 = r0 * 1.9
                glows[b].addEllipse(in: CGRect(x - r1, y - r1, r1 * 2, r1 * 2))
            }
        }
        for b in 0..<12 {
            let al: CGFloat = 0.2 + 0.8 * (CGFloat(b) + 0.5) / 12
            g.fillPath(GColor(a: Int(255 * al * 0.22), Lit), glows[b])
            g.fillPath(GColor(a: Int(255 * al), Lit), paths[b])
        }
    }
}
