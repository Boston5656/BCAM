import SwiftUI
import QuartzCore

// MARK: - glitch: a changed value scrambles through katakana + letters, then locks in left → right

final class Glitch {
    static let shared = Glitch()
    static let pool: [Character] = Array("カメラフハッシホストンォョカメラフハッシホストン#?<>!ABCDEFGHJKMNPQRSTUVWXYZ0123456789")
    private var slots: [String: (text: String, t0: Date)] = [:]

    func render(_ key: String, _ text: String, _ now: Date) -> String {
        guard var s = slots[key] else { slots[key] = (text, .distantPast); return text }
        if s.text != text { s = (text, now); slots[key] = s }
        let e = now.timeIntervalSince(s.t0) * 1000
        if e > 420 { return text }
        let tick = Int(now.timeIntervalSinceReferenceDate * 1000 / 45)
        var out = ""
        for (i, ch) in text.enumerated() {
            if e > 110 + Double(i) * 45 || ch == " " { out.append(ch) }
            else {
                let v = Int(ch.unicodeScalars.first?.value ?? 0)
                out.append(Self.pool[abs(tick &* 7 &+ i &* 13 &+ v) % Self.pool.count])
            }
        }
        return out
    }
}

/// Capsule display whose text glitches whenever it changes.
struct GlitchPanel: View {
    var key: String
    var accent: () -> Bool = { false }
    var text: () -> String
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
            DotPanel(segments: [DotSegment(text: Glitch.shared.render(key, text(), tl.date), accent: accent())])
        }
    }
}

extension DotPix {
    mutating func text7x2(_ s: String, _ x: Int, _ y: Int, _ c: Color) {
        var cx = x
        for ch in s {
            let g = Font7.glyph(ch)
            for j in 0..<7 { for i in 0..<5 where g[j * 5 + i] {
                set(cx + i * 2, y + j * 2, c); set(cx + i * 2 + 1, y + j * 2, c)
                set(cx + i * 2, y + j * 2 + 1, c); set(cx + i * 2 + 1, y + j * 2 + 1, c)
            } }
            cx += 12
        }
    }
    mutating func clear(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int) {
        for y in y0..<(y0 + h) { for x in x0..<(x0 + w) { lit[y * cols + x] = nil } }
    }
}

// MARK: - info panel: LUT name / small details on the left / big shutter + ISO on the right

struct InfoPanel: View {
    @ObservedObject var cam: CameraModel
    @State private var car = LensCarousel()
    @State private var startX: CGFloat?
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { g in
            let p = g.size.height * 0.82 / 53
            ZStack {
                RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous)
                    .fill(Color(white: 0.012))
                    .overlay(RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .padding(.vertical, g.size.height * 0.09)
                .padding(.horizontal, g.size.height * 0.13)
            }
            .contentShape(Rectangle())
            // swipe sideways = lens page (★ lenses); flips back to the status page 1.5 s after letting go
            .gesture(DragGesture(minimumDistance: 8)
                .updating($touching) { _, s, _ in s = true }
                .onChanged { v in
                    guard !cam.isFrontLens else { return }
                    if startX == nil {
                        startX = v.startLocation.x; car.dragging = true; car.until = .distantFuture
                        if car.pos.isNaN { car.pos = 0 }
                    }
                    car.drag = Double((v.location.x - (startX ?? 0)) / p)
                }
                .onEnded { _ in
                    guard startX != nil else { return }
                    startX = nil
                    let cols = max(60, Int((g.size.width - g.size.height * 0.26) / p))
                    if case .some(let n) = car.release(cam.lensItems, mounted: cam.lensName, width: cols) { cam.mountLens(n) }
                    car.until = Date().addingTimeInterval(1.5)
                })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                guard !cam.isFrontLens else { return }
                car.cancel(); cam.lensCaseOpen = true; Haptics.tap()
            })
            // tap while the lens page shows = all lenses
            .simultaneousGesture(TapGesture().onEnded {
                guard !cam.isFrontLens, Date() < car.until else { return }
                car.cancel(); cam.lensCaseOpen = true; Haptics.tap()
            })
            .onChange(of: touching) { _, on in
                if !on { DispatchQueue.main.async { if startX != nil { startX = nil; car.cancel() } } }
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        let rows = 53
        let p = size.height / CGFloat(rows)
        guard p > 0.4 else { return }
        let cols = max(60, Int(size.width / p))
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent, SEP = Color(white: 0.22)
        let m = cam.currentMode
        if now < car.until {                                   // lens page
            let items = cam.lensItems
            car.step(items, mounted: cam.lensName, width: cols)
            for (k, n) in items.enumerated() {
                let off = car.off(k, cols)
                guard abs(off) < cols else { continue }
                px.lensCardTall(n, mounted: n == cam.lensName, fav: n.map { cam.favLenses.contains($0) } ?? false, off: off)
            }
            px.text3x("LENS", 0, 0, RED)
            let cur = items.firstIndex(where: { $0 == cam.lensName }) ?? 0
            let pg = "\(cur + 1)/\(items.count)"; px.text3x(pg, cols - Font3.w(pg), 0, Color(white: 0.4))
            px.draw(ctx, size, shape: .rect, pad: 0)
            return
        }

        // row 1: ■ LOOK NAME (scrolls when long)
        let look = cam.label("LOOK").uppercased()
        let lw = DotPix.w7(look)
        if lw <= cols - 6 { px.text7(look, 6, 0, m == "LOOK" ? RED : W) }
        else {
            let L = lw + 12, off = Int(now.timeIntervalSinceReferenceDate * 1000 / 90) % L
            px.text7(look, 6 - off, 0, W); px.text7(look, 6 - off + L, 0, W)
            px.clear(0, 0, 6, 7)
        }
        for y in 2..<5 { for x in 0..<3 { px.set(x, y, RED) } }
        for x in stride(from: 0, to: cols, by: 2) { px.set(x, 10, SEP) }

        // left: small details
        let lensRow = cam.isFrontLens ? ("FILE", cam.label("FILE")) : ("LENS", cam.lensName ?? "FREE")
        let mpRow = cam.isFrontLens ? cam.label("MP") : "\(cam.mpNow)MP"
        let left = [("WB", cam.label("WB")), ("ZOOM", Glitch.shared.render("ip.fl", cam.focalText, now)),
                    ("RATIO", cam.label("RATIO")), lensRow, ("MP", mpRow)]
        let leftW = 41
        for (i, row) in left.enumerated() {
            var c: Color = row.0 == m ? RED : (row.0 == "ZOOM" || row.0 == "LENS" ? W : MID)
            if row.0 == "MP" && !cam.isFrontLens && cam.mpNow < 8 { c = LensInk.orange }
            px.text7(String(row.1.prefix(7)), 0, 13 + i * 8, c)
        }
        for y in stride(from: 13, to: rows, by: 2) { px.set(leftW + 2, y, SEP) }

        // right: big shutter + ISO
        let x0 = leftW + 6, rw = cols - x0
        let shut = cam.isRecording ? "•" + cam.recordingTime
                 : (cam.shIdx > 0 ? Glitch.shared.render("ip.sh", cam.shutterDisplay, now) : cam.shutterDisplay)
        let sc: Color = cam.isRecording || m == "SHUTTER" ? RED : W
        if shut.count * 12 - 2 <= rw { px.text7x2(shut, cols - (shut.count * 12 - 2), 13, sc) }
        else { px.text7(shut, cols - DotPix.w7(shut), 17, sc) }
        var iso = cam.isoDisplay
        if iso.hasPrefix("ISO") { iso = String(iso.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
        if cam.isoIdx > 0 { iso = Glitch.shared.render("ip.iso", iso, now) }
        let ic: Color = m == "ISO" ? RED : W
        px.text7("ISO", x0, 44, MID)
        if iso.count * 12 - 2 <= rw - 20 { px.text7x2(iso, cols - (iso.count * 12 - 2), 37, ic) }
        else { px.text7(iso, cols - DotPix.w7(iso), 44, ic) }

        px.draw(ctx, size, shape: .rect, pad: 0)
    }
}

// MARK: - scroll strip: a dot-matrix scroll wheel (works without the Retro Bar), with momentum

final class StripState: NSObject {
    var off: Double = 0, vel: Double = 0, acc: Double = 0
    var onStep: ((Int) -> Void)?
    private var link: CADisplayLink?

    func move(_ d: Double) {
        off += d; acc += d
        while acc >= 3 { acc -= 3; onStep?(1) }
        while acc <= -3 { acc += 3; onStep?(-1) }
    }
    func fling() {
        guard abs(vel) > 0.1, link == nil else { return }
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    func halt() { vel = 0; link?.invalidate(); link = nil }
    @objc private func tick() {
        if abs(vel) < 0.05 { halt(); return }
        move(vel); vel *= 0.92
    }
}

struct ScrollStrip: View {
    var live: () -> Bool
    var onStep: (Int) -> Void
    @State private var st = StripState()
    @State private var lastY: CGFloat?
    @State private var lastT = Date()
    private let rows = 36

    var body: some View {
        GeometryReader { g in
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size) }
                }
                .padding(.vertical, g.size.width * 0.32)
                .padding(.horizontal, g.size.width * 0.12)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let dpp = Double(rows) / Double(max(1, g.size.height * 0.8))
                    let now = Date()
                    if let ly = lastY {
                        let d = Double(ly - v.location.y) * dpp     // up = more
                        st.move(d)
                        st.vel = d / max(0.008, now.timeIntervalSince(lastT)) / 60
                    } else { st.halt() }
                    lastY = v.location.y; lastT = now
                }
                .onEnded { _ in lastY = nil; st.fling() })
        }
        .onAppear { st.onStep = onStep }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        // drawn on a grid twice as fine as the scroll logic (rows): smaller, closer dots
        let R = rows * 2
        var px = DotPix(13, R)
        let H = Double(R)
        for y in 0..<R {
            var ph = (Double(y) / 2 + st.off).truncatingRemainder(dividingBy: 4)
            if ph < 0 { ph += 4 }
            if ph < 0.5 {
                let k = max(0, cos((Double(y) - (H - 1) / 2) / (H / 2) * 1.25))   // brighter in the middle, like a drum
                let c = Theme.lit.opacity(0.22 + 0.78 * k)
                for x in 2..<11 { px.set(x, y, c) }
            }
        }
        let mark = live() ? Theme.accent : Color(white: 0.4)
        for x in [0, 12] { for y in (R / 2 - 2)..<(R / 2 + 2) { px.set(x, y, mark) } }
        px.draw(ctx, size, shape: .rect, pad: 0)
    }
}
