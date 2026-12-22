import SwiftUI
import simd

/// HINATA page. Opens with the DYNAMIC intro, then the map. Pure black, dot matrix, the same keys as the other pages.
struct HinataScreen: View {
    @ObservedObject var cam: CameraModel
    @StateObject private var m = HinataModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            GeometryReader { g in
                let land = g.size.width > g.size.height
                VStack(spacing: 8) {
                    header
                    content(land: land).frame(maxWidth: .infinity, maxHeight: .infinity)
                    footer
                }
                .padding(.horizontal, land ? 18 : 12).padding(.vertical, 8)
            }
            if m.intro {
                LiquidIntro(line: OSMKLine.hinata) { withAnimation(.easeOut(duration: 0.35)) { m.intro = false }; m.appeared() }
                    .transition(.opacity).zIndex(2)
            }
        }
        .onAppear { m.start(); Sounds.shared.safe("unfold") }
        .onDisappear { m.stop() }
    }

    // MARK: header / footer

    private var header: some View {
        HStack(spacing: 10) {
            (Text("HINATA").foregroundColor(Theme.accent) + Text(" · " + m.mode.name).foregroundColor(Theme.lit))
                .font(Theme.dot(18)).lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 6)
            ForEach(HinataModel.Mode.allCases, id: \.rawValue) { md in
                PageKey(text: md.key, on: m.mode == md) { m.mode = md }
            }
            BackWord { cam.hinataOpen = false; Haptics.tap(); Sounds.shared.safe("fold") }
        }
        .frame(height: 34)
    }

    private var footer: some View {
        let ev = events
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                PageKey(text: "LIVE", on: m.live) { m.live = true; m.nowTick() }
                Slider(value: Binding(get: { m.minute }, set: { m.live = false; m.minute = $0 }), in: 0...1439, step: 1)
                    .tint(Theme.accent)
                Text(Solar.hm(m.minute)).font(Theme.dot(16)).foregroundStyle(Theme.lit).frame(width: 64, alignment: .trailing)
            }
            Text("RISE \(Solar.hm(ev?.rise))  SET \(Solar.hm(ev?.set))  GOLDEN \(span(ev?.goldenPM))  BLUE \(span(ev?.bluePM))")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.62)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
    private func span(_ s: (Double, Double)?) -> String { s.map { "\(Solar.hm($0.0))–\(Solar.hm($0.1))" } ?? "—" }

    private var events: Solar.Events? {
        guard let lat = m.lat, let lon = m.lon else { return nil }
        return Solar.events(m.day, lat: lat, lon: lon, tz: m.tz)
    }

    // MARK: views

    @ViewBuilder private func content(land: Bool) -> some View {
        let _ = m.redraw
        if m.lat == nil {
            VStack(spacing: 10) {
                Text(m.noFix ? "NO LOCATION" : "FINDING WHERE YOU ARE…").font(Theme.dot(14)).foregroundStyle(Theme.lit)
                Text("HINATA uses your rough position (about 1 km) to work out the sun. It stays on this iPhone. If it does not come, allow Location for OSUMIKA in iOS Settings.")
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(white: 0.6)).multilineTextAlignment(.center).frame(maxWidth: 420)
            }
        } else {
            switch m.mode {
            case .map:
                let stack = land ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
                stack {
                    animated { ctx, s in HinataDraw.map(ctx, s, m) }
                        .contentShape(Rectangle()).onTapGesture { m.zoom2.toggle(); Haptics.tick(); Sounds.shared.safe("tap") }
                        .overlay(alignment: .topLeading) { Text(m.zoom2 ? "2X · PROVINCE" : "1X · COUNTRY  (TAP = 2X)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(white: 0.5)).padding(4) }
                    Canvas { ctx, s in HinataDraw.arc(ctx, s, m, events) }
                }
            case .earth:
                animated { ctx, s in HinataDraw.earth(ctx, s, m) }
            case .ar:
                ZStack {
                    HinataPreview(session: m.camera.session).clipShape(RoundedRectangle(cornerRadius: 14))
                    Canvas { ctx, s in HinataDraw.ar(ctx, s, m, events) }
                }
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

// MARK: - drawing

enum HinataDraw {
    static let R = Double.pi / 180

    // appear: dots pour in from the top left, and a light ripple runs over home while the view settles
    static func poured(_ x: Double, _ y: Double, _ s: CGSize, _ m: HinataModel) -> Double {
        let e = min(1, Date().timeIntervalSince(m.enter) / 1.0), f = e * e * (3 - 2 * e) * 1.45 - 0.15
        let pos = x / s.width * 0.62 + y / s.height * 0.38 + (Pour.n2(x * 0.02, y * 0.02) - 0.5) * 0.22
        return max(0, min(1, (f - pos) * 6))
    }
    static func ripple(_ x: Double, _ y: Double, _ m: HinataModel) -> Double {
        let e = Date().timeIntervalSince(m.enter), a = max(0, min(1, 1 - (e - 0.9) / 0.7))
        guard a > 0 else { return 1 }
        return 1 - a * 0.38 + a * 0.38 * sin((x * 0.82 + y * 0.57) * 0.045 - e * 2.2 + Pour.n2(x * 0.012, y * 0.012) * 5)
    }

    struct Dots {
        var paths = [Path](repeating: Path(), count: 5)
        mutating func add(_ b: Int, _ x: Double, _ y: Double, _ r: Double) { paths[b].addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        func fill(_ ctx: GraphicsContext, _ colors: [Color]) { for (i, p) in paths.enumerated() { ctx.fill(p, with: .color(colors[i])) } }
    }

    static func label(_ ctx: GraphicsContext, _ s: String, _ p: CGPoint, _ c: Color, size: CGFloat = 11, anchor: UnitPoint = .leading, dot: Bool = false) {
        ctx.draw(Text(s).font(dot ? Theme.dot(size) : .system(size: size, design: .monospaced)).foregroundColor(c), at: p, anchor: anchor)
    }
    static func glow(_ ctx: GraphicsContext, _ p: CGPoint, _ r: Double) {
        let g = Gradient(colors: [Color(red: 1, green: 0.95, blue: 0.86), Color(red: 1, green: 0.47, blue: 0.27).opacity(0.9), Color(red: 1, green: 0.24, blue: 0.12).opacity(0)])
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r * 3, y: p.y - r * 3, width: r * 6, height: r * 6)),
                 with: .radialGradient(g, center: p, startRadius: 0, endRadius: r * 3))
    }

    // MARK: KŌSEKI — the country, then its province at 2X. No streets: coarse on purpose.
    static func map(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel) {
        guard let g = m.geo, let lat = m.lat, let lon = m.lon else { label(ctx, "LOADING MAP…", CGPoint(x: 8, y: 20), Color(white: 0.5)); return }
        let p = g.province(lon, lat), c = g.country(ofProvince: p)
        var bb: [Double]
        if !m.zoom2 { bb = c >= 0 ? g.countries[c].box : [lon - 12, lat - 9, lon + 12, lat + 9] }
        else if p >= 0 { let b = g.provinces[p].box, mx = (b[2] - b[0]) * 0.35 + 0.15, my = (b[3] - b[1]) * 0.35 + 0.15; bb = [b[0] - mx, b[1] - my, b[2] + mx, b[3] + my] }
        else { bb = [lon - 3, lat - 2, lon + 3, lat + 2] }
        let mid = (bb[1] + bb[3]) / 2, k = cos(mid * R), pad = 20.0
        let sc = min((s.width - pad * 2) / ((bb[2] - bb[0]) * k), (s.height - pad * 2) / (bb[3] - bb[1]))
        let cx = (bb[0] + bb[2]) / 2
        let step = m.zoom2 ? 5.0 : 4.5, rd = step * 0.32
        var dots = Dots()
        var y = step / 2
        while y < s.height {
            var x = step / 2
            while x < s.width {
                let l = cx + (x - s.width / 2) / (k * sc), q = mid - (y - s.height / 2) / sc
                let id = g.province(l, q)
                if id >= 0 {
                    var bucket = 0, size = 0.42, live = false
                    if c >= 0, g.country(ofProvince: id) == c {
                        bucket = 2; size = 0.78; live = true
                        if id == p { bucket = 4; size = 1 } else if m.zoom2 { bucket = 1; size = 0.6 }
                    }
                    let pz = poured(x, y, s, m)
                    if pz > 0 {
                        let r = rd * 1.15 * size * (live ? ripple(x, y, m) : 1) * pz
                        if r > 0.35 { dots.add(bucket, x, y, r) }
                    }
                }
                x += step
            }
            y += step
        }
        dots.fill(ctx, [Color(white: 0.24), Color(white: 0.42), Color(white: 0.66), Color(white: 0.8), Color(white: 0.95)])
        // marker, snapped to a coarse grid so it never points closer than a few dots
        let sn = step * 3
        let mx = floor((s.width / 2 + (lon - cx) * k * sc) / sn) * sn + sn / 2, my = floor((s.height / 2 - (lat - mid) * sc) / sn) * sn + sn / 2
        let at = CGPoint(x: mx, y: my)
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        if sun.alt > 0 {
            var ray = Path(); ray.move(to: at); ray.addLine(to: CGPoint(x: mx + sin(sun.az * R) * 60, y: my - cos(sun.az * R) * 60))
            ctx.stroke(ray, with: .color(Color(red: 1, green: 0.7, blue: 0.42)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
        }
        for r in [12.0, 24.0] { ctx.stroke(Path(ellipseIn: CGRect(x: mx - r, y: my - r, width: r * 2, height: r * 2)), with: .color(Theme.red.opacity(0.5))) }
        glow(ctx, at, 4)
        let name = m.zoom2 && p >= 0 ? g.provinces[p].name : (c >= 0 ? g.countries[c].name : "")
        label(ctx, name.uppercased(), CGPoint(x: min(mx + 18, s.width - 160), y: my - 12), Theme.accent, size: 15, dot: true)
    }

    // MARK: the sun's arc for today
    static func arc(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel, _ ev: Solar.Events?) {
        guard let ev, let lat = m.lat, let lon = m.lon else { return }
        let t0 = max(0, (ev.civilDawn ?? 0) - 60), t1 = min(1440, (ev.civilDusk ?? 1440) + 60)
        let top = 34.0, bot = s.height - 46, pad = 22.0, maxAlt = max(15, ev.path.map { $0.1 }.max() ?? 15)
        func X(_ mm: Double) -> Double { pad + (mm - t0) / (t1 - t0) * (s.width - pad * 2) }
        func Y(_ a: Double) -> Double { bot - a / maxAlt * (bot - top) }
        for (span, c) in [(ev.goldenAM, Color.orange.opacity(0.12)), (ev.goldenPM, Color.orange.opacity(0.12)), (ev.blueAM, Color.blue.opacity(0.14)), (ev.bluePM, Color.blue.opacity(0.14))] {
            if let sp = span { ctx.fill(Path(CGRect(x: X(sp.0), y: top - 14, width: max(1, X(sp.1) - X(sp.0)), height: bot - top + 14)), with: .color(c)) }
        }
        var h = Path(); h.move(to: CGPoint(x: pad, y: Y(0))); h.addLine(to: CGPoint(x: s.width - pad, y: Y(0)))
        ctx.stroke(h, with: .color(Color(white: 0.3)))
        var p = Path(), on = false
        for (mm, a) in ev.path where mm >= t0 && mm <= t1 {
            if a > -1 { let pt = CGPoint(x: X(mm), y: Y(a)); if on { p.addLine(to: pt) } else { p.move(to: pt) }; on = true } else { on = false }
        }
        ctx.stroke(p, with: .color(Color(white: 0.8)), style: StrokeStyle(lineWidth: 1.4, dash: [5, 5]))
        for hh in stride(from: 0, through: 23, by: (t1 - t0) > 900 ? 2 : 1) {
            let mm = Double(hh * 60); guard mm >= t0, mm <= t1 else { continue }
            label(ctx, String(format: "%02d", hh), CGPoint(x: X(mm), y: bot + 14), Color(white: 0.45), size: 10, anchor: .center)
        }
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        if sun.alt > -6, m.minute >= t0, m.minute <= t1 {
            let at = CGPoint(x: X(m.minute), y: Y(max(sun.alt, -6)))
            glow(ctx, at, 7)
            label(ctx, String(format: "AZ %.0f° %@ · ALT %+.0f°", sun.az, Solar.dir(sun.az), sun.alt), CGPoint(x: min(at.x + 14, s.width - 150), y: at.y - 14), Theme.lit)
        } else {
            label(ctx, String(format: "SUN BELOW HORIZON · %.0f°", sun.alt), CGPoint(x: pad, y: 14), Color(red: 0.56, green: 0.7, blue: 1))
        }
        label(ctx, "RISE \(Solar.hm(ev.rise))", CGPoint(x: pad, y: bot + 30), Color(white: 0.7))
        label(ctx, "SET \(Solar.hm(ev.set))", CGPoint(x: s.width - pad, y: bot + 30), Color(white: 0.7), anchor: .trailing)
    }

    // MARK: TENKYŪ — the earth as a dome below, space above. It rolls up into place when it opens.
    static func earth(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel) {
        guard let lat = m.lat, let lon = m.lon else { return }
        let w = s.width, h = s.height
        ctx.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(red: 0.02, green: 0.02, blue: 0.03)))
        var seed = 7
        func rnd() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed) / 2147483647 }
        for _ in 0..<140 { let x = rnd() * w, y = rnd() * h * 0.6, a = 0.15 + 0.5 * rnd(); ctx.fill(Path(CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.white.opacity(a))) }
        let ge = min(1, Date().timeIntervalSince(m.enter) / 1.3), gu = 1 - pow(1 - ge, 3)
        let r = max(w * 0.8, 520), horizon = h * (0.5 + 0.62 * (1 - gu)), cy = horizon + r
        let back = dest(lon, lat, m.facing + 180, 66 + 70 * (1 - gu)), rot = bearing(back.0, back.1, lon, lat) * R
        let o = Ortho(l0: back.0, p0: back.1, g: rot, r: r, cx: w / 2, cy: cy)
        ctx.fill(Path(ellipseIn: CGRect(x: w / 2 - r * 1.05, y: cy - r * 1.05, width: r * 2.1, height: r * 2.1)),
                 with: .radialGradient(Gradient(colors: [Color(red: 0.35, green: 0.55, blue: 0.86).opacity(0.35), .clear]), center: CGPoint(x: w / 2, y: cy), startRadius: r * 0.98, endRadius: r * 1.05))
        ctx.fill(Path(ellipseIn: CGRect(x: w / 2 - r, y: cy - r, width: r * 2, height: r * 2)), with: .color(Color(red: 0.04, green: 0.06, blue: 0.08)))
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        if let g = m.geo {
            let home = g.country(ofProvince: g.province(lon, lat)), step = 4.2
            var dots = Dots()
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
            dots.fill(ctx, [Color(white: 0.24), .clear, Color(white: 0.6), Color(white: 0.6), Color(white: 0.95)])
        }
        if let p = o.f(lon, lat) {
            for q in [18.0, 40.0] { ctx.stroke(Path(ellipseIn: CGRect(x: p.x - q * 1.6, y: p.y - q * 0.55, width: q * 3.2, height: q * 1.1)), with: .color(Theme.red.opacity(0.7))) }
            glow(ctx, p, 5)
            label(ctx, "YOU", CGPoint(x: p.x + 14, y: p.y - 10), Theme.accent, size: 14, dot: true)
        }
        // sky: across = azimuth (±90° from where you face), up = altitude above the dome
        func sky(_ az: Double, _ alt: Double) -> CGPoint? {
            let d = (az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
            guard abs(d) <= 90 else { return nil }
            return CGPoint(x: w / 2 + d / 90 * (w / 2), y: horizon - alt / 90 * (horizon - 24))
        }
        var path = Path(), on = false
        for mm in stride(from: 0.0, through: 1440, by: 5) {
            let q = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz)
            if q.alt > 0, let pt = sky(q.az, q.alt) { if on { path.addLine(to: pt) } else { path.move(to: pt) }; on = true } else { on = false }
        }
        ctx.stroke(path, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.4, dash: [5, 6]))
        if sun.alt > 0, let pt = sky(sun.az, sun.alt) {
            glow(ctx, pt, 10)
            label(ctx, String(format: "AZ %.0f° %@ · ALT %+.0f°", sun.az, Solar.dir(sun.az), sun.alt), CGPoint(x: min(pt.x + 20, w - 170), y: pt.y), Theme.lit)
        } else {
            let d = (sun.az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
            let t = sun.alt <= 0 ? String(format: "SUN BELOW HORIZON · %.0f° · %@", sun.alt, Solar.dir(sun.az)) : (d > 0 ? String(format: "SUN → TURN RIGHT %.0f°", d) : String(format: "← SUN · TURN LEFT %.0f°", -d))
            label(ctx, t, CGPoint(x: 14, y: horizon - 18), Theme.accent, size: 12)
        }
        for a in stride(from: -90.0, through: 90, by: 45) {
            let az = (m.facing + a + 360).truncatingRemainder(dividingBy: 360)
            label(ctx, Solar.dir(az), CGPoint(x: max(10, min(w - 10, w / 2 + a / 90 * (w / 2))), y: 14), Color(white: 0.55), size: 10, anchor: .center)
        }
    }

    // MARK: SHŌJUN — game HUD over the live camera
    static func ar(_ ctx: GraphicsContext, _ s: CGSize, _ m: HinataModel, _ ev: Solar.Events?) {
        guard let lat = m.lat, let lon = m.lon else { return }
        let w = s.width, h = s.height, f = (max(w, h) / 2) / tan(m.camera.fov / 2 * R)
        let accent = Theme.red, ink = Color.white.opacity(0.9)
        func proj(_ az: Double, _ alt: Double) -> CGPoint? {
            let d = HinataModel.sky(az, alt)
            let cz = simd_dot(d, m.fwd); guard cz > 0.05 else { return nil }
            return CGPoint(x: w / 2 + simd_dot(d, m.right) / cz * f, y: h / 2 - simd_dot(d, m.up) / cz * f)
        }
        // horizon and its compass ticks
        var hz = Path(), on = false
        for a in stride(from: 0.0, through: 360, by: 3) {
            if let p = proj(a, 0) { if on { hz.addLine(to: p) } else { hz.move(to: p) }; on = true } else { on = false }
        }
        ctx.stroke(hz, with: .color(.white.opacity(0.55)), lineWidth: 1)
        for a in stride(from: 0.0, to: 360, by: 15) {
            guard let p = proj(a, 0), p.x > 0, p.x < w else { continue }
            if Int(a) % 45 == 0 { label(ctx, Solar.dir(a), CGPoint(x: p.x, y: p.y + 14), Int(a) % 90 == 0 ? accent : ink, size: 11, anchor: .center) }
            ctx.fill(Path(CGRect(x: p.x, y: p.y, width: 1, height: Int(a) % 45 == 0 ? 10 : 5)), with: .color(ink))
        }
        // today's path: amber in golden hour, blue in blue hour, dashed white by day
        var prev: CGPoint?
        for mm in stride(from: 0.0, through: 1440, by: 4) {
            let q = Solar.pos(m.day, mm, lat: lat, lon: lon, tz: m.tz)
            guard q.alt > -8, let p = proj(q.az, q.alt) else { prev = nil; continue }
            if let a = prev, abs(a.x - p.x) < w / 2 {
                var seg = Path(); seg.move(to: a); seg.addLine(to: p)
                let c: Color = q.alt >= -4 && q.alt <= 6 ? .orange : (q.alt < -4 ? Color(red: 0.45, green: 0.6, blue: 1) : .white.opacity(0.6))
                ctx.stroke(seg, with: .color(c), style: StrokeStyle(lineWidth: 2, dash: q.alt > 6 ? [5, 5] : []))
            }
            prev = p
        }
        for hh in 0..<24 {
            let q = Solar.pos(m.day, Double(hh * 60), lat: lat, lon: lon, tz: m.tz)
            guard q.alt > -4, let p = proj(q.az, q.alt) else { continue }
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(Color(red: 1, green: 0.82, blue: 0.66)))
            label(ctx, String(format: "%02d:00", hh), CGPoint(x: p.x, y: p.y - 12), ink, size: 10, anchor: .center)
        }
        // the sun: target box, or an arrow at the edge
        let sun = Solar.pos(m.day, m.minute, lat: lat, lon: lon, tz: m.tz)
        let d = (sun.az - m.facing + 540).truncatingRemainder(dividingBy: 360) - 180
        if sun.alt > -2, let p = proj(sun.az, sun.alt), p.x > 0, p.x < w, p.y > 0, p.y < h {
            glow(ctx, p, 13)
            let b = 30.0
            for (a, c) in [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)] {
                var k = Path(); k.move(to: CGPoint(x: p.x + a * b, y: p.y + c * (b - 10))); k.addLine(to: CGPoint(x: p.x + a * b, y: p.y + c * b)); k.addLine(to: CGPoint(x: p.x + a * (b - 10), y: p.y + c * b))
                ctx.stroke(k, with: .color(accent), lineWidth: 1.5)
            }
            if hypot(p.x - w / 2, p.y - h / 2) < 36 { label(ctx, "SUN LOCKED", CGPoint(x: w / 2, y: h / 2 + 56), accent, size: 18, anchor: .center, dot: true) }
            label(ctx, String(format: "AZ %.0f° · ALT %+.0f°", sun.az, sun.alt), CGPoint(x: p.x + 40, y: p.y), ink)
        } else if sun.alt > -2 {
            let ang = atan2(-(sun.alt - m.pitch), d), ex = w / 2 + cos(ang) * (w / 2 - 50), ey = h / 2 - sin(ang) * (h / 2 - 60)
            var tri = Path(); tri.move(to: CGPoint(x: 18, y: 0)); tri.addLine(to: CGPoint(x: -8, y: -11)); tri.addLine(to: CGPoint(x: -8, y: 11)); tri.closeSubpath()
            ctx.fill(tri.applying(CGAffineTransform(rotationAngle: -ang).concatenating(CGAffineTransform(translationX: ex, y: ey))), with: .color(accent))
            label(ctx, String(format: "SUN %.0f° %@", abs(d), d > 0 ? "R" : "L"), CGPoint(x: max(40, min(w - 40, ex)), y: ey + (ey < h / 2 ? 28 : -22)), accent, size: 12, anchor: .center)
        } else {
            label(ctx, String(format: "SUN BELOW HORIZON · %.0f°", sun.alt), CGPoint(x: w / 2, y: 70), accent, size: 12, anchor: .center)
        }
        // compass tape
        ctx.fill(Path(CGRect(x: w * 0.15, y: 8, width: w * 0.7, height: 38)), with: .color(.black.opacity(0.45)))
        let pxDeg = w * 0.7 / 120
        for a in stride(from: (m.facing - 60).rounded(.up), through: m.facing + 60, by: 1) where Int(a) % 5 == 0 {
            let x = w / 2 + (a - m.facing) * pxDeg, n = (Int(a) % 360 + 360) % 360
            ctx.fill(Path(CGRect(x: x, y: 40 - (n % 15 == 0 ? 10 : 5), width: 1, height: n % 15 == 0 ? 10 : 5)), with: .color(ink))
            if n % 15 == 0 { label(ctx, n % 45 == 0 ? Solar.dir(Double(n)) : "\(n)", CGPoint(x: x, y: 20), n % 90 == 0 ? accent : ink, size: 10, anchor: .center) }
        }
        glow(ctx, CGPoint(x: max(w * 0.15 + 6, min(w * 0.85 - 6, w / 2 + d * pxDeg)), y: 30), 3)
        label(ctx, String(format: "%03.0f°", m.facing), CGPoint(x: w / 2, y: 58), ink, size: 11, anchor: .center)
        // reticle
        var rt = Path()
        rt.move(to: CGPoint(x: w / 2 - 14, y: h / 2)); rt.addLine(to: CGPoint(x: w / 2 - 4, y: h / 2)); rt.move(to: CGPoint(x: w / 2 + 4, y: h / 2)); rt.addLine(to: CGPoint(x: w / 2 + 14, y: h / 2))
        rt.move(to: CGPoint(x: w / 2, y: h / 2 - 14)); rt.addLine(to: CGPoint(x: w / 2, y: h / 2 - 4)); rt.move(to: CGPoint(x: w / 2, y: h / 2 + 4)); rt.addLine(to: CGPoint(x: w / 2, y: h / 2 + 14))
        ctx.stroke(rt, with: .color(ink), lineWidth: 1)
        // radar
        let rx = 58.0, ry = h - 62, rr = 40.0
        ctx.fill(Path(ellipseIn: CGRect(x: rx - rr, y: ry - rr, width: rr * 2, height: rr * 2)), with: .color(.black.opacity(0.5)))
        ctx.stroke(Path(ellipseIn: CGRect(x: rx - rr, y: ry - rr, width: rr * 2, height: rr * 2)), with: .color(.white.opacity(0.35)))
        let nA = (-m.facing - 90) * R
        label(ctx, "N", CGPoint(x: rx + cos(nA) * (rr + 9), y: ry + sin(nA) * (rr + 9)), accent, size: 10, anchor: .center)
        if sun.alt > -6 { let sA = (d - 90) * R, sr = max(6, rr * (1 - max(0, min(90, sun.alt)) / 90)); glow(ctx, CGPoint(x: rx + cos(sA) * sr, y: ry + sin(sA) * sr), 3) }
        // next event
        if let ev {
            let next = [(ev.goldenAM?.0, "GOLDEN HOUR"), (ev.rise, "SUNRISE"), (ev.goldenPM?.0, "GOLDEN HOUR"), (ev.set, "SUNSET")]
                .compactMap { e -> (Double, String)? in guard let t = e.0 else { return nil }; return (t, e.1) }
                .filter { $0.0 > m.minute }.min { $0.0 < $1.0 }
            if let n = next { label(ctx, "\(n.1) IN \(Solar.hm(n.0 - m.minute))", CGPoint(x: w / 2, y: h - 22), accent, size: 15, anchor: .center, dot: true) }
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
