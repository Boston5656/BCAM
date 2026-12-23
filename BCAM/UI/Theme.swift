import SwiftUI
import UIKit

enum Theme {
    // MARK: skins (body metal + dot colour), kept in UserDefaults
    static let red = Color(red: 1, green: 0.18, blue: 0.18)
    static let dotNames = ["WHITE", "RED", "BLUE", "YELLOW", "GREEN", "ORANGE"]
    static let dotColors: [Color] = [Color(white: 0.96), Color(red: 1, green: 0.23, blue: 0.19), Color(red: 0.29, green: 0.66, blue: 1),
                                     Color(red: 1, green: 0.82, blue: 0.23), Color(red: 0.24, green: 1, blue: 0.48), Color(red: 1, green: 0.54, blue: 0.12)]
    static let bodyNames = ["SILVER", "BLACK", "WHITE",
                            "METAL BLUE", "METAL RED", "METAL GREY", "METAL BLACK",
                            "CAMERA", "CARBON",
                            "LEATHER", "LEATHER BROWN", "LEATHER BLACK", "LEATHER NAVY", "LEATHER BURGUNDY", "LEATHER OLIVE",
                            "CARBON MATTE"]
    /// Surface tiles in the app bundle (Skins/skin_<key>.jpg); nil = the drawn silver / black / white metal.
    static let bodyFiles: [String?] = [nil, nil, nil, "mblue", "mred", "mgrey", "mblack", "camera", "carbon",
                                       "leather", "lbrown", "lblack", "lnavy", "lburgundy", "lolive", "cmatte"]
    private static var tileCache: [Int: UIImage] = [:]
    /// The body surface tile, 512 px drawn at 2x so the grain stays fine.
    static var bodyTile: UIImage? {
        guard let k = bodyFiles[bodyIdx] else { return nil }
        if let c = tileCache[bodyIdx] { return c }
        guard let path = Bundle.main.path(forResource: "skin_" + k, ofType: "jpg", inDirectory: "Skins") ?? Bundle.main.path(forResource: "skin_" + k, ofType: "jpg"),
              let raw = UIImage(contentsOfFile: path), let cg = raw.cgImage else { return nil }
        let img = UIImage(cgImage: cg, scale: 2, orientation: .up)
        tileCache[bodyIdx] = img; return img
    }
    /// CARBON (gloss): the clear coat's reflection of a gently domed body, white with alpha, laid over the whole body.
    static let coat: UIImage? = {
        guard let p = Bundle.main.path(forResource: "coat_gloss", ofType: "png", inDirectory: "Skins") ?? Bundle.main.path(forResource: "coat_gloss", ofType: "png") else { return nil }
        return UIImage(contentsOfFile: p)
    }()
    static var glossy: Bool { bodyFiles[bodyIdx] == "carbon" }
    static var dotIdx = max(0, min(5, UserDefaults.standard.integer(forKey: "bcam.dots"))) {
        didSet { UserDefaults.standard.set(dotIdx, forKey: "bcam.dots"); refresh() } }
    static var bodyIdx = max(0, min(bodyNames.count - 1, UserDefaults.standard.integer(forKey: "bcam.body"))) {
        didSet { UserDefaults.standard.set(bodyIdx, forKey: "bcam.body") } }
    private static func refresh() {
        lit = dotColors[dotIdx]
        accent = dotIdx == 1 ? Color(white: 0.96) : red     // red dots → white highlights
    }
    static var lit: Color = dotColors[max(0, min(5, UserDefaults.standard.integer(forKey: "bcam.dots")))]
    static var accent: Color = UserDefaults.standard.integer(forKey: "bcam.dots") == 1 ? Color(white: 0.96) : red
    static var litMid: Color { lit.opacity(0.62) }
    static var ink: Color { bodyIdx == 0 || bodyIdx == 2 ? Color(red: 0.17, green: 0.18, blue: 0.19) : Color(white: 0.70) }
    static let dimDot = Color(white: 0.085)
    /// A silver grey value (0…1) mapped onto the chosen body metal.
    static func metal(_ v: Double) -> Color {
        switch bodyIdx {
        case 1: return Color(white: 0.06 + v * 0.30)
        case 2: return Color(white: 0.80 + v * 0.20)
        case 3: return Color(red: 0.05 + v * 0.22, green: 0.11 + v * 0.30, blue: 0.24 + v * 0.48)     // anodised blue keys
        case 4: return Color(red: 0.24 + v * 0.48, green: 0.03 + v * 0.11, blue: 0.03 + v * 0.11)     // anodised red keys
        case 5: return Color(white: 0.11 + v * 0.30)
        case 0: return Color(white: v)
        default: return Color(white: 0.06 + v * 0.30)                                                 // black keys on black metal, camera, carbon and leather
        }
    }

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
            if let tile = Theme.bodyTile {
                Image(uiImage: tile).resizable(resizingMode: .tile)          // metal grain, crinkle paint, carbon or leather
                if Theme.glossy, let c = Theme.coat {
                    Image(uiImage: c).resizable().allowsHitTesting(false)      // the clear coat mirrors the room
                }
            } else {
                LinearGradient(colors: [Theme.metal(0.87), Theme.metal(0.79), Theme.metal(0.84)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(uiImage: Noise.image)
                    .resizable(resizingMode: .tile)
                    .opacity(Theme.bodyIdx == 2 ? 0.3 : 0.55)
                    .blendMode(.overlay)
            }
        }
        .ignoresSafeArea()
    }
}

/// A key rim or face in the body's own material: the skin tile with light and shade over it,
/// or the drawn metal gradient for SILVER / BLACK / WHITE. a → b runs from start to end (0 dark … 1 bright).
struct SkinFill: View {
    var a: Double, b: Double
    var start: UnitPoint = .top, end: UnitPoint = .bottom
    var body: some View {
        if let t = Theme.bodyTile {
            ZStack {
                Image(uiImage: t).resizable(resizingMode: .tile)
                LinearGradient(colors: [Self.shade(a), Self.shade(b)], startPoint: start, endPoint: end)
            }
        } else {
            LinearGradient(colors: [Theme.metal(a), Theme.metal(b)], startPoint: start, endPoint: end)
        }
    }
    static func shade(_ v: Double) -> Color { v >= 0.78 ? Color.white.opacity(min(0.35, (v - 0.78) * 1.4)) : Color.black.opacity(min(0.7, (0.78 - v) * 1.3)) }
}

/// Recessed well + raised metal key face, like the prototype buttons.
struct MetalKey<Label: View>: View {
    var wide = false
    var onDown: (() -> Void)? = nil
    var action: () -> Void
    @ViewBuilder var label: () -> Label
    @State private var pressed = false
    @GestureState private var touching = false

    var body: some View {
        GeometryReader { g in
            let h = min(g.size.height, wide ? g.size.width / 1.7 : g.size.width)
            ZStack {
                SkinFill(a: 0.52, b: 0.93).clipShape(Capsule())
                SkinFill(a: 0.30, b: 0.55).clipShape(Capsule())
                    .padding(h * 0.045)
                SkinFill(a: pressed ? 0.78 : 0.96, b: pressed ? 0.68 : 0.80).clipShape(Capsule())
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
                .updating($touching) { _, s, _ in s = true }
                .onChanged { _ in if !pressed { pressed = true; Haptics.tap(); Sounds.shared.safe("press"); onDown?() } }
                .onEnded { _ in pressed = false; action() }
        )
        .onChange(of: touching) { _, on in if !on { pressed = false } }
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
