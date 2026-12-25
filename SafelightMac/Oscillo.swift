import AppKit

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
        if OscGrading { blockH = rest - S(118) }                   // GRADING: the big wheel knobs take the room
        else if n > 0 {
            let maxCols = max(2, Int(r.width / S(100))), cols = min(n, maxCols), rows = (n + cols - 1) / cols
            let d: CGFloat = min(r.width / CGFloat(cols) * 0.86, S(104))
            blockH = CGFloat(rows) * (d + S(23)) + S(10) * CGFloat(rows - 1) + S(16)
            blockH = min(blockH, rest * 0.62)
        }
        let modH: CGFloat = max(S(150), rest - blockH)
        let module = CGRect(r.minX, menu.maxY + S(14), r.width, modH.rounded())
        let knobs = CGRect(r.minX, module.maxY + S(8), r.width, bottom.minY - S(8) - module.maxY - S(8))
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
        return o
    }

    /// The body picture: drawn once for a window size (in the background), then handed to the body layer.
    func OscBodyImage() -> CGImage? {
        let W = bounds.width, H = bounds.height
        if W < 50 || H < 50 { return oscBody }
        let key = "\(Int(W))x\(Int(H))|\(px)|\(bodyIdx)|\(screenPct)|\(U)"
        if key == oscBodyKey || key == oscBodyBusy { return oscBody }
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
        let rr = rad ?? r.height / 2, path = RoundPath(r, rr)
        Bezel(g, r, rr)
        if on { g.fillPath(fill ?? GColor(242, 242, 242), path) }
        let c = on ? GColor(10, 10, 10) : dim ? GColor(70, 70, 70) : (ink ?? GColor(232, 232, 232))
        let box = r.insetBy(dx: min(S(12), r.height * 0.35), dy: 0)
        DotsAt(g, t, box, pitch ?? FitPitch(t, box), c)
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
        // the module screen
        Bezel(g, lay.module, S(16))
        knobPs = []
        if OscGrading {
            knobPs = []
            DrawGradeModule(g, lay.module)
            DrawGradeKnobs(g, lay.knobs)
        } else if screen == "edit" {
            DrawPanel(g, panelRect)
            let k = OscKnobKey, n = page == "tools" ? knobPs.count : 0
            if page == "tools" && (k != oscKnobFor || n != oscKnobN) {
                oscKnobFor = k; oscKnobN = n
                DispatchQueue.main.async { self.Invalidate() }      // lay the screen and the knobs out for this count
            }
        }
        else { DotsAt(g, lib ? "GALLERY • PICK A PHOTO" : "BACKUP", lay.module, 1.25, GColor(150, 150, 150)) }
        if !OscGrading { DrawKnobs(g, lay.knobs) }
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

        // the four LOOK knobs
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
            if first <= last {
                for i in first...last {
                    let cr = CGRect((list.minX + CGFloat(i) * (tw + tgap) - stripScroll).rounded(), list.minY, tw, th)
                    g.fillPath(i == sel ? Lit : GColor(30, 30, 30), RoundPath(cr.inflated(i == sel ? S(2) : S(0.8), i == sel ? S(2) : S(0.8)), S(10)))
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
        if first <= last {
            for k in first...last {
                let i = k - 1, on = cur == i
                let cr = CGRect((list.minX + CGFloat(k) * (tw + gap) - lutScroll).rounded(), list.minY, tw, th), path = RoundPath(cr, S(8))
                if on { g.fillPath(Lit, RoundPath(cr.inflated(S(2), S(2)), S(10))) }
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
        var n = recipe[pr.Key]
        while knobWheel >= 6 { knobWheel -= 6; n += step }
        while knobWheel <= -6 { knobWheel += 6; n -= step }
        n = min(max(n, pr.Lo), pr.Hi)
        if n != recipe[pr.Key] { Step(nil) { recipe[pr.Key] = n }; Sound.Step(Double(n - pr.Lo) / Double(pr.Hi - pr.Lo)) }
    }
}

// MARK: - OSCILLO GRADING: two pages of knobs
// 1 · WHEELS: three big colour-wheel knobs (SHADOW / MID / HIGH, turn = hue), a small SAT knob under each.
// 2 · LIGHT: four big knobs (SHADOW / MID / HIGH LUM, BLEND), a small BALANCE knob under them.
extension MainView {
    static let GradeZones = ["SHADOW", "MID", "HIGH"]

    func DrawGradeModule(_ g: Graphics, _ r: CGRect) {
        let inner = r.insetBy(dx: S(16), dy: S(12))
        let pages = ["WHEELS", "LIGHT"], kh = S(26)
        // ‹ page ›
        let prev = CGRect(inner.minX, inner.minY, S(44), kh), next = CGRect(inner.maxX - S(44), inner.minY, S(44), kh)
        OscKey(g, prev, "←", { self.gradePage = (self.gradePage + 1) % 2; Sound.Play("tab\(self.gradePage)"); self.Invalidate() })
        OscKey(g, next, "→", { self.gradePage = (self.gradePage + 1) % 2; Sound.Play("tab\(self.gradePage)"); self.Invalidate() })
        let title = "GRADING  \(gradePage + 1)/2  " + pages[gradePage]
        DotsAt(g, title, CGRect(prev.maxX, inner.minY, next.minX - prev.maxX, kh), min(1.6, (next.minX - prev.maxX - S(10)) / max(1, Dots.width(title, 1))), Lit)
        if GradePro { DotsAt(g, "PRO WHEELS ARE ON • CLASSIC SKIN", CGRect(inner.minX, inner.minY + kh + S(4), inner.width, S(12)), 1, Red) }
        // the three tones as lit discs, so the look reads at a glance
        let row = CGRect(inner.minX, inner.minY + kh + S(18), inner.width, inner.maxY - (inner.minY + kh + S(18)))
        let cw = row.width / 3, dd = min(row.height - S(16), cw * 0.5)
        for z in 0..<3 {
            let cx = row.minX + cw * (CGFloat(z) + 0.5), cy = row.minY + dd / 2
            let hue = Double(recipe["\(z)GH"]) / 360, sat = Double(recipe["\(z)GS"]) / 100
            let col = sat > 0 ? Wheel.Tone(hue, max(0.15, sat)) : GColor(40, 40, 40)
            // a disc of dots
            let path = CGMutablePath(), pitch: CGFloat = max(S(3), dd / 11), rad: CGFloat = dd / 2, dot: CGFloat = pitch * 0.8
            var y: CGFloat = -rad + pitch / 2
            while y < rad {
                var x: CGFloat = -rad + pitch / 2
                while x < rad {
                    let d2: CGFloat = x * x + y * y
                    if d2 <= rad * rad {
                        let ex: CGFloat = cx + x - dot / 2, ey: CGFloat = cy + y - dot / 2
                        path.addEllipse(in: CGRect(ex, ey, dot, dot))
                    }
                    x += pitch
                }
                y += pitch
            }
            g.fillPath(col, path)
            let on = Mode == z
            DotsAt(g, MainView.GradeZones[z], CGRect(cx - cw / 2, cy + rad + S(2), cw, S(12)), 1, on ? Lit : GColor(150, 150, 150))
            hits.append(Hit(CGRect(cx - cw / 2, row.minY, cw, row.height), click: { self.mode["GRADING"] = z; Sound.Play("ball\(z)"); self.Invalidate() }))
        }
    }

    func DrawGradeKnobs(_ g: Graphics, _ area: CGRect) {
        let bigH = area.height * 0.64, smallH = area.height - bigH
        let big = CGRect(area.minX, area.minY, area.width, bigH), small = CGRect(area.minX, big.maxY, area.width, smallH)
        typealias K = (Param, Int, Bool)        // param, default, colour wheel
        var bigs: [K] = [], smalls: [K] = []
        if gradePage == 0 {
            for z in 0..<3 {
                bigs.append((Param(MainView.GradeZones[z], "\(z)GH", 0, 360), 0, true))
                smalls.append((Param("SAT", "\(z)GS", 0, 100), 0, false))
            }
        } else {
            for z in 0..<3 { bigs.append((Param(MainView.GradeZones[z] + " LUM", "\(z)GL"), 0, false)) }
            bigs.append((Param("BLEND", "BLEND", 0, 100), 50, false))
            smalls.append((Param("BALANCE"), 0, false))
        }
        let labH = S(19)
        func Row(_ ks: [K], _ r: CGRect, _ dMax: CGFloat, cols: Int) {
            let cw = r.width / CGFloat(cols)
            let d = max(S(30), min(cw * 0.88, r.height - labH - S(6), dMax))
            let x0 = r.minX + (r.width - cw * CGFloat(ks.count)) / 2
            for (i, k) in ks.enumerated() {
                let (p, def, wheel) = k
                let cx: CGFloat = x0 + cw * (CGFloat(i) + 0.5)
                let top: CGFloat = r.minY + (r.height - d - labH) / 2
                let c = CGPoint(cx, top + d / 2), v = recipe[p.Key]
                let span: CGFloat = CGFloat(max(1, p.Hi - p.Lo))
                let frac = CGFloat(v - p.Lo) / span
                let z = Int(String(p.Key.prefix(1))) ?? -1
                let sat = z >= 0 ? Double(recipe["\(z)GS"]) / 100 : 0
                let acc: GColor = wheel ? Wheel.Tone(Double(frac), 1) : Lit
                let moved = wheel ? sat > 0 : v != def
                let val = wheel ? "\(v)°" : MainView.ValueText(p, v)
                DrawKnob(g, c, d, p.Name, val, frac, moved, acc, zero: CGFloat(def - p.Lo) / span, hueRing: wheel)
                let sel = z >= 0 && z == Mode && gradePage == 0 && wheel
                NamePill(g, c.x, top + d + S(3), p.Name, sel ? Lit : (moved ? acc : GColor(200, 200, 200)), cw - S(4))
                let h = Hit(CGRect(c.x - d / 2, c.y - d / 2, d, d), key: p.Key, kind: .Knob)
                h.P = p; h.Zone = def; h.Len = wheel ? S(320) : S(220)
                hits.append(h)
            }
        }
        Row(bigs, big, S(150), cols: max(3, bigs.count))
        Row(smalls, small, S(84), cols: max(3, bigs.count))
    }
}
