import Photos
import SwiftUI
import UniformTypeIdentifiers

enum EditGroup: String, CaseIterable {
    case gallery = "GALLERY", light = "LIGHTING", color = "COLOR", curve = "CURVE", mix = "COLOR MIX", grade = "GRADING", mask = "MASK", detail = "DETAIL", effect = "EFFECTS",
         look = "LUT", filter = "FILTER", fx = "FX", crop = "CROP", mark = "WATERMARK", preset = "PRESETS"

    var params: [EditParam] {
        switch self {
        case .light: return [EditParam("EXPOSURE", "EXP", div: 20), EditParam("CONTRAST"), EditParam("HIGHLIGHT"), EditParam("LIGHTS"), EditParam("DARKS"), EditParam("SHADOW"), EditParam("WHITES"), EditParam("BLACKS")]
        case .color: return [EditParam("TEMP"), EditParam("TINT"), EditParam("VIBRANCE"), EditParam("SATURATION")]
        case .curve: return EditParam.points.map { EditParam($0, "C" + $0) }
        case .mix: return EditParam.hueNames.enumerated().map { EditParam($0.element, "X" + $0.element, hue: $0.offset) }
        case .grade: return [EditParam("LUM", "GL"), EditParam("BLEND", lo: 0, def: 50), EditParam("BALANCE")]
        case .detail: return [EditParam("SHARPEN", lo: 0), EditParam("RADIUS", lo: 0, def: 25), EditParam("MASKING", lo: 0), EditParam("NOISE", lo: 0), EditParam("COLOR NR", lo: 0)]
        case .effect: return [EditParam("TEXTURE"), EditParam("CLARITY"), EditParam("DEHAZE"), EditParam("VIGNETTE"), EditParam("VIG SIZE", "VIGS"), EditParam("VIG FEATHER", "VIGF"), EditParam("VIG SHAPE", "VIGR"), EditParam("GRAIN", lo: 0), EditParam("GRAIN SIZE", lo: 0, def: 30)]
        case .look: return [EditParam("AMOUNT", "LOOKA", lo: 0, def: 100)]
        case .filter: return [EditParam("AMOUNT", "FILA", lo: 0, def: 100)]
        case .fx: return [EditParam("AMOUNT", "FXA", lo: 0, def: 100)]
        case .crop: return [EditParam("ANGLE", "ANG", lo: -450, hi: 450, div: 10)]
        case .mark: return [EditParam("SIZE", "MKS", lo: 0, def: 50)]
        case .preset, .mask, .gallery: return []
        }
    }
    /// Every tool keeps its own sound.
    var sound: String {
        if self == .mask { return "menu13" }
        if self == .gallery { return "menu12" }
        return "menu\(Self.allCases.filter { $0 != .mask && $0 != .gallery }.firstIndex(of: self) ?? 0)"
    }
    var modes: [String] {
        switch self {
        case .curve: return ["RGB", "RED", "GREEN", "BLUE"]
        case .mix: return ["HUE", "SAT", "LUM"]
        case .gallery: return ["ALL", "CAMERA", "SAFELIGHT"]
        default: return []
        }
    }
}

enum EditPage { case tools, save, leave, note(String) }
enum EditGround: Int, CaseIterable { case black, dark, grey, white
    var color: Color { [Color.black, Color(white: 0.086), Color(white: 0.5), Color.white][rawValue] }
    var light: Bool { self == .grey || self == .white }
}

/// The open EDIT page ("SAFELIGHT"). The camera is switched off for as long as this exists.
final class EditModel: ObservableObject {
    let shot: ShotRecord
    private weak var cam: CameraModel?
    private let ctx = CIContext(options: [.cacheIntermediates: true])
    private let q = DispatchQueue(label: "bcam.edit", qos: .userInteractive)

    @Published var recipe = EditRecipe() { didSet { if comparing { comparing = false } } }      // any change shows the result again
    @Published private(set) var picture: CGImage?
    @Published private(set) var hist = [Float](repeating: 0, count: 48)
    @Published private(set) var thumbs: [String: CGImage] = [:]
    @Published private(set) var undoStack: [EditRecipe] = []
    @Published private(set) var redoStack: [EditRecipe] = []
    @Published var group: EditGroup = .light
    @Published var mode: [EditGroup: Int] = [:]
    @Published var point = 0                            // chosen point of the curve
    @Published var freeSel = 0                          // chosen point of a FREE curve
    /// GRADING PRO: 7 wheels (GLOBAL + 6 zones, kept at 3…9) instead of SHADOW / MID / HIGH (0…2).
    var gradePro: Bool { recipe["GPRO"] == 1 }
    /// The chosen wheel, always one that is on show.
    var gradeZone: Int { let z = mode[.grade] ?? 0; return gradePro ? (z < 3 ? 3 : z) : (z > 2 ? 0 : z) }
    func togglePro() {
        let on = !gradePro
        step("tap") { $0["GPRO"] = on ? 1 : 0 }
        mode[.grade] = on ? 3 : 0
        runGlitch(on ? "unfold" : "fold")
    }
    @Published var clipView = false                     // CLIP: blown whites lit red-orange, crushed blacks lit blue (screen only)
    func toggleClip() { clipView.toggle(); Haptics.tick(); Sounds.shared.safe(clipView ? "unfold" : "fold"); refresh() }

    /// Same as Safelight PC's CLIP view: any channel at its top → red-orange; all three at the bottom → blue.
    private static let clipKernel = CIColorKernel(source: """
        kernel vec4 osmkClip(__sample p) {
            vec3 c = p.rgb;
            if (max(c.r, max(c.g, c.b)) >= 0.992) return vec4(1.0, 0.051, 0.010, p.a);
            if (max(c.r, max(c.g, c.b)) <= 0.0004) return vec4(0.010, 0.133, 1.0, p.a);
            return p;
        }
        """)
    static func clipped(_ i: CIImage) -> CIImage { clipKernel?.apply(extent: i.extent, arguments: [i]) ?? i }
    /// FREE ↔ 5 POINTS. Going free starts from the line as it is now (its five points), so nothing jumps.
    func toggleFree(_ md: Int) {
        if recipe.isFree(md) { step("tap") { $0.setFree(md, []) }; return }
        let five = recipe.curve(md)
        let pts = (0...4).map { i -> CGPoint in let x = Double(i) / 4; return CGPoint(x: x, y: Double(bc_edit_curve(five, Float(x)))) }
        step("tap") { r in
            r.setFree(md, pts)
            for p in EditParam.points { r.v["\(md)C\(p)"] = nil }
        }
        freeSel = 2
    }
    @Published var page: EditPage = .tools
    @Published var ground = EditGround(rawValue: UserDefaults.standard.integer(forKey: "bcam.editGround")) ?? .black {
        didSet { UserDefaults.standard.set(ground.rawValue, forKey: "bcam.editGround") } }
    @Published var hidden = false                       // tools folded away, picture large
    /// GALLERY beside the screen (on its side): 0 away, 1 or 2 columns. The photo key changes it.
    @Published var galCols = UserDefaults.standard.object(forKey: "osmk.edit.gallery") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(galCols, forKey: "osmk.edit.gallery") }
    }
    /// GALLERY upright: half the screen, from the bottom.
    @Published var galSheet = false
    @Published var fineNote: String?                    // "FINE 1/4" while a slider is moved finely
    @Published private(set) var before: CGImage?        // the photo without the edit, always ready
    @Published var comparing = false                    // BEFORE instead of the result
    @Published var split = false                        // both at once
    @Published var maskSel = 0
    @Published var maskTab = 0
    @Published var maskPick = true                      // choosing the kind of a new mask
    @Published var maskArm: EditMask.Kind?              // the next drag on the photo makes this one
    @Published var maskShow = false
    @Published var maskHold = false                     // being moved right now: show where it works
    @Published var maskTip: CGPoint?                    // brush under the finger
    @Published var lassoOpen = false                    // LASSO: still taking points (tap the first one, or CLOSE, to finish)
    @Published var lassoSnap = UserDefaults.standard.object(forKey: "osmk.lassoSnap") as? Bool ?? true { didSet { UserDefaults.standard.set(lassoSnap, forKey: "osmk.lassoSnap") } }
    /// Colour of the mask dots: BLUE (OSMK), RED, GREEN, WHITE.
    @Published var maskInk = UserDefaults.standard.integer(forKey: "osmk.maskInk") { didSet { UserDefaults.standard.set(maskInk, forKey: "osmk.maskInk") } }
    static let inkNames = ["BLUE", "RED", "GREEN", "WHITE"]
    static let inks: [Color] = [Color(red: 0.16, green: 0.47, blue: 1), Color(red: 1, green: 0.23, blue: 0.19), Color(red: 0.24, green: 1, blue: 0.48), Color(white: 0.96)]
    private var grey: (data: [UInt8], w: Int, h: Int)?

    /// SNAP: the photo in grey, long side 640, in the untouched photo's shape (u · h, v · h). Made once per photo.
    func snapGrey() -> (data: [UInt8], w: Int, h: Int)? {
        if let grey { return grey }
        guard let s = small else { return nil }
        let k = 640 / max(s.extent.width, s.extent.height)
        let img = s.transformed(by: CGAffineTransform(scaleX: k, y: k))
        let w = max(3, Int(img.extent.width.rounded(.down))), h = max(3, Int(img.extent.height.rounded(.down)))
        var d = [UInt8](repeating: 0, count: w * h)
        let mono = img.applyingFilter("CIPhotoEffectMono")
        d.withUnsafeMutableBytes { b in
            guard let p = b.baseAddress else { return }
            ctx.render(mono, toBitmap: p, rowBytes: w, bounds: CGRect(x: img.extent.minX, y: img.extent.minY, width: CGFloat(w), height: CGFloat(h)), format: .L8, colorSpace: nil)
        }
        grey = (d, w, h)
        return grey
    }
    private(set) var person: PersonMask?
    var sourceSize: CGSize { small?.extent.size ?? CGSize(width: 1, height: 1) }
    var sourceRatio: Double { Double(sourceSize.width / max(1, sourceSize.height)) }
    private var beforeKey: [Double] = []                // q
    private var peekAt = Date.distantPast, peekID = 0
    @Published var glitch = 0
    private var glitchRun = 0
    @Published var hack: HackShot?                      // the page EDIT was pressed on, while it is being torn down
    @Published var intro = true
    @Published var presets: [EditRecipe] = []
    @Published var presetSel: Int?
    static var clipboard: EditRecipe?
    private var wantsPick = false                       // another photo was asked for while this one has unsaved changes
    private(set) var wantsShot: ShotRecord?             // a photo from GALLERY, waiting for SAVE / DISCARD of this one
    static var storedPresets: [EditRecipe] {
        UserDefaults.standard.data(forKey: "bcam.presets").flatMap { try? JSONDecoder().decode([EditRecipe].self, from: $0) } ?? []
    }

    private var full: CIImage?                          // untouched original, full size
    private var small: CIImage?                         // the same at screen size
    private var input: PHContentEditingInput?
    private var saved = EditRecipe()                    // what the photo already looks like
    private var busy = false, again = false, closed = false

    var looks: [Look] { cam?.looks ?? [] }
    var dirty: Bool { recipe != saved }
    var ready: Bool { small != nil }

    init(shot: ShotRecord, cam: CameraModel) {
        self.shot = shot; self.cam = cam
        if let d = UserDefaults.standard.data(forKey: "bcam.presets"), let p = try? JSONDecoder().decode([EditRecipe].self, from: d) { presets = p }
        load()
    }

    // MARK: open

    private static let format = "com.boston.bcam.edit"

    private func load() {
        guard let a = GalleryStore.asset(shot.id) else { fail("ALLOW PHOTOS ACCESS"); return }
        let o = PHContentEditingInputRequestOptions()
        o.isNetworkAccessAllowed = true
        o.canHandleAdjustmentData = { $0.formatIdentifier == Self.format }     // edited here before → we get the untouched original + our recipe back
        a.requestContentEditingInput(with: o) { [weak self] inp, _ in
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                guard let inp, let url = inp.fullSizeImageURL else { self.fail("CAN'T OPEN THIS PHOTO"); return }
                self.input = inp
                if let d = inp.adjustmentData, d.formatIdentifier == Self.format, let r = try? JSONDecoder().decode(EditRecipe.self, from: d.data) {
                    self.recipe = r; self.saved = r
                }
                self.q.async { self.prepare(url) }
            }
        }
    }

    private func fail(_ s: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let cam = self.cam else { return }
            cam.closeEdit(); cam.say(s, 4)
        }
    }

    /// q
    private func prepare(_ url: URL) {
        guard let big = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), big.extent.width > 8, big.extent.height > 8 else { fail("CAN'T OPEN THIS PHOTO"); return }
        let e = big.extent, k = min(1, 1800 / max(e.width, e.height))
        let w = floor(e.width * k), h = floor(e.height * k)
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: w / e.width, y: h / e.height))
        let s = big.transformed(by: t, highQualityDownsample: true).composited(over: big.clampedToExtent().transformed(by: t))
        guard let cg = ctx.createCGImage(s, from: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: EditEngine.space) else { fail("CAN'T OPEN THIS PHOTO"); return }
        let sm = CIImage(cgImage: cg)
        DispatchQueue.main.async {
            guard !self.closed else { return }
            self.full = big; self.small = sm; self.grey = nil
            self.maskPick = self.recipe.masks == nil
            self.refresh()
            if self.recipe.masks?.contains(where: { $0.kind == .person }) == true { self.findPerson { _ in self.refresh() } }
            self.makeThumbs()
        }
    }

    /// Lets iOS look for people (on the phone itself).
    func findPerson(_ done: @escaping (Bool) -> Void) {
        guard let s = small else { done(false); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let p = PersonMask.find(s)
            DispatchQueue.main.async {
                guard let self, !self.closed else { return }
                self.person = p
                done((p?.share ?? 0) > 0.004)
            }
        }
    }

    /// Forgets the step that was just begun.
    func takeBack() { if let r = undoStack.popLast() { recipe = r; maskSel = min(maskSel, max(0, (r.masks?.count ?? 1) - 1)); refresh() } }

    private func makeThumbs() {
        guard let s = small else { return }
        let list = looks
        q.async {
            let e = s.extent, side = min(e.width, e.height)
            let box = CGRect(x: e.midX - side * 0.5, y: e.midY - side * 0.4, width: side, height: side * 0.86).intersection(e)
            let k = 260 / box.width
            let t = s.cropped(to: box).transformed(by: CGAffineTransform(translationX: -box.minX, y: -box.minY).concatenating(CGAffineTransform(scaleX: k, y: k)), highQualityDownsample: true)
            let area = CGRect(x: 0, y: 0, width: floor(box.width * k), height: floor(box.height * k))
            guard let base = self.ctx.createCGImage(t, from: area, format: .RGBA8, colorSpace: EditEngine.space) else { return }
            let b = CIImage(cgImage: base)
            var out: [String: CGImage] = [:]
            for l in list { if self.closed { return }; out[l.id] = l.data == nil ? base : self.ctx.createCGImage(l.apply(b), from: b.extent, format: .RGBA8, colorSpace: EditEngine.space) }
            DispatchQueue.main.async { self.thumbs = out }
        }
    }

    // MARK: draw (one at a time; the newest wish wins)

    var cropping: Bool {
        if case .tools = page { return group == .crop && !hidden }
        return false
    }

    func refresh() {
        guard let s = small else { return }
        if busy { again = true; return }
        busy = true; again = false
        let r = recipe
        let crop = !cropping, list = looks
        var plain = EditRecipe()
        plain.ratio = r.ratio; plain.rot = r.rot; plain.flip = r.flip; plain.cx = r.cx; plain.cy = r.cy; plain.size = r.size; plain.fw = r.fw; plain.fh = r.fh; plain["ANG"] = r["ANG"]
        let key: [Double] = [Double(r.ratio), Double(r.rot), r.flip ? 1 : 0, r.cx, r.cy, r.size, Double(r["ANG"]), crop ? 1 : 0, r.fw ?? -1, r.fh ?? -1]
        let info = markInfo(look: r.look), marked = !masking, person = self.person, clip = clipView
        q.async {
            let shaped = EditEngine.geometry(s, r, crop: crop)
            let styled = EditEngine.style(shaped, r, looks: list, fine: false, frame: MaskFrame(source: s.extent.size, crop: crop), person: person)
            let shown = clip ? Self.clipped(styled) : styled
            var cg = self.ctx.createCGImage(shown, from: styled.extent.integral, format: .RGBA8, colorSpace: EditEngine.space)
            let h = Self.histogram(styled, self.ctx)
            if crop, marked, r.mark > 0, let c = cg { cg = Watermark.render(c, style: WatermarkStyle(rawValue: r.mark) ?? .off, info: info, scale: Self.markScale(r), theme: Self.markTheme(r)) ?? c }
            var old: CGImage?
            if key != self.beforeKey {                  // only when the shape changes
                self.beforeKey = key
                let p = crop && plain.isCircle ? EditEngine.style(shaped, plain, looks: [], fine: false) : shaped
                old = self.ctx.createCGImage(p, from: p.extent.integral, format: .RGBA8, colorSpace: EditEngine.space)
            }
            DispatchQueue.main.async {
                self.busy = false
                guard !self.closed else { return }
                if let old { self.before = old }
                if let cg { self.picture = cg }
                self.hist = h
                if self.again { self.refresh() }
            }
        }
    }

    /// The recipe's own material, else the camera's WATERMARK THEME.
    static func markTheme(_ r: EditRecipe) -> WatermarkTheme { WatermarkTheme(rawValue: r["MKT", WatermarkTheme.current.rawValue]) ?? .carbonGloss }

    private static func markScale(_ r: EditRecipe) -> CGFloat { 0.55 + CGFloat(r["MKS", 50]) / 100 * 0.9 }

    private func markInfo(look: String?) -> WatermarkInfo { Self.info(shot, recipe, looks, shot.lib == true ? full?.properties ?? [:] : [:]) }

    private static func histogram(_ img: CIImage, _ ctx: CIContext) -> [Float] {
        let n = 96, e = img.extent
        let s = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: CGFloat(n) / e.width, y: CGFloat(n) / e.height)))
        var px = [UInt8](repeating: 0, count: n * n * 4)
        ctx.render(s, toBitmap: &px, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: EditEngine.space)
        var h = [Float](repeating: 0, count: 48)
        for i in stride(from: 0, to: px.count, by: 4) {
            let y = (Int(px[i]) * 54 + Int(px[i + 1]) * 183 + Int(px[i + 2]) * 19) >> 8
            h[min(47, y * 48 / 256)] += 1
        }
        let soft = h.map { Float(pow(Double($0), 0.55)) }
        let top = max(1, soft.max() ?? 1)
        return soft.map { $0 / top }
    }

    /// Finger on the photo: BEFORE for as long as it stays, and long enough to be seen after a quick tap.
    func peek(_ on: Bool) {
        peekID += 1
        if on {
            guard before != nil, !split, !cropping, !comparing else { return }
            comparing = true; peekAt = Date(); Haptics.tick()
            return
        }
        guard comparing else { return }
        let left = 0.45 - Date().timeIntervalSince(peekAt), id = peekID
        if left <= 0 { comparing = false; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in if let self, id == self.peekID { self.comparing = false } }
    }

    func toggleSplit() {
        comparing = false
        guard split || before != nil else { return }
        split.toggle(); Haptics.tap(); Sounds.shared.safe(split ? "split1" : "split0")
    }

    /// CROP: FREE = any shape, LOCK = the shape it has now stays. Both start from the frame on the screen.
    func looseCrop(lock: Bool) {
        guard let p = picture, cropping else { return }
        step(lock ? "lock" : "free") { $0.loosen(in: CGSize(width: p.width, height: p.height), lock: lock) }
    }

    // MARK: change

    /// Call once before a change (a whole finger movement is one step).
    func checkpoint() {
        undoStack.append(recipe)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack = []
    }

    func change(_ f: (inout EditRecipe) -> Void) {
        var r = recipe
        f(&r)
        guard r != recipe else { return }
        recipe = r
        refresh()
    }

    func step(_ sound: String = "tap", _ f: (inout EditRecipe) -> Void) {
        var r = recipe
        f(&r)
        if r != recipe { checkpoint(); recipe = r; refresh() }          // the same choice again is not an undo step
        Haptics.tick(); Sounds.shared.safe(sound)
    }

    func undo() { guard let r = undoStack.popLast() else { return }; redoStack.append(recipe); recipe = r; refresh(); Haptics.tick(); Sounds.shared.safe("undo"); masksChanged() }
    func redo() { guard let r = redoStack.popLast() else { return }; undoStack.append(recipe); recipe = r; refresh(); Haptics.tick(); Sounds.shared.safe("redo"); masksChanged() }

    private func masksChanged() { maskSel = min(maskSel, max(0, (recipe.masks?.count ?? 1) - 1)); maskArm = nil; if recipe.masks == nil { maskPick = true } else if group == .mask { maskPick = false } }

    func key(_ p: EditParam) -> String {
        switch group {
        case .curve, .mix: return "\(mode[group] ?? 0)" + p.key
        case .grade where p.key == "GL": return "\(gradeZone)GL"
        default: return p.key
        }
    }

    func open(_ g: EditGroup) {
        if case .tools = page, g == group { hidden.toggle(); if hidden { Sounds.shared.safe("fold") } else { runGlitch("unfold") } }
        else { group = g; hidden = false; page = .tools; runGlitch(g.sound)
            if g == .mask { maskPick = recipe.masks == nil; maskArm = nil; maskSel = min(maskSel, max(0, (recipe.masks?.count ?? 1) - 1)) }
        }
        Haptics.tick()
        refresh()
    }

    func touched(_ g: EditGroup) -> Bool {
        let r = recipe
        func any(_ p: (String) -> Bool) -> Bool { r.v.keys.contains(where: p) }
        switch g {
        case .curve: return any { ($0.dropFirst().hasPrefix("C") || $0.dropFirst().hasPrefix("F")) && $0.first?.isNumber == true }
        case .mix: return any { $0.dropFirst().hasPrefix("X") }
        case .grade: return any { ["GS", "GL"].contains(String($0.dropFirst())) }
        case .look: return r.look != nil
        case .filter: return r.mist > 0
        case .fx: return r.fx > 0
        case .crop: return r.cropped || r.rot != 0 || r.flip || r["ANG"] != 0
        case .mark: return r.mark > 0
        case .mask: return r.masks != nil
        case .preset: return false
        default: return g.params.contains { r.v[$0.key] != nil }
        }
    }

    func resetGroup() {
        step("reset") { r in
            switch self.group {
            case .curve: for m in 0..<4 { for p in EditParam.points { r.v["\(m)C\(p)"] = nil }; r.setFree(m, []) }
            case .mix: for m in 0..<3 { for p in EditParam.hueNames { r.v["\(m)X\(p)"] = nil } }
            case .grade: for z in 0..<10 { for k in ["GH", "GS", "GL"] { r.v["\(z)\(k)"] = nil } }; r.v["BLEND"] = nil; r.v["BALANCE"] = nil
            case .look: r.look = nil; r.v["LOOKA"] = nil
            case .filter: r.mist = 0; r.v["FILA"] = nil
            case .fx: r.fx = 0; r.v["FXA"] = nil
            case .crop: r.squareUp(); r.rot = 0; r.flip = false; r.v["ANG"] = nil
            case .mark: r.mark = 0; r.v["MKS"] = nil
            case .preset: r = EditRecipe()
            case .mask: r.masks = nil
            default: for p in self.group.params { r.v[p.key] = nil }
            }
        }
    }

    /// Looks at how the light is spread and opens or tames it.
    func auto() {
        guard let s = small else { return }
        let r0 = recipe
        q.async {
            let g = EditEngine.geometry(s, r0, crop: true), e = g.extent, n = 96
            let t = g.transformed(by: CGAffineTransform(scaleX: CGFloat(n) / e.width, y: CGFloat(n) / e.height))
            var px = [UInt8](repeating: 0, count: n * n * 4)
            self.ctx.render(t, toBitmap: &px, rowBytes: n * 4, bounds: CGRect(x: 0, y: 0, width: n, height: n), format: .RGBA8, colorSpace: EditEngine.space)
            var y: [Double] = []
            for i in stride(from: 0, to: px.count, by: 4) { y.append((Double(px[i]) * 0.2126 + Double(px[i + 1]) * 0.7152 + Double(px[i + 2]) * 0.0722) / 255) }
            y.sort()
            func at(_ p: Double) -> Double { y[Int(p * Double(y.count - 1))] }
            let mid = max(0.02, at(0.5)), lo = at(0.02), hi = at(0.98)
            let ev = max(-1.2, min(1.6, log2(pow(0.42, 2.2) / pow(mid, 2.2)) * 0.38))        // night stays night: only part of the way
            let blown = Double(y.filter { $0 > 0.94 }.count) / Double(y.count), deep = Double(y.filter { $0 < 0.1 }.count) / Double(y.count)
            func c(_ v: Double, _ a: Double, _ b: Double) -> Int { Int(max(a, min(b, v)).rounded()) }
            DispatchQueue.main.async {
                self.step("auto") { r in
                    r["EXP"] = c(ev * 20, -24, 32)
                    r["HIGHLIGHT"] = -c(12 + blown * 600, 0, 70)
                    r["SHADOW"] = c(8 + deep * 90, 0, 60)
                    r["WHITES"] = c((0.95 - hi) * 90, -10, 35)
                    r["BLACKS"] = -c(lo * 260, 0, 30)
                    r["CONTRAST"] = c((0.75 - (hi - lo)) * 60, 0, 25)
                    r["VIBRANCE"] = 12
                }
            }
        }
    }

    // MARK: glitch / intro

    func runGlitch(_ sound: String? = nil) {
        if let sound { Sounds.shared.safe(sound) }
        guard !UIAccessibility.isReduceMotionEnabled else { glitch = 0; return }
        glitch = EPix.runFrames
        glitchRun += 1
        tickGlitch(glitchRun)
    }

    private func tickGlitch(_ id: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.042) { [weak self] in
            guard let self, id == self.glitchRun, self.glitch > 0 else { return }
            self.glitch -= 1
            if self.glitch > 0 { self.tickGlitch(id) }
        }
    }

    func endHack() {
        guard hack != nil else { return }
        hack = nil
        cam?.letEditTurn()
    }

    func endIntro() {
        guard intro else { return }
        withAnimation(.easeInOut(duration: EditIntro.fade)) { intro = false }
        runGlitch()
    }

    // MARK: presets

    private func keepPresets() { if let d = try? JSONEncoder().encode(presets) { UserDefaults.standard.set(d, forKey: "bcam.presets") } }
    func addPreset() { presets.append(recipe.style); if presets.count > 12 { presets.removeFirst() }; presetSel = presets.count - 1; keepPresets(); tell("SAVED AS MY \(presets.count)", "keep") }
    func removePreset() { guard let i = presetSel, presets.indices.contains(i) else { return }; presets.remove(at: i); presetSel = nil; keepPresets(); Haptics.tap(); Sounds.shared.safe("bin") }
    func usePreset(_ i: Int) { presetSel = i; let s = presets[i]; step("mine\(i % 4)") { $0.wear(s) } }
    func copyEdit() { Self.clipboard = recipe.style; tell("EDIT COPIED", "copy") }
    func pasteEdit() { if let c = Self.clipboard { step("paste") { $0.wear(c) } } else { tell("NOTHING COPIED YET", "no") } }

    func tell(_ s: String, _ sound: String) {
        page = .note(s)
        Sounds.shared.safe(sound)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self, case .note(let t) = self.page, t == s else { return }
            self.page = .tools
        }
    }

    // MARK: leave / save

    func close() {
        if dirty { if case .leave = page { return }; page = .leave; hidden = false; runGlitch("warn"); refresh() } else { discard() }
    }
    /// Another photo from the library.
    func choose() {
        if dirty { wantsPick = true; page = .leave; hidden = false; runGlitch("warn"); refresh() } else { cam?.pickPhotos(forEdit: true) }
    }
    func stay() { wantsPick = false; wantsShot = nil; page = .tools; Sounds.shared.safe("unfold") }
    /// The photo key: on its side GALLERY ×1 → ×2 → away; upright the half-screen GALLERY opens.
    func galleryKey(_ land: Bool) {
        if land { galCols = galCols == 0 ? 1 : galCols == 1 ? 2 : 0; Sounds.shared.safe(galCols == 0 ? "fold" : "unfold") }
        else { galSheet.toggle(); Sounds.shared.safe(galSheet ? "unfold" : "fold") }
    }
    /// GALLERY: go on with another photo of the OSUMIKA gallery, without leaving SAFELIGHT.
    func goTo(_ r: ShotRecord) {
        guard r.id != shot.id else { return }
        guard cam?.canEdit(r) == true else { tell("PHOTOS ONLY", "no"); return }
        if dirty { wantsShot = r; page = .leave; hidden = false; runGlitch("warn"); refresh() } else { cam?.switchEdit(to: r) }
    }

    /// EXPORT: the picture as it is now, without saving it to Photos first.
    func export() {
        guard let cam, let src = full else { return }
        let r = recipe, list = looks, s = shot, ctx = cam.ciContext
        let there = (src.properties[kCGImagePropertyGPSDictionary as String] as? [String: Any]) != nil
        let name = s.lib == true ? "BCAM_EDIT" : String(format: "BCAM_%04d_EDIT", s.number)
        cam.export = ExportJob([ExportItem(name: name, hasPlace: there, make: { [person] in Self.finished(src, r, s, list, ctx, person: person) })])
        Sounds.shared.safe("ask")
    }

    /// The whole edit at full size, upright, with the photo's own details.
    static func finished(_ src: CIImage, _ r: EditRecipe, _ shot: ShotRecord, _ list: [Look], _ ctx: CIContext, person: PersonMask? = nil) -> (CIImage, [String: Any]) {
        var props = src.properties
        props[kCGImagePropertyOrientation as String] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            props[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        var img = EditEngine.style(EditEngine.geometry(src, r, crop: true), r, looks: list, fine: true, frame: MaskFrame(source: src.extent.size, crop: true), person: person)
        if r.mark > 0, let cg = ctx.createCGImage(img, from: img.extent.integral, format: .RGBA8, colorSpace: EditEngine.space),
           let m = Watermark.render(cg, style: WatermarkStyle(rawValue: r.mark) ?? .off, info: info(shot, r, list, src.properties), scale: markScale(r), theme: markTheme(r)) { img = CIImage(cgImage: m) }
        return (img.settingProperties(props), props)
    }

    private static func info(_ shot: ShotRecord, _ r: EditRecipe, _ list: [Look], _ props: [String: Any]) -> WatermarkInfo {
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy.MM.dd HH:mm"
        let name = r.look.flatMap { id in list.first { $0.id == id }?.name } ?? shot.look
        var line = shot.meta
        if shot.lib == true {                                            // not our photo: read what its camera wrote
            let ex = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
            var l: [String] = []
            if let t = ex[kCGImagePropertyExifExposureTime as String] as? Double, t > 0 { l.append(CameraModel.shutterLabel(t)) }
            if let i = (ex[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first { l.append("ISO\(i)") }
            if let f = ex[kCGImagePropertyExifFNumber as String] as? Double { l.append("F" + String(format: "%.1f", f)) }
            line = l.joined(separator: " • ")
        }
        return WatermarkInfo(line1: line, look: name, date: df.string(from: shot.date))
    }

    func discard() {
        if wantsPick { wantsPick = false; page = .tools; cam?.pickPhotos(forEdit: true); return }
        if let w = wantsShot { wantsShot = nil; cam?.switchEdit(to: w); return }
        Sounds.shared.safe("close"); cam?.closeEdit() }
    func stop() { closed = true }

    /// `replace`: the photo itself is changed, the untouched original stays inside it (Photos › Revert, or open EDIT again).
    func save(replace: Bool) {
        guard let cam, let src = full, let input else { return }
        page = .note("SAVING")
        let r = recipe, list = looks, shot = self.shot, id = shot.id, person = self.person
        let name = r.look.flatMap { i in list.first { $0.id == i }?.name } ?? shot.look
        let number = cam.shots + 1, meta = shot.meta, heif = cam.fileIdx != 1
        // big pictures need the memory: full quality context that keeps nothing
        cam.processQ.async {
            let ctx = cam.ciContext
            let (img, _) = Self.finished(src, r, shot, list, ctx, person: person)
            let quality = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]

            func done(_ ok: Bool, _ newID: String?) {
                if ok, let n = newID { let rec = ShotRecord(id: n, number: number, date: Date(), meta: meta, look: name, edit: true); GalleryStore.shared.add(rec); WidgetPhoto.newest(rec) }
                DispatchQueue.main.async {
                    guard ok else { self.tell("NOT SAVED", "no"); return }
                    if newID != nil { cam.shots += 1; cam.save() } else { GalleryStore.shared.setLook(id, name) }
                    self.saved = r
                    Sounds.shared.safe("save")
                    if let w = self.wantsShot { self.wantsShot = nil; cam.switchEdit(to: w) } else { cam.closeEdit() }
                    cam.say(newID != nil ? "COPY SAVED" : "SAVED • ORIGINAL KEPT")
                }
            }

            if replace {
                let out = PHContentEditingOutput(contentEditingInput: input)
                guard let d = try? JSONEncoder().encode(r), let asset = GalleryStore.asset(id), let url = try? out.renderedContentURL(for: .jpeg),
                      let jpg = ctx.jpegRepresentation(of: img, colorSpace: EditEngine.space, options: quality), (try? jpg.write(to: url)) != nil else { done(false, nil); return }
                out.adjustmentData = PHAdjustmentData(formatIdentifier: Self.format, formatVersion: "1", data: d)
                PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest(for: asset).contentEditingOutput = out }) { ok, _ in done(ok, nil) }
                return
            }
            let data = heif ? ctx.heifRepresentation(of: img, format: .RGBA8, colorSpace: EditEngine.space, options: quality)
                            : ctx.jpegRepresentation(of: img, colorSpace: EditEngine.space, options: quality)
            guard let data else { done(false, nil); return }
            let place = GalleryStore.asset(id)?.location
            var newID: String?
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: data, options: nil)
                req.location = place
                newID = req.placeholderForCreatedAsset?.localIdentifier
            }) { ok, _ in done(ok && newID != nil, newID) }
        }
    }
}

// MARK: - opening and closing (the camera stays off in between)

extension CameraModel {
    func canEdit(_ r: ShotRecord) -> Bool {
        if r.stereo != nil { return false }
        if let k = editable[r.id] { return k }
        guard let a = GalleryStore.asset(r.id) else { return false }
        let k = a.mediaType == .image
        editable[r.id] = k
        return k
    }

    func openEdit(_ r: ShotRecord) {
        guard edit == nil, canEdit(r), !isRecording else { return }
        Haptics.tap()
        Sounds.shared.prepareSafe()
        let e = EditModel(shot: r, cam: self)
        if !UIAccessibility.isReduceMotionEnabled { e.hack = HackShot.take() }
        edit = e
        if e.hack == nil { letEditTurn() }
    }

    /// Another photo in the open SAFELIGHT (from its GALLERY): no intro, the same ground, still on GALLERY.
    func switchEdit(to r: ShotRecord) {
        guard let old = edit, canEdit(r) else { return }
        old.stop()
        let e = EditModel(shot: r, cam: self)
        e.intro = false; e.ground = old.ground; e.group = .gallery; e.mode[.gallery] = old.mode[.gallery] ?? 0
        edit = e
        e.runGlitch("unfold")
    }

    /// EDIT works both ways, also from CAMERA mode (only after the torn page is gone, it must not turn half way).
    func letEditTurn() {
        guard edit != nil else { return }
        AppDelegate.mask = [.portrait, .landscapeRight]
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    func closeEdit() {
        guard let e = edit else { return }
        e.stop()
        if let i = GalleryStore.shared.items.firstIndex(where: { $0.id == e.shot.id }) { gallerySel = i }       // back on the photo we came from
        galleryZoom = 1
        edit = nil
        applyOrientation()
    }
}
