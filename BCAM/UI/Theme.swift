import SwiftUI
import UIKit

enum Theme {
    static let accent = Color(red: 1, green: 0.18, blue: 0.18)
    static let ink = Color(red: 0.17, green: 0.18, blue: 0.19)
    static let lit = Color(white: 0.96)
    static let dimDot = Color(white: 0.085)

    /// Dot-matrix UI font (Doto, OFL, bundled by CI). Thai falls back to the system font automatically.
    static let hasDoto: Bool = UIFont.familyNames.contains("Doto")

    static func dot(_ size: CGFloat) -> Font {
        hasDoto ? Font.custom("Doto", size: max(9, size * 1.12)).weight(.black)
                : Font.system(size: size, weight: .bold, design: .monospaced)
    }
}

enum Noise {
    static let image: UIImage = {
        let n = 160
        let r = UIGraphicsImageRenderer(size: CGSize(width: n, height: n))
        return r.image { ctx in
            for y in 0..<n {
                for x in 0..<n {
                    let g = (Double.random(in: 0...1) + Double.random(in: 0...1) + Double.random(in: 0...1)) / 3 - 0.5
                    let v: CGFloat = g > 0 ? 1 : 0
                    UIColor(white: v, alpha: CGFloat(abs(g)) * 0.5).setFill()
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()
}

/// Brushed/blasted silver body.
struct BodyBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.87), Color(white: 0.79), Color(white: 0.84)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(uiImage: Noise.image)
                .resizable(resizingMode: .tile)
                .opacity(0.55)
                .blendMode(.overlay)
        }
        .ignoresSafeArea()
    }
}

/// Recessed well + raised metal key face, like the prototype buttons.
struct MetalKey<Label: View>: View {
    var wide = false
    var onDown: (() -> Void)? = nil
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var pressed = false

    var body: some View {
        GeometryReader { g in
            let h = min(g.size.height, wide ? g.size.width / 1.7 : g.size.width)
            ZStack {
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.52), Color(white: 0.93)], startPoint: .top, endPoint: .bottom))
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.55)], startPoint: .top, endPoint: .bottom))
                    .padding(h * 0.045)
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: pressed ? 0.78 : 0.96), Color(white: pressed ? 0.68 : 0.80)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.75), lineWidth: 1))
                    .overlay(Image(uiImage: Noise.image).resizable(resizingMode: .tile).opacity(0.35).blendMode(.overlay).clipShape(Capsule()))
                    .padding(h * 0.085)
                    .shadow(color: .black.opacity(pressed ? 0.15 : 0.35), radius: h * 0.025, y: h * (pressed ? 0.005 : 0.02))
                label()
                    .font(.system(size: h * 0.30, weight: .black))
                    .foregroundStyle(Theme.ink)
                    .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .aspectRatio(wide ? 1.7 : 1, contentMode: .fit)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if !pressed { pressed = true; Haptics.tap(); onDown?() } }
                .onEnded { _ in pressed = false; action() }
        )
    }
}

/// Black capsule display with a dot-matrix readout.
struct DotPanel: View {
    var segments: [DotSegment]
    var rows = 11
    var body: some View {
        GeometryReader { g in
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
                DotText(segments: segments, rows: rows)
                    .padding(.vertical, g.size.height * 0.14)
                    .padding(.horizontal, g.size.width * 0.11)
            }
        }
    }
}
