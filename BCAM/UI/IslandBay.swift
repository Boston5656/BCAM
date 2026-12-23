import SwiftUI

/// A big bay cut round the Dynamic Island, the same soft curve as the side-button bay (long slope, round corner).
/// The two ends beside the island are touch screens: the colour look (tap = next), REST (tap), or a live histogram.
struct IslandBay: View {
    enum Edge { case left, top }
    enum Slot { case look, rest, hist }
    @ObservedObject var cam: CameraModel
    var edge: Edge
    var size: CGSize
    var depth: CGFloat
    var first: Slot                   // before the island (top end when the bay is on the left, left end when on top)
    var second: Slot
    @State private var ease = HistEase()

    private var L: CGFloat { edge == .left ? size.height : size.width }
    // the island sits in the middle of its edge; the bay runs almost the whole edge
    // the bay starts halfway round the screen's corner (corner ≈ 62 pt) and runs to the same point at the other end
    private let cornerHalf: CGFloat = 2              // starts right where the screen's corner ends (the user's sketch, 19-12)
    private let i0: CGFloat = 0.355, i1: CGFloat = 0.645            // the island along its edge

    var body: some View {
        let s: CGFloat = 40                                   // one long soft slope from the corner down to the floor
        let a0 = cornerHalf, a1 = L - cornerHalf
        let b = bay(a0, a1, s)
        ZStack(alignment: .topLeading) {
            b.stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            b.fill(Color(white: 0.012))
            b.stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            // the touch screens stay on the flat floor, so their dots never cross the bay's edge
            slot(first, from: a0 + s + 4, to: L * i0 - 6)
            slot(second, from: L * i1 + 6, to: a1 - s - 4)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onChange(of: size, initial: true) { _, s in RestArt.prepare(s) }        // the rest screen's case is drawn before it is needed
    }

    private func P(_ u: CGFloat, _ v: CGFloat) -> CGPoint { edge == .left ? CGPoint(x: v, y: u) : CGPoint(x: u, y: v) }

    private func bay(_ a0: CGFloat, _ a1: CGFloat, _ s: CGFloat) -> Path {
        let d = depth
        var p = Path()
        p.move(to: P(a0, -4))
        p.addLine(to: P(a0, 0))
        p.addCurve(to: P(a0 + s, d), control1: P(a0 + s * 0.42, 0), control2: P(a0 + s * 0.5, d))
        p.addLine(to: P(a1 - s, d))
        p.addCurve(to: P(a1, 0), control1: P(a1 - s * 0.5, d), control2: P(a1 - s * 0.42, 0))
        p.addLine(to: P(a1, -4))
        p.closeSubpath()
        return p
    }

    /// One touch screen inside the bay, between `from` and `to` along the edge.
    @ViewBuilder private func slot(_ k: Slot, from a: CGFloat, to b: CGFloat) -> some View {
        let len = max(10, b - a), th = depth * (k == .hist ? 0.6 : 0.4)        // text smaller than the histogram
        let centre = P((a + b) / 2, depth * 0.5)
        Group {
            switch k {
            case .look: lookView(len, th)
            case .rest: restView(len, th)
            case .hist: histView(len, th)
            }
        }
        .frame(width: len, height: th)
        .rotationEffect(edge == .left ? .degrees(-90) : .zero)                     // reads bottom → top along the left edge
        .position(centre)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func lookView(_ len: CGFloat, _ th: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            Canvas { ctx, sz in
                let name = DotPix.plainOK(cam.label("LOOK"))
                let txt = Glitch.shared.render("bay.look", name, tl.date)
                let p = min(sz.height / 9, sz.width / 58)
                let cols = max(DotPix.w7(txt) + 2, Int(sz.width / p))
                var px = DotPix(cols, 9)
                px.text7(txt, (cols - DotPix.w7(txt)) / 2, 1, Theme.lit)
                px.draw(ctx, sz, shape: .rect, pad: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { cam.stepLook(1); cam.save(); Haptics.tick(); Sounds.shared.safe("tap") }
        .accessibilityLabel("Colour look, tap for the next")
    }

    private func restView(_ len: CGFloat, _ th: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 4)) { tl in
            Canvas { ctx, sz in
                let s = "REST"
                let p = min(sz.height / 9, sz.width / 58)          // same dot size as the look name
                let cols = max(DotPix.w7(s) + 10, Int(sz.width / p))
                var px = DotPix(cols, 9)
                let x0 = (cols - DotPix.w7(s) - 5) / 2
                let blink = cam.hot && Int(tl.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                for j in 3..<6 { for i in 0..<3 { px.set(x0 + i, j, blink ? Theme.lit : Theme.red) } }
                px.text7(s, x0 + 5, 1, cam.hot ? Theme.red : Theme.lit)
                px.draw(ctx, sz, shape: .rect, pad: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !cam.restShown && cam.edit == nil && cam.export == nil && !cam.permsOpen && !cam.widgetOpen && !cam.testOpen && !cam.backupOpen else { return }
            Haptics.tap(); Sounds.shared.safe("press"); cam.startRest()
        }
        .accessibilityLabel("Rest")
        .accessibilityAction { cam.startRest() }
    }

    private func histView(_ len: CGFloat, _ th: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { tl in
            Canvas { ctx, sz in
                _ = tl.date                                          // a new frame each tick (the histogram lives outside SwiftUI)
                let rows = 9, cols = max(16, Int(sz.width / (sz.height / CGFloat(rows))))
                var px = DotPix(cols, rows)
                let hist = ease.step(LiveData.shared.hist)
                if hist.count > 1 {
                    for i in 0..<cols {
                        let f = Double(i) / Double(max(1, cols - 1)) * Double(hist.count - 1)
                        let s0 = min(hist.count - 2, Int(f)), fr = Float(f - Double(s0))
                        let v = hist[s0] * (1 - fr) + hist[s0 + 1] * fr
                        let n = Int((Double(max(0, min(1, v))) * Double(rows)).rounded())
                        let clip = (i < 2 || i > cols - 3) && v > 0.35
                        for k in 0..<n { px.set(i, rows - 1 - k, clip ? Theme.accent : (k == n - 1 ? Theme.lit : Color(white: 0.72))) }
                    }
                }
                px.draw(ctx, sz, shape: .rect, pad: 0)
            }
        }
        .allowsHitTesting(false)
    }
}

extension DotPix {
    /// Only what the 5×7 font can show.
    static func plainOK(_ s: String) -> String { String(s.uppercased().map { Font7.has($0) ? $0 : " " }) }
}
