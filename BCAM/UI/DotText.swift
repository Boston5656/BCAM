import SwiftUI
import QuartzCore

struct DotSegment {
    var text: String
    var accent = false
}

/// Centred 5×7 dot-matrix text on a grid of dim dots.
struct DotText: View {
    var segments: [DotSegment]
    var rows = 11

    var body: some View {
        Canvas { ctx, size in
            var chars: [(Character, Bool)] = []
            for s in segments { for c in s.text { chars.append((c, s.accent)) } }
            let tw = max(1, chars.count * 6 - 1)
            let p = min(size.height / CGFloat(rows), size.width / CGFloat(tw + 4))
            guard p > 0.5 else { return }
            let cols = Int(size.width / p)
            let ox = (size.width - CGFloat(cols) * p) / 2
            let oy = (size.height - CGFloat(rows) * p) / 2
            var lit = [Int: Bool]()
            let sx = (cols - tw) / 2, sy = (rows - 7) / 2
            for (k, item) in chars.enumerated() {
                let g = Font7.glyph(item.0)
                for y in 0..<7 {
                    for x in 0..<5 where g[y * 5 + x] {
                        let i = sx + k * 6 + x
                        if i >= 0 && i < cols { lit[(sy + y) * cols + i] = item.1 }
                    }
                }
            }
            var dim = Path(), on = Path(), acc = Path()
            for j in 0..<rows {
                for i in 0..<cols {
                    let c = lit[j * cols + i]
                    let r = p * (c == nil ? 0.19 : 0.36)
                    let rect = CGRect(x: ox + (CGFloat(i) + 0.5) * p - r, y: oy + (CGFloat(j) + 0.5) * p - r, width: 2 * r, height: 2 * r)
                    if let a = c { if a { acc.addEllipse(in: rect) } else { on.addEllipse(in: rect) } } else { dim.addEllipse(in: rect) }
                }
            }
            ctx.fill(dim, with: .color(Theme.dimDot))
            ctx.fill(on, with: .color(Theme.lit))
            ctx.fill(acc, with: .color(Theme.accent))
        }
    }
}

/// Bottom LED strip: name │ clock (blinks + slides in every 5 s) │ live histogram.
struct LEDBar: View {
    var hist: [Float]
    var name = "ホ゛ストン"
    /// When set (gallery), replaces the clock and histogram.
    var info: String? = nil
    /// Short message (FN ON, ABOUT, RESET…): takes the place of the clock while it lasts.
    var note = ""
    @State private var ease = HistEase()
    /// Narrow strip: no year in the date.
    var short = false
    var showHist = true
    private static let fmtShort: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Bangkok")
        f.dateFormat = "HH:mm 'BKK' dd-MM"
        return f
    }()
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Bangkok")
        f.dateFormat = "HH:mm 'BKK' dd-MM-yyyy"
        return f
    }()

    var body: some View {
        GeometryReader { g in
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .padding(.vertical, g.size.height * 0.12)
                .padding(.horizontal, g.size.width * 0.035)
            }
        }
    }

    /// Only what the 5×7 font can show.
    static func plain(_ s: String) -> String {
        String(s.replacingOccurrences(of: "·", with: "•").map { Font7.has($0) ? $0 : " " })
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ date: Date) {
        let rows = 15
        let p = size.height / CGFloat(rows)
        guard p > 0.5 else { return }
        let cols = Int(size.width / p)
        var lit = [Int: Color]()
        func put(_ i: Int, _ j: Int, _ c: Color) { if i >= 0 && i < cols && j >= 0 && j < rows { lit[j * cols + i] = c } }
        let gy = 4
        func text(_ s: String, _ cx: Int, _ c: Color, _ lo: Int = Int.min, _ hi: Int = Int.max) {
            for (k, ch) in s.enumerated() {
                let g = Font7.glyph(ch)
                for y in 0..<7 { for x in 0..<5 where g[y * 5 + x] {
                    let X = cx + k * 6 + x
                    if X >= lo && X < hi { put(X, gy + y, c) }
                } }
            }
        }
        let sep = Color(white: 0.42)
        text(name, 2, Theme.lit)
        let d1 = 2 + name.count * 6 + 2
        for y in 2..<(rows - 2) { put(d1, y, sep) }

        let msg = Self.plain(note)
        let msgNow = Glitch.shared.render("strip.note", msg, date)      // also called while empty, so the next message scrambles in
        if !msg.isEmpty {
            let a = d1 + 3, b = cols - 2, w = msg.count * 6 - 1
            if w <= b - a { text(msgNow, a, Theme.accent, a, b) }
            else {
                let L = w + 18, off = Int(date.timeIntervalSinceReferenceDate * 1000 / 45) % L
                text(msg, a - off, Theme.accent, a, b); text(msg, a - off + L, Theme.accent, a, b)
            }
            drawDots(ctx, size, rows: rows, cols: cols, lit: lit)
            return
        }
        if let info = info {
            text(info, d1 + 3, Theme.lit, d1 + 3, cols - 2)
            drawDots(ctx, size, rows: rows, cols: cols, lit: lit)
            return
        }
        let str = (short ? Self.fmtShort : Self.fmt).string(from: date)
        let tw = str.count * 6 - 1
        // histogram: a fixed share of the strip on the right; the clock sits centred in the space between
        let hw = !showHist ? 0 : short ? max(8, min(cols - 2 - (d1 + tw + 8), 46)) : max(46, Int(Double(cols) * 0.27))
        let h0 = cols - 2 - hw, d2 = showHist ? h0 - 3 : cols
        let lo = short && showHist ? d1 + 3 : max(d1 + 3, (d1 + 3 + min(d2, cols - 1) - 2 - tw) / 2), hi = lo + tw + 2
        let e = (date.timeIntervalSinceReferenceDate * 1000).truncatingRemainder(dividingBy: 5000)
        var show = true
        var cx = lo
        if e >= 4000 {
            let a = e - 4000
            if a < 450 { show = Int(a / 75) % 2 == 1 } else {
                let k = (a - 450) / 550, ez = 1 - pow(1 - k, 3)
                cx = Int((Double(lo) + Double(cols - lo) * (1 - ez)).rounded())
            }
        }
        if show { text(str, cx, Theme.lit, lo, hi) }
        guard showHist else { drawDots(ctx, size, rows: rows, cols: cols, lit: lit); return }
        for y in 2..<(rows - 2) { put(d2, y, sep) }

        let top = 2, bot = rows - 3, hh = bot - top + 1
        let hist = ease.step(LiveData.shared.hist)
        if hist.count > 1 {
            for i in 0..<hw {
                let f = Double(i) / Double(max(1, hw - 1)) * Double(hist.count - 1)
                let s0 = min(hist.count - 2, Int(f)), fr = Float(f - Double(s0))
                let v = hist[s0] * (1 - fr) + hist[s0 + 1] * fr
                let tall = Double(v) * Double(hh), n = Int(tall)
                let clip = (i < 2 || i > hw - 3) && v > 0.35
                for k in 0..<n { put(h0 + i, bot - k, clip ? Theme.accent : (k == n - 1 ? Theme.lit : Color(white: 0.72))) }
                let part = Int((tall - Double(n)) * 5)                  // the next dot fades in (5 steps) before it counts as lit
                if part > 0 && n < hh { put(h0 + i, bot - n, (clip ? Theme.accent : Theme.lit).opacity(Double(part) * 0.2)) }
            }
        }
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] { put(h0 + Int((f * Double(hw - 1)).rounded()), rows - 2, Color(white: 0.33)) }

        drawDots(ctx, size, rows: rows, cols: cols, lit: lit)
    }

    private func drawDots(_ ctx: GraphicsContext, _ size: CGSize, rows: Int, cols: Int, lit: [Int: Color]) {
        var px = DotPix(cols, rows)
        px.lit = lit
        px.draw(ctx, size, shape: .rect, pad: 0)          // unlit dots come from the cached grid → cheap enough for every frame
    }
}

/// Histogram that glides between measurements instead of jumping.
final class HistEase {
    private var v = [Float](repeating: 0, count: 64)
    private var t = CACurrentMediaTime()

    func step(_ target: [Float]) -> [Float] {
        let now = CACurrentMediaTime(), dt = min(0.1, max(0, now - t)); t = now
        guard target.count == v.count else { return target }
        let k = Float(1 - exp(-dt * 11))
        for i in v.indices where target[i].isFinite { v[i] += (max(0, min(1, target[i])) - v[i]) * k }
        return v
    }
}
