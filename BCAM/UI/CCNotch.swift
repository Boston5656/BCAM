import SwiftUI

/// The Camera Control bay: a dark cut in the body exactly where iOS draws its own overlay for the side button
/// (shape measured from iOS's overlay on 19-12). Its floor carries OSMK • METER (tap = measure · tap twice = use it · hold = AUTO).
/// iOS's own value label floats beside it (no little screen: iOS sends no signal for its menu, so nothing could follow it).
struct CCNotch: View {
    enum Edge { case top, right }
    @ObservedObject var cam: CameraModel
    var edge: Edge
    var size: CGSize                 // whole screen
    var tab = true                   // this layout has the little screen (only shown when held sideways)

    private var L: CGFloat { edge == .top ? size.width : size.height }
    // fractions along the long side: outer start, flat start, flat end, outer end; depth in points
    private var shape: (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) {
        // measured on iOS's own bar while a value slides (screenshots 19-12 15:39): sideways and upright
        edge == .top ? (0.5775, 0.6185, 0.761, 0.804, 16.5) : (0.575, 0.621, 0.767, 0.806, 17.3)
    }
    static let mid: CGFloat = 0.691

    var body: some View {
        let (o0, f0, f1, o1, d) = shape
        ZStack(alignment: .topLeading) {
            // an even lip all round the bay, like the edge of every other screen: light rim outside, dark line inside
            let b = bay(L * o0, L * f0, L * f1, L * o1, d)
            b.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            b.fill(Color(white: 0.012))
            b.stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            floor(L * f0, L * f1, d)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { edge == .top ? CGPoint(x: u, y: v) : CGPoint(x: size.width - v, y: u) }

    private func bay(_ o0: CGFloat, _ f0: CGFloat, _ f1: CGFloat, _ o1: CGFloat, _ d: CGFloat) -> Path {
        var p = Path()
        p.move(to: P(o0, -4))
        p.addLine(to: P(o0, 0))
        p.addCurve(to: P(f0, d), control1: P(o0 + (f0 - o0) * 0.5, 0), control2: P(f0 - (f0 - o0) * 0.45, d))
        p.addLine(to: P(f1, d))
        p.addCurve(to: P(o1, 0), control1: P(f1 + (o1 - f1) * 0.45, d), control2: P(o1 - (o1 - f1) * 0.5, 0))
        p.addLine(to: P(o1, -4))
        p.closeSubpath()
        return p
    }

    @ViewBuilder private func floor(_ f0: CGFloat, _ f1: CGFloat, _ d: CGFloat) -> some View {
        let len = (f1 - f0) * 0.92, th = max(6, d * 0.42)
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            Canvas { ctx, sz in
                guard !cam.ccInUse else { return }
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
        .position(edge == .top ? CGPoint(x: (f0 + f1) / 2, y: d * 0.48) : CGPoint(x: size.width - d * 0.48, y: (f0 + f1) / 2))
        .allowsHitTesting(false)
        // the whole bay is the button (a little bigger than it looks)
        Color.clear
            .frame(width: edge == .top ? f1 - f0 : d + 24, height: edge == .top ? d + 24 : f1 - f0)
            .contentShape(Rectangle())
            .onTapGesture { cam.meterTap() }
            .onLongPressGesture(minimumDuration: 0.6) { cam.meterAuto() }
            .position(edge == .top ? CGPoint(x: (f0 + f1) / 2, y: (d + 24) / 2) : CGPoint(x: size.width - (d + 24) / 2, y: (f0 + f1) / 2))
            .accessibilityLabel("Meter. Tap to measure, tap twice to use, hold for auto")
    }
}
