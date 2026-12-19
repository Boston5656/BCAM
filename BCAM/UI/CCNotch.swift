import SwiftUI

/// The Camera Control notch: a dark bay cut into the body where iOS draws its own overlay for the side button.
/// Its floor carries OSMK • METER (tap = measure · tap twice = use it · hold = AUTO).
/// A little screen under it is the home of iOS's value label ("2×", "1/80"…): our own value shows there until iOS covers it.
struct CCNotch: View {
    enum Edge { case top, right }
    @ObservedObject var cam: CameraModel
    var edge: Edge
    var size: CGSize                 // whole screen
    var depth: CGFloat = 27          // floor of the bay, from the screen edge
    var tongue: CGFloat = 46         // how far the little screen reaches in from the edge
    var tongueW: CGFloat = 90        // its width across

    // measured on iOS's own overlay when it is fully open (photos 19-12): the bay and the label sit here
    static let flatFrom: CGFloat = 0.594, flatTo: CGFloat = 0.792, outFrom: CGFloat = 0.563, mid: CGFloat = 0.691
    private var L: CGFloat { edge == .top ? size.width : size.height }

    var body: some View {
        let a0 = L * Self.flatFrom, a1 = L * Self.flatTo, s = L * (Self.flatFrom - Self.outFrom)
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                bay(a0, a1, s).fill(Color(white: 0.012))
                tongueShape.fill(Color(white: 0.012))
            }
            .compositingGroup()
            .shadow(color: .white.opacity(0.6), radius: 0, x: edge == .top ? 0 : -1.2, y: edge == .top ? 1.2 : 0)
            floorText(a0, a1)
            tabText
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { edge == .top ? CGPoint(x: u, y: v) : CGPoint(x: size.width - v, y: u) }

    /// Same curve as iOS's: a long soft S from the edge down to a flat floor (closed past the screen edge).
    private func bay(_ a0: CGFloat, _ a1: CGFloat, _ s: CGFloat) -> Path {
        let d = depth
        var p = Path()
        p.move(to: P(a0 - s, -4))
        p.addLine(to: P(a0 - s, 0))
        p.addCurve(to: P(a0, d), control1: P(a0 - s * 0.45, 0), control2: P(a0 - s * 0.5, d))
        p.addLine(to: P(a1, d))
        p.addCurve(to: P(a1 + s, 0), control1: P(a1 + s * 0.5, d), control2: P(a1 + s * 0.45, 0))
        p.addLine(to: P(a1 + s, -4))
        p.closeSubpath()
        return p
    }

    private var tongueRect: CGRect {
        let m = L * Self.mid
        return edge == .top ? CGRect(x: m - tongueW / 2, y: -20, width: tongueW, height: tongue + 20)
                            : CGRect(x: size.width - tongue, y: m - tongueW / 2, width: tongue + 20, height: tongueW)
    }
    private var tongueShape: Path { Path(roundedRect: tongueRect, cornerRadius: min(tongueW, tongue) * 0.42, style: .continuous) }

    private var flashing: Bool { if let r = cam.meterRead { return Date().timeIntervalSince(r.at) < 6 } else { return false } }

    @ViewBuilder private func floorText(_ a0: CGFloat, _ a1: CGFloat) -> some View {
        let len = (a1 - a0) * 0.62, th = max(6, depth * 0.42)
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
        // on the floor, left of the little screen (or above it when upright)
        .position(edge == .top ? CGPoint(x: a0 + len / 2 + 6, y: depth * 0.45)
                               : CGPoint(x: size.width - depth * 0.45, y: a0 + len / 2 + 6))
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .allowsHitTesting(false)
        // the whole bay is the button (a little bigger than it looks)
        Color.clear
            .frame(width: edge == .top ? a1 - a0 : depth + 26, height: edge == .top ? depth + 26 : a1 - a0)
            .contentShape(Rectangle())
            .onTapGesture { cam.meterTap() }
            .onLongPressGesture(minimumDuration: 0.6) { cam.meterAuto() }
            .position(edge == .top ? CGPoint(x: (a0 + a1) / 2, y: (depth + 26) / 2) : CGPoint(x: size.width - (depth + 26) / 2, y: (a0 + a1) / 2))
            .accessibilityLabel("Meter. Tap to measure, tap twice to use, hold for auto")
    }

    /// Our value in the little screen; iOS's own label takes its place while the side button is in use.
    private var tabText: some View {
        let r = tongueRect.intersection(CGRect(origin: .zero, size: size))
        let inner = edge == .top ? CGRect(x: r.minX, y: depth, width: r.width, height: max(8, r.maxY - depth))
                                 : CGRect(x: r.minX, y: r.minY, width: max(8, size.width - depth - r.minX), height: r.height)
        return Canvas { ctx, sz in
            guard !cam.ccFull else { return }
            let s = cam.program == "M" ? "M" : cam.zoomDisplay
            var px = DotPix(Font3.w(s) + 4, 7)
            px.text3b(s, 2, 1, Theme.lit)
            px.draw(ctx, sz, shape: .rect, pad: 0)
        }
        .frame(width: 24, height: 10)
        .position(x: inner.midX, y: inner.midY)
        .allowsHitTesting(false)
    }
}
