import SwiftUI

struct EHit {
    enum Kind {
        case key(() -> Void)
        case slider(EditParam, String, CGFloat)      // parameter, where its value lives, length of the line
        case curve(CGFloat, CGFloat)                 // height of the graph, free room left and right of it
        case wheel(Int, CGFloat)                     // zone, reach of the marker
    }
    let rect: CGRect
    let kind: Kind
}

/// Lays out (and draws) the adjusters of the chosen tool: what is where, for drawing and for the finger.
struct EPanel {
    static let headH: CGFloat = 20 * EPix.q
    static let chips: [Color] = [Color(red: 1, green: 0.30, blue: 0.24), Color(red: 1, green: 0.54, blue: 0.12), Color(red: 1, green: 0.82, blue: 0.23), Color(red: 0.24, green: 1, blue: 0.48),
                                 Color(red: 0.24, green: 0.91, blue: 0.88), Color(red: 0.29, green: 0.66, blue: 1), Color(red: 0.66, green: 0.48, blue: 1), Color(red: 1, green: 0.37, blue: 0.77)]
    let m: EditModel
    let land: Bool
    let W: CGFloat
    let C: Int
    let row: Int                                     // dots per slider row
    var head: EPix, body: EPix
    var headHits: [EHit] = [], hits: [EHit] = []
    var plates: [CGRect] = []
    var discs: [(zone: Int, rect: CGRect)] = []
    var y = 0                                        // dots used so far
    var thumbsTop: CGFloat? = nil
    private let skin: ESkin
    private var nameW = 0
    private let Q = EPix.q

    var contentH: CGFloat { CGFloat(y) * Q }

    init(_ m: EditModel, width: CGFloat, height: CGFloat, land: Bool) {
        self.m = m; self.land = land; W = width
        skin = ESkin(m.ground)
        C = Int(width / EPix.q); row = land ? 18 : 16
        head = EPix(C, 20, skin)
        body = EPix(C, 260, skin)
        head.run = m.glitch; body.run = m.glitch
        switch m.page {
        case .note(let s): body.text(s, 0, 4, EPix.on); y = 16
        case .save:
            histogram()
            body.text("SAVE", 0, 3, EPix.on); body.text("ORIGINAL IS KEPT EITHER WAY", 0, 14, EPix.mid); y = 28
            flow([("SAVE COPY", true, { [m] in m.save(replace: false) }), ("REPLACE", false, { [m] in m.save(replace: true) }),
                  ("EXPORT", false, { [m] in m.export() }), ("+ PRESET", false, { [m] in m.addPreset() }), ("CANCEL", false, { [m] in m.page = .tools; Sounds.shared.safe("unfold") })])
        case .leave:
            body.text("LEAVE WITHOUT SAVING?", 0, 3, EPix.on); y = 16
            flow([("KEEP EDITING", true, { [m] in m.stay() }), ("SAVE", false, { [m] in m.page = .save; Sounds.shared.safe("ask") }), ("DISCARD", false, { [m] in m.discard() })])
        case .tools:
            if m.group == .mask { maskHeader() } else {
                if m.group != .curve { histogram() }
                header()
            }
            tools(height - Self.headH)
        }
    }

    // MARK: pieces

    private mutating func histogram() {
        for (i, v) in m.hist.enumerated() {
            let t = Int((v * 14).rounded())
            for j in 0..<max(1, t) { head.set(i, 16 - j, t == 0 ? EPix.low : (j == t - 1 ? EPix.on : EPix.mid)) }
        }
    }

    private mutating func header() {
        var right = C
        func add(_ p: inout EPanel, _ s: String, _ solid: Bool, _ go: @escaping () -> Void) {
            let w = EPix.w(s) + 14, x = right - w
            if solid { p.head.pill(x, 1, w, 15) } else { p.head.ring(x, 1, w, 15, EPix.mid) }
            p.head.text(s, x + 7, 5, solid ? EPix.none : EPix.on)
            p.headHits.append(EHit(rect: CGRect(x: CGFloat(x) * EPix.q - 4, y: -14, width: CGFloat(w) * EPix.q + (right == p.C ? 20 : 8), height: 46), kind: .key(go)))
            right = x - 5
        }
        let m = self.m
        if m.group == .preset {
            add(&self, "RESET ALL", false) { m.resetGroup() }
        } else if m.group == .gallery {
            add(&self, "+ PHOTOS", false) { m.choose() }                    // a photo that is not in the gallery yet
        } else { add(&self, "RESET", false) { m.resetGroup() } }
        switch m.group {
        case .light:
            add(&self, "AUTO", true) { m.auto() }
            add(&self, "CLIP", m.clipView) { m.toggleClip() }
        case .grade:
            add(&self, "PRO", m.gradePro) { m.togglePro() }
        case .curve:
            add(&self, "DONE", true) { m.group = .light; m.runGlitch("menu0"); Haptics.tick(); m.refresh() }
            let md = m.mode[.curve] ?? 0
            add(&self, m.recipe.isFree(md) ? "5 POINTS" : "FREE", m.recipe.isFree(md)) { m.toggleFree(md) }
        case .crop:
            add(&self, "FLIP", false) { m.step("flip") { $0.mirror() } }
            if C > 200 { add(&self, "ROTATE", false) { m.step("rotate") { $0.turn() } } }
        default: break
        }
    }

    private mutating func slider(_ p: EditParam, _ key: String, name: Int? = nil) {
        let v = m.recipe[key, p.def], o = y + row / 2
        var x = 0
        let tint: UInt8 = p.hue.map { body.ink(Self.chips[$0]) } ?? EPix.on
        if p.hue != nil {
            for j in 0..<5 { for i in 0..<5 where !((i == 0 || i == 4) && (j == 0 || j == 4)) { body.set(i, o - 2 + j, tint) } }
            x = 8
        }
        let moved = v != p.def
        body.text(p.name, x, o - 3, moved ? EPix.on : EPix.mid)
        let s = p.text(v)
        body.text(s, C - EPix.w(s), o - 3, moved ? EPix.hi : EPix.mid)
        let x0 = name ?? nameW
        var x1 = C - 37
        x1 -= (x1 - x0) % 2
        let n = max(2, x1 - x0)
        let pos = x0 + Int((Double(v - p.lo) / Double(p.hi - p.lo) * Double(n)).rounded())
        let zero = p.lo < 0 ? x0 + n / 2 : x0
        for k in x0...(x0 + n) { body.set(k, o, moved && k >= min(pos, zero) && k <= max(pos, zero) ? tint : EPix.low) }
        if p.lo < 0 { body.set(zero, o - 2, EPix.low); body.set(zero, o + 2, EPix.low) }
        for k in [-2, -1, 1, 2] { body.set(pos + k, o, EPix.none) }
        for j in -5...5 { body.set(pos, o + j, EPix.hi) }
        hits.append(EHit(rect: CGRect(x: 0, y: CGFloat(y) * Q, width: W, height: CGFloat(row) * Q), kind: .slider(p, key, CGFloat(n) * Q)))
        y += row
    }

    private mutating func tabs(_ names: [String], _ cur: Int, _ go: @escaping (Int) -> Void) {
        let ws = names.map { EPix.w($0) }
        let extra = max(4, (C - ws.reduce(0, +)) / names.count)
        var x = 0
        for (i, n) in names.enumerated() {
            let w = ws[i] + extra
            if i == cur { body.pill(x, y, w - 1, 13) } else { body.ring(x, y, w - 1, 13, EPix.low) }
            body.text(n, x + (w - 1 - ws[i]) / 2, y + 3, i == cur ? EPix.none : EPix.on)
            hits.append(EHit(rect: CGRect(x: CGFloat(x) * Q, y: CGFloat(y) * Q - 5, width: CGFloat(w) * Q, height: 30), kind: .key { go(i) }))
            x += w
        }
        y += 18
    }

    private mutating func flow(_ keys: [(String, Bool, () -> Void)]) {
        var x = 0
        for (n, sel, go) in keys {
            let w = EPix.w(n) + 11
            if x + w > C { x = 0; y += 19 }
            if sel { body.pill(x, y, w, 13) } else { body.ring(x, y, w, 13, EPix.low) }
            body.text(n, x + (w - EPix.w(n)) / 2, y + 3, sel ? EPix.none : EPix.on)
            hits.append(EHit(rect: CGRect(x: CGFloat(x) * Q - 3, y: CGFloat(y) * Q - 4, width: CGFloat(w) * Q + 6, height: 28), kind: .key(go)))
            x += w + 4
        }
        y += 17
    }

    private mutating func tools(_ room: CGFloat) {
        let m = self.m, g = m.group, ps = g.params
        nameW = (ps.map { EPix.w($0.name) }.max() ?? 0) + (g == .mix ? 15 : 7)
        switch g {
        case .curve: curve(room)
        case .grade: grade()
        case .mix:
            tabs(g.modes, m.mode[g] ?? 0) { m.mode[g] = $0; m.runGlitch("tab\($0)"); Haptics.tick() }
            for p in ps { slider(p, m.key(p)) }
        case .look:
            slider(ps[0], ps[0].key)
            thumbsTop = CGFloat(y) * Q + 3
        case .gallery:
            tabs(g.modes, m.mode[g] ?? 0) { m.mode[g] = $0; m.runGlitch("tab\($0)"); Haptics.tick() }
            thumbsTop = CGFloat(y) * Q + 3
        case .filter:
            slider(ps[0], ps[0].key); y += 2
            flow(Mist.names.enumerated().map { i, n in (n, m.recipe.mist == i, { m.step("glass\(i % 4)") { $0.mist = i } }) })
        case .fx:
            slider(ps[0], ps[0].key); y += 2
            flow(CameraModel.fxNames.enumerated().map { i, n in (n, m.recipe.fx == i, { m.step("bit\(i % 5)") { $0.fx = i } }) })
        case .mark:
            slider(ps[0], ps[0].key); y += 2
            flow(WatermarkStyle.allCases.map { s in (s.label, m.recipe.mark == s.rawValue, { m.step("stamp\(s.rawValue % 5)") { $0.mark = s.rawValue } }) })
            if m.recipe.mark >= WatermarkStyle.steel.rawValue {
                y += 4
                let cur = EditModel.markTheme(m.recipe)
                flow(WatermarkTheme.allCases.map { t in (t.label, cur == t, { m.step("stamp\(t.rawValue % 5)") { $0["MKT", -1] = t.rawValue } }) })
            }
        case .crop:
            slider(ps[0], ps[0].key); y += 2
            var keys: [(String, Bool, () -> Void)] = []
            if C <= 200 { keys.append(("ROTATE", false, { m.step("rotate") { $0.turn() } })) }
            let free = m.recipe.fw != nil, held = m.recipe.lock == true
            keys.append(("FREE", free && !held, { m.looseCrop(lock: false) }))
            keys.append(("LOCK", free && held, { m.looseCrop(lock: true) }))
            for (i, r) in EditRecipe.ratios.enumerated() {
                keys.append((r.0, !free && m.recipe.ratio == i, { m.step("ratio\(i % 5)") { $0.squareUp(); $0.ratio = i } }))
            }
            flow(keys)
        case .mask: maskTools()
        case .preset:
            y += 2
            var keys: [(String, Bool, () -> Void)] = [("+ NEW", false, { m.addPreset() }), ("COPY", false, { m.copyEdit() }), ("PASTE", false, { m.pasteEdit() })]
            if m.presetSel != nil { keys.append(("DELETE", false, { m.removePreset() })) }
            flow(keys)
            if !m.presets.isEmpty { y += 2; flow(m.presets.indices.map { i in ("MY \(i + 1)", m.presetSel == i, { m.usePreset(i) }) }) }
        default:
            for p in ps { slider(p, m.key(p)) }
        }
    }

    // MARK: masks

    /// A kind of mask as a small gradient of dots. `fine`: brightness, otherwise lit or not.
    private static func strength(_ k: EditMask.Kind, _ x: Double, _ y: Double) -> Double {
        func s(_ t: Double) -> Double { let q = max(0, min(1, t)); return q * q * (3 - 2 * q) }
        switch k {
        case .linear: return s((y + 0.75) / 1.5)
        case .radial: return s((1 - hypot(x / 0.82, y / 0.92)) / 0.75)
        case .cone:
            let a = abs(atan2(x, y + 1.05)), r = hypot(x, y + 1.05)
            return s((1 - a / 0.62) / 0.6) * s((1 - r / 2.15) / 0.35)
        case .brush: return abs(x) < 0.9 ? s((1 - abs(y - sin(x * 3.2) * 0.38) / 0.42) / 0.6) : 0
        case .band: return s((1 - abs(y) / 0.42) / 0.55)
        case .lasso:
            // a star-like ring drawn freehand
            let a = atan2(y, x), r = hypot(x / 0.95, y / 0.85), edge = 0.62 + 0.16 * sin(a * 3) + 0.06 * cos(a * 5)
            return s((edge - r) / 0.12 + 0.5)
        case .person:
            let head = s((1 - hypot(x, (y + 0.42) * 0.95) / 0.36) / 0.25), chest = s((1 - hypot(x / 0.78, (y - 0.98) / 0.9)) / 0.2)
            return max(head, chest)
        }
    }

    private mutating func maskHeader() {
        let m = self.m, list = m.recipe.masks ?? []
        guard !list.isEmpty else { head.text("NEW MASK", 0, 5, EPix.on); return }
        let show = EPix.w("SHOW") + 12, room = C - show - 6
        let w = min(23, room / (list.count + 1) - 3)
        var x = 0
        func chip(_ on: Bool, _ p: inout EPanel, _ go: @escaping () -> Void) {
            if on { p.head.pill(x, 1, w, 17) } else { p.head.ring(x, 1, w, 17, EPix.low) }
            p.headHits.append(EHit(rect: CGRect(x: CGFloat(x) * EPix.q - 2, y: -14, width: CGFloat(w) * EPix.q + 4, height: 46), kind: .key(go)))
        }
        for (i, k) in list.enumerated() {
            let on = i == m.maskSel && !m.maskPick
            chip(on, &self) { m.chooseMask(i) }
            let side = min(13, w - 4), ox = x + (w - side) / 2
            for j in 0..<side { for q in 0..<side {
                let px: Double = Double(q) / Double(side - 1) * 2 - 1, py: Double = Double(j) / Double(side - 1) * 2 - 1
                let a = Self.strength(k.kind, px, py)
                if a > 0.62 || (a > 0.22 && (q + j) % 2 == 0) { head.set(ox + q, 3 + j + (13 - side) / 2, on ? EPix.none : EPix.on) }
            } }
            x += w + 3
        }
        let on = m.maskPick
        chip(on, &self) { m.newMask() }
        for i in -3...3 { head.set(x + w / 2 + i, 9, on ? EPix.none : EPix.on); head.set(x + w / 2, 9 + i, on ? EPix.none : EPix.on) }
        let sx = C - show
        if m.maskShow { head.pill(sx, 2, show, 15) } else { head.ring(sx, 2, show, 15, EPix.mid) }
        head.text("SHOW", sx + 6, 6, m.maskShow ? EPix.none : EPix.on)
        headHits.append(EHit(rect: CGRect(x: CGFloat(sx) * EPix.q - 4, y: -14, width: CGFloat(show) * EPix.q + 22, height: 46), kind: .key {
            m.maskShow.toggle(); Haptics.tick(); Sounds.shared.safe(m.maskShow ? "before" : "after")
        }))
    }

    private mutating func maskTools() {
        let m = self.m
        guard let k = m.mask, !m.maskPick else { pickMask(); return }
        y += 2
        tabs(EditMask.tabs, m.maskTab) { m.maskTab = $0; m.runGlitch("tab\($0)"); Haptics.tick() }
        // a joined mask (ADD / SUBTRACT / INTERSECT) has its own shape, but the light, colour and detail of the mask it joins
        let head = m.maskTab == 0 ? m.maskSel : m.maskHead(m.maskSel)
        let ps = EditMask.sliders(m.maskTab, k, head)
        nameW = (ps.map { EPix.w($0.name) }.max() ?? 0) + 7
        if head != m.maskSel { body.text("SETTINGS OF MASK \(head + 1) (JOINED)", 0, y + 2, EPix.mid); y += 12 }
        for p in ps { slider(p, p.key) }
        guard m.maskTab == 0 else { return }
        y += 3
        let i = m.maskSel
        var keys: [(String, Bool, () -> Void)] = []
        keys.append(("RANGE: " + EditMask.ranges[k.rangeMode], k.rangeMode != 0, { m.step("tab\((k.rangeMode + 1) % 3)") { r in
            guard var n = r.masks?[i] else { return }
            let o = (n.rangeMode + 1) % 3; n.rg = o == 0 ? nil : o; r.masks?[i] = n } }))
        if k.kind == .lasso {
            if m.lassoOpen { keys.append(("CLOSE", true, { m.closeLasso() })) }
            keys.append(("SNAP", m.lassoSnap, { m.lassoSnap.toggle(); Haptics.tick(); Sounds.shared.safe(m.lassoSnap ? "unfold" : "fold") }))
        }
        keys += [("INVERT", k.inv, { m.step("flip") { $0.masks?[i].inv.toggle() } }),
                 ("JOIN: " + EditMask.ops[k.join], k.join != 0, { m.cycleJoin() }),
                 ("DOTS: " + EditModel.inkNames[max(0, min(3, m.maskInk))], false, { m.maskInk = (m.maskInk + 1) % 4; m.maskShow = true; Haptics.tick() }),
                 ("COPY", false, { m.copyMask() }), ("DELETE", false, { m.deleteMask() })]
        flow(keys)
        if k.kind == .lasso {
            y += 2
            body.text(m.lassoOpen ? (m.lassoSnap ? "TAP POINTS • SNAPS TO EDGES • TAP THE FIRST TO CLOSE" : "TAP POINTS • TAP THE FIRST TO CLOSE") : "DRAG THE CORNERS OR THE MIDDLE", 0, y + 2, EPix.mid); y += 12
        }
    }

    private mutating func pickMask() {
        let m = self.m, kinds = EditMask.Kind.shown, cols = land ? 4 : 4
        let cw = C / cols, w = cw - 5, h = land ? 42 : 44
        var shades: [UInt8] = []
        for s in 1...8 { let o: Double = 0.16 + Double(s) / 8 * 0.84; shades.append(body.ink(skin.on.opacity(o))) }
        for (n, k) in kinds.enumerated() {
            let x0 = (n % cols) * cw, y0 = 5 + (n / cols) * (h + 20), armed = m.maskArm == k, half = Double(h - 3) / 2
            for j in 0..<(h - 2) { for i in 0..<(w - 4) {
                let px: Double = (Double(i) - Double(w - 5) / 2) / half, py: Double = (Double(j) - half) / half
                let a = Self.strength(k, px, py)
                if a > 0.05 { body.set(x0 + 2 + i, y0 + j, shades[max(0, min(7, Int((a * 8).rounded(.up)) - 1))]) }
            } }
            if armed {
                for i in 0..<w { body.set(x0 + i, y0 - 4, EPix.on); body.set(x0 + i, y0 + h + 13, EPix.on) }
                for j in -3..<(h + 13) { body.set(x0, y0 + j, EPix.on); body.set(x0 + w - 1, y0 + j, EPix.on) }
            }
            body.text(k.name, x0 + (w - EPix.w(k.name)) / 2, y0 + h + 3, armed ? EPix.on : EPix.mid)
            hits.append(EHit(rect: CGRect(x: CGFloat(x0) * Q - 2, y: CGFloat(y0 - 5) * Q, width: CGFloat(cw) * Q, height: CGFloat(h + 20) * Q), kind: .key { m.armMask(k) }))
        }
        y = 5 + ((kinds.count + cols - 1) / cols) * (h + 20)
    }

    // MARK: curve

    private mutating func curve(_ room: CGFloat) {
        let m = self.m, md = m.mode[.curve] ?? 0
        tabs(EditGroup.curve.modes, md) { m.mode[.curve] = $0; m.runGlitch("tab\($0)"); Haptics.tick() }
        let rows = max(60, Int((room / Q).rounded(.down)) - y - 3 - 20 - row - 2), n = C, top = y
        // the line keeps clear of the edges, so a finger can land all round the first and the last point
        let mx = 14, my = 9, pw = n - mx * 2, ph = rows - my * 2, left = mx, up = top + my
        let graph = CGRect(x: 0, y: CGFloat(top) * Q, width: CGFloat(n) * Q, height: CGFloat(rows) * Q)
        plates.append(graph)
        hits.append(EHit(rect: graph, kind: .curve(CGFloat(ph) * Q, CGFloat(mx) * Q)))
        let grid = body.ink(Color(white: 0.29)), haze = body.ink(Color(white: 0.19)), edge = body.ink(Color(white: 0.30))
        // how the light is spread, behind the line
        let h = m.hist
        for x in 0..<pw {
            let b = Double(x) / Double(pw - 1) * 47, i = Int(b), z = Float(b - Double(i))
            let v = h[i] * (1 - z) + h[min(47, i + 1)] * z, t = Int(v * Float(ph) * 0.8)
            if x % 2 == 0 { for j in stride(from: 2, to: max(2, t), by: 2) { body.set(left + x, up + ph - 1 - j, haze) } }
            body.set(left + x, up + ph - 1 - t, edge)
        }
        for i in 0...4 {
            let gx = left + i * (pw - 1) / 4, gy = up + i * (ph - 1) / 4
            for j in stride(from: 0, to: ph, by: 4) { body.set(gx, up + j, grid) }
            for j in stride(from: 0, to: pw, by: 4) { body.set(left + j, gy, grid) }
        }
        let line: Color = [skin.led, Self.chips[0], Self.chips[3], Self.chips[5]][md]
        let shades = (1...5).map { body.ink(line.opacity(Double($0) / 5)) }
        let pts = m.recipe.curve(md), top0 = Double(ph - 1), free = m.recipe.isFree(md), fin = m.recipe.freeInput(md)
        func at(_ u: Double) -> Double {
            let x = Float(max(0, min(1, u)))
            return (1 - Double(free ? bc_edit_curve_free(fin, x) : bc_edit_curve(pts, x))) * top0
        }
        // every dot is lit by how close it sits to the true curve, so no steps show
        let e = 1 / Double(pw - 1)
        for x in 0..<pw {
            let u = Double(x) * e, v = at(u), slope = (at(u + e) - at(u - e)) / (min(1, u + e) - max(0, u - e)) * e
            let k = (1 + slope * slope).squareRoot(), reach = Int((2.2 * k).rounded(.up))
            for r in max(-3, Int(v) - reach)...min(ph + 2, Int(v) + 1 + reach) {
                let a = Int((max(0, min(1, 1.75 - abs(Double(r) - v) / k)) * 5).rounded())
                if a > 0 { body.set(left + x, up + r, shades[a - 1]) }
            }
        }
        let white = body.ink(Color(white: 0.96))
        // FREE: the points where they are (tap the graph to add one, drag to move, tap twice to take it away)
        var spots: [(Int, Int, Bool)] = []
        let wide = Double(pw - 1), sel = m.freeSel, pick = m.point
        if free {
            for (k, q) in m.recipe.freePoints(md).enumerated() {
                let sx: Int = left + Int((Double(q.x) * wide).rounded())
                let sy: Int = my + Int(((1 - Double(q.y)) * top0).rounded())
                spots.append((sx, sy, k == sel))
            }
        } else {
            for i in 0..<5 {
                let sx: Int = left + i * (pw - 1) / 4
                let sy: Int = my + Int(at(Double(i) / 4).rounded())
                spots.append((sx, sy, i == pick))
            }
        }
        for (cx, cy, on) in spots {
            let R = on ? 7 : 4
            for dy in -(R + 2)...(R + 2) { for dx in -(R + 2)...(R + 2) {
                let z = Double(dx * dx + dy * dy).squareRoot(), px = cx + dx, py = cy + dy
                if px < 0 || py < 0 || px >= n || py >= rows || z > Double(R) + 1.4 { continue }
                let ink: UInt8 = z > Double(R) + 0.4 ? EPix.none : (on ? (z > Double(R) - 1.6 || z < 2.3 ? white : EPix.none) : shades[4])
                body.set(px, top + py, ink)
            } }
        }
        y += rows + 3
        if free {
            // FREE: where the chosen point is, in numbers; and how to use it
            let q = m.recipe.freePoints(md), k = min(max(0, m.freeSel), max(0, q.count - 1))
            let t = q.isEmpty ? "" : "POINT \(k + 1)/\(q.count)   IN \(Int((q[k].x * 255).rounded()))   OUT \(Int((q[k].y * 255).rounded()))"
            body.text(t, 0, y + 2, EPix.on)
            body.text("TAP TO ADD · DRAG TO MOVE · TAP TWICE TO REMOVE", 0, y + 12, EPix.mid)
            y += 22
            return
        }
        // the five points
        for i in 0..<5 {
            let x = i * C / 5, w = (i + 1) * C / 5 - x - 1, sel = i == m.point, v = Int(pts[i]), nm = EditParam.points[i], s = (v > 0 ? "+" : "") + "\(v)"
            if sel { body.pill(x, y, w, 20) }
            let ink: UInt8 = sel ? EPix.none : (v != 0 ? EPix.on : EPix.mid)
            body.text(nm, x + (w - EPix.w(nm)) / 2, y + 2, ink); body.text(s, x + (w - EPix.w(s)) / 2, y + 11, ink)
            hits.append(EHit(rect: CGRect(x: CGFloat(x) * Q, y: CGFloat(y) * Q, width: CGFloat(w) * Q, height: 30), kind: .key { m.point = i; Haptics.tick(); Sounds.shared.safe("point\(i)") }))
        }
        y += 20
        let p = EditGroup.curve.params[m.point]
        slider(p, m.key(p), name: EPix.w("SHADOW") + 7)
    }

    // MARK: grading

    private mutating func grade() {
        let m = self.m, cur = m.gradeZone, pro = m.gradePro
        let d: CGFloat = land ? 82 : 98, gap = (W - d * 3) / 2
        // normal: SHADOW / MID / HIGH in one row; PRO: GLOBAL on top, then the six zones dark → bright
        let names: [String] = pro ? (land ? ["GLOBAL", "BLACK", "DARK", "SHADOW", "LIGHT", "HIGH", "SPEC"] : ["GLOBAL", "BLACK", "DARK", "SHADOW", "LIGHT", "HIGHLIGHT", "SPECULAR"])
                                  : (land ? ["SHADOW", "MID", "HIGH"] : ["SHADOW", "MIDTONE", "HIGHLIGHT"])
        let zones: [Int] = pro ? Array(3...9) : [0, 1, 2]
        let rowRows = Int((d / Q).rounded(.up)) + 16
        for (k, z) in zones.enumerated() {
            let col = pro ? (k == 0 ? 1 : (k - 1) % 3) : k, row = pro ? (k == 0 ? 0 : 1 + (k - 1) / 3) : 0
            let r = CGRect(x: CGFloat(col) * (d + gap), y: CGFloat(row * rowRows) * Q + 4.5, width: d, height: d)
            discs.append((z, r))
            hits.append(EHit(rect: r.insetBy(dx: -4, dy: 0), kind: .wheel(z, d / CGFloat(EWheel.n) * (CGFloat(EWheel.n - 1) / 2 - 5))))
            let w = EPix.w(names[k]), x = max(0, min(C - w, Int((r.midX / Q).rounded()) - w / 2))
            body.text(names[k], x, row * rowRows + Int((d / Q).rounded(.up)) + 6, z == cur ? EPix.on : EPix.mid)
        }
        y = (pro ? 3 : 1) * rowRows
        for p in EditGroup.grade.params { slider(p, m.key(p)) }
    }

    // MARK: draw

    func draw(_ ctx: GraphicsContext, _ size: CGSize, scroll: CGFloat) {
        head.draw(ctx)
        var c = ctx
        c.clip(to: Path(CGRect(x: -4, y: Self.headH, width: size.width + 8, height: size.height - Self.headH)))
        c.translateBy(x: 0, y: Self.headH - scroll)
        for p in plates { c.fill(Path(roundedRect: p, cornerRadius: 6), with: .color(Color(white: 0.024))) }
        for d in discs { c.draw(EWheel.disc(d.rect.width), in: d.rect); marker(c, d.zone, d.rect) }
        body.draw(c)
    }

    private func marker(_ c: GraphicsContext, _ z: Int, _ r: CGRect) {
        let q = r.width / CGFloat(EWheel.n), R = Double(EWheel.n - 1) / 2
        let sat = Double(m.recipe["\(z)GS"]) / 100, hue = Double(m.recipe["\(z)GH"]) / 360
        let mx = Int((R + cos(hue * 2 * .pi) * (R - 5) * sat).rounded()), my = Int((R - sin(hue * 2 * .pi) * (R - 5) * sat).rounded())
        func dot(_ x: Int, _ y: Int, _ col: Color) {
            let k = q * 0.5
            c.fill(Path(ellipseIn: CGRect(x: r.minX + (CGFloat(x) + 0.5) * q - k, y: r.minY + (CGFloat(y) + 0.5) * q - k, width: k * 2, height: k * 2)), with: .color(col))
        }
        if m.gradeZone == z {                                          // ring round the chosen wheel
            var p = Path()
            for y in 0..<EWheel.n { for x in 0..<EWheel.n {
                let d = hypot(Double(x) - R, Double(y) - R)
                if d <= R + 0.35, d > R - 0.65 { p.addEllipse(in: CGRect(x: r.minX + (CGFloat(x) + 0.05) * q, y: r.minY + (CGFloat(y) + 0.05) * q, width: q * 0.9, height: q * 0.9)) }
            } }
            c.fill(p, with: .color(Color(white: 0.96)))
        }
        c.fill(Path(ellipseIn: CGRect(x: r.minX + (CGFloat(mx) - 4) * q, y: r.minY + (CGFloat(my) - 4) * q, width: q * 9, height: q * 9)), with: .color(Color(white: 0.016)))
        let inner = sat > 0 ? Color(uiColor: EWheel.tone(hue, 1)) : Color(white: 0.07)
        for dy in -4...4 { for dx in -4...4 {
            let d = Double(dx * dx + dy * dy).squareRoot()
            if d <= 2 { dot(mx + dx, my + dy, inner) } else if d <= 3.2 { dot(mx + dx, my + dy, .white) }
        } }
    }
}

/// What the finger is doing.
final class EFinger {
    var hit: EHit?
    var down = false
    var axis = 0                // 0 not decided · 1 changes the value · 2 scrolls
    var v0 = 0, a0 = 0
    var scroll0: CGFloat = 0
    var acc = 0.0, lastW: CGFloat = 0     // FINE: the value moved so far, and where the finger was (sideways)
    var fine = 1                          // 1, 2, 4 or 10: how much finer than normal right now
    var freeIdx = -1, freeStart = CGPoint.zero, free0 = CGPoint.zero      // FREE curve: the point held, where it was, where the finger landed
    var kept = false            // undo step stored for this movement
    private var tapKey = "", tapAt = Date.distantPast

    func reset() { if axis == 1 { Feel.shared.release() }; hit = nil; down = false; axis = 0; kept = false; acc = 0; lastW = 0; fine = 1 }
    func isDouble(_ k: String) -> Bool {
        let d = k == tapKey && Date().timeIntervalSince(tapAt) < 0.4
        tapKey = d ? "" : k; tapAt = Date()
        return d
    }
}

struct EditPanelView: View {
    @ObservedObject var m: EditModel
    let size: CGSize
    let land: Bool
    @State private var scroll: CGFloat = 0
    @State private var f = EFinger()
    @GestureState private var touching = false

    var body: some View {
        let p = EPanel(m, width: size.width, height: size.height, land: land)
        let room = size.height - EPanel.headH
        let maxScroll = p.thumbsTop == nil ? max(0, p.contentH - room) : 0
        let s = min(scroll, maxScroll)
        ZStack(alignment: .topLeading) {
            Canvas { ctx, sz in p.draw(ctx, sz, scroll: s) }
                .frame(width: size.width, height: size.height)
                .contentShape(Path(CGRect(x: m.group == .curve ? -11 : (land ? -2 : 0), y: land ? -14 : -4, width: size.width + (land ? 20 : 12) + (m.group == .curve ? 11 : 0), height: size.height + (land ? 14 : 4))))       // never over the photo
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($touching) { _, st, _ in st = true }
                    .onChanged { v in move(v, p, s, maxScroll) }
                    .onEnded { v in lift(v); f.reset(); m.fineNote = nil; if m.maskHold { m.maskHold = false } })
            if let t = m.fineNote {
                Text(t).font(Theme.dot(10)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.85)))
                    .frame(width: size.width, alignment: .trailing).offset(y: -2).allowsHitTesting(false)
            }
            if let t = p.thumbsTop, m.group == .gallery { GalleryStrip(m: m, land: land).frame(width: size.width + 8, height: max(0, room - t)).offset(x: -4, y: EPanel.headH + t) }
            else if let t = p.thumbsTop { ThumbStrip(m: m, land: land).frame(width: size.width + 8, height: max(0, room - t)).offset(x: -4, y: EPanel.headH + t) }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onChange(of: m.group) { scroll = 0 }
        .onChange(of: touching) { _, on in if !on { DispatchQueue.main.async { if !touching { f.reset(); if m.maskHold { m.maskHold = false } } } } }
    }

    /// The further from the middle and the faster, the heavier.
    private func weight(_ away: Double, _ speed: Double) -> Double { 0.34 + 0.46 * min(1, away) + min(0.2, speed * 8) }

    private func keep() { if !f.kept { f.kept = true; m.checkpoint() } }

    private func move(_ v: DragGesture.Value, _ p: EPanel, _ s: CGFloat, _ maxScroll: CGFloat) {
        if !f.down {
            f.down = true; f.scroll0 = s
            let at = v.startLocation
            if at.y < EPanel.headH { f.hit = p.headHits.last { $0.rect.contains(at) } }
            else { let q = CGPoint(x: at.x, y: at.y - EPanel.headH + s); f.hit = p.hits.last { $0.rect.contains(q) } ?? p.hits.last { $0.rect.insetBy(dx: -18, dy: -3).contains(q) } }        // a little beside it counts too
            switch f.hit?.kind {
            case .slider(let pr, let k, _):
                f.v0 = m.recipe[k, pr.def]
                if k.hasSuffix(":EDGE") || k.hasSuffix(":SIZE") { m.maskHold = true }
            case .curve(let h, let side):
                let md = m.mode[.curve] ?? 0
                if m.recipe.isFree(md), let hit = f.hit {
                    // the point under the finger (in the plot's own 0…1), or none: then a tap adds one
                    let q = CGPoint(x: at.x, y: at.y - EPanel.headH + s), plotTop = hit.rect.minY + (hit.rect.height - h) / 2
                    let u = (q.x - side) / max(1, size.width - side * 2), w = 1 - (q.y - plotTop) / max(1, h)
                    f.free0 = CGPoint(x: u, y: w)
                    let pts = m.recipe.freePoints(md)
                    let near = pts.enumerated().min { hypot(($0.element.x - u) * (size.width - side * 2), ($0.element.y - w) * h) < hypot(($1.element.x - u) * (size.width - side * 2), ($1.element.y - w) * h) }
                    if let near, hypot((near.element.x - u) * (size.width - side * 2), (near.element.y - w) * h) < 26 {
                        f.freeIdx = near.offset; f.freeStart = near.element
                        if m.freeSel != near.offset { m.freeSel = near.offset; Haptics.tick(); Sounds.shared.safe("point\(near.offset % 5)") }
                    } else { f.freeIdx = -1 }
                } else {
                    let i = max(0, min(4, Int(((v.startLocation.x - side) / max(1, size.width - side * 2) * 4).rounded())))
                    if m.point != i { m.point = i; Haptics.tick(); Sounds.shared.safe("point\(i)") }
                    f.v0 = m.recipe[m.key(EditGroup.curve.params[i])]
                }
            case .wheel(let z, _):
                if m.gradeZone != z { m.mode[.grade] = z; Haptics.tick(); Sounds.shared.safe("ball\(z % 3)") }
                f.v0 = m.recipe["\(z)GS"]; f.a0 = m.recipe["\(z)GH"]
            default: break
            }
        }
        let d = v.translation
        if f.axis == 0 {
            guard hypot(d.width, d.height) > 5 else { return }
            switch f.hit?.kind {
            case .curve, .wheel: f.axis = 1
            case .slider: f.axis = abs(d.width) >= abs(d.height) ? 1 : 2
            default: f.axis = 2
            }
        }
        if f.axis == 2 { if maxScroll > 0 { scroll = max(0, min(maxScroll, f.scroll0 - d.height)) }; return }
        switch f.hit?.kind {
        case .slider(let pr, let k, let len):
            // FINE: the further the finger moves off the bar (up or down), the finer it goes: 1/2, 1/4, 1/10
            let off = abs(d.height)
            let fine = off < 40 ? 1 : off < 90 ? 2 : off < 150 ? 4 : 10
            if fine != f.fine { f.fine = fine; Haptics.tick(); m.fineNote = fine > 1 ? "FINE 1/\(fine)" : nil }
            f.acc += Double((d.width - f.lastW) / max(1, len) * CGFloat(pr.hi - pr.lo)) / Double(fine)
            f.lastW = d.width
            let n = max(pr.lo, min(pr.hi, f.v0 + Int(f.acc.rounded())))
            let old = m.recipe[k, pr.def]
            guard n != old else { return }
            keep()
            let part = max(1, (pr.hi - pr.lo) / 50)
            if n == pr.def || (n > pr.def) != (old > pr.def) && old != pr.def { Haptics.middle(); Sounds.shared.safe("zero") }        // felt when passing the middle
            else if n == pr.lo || n == pr.hi { Haptics.stop(); Sounds.shared.safe("end") }
            let away = pr.lo < 0 ? abs(Double(n)) / Double(pr.hi) : Double(n - pr.lo) / Double(pr.hi - pr.lo)
            Haptics.glide(weight(away, Double(abs(n - old)) / Double(pr.hi - pr.lo)))
            if n != pr.def, n != pr.lo, n != pr.hi, (n - pr.lo) / part != (old - pr.lo) / part { Sounds.shared.safeStep("step", Double(n - pr.lo) / Double(pr.hi - pr.lo)) }
            m.change { $0[k, pr.def] = n }
        case .curve(let h, let side) where m.recipe.isFree(m.mode[.curve] ?? 0):
            let md = m.mode[.curve] ?? 0
            guard f.freeIdx >= 0 else { return }
            var pts = m.recipe.freePoints(md)
            guard f.freeIdx < pts.count else { return }
            let i = f.freeIdx, last = pts.count - 1
            var x = f.freeStart.x + d.width / max(1, size.width - side * 2), y = f.freeStart.y - d.height / max(1, h)
            // the ends stay at the ends; the others keep their order
            if i == 0 { x = 0 } else if i == last { x = 1 } else { x = max(pts[i - 1].x + 0.01, min(pts[i + 1].x - 0.01, x)) }
            y = max(0, min(1, y))
            if Int(y * 40) != Int(pts[i].y * 40) { Sounds.shared.safeStep("line", Double(y)) }
            pts[i] = CGPoint(x: x, y: y)
            keep(); m.change { $0.setFree(md, pts) }
        case .curve(let h, _):
            let k = m.key(EditGroup.curve.params[m.point]), n = max(-100, min(100, f.v0 - Int((d.height / h * 200).rounded())))
            guard n != m.recipe[k] else { return }
            let old = m.recipe[k]
            Haptics.glide(weight(abs(Double(n)) / 100, Double(abs(n - old)) / 200))
            if n == 0 { Haptics.middle(); Sounds.shared.safe("zero") }
            else if (n + 100) / 5 != (old + 100) / 5 { Sounds.shared.safeStep("line", Double(n + 100) / 200) }
            keep(); m.change { $0[k] = n }
        case .wheel(let z, let reach):
            let a = Double(f.a0) * .pi / 180, r = Double(f.v0) / 100
            let x = cos(a) * r + Double(d.width / reach), y = sin(a) * r - Double(d.height / reach)
            let sat = Int((min(1, hypot(x, y)) * 100).rounded()), hue = (Int((atan2(y, x) * 180 / .pi).rounded()) + 360) % 360
            let os = m.recipe["\(z)GS"], oh = m.recipe["\(z)GH"]
            Haptics.glide(weight(Double(sat) / 100, 0.004))
            if sat == 100, os < 100 { Haptics.stop() }
            if hue / 30 != oh / 30 || sat / 10 != os / 10 { Sounds.shared.safeStep("hue", Double(hue) / 360) }
            keep(); m.change { $0["\(z)GS"] = sat; $0["\(z)GH"] = sat == 0 ? 0 : hue }
        default: break
        }
    }

    private func lift(_ v: DragGesture.Value) {
        guard f.axis == 0, let h = f.hit else { return }
        switch h.kind {
        case .key(let go): go()
        case .slider(let pr, let k, _): if f.isDouble(k), m.recipe[k, pr.def] != pr.def { m.step("zero") { $0[k, pr.def] = pr.def } }
        case .curve:
            let md = m.mode[.curve] ?? 0
            if m.recipe.isFree(md) {
                var pts = m.recipe.freePoints(md)
                if f.freeIdx >= 0 {
                    // tapped twice on a point: it goes (not the two ends)
                    if f.isDouble("free\(f.freeIdx)"), f.freeIdx > 0, f.freeIdx < pts.count - 1 {
                        pts.remove(at: f.freeIdx); m.freeSel = max(0, f.freeIdx - 1)
                        m.step("zero") { $0.setFree(md, pts) }
                    }
                } else if pts.count < 16 {
                    // a tap on the graph: a new point on the line, right there
                    let u = max(0.01, min(0.99, f.free0.x))
                    let y = CGFloat(bc_edit_curve_free(m.recipe.freeInput(md), Float(u)))
                    pts.append(CGPoint(x: u, y: y)); pts.sort { $0.x < $1.x }
                    m.freeSel = pts.firstIndex { $0.x == u } ?? 0
                    m.step("point\(m.freeSel % 5)") { $0.setFree(md, pts) }
                }
                return
            }
            let k = m.key(EditGroup.curve.params[m.point]); if f.isDouble(k), m.recipe[k] != 0 { m.step("zero") { $0[k] = 0 } }
        case .wheel(let z, _): if f.isDouble("w\(z)") { m.step("zero") { $0["\(z)GS"] = 0; $0["\(z)GH"] = 0 } }
        }
    }
}

/// GALLERY: the OSUMIKA gallery inside SAFELIGHT; a tap goes on with that photo.
private struct GalleryStrip: View {
    @ObservedObject var m: EditModel
    @ObservedObject private var store = GalleryStore.shared
    let land: Bool

    private var shots: [ShotRecord] {
        let f = m.mode[.gallery] ?? 0
        return store.items.filter { r in
            r.cam != true && r.stereo == nil && (f == 0 || (f == 1 ? r.edit != true && r.lib != true : r.edit == true))
        }
    }

    var body: some View {
        let skin = ESkin(m.ground), list = shots
        if list.isEmpty {
            Canvas { ctx, size in
                var px = EPix(Int(size.width / EPix.q), 9, skin)
                let t = (m.mode[.gallery] ?? 0) == 2 ? "NO SAFELIGHT EDITS YET" : "NO PHOTOS YET"
                px.text(t, (px.cols - EPix.w(t)) / 2, 1, EPix.mid); px.draw(ctx)
            }.frame(height: 20).padding(.top, 10)
        } else if land {
            GeometryReader { g in
                let w = (g.size.width - 8 - 16) / 3
                ScrollViewReader { pr in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: [GridItem](repeating: GridItem(.fixed(w), spacing: 8), count: 3), spacing: 8) {
                            ForEach(list) { r in cell(r, w, w, skin).id(r.id) }
                        }
                        .padding(4)
                    }
                    .onAppear { pr.scrollTo(m.shot.id, anchor: .center) }
                }
            }
        } else {
            ScrollViewReader { pr in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) { ForEach(list) { r in cell(r, 96, 96, skin).id(r.id) } }.padding(4)
                }
                .onAppear { pr.scrollTo(m.shot.id, anchor: .center) }
            }
        }
    }

    private func cell(_ r: ShotRecord, _ w: CGFloat, _ h: CGFloat, _ skin: ESkin) -> some View {
        let sel = r.id == m.shot.id
        return AssetThumb(id: r.id, size: 240)
            .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay { if sel { RoundedRectangle(cornerRadius: 8).strokeBorder(skin.on, lineWidth: 2).padding(-3) } }
            .overlay(alignment: .topTrailing) { if r.edit == true { Circle().fill(skin.on).frame(width: 6, height: 6).padding(5) } }
            .padding(3)
            .contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); m.goTo(r) }
            .accessibilityLabel("Photo \(r.number)")
    }
}

/// The photo in every LUT.
private struct ThumbStrip: View {
    @ObservedObject var m: EditModel
    let land: Bool

    var body: some View {
        let skin = ESkin(m.ground)
        if land {
            GeometryReader { g in
                let w = (g.size.width - 8 - 16) / 3
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: [GridItem](repeating: GridItem(.fixed(w), spacing: 8), count: 3), spacing: 8) {
                        ForEach(m.looks) { l in cell(l, w, w * 0.66, skin) }
                    }
                    .padding(4)
                }
            }
        } else {
            ScrollViewReader { pr in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(m.looks) { l in cell(l, 108, 88, skin).id(l.id) } }.padding(4)
                }
                .onAppear { if let l = m.recipe.look { pr.scrollTo(l, anchor: .center) } }
            }
        }
    }

    private func cell(_ l: Look, _ w: CGFloat, _ h: CGFloat, _ skin: ESkin) -> some View {
        let std = l.data == nil, sel = std ? m.recipe.look == nil : m.recipe.look == l.id
        return VStack(spacing: 5) {
            Group { if let t = m.thumbs[l.id] { Image(decorative: t, scale: 1).resizable().scaledToFill() } else { Color(white: 0.15) } }
                .frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay { if sel { RoundedRectangle(cornerRadius: 8).strokeBorder(skin.on, lineWidth: 2).padding(-3) } }
            Canvas { ctx, size in
                let name = String((std ? "NONE" : l.name).prefix(Int(size.width / 9)))
                var px = EPix(Int(size.width / EPix.q), 7, skin)
                px.text(name, (px.cols - EPix.w(name)) / 2, 0, sel ? EPix.on : EPix.mid)
                px.draw(ctx)
            }
            .frame(width: w, height: 11)
        }
        .contentShape(Rectangle())
        .onTapGesture { m.step("film\((m.looks.firstIndex { $0.id == l.id } ?? 0) % 4)") { $0.look = std ? nil : l.id } }
        .accessibilityLabel(l.name)
    }
}
