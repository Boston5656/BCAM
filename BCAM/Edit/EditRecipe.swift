import CoreImage
import UIKit

/// Everything done to a photo on the EDIT page. Small, so it is kept inside the photo (Photos "adjustment data") and in presets.
struct EditRecipe: Codable, Equatable {
    var v: [String: Int] = [:]          // slider values that are not at their default
    var look: String? = nil             // LUT id
    var mist = 0
    var fx = 0
    var mark = 0
    var ratio = 0
    var rot = 0                         // clockwise quarter turns
    var flip = false
    var cx = 0.5, cy = 0.5, size = 1.0  // crop frame: centre and size (1 = as large as fits)
    var fw: Double? = nil, fh: Double? = nil    // FREE frame: part of the width and height (nil = one of the ratios)
    var masks: [EditMask]? = nil
    var lock: Bool? = nil                       // FREE frame keeps its shape

    subscript(_ k: String, _ d: Int = 0) -> Int {
        get {
            if k.first == "@" {
                guard let (i, q) = Self.part(k), let l = masks, l.indices.contains(i) else { return d }
                return l[i][q, d]
            }
            return v[k] ?? d
        }
        set {
            if k.first == "@" { if let (i, q) = Self.part(k), masks?.indices.contains(i) == true { masks?[i][q, d] = newValue }; return }
            if newValue == d { v[k] = nil } else { v[k] = newValue }
        }
    }

    /// "@2:EXP" = slider EXP of mask 2
    private static func part(_ k: String) -> (Int, String)? {
        let p = k.dropFirst().split(separator: ":", maxSplits: 1)
        guard p.count == 2, let i = Int(p[0]) else { return nil }
        return (i, String(p[1]))
    }

    static let ratios: [(String, Double)] = [("ORIGINAL", 0), ("1:1", 1), ("5:4", 5.0 / 4), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:10", 1.6), ("16:9", 16.0 / 9),
                                             ("1.85:1", 1.85), ("21:9", 21.0 / 9), ("2.39:1", 2.39), ("4:5", 0.8), ("3:4", 0.75), ("2:3", 2.0 / 3), ("9:16", 9.0 / 16), ("CIRCLE", 1)]
    var isCircle: Bool { fw == nil && ratio == Self.ratios.count - 1 }
    var cropped: Bool {
        if let fw, let fh { return fw < 0.999 || fh < 0.999 }
        return ratio > 0 || size < 0.999
    }
    var shapeHeld: Bool { fw == nil || lock == true }

    /// Crop frame in a picture of the given size, top-left based.
    func frame(in s: CGSize) -> CGRect {
        guard s.width > 0, s.height > 0 else { return .zero }
        let a = Double(s.width / s.height), want = ratio == 0 ? a : Self.ratios[min(ratio, Self.ratios.count - 1)].1
        var w = 1.0, h = 1.0
        if want > a { h = a / want } else { w = want / a }
        if let fw, let fh { w = max(0.03, min(1, fw)); h = max(0.03, min(1, fh)) }
        else { let k = max(0.08, min(1, size)); w *= k; h *= k }
        let x = max(w / 2, min(1 - w / 2, cx)), y = max(h / 2, min(1 - h / 2, cy))
        return CGRect(x: (x - w / 2) * Double(s.width), y: (y - h / 2) * Double(s.height), width: w * Double(s.width), height: h * Double(s.height))
    }

    /// Puts the frame there (same kind of frame as now).
    mutating func place(_ f: CGRect, in s: CGSize) {
        guard s.width > 0, s.height > 0 else { return }
        cx = Double(f.midX / s.width); cy = Double(f.midY / s.height)
        if fw != nil { fw = Double(f.width / s.width); fh = Double(f.height / s.height); return }
        var one = self
        one.size = 1
        size = max(0.08, min(1, Double(f.width / max(1, one.frame(in: s).width))))
    }

    mutating func loosen(in s: CGSize, lock l: Bool) {
        let f = frame(in: s)
        fw = Double(f.width / s.width); fh = Double(f.height / s.height)
        cx = Double(f.midX / s.width); cy = Double(f.midY / s.height)
        ratio = 0; size = 1; lock = l
    }

    /// Back to the whole picture.
    mutating func squareUp() { ratio = 0; size = 1; cx = 0.5; cy = 0.5; fw = nil; fh = nil; lock = nil }

    /// A quarter turn clockwise as seen on the screen; the frame goes along.
    mutating func turn() {
        rot = (rot + (flip ? 3 : 1)) % 4
        let x = cx
        cx = 1 - cy; cy = x
        swap(&fw, &fh)
    }

    mutating func mirror() { flip.toggle(); cx = 1 - cx }

    /// The same edit without what belongs to one picture only (for presets and COPY).
    var style: EditRecipe {
        var r = self
        r.squareUp(); r.rot = 0; r.flip = false; r.v["ANG"] = nil; r.masks = nil
        return r
    }

    /// Puts a style on this picture, keeping its own crop.
    mutating func wear(_ s: EditRecipe) {
        let ang = v["ANG"]
        v = s.v; v["ANG"] = ang
        look = s.look; mist = s.mist; fx = s.fx; mark = s.mark
    }

    /// Input of bc_edit_cube (order: see EditCore.h).
    var cubeInput: [Float] {
        func f(_ k: String) -> Float { Float(self[k]) }
        var o: [Float] = ["CONTRAST", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "VIBRANCE", "SATURATION", "DEHAZE"].map(f)
        for m in 0..<4 { for p in EditParam.points { o.append(f("\(m)C\(p)")) } }
        for m in 0..<3 { for c in EditParam.hueNames { o.append(f("\(m)X\(c)")) } }
        for z in 0..<3 { o.append(f("\(z)GH")); o.append(f("\(z)GS")); o.append(f("\(z)GL")) }
        o.append(Float(self["BLEND", 50])); o.append(f("BALANCE"))
        for m in 0..<4 { o.append(contentsOf: freeInput(m)) }
        o.append(f("LIGHTS")); o.append(f("DARKS"))
        o.append(f("GPRO"))
        for z in 3...9 { o.append(f("\(z)GH")); o.append(f("\(z)GS")); o.append(f("\(z)GL")) }       // PRO wheels live at 3…9
        return o
    }

    func curve(_ m: Int) -> [Float] { EditParam.points.map { Float(self["\(m)C\($0)"]) } }

    // MARK: free curve: up to 16 points per channel, kept as mFXk / mFYk (0…1000)

    func isFree(_ m: Int) -> Bool { v["\(m)FX0"] != nil }
    func freePoints(_ m: Int) -> [CGPoint] {
        (0..<16).compactMap { k -> CGPoint? in
            guard let x = v["\(m)FX\(k)"] else { return nil }
            return CGPoint(x: Double(x) / 1000, y: Double(v["\(m)FY\(k)"] ?? x) / 1000)
        }.sorted { $0.x < $1.x }
    }
    mutating func setFree(_ m: Int, _ pts: [CGPoint]) {
        for k in 0..<16 { v["\(m)FX\(k)"] = nil; v["\(m)FY\(k)"] = nil }
        for (k, p) in pts.sorted(by: { $0.x < $1.x }).prefix(16).enumerated() {
            v["\(m)FX\(k)"] = Int((max(0, min(1, p.x)) * 1000).rounded()); v["\(m)FY\(k)"] = Int((max(0, min(1, p.y)) * 1000).rounded())
        }
    }
    /// The 32 numbers bc_edit_cube takes for channel m (x < 0: no point).
    func freeInput(_ m: Int) -> [Float] {
        var o = [Float](repeating: -1, count: 32)
        for (k, p) in freePoints(m).prefix(16).enumerated() { o[k * 2] = Float(p.x); o[k * 2 + 1] = Float(p.y) }
        return o
    }
}

/// One slider.
struct EditParam {
    let name: String
    let key: String
    var lo = -100, hi = 100
    var def = 0
    var div = 1                          // shown value = value / div
    var hue: Int? = nil                  // colour chip of COLOR MIX

    static let points = ["BLACK", "SHADOW", "MID", "LIGHT", "WHITE"]
    static let hueNames = ["RED", "ORANGE", "YELLOW", "GREEN", "AQUA", "BLUE", "PURPLE", "MAGENTA"]

    init(_ name: String, _ key: String? = nil, lo: Int = -100, hi: Int = 100, def: Int = 0, div: Int = 1, hue: Int? = nil) {
        self.name = name; self.key = key ?? name; self.lo = lo; self.hi = hi; self.def = def; self.div = div; self.hue = hue
    }

    func text(_ v: Int) -> String {
        let sign = v > 0 && lo < 0 ? "+" : ""
        if v == 0, key.hasSuffix(":EDGE") { return "HARD" }
        if div == 1 { return sign + "\(v)" }
        return sign + String(format: div >= 20 ? "%.2f" : "%.1f", Double(v) / Double(div))
    }
}

/// Turns recipe + picture into the finished picture. Same steps for the screen (small) and for saving (full size).
enum EditEngine {
    static let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    // MARK: shape

    static func geometry(_ src: CIImage, _ r: EditRecipe, crop: Bool) -> CIImage {
        var img = atZero(src)
        switch ((r.rot % 4) + 4) % 4 {
        case 1: img = atZero(img.oriented(.right))
        case 2: img = atZero(img.oriented(.down))
        case 3: img = atZero(img.oriented(.left))
        default: break
        }
        if r.flip { img = atZero(img.oriented(.upMirrored)) }
        let e = img.extent
        let deg = Double(r["ANG"]) / 10
        if deg != 0 {
            let t = CGFloat(-deg * .pi / 180), a = abs(t)                    // Core Image counts up, so a clockwise turn is negative
            let grow = cos(a) + sin(a) * max(e.width / e.height, e.height / e.width)
            let m = CGAffineTransform(translationX: -e.midX, y: -e.midY)
                .concatenating(CGAffineTransform(rotationAngle: t))
                .concatenating(CGAffineTransform(scaleX: grow, y: grow))
                .concatenating(CGAffineTransform(translationX: e.midX, y: e.midY))
            img = img.transformed(by: m).cropped(to: e)
        }
        guard crop, r.cropped else { return img }
        let f = r.frame(in: e.size)
        let box = CGRect(x: f.minX, y: e.height - f.maxY, width: f.width, height: f.height).integral.intersection(e)
        return atZero(img.cropped(to: box))
    }

    private static func atZero(_ i: CIImage) -> CIImage {
        let e = i.extent
        return e.minX == 0 && e.minY == 0 ? i : i.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    // MARK: everything else

    /// `img` has its final shape and starts at 0,0.
    static func style(_ img: CIImage, _ r: EditRecipe, looks: [Look], fine: Bool, frame: MaskFrame? = nil, person: PersonMask? = nil) -> CIImage {
        let e = img.extent
        let long = max(e.width, e.height)
        var p = img

        // noise first, before anything makes it stronger
        // the sliders are fine at the start and strong only near the end (as Safelight PC): value^1.6
        func ease(_ v: Double) -> Double { v == 0 ? 0 : (v < 0 ? -1 : 1) * pow(abs(v), 1.6) }
        let nr = Int((ease(Double(r["NOISE"]) / 100) * 100).rounded()), cn = Int((ease(Double(r["COLOR NR"]) / 100) * 100).rounded())
        if nr > 0 || cn > 0 {
            var q = gamma(p)
            if nr > 0 {
                q = q.clampedToExtent().applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": Double(nr) / 100 * 0.07, "inputSharpness": 0.35]).cropped(to: e)
            }
            if cn > 0 {
                let soft = blur(q, long * 0.004 * CGFloat(0.4 + Double(cn) / 100), e)
                let clean = soft.applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: q]).cropped(to: e)
                q = mix(q, clean, Double(cn) / 100, e)
            }
            p = linear(q)
        }

        // white balance + exposure, in light
        let t = Double(r["TEMP"]) / 100, n = Double(r["TINT"]) / 100, ev = Double(r["EXP"]) / 20
        if t != 0 || n != 0 || ev != 0 {
            var g = [pow(2, t * 0.45 + n * 0.12), pow(2, -n * 0.32), pow(2, -t * 0.6 + n * 0.12)]
            let y = 0.2126 * g[0] + 0.7152 * g[1] + 0.0722 * g[2], k = pow(2, ev) / y
            g = g.map { $0 * k }
            p = p.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(g[0]), y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: CGFloat(g[1]), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(g[2]), w: 0)])
        }

        // light, colour, curve, colour mix, grading
        let input = r.cubeInput
        let idle = EditRecipe().cubeInput
        if input != idle, let f = CIFilter(name: "CIColorCubeWithColorSpace") {
            let size = fine ? 64 : 32
            var cube = [Float](repeating: 0, count: size * size * size * 4)
            bc_edit_cube(input, Int32(size), &cube)
            f.setValue(size, forKey: "inputCubeDimension")
            f.setValue(cube.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
            f.setValue(space, forKey: "inputColorSpace")
            f.setValue(p, forKey: kCIInputImageKey)
            p = f.outputImage ?? p
        }

        // detail
        let tex = ease(Double(r["TEXTURE"]) / 100), cla = ease(Double(r["CLARITY"]) / 100), sha = ease(Double(r["SHARPEN"]) / 100), haze = ease(Double(max(0, r["DEHAZE"])) / 100)
        if tex != 0 || cla != 0 || sha > 0 || haze > 0 {
            var q = gamma(p)
            let big = cla * 0.6 + haze * 0.25
            if big > 0 { q = detail(q, long * 0.018, big * 1.3, limit: 0.12, e) } else if big < 0 { q = mix(q, blur(q, long * 0.009, e), -big * 0.8, e) }
            if tex > 0 { q = detail(q, long * 0.0017, tex * 1.2, e) } else if tex < 0 { q = mix(q, blur(q, long * 0.0013, e), -tex * 0.85, e) }
            if sha > 0 {
                let rad = max(0.5, CGFloat(0.6 + Double(r["RADIUS", 25]) / 100 * 2.4) * long / 4000)
                let s = detail(q, rad, sha * 1.7, e)
                let m = CGFloat(r["MASKING"]) / 100
                if m > 0 {                                                      // only where there are edges
                    let row = CIVector(x: m, y: 0, z: 0, w: 0), rest = 1 - m
                    let edges = blur(q, long * 0.0008, e).clampedToExtent().applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 7.0])
                        .applyingFilter("CIMaximumComponent", parameters: [:])
                        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(long * 0.0015)]).cropped(to: e)
                        .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row, "inputGVector": row, "inputBVector": row,
                                                                     "inputBiasVector": CIVector(x: rest, y: rest, z: rest, w: 0)])
                    q = s.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: q, kCIInputMaskImageKey: edges]).cropped(to: e)
                } else { q = s }
            }
            p = linear(q)
        }

        if let frame { p = masked(p.cropped(to: e), r, frame, person, fine: fine) }

        // the camera's own things, in the camera's order: filter on the lens, film, effect
        if r.mist > 0 { p = mix(p, Mist.apply(p.cropped(to: e), level: r.mist), Double(r["FILA", 100]) / 100, e) }
        if let id = r.look, let l = looks.first(where: { $0.id == id }), l.data != nil { p = mix(p, l.apply(p), Double(r["LOOKA", 100]) / 100, e) }
        if r.fx > 0 { p = mix(p, CameraModel.applyFX(p.cropped(to: e), level: r.fx), Double(r["FXA", 100]) / 100, e) }

        let vig = CGFloat(ease(Double(r["VIGNETTE"]) / 100))
        if vig != 0 { p = vignette(p, vig, CGFloat(r["VIGS"]) / 100, CGFloat(r["VIGF"]) / 100, CGFloat(r["VIGR"]) / 100, e) }
        let gr = CGFloat(r["GRAIN"]) / 100
        if gr > 0 { p = grain(p, gr, CGFloat(r["GRAIN SIZE", 30]) / 100, e) }
        if r.isCircle { p = CircleMask.apply(p.cropped(to: e), background: 0) }
        return p.cropped(to: e)
    }

    // MARK: tools

    private static func gamma(_ i: CIImage) -> CIImage { i.applyingFilter("CILinearToSRGBToneCurve") }
    private static func linear(_ i: CIImage) -> CIImage { i.applyingFilter("CISRGBToneCurveToLinear") }

    private static func blur(_ i: CIImage, _ r: CGFloat, _ e: CGRect) -> CIImage {
        i.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(max(0.3, r))]).cropped(to: e)
    }

    private static func crisp(_ i: CIImage, _ r: CGFloat, _ a: Double, _ e: CGRect) -> CIImage {
        i.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: Double(max(0.3, r)), kCIInputIntensityKey: a]).cropped(to: e)
    }

    /// Detail that only changes brightness (no coloured fringes), as Safelight PC: q + amount × (brightness of q − brightness of blur).
    /// limit > 0 holds back the big steps (strong edges) so CLARITY leaves no glow around them: d / (1 + |d| / limit).
    private static let detailKernel = CIColorKernel(source: """
        kernel vec4 osmkDetail(__sample q, __sample b, float a, float lim) {
            float d = dot(q.rgb - b.rgb, vec3(0.2126, 0.7152, 0.0722));
            if (lim > 0.0) d = d / (1.0 + abs(d) / lim);
            return vec4(q.rgb + a * d, q.a);
        }
        """)

    private static func detail(_ i: CIImage, _ r: CGFloat, _ a: Double, limit: Double = 0, _ e: CGRect) -> CIImage {
        guard let k = detailKernel else { return crisp(i, r, a, e) }
        let b = blur(i, r, e)
        return k.apply(extent: e, arguments: [i, b, a, limit])?.cropped(to: e) ?? crisp(i, r, a, e)
    }

    private static func mix(_ a: CIImage, _ b: CIImage, _ t: Double, _ e: CGRect) -> CIImage {
        if t >= 0.999 { return b.cropped(to: e) }
        if t <= 0.001 { return a }
        return a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: t]).cropped(to: e)
    }

    /// The same vignette as Safelight PC: v how deep (− dark, + light); size − thicker band / + starts further out;
    /// feather − hard / + very soft; shape − round, 0 follows the photo, + towards a rounded rectangle.
    /// Mixed in display (sRGB) values like the PC does, so both look the same.
    private static func vignette(_ i: CIImage, _ v: CGFloat, _ size: CGFloat, _ feather: CGFloat, _ shape: CGFloat, _ e: CGRect) -> CIImage {
        // the mask at a small size (it only changes slowly), then stretched over the picture
        let long: CGFloat = 640
        let mw = max(8, Int((e.width >= e.height ? long : long * e.width / e.height).rounded()))
        let mh = max(8, Int((e.width >= e.height ? long * e.height / e.width : long).rounded()))
        let Wf = Float(e.width), Hf = Float(e.height)
        let half = (Wf * Wf + Hf * Hf).squareRoot() / 2
        let a = Float(min(1, abs(v))) * (v < 0 ? 0.92 : 0.8)
        var k = (Wf / Hf).squareRoot(); let round = Float(max(0, min(1, -shape)))
        k = k + (1 - k) * round
        var sx = k.squareRoot(), sy = 1 / k.squareRoot()
        let pw = 2 + Float(max(0, shape)) * 6
        var start = half * max(0.02, min(0.9, 0.38 + Float(size) * 0.3))
        var width = half * 0.68 * (feather >= 0 ? 1 + Float(feather) * 0.9 : 1 + Float(feather) * 0.88)
        width = max(half * 0.03, width)
        if pw > 2.01 {
            sx = Wf / 2; sy = Hf / 2
            start = max(0.05, min(0.98, 0.55 + Float(size) * 0.35)); width = max(0.02, 0.5 * (feather >= 0 ? 1 + Float(feather) * 0.9 : 1 + Float(feather) * 0.88))
        }
        var px = [UInt8](repeating: 0, count: mw * mh)
        for yy in 0..<mh {
            let y = (Float(yy) + 0.5) / Float(mh) * Hf
            for xx in 0..<mw {
                let x = (Float(xx) + 0.5) / Float(mw) * Wf
                let dx = (x - Wf / 2) / sx, dy = (y - Hf / 2) / sy
                let d = pw > 2.01 ? powf(powf(abs(dx), pw) + powf(abs(dy), pw), 1 / pw) : (dx * dx + dy * dy).squareRoot()
                let t = max(0, min(1, (d - start) / width)) * a
                px[yy * mw + xx] = UInt8(max(0, min(255, (t * 255).rounded())))
            }
        }
        guard let prov = CGDataProvider(data: Data(px) as CFData),
              let cgm = CGImage(width: mw, height: mh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mw, space: CGColorSpaceCreateDeviceGray(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: prov, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return i }
        // rows were filled top first; CoreImage puts row 0 at the top of a CGImage too, so no flip is needed
        let mask = CIImage(cgImage: cgm)
            .transformed(by: CGAffineTransform(scaleX: e.width / CGFloat(mw), y: e.height / CGFloat(mh)).concatenating(CGAffineTransform(translationX: e.minX, y: e.minY)))
            .clampedToExtent().cropped(to: e)
        let c: CGFloat = v < 0 ? 0 : 1
        let solid = CIImage(color: CIColor(red: c, green: c, blue: c)).cropped(to: e)
        let mixed = solid.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: gamma(i), kCIInputMaskImageKey: mask])
        return linear(mixed).cropped(to: e)
    }

    private static func grain(_ i: CIImage, _ a: CGFloat, _ size: CGFloat, _ e: CGRect) -> CIImage {
        guard let field = CIFilter(name: "CIRandomGenerator")?.outputImage else { return i }
        let cell = max(e.width, e.height) / 2600 * (1 + size * 2.4)
        let area = e.insetBy(dx: -4, dy: -4)
        let amount = a * 0.7, row = CIVector(x: amount, y: 0, z: 0, w: 0), mid = 0.5 - amount / 2
        let grey = field.transformed(by: CGAffineTransform(scaleX: max(0.6, cell), y: max(0.6, cell))).cropped(to: area).settingAlphaOne(in: area)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row, "inputGVector": row, "inputBVector": row,
                                                         "inputBiasVector": CIVector(x: mid, y: mid, z: mid, w: 0)])
        return linear(grey.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: gamma(i)]).cropped(to: e))
    }
}
