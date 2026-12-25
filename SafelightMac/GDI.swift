import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// A small stand-in for the parts of Windows' System.Drawing that Safelight PC uses, on CoreGraphics,
// so the PC's drawing code ports almost line for line. Every context here has its origin at the top left, y down.

/// A colour with alpha, 0…255 like System.Drawing.Color.
struct GColor: Equatable, Hashable {
    var a: UInt8, r: UInt8, g: UInt8, b: UInt8
    init(_ r: Int, _ g: Int, _ b: Int) { a = 255; self.r = UInt8(clamping: r); self.g = UInt8(clamping: g); self.b = UInt8(clamping: b) }
    init(a: Int, _ r: Int, _ g: Int, _ b: Int) { self.a = UInt8(clamping: a); self.r = UInt8(clamping: r); self.g = UInt8(clamping: g); self.b = UInt8(clamping: b) }
    /// The same colour with another alpha (Color.FromArgb(a, c)).
    init(a: Int, _ c: GColor) { self.a = UInt8(clamping: a); r = c.r; g = c.g; b = c.b }
    static let black = GColor(0, 0, 0), white = GColor(255, 255, 255), clear = GColor(a: 0, 0, 0, 0)
    var cg: CGColor { CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255) }
    var R: Int { Int(r) }
    var G: Int { Int(g) }
    var B: Int { Int(b) }
    var A: Int { Int(a) }
}

extension CGRect {
    init(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { self.init(x: x, y: y, width: w, height: h) }
    var X: CGFloat { minX }
    var Y: CGFloat { minY }
    var Right: CGFloat { maxX }
    var Bottom: CGFloat { maxY }
    /// RectangleF.Inflate: grows by dx / dy on every side.
    func inflated(_ dx: CGFloat, _ dy: CGFloat) -> CGRect { insetBy(dx: -dx, dy: -dy) }
}

extension CGPoint {
    init(_ x: CGFloat, _ y: CGFloat) { self.init(x: x, y: y) }
}

/// A rounded rectangle path (the PC's Round(r, rad)).
func RoundPath(_ r: CGRect, _ rad: CGFloat) -> CGPath {
    let d = max(0, min(rad, min(r.width, r.height) / 2))
    guard r.width > 0, r.height > 0 else { return CGPath(rect: .zero, transform: nil) }
    return CGPath(roundedRect: r, cornerWidth: d, cornerHeight: d, transform: nil)
}

/// System.Drawing.Graphics on a CGContext whose origin is at the top left.
final class Graphics {
    let ctx: CGContext
    private var smooth = true

    init(_ ctx: CGContext) {
        self.ctx = ctx
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
    }

    var antialias: Bool {
        get { smooth }
        set { smooth = newValue; ctx.setShouldAntialias(newValue) }
    }

    func save() { ctx.saveGState() }
    func restore() { ctx.restoreGState(); ctx.setShouldAntialias(smooth) }
    func clip(_ r: CGRect) { ctx.clip(to: r) }
    func clip(_ p: CGPath) { ctx.addPath(p); ctx.clip() }
    func translate(_ x: CGFloat, _ y: CGFloat) { ctx.translateBy(x: x, y: y) }
    /// Degrees, clockwise on screen (y runs down), as GDI+ RotateTransform.
    func rotate(_ deg: CGFloat) { ctx.rotate(by: deg * .pi / 180) }
    func scale(_ x: CGFloat, _ y: CGFloat) { ctx.scaleBy(x: x, y: y) }

    func clear(_ c: GColor) {
        ctx.saveGState()
        ctx.setBlendMode(.copy)
        ctx.setFillColor(c.cg)
        ctx.fill(CGRect(x: -100000, y: -100000, width: 200000, height: 200000))
        ctx.restoreGState()
    }

    func fillRect(_ c: GColor, _ r: CGRect) { ctx.setFillColor(c.cg); ctx.fill(r) }
    func fillRect(_ c: GColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { fillRect(c, CGRect(x: x, y: y, width: w, height: h)) }
    func fillEllipse(_ c: GColor, _ r: CGRect) { ctx.setFillColor(c.cg); ctx.fillEllipse(in: r) }
    func fillEllipse(_ c: GColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { fillEllipse(c, CGRect(x: x, y: y, width: w, height: h)) }
    func fillPath(_ c: GColor, _ p: CGPath, smooth s: Bool = true) {
        let was = smooth
        if !s { ctx.setShouldAntialias(false) }
        ctx.setFillColor(c.cg); ctx.addPath(p); ctx.fillPath()
        if !s { ctx.setShouldAntialias(was) }
    }
    func drawPath(_ c: GColor, _ w: CGFloat, _ p: CGPath) {
        ctx.setStrokeColor(c.cg); ctx.setLineWidth(w); ctx.addPath(p); ctx.strokePath()
    }
    func drawRect(_ c: GColor, _ w: CGFloat, _ r: CGRect) { ctx.setStrokeColor(c.cg); ctx.setLineWidth(w); ctx.stroke(r) }
    func drawEllipse(_ c: GColor, _ w: CGFloat, _ r: CGRect) { ctx.setStrokeColor(c.cg); ctx.setLineWidth(w); ctx.strokeEllipse(in: r) }
    func drawLine(_ c: GColor, _ w: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, dash: [CGFloat]? = nil) {
        ctx.saveGState()
        ctx.setStrokeColor(c.cg); ctx.setLineWidth(w)
        if let d = dash { ctx.setLineDash(phase: 0, lengths: d.map { $0 * w }) }
        ctx.move(to: CGPoint(x: x1, y: y1)); ctx.addLine(to: CGPoint(x: x2, y: y2)); ctx.strokePath()
        ctx.restoreGState()
    }
    func drawLines(_ c: GColor, _ w: CGFloat, _ pts: [CGPoint], dash: [CGFloat]? = nil) {
        guard pts.count > 1 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(c.cg); ctx.setLineWidth(w); ctx.setLineJoin(.round)
        if let d = dash { ctx.setLineDash(phase: 0, lengths: d.map { $0 * w }) }
        ctx.addLines(between: pts); ctx.strokePath()
        ctx.restoreGState()
    }

    /// A picture into a rectangle, upright.
    func drawImage(_ img: CGImage?, _ r: CGRect, quality: CGInterpolationQuality = .high, alpha: CGFloat = 1) {
        guard let img, r.width > 0, r.height > 0 else { return }
        ctx.saveGState()
        ctx.interpolationQuality = quality
        ctx.setAlpha(alpha)
        ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        ctx.restoreGState()
    }
    func drawImage(_ img: GBitmap?, _ r: CGRect, quality: CGInterpolationQuality = .high, alpha: CGFloat = 1) { drawImage(img?.image, r, quality: quality, alpha: alpha) }

    /// A part of a picture (source rectangle in its pixels, top-left based) into a rectangle.
    func drawImage(_ img: CGImage?, _ dst: CGRect, src: CGRect, quality: CGInterpolationQuality = .high) {
        guard let img else { return }
        let s = src.intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height)).integral
        guard s.width > 0, s.height > 0, let part = img.cropping(to: s) else { return }
        drawImage(part, dst, quality: quality)
    }

    /// The tile repeated over the area at size T × T, starting at the area's top left (TextureBrush).
    func tile(_ img: CGImage?, _ area: CGRect, size T: CGFloat, origin: CGPoint = .zero) {
        guard let img, T > 1 else { return }
        ctx.saveGState()
        ctx.clip(to: area)
        var y = origin.y + floor((area.minY - origin.y) / T) * T
        while y < area.maxY {
            var x = origin.x + floor((area.minX - origin.x) / T) * T
            while x < area.maxX { drawImage(img, CGRect(x: x, y: y, width: T, height: T)); x += T }
            y += T
        }
        ctx.restoreGState()
    }

    /// LinearGradientBrush between two points, over a rectangle.
    func gradient(_ r: CGRect, _ p0: CGPoint, _ p1: CGPoint, _ colors: [GColor], _ stops: [CGFloat]? = nil, clip: CGPath? = nil) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors.map { $0.cg } as CFArray, locations: stops ?? (colors.count == 2 ? [0, 1] : colors.indices.map { CGFloat($0) / CGFloat(colors.count - 1) })) else { return }
        ctx.saveGState()
        if let clip { ctx.addPath(clip); ctx.clip() } else { ctx.clip(to: r) }
        ctx.drawLinearGradient(g, start: p0, end: p1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
}

/// A picture to draw into (System.Drawing.Bitmap): BGRA, premultiplied, top-left origin.
/// `scale` > 1 for Retina: drawing is in points, the pixels are scale × as many.
final class GBitmap {
    let width: Int, height: Int          // pixels
    let scale: CGFloat
    let ctx: CGContext
    private(set) lazy var graphics: Graphics = Graphics(ctx)
    private var cached: CGImage?

    init?(_ w: Int, _ h: Int, scale: CGFloat = 1) {
        width = max(1, w); height = max(1, h); self.scale = scale
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx = c
        c.translateBy(x: 0, y: CGFloat(height)); c.scaleBy(x: 1, y: -1)        // top left
        c.scaleBy(x: scale, y: scale)
    }

    /// Size in points.
    var size: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }

    /// What it shows now (made again after more drawing: call `touched()` after drawing).
    var image: CGImage? {
        if let c = cached { return c }
        cached = ctx.makeImage()
        return cached
    }
    func touched() { cached = nil }
}

// MARK: pictures as BGRA bytes (Engine.Pix)

final class Pix {
    var W: Int, H: Int
    var D: [UInt8]
    init(_ w: Int, _ h: Int) { W = max(1, w); H = max(1, h); D = [UInt8](repeating: 0, count: W * H * 4) }
    init(_ w: Int, _ h: Int, _ d: [UInt8]) { W = w; H = h; D = d }
    func clone() -> Pix { Pix(W, H, D) }

    /// BGRA, opaque.
    var cgImage: CGImage? {
        let data = D.withUnsafeBufferPointer { Data(buffer: $0) } as CFData
        guard let prov = CGDataProvider(data: data) else { return nil }
        return CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
                       provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Any picture as sRGB BGRA bytes, `w` × `h` (scaled to it).
    static func from(_ img: CGImage, _ w: Int? = nil, _ h: Int? = nil) -> Pix {
        let W = max(1, w ?? img.width), H = max(1, h ?? img.height)
        let p = Pix(W, H)
        p.D.withUnsafeMutableBytes { b in
            if let c = CGContext(data: b.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue) {
                c.interpolationQuality = .high
                c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
                c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
            }
        }
        var i = 3
        while i < p.D.count { p.D[i] = 255; i += 4 }
        return p
    }
}

/// Parallel.For
@inline(__always) func parallel(_ n: Int, _ body: (Int) -> Void) {
    if n <= 0 { return }
    DispatchQueue.concurrentPerform(iterations: n, execute: body)
}

/// Parallel.For over rows in bands (fewer, bigger jobs).
func parallelRows(_ h: Int, _ body: @escaping (Int) -> Void) {
    let bands = min(h, max(1, ProcessInfo.processInfo.activeProcessorCount * 2))
    DispatchQueue.concurrentPerform(iterations: bands) { b in
        let y0 = h * b / bands, y1 = h * (b + 1) / bands
        for y in y0..<y1 { body(y) }
    }
}

// MARK: files

enum Files {
    /// Any photo (JPEG, HEIC, RAW, DNG, PNG, TIFF …), turned upright; `longest` > 0 makes it at most that big.
    static func read(_ path: String, _ longest: Int = 0) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        var o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        // never ask for more than the picture has (ImageIO complains, and it is slower)
        var full = 0
        if let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            full = max(p[kCGImagePropertyPixelWidth] as? Int ?? 0, p[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }
        o[kCGImageSourceThumbnailMaxPixelSize] = max(1, longest > 0 && full > 0 ? min(longest, full) : longest > 0 ? longest : full)
        return CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
    }

    /// "4032×3024" without decoding the picture.
    static func size(_ path: String) -> String {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return "" }
        var w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        if let o = p[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&w, &h) }
        return w > 0 ? "\(w)×\(h)" : ""
    }

    static func properties(_ path: String) -> [CFString: Any] {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return [:] }
        return p
    }

    static func saveJpeg(_ img: CGImage, _ path: String, quality: Double = 0.95) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(d)
    }

    static let photoExt: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "dng", "cr2", "cr3", "nef", "arw", "raf", "rw2", "orf", "avif", "webp"]
}
