import SwiftUI

/// Pyramid-knurled ring. Only the knurl turns; rims and centre key stay still.
struct Dial: View {
    var onStep: (Int) -> Void
    var onCenterDown: () -> Void = {}
    var onCenter: () -> Void
    @State private var angle: Double = 0
    @State private var acc: Double = 0
    @State private var lastA: Double?

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                // index dots around the dial
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(Color(white: 0.25))
                        .frame(width: s * 0.045, height: s * 0.045)
                        .offset(y: -s * 0.56)
                        .rotationEffect(.degrees(Double(i) * 90))
                }
                // outer chamfer (static)
                Circle()
                    .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(0.35), radius: s * 0.03, y: s * 0.02)
                Circle()
                    .fill(Color(white: 0.35))
                    .padding(s * 0.035)
                // rotating knurl
                Knurl()
                    .padding(s * 0.045)
                    .rotationEffect(.degrees(angle))
                // inner chamfer around the centre key (static)
                Circle()
                    .fill(LinearGradient(colors: [Color(white: 0.45), Color(white: 0.97)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: s * 0.40, height: s * 0.40)
                MetalKey(onDown: onCenterDown, action: onCenter) { EmptyView() }
                    .frame(width: s * 0.36, height: s * 0.36)
            }
            .frame(width: s, height: s)
            .position(x: g.size.width / 2, y: g.size.height / 2)
            .contentShape(Circle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { v in
                        let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
                        let r = hypot(v.location.x - c.x, v.location.y - c.y)
                        guard r > s * 0.2 else { return }
                        let a = atan2(v.location.y - c.y, v.location.x - c.x) * 180 / .pi
                        if let l = lastA {
                            var d = a - l
                            if d > 180 { d -= 360 }
                            if d < -180 { d += 360 }
                            angle += d
                            acc += d
                            while acc >= 18 { acc -= 18; onStep(1); Haptics.tick(); Sounds.shared.playTick() }
                            while acc <= -18 { acc += 18; onStep(-1); Haptics.tick(); Sounds.shared.playTick() }
                        }
                        lastA = a
                    }
                    .onEnded { _ in lastA = nil; acc = 0 }
            )
        }
    }

    /// Turn the knurl programmatically (e.g. from the grip) – purely visual.
}

struct Knurl: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let R = s / 2, rIn = s * 0.20
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var ring = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
            ring.addEllipse(in: CGRect(x: c.x - rIn, y: c.y - rIn, width: 2 * rIn, height: 2 * rIn))
            ctx.clip(to: ring, style: FillStyle(eoFill: true))
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.5)))
            let n = 22
            let cell = s / CGFloat(n)
            let shades: [Double] = [0.97, 0.80, 0.58, 0.40]   // top, left, right, bottom faces
            var faces = [Path](repeating: Path(), count: 4)
            for j in 0...n {
                for i in 0...n {
                    let x0 = c.x - R + CGFloat(i) * cell, y0 = c.y - R + CGFloat(j) * cell
                    let m = CGPoint(x: x0 + cell / 2, y: y0 + cell / 2)
                    let d = hypot(m.x - c.x, m.y - c.y)
                    if d > R + cell || d < rIn - cell { continue }
                    let tl = CGPoint(x: x0, y: y0), tr = CGPoint(x: x0 + cell, y: y0)
                    let bl = CGPoint(x: x0, y: y0 + cell), br = CGPoint(x: x0 + cell, y: y0 + cell)
                    faces[0].addLines([tl, tr, m]); faces[0].closeSubpath()
                    faces[1].addLines([tl, bl, m]); faces[1].closeSubpath()
                    faces[2].addLines([tr, br, m]); faces[2].closeSubpath()
                    faces[3].addLines([bl, br, m]); faces[3].closeSubpath()
                }
            }
            for k in 0..<4 { ctx.fill(faces[k], with: .color(Color(white: shades[k]))) }
        }
        .drawingGroup()
    }
}
