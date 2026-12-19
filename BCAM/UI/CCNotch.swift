import SwiftUI

/// The Camera Control bay: a dark cut in the body exactly where iOS draws its own overlay for the side button
/// (shape measured from iOS's overlay on 19-12). Its floor carries OSMK • METER (tap = measure · tap twice = use it · hold = AUTO).
/// Held sideways, a separate little screen sits under it for iOS's value label: narrow for values (1/200),
/// wider and lower when iOS opens its menu (SPEED…). Held upright there is no little screen: the label floats.
struct CCNotch: View {
    enum Edge { case top, right }
    @ObservedObject var cam: CameraModel
    var edge: Edge
    var size: CGSize                 // whole screen
    var tab = true                   // this layout has the little screen (only shown when held sideways)

    private var L: CGFloat { edge == .top ? size.width : size.height }
    // fractions along the long side: outer start, flat start, flat end, outer end; depth in points
    private var shape: (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) {
        edge == .top ? (0.582, 0.621, 0.757, 0.802, 17.5) : (0.563, 0.600, 0.775, 0.811, 19)
    }
    static let mid: CGFloat = 0.691

    var body: some View {
        let (o0, f0, f1, o1, d) = shape
        ZStack(alignment: .topLeading) {
            bay(L * o0, L * f0, L * f1, L * o1, d)
                .fill(Color(white: 0.012))
                .shadow(color: .white.opacity(0.6), radius: 0, x: edge == .top ? 0 : -1.2, y: edge == .top ? 1.2 : 0)
            floor(L * f0, L * f1, d)
            if tab && edge == .top { littleScreen(d) }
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

    /// Separate little screen under the bay (held sideways only). Narrow for a value; grows with iOS's menu.
    private func littleScreen(_ d: CGFloat) -> some View {
        // iOS sends no signal when its menu opens (tested 19-12: FULL stays on, no event), so the screen can't follow the steps.
        // One size that holds both: the value just under the bar (step 1) and the menu title lower down (step 2).
        let wide = false
        let w: CGFloat = 104, h: CGFloat = 26
        let top: CGFloat = d + 3.5
        return ZStack {
            Capsule().fill(Color(white: 0.012))
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                .shadow(color: .white.opacity(0.6), radius: 0, x: 0, y: 1.2)
            if !cam.ccInUse {
                Canvas { ctx, sz in
                    let s = cam.zoomDisplay
                    var px = DotPix(Font3.w(s) + 4, 7)
                    px.text3b(s, 2, 1, Theme.lit)
                    px.draw(ctx, sz, shape: .rect, pad: 0)
                }
                .frame(width: 22, height: 9)
            }
        }
        .frame(width: w, height: h)
        .position(x: L * Self.mid, y: top + h / 2)
        .opacity(cam.portrait ? 0 : 1)                 // held upright: iOS's label runs sideways, no screen fits it
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: wide)
        .animation(.easeInOut(duration: 0.25), value: cam.portrait)
        .allowsHitTesting(false)
    }
}

/// TEMPORARY: what iOS tells the app about the side button, to learn which signal is which step.
struct CCDebug: View {
    @ObservedObject var cam: CameraModel
    var body: some View {
        Text(cam.ccLog)
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.yellow.opacity(0.9))
            .padding(3)
            .background(Color.black.opacity(0.6))
            .allowsHitTesting(false)
    }
}
