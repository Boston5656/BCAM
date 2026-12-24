import SwiftUI

/// Fine dot bitmap of the EDIT page (dots 1.5 pt apart). One byte per dot = index into a list of inks.
struct EPix {
    static let q: CGFloat = Mac.on ? 2.25 : 1.5        // on a Mac (Safelight for Mac) the same dots, half as big again
    /// How much bigger than on the phone everything drawn in points is (1 on the iPhone).
    static let k: CGFloat = q / 1.5
    static let none: UInt8 = 0, on: UInt8 = 1, mid: UInt8 = 2, low: UInt8 = 3, hi: UInt8 = 4, fill: UInt8 = 5
    private(set) var cols: Int, rows: Int
    var a: [UInt8]
    var inks: [Color]
    static let runFrames = 14            // × 42 ms
    var run = 0                          // > 0: letters run and lock in left → right, like a changed value on the camera page

    init(_ cols: Int, _ rows: Int, _ s: ESkin) {
        self.cols = max(1, cols); self.rows = max(1, rows)
        a = [UInt8](repeating: 0, count: self.cols * self.rows)
        inks = [.clear, s.on, s.mid, s.low, s.hi, s.on]
    }

    mutating func ink(_ c: Color) -> UInt8 {
        if let i = inks.firstIndex(of: c), i > 5 { return UInt8(i) }
        guard inks.count < 250 else { return 1 }
        inks.append(c); return UInt8(inks.count - 1)
    }

    @inline(__always) mutating func set(_ x: Int, _ y: Int, _ i: UInt8) {
        if x >= 0, y >= 0, x < cols, y < rows { a[y * cols + x] = i }
    }

    static func w(_ s: String) -> Int { max(0, s.count * 6 - 1) }

    mutating func text(_ s: String, _ x: Int, _ y: Int, _ i: UInt8) {
        var cx = x
        let e = (Self.runFrames - run) * 42, late = 60 + (y / 7) % 3 * 30
        for (n, c) in s.enumerated() {
            var ch = c
            if run > 0, c != " ", e <= late + min(n, 9) * 45 {
                let v = Int(c.unicodeScalars.first?.value ?? 0)
                ch = Glitch.pool[abs(run * 7 + n * 13 + y * 5 + v) % Glitch.pool.count]
            }
            let g = Font7.glyph(ch)
            for j in 0..<7 { for k in 0..<5 where g[j * 5 + k] { set(cx + k, y + j, i) } }
            cx += 6
        }
    }

    mutating func icon(_ rows: [String], _ x: Int, _ y: Int, _ i: UInt8) {
        for (j, r) in rows.enumerated() { for (k, c) in r.enumerated() where c == "#" { set(x + k, y + j, i) } }
    }

    private static func inset(_ w: Int, _ h: Int) -> [Int] {
        let r = Double(h) / 2
        return (0..<h).map { j in
            let d = abs(Double(j) - Double(h - 1) / 2)
            return min(w / 2, max(0, Int((r - (r * r - d * d).squareRoot() - 0.1).rounded())))
        }
    }

    /// Solid capsule.
    mutating func pill(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        for (j, e) in Self.inset(w, h).enumerated() where w - e > e { for k in e..<(w - e) { set(x + k, y + j, Self.fill) } }
    }

    /// Outline of a capsule.
    mutating func ring(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ i: UInt8) {
        let p = Self.inset(w, h)
        func inside(_ k: Int, _ j: Int) -> Bool { j >= 0 && j < h && k >= p[j] && k < w - p[j] }
        for j in 0..<h { for k in 0..<w where inside(k, j) {
            if !(inside(k - 1, j) && inside(k + 1, j) && inside(k, j - 1) && inside(k, j + 1)) { set(x + k, y + j, i) }
        } }
    }

    func draw(_ ctx: GraphicsContext, at o: CGPoint = .zero, pitch q: CGFloat = EPix.q) {
        var paths = [Path](repeating: Path(), count: inks.count)
        for y in 0..<rows {
            for x in 0..<cols {
                let i = Int(a[y * cols + x])
                if i == 0 { continue }
                let r = q * (i == 5 ? 0.62 : 0.5)
                paths[i].addEllipse(in: CGRect(x: o.x + (CGFloat(x) + 0.5) * q - r, y: o.y + (CGFloat(y) + 0.5) * q - r, width: r * 2, height: r * 2))
            }
        }
        for i in 1..<inks.count where !paths[i].isEmpty { ctx.fill(paths[i], with: .color(inks[i])) }
    }
}

/// Colours of the page: the app's dot colour, or black dots when the background is light.
struct ESkin: Equatable {
    let on: Color, mid: Color, low: Color, hi: Color
    let led: Color
    init(_ g: EditGround) {
        led = Theme.lit
        switch g {
        // light grounds: three clearly different darks, the faintest still well apart from the ground itself
        case .white: on = Color(white: 0.0); mid = Color(white: 0.2); low = Color(white: 0.52); hi = .black
        case .grey: on = Color(white: 0.0); mid = Color(white: 0.12); low = Color(white: 0.27); hi = .black
        default: on = Theme.lit; mid = Theme.lit.opacity(0.8); low = Theme.lit.opacity(0.36); hi = Color(white: 0.96)
        }
    }
}

enum EIcon {
    static let x = [".........", ".#.....#.", "..#...#..", "...#.#...", "....#....", "...#.#...", "..#...#..", ".#.....#.", "........."]
    static let undo = ["..#......", ".##......", "######...", ".##...#..", "..#....#.", ".......#.", ".......#.", "......#..", "..####..."]
    static let redo = ["......#..", "......##.", "...######", "..#...##.", ".#....#..", ".#.......", ".#.......", "..#......", "...####.."]
    static let photo = [".......#.", "#####.###", "#......#.", "#.##.....", "#.##....#", "#.....#.#", "#..#.##.#", "#.######.", "#########"]
    static let compare = ["#########", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#########"]
    static let sides = ["####.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "#..#.####", "####.####"]
    static let stack = ["#########", "#.......#", "#.......#", "#########", ".........", "#########", "#########", "#########", "#########"]
    static func of(_ g: EditGroup) -> [String] {
        switch g {
        case .gallery: return ["###.#.###", "###.#.###", "###.#.###", ".........", "###.#.###", "###.#.###", "###.#.###", ".........", "#########"]
        case .light: return ["....#....", ".#.....#.", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".#.....#.", "....#...."]
        case .color: return ["....#....", "....#....", "...###...", "..#####..", ".#######.", ".##.####.", ".##.####.", ".###.###.", "...###..."]
        case .curve: return ["#......##", "#.....#..", "#....#...", "#....#...", "#...#....", "#...#....", "#..#.....", "###......", "#########"]
        case .mix: return [".#..#..#.", ".#..#..#.", ".#..#.###", "###.#..#.", ".#..#..#.", ".#.###.#.", ".#..#..#.", ".#..#..#.", ".#..#..#."]
        case .grade: return ["..##.##..", ".#..#..#.", "#...#...#", "#...#...#", "#########", "#..#.#..#", "#.#...#.#", ".#.....#.", "..#####.."]
        case .mask: return ["..#.#.#..", ".........", "#...#...#", "...###...", "#..###..#", "...###...", "#...#...#", ".........", "..#.#.#.."]
        case .detail: return ["....#....", "...###...", "...#.#...", "..##.##..", "..#...#..", ".##...##.", ".#.....#.", "##.....##", "#########"]
        case .effect: return ["...#.....", "...#.....", "..###...#", "#######..", "..###....", "...#...#.", "...#..###", ".......#.", ".#......."]
        case .look: return ["#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#########"]
        case .filter: return ["..#####..", ".#..####.", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", ".#..####.", "..#####.."]
        case .fx: return ["..#...#..", "...#.#...", "..#####..", ".##.#.##.", "#########", "#.#####.#", "#.#...#.#", "...#.#...", "........."]
        case .crop: return ["..#......", "..#......", "#######..", "..#...#..", "..#...#..", "..#...#..", "..#######", "......#..", "......#.."]
        case .mark: return ["#########", "#.......#", "#.#...#.#", "#.##.##.#", "#.#.#.#.#", "#.#...#.#", "#.......#", "#########", "........."]
        case .preset: return ["....#....", "....#....", "...###...", "#########", ".#######.", "..#####..", "..#####..", ".##...##.", ".#.....#."]
        }
    }
}

/// Colour wheel made of dots. Hue runs counter-clockwise from the right, white in the middle.
enum EWheel {
    static let n = 49                    // dots across
    private static var cache: [Int: Image] = [:]

    static func disc(_ d: CGFloat) -> Image {
        let key = Int(d.rounded())
        if let i = cache[key] { return i }
        let f = UIGraphicsImageRendererFormat.preferred(); f.opaque = false
        let ui = UIGraphicsImageRenderer(size: CGSize(width: d, height: d), format: f).image { c in
            let cg = c.cgContext, q = d / CGFloat(n), R = Double(n - 1) / 2
            cg.setFillColor(UIColor(white: 0.016, alpha: 1).cgColor); cg.fillEllipse(in: CGRect(x: 0, y: 0, width: d, height: d))
            for y in 0..<n { for x in 0..<n {
                let dx = Double(x) - R, dy = R - Double(y), z = hypot(dx, dy)
                if z > R - 2.6 { continue }
                let h = (atan2(dy, dx) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                cg.setFillColor(tone(h, z / (R - 2.6)).cgColor)
                let r = q * 0.47
                cg.fillEllipse(in: CGRect(x: (CGFloat(x) + 0.5) * q - r, y: (CGFloat(y) + 0.5) * q - r, width: r * 2, height: r * 2))
            } }
        }
        let i = Image(uiImage: ui); cache[key] = i
        return i
    }

    /// Full colour at the rim, white in the middle.
    static func tone(_ h: Double, _ s: Double) -> UIColor {
        let l = 1 - s * 0.46, a = min(l, 1 - l)
        func f(_ n: Double) -> CGFloat { let k = (n + h * 12).truncatingRemainder(dividingBy: 12); return CGFloat(l - a * max(-1, min(k - 3, 9 - k, 1))) }
        return UIColor(red: f(0), green: f(8), blue: f(4), alpha: 1)
    }
}
