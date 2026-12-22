import SwiftUI
import UIKit
import CoreMotion

// MARK: - sensors shared by the donut dial (not @Published: the dial reads them every frame)

final class Meter {
    static let shared = Meter()
    private let mm = CMMotionManager()
    private var users = 0
    /// Gravity in device coordinates (portrait axes). Upright landscape-right ≈ (-1, 0, 0).
    var g = SIMD3<Double>(-1, 0, 0)
    /// Microphone level in dB (AVCaptureAudioChannel.averagePowerLevel), -160…0.
    var audioL: Float = -160
    var audioR: Float = -160
    var channels = 1

    func startMotion() {
        users += 1
        guard users == 1, mm.isDeviceMotionAvailable else { return }
        mm.deviceMotionUpdateInterval = 1.0 / 30
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            self?.g = SIMD3(m.gravity.x, m.gravity.y, m.gravity.z)
        }
    }

    func stopMotion() {
        users = max(0, users - 1)
        if users == 0 { mm.stopDeviceMotionUpdates() }
    }

    var dbText: String {
        let d = max(audioL, audioR)
        return d.isFinite ? "\(Int(max(-60, d).rounded()))DB" : "-60DB"
    }
}

// MARK: - dot bitmap

enum DotShape { case rect, circle, capsule }

struct DotPix {
    let cols: Int, rows: Int
    var lit: [Int: Color] = [:]
    init(_ cols: Int, _ rows: Int) { self.cols = cols; self.rows = rows }

    mutating func set(_ x: Int, _ y: Int, _ c: Color) {
        guard x >= 0, y >= 0, x < cols, y < rows else { return }
        lit[y * cols + x] = c
    }
    static func w7(_ s: String) -> Int { max(0, s.count * 6 - 1) }
    mutating func text7(_ s: String, _ x: Int, _ y: Int, _ c: Color) {
        var cx = x
        for ch in s {
            let g = Font7.glyph(ch)
            for j in 0..<7 { for i in 0..<5 where g[j * 5 + i] { set(cx + i, y + j, c) } }
            cx += 6
        }
    }
    mutating func center7(_ s: String, _ y: Int, _ c: Color) { text7(s, (cols - Self.w7(s)) / 2, y, c) }

    static let mini: [Character: String] = [
        "P": "110101110100100", "H": "101101111101101", "O": "010101101101010", "T": "111010010010010",
        "V": "101101101101010", "I": "111010010010111", "D": "110101101101110", "E": "111100110100111"]
    mutating func text3(_ s: String, _ x: Int, _ y: Int, _ c: Color) {
        var cx = x
        for ch in s {
            if let g = Self.mini[ch] {
                for (k, b) in g.enumerated() where b == "1" { set(cx + k % 3, y + k / 3, c) }
            }
            cx += 4
        }
    }
    mutating func bitmap(_ rows: [String], _ x: Int, _ y: Int, _ c: Color) {
        for (j, r) in rows.enumerated() { for (i, v) in r.enumerated() where v != "." { set(x + i, y + j, c) } }
    }

    func draw(_ ctx: GraphicsContext, _ size: CGSize, shape: DotShape, pad: CGFloat = 0.6) {
        let p = min(size.width / (CGFloat(cols) + pad * 2), size.height / (CGFloat(rows) + pad * 2))
        guard p > 0.3 else { return }
        let ox = (size.width - p * CGFloat(cols)) / 2, oy = (size.height - p * CGFloat(rows)) / 2
        // the unlit grid never changes → drawn once per size and reused; each frame only draws the lit dots
        if let grid = DotGridCache.image(cols: cols, rows: rows, shape: shape, size: size, p: p, ox: ox, oy: oy) {
            ctx.draw(grid, in: CGRect(origin: .zero, size: size))
        }
        var groups = [Color: Path]()
        let r = p * 0.38
        for (i, c) in lit {
            let x = i % cols, y = i / cols
            guard DotGridCache.inside(x, y, cols, rows, shape) else { continue }
            let fx = CGFloat(x) + 0.5, fy = CGFloat(y) + 0.5
            groups[c, default: Path()].addEllipse(in: CGRect(x: ox + fx * p - r, y: oy + fy * p - r, width: 2 * r, height: 2 * r))
        }
        for (c, path) in groups { ctx.fill(path, with: .color(c)) }
    }
}

enum DotGridCache {
    private static var cache: [String: Image] = [:]
    private static let lock = NSLock()

    static func inside(_ x: Int, _ y: Int, _ cols: Int, _ rows: Int, _ shape: DotShape) -> Bool {
        let fx = Double(x) + 0.5, fy = Double(y) + 0.5
        switch shape {
        case .circle:
            let dx = fx - Double(cols) / 2, dy = fy - Double(rows) / 2
            return dx * dx + dy * dy <= pow(Double(cols) / 2 - 0.25, 2)
        case .capsule:
            let R = Double(rows) / 2, xc = min(max(fx, R), Double(cols) - R)
            return hypot(fx - xc, fy - R) <= R - 0.1
        case .rect: return true
        }
    }

    static func image(cols: Int, rows: Int, shape: DotShape, size: CGSize, p: CGFloat, ox: CGFloat, oy: CGFloat) -> Image? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let key = "\(cols)x\(rows)|\(shape)|\(Int(size.width * 4))x\(Int(size.height * 4))|\(Int(p * 1000))"
        lock.lock(); defer { lock.unlock() }
        if let img = cache[key] { return img }
        if cache.count > 80 { cache.removeAll() }
        let fmt = UIGraphicsImageRendererFormat.preferred()
        fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { g in
            let cg = g.cgContext
            cg.setFillColor(UIColor(Theme.dimDot).cgColor)
            let r = p * 0.21
            for y in 0..<rows {
                for x in 0..<cols where inside(x, y, cols, rows, shape) {
                    cg.fillEllipse(in: CGRect(x: ox + (CGFloat(x) + 0.5) * p - r, y: oy + (CGFloat(y) + 0.5) * p - r, width: 2 * r, height: 2 * r))
                }
            }
        }
        let img = Image(uiImage: ui)
        cache[key] = img
        return img
    }
}

enum DotIcons {
    static let sun = ["....X....", ".X.....X.", "...XXX...", "..XXXXX..", "X.XXXXX.X", "..XXXXX..", "...XXX...", ".X.....X.", "....X...."]
    static let photo = ["....XXXX.....", "XXXXXXXXXXXXX", "X...........X", "X....XXX....X", "X...X...X...X",
                        "X...X...X..XX", "X...X...X...X", "X....XXX....X", "X...........X", "XXXXXXXXXXXXX"]
    static let video = ["XXXXXXXXX.....", "X.......X...XX", "X.......X..XXX", "X.......X.XXXX", "X.......XXXXXX",
                        "X.......X.XXXX", "X.......X..XXX", "X.......X...XX", "XXXXXXXXX....."]
    static let play = ["XX......", "XXXX....", "XXXXXX..", "XXXXXXXX", "XXXXXX..", "XXXX....", "XX......"]
}

/// HINATA on its own key: one press in, one press out.
struct SunKey: View {
    @ObservedObject var cam: CameraModel
    var body: some View {
        ScreenKey(cols: 13, rows: 13, action: {
            Haptics.tap()
            if cam.hinataOpen { cam.hinataOpen = false; Sounds.shared.safe("fold") } else { cam.hinataOpen = true }
        }) { px, _ in
            px.bitmap(DotIcons.sun, 2, 2, cam.hinataOpen ? Theme.accent : Theme.lit)
        }
    }
}

// MARK: - metal key with a black dot-matrix face

struct ScreenKey: View {
    var wide = false
    var aspect: CGFloat? = nil
    var shape: DotShape = .circle
    var cols = 21, rows = 21
    var live = false
    var fps: Double = 30
    var held = false                        // pressed from outside
    var onDown: (() -> Void)? = nil
    /// Finger dragged right → left across the key: runs this instead of `action`.
    var onSwipe: (() -> Void)? = nil
    var action: () -> Void
    var paint: (inout DotPix, Date) -> Void
    @State private var pressed = false

    var body: some View {
        let pressed = self.pressed || held
        return GeometryReader { g in
            let ar = aspect ?? (wide ? 1.7 : 1)
            let h = min(g.size.height, g.size.width / ar)
            ZStack {
                SkinFill(a: 0.52, b: 0.93).clipShape(Capsule())
                SkinFill(a: pressed ? 0.80 : 0.97, b: pressed ? 0.62 : 0.72).clipShape(Capsule())
                    .overlay(Image(uiImage: Noise.image).resizable(resizingMode: .tile).opacity(0.3).blendMode(.overlay).clipShape(Capsule()))
                    .padding(h * 0.045)
                    .shadow(color: .black.opacity(pressed ? 0.15 : 0.3), radius: h * 0.025, y: h * (pressed ? 0.005 : 0.02))
                Capsule()
                    .fill(Color(white: 0.015))
                    .overlay(Capsule().strokeBorder(Color.black, lineWidth: 1.2))
                    .overlay(face.padding(h * 0.05).clipShape(Capsule()))
                    .padding(h * 0.11)
                    .scaleEffect(pressed ? 0.975 : 1)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(aspect ?? (wide ? 1.7 : 1), contentMode: .fit)
        .contentShape(Rectangle())          // whole key box counts as a press (round edges were easy to miss)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !self.pressed { self.pressed = true; Haptics.tap(); Sounds.shared.safe("press"); onDown?() } }
                .onEnded { v in
                    self.pressed = false
                    if let onSwipe, v.translation.width < -16, abs(v.translation.width) > abs(v.translation.height) { onSwipe() } else { action() }
                }
        )
    }

    @ViewBuilder private var face: some View {
        if live {
            TimelineView(.animation(minimumInterval: 1 / fps)) { tl in canvas(tl.date) }
        } else {
            canvas(Date())
        }
    }

    private func canvas(_ d: Date) -> some View {
        Canvas { ctx, size in
            var px = DotPix(cols, rows)
            paint(&px, d)
            px.draw(ctx, size, shape: shape)
        }
    }
}

// MARK: - donut dial: dot-matrix ring (level · water fill · sound meter)

final class WaterState {
    var lv: Double? = nil
    var agit = 0.25
    var vuL = 0.0, vuR = 0.0, vuAgit = 0.3, peak = 0.0, peakT = Date.distantPast
}

struct Dial: View {
    var fraction: Double
    var recording: Bool
    var onStep: (Int) -> Void
    var onCenterDown: () -> Void = {}
    var onCenter: () -> Void
    @State private var acc: Double = 0
    private enum Way { case round, up, side }
    @State private var way: Way?
    @State private var lastP: CGPoint?
    @State private var lastStep = Date.distantPast
    @State private var water = WaterState()

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                SkinFill(a: 0.98, b: 0.55, start: .topLeading, end: .bottomTrailing).clipShape(Circle())
                    .shadow(color: .black.opacity(0.35), radius: s * 0.03, y: s * 0.02)
                Circle()
                    .fill(Color(white: 0.015))
                    .overlay(Circle().strokeBorder(Color.black, lineWidth: 1.2))
                    .padding(s * 0.045)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .padding(s * 0.045)
                SkinFill(a: 0.45, b: 0.97, start: .topLeading, end: .bottomTrailing).clipShape(Circle())
                    .frame(width: s * 0.40, height: s * 0.40)
                MetalKey(onDown: onCenterDown, action: onCenter) { EmptyView() }
                    .frame(width: s * 0.36, height: s * 0.36)
            }
            .frame(width: s, height: s)
            .position(x: g.size.width / 2, y: g.size.height / 2)
            .contentShape(Circle().inset(by: -10))              // a finger half beside it counts
            .highPriorityGesture(                       // drags win over the centre key; a plain tap still reaches it
                DragGesture(minimumDistance: 4)
                    .onChanged { v in follow(v, CGPoint(x: g.size.width / 2, y: g.size.height / 2), s) }
                    .onEnded { _ in way = nil; lastP = nil; acc = 0 }
            )
        }
        .onChange(of: fraction) { _, _ in lastStep = Date() }   // grip knobs fill the water too
        .onAppear { Meter.shared.startMotion() }
        .onDisappear { Meter.shared.stopMotion() }
    }

    /// Round the ring like a real dial, or straight across it (also from the centre): up or right = more.
    private func follow(_ v: DragGesture.Value, _ c: CGPoint, _ s: CGFloat) {
        let p = v.location
        guard let w = way, let l = lastP else {
            let a = v.startLocation, r = hypot(a.x - c.x, a.y - c.y)
            let dx = p.x - a.x, dy = p.y - a.y, far = max(0.1, hypot(dx, dy))
            let along = r > 1 ? (-(a.y - c.y) * dx + (a.x - c.x) * dy) / (r * far) : 0          // +1 = clockwise round the ring, 0 = straight in or out
            if r > s * 0.19, abs(along) > 0.5 { way = .round; turn(along > 0 ? 1 : -1) }             // the first step comes at once
            else if abs(dy) >= abs(dx) { way = .up; turn(dy < 0 ? 1 : -1) }
            else { way = .side; turn(dx > 0 ? 1 : -1) }
            acc = 0; lastP = p
            return
        }
        lastP = p
        switch w {
        case .up: acc += Double((l.y - p.y) / 10)
        case .side: acc += Double((p.x - l.x) / 10)
        case .round:
            guard hypot(p.x - c.x, p.y - c.y) > s * 0.1 else { return }
            var d = (atan2(p.y - c.y, p.x - c.x) - atan2(l.y - c.y, l.x - c.x)) * 180 / .pi
            if d > 180 { d -= 360 }
            if d < -180 { d += 360 }
            acc += d / 12
        }
        while acc >= 1 { acc -= 1; turn(1) }
        while acc <= -1 { acc += 1; turn(-1) }
    }

    private func turn(_ d: Int) {
        lastStep = Date()
        onStep(d); Haptics.tap()                              // the sound comes from what it changes (CameraSound)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        let S = min(size.width, size.height)
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let rOut = S * 0.455, rIn = S * 0.245
        let ringsN = 8                                  // finer: more, smaller dots
        let pitch = (rOut - rIn) / CGFloat(ringsN - 1)
        let t = now.timeIntervalSinceReferenceDate * 1000
        let W = Theme.lit, RED = Theme.accent, BODY = Theme.litMid, REF = Color(white: 0.34), SPLASH = Color(white: 0.45)
        let adjusting = now.timeIntervalSince(lastStep) < 1.2
        let vu = recording && !adjusting
        let ws = water

        // water level (normalised: y from -1 top to +1 bottom, in units of rOut)
        let lv0 = ws.lv ?? fraction
        let dv = fraction - lv0
        ws.lv = lv0 + dv * 0.12
        ws.agit = max(0.25, ws.agit * 0.97 + abs(dv) * 6)
        let amp = min(0.075, 0.016 + ws.agit * 0.04)
        let yw = 1.03 - (ws.lv ?? 0) * 2.06

        // sound
        if vu {
            let m = Meter.shared
            func norm(_ d: Float) -> Double { d.isFinite ? max(0, min(1, (Double(d) + 60) / 60)) : 0 }
            func ease(_ cur: Double, _ tg: Double) -> Double { tg > cur ? cur + (tg - cur) * 0.5 : cur + (tg - cur) * 0.08 }
            let pL = ws.vuL, pR = ws.vuR
            ws.vuL = ease(ws.vuL, norm(m.audioL)); ws.vuR = ease(ws.vuR, norm(m.audioR))
            ws.vuAgit = max(0.3, ws.vuAgit * 0.93 + (abs(ws.vuL - pL) + abs(ws.vuR - pR)) * 12)
            let mx = max(ws.vuL, ws.vuR)
            if mx >= ws.peak || now.timeIntervalSince(ws.peakT) > 1.5 { ws.peak = mx; ws.peakT = now }
        }
        let stereo = Meter.shared.channels > 1

        // level
        let gv = Meter.shared.g
        let flat = abs(gv.z) > 0.85
        let roll = -atan2(-gv.y, -gv.x) * 180 / .pi
        let tiltDir = atan2(-gv.y, gv.x) * 180 / .pi
        let tiltMag = asin(min(1, hypot(gv.x, gv.y))) * 180 / .pi
        let isLevel = flat ? tiltMag < 1 : abs(roll) < 0.8

        func angDiff(_ a: Double, _ b: Double) -> Double {
            var d = (a - b).truncatingRemainder(dividingBy: 360)
            if d > 180 { d -= 360 }; if d < -180 { d += 360 }
            return abs(d)
        }

        var dim = Path()
        var groups = [Color: Path]()
        for ri in 0..<ringsN {
            let r = rIn + pitch * CGFloat(ri)
            let rq = Int((Double(ri) * 4 / Double(ringsN - 1)).rounded())     // ring on the old 5-ring scale
            let n = Int((2 * .pi * r / pitch).rounded())
            for k in 0..<n {
                let a = Double(k) / Double(n) * 360       // 0 = top, clockwise
                let sx = sin(a * .pi / 180), sy = -cos(a * .pi / 180)
                let xn = sx * Double(r / rOut), y = sy * Double(r / rOut)   // normalised, y down (-1 top … +1 bottom)
                var col: Color? = nil
                if adjusting {
                    let surf = yw + amp * sin(xn * 8 + t * 0.007) + amp * 0.45 * sin(xn * 17 - t * 0.011)
                    if y > surf + 0.07 { col = BODY } else if y > surf { col = W }
                    else if y > surf - 0.04, sin(xn * 30 + t * 0.02) > 0.85, ws.agit > 0.6 { col = SPLASH }
                    if col != nil, fraction >= 0.999, y < 0.15 { col = RED }
                    if fraction <= 0.001 { col = nil }
                } else if vu {
                    let lvl = stereo ? (xn < 0 ? ws.vuL : ws.vuR) : max(ws.vuL, ws.vuR)
                    let am = min(0.08, 0.012 + ws.vuAgit * 0.024)
                    let surf = 1.03 - lvl * 2.06 + am * sin(xn * 9.5 + t * 0.012) + am * 0.5 * sin(xn * 20 - t * 0.017)
                    if y > surf + 0.07 { col = BODY } else if y > surf { col = W }
                    if col != nil, y < 1.03 - 0.85 * 2.06 { col = RED }
                    let ypk = 1.03 - ws.peak * 2.06
                    if col == nil, ri == ringsN - 1, abs(y - ypk) < 0.05, ws.peak > 0.05 { col = RED }
                    if col == nil, stereo, abs(xn) < 0.025, rq >= 1 { col = Color(white: 0.2) }
                } else if flat {
                    if isLevel {
                        if rq == 2 || rq == 3 { col = RED } else if ri == ringsN - 1, k % 3 == 0 { col = Color(red: 0.35, green: 0.1, blue: 0.09) }
                    } else {
                        let span = min(150, 12 + tiltMag * 10)
                        let on = angDiff(a, tiltDir) <= span / 2
                        if on { col = rq <= min(4, Int(tiltMag / 2.5)) + 1 ? W : Color(white: 0.23) }
                        if !on, ri == ringsN - 1, k % max(1, n / 8) == 0 { col = REF }
                    }
                } else {
                    let h1 = 90 + roll, h2 = 270 + roll
                    if angDiff(a, h1) <= 14 || angDiff(a, h2) <= 14 { col = isLevel ? RED : W }
                    else if angDiff(a, 90) < 1.8 || angDiff(a, 270) < 1.8 { col = REF }
                    else if ri == ringsN - 1, angDiff(a, 0) <= 3 { col = Color(white: 0.27) }
                }
                let p = CGPoint(x: c.x + CGFloat(sx) * r, y: c.y + CGFloat(sy) * r)
                let rad = pitch * (col == nil ? 0.2 : 0.36)
                let rect = CGRect(x: p.x - rad, y: p.y - rad, width: rad * 2, height: rad * 2)
                if let col { groups[col, default: Path()].addEllipse(in: rect) } else { dim.addEllipse(in: rect) }
            }
        }
        ctx.fill(dim, with: .color(Theme.dimDot))
        for (col, path) in groups { ctx.fill(path, with: .color(col)) }
    }
}
