import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Plain RGBA8 picture in memory.
struct Pixels {
    var w: Int, h: Int, data: [UInt8]

    init(w: Int, h: Int) { self.w = w; self.h = h; data = [UInt8](repeating: 255, count: w * h * 4) }

    static let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    init(_ img: CIImage, w: Int, h: Int, ctx: CIContext) {
        self.init(w: w, h: h)
        let e = img.extent
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: CGFloat(w) / e.width, y: CGFloat(h) / e.height))
        let s = img.transformed(by: t, highQualityDownsample: true).composited(over: img.clampedToExtent().transformed(by: t))
        data.withUnsafeMutableBytes { p in
            ctx.render(s, toBitmap: p.baseAddress!, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                       format: .RGBA8, colorSpace: Self.space)
        }
    }

    var cgImage: CGImage? {
        guard let p = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: Self.space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func grey(_ ow: Int, _ oh: Int) -> [Float] {
        var o = [Float](repeating: 0, count: ow * oh)
        bc_grey(data, Int32(w), Int32(h), &o, Int32(ow), Int32(oh))
        return o
    }

    /// Clockwise quarter turns.
    func turned(_ q: Int) -> Pixels {
        guard q != 0 else { return self }
        var o = Pixels(w: q == 2 ? w : h, h: q == 2 ? h : w)
        data.withUnsafeBytes { a in
            o.data.withUnsafeMutableBytes { b in
                let s = a.bindMemory(to: UInt32.self), d = b.bindMemory(to: UInt32.self)
                StereoPair.turn(s.baseAddress!, w, h, q, d.baseAddress!)
            }
        }
        return o
    }

    func cropped(x: Int, y: Int, w cw: Int, h ch: Int) -> Pixels {
        var o = Pixels(w: cw, h: ch)
        for r in 0..<ch {
            let s = ((y + r) * w + x) * 4
            o.data.replaceSubrange(r * cw * 4..<(r + 1) * cw * 4, with: data[s..<s + cw * 4])
        }
        return o
    }
}

/// Left eye, right eye and how near everything is (disparity in picture widths, larger = nearer).
struct StereoPair {
    struct Info: Codable {
        var dw: Int, dh: Int
        var lo: Float, hi: Float
        var d0: Float                 // this depth stands still when the picture moves
        var swapped: Bool             // value of the L ⇄ R setting when it was made
        var circle: Int               // 0 none · 1 black · 2 white
        var real: Bool                // both eyes come from a lens (false: second eye worked out from depth)
        var main: Int? = nil          // 1 left / 2 right eye is the sharp main lens
        var turn: Int? = nil          // clockwise quarter turns still to do (3DCAM keeps both lenses side by side)
        var fixed: Bool? = nil        // the file itself says which eye is which → the L ⇄ R setting doesn't apply
    }
    var left: Pixels, right: Pixels
    var dl: [Float], dr: [Float]
    var info: Info

    static let width = 2176           // about what the ultra wide really has left at 24 mm

    var mainEye: Int { info.main ?? (info.real && !info.swapped ? 2 : 1) }
    var mainPicture: Pixels { mainEye == 1 ? left : right }
    /// Depth of the main picture, smoothed for drawing it as one sheet.
    func mainSheet() -> [Float] { Self.sheet(mainEye == 1 ? dl : dr, info.dw, info.dh) }

    static func sheet(_ d: [Float], _ w: Int, _ h: Int) -> [Float] {
        var o = d
        let n = Double(max(w, h)) / 640
        bc_sheet_depth(d, Int32(w), Int32(h), Int32(max(2, (7 * n).rounded())), Int32(max(2, (8 * n).rounded())), &o)
        return o
    }

    static func turn<T>(_ s: UnsafePointer<T>, _ w: Int, _ h: Int, _ q: Int, _ d: UnsafeMutablePointer<T>) {
        switch q {
        case 1: for y in 0..<w { for x in 0..<h { d[y * h + x] = s[(h - 1 - x) * w + y] } }
        case 2: for i in 0..<(w * h) { d[i] = s[w * h - 1 - i] }
        case 3: for y in 0..<w { for x in 0..<h { d[y * h + x] = s[x * w + w - 1 - y] } }
        default: for i in 0..<(w * h) { d[i] = s[i] }
        }
    }

    private static func turned(_ v: [Float], _ w: Int, _ h: Int, _ q: Int) -> [Float] {
        var o = v
        v.withUnsafeBufferPointer { a in o.withUnsafeMutableBufferPointer { b in turn(a.baseAddress!, w, h, q, b.baseAddress!) } }
        return o
    }

    /// a = sharp main picture, b = the other lens. `bIsLeft`: the other lens sits to the left (in sensor orientation).
    /// `quarter`: clockwise quarter turns that make the picture upright. `ratio`: wanted width : height of the upright picture.
    /// `focus`: point (0…1, in the cropped picture) that should stand still.
    static func build(a: CIImage, b: CIImage, hint: Float, bIsLeft: Bool, quarter: Int, ratio: CGFloat?, focus: CGPoint,
                      swapped: Bool, circle: Int, cam: Bool = false, ctx: CIContext) -> StereoPair? {
        // 3DCAM: two untouched pictures, so stay in sensor orientation and turn at the very end
        if cam, quarter != 0 {
            let f = quarter == 1 ? CGPoint(x: focus.y, y: 1 - focus.x) : (quarter == 2 ? CGPoint(x: 1 - focus.x, y: 1 - focus.y) : CGPoint(x: 1 - focus.y, y: focus.x))
            var p = build(a: a, b: b, hint: hint, bIsLeft: bIsLeft, quarter: 0, ratio: ratio.map { quarter % 2 == 1 ? 1 / $0 : $0 }, focus: f,
                          swapped: swapped, circle: circle, ctx: ctx)
            p?.info.turn = quarter
            return p
        }
        let asp = a.extent.height / a.extent.width
        let W = min(Self.width, Int(a.extent.width / 2) * 2), H = Int((CGFloat(W) * asp / 2).rounded()) * 2
        let pa = Pixels(a, w: W, h: H, ctx: ctx)
        // same shape as A, as many pixels as the other lens has to offer
        var bb = b
        let e = b.extent, bh = e.width * asp
        if bh <= e.height + 1 { bb = b.cropped(to: CGRect(x: e.minX, y: e.midY - min(bh, e.height) / 2, width: e.width, height: min(bh, e.height))) }
        else { let bw = e.height / asp; bb = b.cropped(to: CGRect(x: e.midX - bw / 2, y: e.minY, width: bw, height: e.height)) }
        let BW = min(4032, Int(bb.extent.width)), BH = Int((CGFloat(BW) * asp).rounded())
        let pb = Pixels(bb, w: BW, h: BH, ctx: ctx)

        let dw = 640, dh = Int((640 * asp).rounded())
        let ga = pa.grey(dw, dh)
        var al = BCAlign()
        guard bc_align(ga, pb.grey(dw, dh), Int32(dw), Int32(dh), hint, &al) == 1 else { return nil }

        var other = Pixels(w: W, h: H)
        var da = [Float](repeating: 0, count: dw * dh), db = da
        func compare() -> Bool {
            bc_warp(pb.data, Int32(BW), Int32(BH), &al, &other.data, Int32(W), Int32(H))
            bc_match_colour(pa.data, &other.data, Int32(W), Int32(H))
            let gb = other.grey(dw, dh)
            return (bIsLeft ? bc_disparity(gb, ga, Int32(dw), Int32(dh), &db, &da)
                            : bc_disparity(ga, gb, Int32(dw), Int32(dh), &da, &db)) == 1
        }
        guard compare() else { return nil }

        // upright + crop rectangle (needed now to know which spot should stand still)
        let uw = quarter % 2 == 0 ? W : H, uh = quarter % 2 == 0 ? H : W
        var cw = uw, ch = uh
        if let ratio {
            if CGFloat(uw) / CGFloat(uh) > ratio { cw = Int((CGFloat(uh) * ratio / 2).rounded()) * 2 } else { ch = Int((CGFloat(uw) / ratio / 2).rounded()) * 2 }
        }
        let cx = (uw - cw) / 2, cy = (uh - ch) / 2
        let up = turned(da, dw, dh, quarter), tw = quarter % 2 == 0 ? dw : dh, th = quarter % 2 == 0 ? dh : dw
        let fx = (CGFloat(cx) + focus.x * CGFloat(cw)) / CGFloat(uw) * CGFloat(tw), fy = (CGFloat(cy) + focus.y * CGFloat(ch)) / CGFloat(uh) * CGFloat(th)
        var spot: [Float] = []
        for y in max(0, Int(fy) - 18)...min(th - 1, Int(fy) + 18) where y >= 0 {
            for x in max(0, Int(fx) - 18)...min(tw - 1, Int(fx) + 18) where x >= 0 { spot.append(up[y * tw + x]) }
        }
        let still = bc_percentile(spot, Int32(spot.count), 0.6)
        // slide the other eye so that this spot sits at zero, then measure again (less to crop away later)
        let dx = bIsLeft ? still : -still
        al.m.2 += al.m.0 * dx; al.m.5 += al.m.3 * dx
        guard compare() else { return nil }

        var L = bIsLeft ? other : pa, R = bIsLeft ? pa : other
        var dl = bIsLeft ? db : da, dr = bIsLeft ? da : db
        var real = true, main = bIsLeft ? 2 : 1
        var mw = dw, mh = dh
        switch quarter {
        case 2:                                   // upside down: the eyes trade places
            let t = L.turned(2); L = R.turned(2); R = t
            let td = turned(dl, dw, dh, 2); dl = turned(dr, dw, dh, 2); dr = td
            main = 3 - main
        case 1, 3:                                // upright phone: lenses sit above each other → keep the depth, work out a sideways eye
            real = false; main = 1
            let k = Float(W) / Float(H)
            L = pa.turned(quarter)
            dl = turned(da, dw, dh, quarter).map { $0 * k }
            mw = dh; mh = dw
            R = Pixels(w: L.w, h: L.h)
            dr = dl
            bc_sheet(L.data, Int32(L.w), Int32(L.h), sheet(dl, mw, mh), Int32(mw), Int32(mh), 1, 0, 0, 1, &R.data)
        default: break
        }

        // crop pictures + depth to the chosen shape
        let sx = cx * mw / uw, sy = cy * mh / uh, sw = max(8, cw * mw / uw), sh = max(8, ch * mh / uh)
        let grow = Float(uw) / Float(cw)
        func cut(_ v: [Float]) -> [Float] {
            var o = [Float](); o.reserveCapacity(sw * sh)
            for y in 0..<sh { for x in 0..<sw { o.append(v[(sy + y) * mw + sx + x] * grow) } }
            return o
        }
        let cl = cut(dl), cr = cut(dr)
        let lo = bc_percentile(cl, Int32(cl.count), 0.005), hi = bc_percentile(cl, Int32(cl.count), 0.995)
        return StereoPair(left: L.cropped(x: cx, y: cy, w: cw, h: ch), right: R.cropped(x: cx, y: cy, w: cw, h: ch), dl: cl, dr: cr,
                          info: Info(dw: sw, dh: sh, lo: lo, hi: max(hi, lo + 0.002), d0: 0, swapped: swapped, circle: circle, real: real, main: main))
    }

    /// Eyes exchanged (near becomes far).
    func exchanged() -> StereoPair {
        var p = self
        p.left = right; p.right = left
        p.dl = dr.map { -$0 }; p.dr = dl.map { -$0 }
        p.info.lo = -info.hi; p.info.hi = -info.lo; p.info.d0 = -info.d0
        p.info.swapped.toggle()
        p.info.main = 3 - mainEye
        return p
    }

    // MARK: views

    static let depthNames = ["SOFT", "NORMAL", "STRONG"]

    /// How far the viewpoint travels when tilting (1 = from one lens to the other), around the main lens: at rest it is the untouched photo.
    static func span(_ i: Info, strength: Int) -> Float {
        let k = max(0, min(2, strength))
        let wanted: [Float] = [0.02, 0.035, 0.055], longest: [Float] = [1.0, 1.5, 2.2]
        let reach: Float = wanted[k] / max(0.002, i.hi - i.lo)
        return max(0.4, min(longest[k], reach))
    }

    /// Enlarged just enough that no empty edge ever shows.
    static func zoom(_ i: Info, span: Float) -> Float {
        let far: Float = max(abs(i.lo - i.d0), abs(i.hi - i.d0))
        let m: Float = min(0.06, 0.5 * span * far)
        return 1 / (1 - 2 * m)
    }

    // MARK: spatial photo (opens as a spatial photo in Apple Photos)

    func spatialHEIC(exif: [CFString: Any]?) -> Data? {
        guard let l = left.cgImage, let r = right.cgImage else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.heic.identifier as CFString, 2,
                                                         [kCGImagePropertyPrimaryImage: 0] as CFDictionary) else { return nil }
        let w = Double(left.w), h = Double(left.h)
        let focal = Double(Self.width) * 0.676         // 24 mm lens on the full 4:3 picture
        let shift = Int(max(-0.1, min(0.1, Double(info.hi))) * 1e4)
        func props(_ isLeft: Bool) -> CFDictionary {
            var p: [CFString: Any] = [
                kCGImagePropertyGroups: [
                    kCGImagePropertyGroupIndex: 0,
                    kCGImagePropertyGroupType: kCGImagePropertyGroupTypeStereoPair,
                    (isLeft ? kCGImagePropertyGroupImageIsLeftImage : kCGImagePropertyGroupImageIsRightImage): true,
                    kCGImagePropertyGroupImageDisparityAdjustment: shift
                ] as [CFString: Any],
                kCGImagePropertyHEIFDictionary: [
                    kIIOMetadata_CameraExtrinsicsKey: [
                        kIIOCameraExtrinsics_Position: (isLeft ? [0, 0, 0] : [0.0192, 0, 0]) as [Double],
                        kIIOCameraExtrinsics_Rotation: [1, 0, 0, 0, 1, 0, 0, 0, 1] as [Double]
                    ] as [CFString: Any],
                    kIIOMetadata_CameraModelKey: [
                        kIIOCameraModel_Intrinsics: [focal, 0, w / 2, 0, focal, h / 2, 0, 0, 1] as [Double],
                        kIIOCameraModel_ModelType: kIIOCameraModelType_SimplifiedPinhole
                    ] as [CFString: Any]
                ] as [CFString: Any],
                kCGImagePropertyHasAlpha: false,
                kCGImageDestinationLossyCompressionQuality: 0.92
            ]
            if isLeft, let exif { p[kCGImagePropertyExifDictionary] = exif }
            return p as CFDictionary
        }
        CGImageDestinationAddImage(dst, l, props(true))
        CGImageDestinationAddImage(dst, r, props(false))
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    /// Both eyes of a spatial photo taken with Apple's camera (nil: an ordinary photo).
    static func eyes(of data: Data) -> (CIImage, CIImage)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyProperties(src, nil) as? [CFString: Any],
              let groups = all[kCGImagePropertyGroups] as? [[CFString: Any]],
              let g = groups.first(where: { ($0[kCGImagePropertyGroupType] as? String) == (kCGImagePropertyGroupTypeStereoPair as String) }),
              let li = g[kCGImagePropertyGroupImageIndexLeft] as? Int, let ri = g[kCGImagePropertyGroupImageIndexRight] as? Int else { return nil }
        func eye(_ i: Int) -> CIImage? {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
            let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let o = (p?[kCGImagePropertyOrientation] as? UInt32).flatMap { CGImagePropertyOrientation(rawValue: $0) } ?? .up
            let im = CIImage(cgImage: cg).oriented(o)
            return im.transformed(by: CGAffineTransform(translationX: -im.extent.minX, y: -im.extent.minY))
        }
        guard let l = eye(li), let r = eye(ri) else { return nil }
        return (l, r)
    }
}

/// 3D pictures as the app needs them (both eyes + depth), next to the ordinary copy in Photos.
enum StereoStore {
    private static let root: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stereo")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static func put(_ p: Pixels, _ u: URL) -> Bool {
        guard let cg = p.cgImage, let d = UIImage(cgImage: cg).jpegData(compressionQuality: 0.93) else { return false }
        return (try? d.write(to: u)) != nil
    }

    static func save(_ p: StereoPair) -> String? {
        let name = UUID().uuidString, dir = root.appendingPathComponent(name)
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              put(p.left, dir.appendingPathComponent("L.jpg")), put(p.right, dir.appendingPathComponent("R.jpg")) else { return nil }
        let d = p.dl.withUnsafeBytes { Data($0) } + p.dr.withUnsafeBytes { Data($0) }
        guard (try? d.write(to: dir.appendingPathComponent("depth.bin"))) != nil else { return nil }
        saveInfo(p.info, name)
        return name
    }

    static func saveInfo(_ i: StereoPair.Info, _ name: String) {
        if let d = try? JSONEncoder().encode(i) { try? d.write(to: root.appendingPathComponent(name).appendingPathComponent("info.json"), options: .atomic) }
    }

    static func info(_ name: String) -> StereoPair.Info? {
        (try? Data(contentsOf: root.appendingPathComponent(name).appendingPathComponent("info.json"))).flatMap { try? JSONDecoder().decode(StereoPair.Info.self, from: $0) }
    }

    static func load(_ name: String, swap: Bool, ctx: CIContext) -> StereoPair? {
        let dir = root.appendingPathComponent(name)
        guard let j = try? Data(contentsOf: dir.appendingPathComponent("info.json")), let info = try? JSONDecoder().decode(StereoPair.Info.self, from: j),
              let l = CIImage(contentsOf: dir.appendingPathComponent("L.jpg")), let r = CIImage(contentsOf: dir.appendingPathComponent("R.jpg")),
              let d = try? Data(contentsOf: dir.appendingPathComponent("depth.bin")) else { return nil }
        let n = info.dw * info.dh
        guard n > 0, d.count == n * 8 else { return nil }
        let all = d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let w = Int(l.extent.width), h = Int(l.extent.height)
        let p = StereoPair(left: Pixels(l, w: w, h: h, ctx: ctx), right: Pixels(r, w: w, h: h, ctx: ctx),
                           dl: Array(all[0..<n]), dr: Array(all[n..<2 * n]), info: info)
        return info.fixed == true || swap == info.swapped ? p : p.exchanged()
    }

    static func delete(_ name: String) { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
}
