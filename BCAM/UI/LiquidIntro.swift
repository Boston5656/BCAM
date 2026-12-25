import SwiftUI
import UIKit

/// DYNAMIC intro: sheets of poured paint slide past each other in dot matrix (upper sheet hides the lower, throws a shadow,
/// catches light on its top-left rim, patches swell and shrink), then the paint runs out along its flow until the screen
/// is pure black, and one small line of fine dots ("OSMK • …") locks in the middle. Our own pattern and code.
struct LiquidIntro: View {
    let line: [Character]
    var onDone: () -> Void
    @State private var start = Date()
    @State private var frame = IntroFrame()
    static let length = 3.3
    private let still = UIAccessibility.isReduceMotionEnabled

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
            Canvas { ctx, size in
                let e = still ? 2.6 : tl.date.timeIntervalSince(start)
                if let img = frame.image(size, e) {                                        // the paint, worked in C (PourCore.c)
                    ctx.draw(Image(decorative: img, scale: frame.scale), in: CGRect(origin: .zero, size: size))
                }
                if e > 1.95 { OSMKLine.draw(ctx, size, e - 1.95, line, still: still) }
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onDone() }
        .task {
            try? await Task.sleep(nanoseconds: UInt64((still ? 1.0 : Self.length) * 1_000_000_000))
            if !Task.isCancelled { onDone() }
        }
    }
}

/// The POUR pattern. Everything is on a fixed dot grid; only dot size (and a little brightness) changes.
enum Pour {
    private static let perm: [Int] = {
        var p = Array(0..<256), s = 1234567
        for i in stride(from: 255, to: 0, by: -1) { s = (s * 16807) % 2147483647; let j = s % (i + 1); p.swapAt(i, j) }
        return p + p
    }()
    @inline(__always) static func n2(_ x: Double, _ y: Double) -> Double {
        let fx = floor(x), fy = floor(y), xi = Int(fx) & 255, yi = Int(fy) & 255
        let xf = x - fx, yf = y - fy, u = xf * xf * (3 - 2 * xf), v = yf * yf * (3 - 2 * yf)
        @inline(__always) func h(_ a: Int, _ b: Int) -> Double { Double(perm[perm[xi + a] + yi + b]) / 255 }
        let top = h(0, 0) + (h(1, 0) - h(0, 0)) * u, bot = h(0, 1) + (h(1, 1) - h(0, 1)) * u
        return top + (bot - top) * v
    }
    @inline(__always) static func sm(_ x: Double, _ y: Double) -> Double { n2(x, y) * 0.72 + n2(x * 2.03 + 5.3, y * 2.03 + 1.7) * 0.28 }

    /// Dot sizes (0…1) for the whole grid at time `t`. `drain` ≥ 0 runs the paint out from the top-left along its flow.
    static func field(cols: Int, rows: Int, t: Double, drain: Double) -> [Float] {
        let ca = 0.82, sa = 0.57, n = 4, pad = 4, W = cols + pad * 2, H = rows + pad * 2
        var sheets = [[UInt8]](repeating: [UInt8](repeating: 0, count: W * H), count: n)
        let span = Double(cols) * ca + Double(rows) * sa
        for k in 0..<n {
            let sp = 0.05 + Double(k) * 0.035, o = Double(k) * 17.3
            for y in 0..<H { for x in 0..<W {
                let X = Double(x - pad), Y = Double(y - pad)
                let A = (X * ca + Y * sa) * 0.012 - t * sp + o, B = (-X * sa + Y * ca) * 0.05 + o * 0.3
                let f = sm(A + sm(A * 0.7 + o, B * 0.4 + t * 0.01) * 2, B * 0.6 + sm(A * 0.5 - o, B * 0.3) * 2.6)
                let band = abs((f * 2.4).truncatingRemainder(dividingBy: 1) - 0.5)
                let life = n2(A * 0.9 + Double(k) * 3.7, B * 0.25 + sin(t * 0.25 + Double(k) * 1.9) * 0.8 + t * 0.06)
                var th = (0.19 - Double(k) * 0.012) * max(0, min(1, (life - 0.25) * 2.6))
                if drain >= 0 {
                    let pos = (X * ca + Y * sa) / span + (n2(X * 0.08, Y * 0.08 + Double(k)) - 0.5) * 0.25
                    th *= max(0, min(1, (pos - drain) * 5))
                }
                if band < th { sheets[k][y * W + x] = UInt8(min(255, (th - band) * 4000)) }
            } }
        }
        @inline(__always) func at(_ k: Int, _ x: Int, _ y: Int) -> UInt8 { sheets[k][(y + pad) * W + x + pad] }
        var out = [Float](repeating: 0, count: cols * rows)
        let base: [Double] = [0.32, 0.48, 0.64, 0.82]
        for j in 0..<rows { for i in 0..<cols {
            var top = -1
            for k in stride(from: n - 1, through: 0, by: -1) where at(k, i, j) > 0 { top = k; break }
            var shadow = 0.0
            if top + 1 < n { for k in (top + 1)..<n { if at(k, i - 1, j - 1) > 0 { shadow = 1; break }; if at(k, i - 2, j - 2) > 0 { shadow = 0.6; break } } }
            var v: Double
            if top < 0 {
                v = max(0.18, 0.26 - shadow * 0.1)                                 // bare ground: fine dim dots
                if drain >= 0, (Double(i) * ca + Double(j) * sa) / span < drain + 0.1 { v = 0 }
            } else if at(top, i - 1, j - 1) == 0 || at(top, i - 1, j) == 0 || at(top, i, j - 1) == 0 {
                v = 1                                                               // the lit rim
            } else {
                let d = Double(at(top, i, j)) / 255
                v = max(0.18, base[top] * (0.6 + 0.4 * min(1, d * 3.5)) * (1 - shadow * 0.55))
            }
            out[j * cols + i] = Float(v)
        } }
        return out
    }

    /// Draws one frame of the intro: 0–1 s the paint swells in, 0.8–2 s it runs out until black.
    static func drawIntro(_ ctx: GraphicsContext, _ size: CGSize, _ e: Double) {
        let u = max(0, min(1, (e - 0.8) / 1.2))
        guard u < 1 else { return }
        let pitch: CGFloat = 7, cols = Int(size.width / pitch) + 1, rows = Int(size.height / pitch) + 1
        let grow = min(1, e / 0.5), g = grow * grow * (3 - 2 * grow)
        let f = field(cols: cols, rows: rows, t: e * 4.8 + u * u * 3, drain: u > 0 ? u * u * 1.4 - 0.2 : -1)
        draw(ctx, f, cols: cols, rows: rows, pitch: pitch, scale: g, color: Theme.lit)
    }

    /// Dots grouped by brightness so the canvas fills a handful of paths, not thousands.
    static func draw(_ ctx: GraphicsContext, _ f: [Float], cols: Int, rows: Int, pitch: CGFloat, scale: Double, color: Color) {
        var paths = [Path](repeating: Path(), count: 5)
        let R = pitch * 0.5
        for j in 0..<rows { for i in 0..<cols {
            let k = Double(f[j * cols + i]) * scale
            guard k >= 0.06 else { continue }
            let r = R * CGFloat(min(1, k)), x = CGFloat(i) * pitch + pitch / 2, y = CGFloat(j) * pitch + pitch / 2
            paths[min(4, Int(k * 5))].addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        } }
        for (b, p) in paths.enumerated() { ctx.fill(p, with: .color(color.opacity(0.3 + 0.7 * pow(Double(b + 1) / 5, 2)))) }
    }
}

/// One picture of the paint per frame, kept in one bitmap (the C writes straight into it).
final class IntroFrame {
    let scale: CGFloat = 2
    private let pour = PourFrame()
    private var ctx: CGContext?, key = ""

    func image(_ size: CGSize, _ e: Double) -> CGImage? {
        guard PourFrame.phase(e) != nil else { return nil }
        let w = max(1, Int(size.width * scale)), h = max(1, Int(size.height * scale))
        if key != "\(w)x\(h)" || ctx == nil {
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            key = "\(w)x\(h)"
        }
        guard let ctx, let data = ctx.data else { return nil }
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        UIColor(Theme.lit).getRed(&r, green: &g, blue: &b, alpha: &a)
        pour.render(data.assumingMemoryBound(to: UInt8.self), stride: ctx.bytesPerRow, w: w, h: h, pitch: 7 * scale, e: e,
                    rgb: (UInt8(r * 255), UInt8(g * 255), UInt8(b * 255)))
        return ctx.makeImage()
    }
}
