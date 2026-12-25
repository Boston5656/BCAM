import CoreGraphics
import Foundation

// Port of Safelight PC's Engine.cs: the same colour maths as the iPhone EDIT page (EditCore.c / MaskCore.c, linked straight in).

enum Core {
    static let Count = Int(EC_COUNT)

    static func CurveFree(_ xy: [Float], _ x: Float) -> Float { bc_edit_curve_free(xy, x) }
    /// The tone curve through its five points, exactly as on the phone.
    static func Curve(_ p: [Float], _ x: Float) -> Float { bc_edit_curve(p, x) }

    static func Cube(_ v: [Float], _ n: Int) -> [Float] {
        var o = [Float](repeating: 0, count: n * n * n * 4)
        var vv = v
        if vv.count < Count { vv += [Float](repeating: 0, count: Count - vv.count) }
        bc_edit_cube(vv, Int32(n), &o)
        return o
    }
}

/// A .cube LUT (same files as the phone).
final class Look {
    var Name = ""
    var N = 0
    var Data: [Float] = []          // r fastest, 3 floats

    static func Load(_ path: String) -> Look? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var n = 0, list: [Float] = []
        var lo: [Float] = [0, 0, 0], hi: [Float] = [1, 1, 1]
        list.reserveCapacity(65 * 65 * 65 * 3)
        text.enumerateLines { raw, _ in
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("#") { return }
            let p = l.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let f = p.first else { return }
            if f == "LUT_3D_SIZE", p.count > 1 { n = Int(p[1]) ?? 0; return }
            if f == "DOMAIN_MIN", p.count > 3 { for i in 0..<3 { lo[i] = Float(p[i + 1]) ?? 0 }; return }
            if f == "DOMAIN_MAX", p.count > 3 { for i in 0..<3 { hi[i] = Float(p[i + 1]) ?? 1 }; return }
            if p.count >= 3, let c = f.first, c.isNumber || c == "-" || c == "." {
                for i in 0..<3 { list.append(((Float(p[i]) ?? 0) - lo[i]) / (hi[i] - lo[i])) }
            }
        }
        if n < 2 || list.count < n * n * n * 3 { return nil }
        let l = Look(); l.Name = Pretty(((path as NSString).lastPathComponent as NSString).deletingPathExtension); l.N = n; l.Data = list
        return l
    }

    static let names: [String: String] = [
        "GR_Positive": "OSMK•G POSI", "GR_Negative": "OSMK•G NEX", "GR_HighContrast_BW": "OSMK•G HC MONO", "GR_Night": "OSMK•G NIGHT", "PT_Red": "OSMK•PT RED", "PT_Green": "OSMK•PT GREEN", "PT_Blue": "OSMK•PT BLUE", "PT_Yellow": "OSMK•PT YELLOW",
        "HS_Natural": "OSMK•H NATURAL", "HS_Portrait": "OSMK•H PORTRAIT", "HS_Deep": "OSMK•H DEEP", "HS_Mono": "OSMK•H MONO",
        "DK_Film": "OSMK•DK FILM", "JP_Clear": "OSMK•JP CLEAR", "JP_Moss": "OSMK•JP MOSS", "JP_Nex": "OSMK•JP NEX", "JP_Toy": "OSMK•JP TOY", "JP_Win": "OSMK•JP WIN", "JP_Sepia": "OSMK•JP SEPIA", "JP_Koyo": "OSMK•JP KOYO", "8BIT_GameBoy": "TOYBOY", "8BIT_Color": "TOY 8BIT", "16BIT_Color": "TOY 16BIT",
    ]
    static func Pretty(_ f: String) -> String { names[f] ?? f.replacingOccurrences(of: "_", with: " ").uppercased() }

    /// Trilinear sample of a cube with `step` floats per point.
    @inline(__always) static func Tri(_ d: UnsafePointer<Float>, _ step: Int, _ n: Int, _ r: Float, _ g: Float, _ b: Float, _ o: inout (Float, Float, Float)) {
        let fr = min(max(r, 0), 1) * Float(n - 1), fg = min(max(g, 0), 1) * Float(n - 1), fb = min(max(b, 0), 1) * Float(n - 1)
        let r0 = min(Int(fr), n - 2), g0 = min(Int(fg), n - 2), b0 = min(Int(fb), n - 2)
        let tr = fr - Float(r0), tg = fg - Float(g0), tb = fb - Float(b0)
        let i000 = ((b0 * n + g0) * n + r0) * step, dr = step, dg = n * step, db = n * n * step
        func ch(_ c: Int) -> Float {
            let i = i000 + c
            let c00 = d[i] * (1 - tr) + d[i + dr] * tr
            let c10 = d[i + dg] * (1 - tr) + d[i + dg + dr] * tr
            let c01 = d[i + db] * (1 - tr) + d[i + db + dr] * tr
            let c11 = d[i + db + dg] * (1 - tr) + d[i + db + dg + dr] * tr
            return (c00 * (1 - tg) + c10 * tg) * (1 - tb) + (c01 * (1 - tg) + c11 * tg) * tb
        }
        o = (ch(0), ch(1), ch(2))
    }
}

/// A local adjustment, as on the phone: where (shape) and what (its own sliders).
final class Mask: Codable {
    /// Kinds as on the phone: 0 LINEAR · 1 RADIAL · 2 CONE · 3 BRUSH · 5 BAND · 6 LASSO (4 PERSON is phone only).
    static func Name(_ t: Int) -> String { switch t { case 0: return "LINEAR"; case 1: return "RADIAL"; case 2: return "CONE"; case 3: return "BRUSH"; case 5: return "BAND"; case 6: return "LASSO"; default: return "MASK" } }
    static let Shown = [0, 1, 5, 2, 3, 6]
    static let Ops = ["OWN", "ADD", "SUBTRACT", "INTERSECT"]
    var `Type` = 0
    // lengths are parts of the picture's height; U = x / height, V = y / height (finished picture)
    var U = 0.5, V = 0.5, A = 0.0, Rx = 0.22, Ry = 0.22, S = 26.0, Reach = 0.6, R = 0.06
    var Edge = 50, Amt = 100
    var Inv = false
    var Ex = 0, Fo = 0, Rd = 0, Op = 0                    // EXPAND, FALLOFF, ROUND (RADIAL), how it joins the mask before it
    var Rg = 0, Rl = 50, Rhi = 100, Rs = 30, Rh = 30, Rw = 30   // RANGE: 0 off · 1 LUM · 2 COLOR; low, high, soft, hue, width
    static let Ranges = ["OFF", "LUM", "COLOR"]
    var Pts: [[Double]] = []        // brush strokes / the lasso ring: u, v, u, v …
    var Set: [String: Int] = [:]

    init() {}

    func RangeParams() -> [Float] { [Float(Rg), Float(Rl) / 100, Float(Rhi) / 100, Float(Rs) / 100, Float(Rh), Float(Rw) / 100] }
    /// RANGE: the mask only where the picture has that brightness or colour (the phone's C).
    func Range(_ bgra: [UInt8], _ w: Int, _ h: Int, _ mask: inout [UInt8]) { if Rg == 0 { return }; bc_range_apply(bgra, Int32(w), Int32(h), RangeParams(), &mask) }

    subscript(_ k: String, _ d: Int) -> Int {
        get {
            switch k {
            case "EDGE": return Edge; case "AMT": return Amt; case "SIZE": return Int((R * 500).rounded()); case "EXPAND": return Ex; case "FALLOFF": return Fo; case "ROUND": return Rd
            case "RLOW": return Rl; case "RHIGH": return Rhi; case "RSOFT": return Rs; case "RHUE": return Rh; case "RWIDTH": return Rw
            default: return Set[k] ?? d
            }
        }
        set {
            switch k {
            case "EDGE": Edge = newValue; case "AMT": Amt = newValue; case "SIZE": R = Double(newValue) / 500
            case "EXPAND": Ex = newValue; case "FALLOFF": Fo = newValue; case "ROUND": Rd = newValue
            case "RLOW": Rl = newValue; case "RHIGH": Rhi = newValue; case "RSOFT": Rs = newValue; case "RHUE": Rh = newValue; case "RWIDTH": Rw = newValue
            default: if newValue == d { Set.removeValue(forKey: k) } else { Set[k] = newValue }
            }
        }
    }
    /// It has a shape at all.
    var Shaped: Bool { Amt > 0 && (Type != 3 || !Pts.isEmpty) && (Type != 6 || (!Pts.isEmpty && Pts[0].count >= 6)) }
    var Works: Bool { Shaped && !Set.isEmpty }
    func Copy() -> Mask {
        let m = Mask()
        m.Type = Type; m.U = U; m.V = V; m.A = A; m.Rx = Rx; m.Ry = Ry; m.S = S; m.Reach = Reach; m.R = R; m.Edge = Edge; m.Amt = Amt; m.Inv = Inv
        m.Ex = Ex; m.Fo = Fo; m.Rd = Rd; m.Op = Op; m.Rg = Rg; m.Rl = Rl; m.Rhi = Rhi; m.Rs = Rs; m.Rh = Rh; m.Rw = Rw; m.Pts = Pts; m.Set = Set
        return m
    }

    /// LASSO: its middle (where the move knob sits).
    func Centre() {
        guard Type == 6, !Pts.isEmpty, Pts[0].count >= 2 else { return }
        var su = 0.0, sv = 0.0, n = 0.0
        var i = 0
        while i + 1 < Pts[0].count { su += Pts[0][i]; sv += Pts[0][i + 1]; n += 1; i += 2 }
        U = su / n; V = sv / n
    }

    /// SNAP (no AI): the path along the strongest edges between two points of a grey picture. Pixels, start to end.
    static func Snap(_ grey: [UInt8], _ w: Int, _ h: Int, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> [(x: Int, y: Int)] {
        var o = [Int32](repeating: 0, count: 1200)
        let n = Int(bc_snap(grey, Int32(w), Int32(h), Int32(x0), Int32(y0), Int32(x1), Int32(y1), &o, 600))
        return (0..<max(0, n)).map { (Int(o[$0 * 2]), Int(o[$0 * 2 + 1])) }
    }

    /// The numbers the C core takes (MaskCore.h), the same as the phone's.
    func Params(_ amount: Float) -> [Float] {
        let k = Float.pi / 180
        return [Float(Type), Float(U), Float(V), Float(A) * k, Float(Rx), Float(Ry), Float(S) * k, Float(Type == 3 ? R : Reach), Float(Edge) / 100, amount, Inv ? 1 : 0,
                Float(Ex) / 100, Float(Fo) / 100, Float(Rd) / 100]
    }
    func Flat() -> [Float] {
        var o: [Float] = []
        let rings = Type == 6 ? Array(Pts.prefix(1)) : Pts
        for st in rings { var i = 0; while i + 1 < st.count { o.append(Float(st[i])); o.append(Float(st[i + 1])); o.append(i == 0 ? 1 : 0); i += 2 } }
        if o.isEmpty { o = [0, 0, 1] }
        return o
    }

    /// The mask as bytes for a picture w × h (strength × AMOUNT, inverted if asked), by the phone's C (MaskCore.c).
    func Picture(_ w: Int, _ h: Int, _ amount: Float = -1) -> [UInt8] {
        var o = [UInt8](repeating: 0, count: w * h)
        let p = Params(amount < 0 ? min(max(Float(Amt) / 100, 0), 1) : amount), pts = Flat(), n = Int32(Type == 3 || Type == 6 ? pts.count / 3 : 0)
        let t: [Float] = [1 / Float(h), 0, 0, 1 / Float(h), 0, 0]
        let bands = max(1, min(h, 12))
        o.withUnsafeMutableBufferPointer { ob in
            let base = ob.baseAddress!
            DispatchQueue.concurrentPerform(iterations: bands) { i in bc_mask(p, pts, n, t, Int32(w), Int32(h * i / bands), Int32(h * (i + 1) / bands), base) }
        }
        return o
    }
}

/// Everything done to one photo, with the same keys as the iPhone's EditRecipe.
final class Recipe: Codable {
    var V: [String: Int] = [:]
    var Look = -1
    var Mist = 0
    var Fx = 0
    var Mark = 0
    var Ratio = 0
    var Rot = 0
    var Flip = false
    var Cx = 0.5
    var Cy = 0.5
    var Size = 1.0
    var Fw = -1.0           // FREE frame: part of the width and height (-1 = one of the ratios)
    var Fh = -1.0
    var Lock = false
    var Masks: [Mask] = []

    init() {}

    static let Defaults: [String: Int] = ["BLEND": 50, "RADIUS": 25, "GRAIN SIZE": 30, "LOOKA": 100, "FILA": 100, "FXA": 100, "MKS": 50]
    static func Def(_ k: String) -> Int { Defaults[k] ?? 0 }

    subscript(_ k: String) -> Int {
        get {
            if k.hasPrefix("@") { let (i, q) = Recipe.Part(k); return i >= 0 && i < Masks.count ? Masks[i][q, Recipe.MaskDef(q)] : Recipe.MaskDef(q) }
            return V[k] ?? Recipe.Def(k)
        }
        set {
            if k.hasPrefix("@") { let (i, q) = Recipe.Part(k); if i >= 0 && i < Masks.count { Masks[i][q, Recipe.MaskDef(q)] = newValue }; return }
            if newValue == Recipe.Def(k) { V.removeValue(forKey: k) } else { V[k] = newValue }
        }
    }
    // free curve: up to 16 points per channel, kept as mFXk / mFYk (0…1000), as on the phone
    func IsFree(_ m: Int) -> Bool { V["\(m)FX0"] != nil }
    func FreePoints(_ m: Int) -> [CGPoint] {
        var o: [CGPoint] = []
        for k in 0..<16 { if let x = V["\(m)FX\(k)"] { o.append(CGPoint(x: CGFloat(x) / 1000, y: CGFloat(V["\(m)FY\(k)"] ?? x) / 1000)) } }
        return o.sorted { $0.x < $1.x }
    }
    func SetFree(_ m: Int, _ pts: [CGPoint]) {
        for k in 0..<16 { V.removeValue(forKey: "\(m)FX\(k)"); V.removeValue(forKey: "\(m)FY\(k)") }
        for (i, p) in pts.sorted(by: { $0.x < $1.x }).prefix(16).enumerated() {
            V["\(m)FX\(i)"] = Int((min(max(p.x, 0), 1) * 1000).rounded()); V["\(m)FY\(i)"] = Int((min(max(p.y, 0), 1) * 1000).rounded())
        }
    }
    func FreeInput(_ m: Int) -> [Float] {
        var o = [Float](repeating: -1, count: 32)
        for (k, p) in FreePoints(m).prefix(16).enumerated() { o[k * 2] = Float(p.x); o[k * 2 + 1] = Float(p.y) }
        return o
    }
    static func MaskDef(_ q: String) -> Int { switch q { case "EDGE": return 50; case "AMT": return 100; case "SIZE": return 30; default: return 0 } }
    static func Part(_ k: String) -> (Int, String) {
        let p = k.dropFirst().split(separator: ":", maxSplits: 1)
        if p.count == 2, let i = Int(p[0]) { return (i, String(p[1])) }
        return (-1, "")
    }

    func Copy() -> Recipe {
        let r = Recipe()
        r.V = V; r.Look = Look; r.Mist = Mist; r.Fx = Fx; r.Mark = Mark; r.Ratio = Ratio; r.Rot = Rot; r.Flip = Flip
        r.Cx = Cx; r.Cy = Cy; r.Size = Size; r.Fw = Fw; r.Fh = Fh; r.Lock = Lock; r.Masks = Masks.map { $0.Copy() }
        return r
    }
    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }()
    var Json: String { (try? Recipe.encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    func Same(_ o: Recipe?) -> Bool { o != nil && o!.Json == Json }
    var Empty: Bool { Json == Recipe().Json }
    var Circle: Bool { Fw < 0 && Ratio == Engine.Ratios.count - 1 }
    var Cropped: Bool { Fw >= 0 ? Fw < 0.999 || Fh < 0.999 : Ratio > 0 || Size < 0.999 }
    var Geometry: Bool { Cropped || Rot != 0 || Flip || self["ANG"] != 0 }

    /// Crop frame in a picture of the given size, top-left based (the phone's own maths).
    func Frame(_ W: CGFloat, _ H: CGFloat) -> CGRect {
        if W <= 0 || H <= 0 { return .zero }
        let a = Double(W / H), want = Ratio == 0 ? a : Engine.Ratios[min(Ratio, Engine.Ratios.count - 1)].1
        var w = 1.0, h = 1.0
        if want > a { h = a / want } else { w = want / a }
        if Fw >= 0 { w = min(max(Fw, 0.03), 1); h = min(max(Fh, 0.03), 1) }
        else { let k = min(max(Size, 0.08), 1); w *= k; h *= k }
        let x = min(max(Cx, w / 2), 1 - w / 2), y = min(max(Cy, h / 2), 1 - h / 2)
        return CGRect(x: CGFloat((x - w / 2)) * W, y: CGFloat((y - h / 2)) * H, width: CGFloat(w) * W, height: CGFloat(h) * H)
    }

    /// Puts the frame there (same kind of frame as now).
    func Place(_ f: CGRect, _ W: CGFloat, _ H: CGFloat) {
        Cx = Double((f.minX + f.width / 2) / W); Cy = Double((f.minY + f.height / 2) / H)
        if Fw >= 0 { Fw = Double(f.width / W); Fh = Double(f.height / H); return }
        let one = Copy(); one.Size = 1
        Size = min(max(Double(f.width / max(1, one.Frame(W, H).width)), 0.08), 1)
    }

    func Loosen(_ W: CGFloat, _ H: CGFloat, _ lk: Bool) {
        let f = Frame(W, H)
        Fw = Double(f.width / W); Fh = Double(f.height / H); Cx = Double((f.minX + f.width / 2) / W); Cy = Double((f.minY + f.height / 2) / H)
        Ratio = 0; Size = 1; Lock = lk
    }
    func SquareUp() { Ratio = 0; Size = 1; Cx = 0.5; Cy = 0.5; Fw = -1; Fh = -1; Lock = false }
    var ShapeHeld: Bool { Fw < 0 || Lock }
    func Turn() { Rot = (Rot + (Flip ? 3 : 1)) % 4; let x = Cx; Cx = 1 - Cy; Cy = x; (Fw, Fh) = (Fh, Fw) }
    func Mirror() { Flip = !Flip; Cx = 1 - Cx }

    /// The look without what belongs to one picture (presets, COPY).
    func Style() -> Recipe {
        let r = Copy(); r.SquareUp(); r.Rot = 0; r.Flip = false; r.V.removeValue(forKey: "ANG"); r.Masks = []
        return r
    }
    /// Puts a look on, keeping this picture's own frame and masks.
    func Wear(_ s: Recipe) -> Recipe {
        let r = s.Copy()
        r.Ratio = Ratio; r.Rot = Rot; r.Flip = Flip; r.Cx = Cx; r.Cy = Cy; r.Size = Size; r.Fw = Fw; r.Fh = Fh; r.Lock = Lock
        r.Masks = Masks.map { $0.Copy() }
        if let a = V["ANG"] { r.V["ANG"] = a } else { r.V.removeValue(forKey: "ANG") }
        return r
    }
}

/// One slider, as on the phone.
final class Param {
    let Name: String, Key: String, Lo: Int, Hi: Int, Div: Int, Hue: Int
    init(_ name: String, _ key: String? = nil, _ lo: Int = -100, _ hi: Int = 100, _ div: Int = 1, hue: Int = -1) { Name = name; Key = key ?? name; Lo = lo; Hi = hi; Div = div; Hue = hue }
    convenience init(_ name: String, lo: Int, hi: Int = 100) { self.init(name, nil, lo, hi) }
}

enum Engine {
    static let N = 33
    static let Points = ["BLACK", "SHADOW", "MID", "LIGHT", "WHITE"]
    static let Hues = ["RED", "ORANGE", "YELLOW", "GREEN", "AQUA", "BLUE", "PURPLE", "MAGENTA"]
    static let MistNames = ["OFF", "BLACK 1/8", "BLACK 1/4", "BLACK 1/2", "WHITE 1/8", "WHITE 1/4", "WHITE 1/2", "CHROMIUM 1/8", "CHROMIUM 1/4", "CHROMIUM 1/2"]
    static let FxNames = ["OFF", "8BIT", "16BIT", "VHS", "COMPACT", "FILM"]
    static let MarkNames = ["OFF", "BLACK", "BLK FRAME", "STEEL", "STL FRAME"]
    static let Ratios: [(String, Double)] = [("ORIGINAL", 0), ("1:1", 1), ("5:4", 1.25), ("4:3", 4 / 3.0), ("3:2", 1.5), ("16:10", 1.6), ("16:9", 16 / 9.0),
        ("1.85:1", 1.85), ("21:9", 21 / 9.0), ("2.39:1", 2.39), ("4:5", 0.8), ("3:4", 0.75), ("2:3", 2 / 3.0), ("9:16", 9 / 16.0), ("CIRCLE", 1)]

    /// The phone's tool groups, in the phone's order.
    static let Groups = ["LIGHTING", "CURVE", "COLOR", "GRADING", "DETAIL", "EFFECTS", "TONE FX", "STYLE", "MASK", "CROP", "WATERMARK", "SAVE"]
    static func Modes(_ g: String) -> [String] {
        switch g {
        case "CURVE": return ["RGB", "RED", "GREEN", "BLUE"]
        case "COLOR": return ["HUE", "SAT", "LUM"]
        case "GRADING": return ["SHADOW", "MID", "HIGH"]
        default: return []
        }
    }
    static func Params(_ g: String, _ mode: Int) -> [Param] {
        switch g {
        case "LIGHTING": return [Param("EXPOSURE", "EXP", -100, 100, 20), Param("CONTRAST"), Param("HIGHLIGHT"), Param("LIGHTS"), Param("DARKS"), Param("SHADOW"), Param("WHITES"), Param("BLACKS")]
        case "COLOR": return [Param("TEMP"), Param("TINT"), Param("VIBRANCE"), Param("SATURATION")] + Hues.enumerated().map { Param($0.element, "\(mode)X\($0.element)", hue: $0.offset) }
        case "CURVE": return Points.map { Param($0, "\(mode)C\($0)") }
        case "GRADING": return [Param("HUE", "\(mode)GH", 0, 360), Param("AMOUNT", "\(mode)GS", 0, 100), Param("LUM", "\(mode)GL"), Param("BLEND", "BLEND", 0, 100), Param("BALANCE")]
        case "DETAIL": return [Param("SHARPEN", lo: 0), Param("RADIUS", lo: 0), Param("MASKING", lo: 0), Param("NOISE", lo: 0), Param("COLOR NR", lo: 0)]
        case "EFFECTS": return [Param("TEXTURE"), Param("CLARITY"), Param("DEHAZE"), Param("VIGNETTE"), Param("VIG SIZE", "VIGS"), Param("VIG FEATHER", "VIGF"), Param("VIG SHAPE", "VIGR"), Param("GRAIN", lo: 0), Param("GRAIN SIZE", lo: 0)]
        case "TONE FX": return [Param("FILTER", "FILA", 0, 100), Param("LUT", "LOOKA", 0, 100)]
        case "STYLE": return [Param("AMOUNT", "FXA", 0, 100)]
        case "CROP": return [Param("ANGLE", "ANG", -450, 450, 10)]
        case "WATERMARK": return [Param("SIZE", "MKS", 0, 100)]
        default: return []
        }
    }

    static func CubeInput(_ r: Recipe) -> [Float] {
        var o: [Float] = []
        for k in ["CONTRAST", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "VIBRANCE", "SATURATION", "DEHAZE"] { o.append(Float(r[k])) }
        for m in 0..<4 { for p in Points { o.append(Float(r["\(m)C\(p)"])) } }
        for m in 0..<3 { for c in Hues { o.append(Float(r["\(m)X\(c)"])) } }
        for z in 0..<3 { o.append(Float(r["\(z)GH"])); o.append(Float(r["\(z)GS"])); o.append(Float(r["\(z)GL"])) }
        o.append(Float(r["BLEND"])); o.append(Float(r["BALANCE"]))
        for m in 0..<4 { o += r.FreeInput(m) }
        o.append(Float(r["LIGHTS"])); o.append(Float(r["DARKS"]))
        o.append(Float(r["GPRO"]))
        for z in 3...9 { o.append(Float(r["\(z)GH"])); o.append(Float(r["\(z)GS"])); o.append(Float(r["\(z)GL"])) }       // PRO wheels live at 3…9
        return o
    }

    @inline(__always) static func Lin(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
    @inline(__always) static func Gam(_ c0: Float) -> Float { let c = min(max(c0, 0), 1); return c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055 }

    /// White balance and exposure (the phone's matrix, in light), then light / colour / curve / mix / grading.
    static func TableA(_ r: Recipe) -> [Float] {
        let edit = Core.Cube(CubeInput(r), N)
        let t = Double(r["TEMP"]) / 100, n = Double(r["TINT"]) / 100, ev = Double(r["EXP"]) / 20
        let g = [pow(2, t * 0.45 + n * 0.12), pow(2, -n * 0.32), pow(2, -t * 0.6 + n * 0.12)]
        let y = 0.2126 * g[0] + 0.7152 * g[1] + 0.0722 * g[2], k = pow(2, ev) / y
        let gr = Float(g[0] * k), gg = Float(g[1] * k), gb = Float(g[2] * k)
        var o = [Float](repeating: 0, count: N * N * N * 3)
        edit.withUnsafeBufferPointer { e in
            var a: (Float, Float, Float) = (0, 0, 0)
            var i = 0
            for z in 0..<N { for yy in 0..<N { for x in 0..<N {
                Look.Tri(e.baseAddress!, 4, N, Gam(Lin(Float(x) / Float(N - 1)) * gr), Gam(Lin(Float(yy) / Float(N - 1)) * gg), Gam(Lin(Float(z) / Float(N - 1)) * gb), &a)
                o[i] = a.0; o[i + 1] = a.1; o[i + 2] = a.2; i += 3
            } } }
        }
        return o
    }

    /// The LUT, mixed by its amount.
    static func TableB(_ l: Look, _ amount: Float) -> [Float] {
        var o = [Float](repeating: 0, count: N * N * N * 3)
        l.Data.withUnsafeBufferPointer { d in
            var a: (Float, Float, Float) = (0, 0, 0)
            var i = 0
            for z in 0..<N { for y in 0..<N { for x in 0..<N {
                let R = Float(x) / Float(N - 1), G = Float(y) / Float(N - 1), B = Float(z) / Float(N - 1)
                Look.Tri(d.baseAddress!, 3, l.N, R, G, B, &a)
                o[i] = R + (a.0 - R) * amount; o[i + 1] = G + (a.1 - G) * amount; o[i + 2] = B + (a.2 - B) * amount; i += 3
            } } }
        }
        return o
    }

    static func Table(_ p: Pix, _ t: [Float]) {
        let w = p.W, h = p.H
        t.withUnsafeBufferPointer { tb in
            let T = tb.baseAddress!
            p.D.withUnsafeMutableBufferPointer { db in
                let D = db.baseAddress!
                parallelRows(h) { y in
                    var o: (Float, Float, Float) = (0, 0, 0)
                    var i = y * w * 4
                    let e = i + w * 4
                    while i < e {
                        Look.Tri(T, 3, N, Float(D[i + 2]) / 255, Float(D[i + 1]) / 255, Float(D[i]) / 255, &o)
                        D[i + 2] = B8(o.0); D[i + 1] = B8(o.1); D[i] = B8(o.2); D[i + 3] = 255
                        i += 4
                    }
                }
            }
        }
    }

    @inline(__always) static func B8(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255 + 0.5) }

    /// Box blur, three times (close to a gaussian).
    static func Blur(_ s: Pix, _ r0: Int) -> Pix {
        let r = max(1, r0)
        let a = s.clone(), b = Pix(s.W, s.H)
        for _ in 0..<3 { Box(a, b, r, true); Box(b, a, r, false) }
        return a
    }

    static func Box(_ s: Pix, _ d: Pix, _ r: Int, _ horizontal: Bool) {
        let w = s.W, h = s.H, lines = horizontal ? h : w, len = horizontal ? w : h, step = horizontal ? 4 : w * 4
        s.D.withUnsafeBufferPointer { sb in
            let S = sb.baseAddress!
            d.D.withUnsafeMutableBufferPointer { db in
                let Dd = db.baseAddress!
                DispatchQueue.concurrentPerform(iterations: lines) { l in
                    let start = horizontal ? l * w * 4 : l * 4
                    for c in 0..<3 {
                        var sum = 0
                        let n = 2 * r + 1
                        for k in -r...r { sum += Int(S[start + min(max(k, 0), len - 1) * step + c]) }
                        for i in 0..<len {
                            Dd[start + i * step + c] = UInt8(sum / n)
                            sum += Int(S[start + min(i + r + 1, len - 1) * step + c]) - Int(S[start + max(i - r, 0) * step + c])
                        }
                    }
                    for i in 0..<len { Dd[start + i * step + 3] = 255 }
                }
            }
        }
    }

    /// a + (b − a)·t, per pixel.
    static func Mix(_ a: Pix, _ b: Pix, _ t: Float) {
        if t <= 0.001 { return }
        let w = a.W
        b.D.withUnsafeBufferPointer { bb in
            let B = bb.baseAddress!
            a.D.withUnsafeMutableBufferPointer { ab in
                let A = ab.baseAddress!
                parallelRows(a.H) { y in
                    for i in (y * w * 4)..<((y + 1) * w * 4) { A[i] = UInt8(min(max(Float(A[i]) + (Float(B[i]) - Float(A[i])) * t + 0.5, 0), 255)) }
                }
            }
        }
    }

    /// Detail that only changes brightness (no coloured fringes), as on the phone: + amount × (brightness − brightness of the blur).
    /// limit > 0 (0…1) holds back the big steps (strong edges) so CLARITY leaves no glow around them: d / (1 + |d| / limit).
    static func Crisp(_ a: Pix, _ r: Int, _ amount: Float, _ weight: Pix? = nil, _ limit: Float = 0) {
        let bl = Blur(a, r)
        if amount < 0 { Mix(a, bl, -amount * 0.85); return }
        let w = a.W, lim = limit * 255
        let Wd = weight?.D
        bl.D.withUnsafeBufferPointer { bb in
            let B = bb.baseAddress!
            a.D.withUnsafeMutableBufferPointer { ab in
                let A = ab.baseAddress!
                parallelRows(a.H) { y in
                    var i = y * w * 4
                    let e = i + w * 4
                    while i < e {
                        let k = amount * (Wd == nil ? 1 : Float(Wd![i]) / 255)
                        var d = (Float(A[i + 2]) - Float(B[i + 2])) * 0.2126 + (Float(A[i + 1]) - Float(B[i + 1])) * 0.7152 + (Float(A[i]) - Float(B[i])) * 0.0722
                        if lim > 0 { d /= 1 + abs(d) / lim }
                        let add = d * k
                        for c in 0..<3 { A[i + c] = UInt8(min(max(Float(A[i + c]) + add + 0.5, 0), 255)) }
                        i += 4
                    }
                }
            }
        }
    }

    /// CLIP view (screen only, as on the phone): where a colour is at its very top it is lit red-orange,
    /// where all three are at the very bottom it is lit blue.
    static func Clip(_ p: Pix) {
        let w = p.W
        p.D.withUnsafeMutableBufferPointer { ab in
            let A = ab.baseAddress!
            parallelRows(p.H) { y in
                var i = y * w * 4
                let e = i + w * 4
                while i < e {
                    if A[i] >= 254 || A[i + 1] >= 254 || A[i + 2] >= 254 { A[i + 2] = 255; A[i + 1] = 64; A[i] = 26 }
                    else if A[i] <= 1 && A[i + 1] <= 1 && A[i + 2] <= 1 { A[i + 2] = 26; A[i + 1] = 102; A[i] = 255 }
                    i += 4
                }
            }
        }
    }

    static func Ease(_ v: Float) -> Float { v == 0 ? 0 : (v < 0 ? -1 : 1) * powf(abs(v), 1.6) }

    /// The whole edit, from an upright picture to the finished one.
    static func Run(_ src: Pix, _ r: Recipe, _ looks: [Look], crop: Bool = true, mark: MarkInfo? = nil) -> Pix {
        var p = Geometry(src, r, crop)
        let L = max(p.W, p.H), w = p.W

        // the sliders are fine at the start and strong only near the end (as on the phone): value^1.6
        let nr = Int((Ease(Float(r["NOISE"]) / 100) * 100).rounded()), cn = Int((Ease(Float(r["COLOR NR"]) / 100) * 100).rounded())
        if nr > 0 { Mix(p, Blur(p, max(1, Int(Double(L) * 0.0009))), Float(nr) / 100 * 0.75) }
        if cn > 0 {
            let soft = Blur(p, max(1, Int(Double(L) * 0.004 * (0.4 + Double(cn) / 100))))
            let t = Float(cn) / 100
            soft.D.withUnsafeBufferPointer { sb in
                let S = sb.baseAddress!
                p.D.withUnsafeMutableBufferPointer { ab in
                    let A = ab.baseAddress!
                    parallelRows(p.H) { y in
                        var i = y * w * 4
                        let e = i + w * 4
                        while i < e {
                            let ya = (Float(A[i + 2]) * 54 + Float(A[i + 1]) * 183 + Float(A[i]) * 19) / 256, ys = (Float(S[i + 2]) * 54 + Float(S[i + 1]) * 183 + Float(S[i]) * 19) / 256
                            for c in 0..<3 { let clean = ya + (Float(S[i + c]) - ys); A[i + c] = UInt8(min(max(Float(A[i + c]) + (clean - Float(A[i + c])) * t + 0.5, 0), 255)) }
                            i += 4
                        }
                    }
                }
            }
        }

        Table(p, TableA(r))

        // detail
        let tex = Ease(Float(r["TEXTURE"]) / 100), cla = Ease(Float(r["CLARITY"]) / 100), sha = Ease(Float(r["SHARPEN"]) / 100), haze = Ease(Float(max(0, r["DEHAZE"])) / 100)
        let big = cla * 0.6 + haze * 0.25
        if big > 0 { Crisp(p, max(2, Int(Double(L) * 0.018)), big * 1.3, nil, 0.12) }
        else if big < 0 { Crisp(p, max(2, Int(Double(L) * 0.009)), big) }
        if tex != 0 { Crisp(p, max(1, Int(Double(L) * 0.0017)), tex * 1.2) }
        if sha > 0 {
            let rad = max(1, Int((0.6 + Double(r["RADIUS"]) / 100 * 2.4) * Double(L) / 4000))
            var weight: Pix? = nil
            let m = Float(r["MASKING"]) / 100
            if m > 0 {
                let soft = Blur(p, max(1, Int(Double(L) * 0.0008)))
                let wt = Pix(p.W, p.H)
                for i in stride(from: 0, to: p.D.count, by: 4) {
                    let edge = abs(Int(p.D[i + 1]) - Int(soft.D[i + 1])) * 7
                    wt.D[i] = UInt8(min(max((1 - m) * 255 + m * Float(min(255, edge)), 0), 255))
                }
                weight = wt
            }
            Crisp(p, rad, sha * 1.7, weight)
        }

        if crop {
            var i = 0
            while i < r.Masks.count {
                // a mask and the ones joined to it (ADD / SUBTRACT / INTERSECT) make one shape, with the first one's sliders
                var j = i + 1
                while j < r.Masks.count && r.Masks[j].Op != 0 { j += 1 }
                let mk = r.Masks[i]
                if mk.Works {
                    var a = mk.Picture(p.W, p.H)
                    mk.Range(p.D, p.W, p.H, &a)
                    for q in (i + 1)..<j {
                        let o = r.Masks[q]
                        if !o.Shaped { continue }
                        var b = o.Picture(p.W, p.H)
                        let op = o.Op
                        o.Range(p.D, p.W, p.H, &b)
                        for x in 0..<a.count { a[x] = op == 1 ? max(a[x], b[x]) : op == 2 ? UInt8(Int(a[x]) * (255 - Int(b[x])) / 255) : min(a[x], b[x]) }
                    }
                    Masked(p, mk, a)
                }
                i = j
            }
        }

        if r.Mist > 0 { let q = p.clone(); if r.Mist >= 7 { Chroma(q, [Float(0.0028), 0.0055, 0.010][min(2, r.Mist - 7)]) } else { MistGlow(q, r.Mist) }; Mix(p, q, Float(r["FILA"]) / 100) }
        if r.Look >= 0 && r.Look < looks.count { Table(p, TableB(looks[r.Look], Float(r["LOOKA"]) / 100)) }
        if r.Fx > 0 { let q = p.clone(); if r.Fx <= 2 { Pixel(q, r.Fx) } else if r.Fx == 5 { Grain(q, 0.5, 0.38) } else { Tape.Run(q, r.Fx == 3) }; Mix(p, q, Float(r["FXA"]) / 100) }

        let vig = Ease(Float(r["VIGNETTE"]) / 100)
        if vig != 0 { Vignette(p, vig, Float(r["VIGS"]) / 100, Float(r["VIGF"]) / 100, Float(r["VIGR"]) / 100) }
        let gr = Float(r["GRAIN"]) / 100
        if gr > 0 { Grain(p, gr, Float(r["GRAIN SIZE"]) / 100) }
        if crop && r.Circle { Circle(p) }
        if crop, let mark, r.Mark > 0 { p = Mark.Render(p, r.Mark, mark, 0.55 + Float(r["MKS"]) / 100 * 0.9, r["MKT"]) }
        return p
    }

    /// One mask: the picture with the mask's own sliders, laid over where the mask is.
    static func Masked(_ p: Pix, _ m: Mask, _ a: [UInt8]) {
        let mr = Recipe()
        for (k, v) in m.Set where k != "BLUR" { mr.V[k] = v }
        var q = p.clone()
        Table(q, TableA(mr))
        let L = max(p.W, p.H)
        let cla = Ease(Float(m.Set["CLARITY"] ?? 0) / 100), sha = Ease(Float(m.Set["SHARPEN"] ?? 0) / 100), bl = Float(m.Set["BLUR"] ?? 0) / 100
        if cla > 0 { Crisp(q, max(2, Int(Double(L) * 0.018)), cla * 0.6 * 1.3, nil, 0.12) }
        else if cla < 0 { Crisp(q, max(2, Int(Double(L) * 0.009)), cla * 0.6) }
        if sha > 0 { Crisp(q, max(1, L / 2000), sha * 1.7) }
        if bl > 0 { q = Blur(q, max(1, Int(Float(L) * 0.014 * bl * (0.4 + 0.6 * bl) / 1.7))) }
        let w = p.W
        q.D.withUnsafeBufferPointer { qb in
            let Q = qb.baseAddress!
            a.withUnsafeBufferPointer { mb in
                let M = mb.baseAddress!
                p.D.withUnsafeMutableBufferPointer { pb in
                    let P = pb.baseAddress!
                    parallelRows(p.H) { y in
                        for x in 0..<w {
                            let t = Int(M[y * w + x]); if t == 0 { continue }
                            let i = (y * w + x) * 4
                            for c in 0..<3 { P[i + c] = UInt8((Int(P[i + c]) * (255 - t) + Int(Q[i + c]) * t + 127) / 255) }
                        }
                    }
                }
            }
        }
    }

    /// Small copy (for the screen while a slider moves).
    static func Shrink(_ s: Pix, _ longest: Int) -> Pix {
        if max(s.W, s.H) <= longest { return s }
        let k = Double(longest) / Double(max(s.W, s.H))
        guard let img = s.cgImage else { return s }
        return Pix.from(img, max(1, Int(Double(s.W) * k)), max(1, Int(Double(s.H) * k)))
    }

    /// CHROMIUM: red spreads out and blue pulls in from the centre, so edges get a rainbow (as on the phone).
    static func Chroma(_ p: Pix, _ k: Float) {
        let s = p.clone(), cx = Float(p.W - 1) / 2, cy = Float(p.H - 1) / 2, W = p.W, H = p.H
        s.D.withUnsafeBufferPointer { sb in
            let S = sb.baseAddress!
            p.D.withUnsafeMutableBufferPointer { pb in
                let P = pb.baseAddress!
                func sample(_ c: Int, _ x0: Float, _ y0: Float) -> Float {
                    let x = min(max(x0, 0), Float(W) - 1.001), y = min(max(y0, 0), Float(H) - 1.001)
                    let xi = Int(x), yi = Int(y), fx = x - Float(xi), fy = y - Float(yi)
                    let i00 = (yi * W + xi) * 4 + c, i10 = i00 + 4, i01 = i00 + W * 4, i11 = i01 + 4
                    return (Float(S[i00]) * (1 - fx) + Float(S[i10]) * fx) * (1 - fy) + (Float(S[i01]) * (1 - fx) + Float(S[i11]) * fx) * fy
                }
                parallelRows(H) { y in
                    for x in 0..<W {
                        let i = (y * W + x) * 4, dx = Float(x) - cx, dy = Float(y) - cy
                        P[i + 2] = B8(sample(2, cx + dx / (1 + k), cy + dy / (1 + k)) / 255)   // red: drawn larger
                        P[i + 0] = B8(sample(0, cx + dx / (1 - k), cy + dy / (1 - k)) / 255)   // blue: drawn smaller
                    }
                }
            }
        }
    }

    /// Black / white mist: light taken from the picture and spread around it.
    static func MistGlow(_ p: Pix, _ level: Int) {
        let white = level > 3, i0 = (level - 1) % 3
        let set: [(Float, Float, Float)] = white ? [(0.06, 0.24, 0.002), (0.11, 0.44, 0.004), (0.18, 0.72, 0.008)] : [(0.02, 0.28, 0), (0.04, 0.52, 0), (0.07, 0.90, 0)]
        let (take, spread, hz) = set[i0]
        let k = min(1, Float(512) / Float(max(p.W, p.H)))
        let sw = max(2, Int(Float(p.W) * k)), sh = max(2, Int(Float(p.H) * k))
        let small = Pix(sw, sh)
        for y in 0..<sh { for x in 0..<sw {
            let si = (min(p.H - 1, Int(Float(y) / k)) * p.W + min(p.W - 1, Int(Float(x) / k))) * 4, di = (y * sw + x) * 4
            for c in 0..<3 {
                var v = Float(p.D[si + c]) / 255
                v = white ? 0.9 * v + 0.6 * v * v * v : 0.3 * v + 1.7 * v * v * v      // which parts glow
                small.D[di + c] = B8(v)
            }
            small.D[di + 3] = 255
        } }
        let r1 = Blur(small, 3), r2 = Blur(small, 9), r3 = Blur(small, 24)
        let W = p.W
        p.D.withUnsafeMutableBufferPointer { pb in
            let P = pb.baseAddress!
            parallelRows(p.H) { y in
                let fy = min(Float(sh) - 1.001, Float(y) * k), y0 = Int(fy), ty = fy - Float(y0)
                for x in 0..<W {
                    let fx = min(Float(sw) - 1.001, Float(x) * k), x0 = Int(fx), tx = fx - Float(x0)
                    let i = (y * W + x) * 4, a0 = (y0 * sw + x0) * 4
                    for c in 0..<3 {
                        let a = a0 + c
                        func bil(_ r: Pix) -> Float { ((Float(r.D[a]) * (1 - tx) + Float(r.D[a + 4]) * tx) * (1 - ty) + (Float(r.D[a + sw * 4]) * (1 - tx) + Float(r.D[a + sw * 4 + 4]) * tx) * ty) / 255 }
                        let glow = (bil(r1) * 0.45 + bil(r2) * 0.33 + bil(r3) * 0.22) * spread
                        P[i + c] = B8(glow + Float(P[i + c]) / 255 * (1 - take) + hz)
                    }
                }
            }
        }
    }

    /// 8BIT / 16BIT: big pixels and fewer colours.
    static func Pixel(_ p: Pix, _ level: Int) {
        let blocks = level == 1 ? 120 : 240, cell = max(1, max(p.W, p.H) / blocks), steps = Double(level == 1 ? 6 : 14)
        let cols = (p.W + cell - 1) / cell, rows = (p.H + cell - 1) / cell
        for by in 0..<rows { for bx in 0..<cols {
            let cx = min(p.W - 1, bx * cell + cell / 2), cy = min(p.H - 1, by * cell + cell / 2), si = (cy * p.W + cx) * 4
            let col = (0..<3).map { c in UInt8((Double(p.D[si + c]) / 255 * steps).rounded() / steps * 255) }
            for y in (by * cell)..<min(p.H, by * cell + cell) { for x in (bx * cell)..<min(p.W, bx * cell + cell) { let i = (y * p.W + x) * 4; p.D[i] = col[0]; p.D[i + 1] = col[1]; p.D[i + 2] = col[2] } }
        } }
    }

    /// v: how deep (− dark, + light). size: − thicker band / + thinner (starts further out).
    /// feather: − hard edge / + very soft. shape: − round circle, 0 = follows the photo, + towards a rounded rectangle.
    static func Vignette(_ p: Pix, _ v: Float, _ size: Float = 0, _ feather: Float = 0, _ shape: Float = 0) {
        let half = (Float(p.W) * Float(p.W) + Float(p.H) * Float(p.H)).squareRoot() / 2, a = min(1, abs(v)) * (v < 0 ? 0.92 : 0.8), target: Float = v < 0 ? 0 : 255
        var k = (Float(p.W) / Float(p.H)).squareRoot()
        let round = min(max(-shape, 0), 1)
        k = k + (1 - k) * round                                     // − : the oval becomes a circle
        var sx = k.squareRoot(), sy = 1 / k.squareRoot()
        let pw = 2 + max(0, shape) * 6                              // + : towards a rounded rectangle
        var start = half * min(max(0.38 + size * 0.3, 0.02), 0.9)
        var width = half * 0.68 * (feather >= 0 ? 1 + feather * 0.9 : 1 + feather * 0.88)
        width = max(half * 0.03, width)
        if pw > 2.01 {
            // a rectangle-ish shape measures the edge with its own aspect
            sx = Float(p.W) / 2; sy = Float(p.H) / 2
            start = min(max(0.55 + size * 0.35, 0.05), 0.98); width = max(0.02, 0.5 * (feather >= 0 ? 1 + feather * 0.9 : 1 + feather * 0.88))
        }
        let W = p.W, H = p.H
        p.D.withUnsafeMutableBufferPointer { pb in
            let P = pb.baseAddress!
            parallelRows(H) { y in
                for x in 0..<W {
                    let dx = (Float(x) - Float(W) / 2) / sx, dy = (Float(y) - Float(H) / 2) / sy
                    let d: Float = pw > 2.01 ? powf(powf(abs(dx), pw) + powf(abs(dy), pw), 1 / pw) : (dx * dx + dy * dy).squareRoot()
                    let t = min(max((d - start) / width, 0), 1) * a
                    let i = (y * W + x) * 4
                    for c in 0..<3 { P[i + c] = UInt8(min(max(Float(P[i + c]) + (target - Float(P[i + c])) * t + 0.5, 0), 255)) }
                }
            }
        }
    }

    static func Grain(_ p: Pix, _ a: Float, _ size: Float) {
        let cell = max(0.6, Float(max(p.W, p.H)) / 2600 * (1 + size * 2.4)), amount = a * 0.7, W = p.W
        p.D.withUnsafeMutableBufferPointer { pb in
            let P = pb.baseAddress!
            parallelRows(p.H) { y in
                for x in 0..<W {
                    var h = UInt32(truncatingIfNeeded: Int(Float(x) / cell) &* 73856093) ^ UInt32(truncatingIfNeeded: Int(Float(y) / cell) &* 19349663)
                    h ^= h >> 13; h = h &* 0x5bd1e995; h ^= h >> 15
                    let n = (Float(h & 0xffff) / 65535 - 0.5) * amount                  // soft light around grey
                    let i = (y * W + x) * 4
                    for c in 0..<3 { var v = Float(P[i + c]) / 255; v += n * 2 * v * (1 - v) * 1.6; P[i + c] = B8(v) }
                }
            }
        }
    }

    static func Circle(_ p: Pix) {
        let cx = Float(p.W) / 2, cy = Float(p.H) / 2, r = Float(min(p.W, p.H)) / 2, W = p.W
        p.D.withUnsafeMutableBufferPointer { pb in
            let P = pb.baseAddress!
            parallelRows(p.H) { y in
                for x in 0..<W {
                    let dx = Float(x) + 0.5 - cx, dy = Float(y) + 0.5 - cy
                    let t = min(max(r - (dx * dx + dy * dy).squareRoot(), 0), 1)
                    let i = (y * W + x) * 4
                    for c in 0..<3 { P[i + c] = UInt8(Float(P[i + c]) * t) }
                }
            }
        }
    }

    /// Turn, mirror, straighten (zoomed so no corner is empty), then the crop frame.
    static func Geometry(_ src: Pix, _ r: Recipe, _ crop: Bool) -> Pix {
        if !r.Geometry { return src.clone() }
        guard let img = src.cgImage else { return src.clone() }
        let rot = ((r.Rot % 4) + 4) % 4
        let W = CGFloat(rot % 2 == 1 ? src.H : src.W), H = CGFloat(rot % 2 == 1 ? src.W : src.H)
        let deg = Double(r["ANG"]) / 10, ang = deg * .pi / 180
        let grow = CGFloat(cos(abs(ang)) + sin(abs(ang)) * Double(max(W / H, H / W)))
        let f = crop && r.Cropped ? r.Frame(W, H) : CGRect(x: 0, y: 0, width: W, height: H)
        let ow = max(2, Int(f.width.rounded())), oh = max(2, Int(f.height.rounded()))
        guard let o = GBitmap(ow, oh) else { return src.clone() }
        let g = o.graphics
        g.clear(.black)
        g.translate(-f.minX, -f.minY)
        g.translate(W / 2, H / 2)
        g.rotate(CGFloat(deg))
        g.scale(grow, grow)
        if r.Flip { g.scale(-1, 1) }
        g.rotate(CGFloat(rot) * 90)
        let sw = CGFloat(src.W), sh = CGFloat(src.H)
        g.drawImage(img, CGRect(x: -sw / 2, y: -sh / 2, width: sw, height: sh))
        o.touched()
        guard let out = o.image else { return src.clone() }
        return Pix.from(out)
    }

    /// 64 bins of brightness, 0…1.
    static func Histogram(_ p: Pix) -> [Float] {
        var h = [Float](repeating: 0, count: 64)
        let step = max(1, p.W * p.H / 200000)
        var i = 0
        while i < p.W * p.H { let j = i * 4; h[(Int(p.D[j + 2]) * 54 + Int(p.D[j + 1]) * 183 + Int(p.D[j]) * 19) >> 10] += 1; i += step }
        let m = h.max() ?? 0
        if m > 0 { for i in 0..<64 { h[i] = (h[i] / m).squareRoot() } }
        return h
    }

    /// 64 bins each for red, green and blue (0…63, 64…127, 128…191), 0…1 against the tallest.
    static func HistogramRGB(_ p: Pix) -> [Float] {
        var h = [Float](repeating: 0, count: 192)
        let step = max(1, p.W * p.H / 200000)
        var i = 0
        while i < p.W * p.H { let j = i * 4; h[Int(p.D[j + 2]) >> 2] += 1; h[64 + (Int(p.D[j + 1]) >> 2)] += 1; h[128 + (Int(p.D[j]) >> 2)] += 1; i += step }
        var m: Float = 0
        for i in 0..<192 where i % 64 != 0 && i % 64 != 63 { m = max(m, h[i]) }
        if m <= 0 { m = max(1, h.max() ?? 1) }
        for i in 0..<192 { h[i] = min(1, (h[i] / m).squareRoot()) }
        return h
    }

    // MARK: files

    /// Any photo, turned upright (HEIC, RAW and DNG through macOS itself).
    static func Read(_ path: String, _ longest: Int = 0) -> Pix? {
        guard let img = Files.read(path, longest) else { return nil }
        return Pix.from(img)
    }
    static func Size(_ path: String) -> String { Files.size(path) }
    static func SaveJpeg(_ p: Pix, _ path: String) { if let img = p.cgImage { Files.saveJpeg(img, path) } }
}
