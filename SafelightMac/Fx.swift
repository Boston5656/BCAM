import CoreGraphics
import Foundation
import ImageIO

/// VHS and COMPACT, as on the phone: the picture is worked on small (that is where the softness comes from), then enlarged. Port of Fx.cs.
enum Tape {
    static func Run(_ p: Pix, _ vhs: Bool) {
        var s = Engine.Shrink(p, vhs ? 720 : 1000)
        if s === p { s = p.clone() }
        if vhs {
            let luma = BlurX(s, 1), chroma = BlurX(s, 8)
            let o = Pix(s.W, s.H)
            for y in 0..<s.H {
                for x in 0..<s.W {
                    let i = (y * s.W + x) * 4, cx = min(max(x - 3, 0), s.W - 1), cy = min(max(y + 1, 0), s.H - 1), j = (cy * s.W + cx) * 4   // colour lags behind the picture
                    let yl = Y(luma.D, i), yc = Y(chroma.D, j)
                    for c in 0..<3 { o.D[i + c] = Engine.B8((yl + Float(chroma.D[j + c]) - yc) / 255) }
                    o.D[i + 3] = 255
                }
            }
            Engine.Crisp(o, 2, 0.6)
            Controls(o, 1.15, 0.9)
            Tint(o, 1.05, 0.99, 0.94, 0.035, 0.03, 0.05)
            Grain(o, 3, 0.3)
            Enlarge(o, p)
            // faint scan lines
            let pitch = Float(p.H) / 240
            for y in 0..<p.H {
                let t = Float(y).truncatingRemainder(dividingBy: pitch) / pitch, k: Float = t < 0.5 ? 1 : 0.82
                if k >= 1 { continue }
                for x in 0..<p.W { let i = (y * p.W + x) * 4; for c in 0..<3 { p.D[i + c] = UInt8(Float(p.D[i + c]) * k) } }
            }
            // head-switching tear along the bottom, now and then a loose line somewhere else
            let u = Float(p.W) / 720
            Tear(p, p.H - Int(Float(p.H) * 0.012), Int(Float(p.H) * 0.012), Int(Float(Int.random(in: 14..<34)) * u))
            Tear(p, p.H - Int(Float(p.H) * 0.022), Int(Float(p.H) * 0.01), Int(Float(Int.random(in: 3..<9)) * u))
            if Int.random(in: 0..<18) == 0 { Tear(p, Int(Double.random(in: 0..<1) * 0.8 * Double(p.H) + 0.1 * Double(p.H)), max(1, Int(Float(p.H) * 0.006)), Int(Float(Int.random(in: -8..<8)) * u)) }
        } else {
            let b = Engine.Blur(s, 1)
            var glow = b.clone()
            for i in stride(from: 0, to: glow.D.count, by: 4) { for c in 0..<3 { glow.D[i + c] = Engine.B8((Float(glow.D[i + c]) / 255 - 0.5) * 1.7 + 0.5 - 0.25) } }
            glow = Engine.Blur(glow, 9)
            let gain: [Float] = [0.36, 0.33, 0.34]                   // b g r
            Engine.Crisp(b, 2, 0.55)
            for i in stride(from: 0, to: b.D.count, by: 4) { for c in 0..<3 { let a = Float(b.D[i + c]) / 255, g = Float(glow.D[i + c]) / 255 * gain[c]; b.D[i + c] = Engine.B8(1 - (1 - a) * (1 - g)) } }
            Controls(b, 1.1, 1)
            Tint(b, 1.02, 1, 0.95, 0.012, 0.022, 0.024)
            Grain(b, 1, 0.16)
            Enlarge(b, p)
        }
    }

    static func Y(_ d: [UInt8], _ i: Int) -> Float { Float(d[i + 2]) * 0.2126 + Float(d[i + 1]) * 0.7152 + Float(d[i]) * 0.0722 }

    static func BlurX(_ s: Pix, _ r: Int) -> Pix {
        let o = Pix(s.W, s.H)
        for y in 0..<s.H {
            for c in 0..<3 {
                var sum = 0
                let n = 2 * r + 1, row = y * s.W * 4
                for k in -r...r { sum += Int(s.D[row + min(max(k, 0), s.W - 1) * 4 + c]) }
                for x in 0..<s.W {
                    o.D[row + x * 4 + c] = UInt8(sum / n)
                    sum += Int(s.D[row + min(x + r + 1, s.W - 1) * 4 + c]) - Int(s.D[row + max(x - r, 0) * 4 + c])
                }
            }
            for x in 0..<s.W { o.D[(y * s.W + x) * 4 + 3] = 255 }
        }
        return o
    }

    static func Controls(_ p: Pix, _ sat: Float, _ con: Float) {
        for i in stride(from: 0, to: p.D.count, by: 4) {
            let y = Y(p.D, i) / 255
            for c in 0..<3 { var v = Float(p.D[i + c]) / 255; v = y + (v - y) * sat; v = (v - 0.5) * con + 0.5; p.D[i + c] = Engine.B8(v) }
        }
    }

    static func Tint(_ p: Pix, _ gr: Float, _ gg: Float, _ gb: Float, _ lr: Float, _ lg: Float, _ lb: Float) {
        for i in stride(from: 0, to: p.D.count, by: 4) {
            p.D[i + 2] = Engine.B8(Float(p.D[i + 2]) / 255 * gr + lr)
            p.D[i + 1] = Engine.B8(Float(p.D[i + 1]) / 255 * gg + lg)
            p.D[i] = Engine.B8(Float(p.D[i]) / 255 * gb + lb)
        }
    }

    static func Grain(_ p: Pix, _ stretch: Int, _ amount: Float) {
        let seed = UInt32.random(in: 0...UInt32.max)
        for y in 0..<p.H {
            for x in 0..<p.W {
                var h = UInt32(truncatingIfNeeded: (x / stretch) &* 73856093) ^ UInt32(truncatingIfNeeded: y &* 19349663) ^ seed
                h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15
                let n = (Float(h & 0xffff) / 65535 - 0.5) * amount
                let i = (y * p.W + x) * 4
                for c in 0..<3 { let v = Float(p.D[i + c]) / 255; p.D[i + c] = Engine.B8(v + n * 2 * v * (1 - v) * 1.6) }
            }
        }
    }

    /// Small → the size of `to`, written into it.
    static func Enlarge(_ s: Pix, _ to: Pix) {
        guard let img = s.cgImage else { return }
        let big = Pix.from(img, to.W, to.H)
        to.D = big.D
    }

    static func Tear(_ p: Pix, _ y0: Int, _ h: Int, _ dx: Int) {
        if dx == 0 { return }
        var y = max(0, y0)
        while y < min(p.H, y0 + h) {
            let row = Array(p.D[(y * p.W * 4)..<((y + 1) * p.W * 4)])
            for x in 0..<p.W { let sx = min(max(x - dx, 0), p.W - 1); for c in 0..<4 { p.D[(y * p.W + x) * 4 + c] = row[sx * 4 + c] } }
            y += 1
        }
    }
}

/// What goes on the watermark.
final class MarkInfo { var Line1 = "", Look = "", Date = "" }

/// The phone's watermark: a bar under the photo with dot-matrix writing (BLACK / STEEL, with or without a frame).
enum Mark {
    static let Name = "OSUMIKA"
    static let Sub = "カメラシステム"
    /// STEEL materials, the same as the phone: the camera body's own surfaces.
    static let Themes = ["CARBON GLOSS", "CARBON MATTE", "BLACK", "WHITE", "METAL RED", "METAL BLUE", "LEATHER BLACK", "LEATHER BROWN"]
    static let Tiles: [String?] = ["carbon", "cmatte", nil, nil, "mred", "mblue", "lblack", "lbrown"]

    static func Load(_ file: String) -> CGImage? { Res.image("Skins/" + file) }

    /// CARBON as on the draft (and the phone): the surface rolls down at its outline and into the photo window and the display,
    /// with a gentle dome; GLOSS mirrors a studio in a clear coat. The phone's own C (CoatCore.c).
    static func Raise(_ o: GBitmap, _ theme: Int, _ area: CGRect, _ holes: [(CGRect, CGFloat)], _ U: CGFloat) {
        if theme != 0 && theme != 1 { return }
        guard let base = o.ctx.data else { return }
        let hs: [Float] = holes.flatMap { [Float($0.0.minX), Float($0.0.minY), Float($0.0.width), Float($0.0.height), Float($0.1)] }
        let px = base.assumingMemoryBound(to: UInt8.self), st = Int32(o.ctx.bytesPerRow), w = Int32(o.width), h = Int32(o.height), n = Int32(holes.count)
        let bands = 8
        DispatchQueue.concurrentPerform(iterations: bands) { i in
            bc_coat(px, st, w, h, h * Int32(i) / Int32(bands), h * Int32(i + 1) / Int32(bands), Float(area.minX), Float(area.minY), Float(area.width), Float(area.height), 0, hs, n, Float(U), theme == 0 ? 1 : 0)
        }
        o.touched()
    }

    static func Material(_ g: Graphics, _ area: CGRect, _ cw: Int, _ ch: Int, _ theme: Int, _ U: CGFloat) {
        g.save(); g.clip(area)
        let t = Tiles[min(max(theme, 0), Tiles.count - 1)]
        if theme == 0 || theme == 1, let wm = Load(theme == 0 ? "wm_cgloss.jpg" : "wm_cmatte.jpg") {
            // carbon as drawn on the draft: its own weave tile, laid at a fine scale; the raised surface comes after (Raise)
            let T = max(24, (CGFloat(wm.width) * max(0.25, U * 0.06)).rounded())
            g.tile(wm, area, size: T)
        } else if let t, let tile = Load("skin_" + t + ".jpg") {
            // the same surface as the camera body, at a size that keeps its grain fine on a big photo
            let T = max(64, (CGFloat(max(cw, ch)) * 0.16).rounded())
            g.tile(tile, area, size: T)
        } else {
            let dark = theme == 2
            let cols = dark ? [GColor(33, 33, 33), GColor(18, 18, 18), GColor(13, 13, 13)] : [GColor(242, 242, 242), GColor(227, 227, 227), GColor(214, 214, 214)]
            g.gradient(area, .zero, CGPoint(x: cw, y: ch), cols, [0, 0.5, 1])
        }
        g.restore()
    }

    static func Render(_ photo: Pix, _ style: Int, _ info: MarkInfo, _ scale: Float, _ theme: Int = 0) -> Pix {
        let W = CGFloat(photo.W), H = CGFloat(photo.H), sc = CGFloat(scale)
        let portrait = H > W, frame = style == 2 || style == 4, steel = style == 3 || style == 4
        let U = min(W, H) / 100
        // STEEL FRAME as on the draft: a frame of 5.5 % and a bar of 16 % of the photo's short side
        let pad = frame ? ((steel ? U * 5.5 : min(W, H) * 0.028) * min(1.2, sc)).rounded() : 0
        let barH = (W * (portrait ? (steel ? 0.16 : 0.13) : (steel ? 0.10 : 0.085)) * sc).rounded()
        let cw = Int(W + pad * 2), ch = Int(H + pad + barH)
        guard let pic = photo.cgImage, let o = GBitmap(cw, ch) else { return photo }
        let g = o.graphics
        if steel {
            if frame { Material(g, CGRect(0, 0, CGFloat(cw), CGFloat(ch)), cw, ch, theme, U) }
            else { Material(g, CGRect(0, H, CGFloat(cw), barH), cw, ch, theme, U) }
        } else { g.clear(.black) }
        let pmx = frame ? pad : (U * 3).rounded(), pmy = (barH * 0.17).rounded(), pcapH = barH - pmy * 2
        let cap = CGRect(pmx, pad + H + pmy, CGFloat(cw) - pmx * 2, pcapH)
        let rr = frame ? (U * 3).rounded() : 0
        let win = CGRect(pad, pad, W, H)
        if steel {
            if frame { Raise(o, theme, CGRect(0, 0, CGFloat(cw), CGFloat(ch)), [(win, rr), (cap, pcapH / 2)], U) }
            else { Raise(o, theme, CGRect(0, H, CGFloat(cw), barH), [(cap, pcapH / 2)], U) }
        }
        if steel && frame {
            // a rounded window with a glass edge, as on the draft: hard white lip under it, a faint light line round, the photo, a black rim
            GlassEdge(g, win, rr, U)
            g.save(); g.clip(RoundPath(win, rr)); g.drawImage(pic, win); g.restore()
            g.drawPath(GColor(a: 191, 0, 0, 0), max(1, U * 0.15), RoundPath(win.inflated(-0.5, -0.5), rr - 0.5))
        } else { g.drawImage(pic, CGRect(pad, pad, W, H)) }
        let barY = pad + H
        if steel {
            let mx = pmx, my = pmy, capH = pcapH
            GlassEdge(g, cap, capH / 2, U)
            let glass = RoundPath(cap, capH / 2)
            g.fillPath(GColor(5, 5, 5), glass)
            g.save(); g.clip(glass)
            Text(g, CGRect(mx + capH * 0.5, barY + my, CGFloat(cw) - mx * 2 - capH, capH), info, 0.62, true, cap)
            g.restore()
        } else {
            let mx = frame ? pad + W * 0.02 : W * 0.035
            Text(g, CGRect(mx, barY, CGFloat(cw) - mx * 2, barH), info, 0.6, false)
        }
        o.touched()
        guard let out = o.image else { return photo }
        return Pix.from(out)
    }

    /// Glass edge as on the camera's displays: a hard white lip under it, a faint light line round.
    static func GlassEdge(_ g: Graphics, _ r: CGRect, _ rad: CGFloat, _ U: CGFloat) {
        let lip = max(1.5, U * 0.25)
        g.fillPath(GColor(a: 158, 255, 255, 255), RoundPath(CGRect(r.minX, r.minY + lip, r.width, r.height), rad))
        g.drawPath(GColor(a: 71, 255, 255, 255), max(0.8, U * 0.12), RoundPath(r.inflated(0.5, 0.5), rad + 0.5))
    }

    static func Text(_ g: Graphics, _ a: CGRect, _ info: MarkInfo, _ frac: CGFloat, _ grid: Bool, _ cap: CGRect? = nil) {
        let line2 = info.Look + " • " + info.Date
        let left = max(CGFloat(Name.count) * 6 * 1.5, CGFloat(Sub.count) * 6), right = CGFloat(max(info.Line1.count, line2.count)) * 6
        let p = min(a.width / (left + 14 + right), a.height * frac / 20.5)
        if p <= 0.3 { return }
        if grid {
            let r = p * 0.18, x0 = cap?.minX ?? a.minX - a.height * 0.3, x1 = cap?.maxX ?? a.maxX + a.height * 0.3
            let path = CGMutablePath()
            var y = a.minY + p / 2
            while y < a.maxY { var x = x0; while x < x1 { path.addEllipse(in: CGRect(x - r, y - r, r * 2, r * 2)); x += p }; y += p }
            g.fillPath(GColor(a: 14, 255, 255, 255), path)
            // a shadow along the top of the display (its glass is set in)
            if let c = cap, c.height > 1 {
                g.gradient(CGRect(c.minX, c.minY, c.width, c.height * 0.35), CGPoint(0, c.minY - 0.5), CGPoint(0, c.minY + c.height * 0.35), [GColor(a: 153, 0, 0, 0), GColor(a: 0, 0, 0, 0)])
            }
        }
        let white = GColor(242, 242, 242), grey = GColor(140, 140, 140), red = GColor(255, 46, 46)
        let lh = 7 * 1.5 * p + 3 * p + 7 * p, ly = a.minY + (a.height - lh) / 2
        Dots(g, Name, a.minX, ly, p * 1.5, white)
        Dots(g, Sub, a.minX, ly + 7 * 1.5 * p + 3 * p, p, grey)
        let ry = a.minY + (a.height - 17 * p) / 2
        Dots(g, info.Line1, a.maxX - W(info.Line1, p), ry, p, white)
        let rest = " • " + info.Date
        let x2 = a.maxX - W(info.Look + rest, p)
        Dots(g, info.Look, x2, ry + 10 * p, p, red)
        Dots(g, rest, x2 + CGFloat(SafelightDots.measure(info.Look) + 1) * p, ry + 10 * p, p, grey)
    }
    static func W(_ s: String, _ p: CGFloat) -> CGFloat { CGFloat(SafelightDots.measure(s)) * p }
    static func Dots(_ g: Graphics, _ s: String, _ x: CGFloat, _ y: CGFloat, _ p: CGFloat, _ c: GColor) {
        let r = p * 0.4, path = CGMutablePath()
        for (px, py) in SafelightDots.points(s).pts { path.addEllipse(in: CGRect(x + (CGFloat(px) + 0.5) * p - r, y + (CGFloat(py) + 0.5) * p - r, r * 2, r * 2)) }
        g.fillPath(c, path)
    }

    /// What the camera wrote into the file: shutter • ISO • aperture.
    static func Read(_ path: String, _ look: String) -> MarkInfo {
        let i = MarkInfo(); i.Look = look; i.Date = FileDate(path)
        let p = Files.properties(path)
        if let ex = p[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            var parts: [String] = []
            if let s = ex[kCGImagePropertyExifExposureTime] as? Double, s > 0 { parts.append(s >= 1 ? String(format: "%.1fS", s).replacingOccurrences(of: ".0S", with: "S") : "1/\(Int((1 / s).rounded()))") }
            if let iso = ex[kCGImagePropertyExifISOSpeedRatings] as? [Int], let f = iso.first { parts.append("ISO\(f)") }
            if let f = ex[kCGImagePropertyExifFNumber] as? Double, f > 0 { parts.append(String(format: "F%.1f", f)) }
            if let d = ex[kCGImagePropertyExifDateTimeOriginal] as? String, d.count >= 16 {
                let c = Array(d)
                i.Date = String(c[0..<4]) + "." + String(c[5..<7]) + "." + String(c[8..<10]) + " " + String(c[11..<16])
            }
            i.Line1 = parts.joined(separator: " • ")
        }
        return i
    }
    static func FileDate(_ path: String) -> String {
        guard let d = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return "" }
        let f = DateFormatter(); f.dateFormat = "yyyy.MM.dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }
}

/// The app's own files (LUTs, Skins, Sounds), copied into the app as folders.
enum Res {
    static func url(_ rel: String) -> URL? {
        let u = Bundle.main.resourceURL?.appendingPathComponent(rel)
        if let u, FileManager.default.fileExists(atPath: u.path) { return u }
        return nil
    }
    private static var images: [String: CGImage] = [:]
    static func image(_ rel: String) -> CGImage? {
        if let i = images[rel] { return i }
        guard let u = url(rel), let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        images[rel] = i
        return i
    }
}

typealias SafelightDots = Dots
