import SwiftUI
import simd

// HINATA lives inside the viewfinder, like the gallery and settings. The strip below the viewfinder becomes its time bar
// (LIVE · today's sun curve to scrub · the time). The shutter goes straight back to shooting.

struct HinataOverlay: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var m = HinataModel.shared
    let fit: CGRect                                   // where the live picture sits in the viewfinder (for SHŌJUN)

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            ZStack(alignment: .topLeading) {
                if m.mode != .ar { Color.black }
                if m.mode == .ar, m.lat != nil {
                    Canvas { ctx, s in
                        HinataDraw.ar(ctx, s, m, events, fit: fit, fpx: focalPixels, top: 34, front: cam.isFrontLens)
                    }
                    .allowsHitTesting(false)
                }
                VStack(spacing: 6) {
                    header
                    if m.mode == .ar && m.lat != nil { Spacer(minLength: 0) } else { content(land: land).frame(maxWidth: .infinity, maxHeight: .infinity) }
                    Canvas { ctx, s in eventLine(ctx, s) }.frame(height: 13).allowsHitTesting(false)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                if m.intro {
                    LiquidIntro(line: OSMKLine.hinata) { withAnimation(.easeOut(duration: 0.35)) { m.intro = false }; m.appeared() }
                        .transition(.opacity)
                }
            }
        }
        .onAppear {
            m.onMode = { md in cam.hinataAR = md == .ar }
            m.start()
            cam.hinataAR = false
            Sounds.shared.safe("unfold")
        }
        .onDisappear { m.stop(); cam.hinataAR = false }
    }

    /// Pixels per unit of the lens: from the 35 mm-equivalent focal length and the crop shown.
    private var focalPixels: Double {
        let f = max(8, Double(cam.focalNow))
        let r = max(Double(cam.renderer.ratio), 1 / max(0.01, Double(cam.renderer.ratio)))
        let longMM = r >= 4.0 / 3 ? 34.6 : 25.96 * r              // long side of the shown crop, on a 35 mm-equivalent 4:3 frame
        return Double(max(fit.width, fit.height)) / 2 * f / (longMM / 2)
    }

    private var events: Solar.Events? {
        guard let lat = m.lat, let lon = m.lon else { return nil }
        return Solar.events(m.day, lat: lat, lon: lon, tz: m.tz)
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 8) {
            Canvas { ctx, s in
                let p = min(2.2, Double(s.height) / 10), cy = Double(s.height) / 2 + p * 0.75     // leaves a row above for the bar of Ō / Ū
                DotType.draw(ctx, "HINATA", CGPoint(x: 0, y: cy), p, Theme.accent, anchor: .leading)
                DotType.draw(ctx, " · " + m.mode.name, CGPoint(x: DotType.width("HINATA", p) + p, y: cy), p, Theme.lit, anchor: .leading)
            }
            .frame(height: 20)
            ForEach(HinataModel.Mode.allCases, id: \.rawValue) { md in
                HDotKey(text: md.key, on: m.mode == md) { if m.mode != md { m.mode = md; Haptics.tick(); Sounds.shared.safe("page") } }
            }
            HDotKey(text: "BACK", on: false, ink: Theme.red) { cam.hinataOpen = false; Haptics.tap(); Sounds.shared.safe("fold") }
        }
        .frame(height: 22)
    }

    private func eventLine(_ ctx: GraphicsContext, _ s: CGSize) {
        let ev = events
        func span(_ v: (Double, Double)?) -> String { v.map { "\(Solar.hm($0.0))-\(Solar.hm($0.1))" } ?? "--" }
        let t = "RISE \(Solar.hm(ev?.rise))  SET \(Solar.hm(ev?.set))  GOLDEN \(span(ev?.goldenPM))  BLUE \(span(ev?.bluePM))"
        let p = min(1.7, Double(s.width) / max(1, DotType.width(t, 1)))
        DotType.draw(ctx, t, CGPoint(x: 0, y: s.height / 2), p, Color(white: 0.62), anchor: .leading, back: m.mode == .ar)
    }

    // MARK: views

    @ViewBuilder private func content(land: Bool) -> some View {
        let _ = m.redraw
        if m.lat == nil {
            Canvas { ctx, s in
                let c = CGPoint(x: s.width / 2, y: s.height / 2)
                DotType.draw(ctx, m.noFix ? "NO LOCATION" : "FINDING WHERE YOU ARE...", CGPoint(x: c.x, y: c.y - 22), 2.2, Theme.lit, anchor: .center)
                DotType.draw(ctx, "ROUGH POSITION (ABOUT 1 KM) · STAYS ON THIS IPHONE", CGPoint(x: c.x, y: c.y + 4), 1.4, Color(white: 0.55), anchor: .center)
                DotType.draw(ctx, "NOT COMING? ALLOW LOCATION FOR OSUMIKA IN IOS SETTINGS", CGPoint(x: c.x, y: c.y + 20), 1.4, Color(white: 0.55), anchor: .center)
            }
        } else {
            switch m.mode {
            case .map:
                let stack = land ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                stack {
                    animated { ctx, s in HinataDraw.map(ctx, s, m) }
                        .contentShape(Rectangle()).onTapGesture { m.zoom2.toggle(); Haptics.tick(); Sounds.shared.safe("tap") }
                    Canvas { ctx, s in HinataDraw.arc(ctx, s, m, events) }
                }
            case .earth:
                animated { ctx, s in HinataDraw.earth(ctx, s, m) }
            case .ar:
                EmptyView()
            }
        }
    }

    /// Redraws at 30 fps only while a view is appearing; otherwise it stands still.
    private func animated(_ draw: @escaping (GraphicsContext, CGSize) -> Void) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !m.animating)) { _ in
            Canvas { ctx, s in draw(ctx, s) }
        }
    }
}

/// A small dot-matrix pill key, in the same dots as the rest of the app.
struct HDotKey: View {
    let text: String
    let on: Bool
    var ink: Color = Theme.lit
    let action: () -> Void
    private var cols: Int { DotPix.w7(text) + 8 }
    var body: some View {
        Canvas { ctx, s in
            var px = DotPix(cols, 11)
            if on { for y in 0..<11 { for x in 0..<cols where DotGridCache.inside(x, y, cols, 11, .capsule) { px.set(x, y, Theme.accent.opacity(0.5)) } } }
            px.text7(text, 4, 2, on ? Color.black : ink)
            px.draw(ctx, s, shape: .capsule, pad: 0)
        }
        .aspectRatio(CGFloat(cols) / 11, contentMode: .fit)
        .contentShape(Rectangle())
        .onTapGesture { action() }
    }
}

/// The strip under the viewfinder while HINATA is open: LIVE │ today's sun, scrubbed with a finger │ the time.
struct HinataBar: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var m = HinataModel.shared
    private let rows = 15
    @State private var lastHour = -1

    var body: some View {
        GeometryReader { g in
            let p = g.size.height * 0.76 / CGFloat(rows)
            let inset = g.size.width * 0.035
            let cols = max(60, Int((g.size.width - inset * 2) / max(0.5, p)))
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
                Canvas { ctx, size in draw(ctx, size, cols) }
                    .padding(.vertical, g.size.height * 0.12)
                    .padding(.horizontal, inset)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let lay = layout(cols), c0 = Double((v.startLocation.x - inset) / max(0.5, p))
                    guard c0 >= Double(lay.t0) - 2 else { return }
                    let c = Double((v.location.x - inset) / max(0.5, p))
                    let f = max(0, min(1, (c - Double(lay.t0)) / Double(max(1, lay.t1 - lay.t0))))
                    m.live = false
                    m.minute = (f * 1439).rounded()
                    let h = Int(m.minute) / 60
                    if h != lastHour { lastHour = h; Haptics.tick() }
                }
                .onEnded { v in
                    let lay = layout(cols)
                    let c0 = Double((v.startLocation.x - inset) / max(0.5, p)), c1 = Double((v.location.x - inset) / max(0.5, p))
                    if c0 < Double(lay.t0) - 2, c1 < Double(lay.t0) - 2 { m.live = true; m.nowTick(); Haptics.tap(); Sounds.shared.safe("tap") }
                    lastHour = -1
                })
        }
    }

    private func layout(_ cols: Int) -> (t0: Int, t1: Int) {
        let t0 = 2 + DotPix.w7("LIVE") + 5, t1 = cols - DotPix.w7("00:00") - 6
        return (t0, max(t0 + 10, t1))
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ cols: Int) {
        var px = DotPix(cols, rows)
        if !cam.toast.isEmpty {
            let s = LEDBar.plain(cam.toast), w = DotPix.w7(s)
            px.text7(s, max(0, (cols - w) / 2), 4, Theme.litMid)
            px.draw(ctx, size, shape: .rect, pad: 0)
            return
        }
        let lay = layout(cols)
        px.text7("LIVE", 2, 4, m.live ? Theme.accent : Color(white: 0.42))
        for y in 2..<(rows - 2) { px.set(lay.t0 - 3, y, Color(white: 0.3)) }
        px.text7(Solar.hm(m.minute), lay.t1 + 4, 4, m.live ? Theme.lit : Theme.accent)
        guard let lat = m.lat, let lon = m.lon else {
            px.text7("FINDING YOU", lay.t0 + 2, 4, Color(white: 0.4))
            px.draw(ctx, size, shape: .rect, pad: 0)
            return
        }
        let mid = 7, span = Double(lay.t1 - lay.t0)
        func row(_ alt: Double) -> Int { mid - Int((alt / 90 * 6).rounded()) }
        for c in lay.t0...lay.t1 where c % 2 == 0 { px.set(c, mid, Color(white: 0.22)) }
        for h in stride(from: 0, through: 24, by: 6) { px.set(lay.t0 + Int(Double(h) / 24 * span), rows - 1, Color(white: 0.34)) }
        let blue = Color(red: 0.45, green: 0.6, blue: 1)
        for c in lay.t0...lay.t1 {
            let mm = Double(c - lay.t0) / span * 1440
            let a = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz).alt
            let col: Color = a > 6 ? Theme.lit.opacity(0.75) : (a >= -4 ? .orange : (a >= -6 ? blue : Color(white: 0.26)))
            px.set(c, row(a), col)
        }
        let cur = lay.t0 + Int((m.minute / 1440 * span).rounded())
        let sa = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz).alt, sr = row(sa)
        for y in 0..<rows where abs(y - sr) > 1 { px.set(cur, y, Color(white: 0.3)) }
        for dy in -1...1 { for dx in -1...1 { px.set(cur + dx, sr + dy, sa > 0 ? Theme.accent : blue) } }
        px.draw(ctx, size, shape: .rect, pad: 0)
    }
}

// MARK: - dot-matrix type and marks drawn straight into a Canvas

enum DotType {
    static func width(_ s: String, _ p: Double) -> Double { Double(max(0, s.count * 6 - 1)) * p }

    /// 5×7 dots of the app's own font. `anchor` places the text box on `at` (.leading = left edge, middle).
    static func draw(_ ctx: GraphicsContext, _ s: String, _ at: CGPoint, _ p: Double, _ c: Color, anchor: UnitPoint = .leading, back: Bool = false) {
        let w = width(s, p), h = 7 * p
        let x0 = Double(at.x) - w * Double(anchor.x), y0 = Double(at.y) - h * Double(anchor.y)
        if back {
            ctx.fill(Path(roundedRect: CGRect(x: x0 - p * 1.8, y: y0 - p * 1.8, width: w + p * 3.6, height: h + p * 3.6), cornerRadius: p * 2.5),
                     with: .color(.black.opacity(0.72)))
        }
        var path = Path(), halo = Path()
        let r = p * 0.4
        var cx = x0
        for ch0 in s {
            // Ō / Ū: the full-height letter with its bar one row above, so it never reads as a small letter
            let mac = ch0 == "Ō" || ch0 == "Ū"
            let g = Font7.glyph(mac ? (ch0 == "Ō" ? "O" : "U") : ch0)
            for j in 0..<7 {
                for i in 0..<5 where g[j * 5 + i] {
                    let px = cx + (Double(i) + 0.5) * p, py = y0 + (Double(j) + 0.5) * p
                    path.addEllipse(in: CGRect(x: px - r, y: py - r, width: 2 * r, height: 2 * r))
                    halo.addEllipse(in: CGRect(x: px - p * 0.8, y: py - p * 0.8, width: p * 1.6, height: p * 1.6))
                }
            }
            if mac { for i in 0..<5 {
                let px = cx + (Double(i) + 0.5) * p, py = y0 - 1.5 * p
                path.addEllipse(in: CGRect(x: px - r, y: py - r, width: 2 * r, height: 2 * r))
                halo.addEllipse(in: CGRect(x: px - p * 0.8, y: py - p * 0.8, width: p * 1.6, height: p * 1.6))
            } }
            cx += 6 * p
        }
        ctx.fill(halo, with: .color(.black.opacity(0.75)))
        ctx.fill(path, with: .color(c))
    }

    /// Dots spaced evenly along a polyline.
    static func dotted(_ pts: [CGPoint], gap: Double, r: Double) -> Path {
        var p = Path()
        guard pts.count > 1 else { return p }
        var carry = 0.0
        for k in 1..<pts.count {
            let a = pts[k - 1], b = pts[k]
            let dx = Double(b.x - a.x), dy = Double(b.y - a.y), L = hypot(dx, dy)
            guard L > 0 else { continue }
            var t = carry
            while t <= L {
                let x = Double(a.x) + dx * t / L, y = Double(a.y) + dy * t / L
                p.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                t += gap
            }
            carry = t - L
        }
        return p
    }

    static func ring(_ c: CGPoint, _ rx: Double, _ ry: Double, gap: Double) -> [CGPoint] {
        let n = max(12, Int(2 * Double.pi * max(rx, ry) / gap))
        return (0...n).map { k in
            let a = Double(k) / Double(n) * 2 * .pi
            return CGPoint(x: Double(c.x) + cos(a) * rx, y: Double(c.y) + sin(a) * ry)
        }
    }

    /// The sun as a disc of dots with a fading dot halo. Below the horizon it turns blue.
    static func sun(_ ctx: GraphicsContext, _ c: CGPoint, _ r: Double, below: Bool = false) {
        let p = max(2.0, r / 3.0), n = Int(ceil(r * 2.4 / p))
        var core = Path(), mid = Path(), halo = Path()
        for j in -n...n {
            for i in -n...n {
                let x = Double(c.x) + Double(i) * p, y = Double(c.y) + Double(j) * p
                let d = hypot(Double(i), Double(j)) * p / r
                if d <= 1 {
                    core.addEllipse(in: CGRect(x: x - p * 0.42, y: y - p * 0.42, width: p * 0.84, height: p * 0.84))
                } else if d <= 1.6 {
                    let q = p * 0.42 * (1.7 - d) / 0.7
                    mid.addEllipse(in: CGRect(x: x - q, y: y - q, width: q * 2, height: q * 2))
                } else if d <= 2.4 {
                    let q = p * 0.22 * (2.5 - d) / 0.9
                    if q > 0.3 { halo.addEllipse(in: CGRect(x: x - q, y: y - q, width: q * 2, height: q * 2)) }
                }
            }
        }
        let cs: [Color] = below
            ? [Color(red: 0.78, green: 0.86, blue: 1), Color(red: 0.42, green: 0.56, blue: 1), Color(red: 0.3, green: 0.4, blue: 0.9).opacity(0.7)]
            : [Color(red: 1, green: 0.94, blue: 0.82), Color(red: 1, green: 0.55, blue: 0.3), Color(red: 1, green: 0.3, blue: 0.15).opacity(0.7)]
        // glow: soft light under the dots, like an LED bleeding into the glass
        let gR = r * 5.2
        let c0 = below ? Color(red: 0.45, green: 0.59, blue: 1) : Color(red: 1, green: 0.59, blue: 0.35)
        let c1 = below ? Color(red: 0.27, green: 0.35, blue: 0.9) : Color(red: 1, green: 0.27, blue: 0.16)
        ctx.fill(Path(ellipseIn: CGRect(x: Double(c.x) - gR, y: Double(c.y) - gR, width: gR * 2, height: gR * 2)),
                 with: .radialGradient(Gradient(stops: [.init(color: c0.opacity(0.7), location: 0), .init(color: c1.opacity(0.32), location: 0.28),
                                                        .init(color: c1.opacity(0), location: 1)]),
                                       center: c, startRadius: 0, endRadius: gR))
        var lit = ctx
        lit.addFilter(.shadow(color: below ? Color(red: 0.55, green: 0.67, blue: 1).opacity(0.9) : Color(red: 1, green: 0.67, blue: 0.43).opacity(0.9), radius: max(2, r * 0.4)))
        lit.fill(halo, with: .color(cs[2]))
        lit.fill(mid, with: .color(cs[1]))
        lit.fill(core, with: .color(cs[0]))
    }

    static func dot(_ path: inout Path, _ x: Double, _ y: Double, _ r: Double) {
        path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
}

// MARK: - drawing

enum HinataDraw {
    static let R = Double.pi / 180

    // appear: dots pour in from the top left, and a light ripple runs over home while the view settles
    static func poured(_ x: Double, _ y: Double, _ s: CGSize, _ m: HinataModel) -> Double {
        let e = min(1, Date().timeIntervalSince(m.enter) / 1.0), f = e * e * (3 - 2 * e) * 1.45 - 0.15
        let pos = x / Double(s.width) * 0.62 + y / Double(s.height) * 0.38 + (Pour.n2(x * 0.02, y * 0.02) - 0.5) * 0.22
        return max(0, min(1, (f - pos) * 6))
    }
    static func ripple(_ x: Double, _ y: Double, _ m: HinataModel) -> Double {
        let e = Date().timeIntervalSince(m.enter), a = max(0, min(1, 1 - (e - 0.9) / 0.7))
        guard a > 0 else { return 1 }
        return 1 - a * 0.38 + a * 0.38 * sin((x * 0.82 + y * 0.57) * 0.045 - e * 2.2 + Pour.n2(x * 0.012, y * 0.012) * 5)
    }

    struct Dots {
        var paths: [Path]
        init(_ n: Int) { paths = [Path](repeating: Path(), count: n) }
        mutating func add(_ b: Int, _ x: Double, _ y: Double, _ r: Double) { paths[b].addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        func fill(_ ctx: GraphicsContext, _ colors: [Color]) { for (i, p) in paths.enumerated() where i < colors.count { ctx.fill(p, with: .color(colors[i])) } }
    }

    static func phase(_ alt: Double) -> Color {
        if alt > 6 { return Color(white: 0.85) }
        if alt >= -4 { return .orange }
        if alt >= -6 { return Color(red: 0.45, green: 0.6, blue: 1) }
        return Color(white: 0.3)
    }

    // MARK: KŌSEKI — the country, then its province at 2X. No streets: coarse on purpose.
    static func map(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel) {
        guard let g = m.geo, let lat = m.lat, let lon = m.lon else {
            DotType.draw(ctx, "LOADING MAP...", CGPoint(x: 6, y: 12), 1.6, Color(white: 0.5)); return
        }
        let W = Double(s.width), H = Double(s.height)
        let p = m.homeProvince >= 0 ? m.homeProvince : g.province(lon, lat), c = g.country(ofProvince: p)
        var bb: [Double]
        if !m.zoom2 { bb = c >= 0 ? g.countries[c].box : [lon - 12, lat - 9, lon + 12, lat + 9] }
        else if p >= 0 { let b = g.provinces[p].box, mx = (b[2] - b[0]) * 0.35 + 0.15, my = (b[3] - b[1]) * 0.35 + 0.15; bb = [b[0] - mx, b[1] - my, b[2] + mx, b[3] + my] }
        else { bb = [lon - 3, lat - 2, lon + 3, lat + 2] }
        let mid = (bb[1] + bb[3]) / 2, k = cos(mid * R), pad = 16.0
        let sc = min((W - pad * 2) / ((bb[2] - bb[0]) * k), (H - pad * 2) / (bb[3] - bb[1]))
        let cx = (bb[0] + bb[2]) / 2
        let step = m.zoom2 ? 5.0 : 4.4, rd = step * 0.4
        let dl = step / (k * sc), dq = step / sc
        // 0 other countries · 1 home country · 2 home border · 3 province borders (2X) · 4 my province · 5 my province's edge
        var dots = Dots(6)
        var y = step / 2
        while y < H {
            var x = step / 2
            while x < W {
                let l = cx + (x - W / 2) / (k * sc), q = mid - (y - H / 2) / sc
                let id = g.province(l, q)
                if id >= 0 {
                    let pz = poured(x, y, s, m)
                    if pz > 0 {
                        var bucket = 0, size = 0.36
                        if c >= 0, g.country(ofProvince: id) == c {
                            let around = [g.province(l + dl, q), g.province(l - dl, q), g.province(l, q + dq), g.province(l, q - dq)]
                            if id == p {
                                bucket = around.allSatisfy { $0 == p } ? 4 : 5; size = 1
                            } else if around.contains(where: { $0 < 0 || g.country(ofProvince: $0) != c }) {
                                bucket = 2; size = 0.95
                            } else if m.zoom2, around.contains(where: { $0 != id }) {
                                bucket = 3; size = 0.7
                            } else {
                                bucket = 1; size = m.zoom2 ? 0.62 : 0.74
                            }
                        }
                        let r = rd * size * (bucket > 0 ? ripple(x, y, m) : 1) * pz
                        if r > 0.3 { dots.add(bucket, x, y, r) }
                    }
                }
                x += step
            }
            y += step
        }
        dots.fill(ctx, [Color(white: 0.13), Color(white: 0.5), Color(white: 0.92), Color(white: 0.72), Theme.accent.opacity(0.85), Theme.accent])
        // marker, snapped to a coarse grid so it never points closer than a few dots
        let sn = step * 3
        let mx = floor((W / 2 + (lon - cx) * k * sc) / sn) * sn + sn / 2, my = floor((H / 2 - (lat - mid) * sc) / sn) * sn + sn / 2
        let at = CGPoint(x: mx, y: my)
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        if sun.alt > 0 {
            let ray = DotType.dotted([at, CGPoint(x: mx + sin(sun.az * R) * 64, y: my - cos(sun.az * R) * 64)], gap: 4, r: 1.1)
            ctx.fill(ray, with: .color(Color(red: 1, green: 0.72, blue: 0.45)))
        }
        ctx.fill(DotType.dotted(DotType.ring(at, 15, 15, gap: 4), gap: 4, r: 0.9), with: .color(.white.opacity(0.75)))
        DotType.sun(ctx, at, 3.5)
        let name = m.zoom2 && p >= 0 ? g.provinces[p].name : (c >= 0 ? g.countries[c].name : "")
        let np = 2.0, nw = DotType.width(name.uppercased(), np)
        DotType.draw(ctx, name.uppercased(), CGPoint(x: min(mx + 22, W - nw - 6), y: my - 16), np, Theme.lit, back: true)
        DotType.draw(ctx, m.zoom2 ? "2X · PROVINCE" : "1X · COUNTRY · TAP = 2X", CGPoint(x: 2, y: 6), 1.4, Color(white: 0.5), back: true)
    }

    // MARK: the sun's whole day — up over the horizon by day, down under it by night, on one even scale
    static func arc(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel, _ ev: Solar.Events?) {
        guard let lat = m.lat, let lon = m.lon else { return }
        let W = Double(s.width), H = Double(s.height)
        let pad = 10.0, ph = min(H - 40, (W - pad * 2) * 0.42)          // never taller than a gentle dome for its width
        let top = max(22, (H - ph) / 2), bot = top + ph
        let hz = top + (bot - top) * 0.6, up = hz - top, down = bot - hz
        func X(_ mm: Double) -> Double { pad + mm / 1440 * (W - pad * 2) }
        func Y(_ a: Double) -> Double { a >= 0 ? hz - a / 90 * up : hz - a / 90 * down }
        // golden and blue hours: faint dot columns
        if let ev {
            for (span, c) in [(ev.goldenAM, Color.orange.opacity(0.35)), (ev.goldenPM, Color.orange.opacity(0.35)),
                              (ev.blueAM, Color(red: 0.45, green: 0.6, blue: 1).opacity(0.4)), (ev.bluePM, Color(red: 0.45, green: 0.6, blue: 1).opacity(0.4))] {
                guard let sp = span else { continue }
                var band = Path()
                var x = X(sp.0)
                while x <= X(sp.1) {
                    var y = top
                    while y <= bot { DotType.dot(&band, x, y, 0.8); y += 5 }
                    x += 5
                }
                ctx.fill(band, with: .color(c))
            }
        }
        ctx.fill(DotType.dotted([CGPoint(x: pad, y: hz), CGPoint(x: W - pad, y: hz)], gap: 5, r: 0.8), with: .color(.white.opacity(0.4)))
        // today's path: bright above the horizon, dim below
        var above = Path(), below = Path()
        var runA = [CGPoint](), runB = [CGPoint]()
        func flush() {
            above.addPath(DotType.dotted(runA, gap: 4.5, r: 1.2)); below.addPath(DotType.dotted(runB, gap: 4.5, r: 0.9))
            runA = []; runB = []
        }
        for mm in stride(from: 0.0, through: 1440, by: 4) {
            let a = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz).alt
            let pt = CGPoint(x: X(mm), y: Y(a))
            if a >= 0 { if !runB.isEmpty { runB.append(pt); flush() }; runA.append(pt) }
            else { if !runA.isEmpty { runA.append(pt); flush() }; runB.append(pt) }
        }
        flush()
        ctx.fill(below, with: .color(.white.opacity(0.28)))
        ctx.fill(above, with: .color(.white.opacity(0.85)))
        for hh in stride(from: 0, through: 24, by: 3) {
            DotType.draw(ctx, String(format: "%02d", hh % 24), CGPoint(x: X(Double(hh * 60)), y: bot + 9), 1.3, Color(white: 0.42), anchor: .center)
        }
        if let ev {                                                         // small ticks where the sun crosses the horizon
            var tk = Path()
            for t in [ev.rise, ev.set].compactMap({ $0 }) { for k in 1...3 { DotType.dot(&tk, X(t), hz + Double(k) * 3, 0.9) } }
            ctx.fill(tk, with: .color(.orange.opacity(0.8)))
        }
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        let at = CGPoint(x: X(m.minute), y: Y(sun.alt))
        DotType.sun(ctx, at, 5.5, below: sun.alt < 0)
        let t = String(format: "AZ %.0f° %@ · ALT %+.0f°", sun.az, Solar.dir(sun.az), sun.alt), tp = 1.6
        DotType.draw(ctx, t, CGPoint(x: W - pad, y: 8), tp, sun.alt < 0 ? Color(red: 0.6, green: 0.72, blue: 1) : Theme.lit, anchor: .trailing)
    }

    // MARK: TENKYŪ — the earth as a dome below, space above. It rolls up into place when it opens.
    static func earth(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel) {
        guard let lat = m.lat, let lon = m.lon else { return }
        let w = Double(s.width), h = Double(s.height)
        var seed = 7
        func rnd() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed) / 2147483647 }
        var stars = Path()
        for _ in 0..<140 { DotType.dot(&stars, rnd() * w, rnd() * h * 0.6, 0.5 + 0.6 * rnd()) }
        ctx.fill(stars, with: .color(.white.opacity(0.45)))
        let ge = min(1, Date().timeIntervalSince(m.enter) / 1.3), gu = 1 - pow(1 - ge, 3)
        let r = max(w * 0.8, 520), horizon = h * (0.55 + 0.62 * (1 - gu)), cy = horizon + r
        let back = dest(lon, lat, m.facing + 180, 66 + 70 * (1 - gu)), rot = bearing(back.0, back.1, lon, lat) * R
        let o = Ortho(l0: back.0, p0: back.1, g: rot, r: r, cx: w / 2, cy: cy)
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        // the rim of the earth, in blue dots
        let rim = DotType.ring(CGPoint(x: w / 2, y: cy), r, r, gap: 5).filter { Double($0.y) < h + 4 && Double($0.y) < cy }
        // the air: a soft blue glow along the edge of the earth, brightest right on the rim
        let air = Gradient(stops: [.init(color: Color(red: 0.24, green: 0.43, blue: 1).opacity(0), location: 0),
                                   .init(color: Color(red: 0.31, green: 0.53, blue: 1).opacity(0.22), location: 0.5),
                                   .init(color: Color(red: 0.47, green: 0.67, blue: 1).opacity(0.38), location: 0.55),
                                   .init(color: Color(red: 0.35, green: 0.55, blue: 1).opacity(0.16), location: 0.66),
                                   .init(color: Color(red: 0.24, green: 0.43, blue: 1).opacity(0), location: 1)])
        ctx.fill(Path(ellipseIn: CGRect(x: w / 2 - r * 1.09, y: cy - r * 1.09, width: r * 2.18, height: r * 2.18)),
                 with: .radialGradient(air, center: CGPoint(x: w / 2, y: cy), startRadius: r * 0.9, endRadius: r * 1.09))
        var rimDots = Path()
        for q in rim { DotType.dot(&rimDots, Double(q.x), Double(q.y), 1.3) }
        var glowCtx = ctx
        glowCtx.addFilter(.shadow(color: Color(red: 0.51, green: 0.69, blue: 1).opacity(0.95), radius: 4))
        glowCtx.fill(rimDots, with: .color(Color(red: 0.59, green: 0.75, blue: 1).opacity(0.95)))
        if let g = m.geo {
            let home = g.country(ofProvince: g.province(lon, lat)), step = 4.2
            var dots = Dots(5)
            var y = horizon - r * 0.02
            while y < h {
                var x = step / 2
                while x < w {
                    if let ll = o.inv(x, y) {
                        let id = g.province(ll.0, ll.1)
                        if id >= 0 {
                            let cz = cos(gdist(ll.0, ll.1, sun.subLon, sun.subLat)), day = cz > 0, mine = g.country(ofProvince: id) == home
                            let pz = poured(x, y, s, m)
                            // dot size = real sunlight on that spot: full under the sun, thin at dusk, small at night
                            let lit = day ? 0.45 + 0.55 * cz : 0.45, rr = step * 0.4 * (mine ? 1 : 0.8) * lit * ripple(x, y, m) * pz
                            if rr > 0.25 { dots.add(mine ? (day ? 4 : 2) : (day ? 3 : 0), x, y, rr) }
                        }
                    }
                    x += step
                }
                y += step
            }
            dots.fill(ctx, [Color(white: 0.2), .clear, Color(white: 0.55), Color(white: 0.5), Theme.accent])
        }
        if let p = o.f(lon, lat) {
            for q in [18.0, 40.0] {
                ctx.fill(DotType.dotted(DotType.ring(p, q * 1.6, q * 0.55, gap: 4), gap: 4, r: 0.9), with: .color(Theme.red.opacity(0.8)))
            }
            DotType.sun(ctx, p, 3.5)
            DotType.draw(ctx, "YOU", CGPoint(x: Double(p.x) + 14, y: Double(p.y) - 12), 2, Theme.lit, back: true)
        }
        // sky: across = azimuth (±90° from where you face), up = altitude above the dome
        func sky(_ az: Double, _ alt: Double) -> CGPoint? {
            let d = (az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
            guard abs(d) <= 90 else { return nil }
            return CGPoint(x: w / 2 + d / 90 * (w / 2), y: horizon - alt / 90 * (horizon - 24))
        }
        var run = [CGPoint](), path = Path()
        for mm in stride(from: 0.0, through: 1440, by: 5) {
            let q = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz)
            if q.alt > 0, let pt = sky(q.az, q.alt) { run.append(pt) } else { path.addPath(DotType.dotted(run, gap: 5, r: 1)); run = [] }
        }
        path.addPath(DotType.dotted(run, gap: 5, r: 1))
        ctx.fill(path, with: .color(.white.opacity(0.55)))
        if sun.alt > 0, let pt = sky(sun.az, sun.alt) {
            DotType.sun(ctx, pt, 8)
            let t = String(format: "AZ %.0f° %@ · ALT %+.0f°", sun.az, Solar.dir(sun.az), sun.alt)
            DotType.draw(ctx, t, CGPoint(x: min(Double(pt.x) + 26, w - DotType.width(t, 1.7) - 4), y: Double(pt.y)), 1.7, Theme.lit)
        } else {
            let d = (sun.az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
            let t = sun.alt <= 0 ? String(format: "SUN BELOW HORIZON · %.0f° · %@", sun.alt, Solar.dir(sun.az))
                                 : (d > 0 ? String(format: "SUN → TURN RIGHT %.0f°", d) : String(format: "← SUN · TURN LEFT %.0f°", -d))
            DotType.draw(ctx, t, CGPoint(x: 6, y: horizon - 22), 1.7, Theme.accent)
        }
        for a in stride(from: -90.0, through: 90, by: 45) {
            let az = (m.facing + a + 360).truncatingRemainder(dividingBy: 360)
            DotType.draw(ctx, Solar.dir(az), CGPoint(x: max(10, min(w - 10, w / 2 + a / 90 * (w / 2))), y: 8), 1.5, Color(white: 0.55), anchor: .center)
        }
    }

    // MARK: SHŌJUN — dot-matrix HUD over the live viewfinder. The sun is always drawn where it really is: overhead, underfoot, behind.
    static func ar(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel, _ ev: Solar.Events?, fit: CGRect, fpx: Double, top: Double, front: Bool) {
        guard let lat = m.lat, let lon = m.lon else { return }
        var ctx = ctx
        ctx.clip(to: Path(roundedRect: fit, cornerRadius: 14))
        let x0 = Double(fit.minX), y0 = Double(fit.minY), w = Double(fit.width), h = Double(fit.height)
        let cx = x0 + w / 2, cy = y0 + h / 2
        let ink = Color.white.opacity(0.9), accent = Theme.red
        if front {
            DotType.draw(ctx, "SHŌJUN NEEDS THE BACK CAMERA", CGPoint(x: cx, y: cy), 2, ink, anchor: .center, back: true)
            return
        }
        func proj(_ az: Double, _ alt: Double) -> CGPoint? {
            let d = HinataModel.sky(az, alt)
            let cz = simd_dot(d, m.fwd); guard cz > 0.05 else { return nil }
            return CGPoint(x: cx + simd_dot(d, m.right) / cz * fpx, y: cy - simd_dot(d, m.up) / cz * fpx)
        }
        func inside(_ p: CGPoint, _ e: Double = 0) -> Bool { Double(p.x) > x0 - e && Double(p.x) < x0 + w + e && Double(p.y) > y0 - e && Double(p.y) < y0 + h + e }
        // horizon, with dot ticks and the compass points on it
        var hzPath = Path(), run = [CGPoint]()
        for a in stride(from: 0.0, through: 360, by: 2) {
            if let p = proj(a, 0), inside(p, 200) { run.append(p) } else { hzPath.addPath(DotType.dotted(run, gap: 6, r: 1)); run = [] }
        }
        hzPath.addPath(DotType.dotted(run, gap: 6, r: 1))
        ctx.fill(hzPath, with: .color(.white.opacity(0.6)))
        var ticks = Path()
        for a in stride(from: 0.0, to: 360, by: 15) {
            guard let p = proj(a, 0), inside(p) else { continue }
            let big = Int(a) % 45 == 0
            for k in 1...(big ? 3 : 2) { DotType.dot(&ticks, Double(p.x), Double(p.y) + Double(k) * 3.5, 1) }
            if big { DotType.draw(ctx, Solar.dir(a), CGPoint(x: Double(p.x), y: Double(p.y) + 20), 1.7, Int(a) % 90 == 0 ? accent : ink, anchor: .center) }
        }
        ctx.fill(ticks, with: .color(ink))
        // the whole day's path, every 3 minutes: white by day, amber in golden hour, blue in blue hour, grey at night
        var byPhase = [Color: Path]()
        for mm in stride(from: 0.0, through: 1440, by: 3) {
            let q = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz)
            guard let p = proj(q.az, q.alt), inside(p, 10) else { continue }
            DotType.dot(&byPhase[phase(q.alt), default: Path()], Double(p.x), Double(p.y), q.alt > -6 ? 1.4 : 1.1)
        }
        for (c, p) in byPhase { ctx.fill(p, with: .color(c)) }
        let sunNow = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz), sunAt = proj(sunNow.az, sunNow.alt)
        for hh in 0..<24 {
            let q = Solar.pos(m.day, Double(hh * 60), lat: lat, lon: lon, tz: m.tz)
            guard let p = proj(q.az, q.alt), inside(p) else { continue }
            if let s = sunAt, abs(Double(p.x - s.x)) < 60 + DotType.width("AZ 000° · BELOW -00°", 1.7), abs(Double(p.y - s.y)) < 40 { continue }
            var big = Path(); DotType.dot(&big, Double(p.x), Double(p.y), 2.6)
            ctx.fill(big, with: .color(phase(q.alt)))
            DotType.draw(ctx, String(format: "%02d", hh), CGPoint(x: Double(p.x), y: Double(p.y) - 11), 1.5, q.alt > -6 ? ink : Color(white: 0.5), anchor: .center)
        }
        // the sun
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        let below = sun.alt < 0
        let d = (sun.az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
        let altTxt = below ? String(format: "BELOW %.0f°", sun.alt) : String(format: "ALT %+.0f°", sun.alt)
        if let p = proj(sun.az, sun.alt), inside(p) {
            DotType.sun(ctx, p, 12, below: below)
            let b = 30.0
            var corners = Path()
            for (sx, sy) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                for k in 0..<4 {
                    DotType.dot(&corners, Double(p.x) + sx * b, Double(p.y) + sy * (b - Double(k) * 3.2), 1.1)
                    DotType.dot(&corners, Double(p.x) + sx * (b - Double(k) * 3.2), Double(p.y) + sy * b, 1.1)
                }
            }
            ctx.fill(corners, with: .color(accent))
            if hypot(Double(p.x) - cx, Double(p.y) - cy) < 36 { DotType.draw(ctx, "SUN LOCKED", CGPoint(x: cx, y: cy + 56), 2.6, accent, anchor: .center, back: true) }
            DotType.draw(ctx, String(format: "AZ %.0f° · ", sun.az) + altTxt, CGPoint(x: Double(p.x) + 40, y: Double(p.y)), 1.7, ink, back: true)
        } else {
            // off screen or behind: a dot arrow on the edge pointing the way to turn
            let ang = atan2(sun.alt - m.pitch, d == 0 ? 0.001 : d)
            let ex = cx + cos(ang) * (w / 2 - 44), ey = cy - sin(ang) * (h / 2 - 50)
            var tri = Path()
            for u in 0...5 {
                let half = Double(5 - u) / 2
                for v in stride(from: -half, through: half, by: 1) {
                    let ax = Double(u) * 3.2 - 8, ay = v * 3.2
                    DotType.dot(&tri, ex + ax * cos(ang) + ay * sin(ang), ey - ax * sin(ang) + ay * cos(ang), 1.3)
                }
            }
            ctx.fill(tri, with: .color(below ? Color(red: 0.55, green: 0.68, blue: 1) : accent))
            let t = String(format: "SUN %.0f° %@ · ", abs(d), d > 0 ? "R" : "L") + altTxt
            let ly = ey + (ey < cy ? 26 : -24)
            DotType.draw(ctx, t, CGPoint(x: max(x0 + 6 + DotType.width(t, 1.7) / 2, min(x0 + w - 6 - DotType.width(t, 1.7) / 2, ex)), y: ly), 1.7, accent, anchor: .center, back: true)
        }
        // compass tape under the header
        let tapeY = max(y0, Double(top)) + 4, tw = w * 0.7, tx = cx - tw / 2
        ctx.fill(Path(roundedRect: CGRect(x: tx, y: tapeY, width: tw, height: 36), cornerRadius: 8), with: .color(.black.opacity(0.45)))
        let pxDeg = tw / 120
        var tape = Path()
        for a in stride(from: (m.facing - 60).rounded(.up), through: m.facing + 60, by: 1) where Int(a) % 5 == 0 {
            let x = cx + (a - m.facing) * pxDeg, n = (Int(a) % 360 + 360) % 360
            for k in 0..<(n % 15 == 0 ? 3 : 1) { DotType.dot(&tape, x, tapeY + 31 - Double(k) * 3.4, 0.9) }
            if n % 15 == 0 { DotType.draw(ctx, n % 45 == 0 ? Solar.dir(Double(n)) : "\(n)", CGPoint(x: x, y: tapeY + 11), 1.4, n % 90 == 0 ? accent : ink, anchor: .center) }
        }
        ctx.fill(tape, with: .color(ink))
        DotType.sun(ctx, CGPoint(x: max(tx + 6, min(tx + tw - 6, cx + d * pxDeg)), y: tapeY + 22), 2.4, below: below)
        DotType.draw(ctx, String(format: "%03.0f°", m.facing), CGPoint(x: cx, y: tapeY + 48), 1.7, ink, anchor: .center, back: true)
        // reticle
        var rt = Path()
        for k in 2...5 { let o = Double(k) * 3; for (a, b) in [(o, 0.0), (-o, 0), (0, o), (0, -o)] { DotType.dot(&rt, cx + a, cy + b, 1) } }
        ctx.fill(rt, with: .color(ink))
        // radar
        let rr = min(40, h * 0.12), rx = x0 + 14 + rr, ry = y0 + h - 34 - rr
        ctx.fill(Path(ellipseIn: CGRect(x: rx - rr, y: ry - rr, width: rr * 2, height: rr * 2)), with: .color(.black.opacity(0.5)))
        ctx.fill(DotType.dotted(DotType.ring(CGPoint(x: rx, y: ry), rr, rr, gap: 4), gap: 4, r: 0.8), with: .color(.white.opacity(0.45)))
        let nA = (-m.facing - 90) * R
        DotType.draw(ctx, "N", CGPoint(x: rx + cos(nA) * (rr + 8), y: ry + sin(nA) * (rr + 8)), 1.4, accent, anchor: .center)
        let sA = (d - 90) * R, sr = rr * (0.15 + 0.85 * (1 - max(-90, min(90, sun.alt)) / 180))
        DotType.sun(ctx, CGPoint(x: rx + cos(sA) * sr, y: ry + sin(sA) * sr), 2.4, below: below)
        // next event
        if let ev {
            let next = [(ev.goldenAM?.0, "GOLDEN HOUR"), (ev.rise, "SUNRISE"), (ev.goldenPM?.0, "GOLDEN HOUR"), (ev.set, "SUNSET")]
                .compactMap { e -> (Double, String)? in guard let t = e.0 else { return nil }; return (t, e.1) }
                .filter { $0.0 > m.minute }.min { $0.0 < $1.0 }
            if let n = next { DotType.draw(ctx, "\(n.1) IN \(Solar.hm(n.0 - m.minute))", CGPoint(x: cx, y: y0 + h - 44), 2, accent, anchor: .center, back: true) }
        }
    }

    // MARK: sphere helpers
    struct Ortho {
        let l0: Double, p0: Double, g: Double, r: Double, cx: Double, cy: Double
        func f(_ l: Double, _ q: Double) -> CGPoint? {
            let s0 = sin(p0 * R), c0 = cos(p0 * R), dl = (l - l0) * R, cp = cos(q * R), sp = sin(q * R)
            guard s0 * sp + c0 * cp * cos(dl) >= 0 else { return nil }
            let x = cp * sin(dl), y = c0 * sp - s0 * cp * cos(dl)
            return CGPoint(x: cx + r * (x * cos(g) - y * sin(g)), y: cy - r * (x * sin(g) + y * cos(g)))
        }
        func inv(_ X: Double, _ Y: Double) -> (Double, Double)? {
            let a = (X - cx) / r, b = -(Y - cy) / r, x = a * cos(g) + b * sin(g), y = -a * sin(g) + b * cos(g), p = hypot(x, y)
            guard p <= 1 else { return nil }
            if p < 1e-9 { return (l0, p0) }
            let s0 = sin(p0 * R), c0 = cos(p0 * R), c = asin(p), sc = sin(c), cc = cos(c)
            return (l0 + atan2(x * sc, p * cc * c0 - y * sc * s0) / R, asin(cc * s0 + y * sc * c0 / p) / R)
        }
    }
    static func dest(_ l: Double, _ q: Double, _ brg: Double, _ d: Double) -> (Double, Double) {
        let p1 = q * R, l1 = l * R, b = brg * R, a = d * R
        let p2 = asin(sin(p1) * cos(a) + cos(p1) * sin(a) * cos(b))
        return ((l1 + atan2(sin(b) * sin(a) * cos(p1), cos(a) - sin(p1) * sin(p2))) / R, p2 / R)
    }
    static func bearing(_ l1: Double, _ q1: Double, _ l2: Double, _ q2: Double) -> Double {
        let a = q1 * R, b = q2 * R, d = (l2 - l1) * R
        return atan2(sin(d) * cos(b), cos(a) * sin(b) - sin(a) * cos(b) * cos(d)) / R
    }
    static func gdist(_ l1: Double, _ q1: Double, _ l2: Double, _ q2: Double) -> Double {
        let a = q1 * R, b = q2 * R
        return acos(max(-1, min(1, sin(a) * sin(b) + cos(a) * cos(b) * cos((l2 - l1) * R))))
    }
}
