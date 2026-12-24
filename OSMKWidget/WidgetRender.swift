import Foundation
import CoreGraphics
import CoreText
import ImageIO
import WidgetKit

// The whole widget is drawn here into one picture: the moulded shell (lit pixel by pixel from a height field),
// and the black dot-matrix screen inside it. Same drawing as the draft page, so what you liked is what you get.

struct WColour { var r, g, b: Double }
extension WColour {
    init(hex: UInt32) { r = Double((hex >> 16) & 255) / 255; g = Double((hex >> 8) & 255) / 255; b = Double(hex & 255) / 255 }
    init(_ t: (Double, Double, Double)) { r = t.0 / 255; g = t.1 / 255; b = t.2 / 255 }
    var lum: Double { 0.3 * r + 0.59 * g + 0.11 * b }
}

/// The low-resolution layer: one pixel here becomes one dot on the screen.
final class DotLayer {
    let cols: Int, rows: Int
    let ctx: CGContext
    init?(_ cols: Int, _ rows: Int) {
        guard cols > 1, rows > 1, let c = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
                                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        self.cols = cols; self.rows = rows; ctx = c
        c.translateBy(x: 0, y: CGFloat(rows)); c.scaleBy(x: 1, y: -1)              // y runs down, as on the draft
    }
    func fill(_ c: WColour, _ a: Double = 1) { ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: a) }
    func stroke(_ c: WColour, _ a: Double = 1, _ w: Double = 1) { ctx.setStrokeColor(red: c.r, green: c.g, blue: c.b, alpha: a); ctx.setLineWidth(w) }
    func dot(_ x: Double, _ y: Double, _ c: WColour, _ a: Double = 1) { fill(c, a); ctx.fill(CGRect(x: x.rounded(.down), y: y.rounded(.down), width: 1, height: 1)) }

    static func w7(_ s: String, _ k: Double = 1) -> Double { Double(max(0, s.count * 6 - 1)) * k }
    func text(_ s: String, _ x: Double, _ y: Double, _ c: WColour, _ k: Double = 1, _ a: Double = 1) {
        fill(c, a)
        var cx = x.rounded(); let y0 = y.rounded()
        for ch0 in s {
            let mac = ch0 == "Ō" || ch0 == "Ū"
            let g = Font7.glyph(mac ? (ch0 == "Ō" ? "O" : "U") : ch0)
            for j in 0..<7 { for i in 0..<5 where g[j * 5 + i] { ctx.fill(CGRect(x: cx + Double(i) * k, y: y0 + Double(j) * k, width: k, height: k)) } }
            if mac { ctx.fill(CGRect(x: cx, y: y0 - 2 * k, width: 5 * k, height: k)) }
            cx += 6 * k
        }
    }
    func textC(_ s: String, _ x: Double, _ y: Double, _ c: WColour, _ k: Double = 1, _ a: Double = 1) { text(s, x - Self.w7(s, k) / 2, y, c, k, a) }
    func textR(_ s: String, _ x: Double, _ y: Double, _ c: WColour, _ k: Double = 1, _ a: Double = 1) { text(s, x - Self.w7(s, k), y, c, k, a) }

    static let m3: [Character: String] = [
        "0": "111101101101111", "1": "010110010010111", "2": "111001111100111", "3": "111001111001111", "4": "101101111001001",
        "5": "111100111001111", "6": "111100111101111", "7": "111001010010010", "8": "111101111101111", "9": "111101111001111",
        "S": "111100111001111", "M": "101111111101101", "T": "111010010010010", "W": "101101111111101", "F": "111100110100100",
        "B": "110101110101110", "K": "101101110101101", "Y": "101101010010010", "O": "111101101101111", ":": "000010000010000",
        "I": "111010010010111", "C": "111100100100111", "J": "001001001101111", "H": "101101111101101", "D": "110101101101110",
        "+": "000010111010000", "E": "111100110100111", "-": "000000111000000", "A": "010101111101101", "P": "110101110100100",
        "L": "100100100100111", "N": "111101101101101", "U": "101101101101111", "G": "111100101101111", "R": "110101110101101", "X": "101101010101101",
        "V": "101101101101010", "Q": "111101101111001", "Z": "111001010100111", ".": "000000000000010", "/": "001001010100100"]
    static func w3(_ s: String) -> Double { Double(s.count * 4 - 1) }
    func text3(_ s: String, _ x: Double, _ y: Double, _ c: WColour, _ a: Double = 1) {
        fill(c, a)
        var cx = x.rounded()
        for ch in s.uppercased() {
            if let g = Self.m3[ch] { for (k, b) in g.enumerated() where b == "1" { ctx.fill(CGRect(x: cx + Double(k % 3), y: y.rounded() + Double(k / 3), width: 1, height: 1)) } }
            cx += 4
        }
    }
}

/// Everything one widget picture needs while it is drawn.
final class WPaint {
    let cfg: OSMKConfig
    let date: Date
    let main: WColour, accent: WColour, white: WColour
    let grey = WColour(r: 140 / 255, g: 140 / 255, b: 136 / 255), dim = WColour(r: 90 / 255, g: 90 / 255, b: 88 / 255)
    let red = WColour(r: 1, g: 52 / 255, b: 46 / 255), blue = WColour(r: 110 / 255, g: 150 / 255, b: 1)
    let lat: Double, lon: Double, placeName: String
    let tz: Double, day: (Int, Int, Int), minute: Double
    var under: [(CGContext, Double, Double, Double) -> Void] = []          // drawn below the lit dots (photos, plates)
    var over: [(CGContext, Double, Double, Double) -> Void] = []           // drawn above them (glows)
    lazy var events = Solar.events(day, lat: lat, lon: lon, tz: tz)
    lazy var photo: (CGImage, [String: String])? = OSMKShare.photo()

    init(_ cfg: OSMKConfig, _ date: Date) {
        self.cfg = cfg; self.date = date
        main = WColour(cfg.main.rgb); accent = WColour(cfg.accent.rgb)
        white = cfg.main == .cream ? WColour(r: 242 / 255, g: 242 / 255, b: 238 / 255) : main
        if let p = OSMKShare.place() { lat = p.lat; lon = p.lon; placeName = p.name ?? "" } else { lat = 13.75; lon = 100.5; placeName = "" }
        let z = TimeZone.current
        tz = Double(z.secondsFromGMT(for: date)) / 3600
        var cal = Calendar(identifier: .gregorian); cal.timeZone = z
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        day = (c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        minute = Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
    func sun(_ m: Double) -> Solar.Pos { Solar.pos(day, m, lat: lat, lon: lon, tz: tz) }
    func clock(_ zone: TimeZone) -> (h: Int, m: Int) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0, c.minute ?? 0)
    }
}

/// Where a picture got to. If a widget is stopped half-way (a crash or running out of time), the next run sees the
/// last step written, never runs that part again, and says on screen what it left out.
final class Probe {
    static var current: Probe?
    let dir: URL?, tag: String
    private(set) var skip: Set<String> = []
    private(set) var note: String?
    init(_ tag: String) {
        self.tag = tag
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let badURL = dir?.appendingPathComponent("probe2-\(tag)-\(ver).bad"), stepURL = dir?.appendingPathComponent("probe2-\(tag).step")
        var bad = Set((badURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "").split(separator: ",").map(String.init))
        if let last = stepURL.flatMap({ try? String(contentsOf: $0, encoding: .utf8) }), last != "done", !last.isEmpty {
            bad.insert(last); if let u = badURL { try? bad.sorted().joined(separator: ",").write(to: u, atomically: true, encoding: .utf8) }
        }
        skip = bad
        if !bad.isEmpty { note = "SKIP " + bad.sorted().joined(separator: " ").uppercased() }
    }
    private let t0 = Date(); private var trail: [String] = []
    func at(_ step: String) {
        trail.append(step.prefix(5).uppercased() + String(Int(Date().timeIntervalSince(t0) * 1000)))
        OSMKShare.log(tag, trail.joined(separator: " "))
        if let u = dir?.appendingPathComponent("probe2-\(tag).step") { try? step.write(to: u, atomically: false, encoding: .utf8) }
    }
    func off(_ step: String) -> Bool { skip.contains(step) }
}

enum WidgetRender {
    static let FT = 12.0, FB = 12.0, FS = 12.0, SR = 9.0                       // frame: the same all round; screen corner = widget corner − frame, so every corner shares one centre

    /// One finished picture for a widget of `size` points.
    static func picture(size: CGSize, family: WidgetFamily, cfg: OSMKConfig, date: Date, scale: Double = 2) -> CGImage? {
        let W = Double(size.width), H = Double(size.height)
        guard W > 40, H > 40, let ctx = CGContext(data: nil, width: Int(W * scale), height: Int(H * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(H * scale)); ctx.scaleBy(x: CGFloat(scale), y: CGFloat(-scale))
        let probe = Probe(family == .systemLarge ? "L" : family == .systemMedium ? "M" : "S"); Probe.current = probe
        probe.at("paint")
        let P = WPaint(cfg, date)
        if family == .systemLarge && cfg.base == .photo {
            probe.at("mark"); stamp(ctx, W, H, scale, P)
            let out = ctx.makeImage(); probe.at("done"); return out
        }
        let scr = CGRect(x: FS, y: FT, width: W - FS * 2, height: H - FT - FB)
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        // the screen
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: scr, cornerWidth: SR, cornerHeight: SR, transform: nil)); ctx.clip()
        ctx.translateBy(x: scr.minX, y: scr.minY)
        let clockOnly = family == .systemSmall && cfg.left == .clock
        if !probe.off("screen") {
            screen(ctx, Double(scr.width), Double(scr.height), clockOnly ? 1.35 : 1.45, P) { a in
                content(a, family, P)
                if let n = probe.note { a.layer.text3(n, 3, Double(a.rows) - 7, P.red) }
                probe.at("light")
            }
        }
        ctx.restoreGState()
        // the shell over it
        probe.at("shell")
        if !probe.off("shell"), let shell = Shell.image(W: W, H: H, scale: scale, cfg: cfg) { drawUp(ctx, shell, CGRect(x: 0, y: 0, width: W, height: H)) }
        probe.at("engrave")
        if !probe.off("engrave") { Shell.engrave(ctx, W: W, H: H, cfg: cfg) }
        let out = ctx.makeImage()
        probe.at("done")
        return out
    }

    // MARK: 4x4 photo = the STEEL FRAME watermark

    private static func bundled(_ name: String, _ ext: String) -> CGImage? {
        guard let p = Bundle.main.path(forResource: name, ofType: ext),
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// The whole widget is the watermark: the shell's material all round, the photo in a glass window, the info pill under it.
    /// One margin everywhere, and every corner curves round the widget corner's own centre.
    static func stamp(_ ctx: CGContext, _ W: Double, _ H: Double, _ scale: Double, _ P: WPaint) {
        let M = 12.0, PILL = 30.0, GAP = 8.0, R = Shell.R
        let all = CGRect(x: 0, y: 0, width: W, height: H), outer = CGPath(roundedRect: all, cornerWidth: R, cornerHeight: R, transform: nil)
        ctx.saveGState(); ctx.addPath(outer); ctx.clip()
        let shell = P.cfg.shell
        // as on the STEEL FRAME watermark draft: U is one hundredth of the photo's side, so the frame (M) is 5.5 U
        let U = M / 5.5
        let win = CGRect(x: M, y: M, width: W - 2 * M, height: H - 2 * M - PILL - GAP), wr = R - M
        let pill = CGRect(x: M, y: H - M - PILL, width: W - 2 * M, height: PILL), pr = PILL / 2
        if shell.carbon, let tile = bundled(shell == .carbonMatte ? "wm_cmatte" : "wm_cgloss", "jpg") {
            let T = max(16, Double(tile.width) * max(0.25, U * 0.06))
            ctx.saveGState(); ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)
            ctx.draw(tile, in: CGRect(x: 0, y: H - T, width: T, height: T), byTiling: true)
            ctx.restoreGState()
            // the raised carbon (CoatCore.c): rolls down at the edge and into the photo window and the pill; gloss mirrors a studio
            if let base = ctx.data {
                let k = scale, px = base.assumingMemoryBound(to: UInt8.self), st = Int32(ctx.bytesPerRow), w = Int32(ctx.width), h = Int32(ctx.height)
                let hs: [Float] = [win.minX, win.minY, win.width, win.height, CGFloat(wr), pill.minX, pill.minY, pill.width, pill.height, CGFloat(pr)].map { Float($0 * k) }
                bc_coat(px, st, w, h, 0, h, 0, 0, Float(W * k), Float(H * k), Float(R * k), hs, 2, Float(U * k), shell == .carbonGloss ? 1 : 0)
            }
        } else {
            let c = WColour(hex: Shell.colours(P.cfg)[0])
            ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: 1); ctx.fill(all)
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 1, alpha: 0.10), CGColor(gray: 0, alpha: 0.12)] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
            }
        }
        ctx.restoreGState()
        // outer rim: a thin line of light just inside the edge, brighter at the top
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: all.insetBy(dx: 0.75, dy: 0.75), cornerWidth: R - 0.75, cornerHeight: R - 0.75, transform: nil))
        ctx.setLineWidth(0.9); ctx.replacePathWithStrokedPath(); ctx.clip()
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 1, alpha: 0.75), CGColor(gray: 1, alpha: 0.2)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        }
        ctx.restoreGState()
        func glassEdge(_ r: CGRect, _ rad: Double) {
            let lip = CGMutablePath()
            lip.addPath(CGPath(roundedRect: r.offsetBy(dx: 0, dy: 1.5), cornerWidth: rad, cornerHeight: rad, transform: nil))
            lip.addPath(CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil))
            ctx.setFillColor(gray: 1, alpha: 0.62); ctx.addPath(lip); ctx.fillPath(using: .evenOdd)
            ctx.setLineWidth(0.6); ctx.setStrokeColor(gray: 1, alpha: 0.24)
            ctx.addPath(CGPath(roundedRect: r.insetBy(dx: -0.5, dy: -0.5), cornerWidth: rad + 0.5, cornerHeight: rad + 0.5, transform: nil)); ctx.strokePath()
        }
        // photo window
        glassEdge(win, wr)
        ctx.saveGState(); ctx.addPath(CGPath(roundedRect: win, cornerWidth: wr, cornerHeight: wr, transform: nil)); ctx.clip()
        if let img = P.photo?.0 {
            let iw = Double(img.width), ih = Double(img.height), s = max(Double(win.width) / iw, Double(win.height) / ih)
            drawUp(ctx, img, CGRect(x: Double(win.midX) - iw * s / 2, y: Double(win.midY) - ih * s / 2, width: iw * s, height: ih * s))
        } else { ctx.setFillColor(gray: 0.05, alpha: 1); ctx.fill(win) }
        ctx.restoreGState()
        ctx.setLineWidth(1); ctx.setStrokeColor(gray: 0, alpha: 0.75)
        ctx.addPath(CGPath(roundedRect: win.insetBy(dx: 0.5, dy: 0.5), cornerWidth: wr - 0.5, cornerHeight: wr - 0.5, transform: nil)); ctx.strokePath()
        // info pill: black glass with its dot grid
        glassEdge(pill, pr)
        let pp = CGPath(roundedRect: pill, cornerWidth: pr, cornerHeight: pr, transform: nil)
        ctx.setFillColor(gray: 0, alpha: 1); ctx.addPath(pp); ctx.fillPath()
        ctx.saveGState(); ctx.addPath(pp); ctx.clip()
        let dots = CGMutablePath(); var yy = Double(pill.minY) + 0.5
        while yy < Double(pill.maxY) { var xx = Double(pill.minX) + 0.5; while xx < Double(pill.maxX) { dots.addEllipse(in: CGRect(x: xx - 0.17, y: yy - 0.17, width: 0.34, height: 0.34)); xx += 1 }; yy += 1 }
        ctx.setFillColor(gray: 0.094, alpha: 1); ctx.addPath(dots); ctx.fillPath()
        // a shadow along the top of the pill (its glass is set in), as on the draft
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.6), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: pill.minY), end: CGPoint(x: 0, y: pill.minY + pill.height * 0.35), options: [])
        }
        ctx.restoreGState()
        ctx.setLineWidth(1); ctx.setStrokeColor(gray: 0, alpha: 0.7)
        ctx.addPath(CGPath(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), cornerWidth: pr - 0.5, cornerHeight: pr - 0.5, transform: nil)); ctx.strokePath()
        // writing, in our OSMK Dot type
        let i = P.photo?.1 ?? [:]
        func put(_ t: String, _ size: Double, _ c: WColour, _ x: Double, _ base: Double, right: Bool) {
            let font = CTFontCreateWithName("OSMKDotRoundFlat-Bold" as CFString, size, nil)
            let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: c.r, green: c.g, blue: c.b, alpha: 1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: attrs))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: right ? x - w : x, y: base); ctx.scaleBy(x: 1, y: -1)
            // lit like an LED: a soft glow of its own colour round the dots, then the dots twice so the thin ones read
            ctx.setShadow(offset: .zero, blur: 2.2, color: CGColor(red: c.r, green: c.g, blue: c.b, alpha: 0.7))
            CTLineDraw(line, ctx)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.textPosition = .zero; CTLineDraw(line, ctx)
            ctx.restoreGState()
        }
        let cy = Double(pill.midY), lx = Double(pill.minX) + 14, rx = Double(pill.maxX) - 14
        let cream = WColour(r: 1, g: 248 / 255, b: 232 / 255), soft = WColour(r: 0.84, g: 0.84, b: 0.82)
        put("OSUMIKA", 11.5, cream, lx, cy - 1, right: false)
        put("カメラシステム", 8, soft, lx, cy + 9, right: false)
        if P.photo == nil {
            put("SHOOT A PHOTO IN OSUMIKA", 9, soft, rx, cy + 3, right: true)
        } else {
            put((i["meta"] ?? "").uppercased(), 9, cream, rx, cy - 1, right: true)
            let look = (i["look"] ?? "").uppercased(), when = ((i["date"] ?? "") + " " + (i["time"] ?? "")).uppercased()
            put(look.isEmpty ? when : look + " · " + when, 8, WColour(r: 1, g: 0.33, b: 0.28), rx, cy + 9, right: true)
        }
    }

    /// Draws a CGImage the right way up in our y-down context.
    static func drawUp(_ ctx: CGContext, _ img: CGImage, _ r: CGRect) {
        ctx.saveGState(); ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height)); ctx.restoreGState()
    }

    struct Area { let layer: DotLayer; let p: Double; let cols: Int; let rows: Int }

    /// Draw on the dot layer, then light it as dots with a soft LED glow.
    static func screen(_ ctx: CGContext, _ w: Double, _ h: Double, _ p: Double, _ P: WPaint, _ draw: (Area) -> Void) {
        let cols = Int(w / p), rows = Int(h / p)
        guard let L = DotLayer(cols, rows) else { return }
        let ox = (w - Double(cols) * p) / 2, oy = (h - Double(rows) * p) / 2
        draw(Area(layer: L, p: p, cols: cols, rows: rows))
        guard let limg = L.ctx.makeImage(), let data = L.ctx.data else { return }
        let px = data.bindMemory(to: UInt8.self, capacity: cols * rows * 4)
        ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // unlit glass dots: one row is drawn as a path, then stamped down the screen (one path for every dot of a 4x4
        // widget held tens of megabytes, more than iOS lets a widget have, and it was stopped there)
        let rowPath = CGMutablePath(), r0 = p * 0.17
        for i in 0..<cols { rowPath.addEllipse(in: CGRect(x: ox + (Double(i) + 0.5) * p - r0, y: (0.5) * p - r0, width: r0 * 2, height: r0 * 2)) }
        ctx.setFillColor(red: 0.086, green: 0.086, blue: 0.086, alpha: 1)
        for j in 0..<rows {
            ctx.saveGState(); ctx.translateBy(x: 0, y: oy + Double(j) * p); ctx.addPath(rowPath); ctx.fillPath(); ctx.restoreGState()
        }
        // glow: the layer blurred a little, under everything
        _ = limg
        if let blur = softGlow(px, cols, rows) {
            ctx.saveGState(); ctx.setAlpha(0.75); ctx.interpolationQuality = .high
            drawUp(ctx, blur, CGRect(x: ox, y: oy, width: Double(cols) * p, height: Double(rows) * p)); ctx.restoreGState()
        }
        for f in P.under { f(ctx, ox, oy, p) }
        // lit dots, grouped by colour and brightness, a row at a time so the paths stay small
        for j in 0..<rows {
        var groups: [Int: (CGMutablePath, Double, Double, Double, Double)] = [:]
        for i in 0..<cols {
            let k = (j * cols + i) * 4, a = Double(px[k + 3]) / 255
            guard a > 0.04 else { continue }
            let r = Double(px[k]), g = Double(px[k + 1]), b = Double(px[k + 2]), m = max(r, g, b, 1)
            let br = m / 255 / max(a, 0.01) * a                               // premultiplied → brightness
            let lv = min(4, Int((min(1, br) * 4).rounded()))
            guard lv > 0 else { continue }
            let nr = r / m, ng = g / m, nb = b / m
            let key = (Int(nr * 15) << 12) | (Int(ng * 15) << 8) | (Int(nb * 15) << 4) | lv
            let rad = p * (0.2 + 0.24 * (Double(lv) / 4).squareRoot())
            let e = groups[key] ?? (CGMutablePath(), nr, ng, nb, Double(lv) / 4)
            e.0.addEllipse(in: CGRect(x: ox + (Double(i) + 0.5) * p - rad, y: oy + (Double(j) + 0.5) * p - rad, width: rad * 2, height: rad * 2))
            groups[key] = e
        }
        for (_, e) in groups {
            ctx.setFillColor(red: e.1, green: e.2, blue: e.3, alpha: 0.35 + 0.65 * e.4); ctx.addPath(e.0); ctx.fillPath()
        }
        }
        for f in P.over { f(ctx, ox, oy, p) }
        // the glass: a shadow under the upper lip and a faint reflection
        let cs = CGColorSpaceCreateDeviceRGB()
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 0.65), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h * 0.18), options: [])
        }
        if let g = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 0.07), CGColor(gray: 1, alpha: 0.025), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 0.38, 0.39]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: h), options: [])
        }
    }

    /// The layer softened on the CPU (two passes of a 3-wide box each way, about a 1-dot Gaussian). No GPU in a widget.
    static func softGlow(_ src: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int) -> CGImage? {
        let n = w * h * 4
        var a = [UInt16](repeating: 0, count: n), b = [UInt16](repeating: 0, count: n)
        for k in 0..<n { a[k] = UInt16(src[k]) * 64 }
        for _ in 0..<2 {
            for y in 0..<h { for x in 0..<w { for c in 0..<4 {
                let k = (y * w + x) * 4 + c
                let l = x > 0 ? a[k - 4] : a[k], r = x < w - 1 ? a[k + 4] : a[k]
                b[k] = UInt16((UInt32(l) + UInt32(a[k]) + UInt32(r)) / 3)
            } } }
            for y in 0..<h { for x in 0..<w { for c in 0..<4 {
                let k = (y * w + x) * 4 + c
                let u = y > 0 ? b[k - w * 4] : b[k], d = y < h - 1 ? b[k + w * 4] : b[k]
                a[k] = UInt16((UInt32(u) + UInt32(b[k]) + UInt32(d)) / 3)
            } } }
        }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let d = ctx.data?.bindMemory(to: UInt8.self, capacity: n) else { return nil }
        for k in 0..<n { d[k] = UInt8(min(255, a[k] / 64)) }
        return ctx.makeImage()
    }

    // MARK: what goes on the screen

    static func content(_ a: Area, _ family: WidgetFamily, _ P: WPaint) {
        let C = Double(a.cols), R = Double(a.rows), cfg = P.cfg
        func twoUp(_ y0: Double, _ h: Double) {
            if cfg.layout == .wide { wide(cfg.wide, a, 0, y0, C, h, P); return }
            let half = (C / 2).rounded(.down)
            module(cfg.left, a, 0, y0, half, h, P); rule(a.layer, half, y0 + 3, half, y0 + h - 3, P)
            module(cfg.right, a, half + 1, y0, C - half - 1, h, P)
        }
        switch family {
        case .systemSmall: module(cfg.left, a, 0, 0, C, R, P)
        case .systemMedium: twoUp(0, R)
        default:
            if cfg.base == .photo { largePhoto(a, P); return }
            let top = (R * 0.47).rounded()
            let pr = Probe.current
            pr?.at("top"); if pr?.off("top") != true { twoUp(0, top) }
            rule(a.layer, 4, top, C - 4, top, P)
            pr?.at("earth"); if pr?.off("earth") != true { earth(a, 2, top + 3, C - 4, R - top - 5, P) }
            pr?.at("after")
        }
    }

    static func rule(_ L: DotLayer, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ P: WPaint) {
        L.fill(P.dim, 0.6)
        if x0 == x1 { var j = y0; while j < y1 { L.ctx.fill(CGRect(x: x0, y: j, width: 1, height: 1)); j += 2 } }
        else { var i = x0; while i < x1 { L.ctx.fill(CGRect(x: i, y: y0, width: 1, height: 1)); i += 2 } }
    }

    static func module(_ m: WModule, _ a: Area, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        switch m {
        case .clock: let s = min(W, H) - 2; triClock(a, (X + (W - s) / 2).rounded(), (Y + (H - s) / 2).rounded(), s, P)
        case .calendar: calendar(a.layer, X + 2, Y + 2, W - 4, H - 4, P)
        case .golden: golden(a, X + 3, Y + 3, W - 6, H - 6, P)
        case .sun: sunPanel(a, X + 3, Y + 3, W - 6, H - 6, P)
        case .photo: photoUnder(P, X + 1, Y + 1, W - 2, H - 2, 7)
        }
    }
    static func wide(_ m: WWide, _ a: Area, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        switch m {
        case .sunWide: sunPanel(a, X + 3, Y + 3, W - 6, H - 6, P)
        case .photoInfo:
            let pw = (W * 0.55).rounded(); photoUnder(P, X + 1, Y + 1, pw - 2, H - 2, 7)
            let st = min(10, ((H - 4) / 7).rounded(.down)); var y = Y + 2
            let i = P.photo?.1 ?? [:]
            let date: String = i["date"] ?? "--", time: String = i["time"] ?? "", meta: String = i["meta"] ?? ""
            let look: String = i["look"] ?? "", place: String = i["place"] ?? ""
            var lines: [(String, WColour, Double)] = [("OSUMIKA", P.accent, 1.0)]
            lines.append((date, P.white, 1.0)); lines.append((time, P.white, 0.8)); lines.append((meta, P.grey, 1.0))
            lines.append((look, P.red, 1.0)); lines.append((place, P.grey, 0.8))
            for (t, c, al) in lines {
                let room = Int((W - pw - 3) / 6); a.layer.text(String(t.uppercased().prefix(max(1, room))), X + pw + 3, y, c, 1, al); y += st
            }
        }
    }

    /// The photo goes on the glass itself, under the dots, with round corners.
    static func photoUnder(_ P: WPaint, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ r: Double) {
        P.under.append { ctx, ox, oy, p in
            let rect = CGRect(x: ox + X * p, y: oy + Y * p, width: W * p, height: H * p)
            ctx.saveGState(); ctx.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)); ctx.clip()
            if let img = P.photo?.0 {
                let iw = Double(img.width), ih = Double(img.height), s = max(Double(rect.width) / iw, Double(rect.height) / ih)
                let dw = iw * s, dh = ih * s
                drawUp(ctx, img, CGRect(x: Double(rect.midX) - dw / 2, y: Double(rect.midY) - dh / 2, width: dw, height: dh))
            } else {
                ctx.setFillColor(gray: 0.06, alpha: 1); ctx.fill(rect)
            }
            ctx.restoreGState()
        }
    }

    static func largePhoto(_ a: Area, _ P: WPaint) {
        let C = Double(a.cols), R = Double(a.rows), barH = 26.0, ph = R - barH - 8
        photoUnder(P, 4, 4, C - 8, ph, 6)
        P.under.append { ctx, ox, oy, p in
            // the photo in a glass window, as on the STEEL FRAME watermark: hard white lip under it, black rim, faint light line round
            let win = CGRect(x: ox + 4 * p, y: oy + 4 * p, width: (C - 8) * p, height: ph * p), wr = 6.0
            let lip = CGMutablePath()
            lip.addPath(CGPath(roundedRect: win.offsetBy(dx: 0, dy: 1.5), cornerWidth: wr, cornerHeight: wr, transform: nil))
            lip.addPath(CGPath(roundedRect: win, cornerWidth: wr, cornerHeight: wr, transform: nil))
            ctx.setFillColor(gray: 1, alpha: 0.6); ctx.addPath(lip); ctx.fillPath(using: .evenOdd)
            ctx.setLineWidth(0.6); ctx.setStrokeColor(gray: 1, alpha: 0.28)
            ctx.addPath(CGPath(roundedRect: win.insetBy(dx: -0.3, dy: -0.3), cornerWidth: wr + 0.3, cornerHeight: wr + 0.3, transform: nil)); ctx.strokePath()
            ctx.setLineWidth(1); ctx.setStrokeColor(gray: 0, alpha: 0.7)
            ctx.addPath(CGPath(roundedRect: win.insetBy(dx: 0.5, dy: 0.5), cornerWidth: wr - 0.5, cornerHeight: wr - 0.5, transform: nil)); ctx.strokePath()
        }
        P.under.append { ctx, ox, oy, p in
            // the pill display, drawn as the app's DotPanel: black glass, 1 pt black border, a hard white lip 1.5 pt below
            let outer = CGRect(x: ox + 4 * p, y: oy + (ph + 7) * p, width: (C - 8) * p, height: (barH - 3) * p)
            let rr = outer.height / 2
            let lip = CGMutablePath()
            lip.addPath(CGPath(roundedRect: outer.offsetBy(dx: 0, dy: 1.5), cornerWidth: rr, cornerHeight: rr, transform: nil))
            lip.addPath(CGPath(roundedRect: outer, cornerWidth: rr, cornerHeight: rr, transform: nil))
            ctx.setFillColor(gray: 1, alpha: 0.7); ctx.addPath(lip); ctx.fillPath(using: .evenOdd)
            ctx.setLineWidth(0.6); ctx.setStrokeColor(gray: 1, alpha: 0.3)
            ctx.addPath(CGPath(roundedRect: outer.insetBy(dx: -0.3, dy: -0.3), cornerWidth: rr + 0.3, cornerHeight: rr + 0.3, transform: nil)); ctx.strokePath()
            let glass = outer, gr = glass.height / 2
            ctx.setFillColor(gray: 0.0, alpha: 1); ctx.addPath(CGPath(roundedRect: glass, cornerWidth: gr, cornerHeight: gr, transform: nil)); ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: glass, cornerWidth: gr, cornerHeight: gr, transform: nil)); ctx.clip()
            ctx.setFillColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1)
            var yy = glass.minY + p * 0.5
            while yy < glass.maxY { var xx = glass.minX + p * 0.5; while xx < glass.maxX { ctx.fillEllipse(in: CGRect(x: xx - p * 0.17, y: yy - p * 0.17, width: p * 0.34, height: p * 0.34)); xx += p }; yy += p }
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.7), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: glass.minY), end: CGPoint(x: 0, y: glass.minY + glass.height * 0.35), options: [])
            }
            ctx.restoreGState()
            ctx.setLineWidth(1); ctx.setStrokeColor(gray: 0, alpha: 0.7)
            ctx.addPath(CGPath(roundedRect: glass.insetBy(dx: 0.5, dy: 0.5), cornerWidth: gr - 0.5, cornerHeight: gr - 0.5, transform: nil)); ctx.strokePath()
        }
        let L = a.layer, cy = ph + 8 + (barH - 4) / 2, i = P.photo?.1 ?? [:]
        L.text("OSUMIKA", 16, cy - 9, P.white); L.text("カメラシステム", 16, cy + 1, P.grey, 1, 0.85)
        L.textR((i["meta"] ?? "").uppercased(), C - 16, cy - 9, P.white, 1, 0.9)
        L.textR(((i["look"] ?? "") + " · " + (i["date"] ?? "") + " " + (i["time"] ?? "")).uppercased(), C - 16, cy + 1, P.red, 1, 0.9)
        if P.photo == nil { L.textC("SHOOT A PHOTO IN OSUMIKA", C / 2, ph / 2, P.grey) }
    }

    // MARK: the triangle clock

    static func triPath(_ pts: [(Double, Double)], _ rad: Double) -> CGPath {
        let path = CGMutablePath(), n = pts.count
        for i in 0..<n {
            let a = pts[(i + n - 1) % n], b = pts[i], c = pts[(i + 1) % n]
            let v1 = (a.0 - b.0, a.1 - b.1), v2 = (c.0 - b.0, c.1 - b.1), l1 = hypot(v1.0, v1.1), l2 = hypot(v2.0, v2.1), q = min(rad, l1 / 2, l2 / 2)
            let p1 = CGPoint(x: b.0 + v1.0 / l1 * q, y: b.1 + v1.1 / l1 * q), p2 = CGPoint(x: b.0 + v2.0 / l2 * q, y: b.1 + v2.1 / l2 * q)
            if i == 0 { path.move(to: p1) } else { path.addLine(to: p1) }
            path.addQuadCurve(to: p2, control: CGPoint(x: b.0, y: b.1))
        }
        path.closeSubpath(); return path
    }
    static func rayHit(_ I: (Double, Double), _ d: (Double, Double), _ pts: [(Double, Double)]) -> Double {
        var best = 1e9
        for i in 0..<pts.count {
            let a = pts[i], b = pts[(i + 1) % pts.count], ex = b.0 - a.0, ey = b.1 - a.1, den = d.0 * ey - d.1 * ex
            if abs(den) < 1e-9 { continue }
            let t = ((a.0 - I.0) * ey - (a.1 - I.1) * ex) / den, u = ((a.0 - I.0) * d.1 - (a.1 - I.1) * d.0) / den
            if t > 0, u >= 0, u <= 1 { best = min(best, t) }
        }
        return best
    }

    static func triClock(_ A: Area, _ X: Double, _ Y: Double, _ a: Double, _ P: WPaint) {
        let L = A.layer, g = max(6, (a * 0.12).rounded()), small = a < 84, hands = P.cfg.face == .hands
        let home = P.cfg.homeZone.zone, other = P.cfg.zone.zone
        let hc = P.cfg.homeZone == .local ? homeCode(home) : P.cfg.homeZone.code
        struct Tri { let pts: [(Double, Double)]; let c: WColour; let z: (h: Int, m: Int); let name: String; let tz: String; let nums: [Int] }
        let tris = [Tri(pts: [(X, Y + g), (X, Y + a), (X + a - g, Y + a)], c: P.main, z: P.clock(home), name: hc, tz: tzAbbr(home, P.date), nums: [12, 10, 8, 6]),
                    Tri(pts: [(X + g, Y), (X + a, Y), (X + a, Y + a - g)], c: P.accent, z: P.clock(other), name: P.cfg.zone == .local ? homeCode(other) : P.cfg.zone.code, tz: tzAbbr(other, P.date), nums: [6, 4, 2, 12])]
        for (ti, T) in tris.enumerated() {
            let r = (a - g) * (2 - 2.0.squareRoot()) / 2
            let I = ti == 0 ? (X + r + 0.5, Y + a - r - 0.5) : (X + a - r - 0.5, Y + r + 0.5)
            L.stroke(T.c, 1, 1)
            L.ctx.addPath(triPath(T.pts.map { ($0.0 + (ti == 1 ? -0.5 : 0.5), $0.1 + (ti == 1 ? 0.5 : -0.5)) }, max(3, a * 0.07))); L.ctx.strokePath()
            for k in 0..<60 {
                let th = Double(k) / 60 * 2 * .pi, dir = (sin(th), -cos(th)), d = rayHit(I, dir, T.pts), big = k % 5 == 0
                L.fill(T.c, big ? 1 : 0.4)
                for q in big ? [d - 2.4, d - 3.4] : [d - 2.4] { L.ctx.fill(CGRect(x: (I.0 + dir.0 * q - 0.5).rounded(), y: (I.1 + dir.1 * q - 0.5).rounded(), width: 1, height: 1)) }
                let h = k / 5
                if big, hands, T.nums.contains(h == 0 ? 12 : h) {
                    let q2 = d - (small ? 7.2 : 8.4), n = String(h == 0 ? 12 : h), cx = I.0 + dir.0 * q2, cy = I.1 + dir.1 * q2
                    if small { L.text3(n, cx - DotLayer.w3(n) / 2, cy - 2.5, T.c, 0.95) } else { L.textC(n, cx, cy - 3.5, T.c, 1, 0.95) }
                }
            }
            if hands {
                let hh = (Double(T.z.h % 12) + Double(T.z.m) / 60) / 12 * 2 * .pi, mm = Double(T.z.m) / 60 * 2 * .pi
                L.ctx.setLineCap(.round)
                for (th, f, wd) in [(hh, 0.5, 2.0), (mm, 0.78, 1.3)] {
                    let dir = (sin(th), -cos(th)), d = rayHit(I, dir, T.pts) * f
                    L.stroke(T.c, 1, wd); L.ctx.move(to: CGPoint(x: I.0, y: I.1)); L.ctx.addLine(to: CGPoint(x: I.0 + dir.0 * d, y: I.1 + dir.1 * d)); L.ctx.strokePath()
                }
                L.ctx.setFillColor(gray: 0, alpha: 1); L.ctx.fillEllipse(in: CGRect(x: I.0 - 2, y: I.1 - 2, width: 4, height: 4))
                L.stroke(T.c, 1, 1.1); L.ctx.strokeEllipse(in: CGRect(x: I.0 - 2.2, y: I.1 - 2.2, width: 4.4, height: 4.4))
                // the city sits in the triangle's sharp end, away from the hands; its time is written on the diagonal
                // kept clear of the slanted edge: below it on the left triangle, above it on the right one
                if ti == 0 {
                    if small { L.text3(T.name, X + a - g - 12 - DotLayer.w3(T.name), Y + a - 9, T.c) }
                    else { L.textR(T.name, X + a - g - 15, Y + a - 12, T.c) }
                } else {
                    if small { L.text3(T.name, X + g + 12, Y + 4, T.c) } else { L.text(T.name, X + g + 15, Y + 5, T.c) }
                }
            } else {
                let hs = String(format: "%02d", T.z.h), ms = String(format: "%02d", T.z.m)
                L.textC(hs, I.0, I.1 - 15, T.c, 2); L.textC(ms, I.0, I.1 + 1, T.c, 2, 0.85)
                if ti == 0 { L.text3(T.name, X + a - g - 26, Y + a - 8, T.c, 0.8) } else { L.text3(T.name, X + g + 15, Y + 3, T.c, 0.8) }
            }
        }
        // the gap: a dotted rule down the diagonal, with the two times and the difference written along it
        let diff = Double(other.secondsFromGMT(for: P.date) - home.secondsFromGMT(for: P.date)) / 3600
        let dl = (diff >= 0 ? "+" : "") + (diff == diff.rounded() ? String(Int(diff)) : String(format: "%.1f", diff)) + "H DIFF"
        var labels: [(String, WColour, Double)] = [(dl, P.grey, 0.5)]
        if hands {
            let t0 = tris[0], t1 = tris[1]
            labels.append((String(format: "%02d:%02d ", t1.z.h, t1.z.m) + t1.tz, P.accent, 0.21))
            labels.append((String(format: "%02d:%02d ", t0.z.h, t0.z.m) + t0.tz, P.main, 0.79))
        }
        let s2 = 2.0.squareRoot()
        L.fill(P.grey, 0.55)
        var u = 0.0
        while u <= a {
            let free = labels.allSatisfy { abs(u - a * $0.2) * s2 >= DotLayer.w3($0.0) / 2 + 3 }
            if free { L.ctx.fill(CGRect(x: (X + u).rounded(), y: (Y + u).rounded(), width: 1, height: 1)) }
            u += 2.4
        }
        for (label, col, t) in labels {
            let bright = label == dl ? 1.2 : 1.0
            P.over.append { ctx, ox, oy, p in
                let cx = ox + (X + a * t) * p, cy = oy + (Y + a * t) * p, w = DotLayer.w3(label) * p
                ctx.saveGState(); ctx.translateBy(x: cx, y: cy); ctx.rotate(by: .pi / 4)
                ctx.setFillColor(red: min(1, col.r * bright), green: min(1, col.g * bright), blue: min(1, col.b * bright), alpha: 0.9)
                var px = -w / 2
                for ch in label.uppercased() { if let gl = DotLayer.m3[ch] { for (k, b) in gl.enumerated() where b == "1" {
                    let a1 = px + (Double(k % 3) + 0.5) * p, b1 = (Double(k / 3) - 2) * p, rr = p * 0.36
                    ctx.fillEllipse(in: CGRect(x: a1 - rr, y: b1 - rr, width: rr * 2, height: rr * 2)) } }; px += 4 * p }
                ctx.restoreGState()
            }
        }
    }
    static func homeCode(_ z: TimeZone) -> String {
        let city = z.identifier.split(separator: "/").last.map(String.init) ?? "HOME"
        let map = ["Bangkok": "BKK", "Tokyo": "TYO", "Seoul": "SEL", "Shanghai": "SHA", "Singapore": "SIN", "Dubai": "DXB", "London": "LON",
                   "Paris": "PAR", "New_York": "NYC", "Los_Angeles": "LAX", "Sydney": "SYD", "Ho_Chi_Minh": "SGN", "Hong_Kong": "HKG"]
        return map[city] ?? String(city.replacingOccurrences(of: "_", with: "").uppercased().prefix(3))
    }
    static func tzAbbr(_ z: TimeZone, _ d: Date) -> String {
        let a = z.abbreviation(for: d) ?? "", known = ["GMT+7": "ICT", "GMT+9": "JST", "GMT+8": "CST", "GMT+4": "GST", "GMT": "GMT", "GMT+1": "CET"]
        return String((known[a] ?? a).prefix(4)).uppercased()
    }

    // MARK: calendar

    static func calendar(_ L: DotLayer, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day], from: P.date)
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        guard let y = c.year, let m = c.month, let today = c.day,
              let first = cal.date(from: DateComponents(year: y, month: m, day: 1)),
              let days = cal.range(of: .day, in: .month, for: first)?.count else { return }
        let wd0 = cal.component(.weekday, from: first) - 1, weeks = Int(ceil(Double(wd0 + days) / 7))
        // small numbers in a block kept to its own size and centred, so it sits evenly beside the other half
        let cw = min((W / 7).rounded(.down), 13), rh = min(10, max(7, ((H - 20) / Double(weeks)).rounded(.down)))
        let bw = cw * 7, bh = 10 + 9 + Double(weeks) * rh - 3
        let x0 = (X + (W - bw) / 2).rounded(), y0 = (Y + max(0, (H - bh) / 2)).rounded()
        L.textC(months[m - 1] + " " + String(y), x0 + bw / 2, y0, P.accent)
        func put(_ s: String, _ cx: Double, _ cy: Double, _ col: WColour, _ al: Double) { L.text3(s, (cx - DotLayer.w3(s) / 2).rounded(), cy, col, al) }
        for (i, ch) in "SMTWTFS".enumerated() { put(String(ch), x0 + cw * Double(i) + cw / 2, y0 + 10, P.grey, i == 0 || i == 6 ? 0.5 : 0.8) }
        for d in 1...days {
            let k = wd0 + d - 1, cx = x0 + cw * Double(k % 7) + cw / 2, cy = y0 + 19 + Double(k / 7) * rh, we = k % 7 == 0 || k % 7 == 6, s = String(d)
            if d == today {
                let tw = DotLayer.w3(s)
                L.stroke(P.accent, 1, 1); L.ctx.stroke(CGRect(x: (cx - tw / 2).rounded() - 1.5, y: cy - 1.5, width: tw + 3, height: 8))
            }
            put(s, cx, cy, d == today ? P.accent : P.white, we ? 0.5 : 0.9)
        }
    }

    // MARK: sun

    static func sunGlow(_ ctx: CGContext, _ X: Double, _ Y: Double, _ r: Double, below: Bool) {
        let R = r * 6, cs = CGColorSpaceCreateDeviceRGB()
        let c0 = below ? (130.0, 165.0, 255.0) : (255.0, 200.0, 130.0), c1 = below ? (70.0, 95.0, 235.0) : (255.0, 95.0, 45.0)
        func col(_ c: (Double, Double, Double), _ a: Double) -> CGColor { CGColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: a) }
        guard let g = CGGradient(colorsSpace: cs, colors: [col(c0, 0.75), col(c1, 0.38), col(c1, 0.12), col(c1, 0)] as CFArray, locations: [0, 0.18, 0.5, 1]) else { return }
        ctx.saveGState(); ctx.setBlendMode(.plusLighter)
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: X, y: Y), startRadius: 0, endCenter: CGPoint(x: X, y: Y), endRadius: R, options: [])
        ctx.restoreGState()
    }

    static func sunPanel(_ A: Area, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        let L = A.layer, ev = P.events, s = P.sun(P.minute)
        let name = P.placeName.isEmpty ? "SUN" : P.placeName
        L.text(String(name.prefix(Int(W / 6))), X, Y, P.accent)
        L.text(String(format: "%.0f°%@", abs(P.lat), P.lat >= 0 ? "N" : "S"), X, Y + 10, P.grey, 1, 0.8)
        L.textR(String(format: "NOW %@%.0f°", s.alt >= 0 ? "+" : "", s.alt), X + W, Y + 10, s.alt >= 0 ? P.white : P.blue, 1, 0.9)
        let top = Y + 22, bot = Y + H - 24, hz = top + (bot - top) * 0.62
        func Xm(_ m: Double) -> Double { X + 2 + m / 1440 * (W - 4) }
        func Ya(_ v: Double) -> Double { v >= 0 ? hz - v / 90 * (hz - top) : hz - v / 90 * (bot - hz) }
        L.fill(P.grey, 0.45); var i = X; while i < X + W { L.ctx.fill(CGRect(x: i, y: hz.rounded(), width: 1, height: 1)); i += 2 }
        var m = 0.0
        while m <= 1440 {
            let v = P.sun(m).alt
            if Int(m) % 8 == 0 || v > -6 {
                let (c, al): (WColour, Double) = v > 6 ? (P.white, 0.85) : v >= -4 ? (P.accent, 1) : v >= -6 ? (P.blue, 1) : (P.dim, 0.5)
                L.dot(Xm(m), Ya(v), c, al)
            }
            m += 4
        }
        let sx = Xm(P.minute).rounded(), sy = Ya(s.alt).rounded(), below = s.alt < 0
        let sc = below ? WColour(r: 150 / 255, g: 180 / 255, b: 1) : WColour(r: 1, g: 214 / 255, b: 150 / 255)
        L.fill(sc); L.ctx.fill(CGRect(x: sx - 1, y: sy - 1, width: 3, height: 3))
        P.over.append { ctx, ox, oy, p in sunGlow(ctx, ox + (sx + 0.5) * p, oy + (sy + 0.5) * p, p * 2.2, below: below) }
        L.text("RISE", X, Y + H - 20, P.grey, 1, 0.8); L.text(Solar.hm(ev.rise), X, Y + H - 11, P.white)
        L.textR("SET", X + W, Y + H - 20, P.grey, 1, 0.8); L.textR(Solar.hm(ev.set), X + W, Y + H - 11, P.accent)
    }

    static func golden(_ A: Area, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        let L = A.layer, ev = P.events, m = P.minute
        var spans: [(Double, Double)] = []
        if let g = ev.goldenAM { spans.append(g) }
        if let g = ev.goldenPM { spans.append(g) }
        let now = spans.first { m >= $0.0 && m < $0.1 }
        let next = spans.filter { $0.0 > m }.min { $0.0 < $1.0 } ?? ev.goldenAM.map { ($0.0 + 1440, $0.1 + 1440) }
        L.text("GOLDEN HOUR", X, Y, P.accent)
        let big: Double = W >= 58 ? 2 : 1
        if let n = now {
            L.text("NOW", X, Y + 11, P.white, 1, 0.8); let t = Solar.hm(n.1 - m)
            L.text(t, X, Y + 20, P.accent, big); L.text("LEFT", X + DotLayer.w7(t, big) + 4, Y + 20 + 7 * big - 7, P.grey, 1, 0.8)
        } else if let n = next {
            L.text("IN", X, Y + 11, P.white, 1, 0.8); L.text(Solar.hm(n.0 - m), X, Y + 20, P.white, big)
        }
        let y2 = Y + 22 + 7 * big
        if H > y2 - Y + 24 {
            L.text3("AM", X, y2, P.grey, 0.8); L.text3(ev.goldenAM.map { Solar.hm($0.0) + "-" + Solar.hm($0.1) } ?? "--", X + 10, y2, P.white, 0.85)
            L.text3("PM", X, y2 + 8, P.grey, 0.8); L.text3(ev.goldenPM.map { Solar.hm($0.0) + "-" + Solar.hm($0.1) } ?? "--", X + 10, y2 + 8, P.accent, 0.95)
        }
        let by = Y + H - 5, t0 = 240.0, t1 = 1260.0
        var i = 0.0
        while i < W {
            let a = P.sun(t0 + (t1 - t0) * i / max(1, W - 1)).alt
            let (c, al): (WColour, Double) = a > 6 ? (P.white, 0.55) : a >= -4 ? (P.accent, 1) : a >= -6 ? (P.blue, 1) : (P.dim, 1)
            L.fill(c, al); L.ctx.fill(CGRect(x: X + i, y: by, width: 1, height: 2)); i += 1
        }
        if m >= t0 && m <= t1 {
            let cx = (X + (m - t0) / (t1 - t0) * (W - 1)).rounded(), below = P.sun(m).alt < 0
            L.fill(P.white); L.ctx.fill(CGRect(x: cx, y: by - 3, width: 1, height: 7))
            P.over.append { ctx, ox, oy, p in sunGlow(ctx, ox + (cx + 0.5) * p, oy + (by + 1) * p, p * 1.4, below: below) }
        }
    }

    // MARK: earth, still

    static func earth(_ A: Area, _ X: Double, _ Y: Double, _ W: Double, _ H: Double, _ P: WPaint) {
        let L = A.layer, s = P.sun(P.minute), face = s.alt > 0 ? s.az : 180
        let r = W * 0.95, hor = Y + H * 0.52, cy = hor + r, cx = X + W / 2
        let back = dest(P.lon, P.lat, face + 180, 62), rot = bearing(back.0, back.1, P.lon, P.lat) * .pi / 180
        let o = Ortho(l0: back.0, p0: back.1, g: rot, r: r, cx: cx, cy: cy)
        var seed = 11
        func rnd() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed) / 2147483647 }
        for _ in 0..<Int(W * H / 90) { let x = X + rnd() * W, y = Y + rnd() * (hor - Y - 4), a = 0.2 + 0.5 * rnd(); L.dot(x, y, P.white, a) }
        let geo = WGeo.shared, home = geo?.country(P.lon, P.lat) ?? -1
        var j = (hor - 2).rounded(.down)
        while j < Y + H {
            var i = X
            while i < X + W {
                if let ll = o.inv(i + 0.5, j + 0.5) {
                    let cz = cos(gdist(ll.0, ll.1, s.subLon, s.subLat)), day = cz > 0, land = geo?.country(ll.0, ll.1) ?? -1
                    if land >= 0 {
                        if land == home { L.fill(P.red, day ? 1 : 0.55) } else { L.fill(P.white, day ? 0.35 + 0.5 * cz : 0.16) }
                    } else { L.fill(WColour(r: 40 / 255, g: 70 / 255, b: 140 / 255), day ? 0.18 + 0.25 * cz : 0.16) }
                    L.ctx.fill(CGRect(x: i, y: j, width: 1, height: 1))
                }
                i += 1
            }
            j += 1
        }
        L.stroke(P.blue, 0.95, 1); L.ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: .pi, endAngle: 2 * .pi, clockwise: false); L.ctx.strokePath()
        P.under.append { ctx, ox, oy, p in
            let X0 = ox + cx * p, Y0 = oy + cy * p, Rr = r * p, cs = CGColorSpaceCreateDeviceRGB()
            func c(_ a: Double, _ l: Double) -> CGColor { CGColor(srgbRed: 0.35 + 0.2 * l, green: 0.53 + 0.15 * l, blue: 1, alpha: a) }
            guard let g = CGGradient(colorsSpace: cs, colors: [c(0, 0), c(0.22, 0.3), c(0.42, 1), c(0.16, 0.5), c(0, 0)] as CFArray, locations: [0, 0.45, 0.5, 0.62, 1]) else { return }
            ctx.saveGState(); ctx.clip(to: CGRect(x: ox + X * p, y: oy + Y * p, width: W * p, height: H * p))
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: X0, y: Y0), startRadius: Rr * 0.9, endCenter: CGPoint(x: X0, y: Y0), endRadius: Rr * 1.1, options: [])
            ctx.restoreGState()
        }
        if let pt = o.f(P.lon, P.lat) {
            L.stroke(P.red, 0.9, 1); L.ctx.strokeEllipse(in: CGRect(x: pt.0 - 7, y: pt.1 - 2.5, width: 14, height: 5))
            L.dot(pt.0, pt.1, WColour(r: 1, g: 214 / 255, b: 150 / 255))
            P.over.append { ctx, ox, oy, p in sunGlow(ctx, ox + pt.0 * p, oy + pt.1 * p, p * 1.2, below: false) }
            L.text("YOU", pt.0 + 9, pt.1 - 8, P.white, 1, 0.9)
        }
        func sky(_ az: Double, _ alt: Double) -> (Double, Double)? {
            let d = (az - face + 540).truncatingRemainder(dividingBy: 360) - 180
            return abs(d) > 90 ? nil : (cx + d / 90 * (W / 2), hor - alt / 90 * (hor - Y - 10))
        }
        var m = 0.0
        while m <= 1440 { let q = P.sun(m); if q.alt > 0, let pt = sky(q.az, q.alt) { L.dot(pt.0, pt.1, P.white, 0.55) }; m += 6 }
        if s.alt > 0, let pt = sky(s.az, s.alt) {
            L.fill(WColour(r: 1, g: 226 / 255, b: 170 / 255)); L.ctx.fillEllipse(in: CGRect(x: pt.0 - 2.6, y: pt.1 - 2.6, width: 5.2, height: 5.2))
            P.over.append { ctx, ox, oy, p in sunGlow(ctx, ox + pt.0 * p, oy + pt.1 * p, p * 3, below: false) }
            L.text(String(format: "AZ %.0f° %@ · ALT +%.0f°", s.az, Solar.dir(s.az), s.alt), min(pt.0 + 8, X + W - 120), pt.1 - 3, P.white, 1, 0.9)
        } else {
            L.text(String(format: "SUN BELOW · %.0f°", s.alt), X + 2, Y + 3, P.blue)
            L.text("RISE " + Solar.hm(P.events.rise), X + 2, Y + 13, P.white, 1, 0.8)
        }
        for a in stride(from: -90.0, through: 90, by: 45) {
            L.textC(Solar.dir((face + a + 360).truncatingRemainder(dividingBy: 360)), max(X + 5, min(X + W - 5, cx + a / 90 * (W / 2))), Y + H - 9, P.grey, 1, 0.6)
        }
    }

    struct Ortho {
        let l0: Double, p0: Double, g: Double, r: Double, cx: Double, cy: Double
        static let R = Double.pi / 180
        func f(_ l: Double, _ q: Double) -> (Double, Double)? {
            let R = Self.R, s0 = sin(p0 * R), c0 = cos(p0 * R), dl = (l - l0) * R, cp = cos(q * R), sp = sin(q * R)
            guard s0 * sp + c0 * cp * cos(dl) >= 0 else { return nil }
            let x = cp * sin(dl), y = c0 * sp - s0 * cp * cos(dl)
            return (cx + r * (x * cos(g) - y * sin(g)), cy - r * (x * sin(g) + y * cos(g)))
        }
        func inv(_ X: Double, _ Y: Double) -> (Double, Double)? {
            let R = Self.R, a = (X - cx) / r, b = -(Y - cy) / r, x = a * cos(g) + b * sin(g), y = -a * sin(g) + b * cos(g), p = hypot(x, y)
            guard p <= 1 else { return nil }
            if p < 1e-9 { return (l0, p0) }
            let s0 = sin(p0 * R), c0 = cos(p0 * R), c = asin(p), sc = sin(c), cc = cos(c)
            return (l0 + atan2(x * sc, p * cc * c0 - y * sc * s0) / R, asin(max(-1, min(1, cc * s0 + y * sc * c0 / p))) / R)
        }
    }
    static func dest(_ l: Double, _ q: Double, _ brg: Double, _ d: Double) -> (Double, Double) {
        let R = Double.pi / 180, p1 = q * R, l1 = l * R, b = brg * R, a = d * R
        let p2 = asin(sin(p1) * cos(a) + cos(p1) * sin(a) * cos(b))
        return ((l1 + atan2(sin(b) * sin(a) * cos(p1), cos(a) - sin(p1) * sin(p2))) / R, p2 / R)
    }
    static func bearing(_ l1: Double, _ q1: Double, _ l2: Double, _ q2: Double) -> Double {
        let R = Double.pi / 180, a = q1 * R, b = q2 * R, d = (l2 - l1) * R
        return atan2(sin(d) * cos(b), cos(a) * sin(b) - sin(a) * cos(b) * cos(d)) / R
    }
    static func gdist(_ l1: Double, _ q1: Double, _ l2: Double, _ q2: Double) -> Double {
        let R = Double.pi / 180, a = q1 * R, b = q2 * R
        return acos(max(-1, min(1, sin(a) * sin(b) + cos(a) * cos(b) * cos((l2 - l1) * R))))
    }
}

/// Countries on a 0.5° grid, made at build time from Natural Earth (public domain). Small enough for a widget.
final class WGeo {
    static let shared = WGeo()
    let w = 720, h = 360
    private let grid: [UInt16]
    private init?() {
        guard let u = Bundle.main.url(forResource: "hinata_w", withExtension: "grid"),
              let packed = try? Data(contentsOf: u), let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
              raw.count == 720 * 360 * 2 else { return nil }
        grid = raw.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
    }
    func country(_ lon: Double, _ lat: Double) -> Int {
        guard lon.isFinite, lat.isFinite else { return -1 }       // a NaN here would stop the whole widget
        var l = lon.truncatingRemainder(dividingBy: 360); if l > 180 { l -= 360 } else if l < -180 { l += 360 }
        let x = Int((l + 180) / 360 * Double(w)), y = Int((90 - lat) / 180 * Double(h))
        guard x >= 0, x < w, y >= 0, y < h else { return -1 }
        return Int(grid[y * w + x]) - 1
    }
}
