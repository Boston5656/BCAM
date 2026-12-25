import CoreGraphics
import Foundation

/// The iPhone's EPix: a fine bitmap of dots, one byte per dot = index into a list of inks. Everything on the edit screen is drawn with it.
/// Port of Safelight PC's EditUI.cs.
final class EPix {
    static let None: UInt8 = 0, On: UInt8 = 1, Mid: UInt8 = 2, Low: UInt8 = 3, Hi: UInt8 = 4, Fill: UInt8 = 5
    static let RunFrames = 14
    static let Pool = Array("カメラフハッシホストンォョカメラフハッシホストン#?<>!ABCDEFGHJKMNPQRSTUVWXYZ0123456789")
    let Cols: Int, Rows: Int
    private var a: [UInt8]
    var Inks: [GColor]
    var Run = 0                                     // > 0: letters run and lock in, left → right

    init(_ cols: Int, _ rows: Int, _ s: Skin) {
        Cols = max(1, cols); Rows = max(1, rows)
        a = [UInt8](repeating: 0, count: Cols * Rows)
        Inks = [.clear, s.On, s.Mid, s.Low, s.Hi, s.On]
    }

    func Ink(_ c: GColor) -> UInt8 {
        if Inks.count > 6 { for i in 6..<Inks.count where Inks[i] == c { return UInt8(i) } }
        if Inks.count >= 250 { return EPix.On }
        Inks.append(c); return UInt8(Inks.count - 1)
    }

    func Set(_ x: Int, _ y: Int, _ i: UInt8) { if x >= 0 && y >= 0 && x < Cols && y < Rows { a[y * Cols + x] = i } }
    static func W(_ s: String) -> Int { Dots.measure(s) }

    func Text(_ s0: String, _ x: Int, _ y: Int, _ ink: UInt8) {
        var s = s0
        if Run > 0 {
            let e = (EPix.RunFrames - Run) * 42, late = 60 + (abs(y) / 7) % 3 * 30
            var ch = Array(s)
            for n in ch.indices where ch[n] != " " && ThaiDots.glyphs[ch[n]] == nil && e <= late + min(n, 9) * 45 {
                let code = Int(ch[n].unicodeScalars.first?.value ?? 0)
                ch[n] = EPix.Pool[abs(Run * 7 + n * 13 + y * 5 + code) % EPix.Pool.count]
            }
            s = String(ch)
        }
        for (px, py) in Dots.points(s).pts { Set(x + px, y + py, ink) }
    }

    func Icon(_ rows: [String], _ x: Int, _ y: Int, _ ink: UInt8) {
        for (j, r) in rows.enumerated() { for (k, c) in r.enumerated() where c == "#" { Set(x + k, y + j, ink) } }
    }

    private static func Inset(_ w: Int, _ h: Int) -> [Int] {
        let r = Double(h) / 2
        return (0..<h).map { j in
            let d = abs(Double(j) - Double(h - 1) / 2)
            return min(w / 2, max(0, Int((r - (max(0, r * r - d * d)).squareRoot() - 0.1).rounded())))
        }
    }

    /// Solid capsule.
    func Pill(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        let e = EPix.Inset(w, h)
        for j in 0..<h { var k = e[j]; while k < w - e[j] { Set(x + k, y + j, EPix.Fill); k += 1 } }
    }

    /// Outline of a capsule.
    func Ring(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ ink: UInt8) {
        let p = EPix.Inset(w, h)
        func inside(_ k: Int, _ j: Int) -> Bool { j >= 0 && j < h && k >= p[j] && k < w - p[j] }
        for j in 0..<h { for k in 0..<w where inside(k, j) && !(inside(k - 1, j) && inside(k + 1, j) && inside(k, j - 1) && inside(k, j + 1)) { Set(x + k, y + j, ink) } }
    }

    /// Round dots, `q` points apart; the fill of a pill is a little fatter so it reads as solid.
    func Draw(_ g: Graphics, _ ox: CGFloat, _ oy: CGFloat, _ q: CGFloat, clip: CGRect? = nil) {
        var paths = [CGMutablePath?](repeating: nil, count: Inks.count)
        var y0 = 0, y1 = Rows
        if let c = clip { y0 = max(0, Int((c.minY - oy) / q) - 1); y1 = min(Rows, Int((c.maxY - oy) / q) + 2) }
        if y0 >= y1 { return }
        for y in y0..<y1 {
            for x in 0..<Cols {
                let i = Int(a[y * Cols + x])
                if i == 0 { continue }
                let r = q * (i == Int(EPix.Fill) ? 0.62 : 0.5)
                if paths[i] == nil { paths[i] = CGMutablePath() }
                paths[i]!.addEllipse(in: CGRect(x: ox + (CGFloat(x) + 0.5) * q - r, y: oy + (CGFloat(y) + 0.5) * q - r, width: r * 2, height: r * 2))
            }
        }
        for i in 1..<Inks.count { if let p = paths[i] { g.fillPath(Inks[i], p) } }
    }
}

/// Colours of the page: the dot colour, or black dots when the background is light (as on the phone).
struct Skin {
    var On: GColor, Mid: GColor, Low: GColor, Hi: GColor
    static let Grounds: [GColor] = [.black, GColor(22, 22, 22), GColor(128, 128, 128), .white]
    static var Dot = GColor(245, 245, 245)    // the dot colour of the chosen skin
    static func Of(_ ground: Int) -> Skin {
        let lit = Dot
        switch ground {
        case 3: return Skin(On: Gray(0.0), Mid: Gray(0.2), Low: Gray(0.52), Hi: .black)
        case 2: return Skin(On: Gray(0.0), Mid: Gray(0.12), Low: Gray(0.27), Hi: .black)
        default: return Skin(On: lit, Mid: GColor(a: 204, lit), Low: GColor(a: 92, lit), Hi: Gray(0.96))
        }
    }
    static func Gray(_ v: Double) -> GColor { let c = Int(v * 255); return GColor(c, c, c) }
}

/// The phone's 9×9 icons.
enum EIcon {
    static let Undo = ["..#......", ".##......", "######...", ".##...#..", "..#....#.", ".......#.", ".......#.", "......#..", "..####..."]
    static let Redo = ["......#..", "......##.", "...######", "..#...##.", ".#....#..", ".#.......", ".#.......", "..#......", "...####.."]
    static let Compare = ["#########", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#########"]
    static let Sides = ["####.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "####.####"]
    static let Min = [".........", ".........", ".........", ".........", ".........", ".........", "#########", ".........", "........."]
    static let Max = ["#########", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#.......#", "#########"]
    static let Restore = ["..#######", "..#.....#", "#######.#", "#.....#.#", "#.....#.#", "#.....###", "#.....#..", "#.....#..", "#######.."]
    static let Close = ["#.......#", ".#.....#.", "..#...#..", "...#.#...", "....#....", "...#.#...", "..#...#..", ".#.....#.", "#.......#"]

    static func Of(_ g: String) -> [String] {
        switch g {
        case "LIGHTING": return ["....#....", ".#.....#.", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".#.....#.", "....#...."]
        case "COLOR": return ["....#....", "....#....", "...###...", "..#####..", ".#######.", ".##.####.", ".##.####.", ".###.###.", "...###..."]
        case "CURVE": return ["#......##", "#.....#..", "#....#...", "#....#...", "#...#....", "#...#....", "#..#.....", "###......", "#########"]
        case "GRADING": return ["..##.##..", ".#..#..#.", "#...#...#", "#...#...#", "#########", "#..#.#..#", "#.#...#.#", ".#.....#.", "..#####.."]
        case "DETAIL": return ["....#....", "...###...", "...#.#...", "..##.##..", "..#...#..", ".##...##.", ".#.....#.", "##.....##", "#########"]
        case "EFFECTS": return ["...#.....", "...#.....", "..###...#", "#######..", "..###....", "...#...#.", "...#..###", ".......#.", ".#......."]
        case "TONE FX": return ["#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#########"]
        case "STYLE": return [".......##", "......###", ".....###.", "....###..", "...###...", "..#.#....", ".###.....", "####.....", "##......."]
        case "SAVE": return ["....#....", "....#....", "....#....", "..#.#.#..", "...###...", "....#....", "#.......#", "#.......#", "#########"]
        case "LIBRARY": return ["##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", "........."]
        case "BACKUP": return ["..#####..", "..#...#..", "..#.#.#..", "..#.#.#..", "..#####..", "....#....", "..#.#.#..", "...###...", "....#...."]
        case "MASK": return ["..#.#.#..", ".........", "#...#...#", "...###...", "#..###..#", "...###...", "#...#...#", ".........", "..#.#.#.."]
        case "WATERMARK": return ["#########", "#.......#", "#.#...#.#", "#.##.##.#", "#.#.#.#.#", "#.#...#.#", "#.......#", "#########", "........."]
        case "CROP": return ["..#......", "..#......", "#######..", "..#...#..", "..#...#..", "..#...#..", "..#######", "......#..", "......#.."]
        default: return ["....#....", "....#....", "...###...", "#########", ".#######.", "..#####..", "..#####..", ".##...##.", ".#.....#."]
        }
    }
}

/// The colour wheel of GRADING, made of dots: hue runs counter-clockwise from the right, white in the middle.
enum Wheel {
    static let N = 49
    private static var cache: [Int: CGImage] = [:]

    static func Disc(_ d: Int) -> CGImage? {
        if let b = cache[d] { return b }
        guard let bm = GBitmap(d, d) else { return nil }
        let g = bm.graphics
        g.fillEllipse(GColor(4, 4, 4), CGRect(x: 0, y: 0, width: d - 1, height: d - 1))
        let q = CGFloat(d) / CGFloat(N), R = Double(N - 1) / 2
        for y in 0..<N {
            for x in 0..<N {
                let dx = Double(x) - R, dy = R - Double(y), z = (dx * dx + dy * dy).squareRoot()
                if z > R - 2.6 { continue }
                let h = (atan2(dy, dx) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                let r = q * 0.47
                g.fillEllipse(Tone(h, z / (R - 2.6)), (CGFloat(x) + 0.5) * q - r, (CGFloat(y) + 0.5) * q - r, r * 2, r * 2)
            }
        }
        bm.touched()
        cache[d] = bm.image
        return cache[d]
    }

    /// Full colour at the rim, white in the middle.
    static func Tone(_ h: Double, _ s: Double) -> GColor {
        let l = 1 - s * 0.46, a = min(l, 1 - l)
        func F(_ n: Double) -> Int { let k = (n + h * 12).truncatingRemainder(dividingBy: 12); return Int((255 * (l - a * max(-1, min(min(k - 3, 9 - k), 1)))).rounded()) }
        return GColor(max(0, min(255, F(0))), max(0, min(255, F(8))), max(0, min(255, F(4))))
    }
}
