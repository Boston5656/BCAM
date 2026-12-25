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

    func OscLay(_ r: CGRect) -> OscLayout {
        let runH = S(36), cellH = S(27), gap = S(7)
        let run = CGRect(r.minX, r.minY, r.width, runH)
        let menu = CGRect(r.minX, run.maxY + S(12), r.width, cellH * 3 + gap * 2)
        let bottom = CGRect(r.minX, r.maxY - S(30), r.width, S(30))
        let rest = bottom.minY - S(12) - (menu.maxY + S(14))
        let module = CGRect(r.minX, menu.maxY + S(14), r.width, (rest * 0.47).rounded())
        let knobs = CGRect(r.minX, module.maxY + S(8), r.width, bottom.minY - S(8) - module.maxY - S(8))
        return OscLayout(run: run, menu: menu, module: module, knobs: knobs, bottom: bottom)
    }

    /// Where the folder list opens: on the strip (CLASSIC) or over the screen (OSCILLO).
    var MenuAnchor: CGRect { oscillo ? CGRect(screenRect.minX + S(16), screenRect.minY + S(8), S(300), screenRect.height - S(16)) : stripRect }

    // MARK: parts

    /// A light body needs dark print.
    var PrintInk: GColor { BodyC.R + BodyC.G + BodyC.B > 420 ? GColor(46, 46, 46) : GColor(160, 160, 160) }

    /// The faint dot grid of a dot-matrix glass: one tile, drawn once, repeated inside each key from the window's corner
    /// so every grid lines up.
    static let GridTile: CGFloat = 96
    func OscGrid() -> CGImage? {
        let k = "\(U)|\(px)"
        if k == oscGridKey, let t = oscGrid { return t }
        let T = MainView.GridTile
        guard let bm = GBitmap(Int(T * px), Int(T * px), scale: px) else { return nil }
        let g = bm.graphics
        g.clear(.clear)
        let n = max(8, (T / max(S(3), 3)).rounded()), pitch = T / n, d = max(1, S(1.1))
        let path = CGMutablePath()
        for j in 0..<Int(n) { for i in 0..<Int(n) {
            path.addEllipse(in: CGRect((CGFloat(i) + 0.5) * pitch - d / 2, (CGFloat(j) + 0.5) * pitch - d / 2, d, d))
        } }
        g.fillPath(GColor(a: 15, 255, 255, 255), path)
        bm.touched(); oscGrid = bm.image; oscGridKey = k
        return oscGrid
    }

    func Glass(_ g: Graphics, _ path: CGPath) {
        g.save(); g.clip(path)
        g.tile(OscGrid(), path.boundingBox, size: MainView.GridTile)
        g.restore()
    }

    func Shine(_ g: Graphics, _ r: CGRect, _ path: CGPath, _ a: Int = 50) {
        g.gradient(r, CGPoint(r.minX, r.minY), CGPoint(r.minX, r.minY + r.height * 0.6),
                   [GColor(a: a, 255, 255, 255), GColor(a: a / 5, 255, 255, 255), GColor(a: 0, 255, 255, 255)], [0, 0.5, 1], clip: path)
    }

    /// The bezel every screen and key sits in: a drop shadow, the white lip under it, black.
    func Bezel(_ g: Graphics, _ r: CGRect, _ rad: CGFloat) {
        g.fillPath(GColor(a: 120, 0, 0, 0), RoundPath(r.offsetBy(dx: 0, dy: S(3)), rad))
        g.fillPath(GColor(a: 165, 255, 255, 255), RoundPath(r.offsetBy(dx: 0, dy: S(1.3)), rad))
        g.fillPath(GColor(5, 5, 5), RoundPath(r, rad))
    }

    /// Dot-matrix text at any pitch: every dot a round LED with a gap around it, as on the phone's screens
    /// (the dots snap to the screen's pixels so they stay sharp).
    func DotsAt(_ g: Graphics, _ t: String, _ r: CGRect, _ k0: CGFloat, _ c: GColor) {
        let k = max(0.75, (k0 * px).rounded() / px)
        let (pts, w0) = Dots.points(t)
        let w = CGFloat(max(0, w0 - 1)) * k, h = 7 * k
        let x0 = ((r.minX + (r.width - w) / 2) * px).rounded() / px, y0 = ((r.minY + (r.height - h) / 2) * px).rounded() / px
        let dd = max(1 / px, k * 0.8), off = (k - dd) / 2
        let path = CGMutablePath()
        for (x, y) in pts { path.addEllipse(in: CGRect(x0 + CGFloat(x) * k + off, y0 + CGFloat(y) * k + off, dd, dd)) }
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

    /// A dot-matrix glass key. Pills unless `rad` says otherwise. Lit: filled with its colour, dark letters.
    @discardableResult
    func OscKey(_ g: Graphics, _ r: CGRect, _ t: String, on: Bool = false, fill: GColor? = nil, ink: GColor? = nil, rad: CGFloat? = nil,
                dim: Bool = false, pitch: CGFloat? = nil, _ a: (() -> Void)?, right: (() -> Void)? = nil) -> CGRect {
        let rr = rad ?? r.height / 2, path = RoundPath(r, rr)
        Bezel(g, r, rr)
        if on { g.fillPath(fill ?? GColor(242, 242, 242), path) } else { Glass(g, path) }
        Shine(g, r, path, on ? 70 : 46)
        let c = on ? GColor(10, 10, 10) : dim ? GColor(70, 70, 70) : (ink ?? GColor(232, 232, 232))
        let box = r.insetBy(dx: min(S(12), r.height * 0.35), dy: 0)
        DotsAt(g, t, box, pitch ?? FitPitch(t, box), c)
        hits.append(Hit(r, click: dim ? nil : a, right: dim ? nil : right))
        return r
    }

    /// A knob as on a bench instrument, kept to dots: an LED ring of 31 dots around it (lit from the knob's zero to its value),
    /// 0 · 5 · 10 printed in dots, a hard knurled skirt lit from above, a dark cap with a bevel, a pointer of three LED dots,
    /// and a round dot-matrix screen set into the cap with the name and the value.
    func DrawKnob(_ g: Graphics, _ c: CGPoint, _ d: CGFloat, _ label: String, _ val: String, _ frac: CGFloat, _ moved: Bool, _ acc: GColor, zero: CGFloat = 0) {
        let R = d / 2, kr = R * 0.7, f = min(max(frac, 0), 1), z = min(max(zero, 0), 1)
        func At(_ deg: CGFloat, _ r: CGFloat) -> CGPoint { let a = deg * .pi / 180; return CGPoint(c.x + sin(a) * r, c.y - cos(a) * r) }
        // the LED ring
        let n = 31, lo = min(f, z), hi = max(f, z)
        let off = CGMutablePath(), on = CGMutablePath(), glow = CGMutablePath()
        for i in 0..<n {
            let t = CGFloat(i) / CGFloat(n - 1), p = At(-135 + 270 * t, R * 0.84)
            if moved && t >= lo - 0.001 && t <= hi + 0.001 {
                glow.addEllipse(in: CGRect(p.x - R * 0.05, p.y - R * 0.05, R * 0.1, R * 0.1))
                on.addEllipse(in: CGRect(p.x - R * 0.028, p.y - R * 0.028, R * 0.056, R * 0.056))
            } else { off.addEllipse(in: CGRect(p.x - R * 0.026, p.y - R * 0.026, R * 0.052, R * 0.052)) }
        }
        g.fillPath(GColor(a: 70, PrintInk), off)
        g.fillPath(GColor(a: 80, acc), glow); g.fillPath(acc, on)
        if d >= S(60) {
            let k = max(0.75, R * 0.035)
            for (i, t) in [(0, "0"), (5, "5"), (10, "10")] {
                let p = At(-135 + 27 * CGFloat(i), R * 1.02)
                DotsAt(g, t, CGRect(p.x - S(12), p.y - S(6) + R * 0.05, S(24), S(12)), k, PrintInk)
            }
        }
        // a hard shadow under the body
        g.fillEllipse(GColor(a: 110, 0, 0, 0), CGRect(c.x - kr * 1.03, c.y - kr * 1.03 + R * 0.07, kr * 2.06, kr * 2.06))
        g.fillEllipse(GColor(a: 200, 0, 0, 0), CGRect(c.x - kr, c.y - kr + R * 0.03, kr * 2, kr * 2))
        // the knurled skirt: teeth that catch the light at the top
        let skirt = CGRect(c.x - kr, c.y - kr, kr * 2, kr * 2)
        g.fillEllipse(GColor(14, 14, 14), skirt)
        let teeth = 90
        for i in stride(from: 0, to: teeth, by: 2) {
            let a0 = CGFloat(i) / CGFloat(teeth) * 2 * .pi, a1 = CGFloat(i + 1) / CGFloat(teeth) * 2 * .pi
            let light = 0.5 - 0.5 * sin(a0), v = Int(30 + 52 * light)
            let tp = CGMutablePath()
            tp.move(to: CGPoint(c.x + cos(a0) * kr * 0.82, c.y + sin(a0) * kr * 0.82))
            tp.addLine(to: CGPoint(c.x + cos(a0) * kr, c.y + sin(a0) * kr))
            tp.addLine(to: CGPoint(c.x + cos(a1) * kr, c.y + sin(a1) * kr))
            tp.addLine(to: CGPoint(c.x + cos(a1) * kr * 0.82, c.y + sin(a1) * kr * 0.82))
            tp.closeSubpath()
            g.fillPath(GColor(v, v, v), tp)
        }
        let rim = CGMutablePath()
        rim.addArc(center: c, radius: kr - S(0.5), startAngle: .pi * 1.11, endAngle: .pi * 1.89, clockwise: false)
        g.drawPath(GColor(a: 150, 255, 255, 255), max(1 / px, S(0.9)), rim)
        // the cap: bevel ring, then the dark face
        let cr = kr * 0.8
        g.fillEllipse(GColor(72, 72, 72), CGRect(c.x - cr, c.y - cr, cr * 2, cr * 2))
        g.fillEllipse(GColor(9, 9, 9), CGRect(c.x - cr * 0.95, c.y - cr * 0.95 + cr * 0.03, cr * 1.9, cr * 1.9))
        g.fillEllipse(GColor(21, 21, 21), CGRect(c.x - cr * 0.93, c.y - cr * 0.93, cr * 1.86, cr * 1.86))
        // the pointer: three LED dots
        let deg = -135 + 270 * f
        for k in [0.74, 0.82, 0.9] as [CGFloat] {
            let p = At(deg, cr * k)
            g.fillEllipse(GColor(a: 80, acc), CGRect(p.x - cr * 0.075, p.y - cr * 0.075, cr * 0.15, cr * 0.15))
            g.fillEllipse(moved ? acc : GColor(240, 240, 240), CGRect(p.x - cr * 0.045, p.y - cr * 0.045, cr * 0.09, cr * 0.09))
        }
        // the round screen
        let lr = cr * 0.62, lcd = CGRect(c.x - lr, c.y - lr, lr * 2, lr * 2), lp = CGPath(ellipseIn: lcd, transform: nil)
        g.fillEllipse(GColor(a: 200, 210, 210, 210), lcd.insetBy(dx: -S(1.4), dy: -S(1.4)).offsetBy(dx: 0, dy: S(0.8)))
        g.fillEllipse(GColor(0, 0, 0), lcd.insetBy(dx: -S(1), dy: -S(1)))
        g.fillEllipse(GColor(3, 3, 3), lcd)
        Glass(g, lp)
        let w = lr * 1.6
        if lr > S(15) {
            DotsAt(g, label, CGRect(c.x - w / 2, c.y - lr * 0.48, w, lr * 0.36), min(lr * 0.09, w / max(1, Dots.width(label, 1))), GColor(150, 150, 150))
            DotsAt(g, val, CGRect(c.x - w / 2, c.y + lr * 0.02, w, lr * 0.5), min(lr * 0.14, w / max(1, Dots.width(val, 1))), moved ? acc : GColor(235, 235, 235))
        } else {
            DotsAt(g, val, lcd, min(lr * 0.14, w / max(1, Dots.width(val, 1))), moved ? acc : GColor(235, 235, 235))
        }
        // the glass catches the light at the top
        g.fillPath(GColor(a: 22, 255, 255, 255), CGPath(ellipseIn: CGRect(c.x - lr * 0.8, c.y - lr * 0.95, lr * 1.6, lr * 0.9), transform: nil))
    }

    func NamePill(_ g: Graphics, _ cx: CGFloat, _ y: CGFloat, _ t: String, _ c: GColor, _ maxW: CGFloat) {
        let h = S(15), k = min(1.25, max(0.75, (maxW - S(14)) / max(1, Dots.width(t, 1))))
        let w = Dots.width(t, 1) * k + S(14)
        let r = CGRect(cx - w / 2, y, w, h)
        g.fillPath(GColor(a: 120, 255, 255, 255), RoundPath(r.offsetBy(dx: 0, dy: S(1)), h / 2))
        g.fillPath(GColor(6, 6, 6), RoundPath(r, h / 2))
        DotsAt(g, t, r, k, c)
    }

    // MARK: the right column

    func DrawOscRight(_ g: Graphics, _ r: CGRect) {
        let lay = OscLay(r), lib = screen == "library", gap = S(8)
        // run keys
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
        let rw = (lay.run.width - gap * 3) / 4
        let rp = runs.map { KeyPitch($0.0, CGSize(width: rw, height: lay.run.height)) }.min() ?? 1
        for (i, k) in runs.enumerated() {
            OscKey(g, CGRect(lay.run.minX + CGFloat(i) * (rw + gap), lay.run.minY, rw, lay.run.height), k.0, on: k.1, fill: k.2, ink: k.3, pitch: rp, k.4)
        }
        // menu keys: 3 rows of 4
        let all = Engine.Groups, cols = 4, mw = (lay.menu.width - gap * CGFloat(cols - 1)) / CGFloat(cols), mh = (lay.menu.height - S(14)) / 3
        let names = all.map { $0 == "WATERMARK" ? "MARK" : $0 }
        let mp = names.map { KeyPitch($0, CGSize(width: mw, height: mh)) }.min() ?? 1
        for (i, gName) in all.enumerated() {
            let kr = CGRect(lay.menu.minX + CGFloat(i % cols) * (mw + gap), lay.menu.minY + CGFloat(i / cols) * (mh + S(7)), mw, mh)
            let on = screen == "edit" && page == "tools" && gName == group
            OscKey(g, kr, names[i], on: on, pitch: mp, { self.OpenGroup(gName) })
            if !on && Touched(gName) { g.fillEllipse(Lit, CGRect(kr.maxX - S(12), kr.midY - S(2.5), S(5), S(5))) }
        }
        // the module screen
        let mrad = S(16), mpath = RoundPath(lay.module, mrad)
        Bezel(g, lay.module, mrad)
        let inner = lay.module.insetBy(dx: S(4), dy: S(4)), ipath = RoundPath(inner, mrad - S(4))
        g.fillPath(GColor(2, 2, 2), ipath)
        Glass(g, ipath)
        knobPs = []
        if screen == "edit" { DrawPanel(g, panelRect) }
        else { Dots.center(g, lib ? "GALLERY • PICK A PHOTO" : "BACKUP", inner, P(1.25), GColor(150, 150, 150)) }
        Shine(g, lay.module, mpath, 34)
        // the knobs
        DrawKnobs(g, lay.knobs)
        // undo, redo, reset, screen size
        let bw = (lay.bottom.width - gap * 3) / 4, b = lay.bottom
        let bp = ["UNDO", "REDO", "RESET", "SCREEN \(screenPct)%"].map { KeyPitch($0, CGSize(width: bw, height: b.height)) }.min() ?? 1
        OscKey(g, CGRect(b.minX, b.minY, bw, b.height), "UNDO", dim: undo.isEmpty, pitch: bp, Undo)
        OscKey(g, CGRect(b.minX + bw + gap, b.minY, bw, b.height), "REDO", dim: redo.isEmpty, pitch: bp, Redo)
        OscKey(g, CGRect(b.minX + (bw + gap) * 2, b.minY, bw, b.height), "RESET", pitch: bp, ResetGroup)
        OscKey(g, CGRect(b.minX + (bw + gap) * 3, b.minY, bw, b.height), "SCREEN \(screenPct)%", ink: Lit, pitch: bp, NextScreenSize)
    }

    func DrawKnobs(_ g: Graphics, _ area: CGRect) {
        let ks = knobPs, n = ks.count
        if n == 0 {
            if screen == "edit" && page == "tools" {
                Dots.center(g, ["CURVE", "TONE FX", "STYLE", "WATERMARK", "SAVE"].contains(group) ? "" : "NO KNOBS HERE", area, 1, PrintInk)
            }
            return
        }
        let cols = n <= 3 ? n : n <= 6 ? 3 : n <= 8 ? 4 : n <= 12 ? 4 : 5
        let rows = (n + cols - 1) / cols
        let cw = area.width / CGFloat(cols), ch = area.height / CGFloat(rows), labH = S(19)
        let d = max(S(44), min(cw * 0.84, ch - labH - S(6), S(132)))
        for (i, (p, def)) in ks.enumerated() {
            let cell = CGRect(area.minX + CGFloat(i % cols) * cw, area.minY + CGFloat(i / cols) * ch, cw, ch)
            let top = cell.minY + (ch - d - labH) / 2 + S(4)
            let c = CGPoint(cell.midX, top + d / 2)
            let v = recipe[p.Key]
            let acc = p.Hue >= 0 ? MainView.Chips[p.Hue] : Lit
            let span = CGFloat(max(1, p.Hi - p.Lo))
            DrawKnob(g, c, d, p.Name, MainView.ValueText(p, v), CGFloat(v - p.Lo) / span, v != def, acc, zero: CGFloat(def - p.Lo) / span)
            NamePill(g, c.x, top + d + S(2), p.Name, v != def ? acc : GColor(200, 200, 200), cw - S(4))
            let h = Hit(CGRect(c.x - d / 2, c.y - d / 2, d, d), key: p.Key, kind: .Knob)
            h.P = p; h.Zone = def; h.Len = S(220)
            hits.append(h)
        }
    }

    // MARK: under the screen: GALLERY, the photo picker, the four LOOK knobs

    func DrawOscRow(_ g: Graphics, _ r: CGRect) {
        let lib = screen == "library"
        // GALLERY: a square dot-matrix key
        let gk = CGRect(r.minX, r.minY + S(6), S(82), r.height - S(12)), grad = S(16), gp = RoundPath(gk, grad)
        Bezel(g, gk, grad)
        g.fillPath(GColor(2, 2, 2), RoundPath(gk.insetBy(dx: S(3), dy: S(3)), grad - S(3)))
        Glass(g, gp)
        let dc = lib ? Lit : GColor(215, 215, 215), dd = S(5), dg = S(4)
        let n = lib ? 4 : 3, iw = CGFloat(n) * dd + CGFloat(n - 1) * dg, ix = gk.midX - iw / 2, iy = gk.minY + S(16)
        for j in 0..<n { for i in 0..<n where lib || (i + j) % 2 == 0 {
            let cr = CGRect(ix + CGFloat(i) * (dd + dg), iy + CGFloat(j) * (dd + dg), dd, dd)
            g.fillEllipse(GColor(a: 80, dc), cr.insetBy(dx: -S(1.5), dy: -S(1.5))); g.fillEllipse(dc, cr)
        } }
        DotsAt(g, lib ? "← EDIT" : "GALLERY", CGRect(gk.minX, gk.maxY - S(31), gk.width, S(13)), min(1.5, (gk.width - S(16)) / Dots.width("GALLERY", 1)), lib ? Lit : GColor(225, 225, 225))
        Dots.center(g, "\(files.count)", CGRect(gk.minX, gk.maxY - S(17), gk.width, S(10)), 1, GColor(110, 110, 110))
        Shine(g, gk, gp, 46)
        hits.append(Hit(gk, click: { self.folderMenu = false; self.ShowScreen("library") }))

        // the four LOOK knobs
        let cw = S(90), la = CGRect(r.maxX - cw * 4, r.minY, cw * 4, r.height)
        let d = min(S(80), r.height - S(16))
        let film = recipe.Look, nl = looks.count
        typealias LookKnob = (String, String, Int, Int, GColor, (Int) -> Void)
        let ks: [LookKnob] = [
            ("FILM", film >= 0 && film < nl ? looks[film].Name : "OFF", film + 1, nl + 1, GColor(255, 209, 59), { i in self.Step("page") { self.recipe.Look = i - 1 } }),
            ("GLASS", Engine.MistNames[min(recipe.Mist, Engine.MistNames.count - 1)], recipe.Mist, Engine.MistNames.count, GColor(61, 232, 224), { i in self.Step("glass\(i % 4)") { self.recipe.Mist = i } }),
            ("STYLE", Engine.FxNames[min(recipe.Fx, Engine.FxNames.count - 1)], recipe.Fx, Engine.FxNames.count, GColor(255, 94, 196), { i in self.Step("bit\(i % 5)") { self.recipe.Fx = i } }),
            ("STAMP", Engine.MarkNames[min(recipe.Mark, Engine.MarkNames.count - 1)], recipe.Mark, Engine.MarkNames.count, GColor(74, 168, 255), { i in self.Step("stamp\(i % 5)") { self.recipe.Mark = i } })]
        for (i, k) in ks.enumerated() {
            let cx = la.minX + cw * (CGFloat(i) + 0.5), top = r.minY + (r.height - d - S(17)) / 2 - S(2)
            let c = CGPoint(cx, top + d / 2)
            let frac = k.3 > 1 ? CGFloat(k.2) / CGFloat(k.3 - 1) : 0
            DrawKnob(g, c, d, k.0, k.1, frac, k.2 > 0, k.4)
            NamePill(g, cx, top + d + S(2), "\(i + 1) \(k.0)", k.2 > 0 ? k.4 : GColor(200, 200, 200), cw - S(4))
            let count = k.3, cur = k.2, set = k.5
            hits.append(Hit(CGRect(cx - d / 2, c.y - d / 2, d, d), click: { if self.source == nil { return }; set((cur + 1) % count) },
                            right: { if self.source == nil { return }; set((cur + count - 1) % count) }))
        }

        // the photo picker
        let pk = CGRect(gk.maxX + S(14), r.minY + S(6), la.minX - S(10) - (gk.maxX + S(14)), r.height - S(12))
        guard pk.width > S(60) else { return }
        let prad = S(14), pp = RoundPath(pk, prad)
        Bezel(g, pk, prad)
        let pin = pk.insetBy(dx: S(3), dy: S(3))
        g.fillPath(GColor(2, 2, 2), RoundPath(pin, prad - S(3)))
        Glass(g, pp)
        let head = "PHOTOS \(sel + 1) / \(files.count)"
        Dots.draw(g, head, pin.minX + S(10), pin.minY + S(7), 1, GColor(160, 160, 160))
        let list = CGRect(pin.minX + S(8), pin.minY + S(20), pin.width - S(16), pin.height - S(27))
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
            Dots.center(g, "NO PHOTOS • GALLERY → IMPORT", list, 1, GColor(150, 150, 150))
        }
        g.restore()
        Shine(g, pk, pp, 40)
    }

    /// Keeps the photo being edited in the picker's view.
    func OscShowSel() {
        guard oscillo, sel >= 0 else { return }
        let rowH = S(98) - S(12) - S(6) - S(27), tw = (rowH * 1.25).rounded() + S(7)
        let want = CGFloat(sel) * tw
        let visible = stripRect.width - S(82) - S(14) - S(86) * 4 - S(40)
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
