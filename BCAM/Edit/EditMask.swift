import CoreImage
import SwiftUI
import Vision

/// One mask: where (in the untouched photo, so it stays in place when the crop changes) and what happens there.
struct EditMask: Codable, Hashable {
    enum Kind: Int, CaseIterable {
        case linear, radial, cone, brush, person
        var name: String { ["LINEAR", "RADIAL", "CONE", "BRUSH", "PERSON"][rawValue] }
    }
    var type: Int
    // lengths are parts of the photo's height; u = x · width / height
    var u = 0.5, v = 0.5
    var a = 0.0                             // degrees
    var rx = 0.22, ry = 0.22
    var s = 26.0                            // half opening of the cone, degrees
    var r = 0.6                             // reach of the cone · radius of the brush
    var edge = 50, amt = 100
    var inv = false
    var pts: [[Double]] = []                // brush strokes: u, v, u, v …
    var set: [String: Int] = [:]            // sliders, same names as in EditRecipe

    var kind: Kind { Kind(rawValue: type) ?? .linear }
    var works: Bool { amt > 0 && !set.isEmpty && (kind != .brush || !pts.isEmpty) }

    /// Place only, for the cache of finished mask pictures.
    var place: EditMask { var m = self; m.set = [:]; return m }

    subscript(_ k: String, _ d: Int) -> Int {
        get {
            switch k {
            case "EDGE": return edge
            case "AMT": return amt
            case "SIZE": return Int((r * 500).rounded())
            default: return set[k] ?? d
            }
        }
        set {
            switch k {
            case "EDGE": edge = newValue
            case "AMT": amt = newValue
            case "SIZE": r = Double(newValue) / 500
            default: if newValue == d { set[k] = nil } else { set[k] = newValue }
            }
        }
    }

    /// The sliders as a small recipe of their own (BLUR is done apart).
    var recipe: EditRecipe { var r = EditRecipe(); r.v = set; r.v["BLUR"] = nil; return r }

    var params: [Float] {
        let k = Double.pi / 180
        return [Float(type), Float(u), Float(v), Float(a * k), Float(rx), Float(ry), Float(s * k), Float(r), Float(edge) / 100, Float(amt) / 100, inv ? 1 : 0]
    }
    var flat: [Float] {
        var o: [Float] = []
        for p in pts { for i in stride(from: 0, to: p.count - 1, by: 2) { o.append(Float(p[i])); o.append(Float(p[i + 1])); o.append(i == 0 ? 1 : 0) } }
        return o
    }

    static func sliders(_ tab: Int, _ m: EditMask, _ i: Int) -> [EditParam] {
        func p(_ n: String, _ k: String? = nil, lo: Int = -100, hi: Int = 100, def: Int = 0, div: Int = 1) -> EditParam { EditParam(n, "@\(i):" + (k ?? n), lo: lo, hi: hi, def: def, div: div) }
        switch tab {
        case 0:
            let l = [p("EDGE", lo: 0, def: 50), p("AMOUNT", "AMT", lo: 0, def: 100)]
            return m.kind == .brush ? [p("SIZE", lo: 4, def: 30)] + l : l
        case 1: return [p("EXPOSURE", "EXP", div: 20), p("CONTRAST"), p("HIGHLIGHT"), p("SHADOW")]
        case 2: return [p("TEMP"), p("TINT"), p("SATURATION")]
        default: return [p("CLARITY"), p("SHARPEN", lo: 0), p("BLUR", lo: 0)]
        }
    }
    static let tabs = ["SHAPE", "LIGHT", "COLOR", "DETAIL"]
}

/// How the untouched photo lies in the finished shape.
struct MaskFrame {
    let source: CGSize
    let crop: Bool
}

/// People found in a photo: the mask itself and a small copy for drawing dots.
struct PersonMask {
    let image: CIImage
    let map: [UInt8], w: Int, h: Int
    let share: Double
    func at(_ x: Double, _ y: Double) -> Float {
        let i = min(w - 1, max(0, Int(x * Double(w)))), j = min(h - 1, max(0, Int(y * Double(h))))
        return Float(map[j * w + i]) / 255
    }

    /// Background queue. nil = iOS could not look at the picture.
    static func find(_ img: CIImage) -> PersonMask? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .accurate
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        guard (try? VNImageRequestHandler(ciImage: img, options: [:]).perform([req])) != nil, let b = req.results?.first?.pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let W = CVPixelBufferGetWidth(b), H = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        guard W > 0, H > 0 else { return nil }
        let k = max(1, max(W, H) / 256), w = max(1, W / k), h = max(1, H / k)
        var map = [UInt8](repeating: 0, count: w * h), sum = 0
        for j in 0..<h { for i in 0..<w { let v = base[j * k * row + i * k]; map[j * w + i] = v; sum += Int(v) } }
        // own copy: plain numbers, no colour management
        var d = Data(count: W * H)
        d.withUnsafeMutableBytes { o in
            guard let p = o.baseAddress else { return }
            for j in 0..<H { memcpy(p + j * W, base + j * row, W) }
        }
        let im = CIImage(bitmapData: d, bytesPerRow: W, size: CGSize(width: W, height: H), format: .R8, colorSpace: nil)
        return PersonMask(image: im, map: map, w: w, h: h, share: Double(sum) / 255 / Double(w * h))
    }
}

extension EditEngine {
    /// Pixel in the untouched photo → pixel in the finished shape, both counted from the top left. Same steps as `geometry`.
    static func mapping(_ s: CGSize, _ r: EditRecipe, crop: Bool) -> CGAffineTransform {
        var t = CGAffineTransform.identity, w = s.width, h = s.height
        switch ((r.rot % 4) + 4) % 4 {
        case 1: t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0); swap(&w, &h)
        case 2: t = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 3: t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w); swap(&w, &h)
        default: break
        }
        if r.flip { t = t.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)) }
        let deg = Double(r["ANG"]) / 10
        if deg != 0 {
            let q = CGFloat(deg * .pi / 180), a = abs(q), grow = cos(a) + sin(a) * max(w / h, h / w)
            t = t.concatenating(CGAffineTransform(translationX: -w / 2, y: -h / 2))
                .concatenating(CGAffineTransform(rotationAngle: q))                  // y counts down here, so + is clockwise
                .concatenating(CGAffineTransform(scaleX: grow, y: grow))
                .concatenating(CGAffineTransform(translationX: w / 2, y: h / 2))
        }
        if crop, r.cropped {
            let f = r.frame(in: CGSize(width: w, height: h))
            t = t.concatenating(CGAffineTransform(translationX: -f.minX.rounded(.down), y: -f.minY.rounded(.down)))
        }
        return t
    }

    private struct MaskKey: Hashable { let m: EditMask, g: [Double], w: Int, h: Int }
    private static var ready: [MaskKey: CIImage] = [:]
    private static let lock = NSLock()

    /// Grey picture of the mask in the finished shape (extent 0,0,w,h), strength in the red channel.
    static func maskPicture(_ m: EditMask, _ r: EditRecipe, _ f: MaskFrame, _ e: CGRect, _ person: PersonMask?, keep: Bool) -> CIImage? {
        let w = Int(e.width.rounded()), h = Int(e.height.rounded())
        guard w > 0, h > 0, f.source.height > 0 else { return nil }
        let t = mapping(f.source, r, crop: f.crop)
        if m.kind == .person {
            guard let p = person else { return nil }
            // photo space first (CI counts from the bottom), then the same turns and crop as the photo
            let W = p.image.extent.width, H = p.image.extent.height
            var i = p.image
            let soft = CGFloat(m.edge) / 100
            if soft > 0.02 { i = i.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(soft * soft * H * 0.03)]).cropped(to: p.image.extent) }
            i = i.clampedToExtent().transformed(by: CGAffineTransform(scaleX: f.source.width / W, y: f.source.height / H)).cropped(to: CGRect(origin: .zero, size: f.source))
            i = geometry(i, r, crop: f.crop)
            let hard = 1 + (1 - min(1, soft * 2)) * 4, amt = CGFloat(m.amt) / 100                 // EDGE 0 = cut out, 50 = as found, 100 = soft
            let k = m.inv ? -hard : hard, b = m.inv ? 0.5 + hard / 2 : 0.5 - hard / 2
            func row(_ g: CGFloat) -> CIVector { CIVector(x: g, y: 0, z: 0, w: 0) }
            i = i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": row(k), "inputGVector": row(0), "inputBVector": row(0), "inputBiasVector": CIVector(x: b, y: 0, z: 0, w: 0)])
                .applyingFilter("CIColorClamp", parameters: [:])
                .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row(amt)])
            return i.cropped(to: e)
        }
        let key = MaskKey(m: m.place, g: [t.a, t.b, t.c, t.d, t.tx, t.ty].map { Double($0) }, w: w, h: h)
        if keep { lock.lock(); let hit = ready[key]; lock.unlock(); if let hit { return hit } }
        let back = t.inverted(), k = 1 / f.source.height
        let map: [Float] = [back.a, back.b, back.c, back.d, back.tx, back.ty].map { Float($0 * k) }
        let p = m.params, pts = m.flat, n = Int32(pts.count / 3)
        var data = Data(count: w * h)
        data.withUnsafeMutableBytes { raw in
            guard let o = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            let bands = min(h, 12)
            DispatchQueue.concurrentPerform(iterations: bands) { i in
                bc_mask(p, pts.isEmpty ? [0, 0, 1] : pts, n, map, Int32(w), Int32(h * i / bands), Int32(h * (i + 1) / bands), o)
            }
        }
        let img = CIImage(bitmapData: data, bytesPerRow: w, size: CGSize(width: w, height: h), format: .R8, colorSpace: nil)
        if keep { lock.lock(); if ready.count > 11 { ready.removeAll() }; ready[key] = img; lock.unlock() }
        return img
    }

    /// Every mask's own light, colour and detail, one after the other.
    static func masked(_ img: CIImage, _ r: EditRecipe, _ f: MaskFrame, _ person: PersonMask?, fine: Bool) -> CIImage {
        guard let l = r.masks else { return img }
        let e = img.extent
        var p = img
        for m in l where m.works {
            guard let where_ = maskPicture(m, r, f, e, person, keep: !fine) else { continue }
            var q = style(p, m.recipe, looks: [], fine: fine)
            let b = CGFloat(m.set["BLUR"] ?? 0) / 100
            if b > 0 { q = q.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: Double(max(e.width, e.height) * 0.014 * b * (0.4 + 0.6 * b))]).cropped(to: e) }
            p = q.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: p, kCIInputMaskImageKey: where_]).cropped(to: e)
        }
        return p
    }
}

// MARK: - on the photo

/// Photo units ↔ points on the screen.
struct MaskMap {
    let t: CGAffineTransform, back: CGAffineTransform
    let k: Double                                   // points per unit
    let box: CGSize

    /// `at` = where the (zoomed) picture lies in the view.
    init(_ source: CGSize, _ r: EditRecipe, shaped: CGSize, at: CGRect, box: CGSize) {
        let g = at.width / max(1, shaped.width)
        t = CGAffineTransform(scaleX: source.height, y: source.height)
            .concatenating(EditEngine.mapping(source, r, crop: true))
            .concatenating(CGAffineTransform(scaleX: g, y: g))
            .concatenating(CGAffineTransform(translationX: at.minX, y: at.minY))
        back = t.inverted()
        k = Double(hypot(t.a, t.b))
        self.box = box
    }
    func out(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: u, y: v).applying(t) }
    func into(_ p: CGPoint) -> CGPoint { p.applying(back) }
}

enum MaskKnob: Equatable { case move, edge, turn, rx, ry, aim, spread, other(Int) }

struct MaskShape {
    var solid: [[CGPoint]] = [], faint: [[CGPoint]] = []
    var knobs: [(at: CGPoint, kind: MaskKnob)] = []

    init(_ m: EditMask, _ g: MaskMap) {
        let k = Double.pi / 180, ca = cos(m.a * k), sa = sin(m.a * k), e = Double(m.edge) / 100
        func at(_ along: Double, _ across: Double) -> CGPoint { g.out(m.u + ca * along - sa * across, m.v + sa * along + ca * across) }
        switch m.kind {
        case .linear:
            let b = e * 0.42, far = Double(hypot(g.box.width, g.box.height)) * 1.5 / g.k
            solid = [[at(0, -far), at(0, far)]]
            if b * g.k > 3 { faint = [[at(-b, -far), at(-b, far)], [at(b, -far), at(b, far)]] }
            let z = Double(min(g.box.width, g.box.height)) * 0.28 / g.k
            knobs = [(at(0, z), .turn), (at(max(b, 24 / g.k), 0), .edge), (at(0, 0), .move)]
        case .radial:
            func ring(_ q: Double) -> [CGPoint] {
                var o: [CGPoint] = []
                for i in 0...72 { let w: Double = Double(i) / 72 * 2 * Double.pi; o.append(at(cos(w) * m.rx * q, sin(w) * m.ry * q)) }
                return o
            }
            solid = [ring(1)]
            if m.edge > 3, m.edge < 97 { faint = [ring(1 - e)] }
            knobs = [(at(m.rx, 0), .rx), (at(0, m.ry), .ry), (at(-max(m.rx * (1 - e), 20 / g.k), 0), .edge), (at(0, -m.ry - 24 / g.k), .turn), (at(0, 0), .move)]
        case .cone:
            func ray(_ d: Double, _ r: Double) -> CGPoint { at(cos(d * k) * r, sin(d * k) * r) }
            var rim: [CGPoint] = [at(0, 0)]
            for i in 0...24 { let d: Double = -m.s + m.s * 2 * Double(i) / 24; rim.append(ray(d, m.r)) }
            rim.append(at(0, 0))
            solid = [rim]
            let q = m.s * (1 - e)
            if m.edge > 3, q > 1 { faint = [[ray(-q, 16 / g.k), ray(-q, m.r * 0.97)], [ray(q, 16 / g.k), ray(q, m.r * 0.97)]] }
            knobs = [(ray(0, m.r), .aim), (ray(m.s, m.r * 0.72), .spread), (ray(-q, m.r * 0.5), .edge), (at(0, 0), .move)]
        case .brush, .person: break
        }
    }
}

/// Handles, outlines and the red dots that show what is chosen.
struct MaskLayer: View {
    @ObservedObject var m: EditModel
    let map: MaskMap

    var body: some View {
        let list = m.recipe.masks ?? [], cur = m.maskPick && !m.maskHold ? nil : m.mask
        Canvas { ctx, size in
            if let c = cur, m.maskShow || m.maskHold { dots(ctx, size, c) }
            if m.maskPick && !m.maskHold { return }
            for (i, o) in list.enumerated() where i != m.maskSel {
                guard let p = Self.anchor(o, map) else { continue }
                spot(ctx, p, 8, .black.opacity(0.55)); spot(ctx, p, 3, .white)
            }
            guard let c = cur else { return }
            let s = MaskShape(c, map)
            for l in s.solid { line(ctx, l, 4, 1.15, Theme.lit) }
            for l in s.faint { line(ctx, l, 8, 1, .white.opacity(0.6)) }
            for k in s.knobs { knob(ctx, k.at, k.kind == .move) }
            if c.kind == .brush, let p = m.maskTip {
                let r = c.r * map.k
                var ring: [CGPoint] = []
                for i in 0...48 { let w: Double = Double(i) / 48 * 2 * Double.pi; ring.append(CGPoint(x: Double(p.x) + cos(w) * r, y: Double(p.y) + sin(w) * r)) }
                line(ctx, ring, 4, 1.1, Theme.lit)
            }
        }
        .allowsHitTesting(false)
    }

    static func anchor(_ o: EditMask, _ g: MaskMap) -> CGPoint? {
        switch o.kind {
        case .person: return nil
        case .brush: return o.pts.first.flatMap { $0.count > 1 ? g.out($0[0], $0[1]) : nil }
        default: return g.out(o.u, o.v)
        }
    }

    private func spot(_ c: GraphicsContext, _ p: CGPoint, _ r: CGFloat, _ col: Color) {
        c.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(col))
    }

    private func knob(_ c: GraphicsContext, _ p: CGPoint, _ big: Bool) {
        spot(c, p, big ? 10 : 8, .black.opacity(0.55))
        let n = big ? 18 : 13, r: CGFloat = big ? 7.2 : 5.2
        var d = Path()
        for i in 0..<n {
            let a: CGFloat = CGFloat(i) / CGFloat(n) * 2 * CGFloat.pi
            let x: CGFloat = p.x + cos(a) * r - 1.05, y: CGFloat = p.y + sin(a) * r - 1.05
            d.addEllipse(in: CGRect(x: x, y: y, width: 2.1, height: 2.1))
        }
        c.fill(d, with: .color(.white))
        if big { spot(c, p, 2.2, Theme.lit) }
    }

    private func line(_ c: GraphicsContext, _ l: [CGPoint], _ gap: CGFloat, _ r: CGFloat, _ col: Color) {
        guard l.count > 1 else { return }
        var d = Path(), rest: CGFloat = 0
        let area = CGRect(origin: .zero, size: map.box).insetBy(dx: -4, dy: -4)
        for i in 0..<(l.count - 1) {
            let a = l[i], b = l[i + 1], len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0, len < 20000 else { continue }
            var t = rest
            while t < len {
                let p = CGPoint(x: a.x + (b.x - a.x) * t / len, y: a.y + (b.y - a.y) * t / len)
                if area.contains(p) { d.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
                t += gap
            }
            rest = t - len
        }
        var sh = c
        sh.addFilter(.shadow(color: .black.opacity(0.7), radius: 1.5))
        sh.fill(d, with: .color(col))
    }

    private func dots(_ c: GraphicsContext, _ size: CGSize, _ k: EditMask) {
        let q: CGFloat = 5, p = k.params, pts = k.flat, n = Int32(pts.count / 3), use = pts.isEmpty ? [0, 0, 1] : pts
        let wide = m.sourceRatio
        var d = Path(), y = q / 2, j = 0
        while y < size.height {
            var x: CGFloat = j % 2 == 0 ? 0 : q / 2
            while x < size.width + q {
                let u = map.into(CGPoint(x: x, y: y))
                if u.x >= 0, u.y >= 0, u.y <= 1, Double(u.x) <= wide {
                    var a: Float
                    if k.kind == .person { a = m.person?.at(Double(u.x) / wide, Double(u.y)) ?? 0; if k.inv { a = 1 - a } }
                    else { a = bc_mask_at(p, use, n, Float(u.x), Float(u.y)) }
                    if a > 0.04 { let r = 0.35 + CGFloat(a) * 1.85; d.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
                }
                x += q
            }
            y += q * 0.87; j += 1
        }
        c.fill(d, with: .color(Color(red: 1, green: 0.23, blue: 0.19).opacity(0.82)))
    }
}

/// The finger on the photo while MASK is open.
final class MaskHand {
    private enum Job { case new, paint, knob(MaskKnob), pan, none }
    private var job: Job = .none
    private(set) var down = false
    private var base: EditMask?, off = CGSize.zero, from = CGPoint.zero
    private var kept = false, notch = 0
    var panning: Bool { if case .pan = job { return true }; return false }

    func start(_ p: CGPoint, _ m: EditModel, _ g: MaskMap) {
        down = true; kept = false; job = .none; from = p; base = m.mask
        let u = g.into(p)
        if let k = m.maskArm {
            m.checkpoint(); kept = true
            var n = EditMask(type: k.rawValue)
            n.u = Double(u.x); n.v = Double(u.y)
            n.a = k == .linear ? -90 : (k == .cone ? 90 : 0)
            if k == .brush { n.r = 0.06; n.pts = [[round4(u.x), round4(u.y)]]; m.maskTip = p }
            n.set = ["EXP": k == .linear ? -30 : 34]
            base = n; job = .new
            m.maskHold = true; m.maskPick = false
            m.change { r in r.masks = (r.masks ?? []) + [n] }
            m.maskSel = (m.recipe.masks?.count ?? 1) - 1
            Haptics.tap(); Sounds.shared.safe("point\(k.rawValue)")
            return
        }
        guard !m.maskPick else { job = .pan; return }
        var best: (MaskKnob, CGPoint)?, near: CGFloat = 34
        if let c = m.mask { for k in MaskShape(c, g).knobs { let d = hypot(k.at.x - p.x, k.at.y - p.y) + (k.kind == .move ? 0 : -3); if d < near { near = d; best = (k.kind, k.at) } } }
        for (i, o) in (m.recipe.masks ?? []).enumerated() where i != m.maskSel {
            if let a = MaskLayer.anchor(o, g) { let d = hypot(a.x - p.x, a.y - p.y) + 4; if d < near { near = d; best = (.other(i), a) } }
        }
        if let (k, at) = best {
            if case .other(let i) = k { m.chooseMask(i); return }
            job = .knob(k); off = CGSize(width: at.x - p.x, height: at.y - p.y); m.maskHold = true; Haptics.tick()
        } else if let c = m.mask, c.kind == .brush {
            m.checkpoint(); kept = true
            job = .paint; m.maskHold = true; m.maskTip = p
            let i = m.maskSel, dab = [round4(u.x), round4(u.y)]
            m.change { $0.masks?[i].pts.append(dab) }
        } else { job = .pan }
    }

    private func round4(_ x: CGFloat) -> Double { (Double(x) * 10000).rounded() / 10000 }

    func drag(_ p: CGPoint, _ m: EditModel, _ g: MaskMap) {
        guard down, let o = base else { return }
        let far = hypot(p.x - from.x, p.y - from.y), i = m.maskSel
        guard m.recipe.masks?.indices.contains(i) == true else { return }
        let u = g.into(p), deg = 180 / Double.pi
        switch job {
        case .pan, .none: return
        case .paint: extend(u, p, m, i)
        case .new:
            guard far > 5 else { return }
            let x = Double(u.x) - o.u, y = Double(u.y) - o.v, l = hypot(x, y)
            switch o.kind {
            case .brush: extend(u, p, m, i); return
            case .linear: m.change { $0.masks?[i].a = atan2(-y, -x) * deg; $0.masks?[i].u = o.u + x / 2; $0.masks?[i].v = o.v + y / 2; $0.masks?[i].edge = max(0, min(100, Int((l / 2 / 0.42 * 100).rounded()))) }
            case .radial: m.change { $0.masks?[i].rx = max(0.02, abs(x)); $0.masks?[i].ry = max(0.02, abs(y)) }
            case .cone: m.change { $0.masks?[i].a = atan2(y, x) * deg; $0.masks?[i].r = max(0.05, l) }
            case .person: return
            }
            feel(l)
        case .knob(let k):
            guard kept || far > 2 else { return }
            if !kept { kept = true; m.checkpoint() }
            let q = g.into(CGPoint(x: p.x + off.width, y: p.y + off.height))
            let x = Double(q.x) - o.u, y = Double(q.y) - o.v, ca = cos(o.a / deg), sa = sin(o.a / deg)
            let along = x * ca + y * sa, across = -x * sa + y * ca, l = hypot(x, y), angle = atan2(y, x) * deg
            let swing = abs(atan2(across, along)) * deg
            m.change { r in
                guard var n = r.masks?[i] else { return }
                switch k {
                case .move: n.u = o.u + x; n.v = o.v + y
                case .turn: n.a = angle + (o.kind == .linear ? -90 : 90)
                case .rx: n.rx = max(0.02, abs(along))
                case .ry: n.ry = max(0.02, abs(across))
                case .aim: n.a = angle; n.r = max(0.05, l)
                case .spread: n.s = max(2, min(175, swing))
                case .edge:
                    let e: Double
                    switch o.kind {
                    case .linear: e = along / 0.42
                    case .radial: e = 1 - abs(along) / max(0.02, o.rx)
                    default: e = 1 - swing / max(2, o.s)
                    }
                    n.edge = max(0, min(100, Int((e * 100).rounded())))
                case .other: break
                }
                r.masks?[i] = n
            }
            feel(k == .turn ? n01(angle / 180) : l)
        }
    }

    private func n01(_ x: Double) -> Double { abs(x) }

    private func extend(_ u: CGPoint, _ p: CGPoint, _ m: EditModel, _ i: Int) {
        m.maskTip = p
        guard let o = m.recipe.masks?[i], let s = o.pts.last, s.count > 1 else { return }
        let gap: Double = hypot(Double(u.x) - s[s.count - 2], Double(u.y) - s[s.count - 1])
        guard gap > max(0.004, o.r * 0.14) else { return }
        let last = (m.recipe.masks?[i].pts.count ?? 1) - 1, x = round4(u.x), y = round4(u.y)
        m.change { r in r.masks?[i].pts[last].append(x); r.masks?[i].pts[last].append(y) }
        Haptics.glide(0.42)
    }

    private func feel(_ l: Double) {
        Haptics.glide(0.4 + 0.4 * min(1, l))
        let n = Int(l * 30)
        if n != notch { notch = n; Sounds.shared.safeStep("line", min(1, l)) }
    }

    func end(_ m: EditModel) {
        guard down else { return }
        down = false
        if case .new = job { m.maskArm = nil; m.maskTab = 0; m.runGlitch("keep") }
        job = .none; base = nil
        m.maskHold = false; m.maskTip = nil
        Feel.shared.release()
    }

    /// A second finger came down: it was going to be a pinch.
    func cancel(_ m: EditModel) {
        guard down else { return }
        var put = false
        switch job { case .new, .paint: put = true; default: break }
        if put, kept { m.takeBack() }
        if case .new = job { m.maskPick = true }
        down = false; job = .none; base = nil; m.maskHold = false; m.maskTip = nil
    }
}

// MARK: - what the keys do

extension EditModel {
    var masking: Bool {
        if case .tools = page { return group == .mask && !hidden && !comparing && !split && ready }
        return false
    }
    var mask: EditMask? { recipe.masks.flatMap { $0.indices.contains(maskSel) ? $0[maskSel] : nil } }

    func chooseMask(_ i: Int) { maskSel = i; maskPick = false; maskArm = nil; Haptics.tick(); runGlitch("tab\(i % 4)") }

    func newMask() { maskPick.toggle(); maskArm = nil; Haptics.tick(); runGlitch(maskPick ? "unfold" : "fold") }

    func armMask(_ k: EditMask.Kind) {
        guard (recipe.masks?.count ?? 0) < 10 else { tell("10 MASKS ARE THE MOST", "no"); return }
        if k == .person { addPerson(); return }
        maskArm = k; Haptics.tap(); Sounds.shared.safe("ball\(k.rawValue % 3)")
    }

    private func addPerson() {
        func add() {
            checkpoint()
            var n = EditMask(type: EditMask.Kind.person.rawValue)
            n.edge = 30; n.set = ["EXP": 24]
            change { $0.masks = ($0.masks ?? []) + [n] }
            maskSel = (recipe.masks?.count ?? 1) - 1; maskPick = false; maskArm = nil; maskTab = 1
            Haptics.tap(); runGlitch("keep")
        }
        if let p = person { if p.share > 0.004 { add() } else { tell("NO PERSON IN THIS PHOTO", "no") }; return }
        page = .note("LOOKING FOR PEOPLE"); Sounds.shared.safe("ask")
        findPerson { [weak self] ok in
            guard let self else { return }
            self.page = .tools
            if ok { add() } else { self.tell("NO PERSON IN THIS PHOTO", "no") }
        }
    }

    func copyMask() {
        guard var n = mask else { return }
        guard (recipe.masks?.count ?? 0) < 10 else { tell("10 MASKS ARE THE MOST", "no"); return }
        n.u += 0.05; n.v += 0.05
        n.pts = n.pts.map { $0.map { $0 + 0.03 } }
        step("copy") { $0.masks?.append(n) }
        maskSel = (recipe.masks?.count ?? 1) - 1
    }

    func deleteMask() {
        guard mask != nil else { return }
        let i = maskSel
        step("bin") { $0.masks?.remove(at: i); if $0.masks?.isEmpty == true { $0.masks = nil } }
        maskSel = max(0, i - 1); maskPick = recipe.masks == nil
        runGlitch()
    }
}
