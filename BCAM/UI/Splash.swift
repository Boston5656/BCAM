import SwiftUI

/// B•CAM  ボストン発、情熱を込めて。 — tiny, centred on pure black, ~2 s.
struct SplashView: View {
    var onDone: () -> Void
    @State private var start = Date()
    @State private var seeds: [Double] = (0..<64).map { _ in Double.random(in: 0...0.7) }

    var body: some View {
        TimelineView(.animation) { tl in
            let e = tl.date.timeIntervalSince(start)
            HStack(spacing: 16) {
                Canvas { ctx, size in logo(ctx, size, e) }
                    .frame(width: 66, height: 17)
                Text("ボストン発、情熱を込めて。")
                    .font(.system(size: 11, weight: .light))
                    .tracking(2.6)
                    .foregroundStyle(Color(white: 0.6))
                    .opacity(e > 0.65 ? 1 : 0)
                    .animation(.easeIn(duration: 0.6), value: e > 0.65)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onDone() }
        .task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            onDone()
        }
    }

    private func logo(_ ctx: GraphicsContext, _ size: CGSize, _ e: Double) {
        let text = Array("B•CAM")
        let tw = text.count * 6 - 1, cols = tw + 2, rows = 9
        let p = min(size.width / CGFloat(cols), size.height / CGFloat(rows))
        let ox = (size.width - CGFloat(cols) * p) / 2, oy = (size.height - CGFloat(rows) * p) / 2
        var alpha = [Int: Double]()
        var n = 0
        for (k, ch) in text.enumerated() {
            let g = Font7.glyph(ch)
            for y in 0..<7 { for x in 0..<5 where g[y * 5 + x] {
                let delay = seeds[n % seeds.count] + Double(k) * 0.09
                n += 1
                var a = max(0, min(1, (e - delay) / 0.12))
                if e > 1.45 && e < 1.65 { a *= Int((e - 1.45) / 0.05) % 2 == 1 ? 1 : 0.25 }
                alpha[(1 + y) * cols + 1 + k * 6 + x] = a
            } }
        }
        for j in 0..<rows {
            for i in 0..<cols {
                let a = alpha[j * cols + i] ?? 0
                let r = p * (a > 0 ? 0.36 : 0.17)
                let rect = CGRect(x: ox + (CGFloat(i) + 0.5) * p - r, y: oy + (CGFloat(j) + 0.5) * p - r, width: 2 * r, height: 2 * r)
                ctx.fill(Path(ellipseIn: rect), with: .color(a > 0 ? Color(white: 0.96, opacity: a) : Color(white: 0.07)))
            }
        }
    }
}
