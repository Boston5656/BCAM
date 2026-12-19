import SwiftUI

/// The Camera Control notch: a dark bay cut into the body where iOS draws its own overlay for the side button.
/// Its floor carries OSMK • METER (tap = measure · tap twice = use it · hold = AUTO).
/// A little screen under it is the home of iOS's value label ("2×", "1/80"…): our own value shows there until iOS covers it.
struct CCNotch: View {
    enum Edge { case top, right }
    @ObservedObject var cam: CameraModel
    var edge: Edge
    var size: CGSize                 // whole screen
    var depth: CGFloat = 16
    var tabAt: CGFloat? = nil        // where the little screen sits along the long side (nil = middle of the bay)

    // along the long side (estimated from iOS's overlay; the same place on 16 / 17 Pro)
    static let from: CGFloat = 0.582, to: CGFloat = 0.782, mid: CGFloat = 0.686
    private var L: CGFloat { edge == .top ? size.width : size.height }
    private let slope: CGFloat = 14

    var body: some View {
        let a0 = L * Self.from, a1 = L * Self.to
        ZStack(alignment: .topLeading) {
            bay(a0, a1).fill(Color.black)
            bay(a0, a1).stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [0.01, 4.2]))
            floorText(a0, a1)
            tab
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(true)
    }

    /// Notch outline in screen points (closed outside the screen edge so the fill reaches it).
    private func bay(_ a0: CGFloat, _ a1: CGFloat) -> Path {
        let d = depth, s = slope
        func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { edge == .top ? CGPoint(x: u, y: v) : CGPoint(x: size.width - v, y: u) }
        var p = Path()
        p.move(to: P(a0 - s, -3))
        p.addLine(to: P(a0 - s, 0))
        p.addCurve(to: P(a0 + s, d), control1: P(a0 - s * 0.25, 0), control2: P(a0 + s * 0.05, d))
        p.addLine(to: P(a1 - s, d))
        p.addCurve(to: P(a1 + s, 0), control1: P(a1 - s * 0.05, d), control2: P(a1 + s * 0.25, 0))
        p.addLine(to: P(a1 + s, -3))
        p.closeSubpath()
        return p
    }

    private var flashing: Bool { if let r = cam.meterRead { return Date().timeIntervalSince(r.at) < 6 } else { return false } }

    @ViewBuilder private func floorText(_ a0: CGFloat, _ a1: CGFloat) -> some View {
        let len = a1 - a0 - slope * 2.2, th = max(6, depth * 0.55)
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            Canvas { ctx, sz in
                guard !cam.ccFull else { return }
                let now = tl.date
                var s: String, c = Theme.lit
                if let r = cam.meterRead, now.timeIntervalSince(r.at) < 6 {
                    s = r.text
                    c = Int(now.timeIntervalSinceReferenceDate / 0.28) % 2 == 0 ? Theme.accent : Theme.lit
                } else {
                    s = "OSMK • METER"
                    if let ev = cam.liveEV { s += String(format: "  EV%.1f", ev) }
                }
                let cols = max(Font3.w(s) + 2, Int(len / (th / 7)))
                var px = DotPix(cols, 7)
                px.text3b(s, (cols - Font3.w(s)) / 2, 1, c)
                px.draw(ctx, sz, shape: .rect, pad: 0)
            }
        }
        .frame(width: len, height: th)
        .rotationEffect(edge == .top ? .zero : .degrees(90))
        .position(edge == .top ? CGPoint(x: (a0 + a1) / 2, y: depth / 2 + 0.5)
                               : CGPoint(x: size.width - depth / 2 - 0.5, y: (a0 + a1) / 2))
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(false)
        // the whole bay is the button (a little bigger than it looks)
        Color.clear
            .frame(width: edge == .top ? a1 - a0 + slope * 2 : depth + 26, height: edge == .top ? depth + 26 : a1 - a0 + slope * 2)
            .contentShape(Rectangle())
            .onTapGesture { cam.meterTap() }
            .onLongPressGesture(minimumDuration: 0.6) { cam.meterAuto() }
            .position(edge == .top ? CGPoint(x: (a0 + a1) / 2, y: (depth + 26) / 2) : CGPoint(x: size.width - (depth + 26) / 2, y: (a0 + a1) / 2))
            .accessibilityLabel("Meter. Tap to measure, tap twice to use, hold for auto")
    }

    /// Little screen where iOS puts the value label.
    private var tab: some View {
        let w: CGFloat = edge == .top ? 38 : 22, h: CGFloat = edge == .top ? 20 : 38
        let m = tabAt ?? L * Self.mid
        let c = edge == .top ? CGPoint(x: m, y: depth + 4 + h / 2) : CGPoint(x: size.width - depth - 4 - w / 2, y: m)
        return ZStack {
            Capsule().fill(Color(white: 0.012))
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                .shadow(color: .white.opacity(0.6), radius: 0, x: 0, y: 1.2)
            if !cam.ccFull {
                Canvas { ctx, sz in
                    let s = cam.program == "M" ? "M" : cam.zoomDisplay
                    var px = DotPix(Font3.w(s) + 4, 7)
                    px.text3b(s, 2, 1, Theme.lit)
                    px.draw(ctx, sz, shape: .rect, pad: 0)
                }
                .frame(width: 22, height: 9)
                .rotationEffect(edge == .top ? .zero : .degrees(90))
            }
        }
        .frame(width: w, height: h)
        .position(c)
        .allowsHitTesting(false)
    }
}
