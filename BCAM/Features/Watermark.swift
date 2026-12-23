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

    /// Fills `rect` (CG coordinates) with the theme's material; `canvas` is the whole picture (for the gloss reflection).
    private static func material(_ ctx: CGContext, _ rect: CGRect, _ canvas: CGRect, _ theme: WatermarkTheme) {
        ctx.saveGState(); ctx.clip(to: rect)
        if let t = theme.tile, let img = image("skin_" + t, "jpg") {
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

    static func render(_ photo: CGImage, style: WatermarkStyle, info: WatermarkInfo, scale: CGFloat = 1, theme: WatermarkTheme = .current) -> CGImage? {
        guard style != .off else { return photo }
        let W = CGFloat(photo.width), H = CGFloat(photo.height)
        let portrait = H > W
        let frame = style == .blackFrame || style == .steelFrame
        let steel = style == .steel || style == .steelFrame
        let pad: CGFloat = frame ? (min(W, H) * 0.028 * min(1.2, scale)).rounded() : 0
        let barH = (W * (portrait ? (steel ? 0.15 : 0.13) : (steel ? 0.10 : 0.085)) * scale).rounded()
        let cw = Int(W + pad * 2), ch = Int(H + pad + barH)
        let CW = CGFloat(cw), CH = CGFloat(ch)

        let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Everything below is laid out top-left; CG is bottom-left.
        func tl(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x, y: CH - y - h, width: w, height: h) }

        // background
        let canvas = CGRect(x: 0, y: 0, width: CW, height: CH)
        if steel {
            if frame { material(ctx, canvas, canvas, theme) }
            else { material(ctx, tl(0, H, CW, barH), canvas, theme) }
        } else {
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(canvas)
        }

        // photo
        let photoRect = tl(pad, pad, W, H)
        if steel && frame {
            // a rounded window with a glass edge: hard white lip under it, the photo, a black rim, a faint light line round
            let rr = (min(W, H) * 0.03).rounded(), lw = max(2, min(W, H) * 0.0016)
            let win = CGPath(roundedRect: photoRect, cornerWidth: rr, cornerHeight: rr, transform: nil)
            ctx.addPath(CGPath(roundedRect: photoRect.offsetBy(dx: 0, dy: -max(2, lw * 1.6)), cornerWidth: rr, cornerHeight: rr, transform: nil))
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.62)); ctx.fillPath()
            ctx.saveGState(); ctx.addPath(win); ctx.clip(); ctx.draw(photo, in: photoRect); ctx.restoreGState()
            ctx.addPath(CGPath(roundedRect: photoRect.insetBy(dx: lw / 2, dy: lw / 2), cornerWidth: rr - lw / 2, cornerHeight: rr - lw / 2, transform: nil))
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.75)); ctx.setLineWidth(lw); ctx.strokePath()
            ctx.addPath(CGPath(roundedRect: photoRect.insetBy(dx: -lw * 0.8, dy: -lw * 0.8), cornerWidth: rr + lw * 0.8, cornerHeight: rr + lw * 0.8, transform: nil))
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.22)); ctx.setLineWidth(max(1, lw * 0.6)); ctx.strokePath()
        } else {
            ctx.draw(photo, in: photoRect)
        }

        // bar content
        let barY = pad + H
        if steel {
            let mx = frame ? pad : (W * 0.018).rounded()
            let my = (barH * 0.16).rounded()
            let capH = barH - my * 2
            let cap = tl(mx, barY + my, CW - mx * 2, capH)
            let path = CGPath(roundedRect: cap, cornerWidth: capH / 2, cornerHeight: capH / 2, transform: nil)
            // white lip under the display, then the black glass
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: cap.offsetBy(dx: 0, dy: -max(2, capH * 0.03)), cornerWidth: capH / 2, cornerHeight: capH / 2, transform: nil))
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.75)); ctx.fillPath()
            ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0.02, alpha: 1)); ctx.fillPath()
            ctx.restoreGState()
            let inner = CGRect(x: mx + capH * 0.5, y: barY + my, width: CW - mx * 2 - capH, height: capH)
            ctx.saveGState()
            ctx.addPath(path); ctx.clip()
            text(ctx, CH, inner, info, contentFrac: 0.62, dimGrid: true)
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
    private static func text(_ ctx: CGContext, _ CH: CGFloat, _ area: CGRect, _ info: WatermarkInfo, contentFrac: CGFloat, dimGrid: Bool) {
        let line2 = info.look + " • " + info.date
        let leftUnits = max(CGFloat(name.count * 6) * 1.5, CGFloat(sub.count * 6))
        let rightUnits = CGFloat(max(info.line1.count, line2.count) * 6)
        let p = min(area.width / (leftUnits + 14 + rightUnits), area.height * contentFrac / 20.5)
        guard p > 0.3 else { return }

        if dimGrid {
            ctx.setFillColor(CGColor(gray: 1, alpha: 0.055))
            let r = p * 0.18
            var y = area.minY + p / 2
            while y < area.maxY {
                var x = area.minX - area.height * 0.3
                while x < area.maxX + area.height * 0.3 {
                    ctx.fillEllipse(in: CGRect(x: x - r, y: CH - y - r, width: r * 2, height: r * 2))
                    x += p
                }
                y += p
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
