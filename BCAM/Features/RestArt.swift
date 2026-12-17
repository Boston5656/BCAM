import SwiftUI
import UIKit

/// Shape of the rest case: two shells that meet along a curved line. Drawn for 390 × 844 (upright) or 844 × 390, stretched to the phone.
struct RestGeo: Equatable {
    let size: CGSize
    var land: Bool { size.width > size.height }
    private var sx: CGFloat { size.width / (land ? 844 : 390) }
    private var sy: CGFloat { size.height / (land ? 390 : 844) }
    var k: CGFloat { min(sx, sy) }
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }
    private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        let c = p(x + w / 2, y + h / 2)
        return CGRect(x: c.x - w * sx / 2, y: c.y - h * k / 2, width: w * sx, height: h * k)
    }

    var clock: CGRect { land ? r(376, 320, 142, 36) : r(40, 324, 142, 36) }
    var bar: CGRect { land ? r(632, 316, 178, 40) : r(36, 754, 318, 40) }
    var keys: [CGPoint] { land ? [p(676, 86), p(764, 86)] : [p(70, 476), p(150, 476)] }
    var keyR: CGFloat { (land ? 30 : 28) * k }
    var window: CGRect { land ? CGRect(x: 66 * sx, y: 34 * sy, width: 412 * sx, height: 322 * sy) : CGRect(x: 36 * sx, y: 66 * sy, width: 318 * sx, height: 306 * sy) }

    /// The stepped opening of the picture.
    var opening: CGPath {
        let m = CGMutablePath(), q: CGFloat = 26 * k
        if land {
            m.move(to: p(200, 34))
            m.addArc(tangent1End: p(478, 34), tangent2End: p(478, 150), radius: q)
            m.addArc(tangent1End: p(478, 268), tangent2End: p(420, 268), radius: q)
            m.addLine(to: p(400, 268))
            m.addCurve(to: p(322, 356), control1: p(350, 268), control2: p(372, 356))
            m.addArc(tangent1End: p(66, 356), tangent2End: p(66, 200), radius: q)
            m.addArc(tangent1End: p(66, 34), tangent2End: p(200, 34), radius: q)
        } else {
            m.move(to: p(200, 66))
            m.addArc(tangent1End: p(354, 66), tangent2End: p(354, 200), radius: q)
            m.addArc(tangent1End: p(354, 372), tangent2End: p(300, 372), radius: q)
            m.addLine(to: p(272, 372))
            m.addCurve(to: p(190, 300), control1: p(232, 372), control2: p(236, 300))
            m.addArc(tangent1End: p(36, 300), tangent2End: p(36, 200), radius: q)
            m.addArc(tangent1End: p(36, 66), tangent2End: p(200, 66), radius: q)
        }
        m.closeSubpath()
        return m
    }

    /// Where the shells meet, moved by `d` points towards the second one.
    func seam(_ d: CGFloat = 0) -> CGMutablePath {
        let m = CGMutablePath(), o = land ? CGSize(width: d, height: 0) : CGSize(width: 0, height: d)
        func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { let a = p(x, y); return CGPoint(x: a.x + o.width, y: a.y + o.height) }
        if land {
            m.move(to: q(512, -20)); m.addLine(to: q(512, 150))
            m.addCurve(to: q(606, 250), control1: q(512, 206), control2: q(606, 194)); m.addLine(to: q(606, 410))
        } else {
            m.move(to: q(-20, 410)); m.addLine(to: q(180, 410))
            m.addCurve(to: q(292, 512), control1: q(236, 410), control2: q(234, 512)); m.addLine(to: q(410, 512))
        }
        return m
    }

    func shell(_ first: Bool) -> CGPath {
        let m = seam(), W = size.width + 30, H = size.height + 30
        if land {
            m.addLine(to: CGPoint(x: first ? -30 : W, y: H)); m.addLine(to: CGPoint(x: first ? -30 : W, y: -30))
        } else {
            m.addLine(to: CGPoint(x: W, y: first ? -30 : H)); m.addLine(to: CGPoint(x: -30, y: first ? -30 : H))
        }
        m.closeSubpath()
        return m
    }
}

enum RestMetal: Int, CaseIterable {
    case steel, white, black
    static var now: RestMetal {
        get { RestMetal(rawValue: UserDefaults.standard.integer(forKey: "bcam.rest.case")) ?? .steel }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "bcam.rest.case") }
    }
    var name: String { ["STEEL", "WHITE", "BLACK"][rawValue] }
}

/// The shells as finished pictures: drawn once, afterwards they are only moved.
struct RestArt {
    let first: UIImage, second: UIImage, shade: UIImage

    private static var ready: [String: RestArt] = [:]
    private static let lock = NSLock()

    static func get(_ g: RestGeo, _ m: RestMetal, _ scale: CGFloat) -> RestArt {
        let key = "\(m.rawValue)/\(Int(g.size.width))x\(Int(g.size.height))"
        lock.lock(); defer { lock.unlock() }
        if let a = ready[key] { return a }
        if ready.count > 3 { ready.removeAll() }                     // a few megabytes each
        let grain = Self.grain(g.size, m)
        let a = RestArt(first: draw(g, m, true, grain, scale), second: draw(g, m, false, grain, scale), shade: Self.shade(g))
        ready[key] = a
        return a
    }

    static func prepare(_ size: CGSize) {
        guard size.width > 50, size.height > 50 else { return }
        let m = RestMetal.now, s = UIScreen.main.scale
        DispatchQueue.global(qos: .utility).async { _ = get(RestGeo(size: size), m, s) }
    }

    private static func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { UIColor(white: v, alpha: a).cgColor }
    private static func hex(_ h: UInt32) -> CGColor { UIColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1).cgColor }

    private static func shade(_ g: RestGeo) -> UIImage {
        let f = UIGraphicsImageRendererFormat.preferred(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: g.size, format: f).image { r in
            let c = r.cgContext
            c.setShadow(offset: .zero, blur: 26, color: gray(0, 0.9))
            c.addPath(g.seam()); c.setLineWidth(16); c.setStrokeColor(gray(0, 0.6)); c.strokePath()
        }
    }

    private static func draw(_ g: RestGeo, _ m: RestMetal, _ first: Bool, _ grain: CGImage?, _ scale: CGFloat) -> UIImage {
        let f = UIGraphicsImageRendererFormat.preferred(); f.scale = scale; f.opaque = false
        let W = g.size.width, H = g.size.height, dark = m == .black, k = g.k
        return UIGraphicsImageRenderer(size: g.size, format: f).image { r in
            let c = r.cgContext, space = CGColorSpaceCreateDeviceRGB(), all = CGRect(origin: .zero, size: g.size)
            c.addPath(g.shell(first)); c.clip()
            let tones: [UInt32]
            switch m {
            case .steel: tones = [0xE3E5E7, 0xB9BDC1, 0xD2D5D8, 0x989DA2, 0xB4B8BC]
            case .white: tones = [0xF7F6F3, 0xECEBE7, 0xF2F1ED, 0xDEDDD8, 0xE6E5E0]
            case .black: tones = [0x34363A, 0x1F2023, 0x2A2B2E, 0x131416, 0x1B1C1F]
            }
            if let gr = CGGradient(colorsSpace: space, colors: tones.map { hex($0) } as CFArray, locations: [0, 0.25, 0.5, 0.75, 1]) {
                c.drawLinearGradient(gr, start: .zero, end: CGPoint(x: W * (g.land ? 0.25 : 0.55), y: H), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            if let grain { UIImage(cgImage: grain).draw(in: all) }
            if m == .steel {                                          // light running over the brushed metal
                for (x, w, a) in [(0.18, 0.16, 0.34), (0.62, 0.10, 0.20), (0.86, 0.20, 0.16)] as [(CGFloat, CGFloat, CGFloat)] {
                    if let s = CGGradient(colorsSpace: space, colors: [gray(1, 0), gray(1, a), gray(1, 0)] as CFArray, locations: [0, 0.5, 1]) {
                        c.drawLinearGradient(s, start: CGPoint(x: (x - w) * W, y: 0), end: CGPoint(x: (x + w) * W, y: H * 0.04), options: [])
                    }
                }
            }
            func stroke(_ p: CGPath, _ w: CGFloat, _ col: CGColor) { c.addPath(p); c.setLineWidth(w); c.setStrokeColor(col); c.setLineJoin(.round); c.strokePath() }
            let edge = dark ? gray(1, 0.34) : gray(1, 0.95)
            if first {
                stroke(g.seam(), 7, gray(0, dark ? 0.35 : 0.07)); stroke(g.seam(), 3, gray(0, dark ? 0.55 : 0.2)); stroke(g.seam(-2.6), 1, gray(1, dark ? 0.16 : 0.5))
            } else {
                stroke(g.seam(), 2.6, gray(0.02)); stroke(g.seam(2), 1.5, edge); stroke(g.seam(4.6), 5, gray(1, dark ? 0.05 : 0.28))
            }
            func hole(_ p: CGPath, _ deep: CGFloat = 1) {
                stroke(p, 7 * deep, gray(0, dark ? 0.4 : 0.10))
                c.saveGState(); c.translateBy(x: 0, y: 1.4); stroke(p, 2.4, edge); c.restoreGState()
                c.saveGState(); c.translateBy(x: 0, y: -0.8); stroke(p, 2, gray(0, dark ? 1 : 0.42)); c.restoreGState()
                c.addPath(p); c.setFillColor(gray(0.016)); c.fillPath()
            }
            func pill(_ q: CGRect) -> CGPath { CGPath(roundedRect: q, cornerWidth: q.height / 2, cornerHeight: q.height / 2, transform: nil) }
            if first { hole(g.opening, 1.2); hole(pill(g.clock)); return }
            hole(pill(g.bar))
            for (at, name) in zip(g.keys, ["CAMERA", "SAFELIGHT"]) {
                let R = g.keyR
                func ring(_ q: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: at.x - q, y: at.y - q, width: q * 2, height: q * 2), transform: nil) }
                stroke(ring(R + 4.5), 1, dark ? gray(1, 0.12) : gray(0, 0.18))
                hole(ring(R))
                let font = UIFont.systemFont(ofSize: 7.8 * k, weight: .semibold)
                for (dy, col) in [(0.8, dark ? UIColor(white: 0, alpha: 0.9) : UIColor(white: 1, alpha: 0.95)), (0, dark ? UIColor(white: 1, alpha: 0.64) : UIColor(white: 0.08, alpha: 0.74))] as [(CGFloat, UIColor)] {
                    let t = NSAttributedString(string: name, attributes: [.font: font, .kern: 0.9 * k, .foregroundColor: col]), s = t.size()
                    t.draw(at: CGPoint(x: at.x - s.width / 2 + 0.4, y: at.y + R + 10 * k + dy))
                }
            }
        }
    }

    /// Brushed lines for steel, fine sand for white and black. Two dots per point.
    private static func grain(_ size: CGSize, _ m: RestMetal) -> CGImage? {
        let w = Int(size.width * 2), h = Int(size.height * 2)
        var a = [UInt8](repeating: 0, count: w * h * 4)
        var s: UInt32 = 2463534242
        func rnd() -> Float { s ^= s << 13; s ^= s >> 17; s ^= s << 5; return Float(s >> 8) / 16777216 - 0.5 }
        let steel = m == .steel, amp: Float = m == .white ? 15 : 22, gain: Float = steel ? 1.5 : 1.2
        a.withUnsafeMutableBufferPointer { o in
            for y in 0..<h {
                var v: Float = 0
                let row: Float = steel ? rnd() * 26 : 0
                for x in 0..<w {
                    let n = rnd()
                    var g = n * amp
                    if steel { v = v * 0.94 + n * 9; g = v + row + n * 5 }
                    let al = UInt8(min(70, abs(g) * gain)), j = (y * w + x) * 4, c: UInt8 = g > 0 ? al : 0      // premultiplied white or black
                    o[j] = c; o[j + 1] = c; o[j + 2] = c; o[j + 3] = al
                }
            }
        }
        guard let d = CGDataProvider(data: Data(a) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: d, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: a photo made of dots

    static let pitch: CGFloat = 3

    /// Background. `led` = one colour, otherwise the photo's own.
    static func dots(_ img: CGImage, _ box: CGSize, led: UIColor?, scale: CGFloat) -> UIImage? {
        let cols = Int((box.width / pitch).rounded(.up)), rows = Int((box.height / pitch).rounded(.up))
        guard cols > 4, rows > 4, img.width > 0, img.height > 0 else { return nil }
        var d = [UInt8](repeating: 0, count: cols * rows * 4)
        let ok: Bool = d.withUnsafeMutableBytes { b in
            guard let c = CGContext(data: b.baseAddress, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            let k = max(CGFloat(cols) / CGFloat(img.width), CGFloat(rows) / CGFloat(img.height)), w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
            c.interpolationQuality = .high
            c.draw(img, in: CGRect(x: (CGFloat(cols) - w) / 2, y: (CGFloat(rows) - h) / 2, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var lum = [Float](repeating: 0, count: cols * rows)
        for i in 0..<lum.count { lum[i] = (Float(d[i * 4]) * 0.3 + Float(d[i * 4 + 1]) * 0.59 + Float(d[i * 4 + 2]) * 0.11) / 255 }
        let top = max(0.04, lum.sorted()[Int(Float(lum.count - 1) * 0.985)])
        let f = UIGraphicsImageRendererFormat.preferred(); f.scale = scale; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: CGFloat(cols) * pitch, height: CGFloat(rows) * pitch), format: f).image { r in
            let c = r.cgContext
            c.setFillColor(gray(0.008)); c.fill(CGRect(x: 0, y: 0, width: CGFloat(cols) * pitch, height: CGFloat(rows) * pitch))
            for j in 0..<rows { for i in 0..<cols {
                let n = j * cols + i, v = pow(min(1, lum[n] / top), 0.72)
                if v < 0.02 { continue }
                let radius: CGFloat
                if let led { c.setFillColor(led.withAlphaComponent(CGFloat(0.25 + 0.75 * v)).cgColor); radius = CGFloat(0.25 + 1.2 * v) }
                else {
                    let up = CGFloat(lum[n] > 0.004 ? min(4, max(v, 0.2) / lum[n] * 1.06) : 1) / 255
                    c.setFillColor(red: min(1, CGFloat(d[n * 4]) * up), green: min(1, CGFloat(d[n * 4 + 1]) * up), blue: min(1, CGFloat(d[n * 4 + 2]) * up), alpha: 1)
                    radius = CGFloat(0.72 + 0.66 * v)
                }
                let x = (CGFloat(i) + 0.5) * pitch, y = (CGFloat(j) + 0.5) * pitch
                c.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            } }
        }
    }
}
