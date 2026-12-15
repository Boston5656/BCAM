import SwiftUI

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
    /// Narrow strip: no year in the date.
    var short = false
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
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .padding(.vertical, g.size.height * 0.12)
                .padding(.horizontal, g.size.width * 0.035)
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ date: Date) {
        let rows = 15
        let p = size.height / CGFloat(rows)
        guard p > 0.5 else { return }
        let cols = Int(size.width / p)
        let ox = (size.width - CGFloat(cols) * p) / 2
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

        if let info = info {
            text(info, d1 + 3, Theme.lit, d1 + 3, cols - 2)
            drawDots(ctx, rows: rows, cols: cols, p: p, ox: ox, lit: lit)
            return
        }
        let str = (short ? Self.fmtShort : Self.fmt).string(from: date)
        let tw = str.count * 6 - 1
        let lo = d1 + 3, hi = lo + tw + 2, d2 = hi + 2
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
        for y in 2..<(rows - 2) { put(d2, y, sep) }

        let h0 = d2 + 3, hw = max(8, cols - 2 - h0)
        let top = 2, bot = rows - 3, hh = bot - top + 1
        let hist = LiveData.shared.hist
        if !hist.isEmpty {
            for i in 0..<hw {
                let src = min(hist.count - 1, Int(Double(i) / Double(hw) * Double(hist.count)))
                let v = hist[src].isFinite ? max(0, min(1, hist[src])) : 0
                let n = Int((Double(v) * Double(hh)).rounded())
                let clip = (i < 2 || i > hw - 3) && v > 0.35
                for k in 0..<n { put(h0 + i, bot - k, clip ? Theme.accent : (k == n - 1 ? Theme.lit : Color(white: 0.72))) }
            }
        }
        for f in [0.0, 0.25, 0.5, 0.75, 1.0] { put(h0 + Int((f * Double(hw - 1)).rounded()), rows - 2, Color(white: 0.33)) }

        drawDots(ctx, rows: rows, cols: cols, p: p, ox: ox, lit: lit)
    }

    private func drawDots(_ ctx: GraphicsContext, rows: Int, cols: Int, p: CGFloat, ox: CGFloat, lit: [Int: Color]) {
        var dim = Path()
        var groups = [Color: Path]()
        for j in 0..<rows {
            for i in 0..<cols {
                let c = lit[j * cols + i]
                let r = p * (c == nil ? 0.2 : 0.38)
                let rect = CGRect(x: ox + (CGFloat(i) + 0.5) * p - r, y: (CGFloat(j) + 0.5) * p - r, width: 2 * r, height: 2 * r)
                if let c = c { groups[c, default: Path()].addEllipse(in: rect) } else { dim.addEllipse(in: rect) }
            }
        }
        ctx.fill(dim, with: .color(Color(white: 0.08)))
        for (c, path) in groups { ctx.fill(path, with: .color(c)) }
    }
}
