import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// The moulded plastic shell. Its shape is a height field (rolled outer edge, pockets and side ledges on MECHA, panel lines
/// where colours meet, a soft step into the screen); every pixel is lit from its slope like glossy plastic.
enum Shell {
    static let R = 21.0                                     // follows the corner iOS gives widgets
    private static var cache: [String: CGImage] = [:]

    /// The carbon weave (the same tiles as the app body), as RGBA bytes.
    static func tile(_ name: String) -> (bytes: [UInt8], n: Int)? {
        guard let p = Bundle.main.path(forResource: name, ofType: "jpg"),
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let n = min(img.width, img.height)
        var buf = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(img, in: CGRect(x: 0, y: 0, width: n, height: n)); return true
        }
        return ok ? (buf, n) : nil
    }

    static func image(W: Double, H: Double, scale s: Double, cfg: OSMKConfig) -> CGImage? {
        let key = "\(W)x\(H)@\(s)|\(cfg.shell.rawValue)|\(cfg.pattern.rawValue)|\(cfg.shape.rawValue)|\(cfg.flip.rawValue)"
        if let c = cache[key] { return c }
        let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("shell-v4-" + key.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "@", with: "_") + ".png")
        if let f = file, let src = CGImageSourceCreateWithURL(f as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            cache[key] = img
        if let f = file, let dest = CGImageDestinationCreateWithURL(f as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        }; return img
        }
        let PW = Int((W * s).rounded()), PH = Int((H * s).rounded())
        var D = [UInt8](repeating: 0, count: PW * PH * 4)
        let COL = colours(cfg).map { WColour(hex: $0) }
        let mirror = cfg.flip == .mirror || cfg.flip == .both
        let F = WidgetRender.FS, T = WidgetRender.FT, B = WidgetRender.FB, sr = WidgetRender.SR, E = 2.4
        let wx0 = F, wy0 = T, wx1 = W - F, wy1 = H - B
        let pk = [(W * 0.16, W * 0.29), (W * 0.71, W * 0.84)], dp = 4.4, lw = F * 0.42, ly0 = H * 0.17, ly1 = H * 0.83
        let seam = T + sr * 0.8, twoTone = cfg.shell.colours[0] != cfg.shell.colours[1], pat = cfg.pattern
        // CARBON: one smooth moulded piece (no pockets, no colour seams), the weave under a clear coat or satin
        let carbon = cfg.shell.carbon, mecha = cfg.shape == .mecha && !carbon, matte = cfg.shell == .carbonMatte
        let weave = carbon ? tile(matte ? "skin_cmatte" : "skin_carbon") : nil

        func sdRR(_ px: Double, _ py: Double, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ r: Double) -> Double {
            let cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, hw = (x1 - x0) / 2 - r, hh = (y1 - y0) / 2 - r
            let qx = abs(px - cx) - hw, qy = abs(py - cy) - hh
            return hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r
        }
        func ss(_ a: Double, _ b: Double, _ v: Double) -> Double { let t = max(0, min(1, (v - a) / (b - a))); return t * t * (3 - 2 * t) }
        func region(_ px0: Double, _ py: Double) -> Int {
            let px = mirror ? W - px0 : px0                                   // mirrored: the pattern runs the other way
            let yy = min(py, H - py), m = min(W, H)
            switch pat {
            case .block: return py < seam ? 1 : (py > H - seam ? 2 : 0)
            case .half: let d = py - H / 2; return abs(d) < 1.6 ? 2 : (d < 0 ? 1 : 0)
            case .split: let d = px - W / 2; return abs(d) < 1.6 ? 2 : (d < 0 ? 0 : 1)
            case .diagonal: let d = (px / W + py / H - 1) * m / 1.414; return abs(d) < 2.2 ? 2 : (d < 0 ? 0 : 1)
            case .stripe: let d = abs(px - W / 2); return d < W * 0.08 ? 1 : (d < W * 0.08 + 1.6 ? 2 : 0)
            case .chevron: let y0 = H * 0.5 - abs(px - W / 2) * (H / W) * 0.8, d = py - y0; return d > 0 && d < 7 ? 1 : (d >= 7 && d < 10 ? 2 : 0)
            case .corners:
                let k = min(W, H) * 0.2 * 1.4
                if px + py < k || (W - px) + (H - py) < k { return 1 }
                return (W - px) + py < k || px + (H - py) < k ? 2 : 0
            case .frame:
                let dout = -sdRR(px, py, 0, 0, W, H, R), dw = sdRR(px, py, wx0, wy0, wx1, wy1, sr)
                return dout < 3.2 ? 1 : (dw < 2.4 ? 2 : 0)
            case .bars: return yy < seam ? 1 : 0
            }
        }
        let GW = PW + 4, GH = PH + 4
        var RG = [UInt8](repeating: 0, count: GW * GH)
        if twoTone { for j in 0..<GH { for i in 0..<GW { RG[j * GW + i] = UInt8(region((Double(i - 2) + 0.5) / s, (Double(j - 2) + 0.5) / s)) } } }
        let off = max(1, Int((0.7 * s).rounded()))
        func edgeAt(_ i: Int, _ j: Int) -> Bool {                     // pixel (i, j) sits on a seam between two colours
            let gi = min(GW - 1 - off, max(off, i + 2)), gj = min(GH - 1 - off, max(off, j + 2)), r0 = RG[gj * GW + gi]
            return RG[gj * GW + gi + off] != r0 || RG[gj * GW + gi - off] != r0 || RG[(gj + off) * GW + gi] != r0 || RG[(gj - off) * GW + gi] != r0
        }
        func hgt(_ px: Double, _ py: Double) -> Double? {
            let dout = -sdRR(px, py, 0, 0, W, H, R)
            if dout < -0.6 { return nil }
            var h = dout < E ? (max(0, 1 - pow(1 - max(0, dout) / E, 2))).squareRoot() : 1
            if mecha {
                let yy = min(py, H - py), xx = min(px, W - px)          // only the nearer edge can hold a pocket or ledge
                if yy < dp + 1 { for (xa, xb) in pk { h -= 0.85 * ss(-0.35, 0.45, min(dp - yy, px - (xa + yy), (xb - yy) - px)) } }
                if xx < lw + 1 { h -= 0.7 * ss(-0.35, 0.45, min(lw - xx, py - (ly0 - (lw - xx)), (ly1 + (lw - xx)) - py)) }
            }
            if twoTone, edgeAt(Int(px * s), Int(py * s)) { h -= 0.28 }
            let dw = sdRR(px, py, wx0, wy0, wx1, wy1, sr)
            if dw < 0 { return nil }
            if dw < 1.6 { let t = dw / 1.6; h = min(h, 1 - (1 - t) * (1 - t) * 0.5) }
            return h
        }
        var seed = Int(W * 131 + H * 7)
        func rnd() -> Double { seed = (seed * 16807) % 2147483647; return Double(seed) / 2147483647 }
        let Lv = (-0.42, -0.62, 0.66), Ln = (Lv.0 * Lv.0 + Lv.1 * Lv.1 + Lv.2 * Lv.2).squareRoot()
        let lx = Lv.0 / Ln, ly = Lv.1 / Ln, lz = Lv.2 / Ln, K = 1.35, e = 0.5 / s
        _ = e
        let HW = PW + 2, HH = PH + 2
        var HG = [Double](repeating: .nan, count: HW * HH)
        for j in 0..<HH { for i in 0..<HW { HG[j * HW + i] = hgt((Double(i - 1) + 0.5) / s, (Double(j - 1) + 0.5) / s) ?? .nan } }
        let e2 = 1 / s
        for j in 0..<PH {
            for i in 0..<PW {
                let px = (Double(i) + 0.5) / s, py = (Double(j) + 0.5) / s
                let h = HG[(j + 1) * HW + i + 1]
                if h.isNaN { continue }
                func at(_ di: Int, _ dj: Int) -> Double { let v = HG[(j + 1 + dj) * HW + i + 1 + di]; return v.isNaN ? h : v }
                let hx = at(1, 0), hx0 = at(-1, 0), hy = at(0, 1), hy0 = at(0, -1)
                let e = e2 / 2
                var nx = -(hx - hx0) / (2 * e) * K, ny = -(hy - hy0) / (2 * e) * K, nz = 1.0
                let nl = (nx * nx + ny * ny + nz * nz).squareRoot(); nx /= nl; ny /= nl; nz /= nl
                let dif = max(0, nx * lx + ny * ly + nz * lz)
                let rx = 2 * nz * nx, ry = 2 * nz * ny, rz = 2 * nz * nz - 1
                let up = -ry, env = 0.52 + 0.36 * tanh(up * 2.2) - 0.16 * exp(-up * up * 18)
                let sp = max(0, rx * lx + ry * ly + rz * lz), low = max(0, min(1, (1 - h) * 1.6))
                let yy = min(py, H - py), xx = min(px, W - px)
                let inPocket = mecha && pk.contains { min(dp - yy, px - ($0.0 + yy), ($0.1 - yy) - px) > -0.15 }
                let inLedge = mecha && min(lw - xx, py - (ly0 - (lw - xx)), (ly1 + (lw - xx)) - py) > -0.15
                var col = pat == .bars && (inPocket || inLedge) ? COL[2] : COL[twoTone ? Int(RG[(j + 2) * GW + i + 2]) : 0]
                if let w = weave { let q = ((j % w.n) * w.n + (i % w.n)) * 4; col = WColour(r: Double(w.bytes[q]) / 255, g: Double(w.bytes[q + 1]) / 255, b: Double(w.bytes[q + 2]) / 255) }
                let shade = (0.42 + 0.62 * dif) * (1 - 0.3 * low)
                let gloss = (0.32 * pow(sp, 14) + 0.08 * pow(sp, 3)) * (matte ? 0.12 : 1), refl = (0.05 * env) * (matte ? 0.35 : 1) + (rnd() - 0.5) * (carbon ? 0.004 : 0.012)
                var r = col.r * shade + gloss + refl, g = col.g * shade + gloss + refl, b = col.b * shade + gloss + refl
                if col.lum < 0.2 { r += 0.03 * dif; g += 0.03 * dif; b += 0.03 * dif }
                let dout = -sdRR(px, py, 0, 0, W, H, R), dw = sdRR(px, py, wx0, wy0, wx1, wy1, sr)
                let a = max(0, min(1, dout * s + 0.5)) * max(0, min(1, dw * s + 0.5))
                let k = (j * PW + i) * 4
                D[k] = UInt8(max(0, min(255, r * 255 * a))); D[k + 1] = UInt8(max(0, min(255, g * 255 * a)))
                D[k + 2] = UInt8(max(0, min(255, b * 255 * a))); D[k + 3] = UInt8(max(0, min(255, a * 255)))
            }
        }
        guard let ctx = CGContext(data: nil, width: PW, height: PH, bitsPerComponent: 8, bytesPerRow: PW * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let dst = ctx.data else { return nil }
        D.withUnsafeBytes { src in dst.copyMemory(from: src.baseAddress!, byteCount: PW * PH * 4) }
        // the screen edge, exactly as the app's displays draw it: black glass with a 1 pt black border, and a hard white lip
        // (white at 60 %, shifted 1.5 pt down) showing under the glass — the bright bottom edge that makes it read as glass
        ctx.translateBy(x: 0, y: CGFloat(PH)); ctx.scaleBy(x: CGFloat(s), y: CGFloat(-s))
        let glass = CGRect(x: wx0, y: wy0, width: wx1 - wx0, height: wy1 - wy0)
        let lip = CGMutablePath()
        lip.addPath(CGPath(roundedRect: glass.offsetBy(dx: 0, dy: 1.5), cornerWidth: sr, cornerHeight: sr, transform: nil))
        lip.addPath(CGPath(roundedRect: glass, cornerWidth: sr, cornerHeight: sr, transform: nil))
        ctx.setFillColor(gray: 1, alpha: 0.6); ctx.addPath(lip); ctx.fillPath(using: .evenOdd)
        // a faint light line all the way round the glass (as on the app's panels), then the black border inside it
        ctx.setLineWidth(0.6); ctx.setStrokeColor(gray: 1, alpha: 0.28)
        ctx.addPath(CGPath(roundedRect: glass.insetBy(dx: -0.3, dy: -0.3), cornerWidth: sr + 0.3, cornerHeight: sr + 0.3, transform: nil)); ctx.strokePath()
        ctx.setLineWidth(1); ctx.setStrokeColor(gray: 0, alpha: 0.7)
        ctx.addPath(CGPath(roundedRect: glass.insetBy(dx: 0.5, dy: 0.5), cornerWidth: sr - 0.5, cornerHeight: sr - 0.5, transform: nil)); ctx.strokePath()
        // the outer rim, as on the app's panels: a thin line of light just inside the edge, brighter at the top
        let lightShell = COL[0].lum > 0.6
        let rimRect = CGRect(x: 0.75, y: 0.75, width: W - 1.5, height: H - 1.5)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rimRect, cornerWidth: R - 0.75, cornerHeight: R - 0.75, transform: nil))
        ctx.setLineWidth(0.9); ctx.replacePathWithStrokedPath(); ctx.clip()
        let top = lightShell ? CGColor(gray: 0.35, alpha: 0.55) : CGColor(gray: 1, alpha: 0.78)
        let bot = lightShell ? CGColor(gray: 0.25, alpha: 0.45) : CGColor(gray: 1, alpha: 0.22)
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bot] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        }
        ctx.restoreGState()
        ctx.setLineWidth(0.6); ctx.setStrokeColor(gray: 0, alpha: lightShell ? 0.18 : 0.4)
        ctx.addPath(CGPath(roundedRect: rimRect.insetBy(dx: 0.8, dy: 0.8), cornerWidth: R - 1.6, cornerHeight: R - 1.6, transform: nil)); ctx.strokePath()
        guard let img = ctx.makeImage() else { return nil }
        if cache.count > 6 { cache.removeAll() }
        cache[key] = img
        if let f = file, let dest = CGImageDestinationCreateWithURL(f as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        }
        return img
    }

    /// The shell's three colours, with A and B swapped when asked.
    static func colours(_ cfg: OSMKConfig) -> [UInt32] {
        let c = cfg.shell.colours
        return cfg.flip == .swap || cfg.flip == .both ? [c[1], c[0], c[2]] : c
    }

    /// OSUMIKA on the bottom bar, in our OSMK Dot type, cut into the plastic.
    static func engrave(_ ctx: CGContext, W: Double, H: Double, cfg: OSMKConfig) {
        let bar = WColour(hex: colours(cfg)[cfg.pattern == .block ? 2 : 1]), dark = bar.lum < 0.45
        let y = H - (WidgetRender.FB - 3.4) / 2 - 0.6
        let font = CTFontCreateWithName("OSMKDotRoundFlat-Bold" as CFString, 8.4, nil)
        func line(_ gray: CGFloat, _ a: CGFloat) -> CTLine {
            let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: a)]
            return CTLineCreateWithAttributedString(NSAttributedString(string: "OSUMIKA", attributes: attrs))
        }
        let l0 = line(0, 1), w = CTLineGetTypographicBounds(l0, nil, nil, nil)
        func put(_ l: CTLine, _ dy: Double) {
            ctx.saveGState(); ctx.textMatrix = .identity
            ctx.translateBy(x: W / 2 - w / 2, y: y + 3 + dy); ctx.scaleBy(x: 1, y: -1)      // text upright in our y-down space
            CTLineDraw(l, ctx); ctx.restoreGState()
        }
        if dark { put(line(0, 0.6), -0.45); put(line(1, 0.82), 0) } else { put(line(1, 0.7), 0.45); put(line(0.05, 0.95), 0) }
    }
}
