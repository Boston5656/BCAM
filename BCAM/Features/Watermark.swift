import CoreGraphics
import UIKit

enum WatermarkStyle: Int, CaseIterable {
    case off, black, blackFrame, steel, steelFrame

    var label: String { ["OFF", "BLACK", "BLK FRAME", "STEEL", "STL FRAME"][rawValue] }
}

/// What the STEEL watermarks are made of: the camera body's own surfaces.
enum WatermarkTheme: Int, CaseIterable {
    case carbonGloss, carbonMatte, black, white, metalRed, metalBlue, leatherBlack, leatherBrown

    var label: String { ["CARBON GLOSS", "CARBON MATTE", "BLACK", "WHITE", "METAL RED", "METAL BLUE", "LEATHER BLACK", "LEATHER BROWN"][rawValue] }
    /// Body tile in Skins/ (nil = drawn flat)
    var tile: String? { ["carbon", "cmatte", nil, nil, "mred", "mblue", "lblack", "lbrown"][rawValue] }
    /// The camera's setting (WATERMARK THEME); the EDIT page keeps its own choice in the recipe.
    static var current: WatermarkTheme {
        get { WatermarkTheme(rawValue: UserDefaults.standard.integer(forKey: "bcam.wmTheme")) ?? .carbonGloss }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "bcam.wmTheme") }
    }
}

/// What goes on the right side of the watermark.
struct WatermarkInfo {
    var line1: String          // 1/500 • ISO200 • F1.8 • 48MP
    var look: String           // GR POS
    var date: String           // 2026.12.14 13:18
}

/// Draws the OSUMIKA watermark (dot-matrix, like the camera's own displays) around a finished photo.
/// STEEL: a bar of the chosen material under the photo. STEEL FRAME: the material all round, the photo set in a
/// rounded window with a glass edge (black rim, hard white lip under it), as on the camera's displays.
enum Watermark {
    static let name = "OSUMIKA"
    static let sub = "カメラシステム"

    private static let white = CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)
    private static let grey = CGColor(red: 0.55, green: 0.55, blue: 0.55, alpha: 1)
    private static let red = CGColor(red: 1, green: 0.18, blue: 0.18, alpha: 1)

    private static let lock = NSLock()
    private static var tiles: [String: CGImage] = [:]
    private static func image(_ name: String, _ ext: String) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = tiles[name] { return c }
        guard let p = Bundle.main.path(forResource: name, ofType: ext, inDirectory: "Skins") ?? Bundle.main.path(forResource: name, ofType: ext),
              let img = UIImage(contentsOfFile: p)?.cgImage else { return nil }
        tiles[name] = img; return img
    }

    /// Fills `rect` (CG coordinates) with the theme's material; `canvas` is the whole picture; U = 1/100 of the photo's short side.
    private static func material(_ ctx: CGContext, _ rect: CGRect, _ canvas: CGRect, _ theme: WatermarkTheme, _ U: CGFloat) {
        ctx.saveGState(); ctx.clip(to: rect)
        if theme == .carbonGloss || theme == .carbonMatte, let img = image(theme == .carbonGloss ? "wm_cgloss" : "wm_cmatte", "jpg") {
            // carbon as drawn on the draft: its own weave tile, laid at a fine scale; the raised surface comes after (raise)
            let T = max(24, (CGFloat(img.width) * max(0.25, U * 0.06)).rounded())
            ctx.draw(img, in: CGRect(x: 0, y: canvas.maxY - T, width: T, height: T), byTiling: true)
        } else if let t = theme.tile, let img = image("skin_" + t, "jpg") {
            // the same surface as the camera body, at a size that keeps its grain fine on a big photo
            let T = max(64, (max(canvas.width, canvas.height) * 0.16).rounded())
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: T, height: T), byTiling: true)
            if theme == .carbonGloss, let coat = image("coat_gloss", "png") {
                ctx.interpolationQuality = .high
                ctx.draw(coat, in: canvas)                                   // the clear coat mirrors the room
            }
        } else {
            let dark = theme == .black
            let comps: [CGFloat] = dark ? [0.13, 1, 0.07, 1, 0.05, 1] : [0.95, 1, 0.89, 1, 0.84, 1]
            if let g = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: comps, locations: [0, 0.5, 1], count: 3) {
                ctx.drawLinearGradient(g, start: CGPoint(x: canvas.minX, y: canvas.maxY), end: CGPoint(x: canvas.maxX, y: canvas.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
        }
        ctx.restoreGState()
    }

    /// CARBON: the surface rolls down at its outline and into the photo window and the display, with a gentle dome;
    /// GLOSS mirrors a studio in a clear coat (CoatCore.c, shared with the widget and Safelight PC). Rects are top-left based.
    private static func raise(_ ctx: CGContext, _ theme: WatermarkTheme, _ area: CGRect, _ holes: [(CGRect, CGFloat)], _ U: CGFloat) {
        guard theme == .carbonGloss || theme == .carbonMatte, let base = ctx.data else { return }
        let px = base.assumingMemoryBound(to: UInt8.self), stride = Int32(ctx.bytesPerRow), w = Int32(ctx.width), h = Int32(ctx.height)
        let hs: [Float] = holes.flatMap { [Float($0.0.minX), Float($0.0.minY), Float($0.0.width), Float($0.0.height), Float($0.1)] }
        let n = Int32(holes.count), gloss: Int32 = theme == .carbonGloss ? 1 : 0, bands = 8
        let a = area
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            bc_coat(px, stride, w, h, h * Int32(i) / Int32(bands), h * Int32(i + 1) / Int32(bands),
                    Float(a.minX), Float(a.minY), Float(a.width), Float(a.height), 0, hs, n, Float(U), gloss)
        }
    }

    static func render(_ photo: CGImage, style: WatermarkStyle, info: WatermarkInfo, scale: CGFloat = 1, theme: WatermarkTheme = .current) -> CGImage? {
        guard style != .off else { return photo }
        let W = CGFloat(photo.width), H = CGFloat(photo.height)
        let portrait = H > W
        let frame = style == .blackFrame || style == .steelFrame
        let steel = style == .steel || style == .steelFrame
        let U = min(W, H) / 100
        // STEEL FRAME as on the draft: a frame of 5.5 % and a bar of 16 % of the photo's short side
        let pad: CGFloat = frame ? ((steel ? U * 5.5 : min(W, H) * 0.028) * min(1.2, scale)).rounded() : 0
        let barH = (W * (portrait ? (steel ? 0.16 : 0.13) : (steel ? 0.10 : 0.085)) * scale).rounded()
        let cw = Int(W + pad * 2), ch = Int(H + pad + barH)
        let CW = CGFloat(cw), CH = CGFloat(ch)

        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Everything below is laid out top-left; CG is bottom-left.
        func tl(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: CH - y - h, width: w, height: h) }

        // background
        let canvas = CGRect(x: 0, y: 0, width: CW, height: CH)
        // the display under the photo (top-left based), and the photo window
        let pmx = frame ? pad : (U * 3).rounded(), pmy = (barH * 0.17).rounded(), pcapH = barH - pmy * 2
        let pillTL = CGRect(x: pmx, y: pad + H + pmy, width: CW - pmx * 2, height: pcapH)
        let rr = frame ? (U * 3).rounded() : 0
        if steel {
            if frame {
                material(ctx, canvas, canvas, theme, U)
                raise(ctx, theme, CGRect(x: 0, y: 0, width: CW, height: CH), [(CGRect(x: pad, y: pad, width: W, height: H), rr), (pillTL, pcapH / 2)], U)
            } else {
                material(ctx, tl(0, H, CW, barH), canvas, theme, U)
                raise(ctx, theme, CGRect(x: 0, y: H, width: CW, height: barH), [(pillTL, pcapH / 2)], U)
            }
        } else {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(canvas)
        }

        // photo
        let photoRect = tl(pad, pad, W, H)
        if steel && frame {
            // a rounded window with a glass edge, as on the draft: hard white lip under it, a faint light line round, the photo, a black rim
            glassEdge(ctx, photoRect, rr, U)
            let win = CGPath(roundedRect: photoRect, cornerWidth: rr, cornerHeight: rr, transform: nil)
            ctx.saveGState(); ctx.addPath(win); ctx.clip(); ctx.draw(photo, in: photoRect); ctx.restoreGState()
            let lw = max(1, U * 0.15)
            ctx.addPath(CGPath(roundedRect: photoRect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: rr - 0.5, cornerHeight: rr - 0.5, transform: nil))
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.75)); ctx.setLineWidth(lw); ctx.strokePath()
        } else {
            ctx.draw(photo, in: photoRect)
        }

        // bar content
        let barY = pad + H
        if steel {
            let mx = pmx, my = pmy, capH = pcapH
            let cap = tl(mx, barY + my, CW - mx * 2, capH)
            let path = CGPath(roundedRect: cap, cornerWidth: capH / 2, cornerHeight: capH / 2, transform: nil)
            // the display: glass edge, black glass, its dot grid, a shadow along its top, then the writing
            glassEdge(ctx, cap, capH / 2, U)
            ctx.saveGState()
            ctx.addPath(path); ctx.setFillColor(CGColor(red: 5 / 255, green: 5 / 255, blue: 5 / 255, alpha: 1)); ctx.fillPath()
            ctx.restoreGState()
            let inner = CGRect(x: mx + capH * 0.5, y: barY + my, width: CW - mx * 2 - capH, height: capH)
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            text(ctx, CH, inner, info, contentFrac: 0.62, dimGrid: true, grid: cap)
            ctx.restoreGState()
        } else {
            let mx = frame ? pad + W * 0.02 : W * 0.035
            let inner = CGRect(x: mx, y: barY, width: CW - mx * 2, height: barH)
            text(ctx, CH, inner, info, contentFrac: 0.6, dimGrid: false)
        }
        return ctx.makeImage()
    }

    // MARK: dot text

    /// `area` is top-left based.
    /// Glass edge as on the camera's displays (`r` in CG coordinates): a hard white lip under it, a faint light line round.
    private static func glassEdge(_ ctx: CGContext, _ r: CGRect, _ rad: CGFloat, _ U: CGFloat) {
        let lip = max(1.5, U * 0.25)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r.offsetBy(dx: 0, dy: -lip), cornerWidth: rad, cornerHeight: rad, transform: nil))
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.62)); ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: -0.5, dy: -0.5), cornerWidth: rad + 0.5, cornerHeight: rad + 0.5, transform: nil))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.28)); ctx.setLineWidth(max(0.8, U * 0.12)); ctx.strokePath()
        ctx.restoreGState()
    }

    private static func text(_ ctx: CGContext, _ CH: CGFloat, _ area: CGRect, _ info: WatermarkInfo, contentFrac: CGFloat, dimGrid: Bool, grid: CGRect? = nil) {
        let line2 = info.look + " • " + info.date
        let leftUnits = max(CGFloat(name.count * 6) * 1.5, CGFloat(sub.count * 6))
        let rightUnits = CGFloat(max(info.line1.count, line2.count) * 6)
        let p = min(area.width / (leftUnits + 14 + rightUnits), area.height * contentFrac / 20.5)
        guard p > 0.3 else { return }

        if dimGrid {
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.055))
            let r = p * 0.18, x0 = grid.map { $0.minX } ?? (area.minX - area.height * 0.3), x1 = grid.map { $0.maxX } ?? (area.maxX + area.height * 0.3)
            var y = area.minY + p / 2
            while y < area.maxY {
                var x = x0
                while x < x1 {
                    ctx.fillEllipse(in: CGRect(x: x - r, y: CH - y - r, width: r * 2, height: r * 2))
                    x += p
                }
                y += p
            }
            // a shadow along the top of the display (its glass is set in)
            if let g = grid, let sh = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [CGColor(gray: 0, alpha: 0.6), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(sh, start: CGPoint(x: 0, y: g.maxY), end: CGPoint(x: 0, y: g.maxY - g.height * 0.35), options: [])
            }
        }

        // left: name (1.5×) over sub
        let leftH = 7 * 1.5 * p + 3 * p + 7 * p
        let ly = area.minY + (area.height - leftH) / 2
        dots(ctx, CH, name, x: area.minX, y: ly, p: p * 1.5, color: white)
        dots(ctx, CH, sub, x: area.minX, y: ly + 7 * 1.5 * p + 3 * p, p: p, color: grey)

        // right: two lines, right-aligned
        let rightH = 17 * p
        let ry = area.minY + (area.height - rightH) / 2
        let w1 = width(info.line1, p)
        dots(ctx, CH, info.line1, x: area.maxX - w1, y: ry, p: p, color: white)
        let lookPart = info.look, rest = " • " + info.date
        let w2 = width(lookPart + rest, p)
        let x2 = area.maxX - w2
        dots(ctx, CH, lookPart, x: x2, y: ry + 10 * p, p: p, color: red)
        dots(ctx, CH, rest, x: x2 + CGFloat(lookPart.count * 6) * p, y: ry + 10 * p, p: p, color: grey)
    }

    static func width(_ s: String, _ p: CGFloat) -> CGFloat { CGFloat(max(0, s.count * 6 - 1)) * p }

    private static func dots(_ ctx: CGContext, _ CH: CGFloat, _ s: String, x: CGFloat, y: CGFloat, p: CGFloat, color: CGColor) {
        ctx.setFillColor(color)
        let r = p * 0.4
        for (k, ch) in s.enumerated() {
            let g = Font7.glyph(ch)
            for row in 0..<7 {
                for col in 0..<5 where g[row * 5 + col] {
                    let cx = x + (CGFloat(k * 6 + col) + 0.5) * p
                    let cy = y + (CGFloat(row) + 0.5) * p
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: CH - cy - r, width: r * 2, height: r * 2))
                }
            }
        }
    }
}
