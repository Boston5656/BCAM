import AppKit
import PhotosUI
import UniformTypeIdentifiers
import CoreImage

/// OSMK • SAFELIGHT for Mac: the same window as Safelight for Windows (MainForm.cs), drawn the same way:
/// a grey body with one big black screen (the photo; the dot panel slides in when a tool is chosen), the LED strip below as the menu,
/// the photos on the left, our own title bar. Every part is drawn once into its own picture and only again when it changes.
final class MainView: NSView, PHPickerViewControllerDelegate {
    // MARK: colours and skins (as MainForm)
    static var BodyC = GColor(94, 94, 94), Lip = GColor(150, 150, 150)
    static let Rim = GColor(26, 26, 26)
    static var Lit = GColor(242, 242, 242)
    static let Dim = GColor(150, 150, 150)
    static let BodyNames = ["SILVER", "BLACK", "WHITE", "METAL BLUE", "METAL RED", "METAL GREY", "METAL BLACK", "CAMERA", "CARBON",
        "LEATHER", "LEATHER BROWN", "LEATHER BLACK", "LEATHER NAVY", "LEATHER BURGUNDY", "LEATHER OLIVE", "CARBON MATTE"]
    static let DotNames = ["WHITE", "RED", "BLUE", "YELLOW", "GREEN", "ORANGE"]
    static let DotColors = [GColor(245, 245, 245), GColor(255, 59, 48), GColor(74, 168, 255), GColor(255, 209, 59), GColor(61, 255, 122), GColor(255, 138, 31)]
    static let BodyFiles: [String?] = [nil, nil, nil, "mblue", "mred", "mgrey", "mblack", "camera", "carbon", "leather", "lbrown", "lblack", "lnavy", "lburgundy", "lolive", "cmatte"]
    static let Red = GColor(229, 72, 59), Green = GColor(52, 199, 89), Led = GColor(255, 186, 80)
    static let Chips = [GColor(255, 77, 61), GColor(255, 138, 31), GColor(255, 209, 59), GColor(61, 255, 122), GColor(61, 232, 224), GColor(74, 168, 255), GColor(168, 122, 255), GColor(255, 94, 196)]
    var BodyC: GColor { MainView.BodyC }
    var Lip: GColor { MainView.Lip }
    var Rim: GColor { MainView.Rim }
    var Lit: GColor { MainView.Lit }
    var Dim: GColor { MainView.Dim }
    var Red: GColor { MainView.Red }
    var Green: GColor { MainView.Green }
    var Led: GColor { MainView.Led }
    var bodyIdx = 0, dotIdx = 0
    var bodyTile: CGImage?
    // TOY SKIN · OSCILLO (Oscillo.swift)
    var oscillo = false, screenPct = 66, knobPs: [(Param, Int)] = [], knobWheel: CGFloat = 0
    // the DYNAMIC intro (Intro.swift)
    var introAt: Date? = Date(), introBm: GBitmap?
    let introLayer = CALayer(), introPour = PourFrame()
    var oscBody: CGImage?, oscBodyKey = "", oscBodyBusy = "", knobBodies: [Int: CGImage] = [:], oscBodyCache: [String: CGImage] = [:], wheelImgs: [Int: CGImage] = [:], oscCurveBg: CGImage?, oscCurveBgKey = "", oscKnobFor = "", oscKnobN = 6, gradePage = 0

    let store = Store.Load()
    var looks: [Look] = []
    var clock: Timer?
    var lastFrame = CACurrentMediaTime(), stepLeft = 0.0

    // photos
    var files: [String] = []
    var view: String?
    var folderMenu = false
    var sel = -1
    var stripScroll: CGFloat = 0, stripTarget: CGFloat = 0, menuScroll: CGFloat = 0
    var screen = "edit"                                      // edit | library | backup
    var libScroll: CGFloat = 0, libTarget: CGFloat = 0, libSize = 1, libHover = -1
    var libCells: [(CGRect, Int)] = []
    func LibAt(_ p: CGPoint) -> Int { for (r, i) in libCells where r.contains(p) { return i }; return -1 }
    var thumbs: [String: CGImage] = [:]
    var thumbOrder: [String] = []
    var thumbAsked = Set<String>()
    var source: Pix?, fast: Pix?, small: Pix?
    var original: CGImage?, shown: CGImage?
    var shownWhole = false
    var hist = [Float](repeating: 0, count: 64), rgbHist = [Float](repeating: 0, count: 192)
    var info = ""
    var markInfo = MarkInfo()
    // ZOOM, sharp: when zoomed in and still, the edit is drawn again from the full-size photo
    var hiSource: Pix?, hiPath = "", hiShown: CGImage?, hiKey = "", hiTicket = 0, hiLoading = false
    var hiTimer: Timer?
    var gesturing = false
    var HiWant: String { (Current ?? "") + "|" + recipe.Json + (clipView ? "|clip" : "") }
    var clipView = false

    // the edit
    var recipe = Recipe()
    var undo: [Recipe] = [], redo: [Recipe] = []
    var saved: [String: Recipe] = [:]
    var presets: [Recipe] = []
    static var clipboard: Recipe?
    var presetSel = -1
    var group = "LIGHTING", page = "tools"
    var panelHidden = true
    var panelIn: CGFloat = 0, panelVel: CGFloat = 0
    var screenIn: CGFloat = 1, screenVel: CGFloat = 0
    var mode: [String: Int] = [:]
    var point = 2, ground = 0
    var groundFrom = GColor.black, groundAt = -1e9
    let GroundMs = 420.0
    var groundAnim = false
    var GroundC: GColor {
        var t = min(max((CACurrentMediaTime() * 1000 - groundAt) / GroundMs, 0), 1)
        t = t * t * (3 - 2 * t)
        let to = Skin.Grounds[ground], f = groundFrom
        return GColor(Int(Double(f.R) + Double(to.R - f.R) * t), Int(Double(f.G) + Double(to.G - f.G) * t), Int(Double(f.B) + Double(to.B - f.B) * t))
    }
    var GroundMoving: Bool { CACurrentMediaTime() * 1000 - groundAt < GroundMs + 20 }
    var split = false, comparing = false
    var zoom: CGFloat = 1, pan = CGPoint.zero
    var fineAcc: CGFloat = 0, fineLast: CGFloat = 0, fineNow = 1
    var glitch = 0, glitchAt = Date()
    var note = "", noteAt = Date.distantPast
    var renderTicket = 0
    var lutThumbs: [Int: CGImage] = [:]
    var pour: PourState?, pourAt: Double?
    let pourLayer = CALayer()                                          // POUR: the change of photo (Intro.swift)
    var halos: [String: HaloAnim] = [:], haloLive = Set<L>()       // HALO (Oscillo.swift): the glow round what is picked
    var lutFor = ""
    var lutScroll: CGFloat = 0, lutMax: CGFloat = 0

    // panel
    var panelScroll: CGFloat = 0, panelTarget: CGFloat = 0
    var screenRect = CGRect.zero, panelRect = CGRect.zero, photoRect = CGRect.zero, imgRect = CGRect.zero, barRect = CGRect.zero, stripRect = CGRect.zero
    var imgW: CGFloat = 0, imgH: CGFloat = 0
    var pb: PanelBuild?
    var halves: [(box: CGRect, img: CGRect)] = []

    // layers
    enum L: CaseIterable { case Title, Strip, Screen, Photo, Panel, Bar }
    final class Layer { var Bmp: GBitmap?; var R = CGRect.zero; var Dirty = true; var Fresh = false; var Hits: [Hit] = [] }
    var layers: [L: Layer] = Dictionary(uniqueKeysWithValues: L.allCases.map { ($0, Layer()) })
    var overlay: [Hit] = []
    var hits: [Hit] = []                                    // the list being filled while drawing (moved into the layer after)

    enum Kind { case Key, Slider, Curve, Wheel, Photo, Crop, Knob }
    final class Hit {
        var R: CGRect; var Click: (() -> Void)?; var Right: (() -> Void)?; var Key: String?; var Kind: MainView.Kind = .Key
        var P: Param?; var Len: CGFloat = 0; var Zone = 0
        init(_ r: CGRect, key: String? = nil, kind: MainView.Kind = .Key, click: (() -> Void)? = nil, right: (() -> Void)? = nil) { R = r; Key = key; Kind = kind; Click = click; Right = right }
    }
    // what the mouse is doing
    var down: Hit?, downAt = CGPoint.zero, rightButton = false, axis = 0, v0 = 0, a0 = 0, scroll0: CGFloat = 0, kept = false, pan0 = CGPoint.zero
    var cropStart = CGRect.zero, cl = false, cr = false, ct = false, cb = false
    var tapKey = "", tapAt = Date.distantPast
    var hover = CGPoint(x: -1, y: -1)
    var pinchZoom: CGFloat = 1

    var Current: String? { sel >= 0 && sel < files.count ? files[sel] : nil }
    static var RecipeFile: String { (Store.ConfigDir as NSString).appendingPathComponent("recipes3.json") }
    static var PresetFile: String { (Store.ConfigDir as NSString).appendingPathComponent("presets3.json") }
    var U: CGFloat = 1
    var px: CGFloat { window?.backingScaleFactor ?? 2 }
    func S(_ x: CGFloat) -> CGFloat { x * U }
    func Snap(_ v: CGFloat) -> CGFloat { (v * px).rounded() / px }
    func P(_ logical: CGFloat) -> CGFloat { max(1, Snap(S(logical))) }
    var Q: CGFloat { max(2, Snap(S(oscillo ? 1.4 : 1.75))) }
    var Mode: Int { mode[group] ?? 0 }
    var Sk: Skin { Skin.Of(ground) }
    var InkOn: GColor { ground >= 2 ? GColor(8, 8, 8) : Lit }
    var InkMid: GColor { ground >= 2 ? GColor(40, 40, 40) : GColor(215, 215, 215) }
    var InkDim: GColor { ground == 3 ? GColor(105, 105, 105) : ground == 2 ? GColor(55, 55, 55) : Dim }
    var Cropping: Bool { page == "tools" && group == "CROP" && !panelHidden }
    var Masking: Bool { page == "tools" && group == "MASK" && !panelHidden }
    var TitleH: CGFloat { S(40) }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func Dirty(_ ls: L...) { for l in ls { layers[l]!.Dirty = true; if oscillo && l == .Panel { layers[.Bar]!.Dirty = true; layers[.Strip]!.Dirty = true } }; needsDisplay = true }
    func Invalidate() { for l in layers.values { l.Dirty = true }; menuL.Dirty = true; popL.Dirty = true; needsDisplay = true }
    func Glitch(_ sound: String? = nil) { if let sound { Sound.Play(sound) }; glitch = EPix.RunFrames; glitchAt = Date(); Dirty(.Panel, .Bar) }
    func Tell(_ s: String, _ sound: String?) { note = s; noteAt = Date(); if let sound { Sound.Play(sound) }; Dirty(.Photo) }
    func Ui(_ a: @escaping () -> Void) { DispatchQueue.main.async(execute: a) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        SetUpLayers()
        if let gv = try? String(contentsOfFile: (Store.ConfigDir as NSString).appendingPathComponent("gallery"), encoding: .utf8), let n = Int(gv.trimmingCharacters(in: .whitespacesAndNewlines)) {
            stripShown = n != 0; stripCols = n == 2 ? 2 : 1
        }
        if let sk = try? String(contentsOfFile: (Store.ConfigDir as NSString).appendingPathComponent("skin"), encoding: .utf8) {
            let p = sk.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if p.count == 2 { bodyIdx = p[0]; dotIdx = p[1] }
        }
        ApplySkin(bodyIdx, dotIdx, false)
        LoadToy()
        if let dir = Res.url("LUTs"), let fs = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for f in fs.filter({ $0.lowercased().hasSuffix(".cube") }).sorted() { if let l = Look.Load(dir.appendingPathComponent(f).path) { looks.append(l) } }
        }
        if let d = try? Data(contentsOf: URL(fileURLWithPath: MainView.RecipeFile)), let v = try? JSONDecoder().decode([String: Recipe].self, from: d) { saved = v }
        if let d = try? Data(contentsOf: URL(fileURLWithPath: MainView.PresetFile)), let v = try? JSONDecoder().decode([Recipe].self, from: d) { presets = v }
        registerForDraggedTypes([.fileURL])
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.Tick() }
        RunLoop.main.add(t, forMode: .common); clock = t
        StartLink()
        files = store.All()
        if !files.isEmpty { Open(0) }
        Glitch()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: animations (as Tick)

    func Tick() {
        if window?.isVisible != true { return }
        if introAt != nil { IntroTick(); return }
        if showIP && Date().timeIntervalSince(ipAt) >= 120 { showIP = false; Invalidate() }
        if qrShow && Date().timeIntervalSince(qrAt) >= 120 { qrShow = false; Invalidate() }
        if pairAnswer != nil && Date().timeIntervalSince(pairAt) > 90 { Answer(false) }
        let now = CACurrentMediaTime() * 1000, dt = min(max(now - lastFrame * 1000, 0), 60)
        lastFrame = now / 1000; stepLeft = min(stepLeft + dt, 80)
        var steps = 0; while stepLeft >= 8 { stepLeft -= 8; steps += 1 }
        let glide = 1 - pow(0.7, CGFloat(dt) / 15)
        if GroundMoving { Dirty(.Screen); groundAnim = true } else if groundAnim { groundAnim = false; Dirty(.Photo) }
        let target: CGFloat = (page != "tools" || !panelHidden) ? 1 : 0
        if abs(panelIn - target) > 0.001 || abs(panelVel) > 0.001 {
            let was = panelIn > 0.01
            for _ in 0..<steps { panelVel = (panelVel + (target - panelIn) * 0.05) * 0.78; panelIn += panelVel }
            if abs(panelIn - target) < 0.003 && abs(panelVel) < 0.003 { panelIn = target; panelVel = 0 }
            if !was { Dirty(.Panel) }
            needsDisplay = true
        }
        if abs(screenIn - 1) > 0.001 || abs(screenVel) > 0.001 {
            for _ in 0..<steps { screenVel = (screenVel + (1 - screenIn) * 0.05) * 0.78; screenIn += screenVel }
            if abs(screenIn - 1) < 0.003 && abs(screenVel) < 0.003 { screenIn = 1; screenVel = 0 }
            needsDisplay = true
        }
        func ease(_ v: inout CGFloat, _ t: CGFloat, _ l: L) { if abs(v - t) > 0.3 { v += (t - v) * glide; Dirty(l) } else if v != t { v = t; Dirty(l) } }
        ease(&stripScroll, stripTarget, .Strip)
        ease(&libScroll, libTarget, .Screen)
        ease(&panelScroll, panelTarget, .Panel)
        if glitch > 0 {
            let left = EPix.RunFrames - Int(Date().timeIntervalSince(glitchAt) * 1000 / 42)
            if left != glitch { glitch = max(0, left); Dirty(.Panel, .Bar) }
        }
        if !note.isEmpty && Date().timeIntervalSince(noteAt) > 3 { note = ""; Dirty(.Photo) }
        // a halo on its way: the parts it is drawn in, again
        if !haloLive.isEmpty { let ls = haloLive; haloLive.removeAll(); for l in ls { Dirty(l) } }
        if pourAt != nil { PourTick() }
    }

    // MARK: photos

    func Open(_ i: Int) {
        if i < 0 || i >= files.count { return }
        if i != sel { Sound.Play("page") }
        // POUR: the change starts from the photo on the screen now
        let wasShown: CGImage? = i != sel && sel >= 0 ? (shown ?? original ?? pour?.new ?? pour?.old) : nil
        sel = i
        if wasShown != nil { StartPour(from: wasShown) }
        OscShowSel()
        let p = files[i]
        recipe = saved[p]?.Copy() ?? Recipe()
        undo.removeAll(); redo.removeAll()
        source = nil; fast = nil; small = nil; original = nil; shown = nil
        hiShown = nil; hiKey = ""; hiSource = nil; hiPath = ""; hiTicket += 1; hiLoading = false
        zoom = 1; pan = .zero; page = "tools"; maskSel = 0; maskPick = recipe.Masks.isEmpty; maskArm = -1; lassoOpen = false
        lutThumbs.removeAll(); lutFor = ""
        info = (p as NSString).lastPathComponent.uppercased()
        Dirty(.Strip, .Title, .Photo, .Panel, .Bar, .Screen)
        if Store.IsVideo(p) { return }
        renderTicket += 1; let ticket = renderTicket
        DispatchQueue.global(qos: .userInitiated).async {
            let img = Files.read(p, 1800), size = Files.size(p)
            var px: Pix?, fx: Pix?, sm: Pix?
            if let img { let a = Pix.from(img); px = a; fx = Engine.Shrink(a, 900); sm = Engine.Shrink(a, 220) }
            let mi = Mark.Read(p, "")
            self.Ui {
                if img == nil { self.Tell("CAN'T OPEN THIS FILE", "no") }
                if ticket != self.renderTicket { return }
                self.original = img; self.source = px; self.fast = fx; self.small = sm; self.markInfo = mi
                if !size.isEmpty { self.info = (p as NSString).lastPathComponent.uppercased() + " • " + size }
                self.Dirty(.Title, .Screen)
                self.Render()
            }
        }
    }

    /// The picture with the edit. `quick`: the small copy (while something is being dragged).
    var rendering = false, renderNext: Bool?
    func Render(_ quick: Bool = false) {
        guard let source else { Dirty(.Photo); return }
        if rendering { renderNext = (renderNext ?? true) && quick; return }
        rendering = true
        let ticket = renderTicket                          // a new photo (Open) makes this one stale
        let r = recipe.Copy(), src = quick && fast != nil ? fast! : source
        let whole = Cropping, list = looks, clip = clipView
        let mi = MarkInfo(); mi.Line1 = markInfo.Line1; mi.Date = markInfo.Date
        mi.Look = r.Look >= 0 && r.Look < looks.count ? looks[r.Look].Name : "STD"
        DispatchQueue.global(qos: .userInitiated).async {
            let o = Engine.Run(src, r, list, crop: !whole, mark: mi)
            let h = Engine.Histogram(o), hr = Engine.HistogramRGB(o)
            if clip { Engine.Clip(o) }
            let bmp = o.cgImage
            self.Ui {
                self.rendering = false
                defer { if let q = self.renderNext { self.renderNext = nil; self.Render(q) } }
                if ticket != self.renderTicket { return }
                self.shown = bmp; self.shownWhole = whole; self.hist = h; self.rgbHist = hr
                self.Dirty(.Photo, .Panel)
                if !quick && self.renderNext == nil { self.WantHi() }
            }
        }
        if group == "TONE FX" && !quick { LutThumbs() }
    }

    func WantHi() {
        hiTimer?.invalidate(); hiTimer = nil
        if zoom > 1.25 && !Cropping { hiTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in self?.MakeHi() } }
    }

    func MakeHi() {
        hiTimer?.invalidate(); hiTimer = nil
        guard let p = Current, zoom > 1.25, !Cropping, !gesturing, source != nil else { return }
        let key = HiWant
        if key == hiKey && hiShown != nil { return }
        hiTicket += 1; let ticket = hiTicket
        let r = recipe.Copy(), list = looks, have = hiPath == p ? hiSource : nil, clip = clipView
        let mi = MarkInfo(); mi.Line1 = markInfo.Line1; mi.Date = markInfo.Date; mi.Look = r.Look >= 0 && r.Look < looks.count ? looks[r.Look].Name : "STD"
        if have == nil { hiLoading = true; Dirty(.Photo) }
        DispatchQueue.global(qos: .userInitiated).async {
            var src = have
            if src == nil, let img = Files.read(p, 8192) { src = Pix.from(img) }
            guard let s = src else { self.Ui { self.hiLoading = false; self.Dirty(.Photo) }; return }
            self.Ui { if self.Current == p { self.hiSource = s; self.hiPath = p } }
            if ticket != self.hiTicket { return }
            let o = Engine.Run(s, r, list, crop: true, mark: mi)
            if clip { Engine.Clip(o) }
            let bmp = o.cgImage
            self.Ui {
                self.hiLoading = false
                if ticket != self.hiTicket || self.HiWant != key { return }
                self.hiShown = bmp; self.hiKey = key; self.Dirty(.Photo)
            }
        }
    }

    func LutThumbs() {
        guard let sm = small else { return }
        let r = recipe.Copy(); r.Look = -1; r.Mark = 0
        let key = (Current ?? "") + r.Json
        if key == lutFor { return }
        lutFor = key
        let list = looks
        DispatchQueue.global(qos: .utility).async {
            for i in -1..<list.count {
                let ri = r.Copy(); ri.Look = i; ri["LOOKA"] = 100
                guard let b = Engine.Run(sm, ri, list).cgImage else { continue }
                self.Ui { if self.lutFor != key { return }; self.lutThumbs[i] = b; self.Dirty(.Panel) }
            }
        }
    }

    func Changed(_ quick: Bool = false) { if !quick { Remember() }; Render(quick); Dirty(.Panel, .Bar, .Screen) }
    func Push() { undo.append(recipe.Copy()); if undo.count > 100 { undo.removeFirst() }; redo.removeAll(); Dirty(.Screen) }
    func Step(_ sound: String?, _ a: () -> Void) { Push(); a(); if let sound { Sound.Play(sound) }; Changed() }

    func Remember() {
        guard let p = Current else { return }
        if recipe.Empty { saved.removeValue(forKey: p) } else { saved[p] = recipe.Copy() }
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(saved) { try? d.write(to: URL(fileURLWithPath: MainView.RecipeFile)) }
        Dirty(.Strip)
    }

    func Undo() { guard let last = undo.popLast() else { return }; redo.append(recipe.Copy()); recipe = last; Sound.Play("undo"); Changed() }
    func Redo() { guard let last = redo.popLast() else { return }; undo.append(recipe.Copy()); recipe = last; Sound.Play("redo"); Changed() }

    func Export(_ dir: String, _ what: String) {
        guard let p = Current, source != nil else { return }
        let r = recipe.Copy(), list = looks
        let mi = MarkInfo(); mi.Line1 = markInfo.Line1; mi.Date = markInfo.Date; mi.Look = r.Look >= 0 && r.Look < looks.count ? looks[r.Look].Name : "STD"
        page = "tools"
        Tell("SAVING…", "ask")
        DispatchQueue.global(qos: .userInitiated).async {
            guard let img = Files.read(p) else { self.Ui { self.Tell("NOT SAVED • CAN'T READ THE PHOTO", "no") }; return }
            let o = Engine.Run(Pix.from(img), r, list, crop: true, mark: mi)
            let name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension + "_OSMK"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            var path = (dir as NSString).appendingPathComponent(name + ".jpg"), i = 1
            while FileManager.default.fileExists(atPath: path) { path = (dir as NSString).appendingPathComponent(name + "_\(i).jpg"); i += 1 }
            Engine.SaveJpeg(o, path)
            let ok = FileManager.default.fileExists(atPath: path)
            self.Ui { if ok { self.Tell(what, "save") } else { self.Tell("NOT SAVED", "no") } }
        }
    }

    /// SAVE COPY: into EDITS of the backup folder; with no backup folder, next to the photo (in EDITS).
    var EditsDir: String { store.Root.isEmpty ? (((Current ?? "") as NSString).deletingLastPathComponent as NSString).appendingPathComponent("EDITS") : store.Edits }

    func ExportTo() {
        let d = NSOpenPanel(); d.canChooseDirectories = true; d.canChooseFiles = false; d.canCreateDirectories = true; d.prompt = "Save here"
        d.message = "Where the edited copy goes"
        guard let w = window else { return }
        d.beginSheetModal(for: w) { r in if r == .OK, let u = d.url { self.Export(u.path, "SAVED IN " + u.lastPathComponent.uppercased()) } }
    }

    func Auto() {
        guard let small else { return }
        let r0 = recipe.Copy(); r0.Look = -1; r0.Mark = 0
        for k in ["EXP", "HIGHLIGHT", "SHADOW", "WHITES", "BLACKS", "CONTRAST", "VIBRANCE"] { r0[k] = Recipe.Def(k) }
        let p = Engine.Run(small, r0, looks)
        var y: [Double] = []; y.reserveCapacity(p.W * p.H)
        for i in stride(from: 0, to: p.D.count, by: 4) { y.append((Double(p.D[i + 2]) * 0.2126 + Double(p.D[i + 1]) * 0.7152 + Double(p.D[i]) * 0.0722) / 255) }
        y.sort()
        func Pq(_ q: Double) -> Double { y[Int(q * Double(y.count - 1))] }
        let mid = max(0.02, Pq(0.5)), lo = Pq(0.02), hi = Pq(0.98)
        let ev = min(max(log2(pow(0.42, 2.2) / pow(mid, 2.2)) * 0.38, -1.2), 1.6)
        let blown = Double(y.filter { $0 > 0.94 }.count) / Double(y.count), deep = Double(y.filter { $0 < 0.1 }.count) / Double(y.count)
        func C(_ v: Double, _ a: Double, _ b: Double) -> Int { Int(min(max(v, a), b).rounded()) }
        Step("auto") {
            recipe["EXP"] = C(ev * 20, -24, 32); recipe["HIGHLIGHT"] = -C(12 + blown * 600, 0, 70); recipe["SHADOW"] = C(8 + deep * 90, 0, 60)
            recipe["WHITES"] = C((0.95 - hi) * 90, -10, 35); recipe["BLACKS"] = -C(lo * 260, 0, 30); recipe["CONTRAST"] = C((0.75 - (hi - lo)) * 60, 0, 25); recipe["VIBRANCE"] = 12
        }
    }

    func ResetGroup() {
        Step("reset") {
            func Clear(_ ks: [String]) { for k in ks { recipe.V.removeValue(forKey: k) } }
            switch group {
            case "CURVE": for m in 0..<4 { Clear(Engine.Points.map { "\(m)C\($0)" }); recipe.SetFree(m, []) }
            case "COLOR": Clear(["TEMP", "TINT", "VIBRANCE", "SATURATION"]); for m in 0..<3 { Clear(Engine.Hues.map { "\(m)X\($0)" }) }
            case "GRADING": for z in 0..<10 { Clear(["\(z)GH", "\(z)GS", "\(z)GL"]) }; Clear(["BLEND", "BALANCE"])
            case "MASK": recipe.Masks.removeAll(); maskSel = 0; maskPick = true
            case "TONE FX": recipe.Look = -1; recipe.Mist = 0; Clear(["LOOKA", "FILA"])
            case "STYLE": recipe.Fx = 0; Clear(["FXA"])
            case "CROP": recipe.SquareUp(); recipe.Rot = 0; recipe.Flip = false; Clear(["ANG"])
            case "WATERMARK": recipe.Mark = 0; Clear(["MKS", "MKT"])
            case "SAVE": recipe = Recipe()
            default: Clear(Engine.Params(group, 0).map { $0.Key })
            }
        }
    }

    func SavePresets() {
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(presets) { try? d.write(to: URL(fileURLWithPath: MainView.PresetFile)) }
    }

    func AddPreset() {
        presets.append(recipe.Style())
        if presets.count > 12 { presets.removeFirst() }
        presetSel = presets.count - 1; SavePresets()
        page = "tools"
        Tell("SAVED AS MY \(presets.count)", "keep")
        Dirty(.Panel)
    }

    func ChooseFolder() {
        folderMenu = false
        let d = NSOpenPanel(); d.canChooseDirectories = true; d.canChooseFiles = false; d.canCreateDirectories = true
        d.message = "Where OSMK BACKUP keeps your photos"; d.prompt = "Use this folder"
        if !store.Root.isEmpty { d.directoryURL = URL(fileURLWithPath: store.Root) }
        guard let w = window else { return }
        d.beginSheetModal(for: w) { r in
            guard r == .OK, let u = d.url else { return }
            self.store.SetRoot(u.path)
            self.ShowFolder(nil)
            self.Tell("BACKUP FOLDER SET", "save")
        }
    }

    func BrowseOther() {
        folderMenu = false
        let d = NSOpenPanel(); d.canChooseDirectories = true; d.canChooseFiles = false; d.message = "Show photos from this folder"
        guard let w = window else { return }
        d.beginSheetModal(for: w) { r in if r == .OK, let u = d.url { self.ShowFolder(u.path) } }
    }

    func ShowFolder(_ dir: String?) {
        view = dir; folderMenu = false; stripScroll = 0; stripTarget = 0
        files = store.All(dir); sel = -1
        source = nil; original = nil; shown = nil
        Sound.Play("fold")
        if !files.isEmpty { Open(0) } else { Invalidate() }
    }

    /// Photos from Finder, the open panel or Mac Photos: copied into IMPORT (in the backup folder, or ~/Pictures/OSMK SAFELIGHT).
    var ImportDir: String {
        let base = store.Root.isEmpty ? (NSSearchPathForDirectoriesInDomains(.picturesDirectory, .userDomainMask, true).first! as NSString).appendingPathComponent("OSMK SAFELIGHT") : store.Root
        return (base as NSString).appendingPathComponent("IMPORT")
    }

    func Import(_ paths: [String], _ move: Bool = false) {
        let dir = ImportDir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var n = 0
        for p in paths where FileManager.default.fileExists(atPath: p) && Store.Media(p) {
            let name = (p as NSString).lastPathComponent, stem = (name as NSString).deletingPathExtension, e = (name as NSString).pathExtension
            var to = (dir as NSString).appendingPathComponent(name), i = 1
            while FileManager.default.fileExists(atPath: to) { to = (dir as NSString).appendingPathComponent("\(stem)_\(i).\(e)"); i += 1 }
            if (try? (move ? FileManager.default.moveItem(atPath: p, toPath: to) : FileManager.default.copyItem(atPath: p, toPath: to))) != nil { n += 1 }
        }
        ShowFolder(dir)
        Tell("IMPORTED \(n)", "save")
    }

    func PickFiles() {
        let d = NSOpenPanel(); d.allowsMultipleSelection = true; d.canChooseDirectories = false
        d.allowedContentTypes = [.image, .movie, .rawImage]
        guard let w = window else { return }
        d.beginSheetModal(for: w) { r in if r == .OK { self.Import(d.urls.map { $0.path }) } }
    }

    /// MAC PHOTOS: the system's picker (no access to the whole library is asked for); the chosen originals are copied into IMPORT.
    func PickPhotos() {
        folderMenu = false
        var c = PHPickerConfiguration()
        c.selectionLimit = 0
        c.preferredAssetRepresentationMode = .current
        let pk = PHPickerViewController(configuration: c)
        pk.delegate = self
        window?.contentViewController?.presentAsSheet(pk)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(nil)
        if results.isEmpty { return }
        Tell("COPYING \(results.count) FROM PHOTOS…", "ask")
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("osmk-photos-" + UUID().uuidString)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        let group = DispatchGroup(), lock = NSLock()
        var got: [String] = []
        for r in results {
            let pr = r.itemProvider
            guard let type = pr.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true || UTType($0)?.conforms(to: .movie) == true }) else { continue }
            group.enter()
            pr.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                defer { group.leave() }
                guard let url else { return }
                let to = (tmp as NSString).appendingPathComponent(String(UUID().uuidString.prefix(6)) + "_" + url.lastPathComponent)
                if (try? FileManager.default.copyItem(atPath: url.path, toPath: to)) != nil { lock.lock(); got.append(to); lock.unlock() }
            }
        }
        group.notify(queue: .main) { self.Import(got, true); try? FileManager.default.removeItem(atPath: tmp) }
    }

    // drag and drop from Finder
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return false }
        var list: [String] = []
        for u in urls {
            var d: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &d), d.boolValue { ShowFolder(u.path); return true }
            list.append(u.path)
        }
        Import(list)
        return true
    }

    func Thumb(_ p: String) -> CGImage? {
        if let t = thumbs[p] { return t }
        if !Store.IsVideo(p) && !thumbAsked.contains(p) {
            thumbAsked.insert(p)
            Thumbs.Ask(p, { b in self.Ui {
                guard let b else { return }
                self.thumbs[p] = b; self.thumbOrder.append(p); self.Trim(); self.Dirty(.Strip); if self.screen != "edit" { self.Dirty(.Screen) }
            } }, { self.Ui { self.thumbAsked.remove(p) } })
        }
        return nil
    }

    func Trim() {
        if thumbs.count <= 1500 { return }
        while thumbs.count > 1200 && !thumbOrder.isEmpty {
            let old = thumbOrder.removeFirst()
            if old == Current { continue }
            thumbs.removeValue(forKey: old); thumbAsked.remove(old)
        }
    }

    /// The thumbnail filling a cell with round corners.
    func Cell(_ g: Graphics, _ p: String, _ r: CGRect) -> Bool {
        guard let t = Thumb(p) else { return false }
        g.save(); g.clip(RoundPath(r, S(10)))
        let k = max(r.width / CGFloat(t.width), r.height / CGFloat(t.height))
        let w = CGFloat(t.width) * k, h = CGFloat(t.height) * k
        g.drawImage(t, CGRect(r.minX + (r.width - w) / 2, r.minY + (r.height - h) / 2, w, h), quality: .medium)
        g.restore()
        return true
    }

    func OpenGroup(_ g: String) {
        let wasCrop = Cropping
        if screen != "edit" && page == "tools" && g == group { screen = "edit"; panelHidden = false; Glitch("unfold") }
        else if page == "tools" && g == group && !oscillo { panelHidden = !panelHidden; if panelHidden { Sound.Play("fold") } else { Glitch("unfold") } }
        else {
            screen = "edit"
            group = g; panelHidden = false; page = "tools"; panelScroll = 0; panelTarget = 0; lutScroll = 0
            Glitch("menu\(min(13, Engine.Groups.firstIndex(of: g) ?? 0))")
            if g == "TONE FX" { LutThumbs() }
            if g == "MASK" { maskPick = recipe.Masks.isEmpty; maskArm = -1; maskSel = min(max(maskSel, 0), max(0, recipe.Masks.count - 1)) }
        }
        if oscillo { panelHidden = false; page = "tools" }
        if Cropping != wasCrop { zoom = 1; pan = .zero; Render() }
        Invalidate()
    }

    // MARK: drawing helpers

    func ScreenBox(_ g: Graphics, _ r: CGRect, _ rad: CGFloat, _ fill: GColor, _ lip: CGFloat = 2) {
        g.fillPath(Lip, RoundPath(CGRect(r.minX - S(2), r.minY - S(2) + S(lip), r.width + S(4), r.height + S(4)), rad + S(2)))
        g.fillPath(Rim, RoundPath(r.inflated(S(2), S(2)), rad + S(2)))
        g.fillPath(fill, RoundPath(r, rad))
    }

    @discardableResult
    func TitlePill(_ g: Graphics, _ right: CGFloat, _ cy: CGFloat, _ t: String, _ on: Bool, _ a: @escaping () -> Void, _ col: GColor? = nil) -> CGRect {
        let p = P(1.25), w = Dots.width(t, p) + S(22), h = S(22)
        let r = CGRect(right - w, cy - h / 2, w, h), path = RoundPath(r, h / 2)
        g.fillPath(on ? (col ?? Red) : GColor(10, 10, 10), path)
        g.drawPath(on ? (col ?? Red) : GColor(60, 60, 60), S(1.2), path)
        Dots.center(g, t, r, p, on ? .black : GColor(205, 205, 205))
        hits.append(Hit(r, click: { Sound.Play("tab1"); a(); self.Invalidate() }))
        return r
    }

    @discardableResult
    func SmallPill(_ g: Graphics, _ x: CGFloat, _ cy: CGFloat, _ t: String, _ on: Bool, _ a: @escaping () -> Void) -> CGRect {
        let p = P(1.25), w = Dots.width(t, p) + S(22), h = S(22)
        let r = CGRect(x, cy - h / 2, w, h), path = RoundPath(r, h / 2)
        g.fillPath(on ? GColor(242, 242, 242) : GColor(10, 10, 10), path)
        g.drawPath(on ? GColor(242, 242, 242) : GColor(70, 70, 70), S(1.2), path)
        Dots.center(g, t, r, p, on ? .black : GColor(215, 215, 215))
        hits.append(Hit(r, click: { Sound.Play("tab1"); a(); self.Invalidate() }))
        return r
    }

    // MARK: layout + layers

    func Arrange(_ W: CGFloat, _ H: CGFloat) {
        if oscillo { ArrangeOscillo(W, H); return }
        let u = min(max(H / 780, 1), 1.6)
        if abs(u - U) > 0.01 { U = u; for l in layers.values { l.Dirty = true } }
        let m = S(14), stripW = stripCols == 2 ? S(290) : S(150), barH = S(42), top = TitleH + S(12)
        stripRect = stripShown ? CGRect(m, top, stripW, H - top - m) : .zero
        let x0 = stripShown ? stripRect.maxX + S(18) : m
        barRect = CGRect(x0, H - m - barH, W - m - x0, barH)
        screenRect = CGRect(x0, top, W - m - x0, barRect.minY - S(12) - top)
        let s = screenRect
        let wide = (group == "CURVE" || group == "GRADING") && page == "tools"
        let pw = wide ? min(S(520), s.width * 0.46) : S(340)
        let slide = (1 - panelIn) * (pw + S(40))
        panelRect = CGRect(s.maxX - S(20) - pw + slide, s.minY + S(14), pw, s.height - S(22))
        let settled: CGFloat = (page != "tools" || !panelHidden) ? 1 : 0
        let right = s.maxX - S(12) - (pw + S(32)) * settled
        photoRect = CGRect(s.minX + S(76), s.minY + S(7), right - s.minX - S(76), s.height - S(14))
    }

    @discardableResult
    func Layered(_ which: L, _ rf: CGRect, _ draw: (Graphics) -> Void) -> Layer { Layered(layers[which]!, rf, draw) }

    @discardableResult
    func Layered(_ l: Layer, _ rf: CGRect, _ draw: (Graphics) -> Void) -> Layer {
        let r = CGRect(x: floor(rf.minX), y: floor(rf.minY), width: ceil(rf.width), height: ceil(rf.height))
        if r.width < 1 || r.height < 1 { return l }
        if let b = l.Bmp, l.R.size == r.size, l.R.origin != r.origin, b.scale == px {
            // only moved (the panel sliding): keep the picture, move its buttons with it
            let dx = r.minX - l.R.minX, dy = r.minY - l.R.minY
            for h in l.Hits { h.R = h.R.offsetBy(dx: dx, dy: dy) }
            l.R = r
        }
        if l.R != r || l.Bmp == nil || l.Bmp!.scale != px {
            l.Bmp = GBitmap(Int(r.width * px), Int(r.height * px), scale: px); l.R = r; l.Dirty = true
        }
        if !l.Dirty { return l }
        guard let bmp = l.Bmp else { return l }
        hits = []
        let g = bmp.graphics
        g.clear(.clear)
        g.save(); g.translate(-r.minX, -r.minY)
        draw(g)
        g.restore()
        bmp.touched()
        l.Hits = hits; hits = []
        l.Dirty = false
        l.Fresh = true
        return l
    }

    // the parts on the graphics card: each part's picture is handed over only when it was drawn again;
    // sliding, the screen dropping in and the clip to the round screen are done by Core Animation
    let bodyLayer = CALayer(), coatLayer = CALayer(), clipLayer = CALayer(), menuLayer = CALayer()
    var caLayers: [L: CALayer] = [:]
    let menuL = Layer()
    var patternFor = ""

    func SetUpLayers() {
        guard let root = layer else { return }
        root.isGeometryFlipped = true
        root.backgroundColor = NSColor.black.cgColor
        for l in [bodyLayer, coatLayer] { root.addSublayer(l) }
        coatLayer.contentsGravity = .resize
        for k: L in [.Title, .Strip, .Bar, .Screen] { let c = CALayer(); caLayers[k] = c; root.addSublayer(c) }
        root.addSublayer(clipLayer)
        clipLayer.masksToBounds = true
        for (b, i) in zip(imgBoxes, imgLayers) {
            b.masksToBounds = true; b.anchorPoint = .zero; b.addSublayer(i); clipLayer.addSublayer(b)
            i.anchorPoint = .zero; i.minificationFilter = .trilinear; i.magnificationFilter = .linear
            for l in [b, i] { l.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()] }
        }
        for k: L in [.Photo, .Panel] { let c = CALayer(); caLayers[k] = c; clipLayer.addSublayer(c) }
        if let pan = caLayers[.Panel] { clipLayer.insertSublayer(pourLayer, below: pan) }
        pourLayer.anchorPoint = .zero; pourLayer.contentsGravity = .resize; pourLayer.isHidden = true; pourLayer.masksToBounds = true; pourLayer.cornerRadius = 0
        pourLayer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        root.addSublayer(menuLayer)
        root.addSublayer(popLayer)
        root.addSublayer(introLayer)
        introLayer.anchorPoint = .zero; introLayer.backgroundColor = NSColor.black.cgColor; introLayer.contentsGravity = .resize
        introLayer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        for c in caLayers.values + [menuLayer, popLayer] { c.contentsGravity = .topLeft; c.anchorPoint = .zero; c.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()] }
        for c in [bodyLayer, coatLayer, clipLayer] { c.anchorPoint = .zero; c.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull()] }
    }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { Compose() }

    func Put(_ k: L, _ l: Layer?, _ off: CGPoint = .zero) {
        guard let c = caLayers[k] else { return }
        guard let l, let b = l.Bmp else { c.isHidden = true; return }
        c.isHidden = false
        if l.Fresh { c.contents = b.image; c.contentsScale = b.scale; l.Fresh = false }
        c.frame = CGRect(l.R.minX + off.x, l.R.minY + off.y, l.R.width, l.R.height)
    }

    func Compose() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if introAt != nil { introLayer.frame = bounds }
        let W = bounds.width, H = bounds.height
        Arrange(W, H)
        // the body: its surface tile (as a pattern, drawn by the system), then (CARBON) the clear coat's reflection
        bodyLayer.frame = bounds; coatLayer.frame = bounds
        if oscillo {
            // OSCILLO: the body is one picture, raised round every screen and key (Oscillo.swift)
            patternFor = ""; coatLayer.isHidden = true
            bodyLayer.backgroundColor = BodyC.cg
            if let img = OscBodyImage(), (bodyLayer.contents as AnyObject?) !== img { bodyLayer.contents = img }
        } else if bodyLayer.contents != nil { bodyLayer.contents = nil; patternFor = "" }
        let key = "\(bodyIdx)|\(U)|\(BodyC.R)"
        if !oscillo && key != patternFor {
            patternFor = key
            if let t = bodyTile { bodyLayer.backgroundColor = NSColor(patternImage: NSImage(cgImage: t, size: NSSize(width: S(256), height: S(256)))).cgColor }
            else { bodyLayer.backgroundColor = BodyC.cg }
            let carbon = MainView.BodyFiles[bodyIdx] == "carbon"
            coatLayer.contents = carbon ? Res.image("Skins/coat_gloss.png") : nil
            coatLayer.isHidden = !carbon
        }

        let lt = Layered(.Title, CGRect(0, 0, W, TitleH), DrawTitle)
        var ls: Layer?
        if stripShown || oscillo { ls = Layered(.Strip, stripRect.inflated(S(4), S(4))) { self.oscillo ? self.DrawOscRow($0, self.stripRect) : self.DrawStrip($0, self.stripRect) } } else { layers[.Strip]!.Hits = [] }
        let lsc = Layered(.Screen, screenRect.inflated(S(4), S(4))) { self.DrawScreen($0, self.screenRect) }
        let editing = screen == "edit"
        var lp: Layer?, lpa: Layer?
        if editing { lp = Layered(.Photo, photoRect, { self.DrawPhoto($0, self.photoRect) }) }
        if oscillo { layers[.Panel]!.Hits = [] } else if editing && panelIn > 0.01 { lpa = Layered(.Panel, panelRect.inflated(S(6), 0), { self.DrawPanel($0, self.panelRect) }) }
        let lb = Layered(.Bar, barRect.inflated(S(2), oscillo ? S(6) : S(3))) { self.oscillo ? self.DrawOscRight($0, self.barRect) : self.DrawBar($0, self.barRect) }

        let lift = ((1 - screenIn) * S(38)).rounded()
        Put(.Title, lt); Put(.Strip, ls); Put(.Bar, lb); Put(.Screen, lsc, CGPoint(0, lift))
        clipLayer.frame = screenRect; clipLayer.cornerRadius = S(24)
        let o = CGPoint(-screenRect.minX, -screenRect.minY)
        for k in 0..<2 {
            if editing, k < photoImgs.count {
                let (img, rr, box) = photoImgs[k]
                imgBoxes[k].isHidden = false
                imgBoxes[k].frame = box.offsetBy(dx: o.x, dy: o.y)
                imgLayers[k].contents = img
                imgLayers[k].frame = rr.offsetBy(dx: -box.minX, dy: -box.minY)
            } else { imgBoxes[k].isHidden = true }
        }
        Put(.Photo, lp, o); Put(.Panel, lpa, o)
        if pourAt != nil { pourLayer.frame = photoRect.offsetBy(dx: o.x, dy: o.y) } else { pourLayer.isHidden = true }
        if folderMenu {
            let ma = MenuAnchor, mr = CGRect(ma.minX - S(6), ma.minY, S(318), ma.height)
            Layered(menuL, mr) { self.DrawMenu($0) }
            if menuL.Fresh, let b = menuL.Bmp { menuLayer.contents = b.image; menuLayer.contentsScale = b.scale; menuL.Fresh = false }
            menuLayer.frame = menuL.R; menuLayer.isHidden = false
            overlay = menuL.Hits
        } else { menuLayer.isHidden = true; overlay = [] }
        if Popping {
            Layered(popL, bounds) { self.DrawPop($0) }
            if popL.Fresh, let b = popL.Bmp { popLayer.contents = b.image; popLayer.contentsScale = b.scale; popL.Fresh = false }
            popLayer.frame = popL.R; popLayer.isHidden = false
            overlay += popL.Hits
        } else { popLayer.isHidden = true }
    }

    /// A ring that pops out of what was pressed (Core Animation: nothing is drawn again for it).
    func Pulse(_ r: CGRect) {
        guard let root = layer else { return }
        let s = CAShapeLayer()
        s.frame = bounds; s.fillColor = nil; s.strokeColor = NSColor.white.cgColor; s.lineWidth = S(1.6)
        let a = r.inflated(S(2), S(2)), b = r.inflated(S(12), S(12))
        let pa = RoundPath(a, min(a.width, a.height) / 2), pbb = RoundPath(b, min(b.width, b.height) / 2)
        s.path = pbb; s.opacity = 0
        root.addSublayer(s)
        CATransaction.begin()
        CATransaction.setCompletionBlock { s.removeFromSuperlayer() }
        let pathA = CABasicAnimation(keyPath: "path"); pathA.fromValue = pa; pathA.toValue = pbb
        let op = CABasicAnimation(keyPath: "opacity"); op.fromValue = 150.0 / 255; op.toValue = 0
        let g = CAAnimationGroup(); g.animations = [pathA, op]; g.duration = 0.26; g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        s.add(g, forKey: "pulse")
        CATransaction.commit()
    }

    // MARK: title bar

    func DrawTitle(_ g: Graphics) {
        let r = CGRect(0, 0, bounds.width, TitleH)
        g.fillRect(GColor(14, 14, 14), r)
        let p = P(1.6), y = r.minY + (r.height - Dots.height(p)) / 2, cy = r.midY
        var x = S(18)
        let brand = "BEWARE"
        Dots.draw(g, brand, x, y, p, oscillo ? Led : Lit); x += Dots.width(brand, p) + S(12)
        g.fillEllipse(Red, x, cy - S(3.5), S(7), S(7))
        x += S(19)
        Dots.draw(g, "SAFELIGHT", x, y, p, Dim); x += Dots.width("SAFELIGHT ", p)
        Dots.draw(g, "フォトエディットシステム", x, y, p, Lit); x += Dots.width("フォトエディットシステム", p) + S(28)

        let kw = S(46)
        var right = r.maxX
        let full = window?.styleMask.contains(.fullScreen) == true
        let keys: [([String], () -> Void, Bool)] = [(EIcon.Close, { self.window?.performClose(nil) }, true),
                                                    (full ? EIcon.Restore : EIcon.Max, { self.window?.toggleFullScreen(nil) }, false),
                                                    (EIcon.Min, { self.window?.miniaturize(nil) }, false)]
        for (icon, act, close) in keys {
            let kr = CGRect(right - kw, r.minY, kw, r.height)
            let over = kr.contains(hover)
            if over { g.fillRect(close ? Red : GColor(40, 40, 40), kr) }
            let ic = EPix(9, 9, Skin.Of(0)); ic.Icon(icon, 0, 0, EPix.On)
            ic.Inks[1] = over && close ? .white : GColor(200, 200, 200)
            let q = P(1.1)
            ic.Draw(g, kr.minX + (kr.width - 9 * q) / 2, cy - 4.5 * q, q)
            hits.append(Hit(kr, key: "caption", click: act))
            right -= kw
        }
        right -= S(10)
        let linked = link.Link != nil, lost = !linked && !link.LostPhone.isEmpty && Date().timeIntervalSince(link.LostAt) < 1800
        let lt = linked ? "● " + link.Link!.Device.uppercased() : lost ? "○ " + link.LostPhone.uppercased() + " • LOST" : link.Busy ? "● " + link.Phone.uppercased() : "○ NO LINK"
        let lpp = P(1.25)
        right -= Dots.width(lt, lpp)
        Dots.draw(g, lt, right, cy - Dots.height(lpp) / 2, lpp, linked || link.Busy ? Green : lost ? Led : Dim)
        hits.append(Hit(CGRect(right - S(4), cy - S(11), Dots.width(lt, lpp) + S(8), S(22)), click: { self.ShowScreen("backup") }))
        right -= S(14)
        right = TitlePill(g, right, cy, Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, Sound.Toggle, GColor(242, 242, 242)).minX - S(8)
        right = TitlePill(g, right, cy, link.Busy ? "↓ BACKUP • \(link.NewFiles)" : "↓ BACKUP", screen == "backup" || link.Busy, { self.ShowScreen("backup") }, link.Busy ? Green : GColor(242, 242, 242)).minX - S(8)
        right = TitlePill(g, right, cy, "LIBRARY", screen == "library", { self.ShowScreen("library") }, GColor(242, 242, 242)).minX - S(8)
        right = TitlePill(g, right, cy, "SETTINGS", page == "settings", ToggleSettings, GColor(242, 242, 242)).minX - S(8)
        if !oscillo { right = TitlePill(g, right, cy, !stripShown ? "GALLERY OFF" : stripCols == 2 ? "GALLERY ×2" : "GALLERY ×1", stripShown, NextGallery, GColor(242, 242, 242)).minX - S(8) }
        right -= S(6)
        let t = Dots.fit(info, right - x, P(1.25))
        Dots.draw(g, t, x + max(0, (right - x - Dots.width(t, P(1.25))) / 2), cy - Dots.height(P(1.25)) / 2, P(1.25), GColor(150, 150, 150))
    }

    // MARK: the big screen: box + keys

    func DrawScreen(_ g: Graphics, _ s: CGRect) {
        ScreenBox(g, s, S(24), GroundC, 1.5)
        g.save(); g.clip(RoundPath(s, S(24)))
        if screen == "library" { DrawLibrary(g, s) } else if screen == "backup" { DrawBackup(g, s) } else if !oscillo { DrawKeys(g, s) }
        g.restore()
    }

    func DrawLibrary(_ g: Graphics, _ s: CGRect) {
        let pad = S(26), hp = P(1.8), cy = s.minY + S(34)
        Dots.draw(g, "LIBRARY", s.minX + pad, cy - Dots.height(hp) / 2, hp, InkOn)
        let x = s.minX + pad + Dots.width("LIBRARY", hp) + S(16)
        let wh = (view == nil ? "ALL PHOTOS" : ((view! as NSString).lastPathComponent).uppercased()) + " • \(files.count)"
        Dots.draw(g, wh, x, cy - Dots.height(P(1.25)) / 2, P(1.25), InkDim)
        var rx = s.maxX - pad
        for (n, k) in [("L", 2), ("M", 1), ("S", 0)] {
            let w = Dots.width(n, P(1.25)) + S(22)
            rx -= w; SmallPill(g, rx, cy, n, libSize == k) { self.libSize = k; self.libTarget = 0; self.libScroll = 0 }; rx -= S(6)
        }
        SmallPill(g, rx - Dots.width("EDIT", P(1.25)) - S(22) - S(10), cy, "EDIT", false) { self.ShowScreen("edit") }

        let area = CGRect(s.minX + pad, s.minY + S(64), s.width - pad * 2, s.height - S(64) - S(14))
        let want = S([150, 210, 290][libSize]), gap = S(12)
        let cols = max(1, Int((area.width + gap) / (want + gap)))
        let cw = floor((area.width - gap * CGFloat(cols - 1)) / CGFloat(cols)), ch = floor(cw * 0.75)
        let rows = (files.count + cols - 1) / cols
        let mx = max(0, CGFloat(rows) * (ch + gap) - gap - area.height)
        libTarget = min(max(libTarget, 0), mx); libScroll = min(max(libScroll, 0), mx)
        if files.isEmpty {
            Dots.draw(g, store.Root.isEmpty ? "PICK THE BACKUP FOLDER IN SETTINGS • OR + IMPORT • OR DROP PHOTOS HERE" : "NO PHOTOS YET • + IMPORT OR DROP PHOTOS HERE", area.minX, area.minY + S(10), P(1.4), InkMid)
            return
        }
        g.save(); g.clip(area.inflated(S(4), S(4)))
        hits.append(Hit(area, key: "lib"))
        let first = max(0, Int(libScroll / (ch + gap)) * cols), last = min(files.count - 1, (Int((libScroll + area.height) / (ch + gap)) + 1) * cols + cols - 1)
        libCells.removeAll()
        if first <= last {
            for i in first...last {
                let cr = CGRect(area.minX + CGFloat(i % cols) * (cw + gap), (area.minY + CGFloat(i / cols) * (ch + gap) - libScroll).rounded(), cw, ch)
                let on = i == sel, over = i == libHover
                libCells.append((cr.intersection(area), i))
                g.fillPath(on ? Red : Rim, RoundPath(cr.inflated(on ? S(2.5) : S(1), on ? S(2.5) : S(1)), S(12)))
                if !Cell(g, files[i], cr) {
                    g.fillPath(GColor(14, 14, 14), RoundPath(cr, S(10)))
                    if Store.IsVideo(files[i]) { Dots.center(g, "VIDEO", cr, P(1.25), InkDim) }
                }
                if saved[files[i]] != nil { g.fillEllipse(Led, cr.maxX - S(14), cr.minY + S(7), S(7), S(7)) }
                if over {
                    let nm = Dots.fit((files[i] as NSString).lastPathComponent.uppercased(), cw - S(16), P(1.1))
                    let band = CGRect(cr.minX, cr.maxY - S(22), cw, S(22))
                    g.save(); g.clip(RoundPath(cr, S(10))); g.fillRect(GColor(a: 170, 0, 0, 0), band); g.restore()
                    Dots.draw(g, nm, band.minX + S(8), band.minY + (band.height - Dots.height(P(1.1))) / 2, P(1.1), .white)
                }
                let k = i
                hits.append(Hit(cr.intersection(area), key: "lib", click: { self.Open(k); self.screen = "edit"; self.Invalidate() }))
            }
        }
        g.restore()
    }

    // MARK: BACKUP, tablet layout: FROM / SAVE TO / DISK on top, NOW and the count in the middle, arrivals and history below

    /// A dark glass card, as the phone's displays: black border and the hard white lip under it.
    func Card(_ g: Graphics, _ r: CGRect, _ rad: CGFloat) {
        g.fillPath(GColor(a: 150, 255, 255, 255), RoundPath(CGRect(r.minX, r.minY + S(1.5), r.width, r.height), rad))
        let path = RoundPath(r, rad)
        g.fillPath(GColor(4, 4, 4), path)
        g.drawPath(GColor(a: 180, 0, 0, 0), S(1), path)
    }

    func LedDots(_ g: Graphics, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ frac: CGFloat, _ c: GColor, _ r: CGFloat) {
        let step = r * 3.2, n = max(4, Int(w / step)), lit = Int((min(max(frac, 0), 1) * CGFloat(n)).rounded())
        let on = CGMutablePath(), off = CGMutablePath()
        for i in 0..<n { (i < lit ? on : off).addEllipse(in: CGRect(x + CGFloat(i) * step + step / 2 - r, y - r, r * 2, r * 2)) }
        g.fillPath(c, on); g.fillPath(GColor(38, 38, 38), off)
    }

    @discardableResult
    func BigPill(_ g: Graphics, _ r: CGRect, _ t: String, _ on: Bool, _ a: @escaping () -> Void) -> CGRect {
        g.fillPath(GColor(a: 150, 255, 255, 255), RoundPath(CGRect(r.minX, r.minY + S(1.5), r.width, r.height), r.height / 2))
        let path = RoundPath(r, r.height / 2)
        g.fillPath(on ? Led : GColor(6, 6, 6), path)
        g.drawPath(GColor(a: 180, 0, 0, 0), S(1), path)
        Dots.center(g, t, r, P(r.height > S(40) ? 1.8 : 1.3), on ? GColor(20, 12, 4) : Led)
        hits.append(Hit(r, click: { Sound.Play("tab1"); a(); self.Invalidate() }))
        return r
    }

    func OpenFolder() { if !store.Root.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: store.Root)) } }
    func OpenFile(_ p: String) { if let k = files.firstIndex(of: p) { Open(k); screen = "edit"; Invalidate() } }

    func DrawBackup(_ g: Graphics, _ s: CGRect) {
        let pad = S(20), gap = S(16), x0 = s.minX + pad, w = s.width - pad * 2
        var y = s.minY + S(18)
        let lp = P(1.25), lh = Dots.height(lp), sp = P(1.05)
        let lk = link.Link != nil, lost = !lk && !link.LostPhone.isEmpty

        // header
        let hp = P(1.8)
        Dots.draw(g, "BACKUP", x0, y, hp, Led)
        let hx = x0 + Dots.width("BACKUP", hp) + S(16), hy = y + Dots.height(hp) / 2
        let st = link.Busy ? "RECEIVING" : lk ? "LINKED" : lost ? "LINK LOST • WAITING FOR IT" : "WAITING FOR THE IPHONE"
        let stc = link.Busy || lk ? Green : lost ? Led : InkDim
        g.fillEllipse(stc, hx, hy - S(4), S(8), S(8))
        Dots.draw(g, st, hx + S(14), hy - lh / 2, lp, stc)
        SmallPill(g, s.maxX - pad - Dots.width("EDIT", P(1.25)) - S(22), hy, "EDIT", false) { self.ShowScreen("edit") }
        y += Dots.height(hp) + S(18)

        // row 1: FROM · SAVE TO · DISK
        let h1 = S(116), cw = (w - gap * 2) / 3
        let c1 = CGRect(x0, y, cw, h1), c2 = CGRect(x0 + cw + gap, y, cw, h1), c3 = CGRect(x0 + (cw + gap) * 2, y, cw, h1)
        for c in [c1, c2, c3] { Card(g, c, S(16)) }
        let ix = S(16), ty = S(14)
        func Head(_ c: CGRect, _ t: String, _ led: GColor?) {
            Dots.draw(g, t, c.minX + ix, c.minY + ty, sp, InkDim)
            if let led { g.fillEllipse(led, c.maxX - S(22), c.minY + ty, S(7), S(7)) }
        }
        Head(c1, "FROM", link.Busy || lk ? Green : lost ? Led : GColor(70, 70, 70))
        let phone = lk ? link.Link!.Device : link.Busy ? link.Phone : lost ? link.LostPhone : "NO IPHONE YET"
        Dots.draw(g, Dots.fit(phone.uppercased(), cw - ix * 2, P(1.6)), c1.minX + ix, c1.minY + S(34), P(1.6), InkOn)
        let sub = link.Busy && link.Speed > 0 ? String(format: "OSUMIKA • %.1f MB/S", link.Speed) : showIP ? "IP " + LinkServer.Address() : lk ? "OSUMIKA • LINKED" : "OSUMIKA → FILE → BACKUP, OR SCAN THE QR"
        Dots.draw(g, Dots.fit(sub, cw - ix * 2, sp), c1.minX + ix, c1.minY + S(60), sp, Led)
        let k1 = SmallPill(g, c1.minX + ix, c1.maxY - S(22), "SHOW QR", false) { self.qrShow = true; self.qrAt = Date(); Sound.Play("unfold") }
        SmallPill(g, k1.maxX + S(8), c1.maxY - S(22), showIP ? "HIDE IP" : "SHOW IP", showIP, ToggleIP)

        Head(c2, "SAVE TO", store.Root.isEmpty ? Red : Green)
        Dots.draw(g, Dots.fit(store.Root.isEmpty ? "NOT CHOSEN" : (store.Root as NSString).lastPathComponent.uppercased(), cw - ix * 2, P(1.6)), c2.minX + ix, c2.minY + S(34), P(1.6), InkOn)
        Dots.draw(g, Dots.fit(store.Root.isEmpty ? "PICK A FOLDER FOR THE PHOTOS" : store.Root.uppercased(), cw - ix * 2, sp), c2.minX + ix, c2.minY + S(60), sp, Led)
        let k2 = SmallPill(g, c2.minX + ix, c2.maxY - S(22), "CHANGE", store.Root.isEmpty, ChooseFolder)
        SmallPill(g, k2.maxX + S(8), c2.maxY - S(22), "OPEN", false, OpenFolder)

        Head(c3, "DISK", nil)
        var free: Int64 = 0, size: Int64 = 0
        if !store.Root.isEmpty, let v = try? URL(fileURLWithPath: store.Root).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            free = v.volumeAvailableCapacityForImportantUsage ?? 0; size = Int64(v.volumeTotalCapacity ?? 0)
        }
        Dots.draw(g, size > 0 ? String(format: "%.0f GB FREE", Double(free) / 1e9) : "—", c3.minX + ix, c3.minY + S(34), P(1.6), InkOn)
        Dots.draw(g, size > 0 ? "USED \((size - free) * 100 / max(1, size)) % OF " + String(format: "%.0f GB", Double(size) / 1e9) : "", c3.minX + ix, c3.minY + S(60), sp, Led)
        LedDots(g, c3.minX + ix, c3.maxY - S(22), cw - ix * 2, size > 0 ? CGFloat(size - free) / CGFloat(size) : 0, size > 0 && free < size / 10 ? Red : Green, S(1.8))
        y += h1 + gap

        // row 3 (bottom) first, so the middle takes what is left
        let h3 = max(S(170), (s.maxY - y) * 0.34), yb = s.maxY - pad - h3
        let hm = yb - gap - y

        // row 2: NOW · count
        let nw = (w - gap) * 0.4
        let cn = CGRect(x0, y, nw, hm), cc = CGRect(x0 + nw + gap, y, w - nw - gap, hm)
        Card(g, cn, S(18)); Card(g, cc, S(18))
        Head(cn, "NOW", link.Busy ? Led : nil)
        let img = CGRect(cn.minX + ix, cn.minY + S(32), cn.width - ix * 2, max(1, cn.height - S(32) - S(62)))
        if let rp = recent.first {
            if !Cell(g, rp, img) { g.fillPath(GColor(14, 14, 14), RoundPath(img, S(12))) }
            hits.append(Hit(img, click: { self.OpenFile(rp) }))
        } else { g.fillPath(GColor(14, 14, 14), RoundPath(img, S(12))) }
        let nowName = !link.Now.isEmpty ? link.Now : recent.first.map { ($0 as NSString).lastPathComponent } ?? "—"
        Dots.draw(g, Dots.fit(nowName.uppercased(), img.width * 0.7, P(1.5)), cn.minX + ix, img.maxY + S(12), P(1.5), Led)
        if link.FileSize > 0 { let t = String(format: "%.1f MB", Double(link.FileSize) / 1048576); Dots.draw(g, t, cn.maxX - ix - Dots.width(t, P(1.5)), img.maxY + S(12), P(1.5), InkOn) }
        LedDots(g, cn.minX + ix, cn.maxY - S(16), cn.width - ix * 2, link.FileSize > 0 ? CGFloat(link.FileGot) / CGFloat(link.FileSize) : 0, Led, S(1.6))

        // the count
        let cx = cc.minX + S(22), cwid = cc.width - S(44)
        var yy = cc.minY + ty
        Dots.draw(g, link.Busy ? "BACKING UP • " + link.Phone.uppercased() : !link.State.isEmpty ? "LAST TIME: " + link.State.uppercased() : "READY", cx, yy, sp, InkDim)
        let kn = "FOLDER KNOWS \(store.Known.formatted()) FILES"
        Dots.draw(g, kn, cc.maxX - S(22) - Dots.width(kn, sp), yy, sp, InkDim)
        yy += S(26)
        let bp = P(min(max(hm / 70, 3.2), 6.5))
        let big = link.Total > 0 ? link.Index.formatted() : link.NewFiles.formatted()
        Dots.draw(g, big, cx, yy, bp, Led)
        yy += Dots.height(bp) + S(12)
        let mp = P(2.2)
        Dots.draw(g, link.Total > 0 ? "/ " + link.Total.formatted() : "NEW", cx, yy, mp, InkMid)
        let frac = link.Total > 0 ? min(max(CGFloat(link.Index) / CGFloat(link.Total), 0), 1) : 0
        let pc = "\(Int(frac * 100)) %"
        Dots.draw(g, pc, cc.maxX - S(22) - Dots.width(pc, mp), yy, mp, Led)
        yy += Dots.height(mp) + S(16)
        LedDots(g, cx, yy, cwid, frac, link.State == "done" && !link.Busy ? Green : Led, S(2.2))
        yy += S(18)
        let spd = link.Busy && link.Speed > 0 ? String(format: "%.1f MB/S", link.Speed) : "\(link.NewFiles.formatted()) NEW • " + String(format: "%.1f MB", Double(link.Bytes) / 1048576)
        Dots.draw(g, spd, cx, yy, P(1.5), InkOn)
        if link.Busy && link.Speed > 0 && link.Index > 0 && link.Total > link.Index {
            let secs = Double(link.Total - link.Index) * (Double(link.Bytes) / Double(link.Index)) / (link.Speed * 1048576)
            let left = secs < 90 ? "ABOUT \(max(1, Int(secs))) SEC LEFT" : secs < 5400 ? "ABOUT \(Int(secs / 60)) MIN LEFT" : String(format: "ABOUT %.1f HR LEFT", secs / 3600)
            Dots.draw(g, left, cc.maxX - S(22) - Dots.width(left, P(1.5)), yy, P(1.5), InkOn)
        }
        Dots.draw(g, Dots.fit("UNFINISHED FILES WAIT AS .PART • A STOPPED BACKUP GOES ON FROM THE SAME PHOTO", cwid, sp), cx, cc.maxY - S(78), sp, InkDim)
        // keys: the linked phone starts, pauses and stops from here
        let kh = S(46), kw = (cwid - S(24)) / 3, ky = cc.maxY - S(18) - kh
        if link.Busy {
            BigPill(g, CGRect(cx, ky, kw, kh), "PAUSE", true) { self.link.Link?.Send(["t": "cmd", "do": "pause"]) }
            BigPill(g, CGRect(cx + kw + S(12), ky, kw, kh), "STOP", false) { self.link.Link?.Send(["t": "cmd", "do": "stop"]) }
        } else {
            let again = link.State == "paused" || link.State == "lost"
            BigPill(g, CGRect(cx, ky, kw, kh), again ? "RESUME" : "BACKUP NOW", lk) {
                if self.link.Link == nil { self.Tell("OPEN OSUMIKA ON THE IPHONE AND LINK FIRST", "no") }
                self.link.Link?.Send(["t": "cmd", "do": again ? "resume" : "backup"])
            }
            BigPill(g, CGRect(cx + kw + S(12), ky, kw, kh), "STOP", false) { self.link.Link?.Send(["t": "cmd", "do": "stop"]) }
        }
        BigPill(g, CGRect(cx + (kw + S(12)) * 2, ky, kw, kh), "OPEN FOLDER", false, OpenFolder)

        // row 3: just arrived · history
        let aw = (w - gap) * 0.66
        let ca = CGRect(x0, yb, aw, h3), ch = CGRect(x0 + aw + gap, yb, w - aw - gap, h3)
        Card(g, ca, S(18)); Card(g, ch, S(18))
        Head(ca, "JUST ARRIVED", nil)
        let nt = "NEWEST →"; Dots.draw(g, nt, ca.maxX - ix - Dots.width(nt, sp), ca.minY + ty, sp, InkDim)
        let th = h3 - S(68), tw = th * 0.9, tg = S(10)
        if recent.isEmpty { Dots.draw(g, "NONE YET", ca.minX + ix, ca.minY + S(40), lp, InkDim) }
        let fit = max(1, Int((ca.width - ix * 2 + tg) / (tw + tg))), shown = min(fit, recent.count)
        for i in 0..<shown {
            let p = recent[shown - 1 - i]                    // oldest left, newest right
            let cr = CGRect(ca.minX + ix + CGFloat(i) * (tw + tg), ca.minY + S(34), tw, th)
            if !Cell(g, p, cr) { g.fillPath(GColor(14, 14, 14), RoundPath(cr, S(9))) }
            if i == shown - 1 { g.drawPath(Led, S(2), RoundPath(cr.inflated(S(3), S(3)), S(11))) }
            Dots.draw(g, Dots.fit(((p as NSString).lastPathComponent as NSString).deletingPathExtension.uppercased(), tw, P(0.9)), cr.minX, cr.maxY + S(8), P(0.9), InkDim)
            hits.append(Hit(cr, click: { self.OpenFile(p) }))
        }
        Head(ch, "HISTORY", nil)
        let hist = store.History(max(1, Int((h3 - S(40)) / S(40))))
        if hist.isEmpty { Dots.draw(g, "NOTHING YET", ch.minX + ix, ch.minY + S(40), lp, InkDim) }
        var hy2 = ch.minY + S(38)
        for (when, what) in hist {
            let col = what.hasPrefix("DONE") ? Green : Led
            g.fillEllipse(col, ch.minX + ix, hy2 + S(3), S(7), S(7))
            Dots.draw(g, when, ch.minX + ix + S(16), hy2, lp, InkOn)
            Dots.draw(g, Dots.fit(what, ch.width - ix * 2 - S(16), sp), ch.minX + ix + S(16), hy2 + lh + S(6), sp, col)
            hy2 += S(40)
        }
    }

    // MARK: the linked iPhone: pairing, the IP, the QR

    var recent: [String] = []
    var link: LinkServer!
    var pairAnswer: ((Bool) -> Void)?, pairDevice = "", pairCode = "", pairAt = Date()
    var showIP = false, ipAsk = false, qrShow = false, ipAt = Date(), qrAt = Date()
    let popL = Layer(), popLayer = CALayer()
    var Popping: Bool { pairAnswer != nil || ipAsk || qrShow }

    func StartLink() {
        link = LinkServer(store)
        link.Status = { [weak self] s in self?.Tell(s, nil); self?.Dirty(.Screen, .Title) }
        link.Progress = { [weak self] in guard let self else { return }; if self.screen == "backup" { self.Dirty(.Screen) }; self.Dirty(.Title) }
        link.LinkChanged = { [weak self] in guard let self else { return }; Sound.Play(self.link.Link != nil ? "unfold" : "fold"); self.Invalidate() }
        link.AskPair = { [weak self] dev, code, answer in
            guard let self else { answer(false); return }
            self.pairAnswer?(false)
            self.pairAnswer = answer; self.pairDevice = dev; self.pairCode = code; self.pairAt = Date()
            Sound.Play("unfold"); NSApp.activate(ignoringOtherApps: true); self.window?.makeKeyAndOrderFront(nil); self.Invalidate()
        }
        link.Arrived = { [weak self] p in
            guard let self else { return }
            self.recent.insert(p, at: 0); if self.recent.count > 40 { self.recent.removeLast() }
            if self.view == nil {
                let keep = self.Current
                self.files.insert(p, at: 0)
                if let keep { self.sel = self.files.firstIndex(of: keep) ?? self.sel }
                self.Dirty(.Strip)
            }
            self.Dirty(.Title, .Screen)
        }
        do { try link.Start() } catch { note = "PORT \(LinkServer.Port) BUSY • " + error.localizedDescription.uppercased(); noteAt = Date() }
    }

    func Answer(_ yes: Bool) { pairAnswer?(yes); pairAnswer = nil; Sound.Play(yes ? "save" : "fold"); Invalidate() }

    /// The IP is private: showing it asks first (with a warning), and it hides again by itself after 2 minutes.
    func ToggleIP() {
        if showIP { showIP = false; Sound.Play("fold") } else { ipAsk = true; Sound.Play("unfold") }
        Invalidate()
    }

    func DrawPop(_ g: Graphics) {
        let W = bounds.width, H = bounds.height
        if pairAnswer != nil { DrawPair(g, W, H) } else if ipAsk { DrawIpAsk(g, W, H) } else if qrShow { DrawQrPop(g, W, H) }
    }

    func DrawPair(_ g: Graphics, _ W: CGFloat, _ H: CGFloat) {
        hits.append(Hit(CGRect(0, 0, W, H), key: "pairblock"))
        g.fillRect(GColor(a: 190, 0, 0, 0), CGRect(0, 0, W, H))
        let cw = S(480), ch = S(300), r = CGRect((W - cw) / 2, (H - ch) / 2, cw, ch)
        let path = RoundPath(r, S(18)); g.fillPath(GColor(12, 12, 12), path); g.drawPath(GColor(80, 80, 80), S(1.2), path)
        let tp = P(1.5), head = pairDevice.uppercased() + " WANTS TO LINK"
        Dots.draw(g, head, r.minX + (cw - Dots.width(head, tp)) / 2, r.minY + S(26), tp, Lit)
        let sub = "THE SAME CODE IS ON THE IPHONE"
        Dots.draw(g, sub, r.minX + (cw - Dots.width(sub, P(1.1))) / 2, r.minY + S(52), P(1.1), Dim)
        let bw = S(62), gap = S(14), x0 = r.minX + (cw - (4 * bw + 3 * gap)) / 2, by = r.minY + S(80)
        let digits = Array(pairCode)
        for i in 0..<4 {
            let cr = CGRect(x0 + CGFloat(i) * (bw + gap), by, bw, S(78))
            let p = RoundPath(cr, S(10)); g.fillPath(GColor(4, 4, 4), p); g.drawPath(GColor(70, 70, 70), S(1), p)
            Dots.center(g, i < digits.count ? String(digits[i]) : "-", cr, P(4.2), Led)
        }
        for (wl, wy) in [("ALLOW ONLY IF THIS IS YOUR OWN IPHONE.", S(170)), ("NEVER SHARE THIS CODE OR READ IT OUT TO ANYONE.", S(188))] {
            Dots.draw(g, wl, r.minX + (cw - Dots.width(wl, P(1.05))) / 2, r.minY + wy, P(1.05), Led)
        }
        func Key(_ t: String, _ x: CGFloat, _ yes: Bool) {
            let kr = CGRect(x, r.maxY - S(54), S(130), S(34)), p = RoundPath(kr, kr.height / 2)
            g.fillPath(yes ? Green : GColor(10, 10, 10), p); g.drawPath(yes ? Green : GColor(90, 90, 90), S(1.2), p)
            Dots.center(g, t, kr, P(1.4), yes ? .black : Lit)
            hits.append(Hit(kr, click: { self.Answer(yes) }))
        }
        Key("ALLOW", r.midX - S(140), true)
        Key("NO", r.midX + S(10), false)
    }

    func DrawIpAsk(_ g: Graphics, _ W: CGFloat, _ H: CGFloat) {
        hits.append(Hit(CGRect(0, 0, W, H), key: "pairblock"))
        g.fillRect(GColor(a: 190, 0, 0, 0), CGRect(0, 0, W, H))
        let cw = S(560), ch = S(300), r = CGRect((W - cw) / 2, (H - ch) / 2, cw, ch)
        let path = RoundPath(r, S(18)); g.fillPath(GColor(12, 12, 12), path); g.drawPath(Led, S(1.2), path)
        var y = r.minY + S(26)
        let x = r.minX + S(28), lp = P(1.25)
        Dots.draw(g, "SHOW THE IP ADDRESS?", x, y, P(1.6), Led); y += S(40)
        for line in ["YOUR IP ADDRESS IS PRIVATE. IT SAYS WHERE THIS MAC IS", "ON YOUR NETWORK.", "DON'T SHOW IT, SCREENSHOT IT, STREAM IT OR SEND IT",
                     "TO ANYONE. USE IT ONLY TO LINK YOUR OWN IPHONE.", "IT HIDES AGAIN BY ITSELF AFTER 2 MINUTES."] {
            Dots.draw(g, line, x, y, lp, GColor(220, 220, 220)); y += S(24)
        }
        func Key(_ t: String, _ kx: CGFloat, _ yes: Bool) {
            let kr = CGRect(kx, r.maxY - S(54), S(150), S(34)), p = RoundPath(kr, kr.height / 2)
            g.fillPath(yes ? Led : GColor(10, 10, 10), p); g.drawPath(yes ? Led : GColor(90, 90, 90), S(1.2), p)
            Dots.center(g, t, kr, P(1.4), yes ? .black : Lit)
            hits.append(Hit(kr, click: { self.ipAsk = false; if yes { self.showIP = true; self.ipAt = Date() }; Sound.Play(yes ? "save" : "fold"); self.Invalidate() }))
        }
        Key("I UNDERSTAND", r.midX - S(160), true)
        Key("CANCEL", r.midX + S(10), false)
    }

    /// The QR in the middle of the screen, big, on a dark veil; what not to do with it underneath. Click anywhere = close.
    func DrawQrPop(_ g: Graphics, _ W: CGFloat, _ H: CGFloat) {
        hits.append(Hit(CGRect(0, 0, W, H), key: "qrpop", click: { self.qrShow = false; Sound.Play("fold"); self.Invalidate() }))
        g.fillRect(GColor(a: 225, 0, 0, 0), CGRect(0, 0, W, H))
        var box = floor(min(W, H) * 0.42), qy = H * 0.5 - box * 0.62
        if let m = QR("osmk:" + LinkServer.Address() + ":\(LinkServer.Port):" + LinkServer.MachineName) {
            let qn = m.count, cell = floor(box / CGFloat(qn + 8)), side = cell * CGFloat(qn + 8), qx = ((W - side) / 2).rounded()
            box = side
            g.fillRect(.white, CGRect(qx, qy, side, side))
            let dark = CGMutablePath()
            for r in 0..<qn { for c in 0..<qn where m[r][c] { dark.addRect(CGRect(qx + CGFloat(c + 4) * cell, qy + CGFloat(r + 4) * cell, cell, cell)) } }
            g.fillPath(.black, dark, smooth: false)
        } else { qy = H * 0.4 }
        var y = qy + box + S(26)
        let lp = P(1.35)
        func Line(_ t: String, _ c: GColor, _ p: CGFloat) { Dots.draw(g, t, (W - Dots.width(t, p)) / 2, y, p, c); y += Dots.height(p) + S(12) }
        Line("SCAN WITH OSUMIKA ON YOUR OWN IPHONE", Lit, P(1.6))
        y += S(6)
        Line("THIS CODE HOLDS YOUR MAC'S PRIVATE IP ADDRESS.", Led, lp)
        Line("DON'T SHOW IT, SCREENSHOT IT, STREAM IT OR SEND IT TO ANYONE.", GColor(220, 220, 220), lp)
        Line("IT CLOSES BY ITSELF AFTER 2 MINUTES • CLICK ANYWHERE TO CLOSE", Dim, P(1.15))
    }

    /// The QR's modules, made by the system (Core Image), read back as a grid of on / off.
    func QR(_ text: String) -> [[Bool]]? {
        guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        f.setValue(Data(text.utf8), forKey: "inputMessage"); f.setValue("M", forKey: "inputCorrectionLevel")
        guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        let p = Pix.from(cg)
        func dark(_ x: Int, _ y: Int) -> Bool { p.D[(y * p.W + x) * 4 + 1] < 128 }
        // the white edge Core Image adds is cut off: keep only from the first to the last dark module
        var x0 = p.W, y0 = p.H, x1 = -1, y1 = -1
        for y in 0..<p.H { for x in 0..<p.W where dark(x, y) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        if x1 < x0 { return nil }
        return (y0...y1).map { y in (x0...x1).map { x in dark(x, y) } }
    }

    func DrawKeys(_ g: Graphics, _ s: CGRect) {
        let q = Q, k = S(44)
        let spots = (0..<5).map { i in CGPoint(s.minX + S(17), s.minY + S(10) + CGFloat(i) * (s.height - S(120)) / 4.6) }
        func Key(_ i: Int, _ icon: [String], _ dim: Bool, _ lit: Bool, _ a: @escaping () -> Void, _ right: (() -> Void)? = nil) {
            let r = CGRect(spots[i].x, spots[i].y, k, k)
            let px = EPix(9, 12, Sk); px.Icon(icon, 0, 0, dim ? EPix.Low : (lit ? EPix.Hi : EPix.On))
            if lit { for j in 0..<9 { px.Set(j, 11, EPix.Hi) } }
            px.Draw(g, r.minX + (k - 9 * q) / 2, r.minY + (k - 9 * q) / 2, q)
            hits.append(Hit(r, click: dim ? nil : a, right: dim ? nil : right))
        }
        Key(0, EIcon.Undo, undo.isEmpty, false, Undo)
        Key(1, EIcon.Redo, redo.isEmpty, false, Redo)
        do {
            let r = CGRect(spots[2].x, spots[2].y, k, k)
            let px = EPix(11, 14, Sk)
            for i in 1..<10 { px.Set(i, 0, EPix.On); px.Set(i, 10, EPix.On); px.Set(0, i, EPix.On); px.Set(10, i, EPix.On) }
            for (w, x, y) in [(0.0, 2, 2), (0.17, 6, 2), (0.5, 2, 6), (1.0, 6, 6)] {
                let c = Int(w * 255), ink = px.Ink(GColor(c, c, c))
                for j in 0..<3 { for i in 0..<3 { px.Set(x + i, y + j, ink) } }
            }
            for i in 0..<4 { let c = i == ground ? EPix.On : EPix.Low; px.Set(i * 3, 13, c); px.Set(i * 3 + 1, 13, c) }
            px.Draw(g, r.minX + (k - 11 * q) / 2, r.minY + (k - 14 * q) / 2, q)
            hits.append(Hit(r, click: { self.groundFrom = self.GroundC; self.groundAt = CACurrentMediaTime() * 1000; self.ground = (self.ground + 1) % 4; Sound.Play("bg\(self.ground)"); self.Invalidate() }))
        }
        // click: BEFORE / AFTER · right click (two fingers): both pictures
        Key(3, split ? EIcon.Sides : EIcon.Compare, original == nil, split || comparing,
            { self.split = false; self.comparing = !self.comparing; Sound.Play(self.comparing ? "before" : "after"); self.Dirty(.Photo, .Screen) },
            { self.comparing = false; self.split = !self.split; Sound.Play(self.split ? "split" : "after"); self.Dirty(.Photo, .Screen) })
        Key(4, EIcon.Of("LIBRARY"), false, false) { self.ShowScreen("library") }
        do {
            let w = EPix.W("SAVE") + 12
            let px = EPix(w, 15, Sk); px.Pill(0, 0, w, 15); px.Text("SAVE", 6, 4, EPix.None)
            let r = CGRect(s.minX + S(5), s.maxY - S(52), S(68), k)
            px.Draw(g, r.minX + (r.width - CGFloat(w) * q) / 2, r.minY + (k - 15 * q) / 2, q)
            hits.append(Hit(r, click: { if self.source == nil { return }; self.page = "save"; self.Glitch("ask"); self.Invalidate() }))
        }
    }

    // MARK: the photo (zoom, before/after, crop frame)

    var photoImgs: [(CGImage, CGRect, CGRect)] = []
    let imgBoxes = [CALayer(), CALayer()], imgLayers = [CALayer(), CALayer()]

    func DrawPhoto(_ g: Graphics, _ r: CGRect) {
        photoImgs.removeAll()
        let p = Current
        if let after = shown ?? original {
            if split, let original, !Cropping {
                let gap = S(6), w = (r.width - gap) / 2
                let lb = CGRect(r.minX, r.minY, w, r.height), rb = CGRect(r.minX + w + gap, r.minY, w, r.height)
                halves = [(lb, Fit(g, original, lb, zoom, pan, "BEFORE")), (rb, Fit(g, after, rb, zoom, pan, "AFTER"))]
            } else {
                let img = comparing ? (original ?? after) : after
                let hi = !comparing && !Cropping && !gesturing && zoom > 1.01 && hiShown != nil && hiKey == HiWant
                let box = Cropping ? r.insetBy(dx: S(22), dy: S(14)) : r
                imgRect = Fit(g, hi ? hiShown! : img, box, Cropping ? 1 : zoom, pan, comparing ? "BEFORE" : nil, crisp: hi)
                imgW = CGFloat(img.width); imgH = CGFloat(img.height)
                if zoom > 1.25 && !hi && (hiLoading || hiTimer != nil) && !comparing { PhotoTag(g, "1:1 LOADING", box.maxX - S(120), box.minY + S(8)) }
                if Cropping && !comparing && shownWhole { CropFrame(g) }
                if Masking && !comparing { MaskLayer(g) }
            }
            hits.append(Hit(r, key: "photo", kind: Cropping ? .Crop : .Photo))
        } else if let p {
            let video = Store.IsVideo(p)
            Dots.center(g, video ? "VIDEO • CLICK TO PLAY" : "LOADING", r, Q, Sk.Mid)
            if video { hits.append(Hit(r, click: { NSWorkspace.shared.open(URL(fileURLWithPath: p)) })) }
        } else {
            Dots.center(g, files.isEmpty ? "DROP PHOTOS HERE • OR + IMPORT" : "NO PHOTO", r, Q, Sk.Mid)
        }
        if !note.isEmpty { PhotoTag(g, note, r.minX + S(8), r.minY + S(8)) }
    }

    func Fit(_ g: Graphics, _ img: CGImage, _ box: CGRect, _ z: CGFloat, _ off: CGPoint, _ tag: String?, crisp: Bool = false) -> CGRect {
        let k = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height)) * z
        let w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
        let mx = max(0, (w - box.width) / 2), my = max(0, (h - box.height) / 2)
        let ox = min(max(off.x, -mx), mx), oy = min(max(off.y, -my), my)
        let rr = CGRect(box.minX + (box.width - w) / 2 + ox, box.minY + (box.height - h) / 2 + oy, w, h)
        // the photo itself goes to the graphics card (Compose): scaling and moving it costs nothing here
        photoImgs.append((img, rr, box))
        if let tag { PhotoTag(g, tag, max(box.minX, rr.minX) + S(8), max(box.minY, rr.minY) + S(8)) }
        return rr
    }

    func PhotoTag(_ g: Graphics, _ t: String, _ x: CGFloat, _ y: CGFloat) {
        let q = Q, w = EPix.W(t) + 12
        let r = CGRect(x, y, CGFloat(w) * q, 13 * q)
        g.fillPath(GColor(a: 184, 0, 0, 0), RoundPath(r, r.height / 2))
        let px = EPix(w, 13, Skin.Of(0)); px.Text(t, 6, 3, EPix.Hi); px.Draw(g, x, y, q)
    }

    /// The crop frame on the uncut picture: shade outside, dotted edge, thirds, corner and side handles (as on the phone).
    func CropFrame(_ g: Graphics) {
        let f0 = recipe.Frame(imgW, imgH)
        let k = imgRect.width / imgW
        let f = CGRect(imgRect.minX + f0.minX * k, imgRect.minY + f0.minY * k, f0.width * k, f0.height * k)
        let shade = CGMutablePath(); shade.addRect(imgRect)
        if recipe.Circle { shade.addEllipse(in: f) } else { shade.addRect(f) }
        g.ctx.saveGState(); g.ctx.addPath(shade); g.ctx.setFillColor(GColor(a: ground >= 2 ? 199 : 179, GroundC).cg); g.ctx.fillPath(using: .evenOdd); g.ctx.restoreGState()
        let q = S(3), bx = f.insetBy(dx: q / 2, dy: q / 2)
        let dots = CGMutablePath(), thirds = CGMutablePath(), corner = CGMutablePath()
        func Dot(_ p: CGMutablePath, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) { p.addEllipse(in: CGRect(x - r, y - r, r * 2, r * 2)) }
        if recipe.Circle {
            let n = max(24, Int(bx.width * .pi / (q * 2)))
            for i in 0..<n { let a = Double(i) / Double(n) * 2 * .pi; Dot(dots, bx.midX + CGFloat(cos(a)) * bx.width / 2, bx.midY + CGFloat(sin(a)) * bx.height / 2, S(1.3)) }
        } else {
            var x = bx.minX; while x <= bx.maxX { Dot(dots, x, bx.minY, S(1.3)); Dot(dots, x, bx.maxY, S(1.3)); x += q * 2 }
            var y = bx.minY; while y <= bx.maxY { Dot(dots, bx.minX, y, S(1.3)); Dot(dots, bx.maxX, y, S(1.3)); y += q * 2 }
            for t: CGFloat in [1, 2] {
                let gx = bx.minX + bx.width * t / 3, gy = bx.minY + bx.height * t / 3
                var x2 = bx.minX; while x2 <= bx.maxX { Dot(thirds, x2, gy, S(1.1)); x2 += q * 3 }
                var y2 = bx.minY; while y2 <= bx.maxY { Dot(thirds, gx, y2, S(1.1)); y2 += q * 3 }
            }
            for i in -3...3 { for e in 0..<2 {
                let a = CGFloat(i) * q, c = CGFloat(e) * q
                Dot(corner, bx.midX + a, bx.minY + c, S(1.5)); Dot(corner, bx.midX + a, bx.maxY - c, S(1.5))
                Dot(corner, bx.minX + c, bx.midY + a, S(1.5)); Dot(corner, bx.maxX - c, bx.midY + a, S(1.5))
            } }
        }
        for i in 0..<7 { for e in 0..<2 {
            let a = CGFloat(i) * q, c = CGFloat(e) * q
            for (x, y) in [(bx.minX + a, bx.minY + c), (bx.maxX - a, bx.minY + c), (bx.minX + a, bx.maxY - c), (bx.maxX - a, bx.maxY - c),
                           (bx.minX + c, bx.minY + a), (bx.maxX - c, bx.minY + a), (bx.minX + c, bx.maxY - a), (bx.maxX - c, bx.maxY - a)] { Dot(corner, x, y, S(1.5)) }
        } }
        g.fillPath(GColor(191, 191, 191), thirds)
        g.fillPath(GColor(235, 235, 235), dots)
        g.fillPath(Lit, corner)
        if !recipe.Circle && f.width > S(110) && f.height > S(50) {
            let a = f0.width / max(1, f0.height)
            let s = a >= 1 ? String(format: "%.2f:1", a) : String(format: "1:%.2f", 1 / a)
            PhotoTag(g, s.replacingOccurrences(of: ".00", with: ""), f.minX + S(6), f.minY + S(6))
        }
    }

    // MARK: the panel (ported from the phone's EPanel)

    final class PanelBuild {
        var Head: EPix, Body: EPix, C: Int, Y = 0
        var HeadHits: [Hit] = [], Hits: [Hit] = []
        var Plates: [CGRect] = [], Discs: [(Int, CGRect)] = []
        var ThumbsTop: CGFloat = -1
        init(_ c: Int, _ sk: Skin) { C = c; Head = EPix(c, MainView.HeadRows, sk); Body = EPix(c, 1200, sk) }
    }
    static let HeadRows = 20
    var HeadRows: Int { MainView.HeadRows }

    func DrawPanel(_ g: Graphics, _ r: CGRect) {
        let q = Q
        let b = PanelBuild(Int(r.width / q), Sk)
        b.Head.Run = glitch; b.Body.Run = glitch
        let room = r.height - CGFloat(HeadRows) * q
        switch page {
        case "settings": SettingsPage(b)
        case "save":
            Histogram(b)
            b.Body.Text("SAVE", 0, 3, EPix.On); b.Body.Text("THE ORIGINAL IS KEPT", 0, 14, EPix.Mid); b.Y = 28
            Flow(b, [("SAVE COPY", true, { self.Export(self.EditsDir, "SAVED IN EDITS") }),
                     ("SAVE TO…", false, ExportTo),
                     ("→ IPHONE", false, { if self.store.Root.isEmpty { self.Tell("PICK THE BACKUP FOLDER FIRST", "no") } else { self.Export(self.store.Outbox, "WAITING FOR THE IPHONE") } }),
                     ("+ PRESET", false, AddPreset),
                     ("CANCEL", false, { self.page = "tools"; Sound.Play("unfold"); self.Invalidate() })])
        default:
            if group == "MASK" { MaskHeader(b) } else { Histogram(b); Header(b) }
            if group != "CURVE" && group != "MASK" { RgbGraph(b) }
            Tools(b, room)
            if b.ThumbsTop < 0 { InfoBlock(b) }
        }
        pb = b
        let maxScroll = b.ThumbsTop >= 0 ? 0 : max(0, CGFloat(b.Y) * q - room)
        panelTarget = min(max(panelTarget, 0), maxScroll); panelScroll = min(max(panelScroll, 0), maxScroll)

        b.Head.Draw(g, r.minX, r.minY, q)
        for h in b.HeadHits { h.R = h.R.offsetBy(dx: r.minX, dy: r.minY); hits.append(h) }

        let area = CGRect(r.minX - S(4), r.minY + CGFloat(HeadRows) * q, r.width + S(8), r.height - CGFloat(HeadRows) * q)
        hits.insert(Hit(area, key: "panel"), at: 0)
        g.save(); g.clip(area)
        let oy = r.minY + CGFloat(HeadRows) * q - panelScroll
        for p in b.Plates { g.fillPath(GColor(6, 6, 6), RoundPath(CGRect(r.minX + p.minX, oy + p.minY, p.width, p.height), S(8))) }
        for (z, d) in b.Discs {
            let dr = CGRect(r.minX + d.minX, oy + d.minY, d.width, d.height)
            g.drawImage(Wheel.Disc(Int(d.width * px)), dr)
            Marker(g, z, dr)
        }
        b.Body.Draw(g, r.minX, oy, q, clip: area)
        if b.ThumbsTop >= 0 { LutGrid(g, CGRect(r.minX, oy + b.ThumbsTop, r.width, area.maxY - (oy + b.ThumbsTop)), area) }
        g.restore()
        for h in b.Hits {
            let rr = h.R.offsetBy(dx: r.minX, dy: oy)
            if !rr.intersects(area) { continue }
            h.R = rr.intersection(area)
            hits.append(h)
        }
    }

    func Histogram(_ b: PanelBuild) { if oscillo && page == "tools" { return }; b.Head.Text(page == "save" ? "SAVE" : group, 0, 5, EPix.On) }

    /// Red, green and blue, full panel width; where they overlap the dots go white.
    func RgbGraph(_ b: PanelBuild) {
        let H = 34, top = b.Y + 2, C = b.C
        var inks = [UInt8](repeating: 0, count: 8)
        for m in 1..<8 { let r = m & 1 != 0, gg = m & 2 != 0, bb = m & 4 != 0; inks[m] = b.Body.Ink(GColor(r ? 245 : 55, gg ? 235 : 55, bb ? 245 : 70)) }
        let rim = b.Body.Ink(GColor(38, 38, 38))
        for x in 0..<C {
            let f = Float(x) * 63 / Float(max(1, C - 1)); let i0 = Int(f), i1 = min(63, i0 + 1), t = f - Float(i0)
            func Hgt(_ ch: Int) -> Int { Int(((rgbHist[ch * 64 + i0] * (1 - t) + rgbHist[ch * 64 + i1] * t) * Float(H - 1)).rounded()) }
            let hr = Hgt(0), hg = Hgt(1), hb = Hgt(2)
            for k in 0..<H {
                let m = (hr > k ? 1 : 0) | (hg > k ? 2 : 0) | (hb > k ? 4 : 0)
                b.Body.Set(x, top + H - 1 - k, m == 0 ? (k == 0 ? rim : EPix.None) : inks[m])
            }
        }
        b.Y = top + H + 6
    }

    func InfoBlock(_ b: PanelBuild) {
        b.Y += 10
        for x in stride(from: 0, to: b.C, by: 2) { b.Body.Set(x, b.Y, EPix.Low) }
        b.Y += 6
        b.Body.Text("INFO", 0, b.Y, EPix.Mid); b.Y += 12
        func Line(_ s: String?) { guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return }; b.Body.Text(Dots.fit(s.uppercased(), CGFloat(b.C), 1), 0, b.Y, EPix.On); b.Y += 11 }
        Line(info); Line(markInfo.Line1); Line(markInfo.Date)
        b.Y += 4
        b.Body.Text("HISTORY", 0, b.Y, EPix.Mid); b.Y += 12
        Line("STEPS \(undo.count)  •  REDO \(redo.count)" + (recipe.Masks.isEmpty ? "" : "  •  MASKS \(recipe.Masks.count)"))
        b.Y += 6
    }

    func SettingsPage(_ b: PanelBuild) {
        b.Head.Text("SETTINGS", 0, 5, EPix.On)
        do {
            let s = "DONE", w = EPix.W(s) + 14, x = b.C - w
            b.Head.Pill(x, 1, w, 15); b.Head.Text(s, x + 7, 5, EPix.None)
            b.HeadHits.append(Hit(CGRect(CGFloat(x) * Q - S(4), -S(6), CGFloat(w) * Q + S(8), CGFloat(HeadRows) * Q + S(6)), click: { self.page = "tools"; Sound.Play("fold"); self.Invalidate() }))
        }
        func Sect(_ s: String) { b.Y += 4; b.Body.Text(s, 0, b.Y, EPix.Mid); b.Y += 13 }
        func Row(_ k: String, _ v: String) {
            b.Body.Text(k, 0, b.Y, EPix.Mid)
            let t = Dots.fit(v.uppercased(), CGFloat(b.C - 40), 1)
            b.Body.Text(t, b.C - EPix.W(t), b.Y, EPix.On); b.Y += 12
        }
        b.Y = 4
        Sect("LINK")
        Row("MAC", LinkServer.MachineName)
        let ips = LinkServer.Addresses()
        if ips.isEmpty { Row("IP", "NO NETWORK") }
        for a in ips { Row(a.kind, showIP ? a.ip : "• • • •") }
        Row("PORT", "\(LinkServer.Port)")
        Row("PHONE", link.Link?.Device ?? "NOT LINKED")
        b.Y += 3
        Flow(b, [(showIP ? "HIDE IP" : "SHOW IP", showIP, ToggleIP), ("SHOW QR", false, { self.qrShow = true; self.qrAt = Date(); Sound.Play("unfold") })])
        Sect("IPHONES ALLOWED")
        let known = link.PairedList()
        if known.isEmpty { b.Body.Text("NONE YET (THE FIRST LINK ASKS HERE)", 0, b.Y, EPix.Low); b.Y += 12 }
        for (id, name) in known {
            b.Body.Text(Dots.fit(name.uppercased(), CGFloat(b.C - 50), 1), 0, b.Y + 3, EPix.On)
            let fw = EPix.W("FORGET") + 11, fx = b.C - fw
            b.Body.Ring(fx, b.Y, fw, 13, EPix.Low); b.Body.Text("FORGET", fx + 5, b.Y + 3, EPix.On)
            b.Hits.append(Hit(CGRect(CGFloat(fx) * Q, CGFloat(b.Y) * Q - S(3), CGFloat(fw) * Q, 13 * Q + S(6)), click: { self.link.Forget(id); Sound.Play("fold"); self.Invalidate() }))
            b.Y += 17
        }
        Sect("BACKUP FOLDER")
        Row("TO", store.Root.isEmpty ? "NOT CHOSEN" : store.Root)
        b.Y += 3
        Flow(b, [("CHANGE", store.Root.isEmpty, ChooseFolder),
                 ("OPEN", false, { if !self.store.Root.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: self.store.Root)) } })])
        Sect("TOY SKIN")
        Flow(b, [("CLASSIC", !oscillo, { if self.oscillo { self.ToggleToy() } }), ("OSCILLO", oscillo, { if !self.oscillo { self.ToggleToy(); self.page = "settings" } })])
        if oscillo {
            b.Body.Text("SCREEN", 0, b.Y, EPix.Mid); b.Y += 12
            Flow(b, MainView.ScreenSizes.map { n in ("\(n)%", screenPct == n, { self.screenPct = n; self.SaveToy(); Sound.Play("tab1"); self.Invalidate() }) })
        }
        Sect("LOOK")
        b.Body.Text("BODY", 0, b.Y, EPix.Mid); b.Y += 12
        Flow(b, MainView.BodyNames.enumerated().map { (i, n) in (n, bodyIdx == i, { self.ApplySkin(i, self.dotIdx); Sound.Play("tab\(i % 4)") }) })
        b.Body.Text("DOTS", 0, b.Y, EPix.Mid); b.Y += 12
        Flow(b, MainView.DotNames.enumerated().map { (i, n) in (n, dotIdx == i, { self.ApplySkin(self.bodyIdx, i); Sound.Play("tab\(i % 4)") }) })
        Sect("SOUND")
        Flow(b, [(Sound.On ? "SOUND ON" : "SOUND OFF", Sound.On, Sound.Toggle)])
    }

    func ShowScreen(_ s: String) {
        screen = screen == s ? "edit" : s
        screenIn = 0; screenVel = 0
        Glitch(screen == "edit" ? "fold" : "unfold")
        Invalidate()
    }

    /// Body metal and dot colour, like the camera app's BODY and DOTS.
    func ApplySkin(_ b: Int, _ d: Int, _ save: Bool = true) {
        bodyIdx = min(max(b, 0), MainView.BodyNames.count - 1); dotIdx = min(max(d, 0), 5)
        let (face, _, lip) = bodyIdx == 1 ? (30, 20, 72) : bodyIdx == 2 ? (206, 190, 238) : (94, 84, 150)
        MainView.BodyC = GColor(face, face, face); MainView.Lip = GColor(lip, lip, lip)
        MainView.Lit = MainView.DotColors[dotIdx]; Skin.Dot = MainView.Lit
        bodyTile = nil
        if let k = MainView.BodyFiles[bodyIdx], let src = Res.image("Skins/skin_" + k + ".jpg") {
            bodyTile = src
            // the body's average colour, for the lips
            let p = Pix.from(src, 16, 16)
            var r = 0, gg = 0, bb = 0
            for i in stride(from: 0, to: p.D.count, by: 4) { bb += Int(p.D[i]); gg += Int(p.D[i + 1]); r += Int(p.D[i + 2]) }
            let n = p.W * p.H
            MainView.BodyC = GColor(r / n, gg / n, bb / n)
            MainView.Lip = GColor(min(255, r / n + 50), min(255, gg / n + 50), min(255, bb / n + 50))
        }
        window?.backgroundColor = NSColor(cgColor: MainView.BodyC.cg)
        if save {
            try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
            try? "\(bodyIdx),\(dotIdx)".write(toFile: (Store.ConfigDir as NSString).appendingPathComponent("skin"), atomically: true, encoding: .utf8)
        }
        Invalidate()
    }

    func ToggleSettings() {
        if page == "settings" { page = "tools"; Sound.Play("fold") } else { page = "settings"; panelScroll = 0; panelTarget = 0; Glitch("unfold") }
        Invalidate()
    }

    func Header(_ b: PanelBuild) {
        var right = b.C
        func Add(_ s: String, _ solid: Bool, _ go: @escaping () -> Void) {
            let w = EPix.W(s) + 14, x = right - w
            if solid { b.Head.Pill(x, 1, w, 15) } else { b.Head.Ring(x, 1, w, 15, EPix.Mid) }
            b.Head.Text(s, x + 7, 5, solid ? EPix.None : EPix.On)
            b.HeadHits.append(Hit(CGRect(CGFloat(x) * Q - S(4), -S(6), CGFloat(w) * Q + S(8), CGFloat(HeadRows) * Q + S(6)), click: go))
            right = x - 5
        }
        Add(group == "SAVE" ? "RESET ALL" : "RESET", false, ResetGroup)
        switch group {
        case "LIGHTING":
            Add("AUTO", true, Auto)
            Add("CLIP", clipView) { self.clipView = !self.clipView; Sound.Play(self.clipView ? "unfold" : "fold"); self.Render(); self.Dirty(.Panel) }
        case "GRADING": Add("PRO", GradePro, TogglePro)
        case "CURVE":
            Add("DONE", true) { self.OpenGroup("LIGHTING") }
            Add(recipe.IsFree(Mode) ? "5 POINTS" : "FREE", recipe.IsFree(Mode), ToggleFree)
        case "CROP":
            Add("FLIP", false) { self.Step("flip") { self.recipe.Mirror() } }
            Add("ROTATE", false) { self.Step("rotate") { self.recipe.Turn() } }
        default: break
        }
    }

    var nameW = 0

    func Tools(_ b: PanelBuild, _ room: CGFloat) {
        let ps = ["GRADING", "MASK"].contains(group) ? [] : Engine.Params(group, Mode)
        nameW = (ps.map { EPix.W($0.Name) }.max() ?? 0) + (group == "COLOR" ? 15 : 7)
        switch group {
        case "CURVE": Curve(b, room)
        case "GRADING": Grade(b)
        case "MASK": MaskTools(b)
        case "COLOR":
            for p in ps.prefix(4) { Slider(b, p) }
            b.Y += 6
            Tabs(b, Engine.Modes(group), Mode) { i in self.mode[self.group] = i; self.Glitch("tab\(i)") }
            for p in ps.dropFirst(4) { Slider(b, p) }
        case "TONE FX":
            Slider(b, ps[0]); b.Y += 2
            Flow(b, Engine.MistNames.enumerated().map { (i, n) in (n, recipe.Mist == i, { self.Step("glass\(i % 4)") { self.recipe.Mist = i } }) })
            b.Y += 6
            Slider(b, ps[1])
            if !oscillo { b.ThumbsTop = CGFloat(b.Y) * Q + S(4) }    // OSCILLO: the films are on the screen under the photo
        case "STYLE":
            Slider(b, ps[0]); b.Y += 2
            Flow(b, Engine.FxNames.enumerated().map { (i, n) in (n, recipe.Fx == i, { self.Step("bit\(i % 5)") { self.recipe.Fx = i } }) })
        case "WATERMARK":
            Slider(b, ps[0]); b.Y += 2
            Flow(b, Engine.MarkNames.enumerated().map { (i, n) in (n, recipe.Mark == i, { self.Step("stamp\(i % 5)") { self.recipe.Mark = i } }) })
            if recipe.Mark >= 3 {
                b.Y += 4
                Flow(b, Mark.Themes.enumerated().map { (i, n) in (n, recipe["MKT"] == i, { self.Step("stamp\(i % 5)") { self.recipe["MKT"] = i } }) })
            }
        case "CROP":
            Slider(b, ps[0]); b.Y += 2
            let free = recipe.Fw >= 0, held = recipe.Lock
            var keys: [(String, Bool, () -> Void)] = [("FREE", free && !held, { self.LooseCrop(false) }), ("LOCK", free && held, { self.LooseCrop(true) })]
            for (i, r) in Engine.Ratios.enumerated() { keys.append((r.0, !free && recipe.Ratio == i, { self.Step("ratio\(i % 5)") { self.recipe.SquareUp(); self.recipe.Ratio = i } })) }
            Flow(b, keys)
        case "SAVE":
            b.Y += 2
            b.Body.Text("THE ORIGINAL IS KEPT", 0, b.Y, EPix.Mid); b.Y += 12
            Flow(b, [("SAVE COPY", true, { self.Export(self.EditsDir, "SAVED IN EDITS") }), ("SAVE TO…", false, ExportTo),
                     ("→ IPHONE", false, { if self.store.Root.isEmpty { self.Tell("PICK THE BACKUP FOLDER FIRST", "no") } else { self.Export(self.store.Outbox, "WAITING FOR THE IPHONE") } })])
            b.Y += 8
            b.Body.Text("PRESETS", 0, b.Y, EPix.Mid); b.Y += 12
            var keys: [(String, Bool, () -> Void)] = [("+ NEW", false, AddPreset), ("COPY", false, { MainView.clipboard = self.recipe.Style(); self.Tell("EDIT COPIED", "copy") }),
                ("PASTE", false, { if let c = MainView.clipboard { self.Step("paste") { self.recipe = self.recipe.Wear(c) } } else { self.Tell("NOTHING COPIED YET", "no") } })]
            if presetSel >= 0 && presetSel < presets.count { keys.append(("DELETE", false, { self.presets.remove(at: self.presetSel); self.presetSel = -1; self.SavePresets(); Sound.Play("bin"); self.Dirty(.Panel) })) }
            Flow(b, keys)
            if !presets.isEmpty {
                b.Y += 2
                Flow(b, presets.enumerated().map { (i, p) in ("MY \(i + 1)", presetSel == i, { self.presetSel = i; self.Step("mine\(i % 4)") { self.recipe = self.recipe.Wear(p) } }) })
            }
        default:
            for p in ps { Slider(b, p) }
        }
    }

    func LooseCrop(_ lk: Bool) {
        guard let shown else { return }
        let w = shownWhole ? CGFloat(shown.width) : imgW, h = shownWhole ? CGFloat(shown.height) : imgH
        Step(lk ? "lock" : "free") { if recipe.Fw >= 0 { recipe.Lock = lk } else { recipe.Loosen(w, h, lk) } }
    }

    static func ValueText(_ p: Param, _ v: Int) -> String {
        let sign = v > 0 && p.Lo < 0 ? "+" : ""
        if p.Div == 1 { return sign + "\(v)" }
        return sign + String(format: p.Div >= 20 ? "%.2f" : "%.1f", Double(v) / Double(p.Div))
    }

    func Slider(_ b: PanelBuild, _ p: Param, _ name: Int? = nil, _ def0: Int = Int.min) {
        let row = 18
        let def: Int
        if def0 != Int.min { def = def0 }
        else if p.Key.hasPrefix("@"), let c = p.Key.firstIndex(of: ":") { def = Recipe.MaskDef(String(p.Key[p.Key.index(after: c)...])) }
        else { def = Recipe.Def(p.Key) }
        if oscillo { knobPs.append((p, def)); return }             // OSCILLO: a knob, not a bar
        let v = recipe[p.Key], o = b.Y + row / 2
        var x = 0
        let tint = p.Hue >= 0 ? b.Body.Ink(MainView.Chips[p.Hue]) : EPix.On
        if p.Hue >= 0 {
            for j in 0..<5 { for i in 0..<5 where !((i == 0 || i == 4) && (j == 0 || j == 4)) { b.Body.Set(i, o - 2 + j, tint) } }
            x = 8
        }
        let moved = v != def
        b.Body.Text(p.Name, x, o - 3, moved ? EPix.On : EPix.Mid)
        let s = MainView.ValueText(p, v)
        b.Body.Text(s, b.C - EPix.W(s), o - 3, moved ? EPix.Hi : EPix.Mid)
        let x0 = name ?? nameW
        var x1 = b.C - 37
        x1 -= (x1 - x0) % 2
        let n = max(2, x1 - x0)
        let pos = x0 + Int((Double(v - p.Lo) / Double(p.Hi - p.Lo) * Double(n)).rounded())
        let zero = p.Lo < 0 && def == 0 ? x0 + n / 2 : x0 + Int((Double(def - p.Lo) / Double(p.Hi - p.Lo) * Double(n)).rounded())
        for k in x0...(x0 + n) { b.Body.Set(k, o, moved && k >= min(pos, zero) && k <= max(pos, zero) ? tint : EPix.Low) }
        if p.Lo < 0 { b.Body.Set(zero, o - 2, EPix.Low); b.Body.Set(zero, o + 2, EPix.Low) }
        for k in [-2, -1, 1, 2] { b.Body.Set(pos + k, o, EPix.None) }
        for j in -5...5 { b.Body.Set(pos, o + j, EPix.Hi) }
        let h = Hit(CGRect(0, CGFloat(b.Y) * Q, CGFloat(b.C) * Q, CGFloat(row) * Q), key: p.Key, kind: .Slider)
        h.P = p; h.Len = CGFloat(n) * Q; h.Zone = def
        b.Hits.append(h)
        b.Y += row
    }

    func Tabs(_ b: PanelBuild, _ names: [String], _ cur: Int, _ go: @escaping (Int) -> Void) {
        let ws = names.map(EPix.W)
        let extra = max(4, (b.C - ws.reduce(0, +)) / max(1, names.count))
        var x = 0
        for (i, nm) in names.enumerated() {
            let w = ws[i] + extra
            if i == cur { b.Body.Pill(x, b.Y, w - 1, 13) } else { b.Body.Ring(x, b.Y, w - 1, 13, EPix.Low) }
            b.Body.Text(nm, x + (w - 1 - ws[i]) / 2, b.Y + 3, i == cur ? EPix.None : EPix.On)
            b.Hits.append(Hit(CGRect(CGFloat(x) * Q, CGFloat(b.Y) * Q - S(3), CGFloat(w) * Q, 13 * Q + S(6)), click: { go(i); self.Invalidate() }))
            x += w
        }
        b.Y += 18
    }

    func Flow(_ b: PanelBuild, _ keys: [(String, Bool, () -> Void)]) {
        var x = 0
        for (n, on, go) in keys {
            let w = EPix.W(n) + 11
            if x + w > b.C { x = 0; b.Y += 19 }
            if on { b.Body.Pill(x, b.Y, w, 13) } else { b.Body.Ring(x, b.Y, w, 13, EPix.Low) }
            b.Body.Text(n, x + (w - EPix.W(n)) / 2, b.Y + 3, on ? EPix.None : EPix.On)
            b.Hits.append(Hit(CGRect(CGFloat(x) * Q - S(2), CGFloat(b.Y) * Q - S(3), CGFloat(w) * Q + S(4), 13 * Q + S(6)), click: { go(); self.Invalidate() }))
            x += w + 4
        }
        b.Y += 17
    }

    // MARK: masks

    var maskSel = 0, maskTab = 0, maskPick = false, maskShow = true, maskHold = false, maskArm = -1
    var lassoOpen = false, lassoSnap = true, maskInk = 0
    static let InkNames = ["BLUE", "RED", "GREEN", "WHITE"]
    static let MaskInks = [GColor(41, 120, 255), GColor(255, 59, 48), GColor(61, 255, 122), GColor(245, 245, 245)]
    var dotsPic: CGImage?, dotsKey = ""
    var snapGrey: [UInt8]?, snapW = 0, snapH = 0, snapFor = ""
    var steady = CGPoint.zero, sentPaint = Date.distantPast
    var knob: String?, ku = 0.0, kv = 0.0, mask0: Mask?, drawU = 0.0, drawV = 0.0
    var Cur: Mask? { maskSel >= 0 && maskSel < recipe.Masks.count ? recipe.Masks[maskSel] : nil }

    // units ↔ screen (u = x / height of the picture)
    func Out(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: imgRect.minX + CGFloat(u) * imgRect.height, y: imgRect.minY + CGFloat(v) * imgRect.height) }
    func Into(_ p: CGPoint) -> (Double, Double) { (Double((p.x - imgRect.minX) / imgRect.height), Double((p.y - imgRect.minY) / imgRect.height)) }

    func Knobs(_ m: Mask) -> [(CGPoint, String)] {
        var o: [(CGPoint, String)] = []
        let k = Double.pi / 180, ca = cos(m.A * k), sa = sin(m.A * k), e = Double(m.Edge) / 100, px1 = 1.0 / Double(imgRect.height)
        func Pt(_ along: Double, _ across: Double) -> CGPoint { Out(m.U + ca * along - sa * across, m.V + sa * along + ca * across) }
        let small = Double(min(imgRect.width, imgRect.height)) * 0.28 * px1
        switch m.`Type` {
        case 0:
            let b = e * 0.42
            o.append((Pt(0, small), "turn")); o.append((Pt(max(b, Double(S(24)) * px1), 0), "edge")); o.append((Pt(0, 0), "move"))
        case 1:
            o.append((Pt(m.Rx, 0), "rx")); o.append((Pt(0, m.Ry), "ry")); o.append((Pt(-max(m.Rx * (1 - e), Double(S(20)) * px1), 0), "edge"))
            o.append((Pt(0, -m.Ry - Double(S(24)) * px1), "turn")); o.append((Pt(0, 0), "move"))
        case 2:
            func Ray(_ d: Double, _ r: Double) -> CGPoint { Pt(cos(d * k) * r, sin(d * k) * r) }
            let q = m.S * (1 - e)
            o.append((Ray(0, m.Reach), "aim")); o.append((Ray(m.S, m.Reach * 0.72), "spread")); o.append((Ray(-q, m.Reach * 0.5), "edge")); o.append((Pt(0, 0), "move"))
        case 5:
            let q = m.Rx * (1 - e)
            o.append((Pt(0, small), "turn")); o.append((Pt(m.Rx, 0), "rx")); o.append((Pt(-max(q, Double(S(20)) * px1), 0), "edge")); o.append((Pt(0, 0), "move"))
        case 6:
            if !m.Pts.isEmpty {
                let r = m.Pts[0], n = r.count / 2
                if n <= 40 { for j in 0..<n { o.append((Out(r[j * 2], r[j * 2 + 1]), "v:\(j)")) } }
                if n >= 3 { o.append((Out(m.U, m.V), "move")) }
            }
        default: break
        }
        return o
    }

    func MaskLayer(_ g: Graphics) {
        let m0 = Cur
        if let m = m0, maskShow || maskHold {
            // where the mask works, as LED dots (BLUE by default, as on the phone); drawn once per change, then reused
            let fl = m.Flat(); var fs = 0.0; for (i, v) in fl.enumerated() { fs += Double(v) * (1 + Double(i % 7) * 0.13) }
            let key = m.Params(1).map { "\($0)" }.joined(separator: ",") + "|\(fl.count)|\(fs)|\(imgRect)|\(maskInk)|\(px)"
            if dotsKey != key || dotsPic == nil, let bm = GBitmap(max(1, Int(imgRect.width * px)), max(1, Int(imgRect.height * px)), scale: px) {
                dotsKey = key
                let gap = S(6), sp = gap / 2
                let w = max(1, Int(imgRect.width / sp) + 1), h = max(1, Int(imgRect.height / sp) + 1)
                let a = m.Picture(w, h, 1)
                let path = CGMutablePath()
                var row = 0, y = gap / 2
                while y < imgRect.height {
                    var x: CGFloat = row % 2 == 0 ? 0 : gap / 2
                    while x < imgRect.width + gap {
                        let ix = min(w - 1, Int(x / sp)), iy = min(h - 1, Int(y / sp))
                        let s = CGFloat(a[iy * w + ix]) / 255
                        if s > 0.04 { let rr = S(0.45) + s * S(2.2); path.addEllipse(in: CGRect(x - rr, y - rr, rr * 2, rr * 2)) }
                        x += gap
                    }
                    y += gap * 0.87; row += 1
                }
                bm.graphics.fillPath(GColor(a: 220, MainView.MaskInks[min(max(maskInk, 0), 3)]), path)
                bm.touched(); dotsPic = bm.image
            }
            g.save(); g.clip(imgRect)
            g.drawImage(dotsPic, CGRect(imgRect.minX.rounded(), imgRect.minY.rounded(), CGFloat(dotsPic?.width ?? 0) / px, CGFloat(dotsPic?.height ?? 0) / px), quality: .none)
            g.restore()
        }
        if maskPick && !maskHold { return }
        let shade = GColor(a: 140, 0, 0, 0)
        for (i, o) in recipe.Masks.enumerated() where i != maskSel {
            var at: CGPoint?
            if o.`Type` != 3 && (o.`Type` != 6 || o.Shaped) { at = Out(o.U, o.V) }
            else if !o.Pts.isEmpty && o.Pts[0].count > 1 { at = Out(o.Pts[0][0], o.Pts[0][1]) }
            if let p = at { g.fillEllipse(shade, p.x - S(8), p.y - S(8), S(16), S(16)); g.fillEllipse(.white, p.x - S(3), p.y - S(3), S(6), S(6)) }
        }
        guard let m = m0 else { return }
        if m.`Type` == 3 { Brush(g); return }
        if m.`Type` == 6 { Lasso(g, m); return }
        // outline
        let kk = Double.pi / 180, ca = cos(m.A * kk), sa = sin(m.A * kk), e = Double(m.Edge) / 100
        func Pt(_ along: Double, _ across: Double) -> CGPoint { Out(m.U + ca * along - sa * across, m.V + sa * along + ca * across) }
        let pw = S(1.6), dash = [S(1.6) * 1, S(1.6) * 2.5], fw = S(1.2), fdash = [S(1.2), S(1.2) * 5], faint = GColor(a: 150, 255, 255, 255)
        g.save(); g.clip(imgRect)
        let far = 3.0
        func Line(_ a: CGPoint, _ b: CGPoint, _ dim: Bool) { g.drawLine(dim ? faint : Lit, dim ? fw : pw, a.x, a.y, b.x, b.y, dash: dim ? fdash : dash) }
        if m.`Type` == 0 {
            let b = e * 0.42
            Line(Pt(0, -far), Pt(0, far), false)
            if b * Double(imgRect.height) > 3 { Line(Pt(-b, -far), Pt(-b, far), true); Line(Pt(b, -far), Pt(b, far), true) }
        } else if m.`Type` == 5 {
            let w = m.Rx, q = w * (1 - e)
            Line(Pt(-w, -far), Pt(-w, far), false); Line(Pt(w, -far), Pt(w, far), false)
            if m.Edge > 3 && q * Double(imgRect.height) > 3 { Line(Pt(-q, -far), Pt(-q, far), true); Line(Pt(q, -far), Pt(q, far), true) }
        } else if m.`Type` == 1 {
            func Ring(_ q: Double) -> [CGPoint] { (0...72).map { i in let w = Double(i) / 72 * 2 * .pi; return Pt(cos(w) * m.Rx * q, sin(w) * m.Ry * q) } }
            g.drawLines(Lit, pw, Ring(1), dash: dash)
            if m.Edge > 3 && m.Edge < 97 { g.drawLines(faint, fw, Ring(1 - e), dash: fdash) }
        } else {
            func Ray(_ d: Double, _ r: Double) -> CGPoint { Pt(cos(d * kk) * r, sin(d * kk) * r) }
            var rim = [Pt(0, 0)]
            for i in 0...24 { rim.append(Ray(-m.S + m.S * 2 * Double(i) / 24, m.Reach)) }
            rim.append(Pt(0, 0))
            g.drawLines(Lit, pw, rim, dash: dash)
        }
        g.restore()
        for (p, kind) in Knobs(m) {
            let big = kind == "move", r = big ? S(7.2) : S(5.2)
            g.fillEllipse(shade, p.x - r - S(3), p.y - r - S(3), (r + S(3)) * 2, (r + S(3)) * 2)
            let n = big ? 18 : 13
            let ring = CGMutablePath()
            for i in 0..<n { let a = Double(i) / Double(n) * 2 * .pi; ring.addEllipse(in: CGRect(p.x + CGFloat(cos(a)) * r - S(1.05), p.y + CGFloat(sin(a)) * r - S(1.05), S(2.1), S(2.1))) }
            g.fillPath(.white, ring)
            if big { g.fillEllipse(Lit, p.x - S(2.2), p.y - S(2.2), S(4.4), S(4.4)) }
        }
    }

    /// LASSO: the ring, its corners and its middle; while still open, the first point is lit (click it to close).
    func Lasso(_ g: Graphics, _ m: Mask) {
        guard !m.Pts.isEmpty, m.Pts[0].count >= 2 else { return }
        let r = m.Pts[0]; var l: [CGPoint] = []
        var i = 0; while i + 1 < r.count { l.append(Out(r[i], r[i + 1])); i += 2 }
        if l.count >= 3 { l.append(l[0]) }
        let shade = GColor(a: 140, 0, 0, 0)
        g.save(); g.clip(imgRect)
        if l.count >= 2 { g.drawLines(Lit, S(1.6), l, dash: [S(1.6), S(4)]) }
        g.restore()
        for (p, kind) in Knobs(m) {
            if kind == "move" { g.fillEllipse(shade, p.x - S(10), p.y - S(10), S(20), S(20)); g.fillEllipse(Lit, p.x - S(3), p.y - S(3), S(6), S(6)); continue }
            g.fillEllipse(shade, p.x - S(5), p.y - S(5), S(10), S(10)); g.fillEllipse(.white, p.x - S(2.4), p.y - S(2.4), S(4.8), S(4.8))
        }
        if lassoOpen {
            let f = l[0]
            g.fillEllipse(shade, f.x - S(11), f.y - S(11), S(22), S(22)); g.fillEllipse(Lit, f.x - S(7), f.y - S(7), S(14), S(14)); g.fillEllipse(.white, f.x - S(3), f.y - S(3), S(6), S(6))
        }
    }

    func Brush(_ g: Graphics) {
        guard let m = Cur, imgRect.contains(hover) else { return }
        let r = CGFloat(m.R) * imgRect.height
        let path = CGMutablePath(); path.addEllipse(in: CGRect(hover.x - r, hover.y - r, r * 2, r * 2))
        g.ctx.saveGState(); g.ctx.setLineDash(phase: 0, lengths: [S(1.2), S(3.6)]); g.drawPath(Lit, S(1.2), path); g.ctx.restoreGState()
    }

    func MaskHeader(_ b: PanelBuild) {
        let list = recipe.Masks
        if list.isEmpty { b.Head.Text("NEW MASK", 0, 5, EPix.On); return }
        let show = EPix.W("SHOW") + 12, room = b.C - show - 6, w = min(23, room / (list.count + 1) - 3)
        var x = 0
        func Chip(_ on: Bool, _ go: @escaping () -> Void) {
            if on { b.Head.Pill(x, 1, w, 17) } else { b.Head.Ring(x, 1, w, 17, EPix.Low) }
            b.HeadHits.append(Hit(CGRect(CGFloat(x) * Q - S(2), -S(6), CGFloat(w) * Q + S(4), CGFloat(HeadRows) * Q + S(6)), click: { go(); self.Invalidate() }))
        }
        for (i, mk) in list.enumerated() {
            let on = i == maskSel && !maskPick
            Chip(on) { self.maskSel = i; self.maskPick = false; self.maskArm = -1; Sound.Play("tab\(i % 4)") }
            let side = min(13, w - 4), ox = x + (w - side) / 2
            if side > 1 {
                for j in 0..<side { for qx in 0..<side {
                    let px1 = Double(qx) / Double(side - 1) * 2 - 1, py = Double(j) / Double(side - 1) * 2 - 1, a = MainView.Strength(mk.`Type`, px1, py)
                    if a > 0.62 || (a > 0.22 && (qx + j) % 2 == 0) { b.Head.Set(ox + qx, 3 + j + (13 - side) / 2, on ? EPix.None : EPix.On) }
                } }
            }
            x += w + 3
        }
        Chip(maskPick) { self.maskPick = true; self.maskArm = -1; Sound.Play("unfold") }
        for i in -3...3 { b.Head.Set(x + w / 2 + i, 9, maskPick ? EPix.None : EPix.On); b.Head.Set(x + w / 2, 9 + i, maskPick ? EPix.None : EPix.On) }
        let sx = b.C - show
        if maskShow { b.Head.Pill(sx, 2, show, 15) } else { b.Head.Ring(sx, 2, show, 15, EPix.Mid) }
        b.Head.Text("SHOW", sx + 6, 6, maskShow ? EPix.None : EPix.On)
        b.HeadHits.append(Hit(CGRect(CGFloat(sx) * Q - S(4), -S(6), CGFloat(show) * Q + S(8), CGFloat(HeadRows) * Q + S(6)), click: { self.maskShow = !self.maskShow; Sound.Play(self.maskShow ? "before" : "after"); self.Invalidate() }))
    }

    static func Strength(_ k: Int, _ x: Double, _ y: Double) -> Double {
        func Sm(_ t: Double) -> Double { let q = min(max(t, 0), 1); return q * q * (3 - 2 * q) }
        switch k {
        case 0: return Sm((y + 0.75) / 1.5)
        case 1: return Sm((1 - ((x / 0.82) * (x / 0.82) + (y / 0.92) * (y / 0.92)).squareRoot()) / 0.75)
        case 2: let a = abs(atan2(x, y + 1.05)), r = (x * x + (y + 1.05) * (y + 1.05)).squareRoot(); return Sm((1 - a / 0.62) / 0.6) * Sm((1 - r / 2.15) / 0.35)
        case 5: return Sm((1 - abs(y) / 0.42) / 0.55)
        case 6:
            let a = atan2(y, x), r = (x / 0.95 * (x / 0.95) + y / 0.85 * (y / 0.85)).squareRoot(), edge = 0.62 + 0.16 * sin(a * 3) + 0.06 * cos(a * 5)
            return Sm((edge - r) / 0.12 + 0.5)
        default: return abs(x) < 0.9 ? Sm((1 - abs(y - sin(x * 3.2) * 0.38) / 0.42) / 0.6) : 0
        }
    }

    func MaskTools(_ b: PanelBuild) {
        guard let m = Cur, !maskPick else { PickMask(b); return }
        b.Y += 2
        Tabs(b, ["SHAPE", "LIGHT", "COLOR", "DETAIL"], maskTab) { i in self.maskTab = i; self.Glitch("tab\(i)") }
        // a joined mask (ADD / SUBTRACT / INTERSECT) has its own shape, but the light, colour and detail of the mask it joins
        let i0 = maskTab == 0 ? maskSel : MaskHead(maskSel)
        func Pm(_ n: String, _ k: String? = nil, lo: Int = -100, hi: Int = 100, div: Int = 1) -> Param { Param(n, "@\(i0):" + (k ?? n), lo, hi, div) }
        if i0 != maskSel { b.Body.Text("SETTINGS OF MASK \(i0 + 1) (JOINED)", 0, b.Y + 2, EPix.Mid); b.Y += 12 }
        var ps: [Param]
        switch maskTab {
        case 0:
            ps = m.`Type` == 3 ? [Pm("SIZE", lo: 4)] : []
            ps += [Pm(m.`Type` == 6 ? "FEATHER" : "EDGE", "EDGE", lo: 0), Pm("EXPAND"), Pm("FALLOFF"), Pm("DENSITY", "AMT", lo: 0)]
            if m.`Type` == 1 { ps.append(Pm("ROUND", lo: 0)) }
            if m.Rg == 1 { ps += [Pm("LUM LOW", "RLOW", lo: 0), Pm("LUM HIGH", "RHIGH", lo: 0), Pm("SOFT", "RSOFT", lo: 0)] }
            else if m.Rg == 2 { ps += [Pm("HUE", "RHUE", lo: 0, hi: 360), Pm("WIDTH", "RWIDTH", lo: 0), Pm("SOFT", "RSOFT", lo: 0)] }
        case 1: ps = [Pm("EXPOSURE", "EXP", div: 20), Pm("CONTRAST"), Pm("HIGHLIGHT"), Pm("SHADOW")]
        case 2: ps = [Pm("TEMP"), Pm("TINT"), Pm("SATURATION")]
        default: ps = [Pm("CLARITY"), Pm("SHARPEN", lo: 0), Pm("BLUR", lo: 0)]
        }
        nameW = (ps.map { EPix.W($0.Name) }.max() ?? 0) + 7
        for p in ps { Slider(b, p) }
        if maskTab != 0 { return }
        b.Y += 3
        var keys: [(String, Bool, () -> Void)] = []
        if m.`Type` == 6 {
            if lassoOpen { keys.append(("CLOSE", true, CloseLasso)) }
            keys.append(("SNAP", lassoSnap, { self.lassoSnap = !self.lassoSnap; Sound.Play(self.lassoSnap ? "unfold" : "fold"); self.Dirty(.Panel) }))
        }
        keys.append(("JOIN: " + Mask.Ops[min(max(m.Op, 0), 3)], m.Op != 0, {
            if self.maskSel == 0 { self.Tell("JOIN NEEDS A MASK BEFORE IT", "no"); return }
            self.Step("tab\(self.maskSel % 4)") { self.Cur?.Op = ((self.Cur?.Op ?? 0) + 1) % 4 }
        }))
        keys.append(("RANGE: " + Mask.Ranges[min(max(m.Rg, 0), 2)], m.Rg != 0, { let n = ((self.Cur?.Rg ?? 0) + 1) % 3; self.Step("tab\(n)") { self.Cur?.Rg = n } }))
        keys.append(("DOTS: " + MainView.InkNames[min(max(maskInk, 0), 3)], false, { self.maskInk = (self.maskInk + 1) % 4; self.maskShow = true; Sound.Play("tap"); self.Invalidate() }))
        keys.append(("INVERT", m.Inv, { self.Step("flip") { self.Cur?.Inv.toggle() } }))
        keys.append(("COPY", false, { self.Step("copy") { if let c = self.Cur { self.recipe.Masks.append(c.Copy()); self.maskSel = self.recipe.Masks.count - 1 } } }))
        keys.append(("DELETE", false, { self.Step("bin") { self.lassoOpen = false; self.recipe.Masks.remove(at: self.maskSel); self.maskSel = max(0, self.maskSel - 1); self.maskPick = self.recipe.Masks.isEmpty } }))
        Flow(b, keys)
        b.Y += 2
        let hint = m.`Type` == 3 ? "PAINT ON THE PHOTO" : m.`Type` == 6 ? (lassoOpen ? (lassoSnap ? "CLICK POINTS • SNAPS TO EDGES • CLICK THE FIRST TO CLOSE" : "CLICK POINTS • CLICK THE FIRST TO CLOSE") : "DRAG THE CORNERS OR THE MIDDLE") : "DRAG THE POINTS ON THE PHOTO"
        b.Body.Text(hint, 0, b.Y + 2, EPix.Mid); b.Y += 12
    }

    func PickMask(_ b: PanelBuild) {
        let cols = 2, cw = b.C / cols, w = cw - 5, h = 42
        let shades = (1...8).map { s in b.Body.Ink(GColor(a: Int((0.16 + Double(s) / 8 * 0.84) * 255), Sk.On)) }
        for (n, kind) in Mask.Shown.enumerated() {
            let x0 = (n % cols) * cw, y0 = 5 + (n / cols) * (h + 20), armed = maskArm == kind, half = Double(h - 3) / 2
            for j in 0..<(h - 2) { for i in 0..<(w - 4) {
                let px1 = (Double(i) - Double(w - 5) / 2) / half, py = (Double(j) - half) / half, a = MainView.Strength(kind, px1, py)
                if a > 0.05 { b.Body.Set(x0 + 2 + i, y0 + j, shades[min(max(Int(ceil(a * 8)) - 1, 0), 7)]) }
            } }
            if armed {
                for i in 0..<w { b.Body.Set(x0 + i, y0 - 4, EPix.On); b.Body.Set(x0 + i, y0 + h + 13, EPix.On) }
                for j in -3..<(h + 13) { b.Body.Set(x0, y0 + j, EPix.On); b.Body.Set(x0 + w - 1, y0 + j, EPix.On) }
            }
            let nm = Mask.Name(kind)
            b.Body.Text(nm, x0 + (w - EPix.W(nm)) / 2, y0 + h + 3, armed ? EPix.On : EPix.Mid)
            b.Hits.append(Hit(CGRect(CGFloat(x0) * Q - S(2), CGFloat(y0 - 5) * Q, CGFloat(cw) * Q, CGFloat(h + 20) * Q), key: "maskkind:\(kind)", click: {
                self.maskArm = self.maskArm == kind ? -1 : kind
                if self.maskArm >= 0 { self.Tell(kind == 3 ? "NOW PAINT ON THE PHOTO" : kind == 6 ? "NOW CLICK POINTS ON THE PHOTO" : "NOW DRAG ON THE PHOTO • OR CLICK TO DROP IT", nil) }
                self.Dirty(.Panel)
            }))
        }
        b.Y = 5 + ((Mask.Shown.count + cols - 1) / cols) * (h + 20)
    }

    /// A new mask: in the middle of the photo (click), or where it was dropped (dragged onto the photo).
    func NewMask(_ kind: Int, _ at: CGPoint?) {
        if imgRect.width <= 0 { return }
        let (u, v) = Into(at ?? CGPoint(x: imgRect.midX, y: imgRect.midY))
        let ar = Double(imgRect.width / imgRect.height)
        Step("point2") {
            let nm = Mask(); nm.`Type` = kind; nm.U = u; nm.V = v
            nm.Set["EXP"] = 10
            if kind == 0 { nm.A = 90; nm.Edge = 60 }
            if kind == 1 { nm.Rx = min(ar, 1) * 0.22; nm.Ry = 0.22 }
            if kind == 2 { nm.A = 90; nm.Reach = 0.5 }
            if kind == 5 { nm.A = 90; nm.Rx = 0.06 }
            if kind == 6 { nm.Pts.append([u, v]); nm.Edge = 20; lassoOpen = true }
            recipe.Masks.append(nm); maskSel = recipe.Masks.count - 1; maskPick = false; maskTab = kind == 3 || kind == 6 ? 0 : 1; maskShow = true
        }
        Tell(kind == 3 ? "PAINT ON THE PHOTO" : kind == 6 ? "CLICK POINTS • CLICK THE FIRST TO CLOSE" : "DRAG THE POINTS ON THE PHOTO", nil)
    }

    func MaskHead(_ i: Int) -> Int {
        var h = min(i, recipe.Masks.count - 1)
        while h > 0 && recipe.Masks[h].Op != 0 { h -= 1 }
        return max(0, h)
    }

    func CloseLasso() {
        if !lassoOpen { return }
        lassoOpen = false
        if let m = Cur, m.`Type` == 6, !m.Shaped {
            Step("bin") { recipe.Masks.remove(at: maskSel); maskSel = max(0, maskSel - 1); maskPick = recipe.Masks.isEmpty }
            Tell("A LASSO NEEDS 3 POINTS", "no"); return
        }
        Sound.Play("keep"); Glitch(nil); Dirty(.Panel, .Photo)
    }

    /// SNAP: the shown picture in grey, long side 640 (u · h, v · h), made once per photo and shape.
    func SnapGrey() -> Bool {
        guard let shown else { return false }
        let key = (Current ?? "") + "|\(shown.width)x\(shown.height)|\(shownWhole)"
        if snapFor == key && snapGrey != nil { return true }
        let k = 640 / CGFloat(max(shown.width, shown.height))
        let w = max(3, Int(CGFloat(shown.width) * k)), h = max(3, Int(CGFloat(shown.height) * k))
        let p = Pix.from(shown, w, h)
        var g = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) { g[i] = UInt8((Int(p.D[i * 4 + 2]) * 54 + Int(p.D[i * 4 + 1]) * 183 + Int(p.D[i * 4]) * 19) >> 8) }
        snapGrey = g; snapW = w; snapH = h; snapFor = key
        return true
    }

    func LassoPoint(_ p: CGPoint) {
        guard let m = Cur, !m.Pts.isEmpty else { return }
        let r = m.Pts[0]; let (u, v) = Into(p)
        let first = Out(r[0], r[1])
        if r.count >= 6 && hypot(first.x - p.x, first.y - p.y) < S(14) { CloseLasso(); return }
        var add: [Double] = []
        if lassoSnap && SnapGrey(), let grey = snapGrey {
            let k = Double(snapH), lu = r[r.count - 2], lv = r[r.count - 1]
            let path = Mask.Snap(grey, snapW, snapH, Int(lu * k), Int(lv * k), Int(u * k), Int(v * k))
            if path.count > 1 { for j in 1..<path.count { add.append(Double(path[j].x) / k); add.append(Double(path[j].y) / k) } }
        }
        if add.isEmpty { add = [u, v] } else { add[add.count - 2] = u; add[add.count - 1] = v }
        Keep(); m.Pts[0].append(contentsOf: add); m.Centre(); Changed(true)
        Sound.Play("point\((m.Pts[0].count / 2) % 5)")
        knob = "lassodraw"; maskHold = true
    }

    /// A kind is chosen: the mask is drawn by dragging, from anywhere over the screen (also beside the photo).
    func DrawMask(_ p: CGPoint) {
        let k = maskArm; maskArm = -1
        NewMask(k, p)
        guard let m = Cur else { return }
        if k == 3 { if imgRect.contains(p) { MaskGrab(p) }; return }
        if k == 6 { knob = "lassodraw"; mask0 = m.Copy(); maskHold = true; return }
        (drawU, drawV) = Into(p)
        knob = "draw"; mask0 = m.Copy(); maskHold = true
    }

    func MaskGrab(_ p: CGPoint) {
        guard let m = Cur, !maskPick else { return }
        if m.`Type` == 6 && lassoOpen { LassoPoint(p); return }
        if m.`Type` == 3 {
            if !imgRect.contains(p) { return }
            Keep(); let (u, v) = Into(p)
            m.Pts.append([u, v]); knob = "paint"; maskHold = true; steady = CGPoint(x: u, y: v); sentPaint = Date(); Changed(true); return
        }
        var best = S(18)
        for (at, kind) in Knobs(m) { let d = hypot(at.x - p.x, at.y - p.y); if d < best { best = d; knob = kind } }
        if knob == nil { return }
        let (pu, pv) = Into(p)
        ku = pu - m.U; kv = pv - m.V; mask0 = m.Copy(); maskHold = true
        Dirty(.Photo)
    }

    func MaskDrag(_ p: CGPoint) {
        guard let m = Cur, let knob else { return }
        Keep()
        let (u, v) = Into(p)
        if knob == "paint" {
            // steady hand: the line point trails the pointer on a short string; the photo follows about 20 times a second
            var sx = Double(steady.x), sy = Double(steady.y)
            let ddx = u - sx, ddy = v - sy, dd = (ddx * ddx + ddy * ddy).squareRoot(), str = m.R * 0.35
            if dd <= str { return }
            let kk = (dd - str) / dd; sx += ddx * kk; sy += ddy * kk; steady = CGPoint(x: sx, y: sy)
            let st = m.Pts[m.Pts.count - 1]
            if ((sx - st[st.count - 2]) * (sx - st[st.count - 2]) + (sy - st[st.count - 1]) * (sy - st[st.count - 1])).squareRoot() <= max(0.003, m.R * 0.12) { return }
            m.Pts[m.Pts.count - 1].append(contentsOf: [sx, sy])
            if Date().timeIntervalSince(sentPaint) > 0.045 { sentPaint = Date(); Changed(true) } else { Dirty(.Photo) }
            return
        }
        if knob == "lassodraw" {
            let r = m.Pts[0]
            if ((u - r[r.count - 2]) * (u - r[r.count - 2]) + (v - r[r.count - 1]) * (v - r[r.count - 1])).squareRoot() < 0.006 { return }
            m.Pts[0].append(contentsOf: [u, v]); m.Centre(); Changed(true); return
        }
        if knob.hasPrefix("v:"), let j = Int(knob.dropFirst(2)) {
            if m.Pts[0].count > j * 2 + 1 { m.Pts[0][j * 2] = u; m.Pts[0][j * 2 + 1] = v; m.Centre(); Changed(true) }
            return
        }
        if knob == "move" && m.`Type` == 6 {
            let nu = u - ku, nv = v - kv, du = nu - m.U, dv = nv - m.V
            var j = 0; while j + 1 < m.Pts[0].count { m.Pts[0][j] += du; m.Pts[0][j + 1] += dv; j += 2 }
            m.U = nu; m.V = nv; Changed(true); return
        }
        if knob == "draw" {
            let ddx = u - drawU, ddy = v - drawV, d = (ddx * ddx + ddy * ddy).squareRoot(), an = atan2(ddy, ddx) * 180 / .pi
            if d < 0.004 { return }
            switch m.`Type` {
            case 0: m.U = (u + drawU) / 2; m.V = (v + drawV) / 2; m.A = an + 180; m.Edge = Int(min(max(d / 2 / 0.42 * 100, 3), 100))
            case 1: m.U = drawU; m.V = drawV; m.Rx = max(0.01, d); m.Ry = m.Rx
            case 2: m.U = drawU; m.V = drawV; m.A = an; m.Reach = max(0.02, d)
            case 5: m.U = drawU; m.V = drawV; m.A = an; m.Rx = max(0.005, d)
            default: break
            }
            Changed(true); return
        }
        let dx = u - m.U, dy = v - m.V, ang = atan2(dy, dx) * 180 / .pi, dist = (dx * dx + dy * dy).squareRoot()
        let k = Double.pi / 180, ca = cos(m.A * k), sa = sin(m.A * k), along = dx * ca + dy * sa, across = -dx * sa + dy * ca
        switch knob {
        case "move": m.U = u - ku; m.V = v - kv
        case "turn": m.A = m.`Type` == 0 || m.`Type` == 5 ? ang - 90 : ang + 90
        case "edge":
            if m.`Type` == 0 { m.Edge = Int(min(max(abs(along) / 0.42 * 100, 0), 100)) }
            else if m.`Type` == 1 || m.`Type` == 5 { m.Edge = Int(min(max((1 - max(0, -along) / max(0.001, m.Rx)) * 100, 0), 100)) }
            else { let gg = abs(atan2(across, along)) * 180 / .pi; m.Edge = Int(min(max((1 - gg / max(1, m.S)) * 100, 0), 100)) }
        case "rx": m.Rx = max(m.`Type` == 5 ? 0.005 : 0.01, abs(along))
        case "ry": m.Ry = max(0.01, abs(across))
        case "aim": m.A = ang; m.Reach = max(0.02, dist)
        case "spread": m.S = min(max(abs(atan2(across, along)) * 180 / .pi, 2), 89)
        default: break
        }
        Changed(true)
    }

    // MARK: curve

    var freeSel = 0, freeIdx = -1, freeStart = CGPoint.zero, free0 = CGPoint.zero

    /// FREE ↔ 5 POINTS. Going free starts from the line as it is now, so nothing jumps.
    func ToggleFree() {
        let md = Mode
        if recipe.IsFree(md) { Step("tap") { recipe.SetFree(md, []) }; return }
        let five = Engine.Points.map { Float(recipe["\(md)C\($0)"]) }
        let pts = (0..<5).map { i in CGPoint(x: CGFloat(i) / 4, y: CGFloat(Core.Curve(five, Float(i) / 4))) }
        Step("tap") { recipe.SetFree(md, pts); for p in Engine.Points { recipe.V.removeValue(forKey: "\(md)C\(p)") } }
        freeSel = 2
    }

    func Curve(_ b: PanelBuild, _ room: CGFloat) {
        let Qp = Q, md = Mode
        Tabs(b, Engine.Modes("CURVE"), md) { i in self.mode["CURVE"] = i; self.Glitch("tab\(i)") }
        let rows = max(60, Int(room / Qp) - b.Y - 3 - 20 - 18 - 2), n = b.C, top = b.Y
        let mx = 14, my = 9, pw = n - mx * 2, ph = rows - my * 2, left = mx, up = top + my
        let graph = CGRect(0, CGFloat(top) * Qp, CGFloat(n) * Qp, CGFloat(rows) * Qp)
        b.Plates.append(graph)
        let gh = Hit(graph, kind: .Curve); gh.Len = CGFloat(ph) * Qp; gh.Zone = Int(CGFloat(mx) * Qp); b.Hits.append(gh)
        let grid = b.Body.Ink(GColor(74, 74, 74)), haze = b.Body.Ink(GColor(48, 48, 48)), edge = b.Body.Ink(GColor(77, 77, 77))
        for x in 0..<pw {
            let bb = Double(x) / Double(pw - 1) * 63; let i = Int(bb); let z = Float(bb - Double(i))
            let v = hist[i] * (1 - z) + hist[min(63, i + 1)] * z; let t = Int(v * Float(ph) * 0.8)
            if x % 2 == 0 { var j = 2; while j < max(2, t) { b.Body.Set(left + x, up + ph - 1 - j, haze); j += 2 } }
            b.Body.Set(left + x, up + ph - 1 - t, edge)
        }
        for i in 0...4 {
            let gx = left + i * (pw - 1) / 4, gy = up + i * (ph - 1) / 4
            for j in stride(from: 0, to: ph, by: 4) { b.Body.Set(gx, up + j, grid) }
            for j in stride(from: 0, to: pw, by: 4) { b.Body.Set(left + j, gy, grid) }
        }
        let line = [Sk.On, MainView.Chips[0], MainView.Chips[3], MainView.Chips[5]][md]
        let shades = (1...5).map { k in b.Body.Ink(GColor(a: k * 51, line)) }
        let pts = Engine.Points.map { Float(recipe["\(md)C\($0)"]) }
        let free = recipe.IsFree(md), fin = recipe.FreeInput(md)
        let top0 = Double(ph - 1)
        func Yc(_ u: Double) -> Double { let x = Float(min(max(u, 0), 1)); return Double(1 - (free ? Core.CurveFree(fin, x) : Core.Curve(pts, x))) * top0 }
        let e = 1.0 / Double(pw - 1)
        for x in 0..<pw {
            let u = Double(x) * e, v = Yc(u), slope = (Yc(u + e) - Yc(u - e)) / (min(1, u + e) - max(0, u - e)) * e
            let k = (1 + slope * slope).squareRoot(), reach = Int(ceil(2.2 * k))
            let lo = max(-3, Int(v) - reach), hi = min(ph + 2, Int(v) + 1 + reach)
            if lo > hi { continue }
            for rr in lo...hi {
                let a = Int((min(max(1.75 - abs(Double(rr) - v) / k, 0), 1) * 5).rounded())
                if a > 0 { b.Body.Set(left + x, up + rr, shades[a - 1]) }
            }
        }
        let white = b.Body.Ink(GColor(245, 245, 245))
        // FREE: the points where they are (click the graph to add one, drag to move, double-click to take it away)
        let spots: [(Int, Int, Bool)] = free
            ? recipe.FreePoints(md).enumerated().map { (k, q) in (left + Int((q.x * CGFloat(pw - 1)).rounded()), my + Int(((1 - q.y) * CGFloat(top0)).rounded()), k == freeSel) }
            : (0..<5).map { i in (left + i * (pw - 1) / 4, my + Int(Yc(Double(i) / 4).rounded()), i == point) }
        for (cx, cy, on) in spots {
            let R = oscillo ? (on ? 4 : 2) : (on ? 7 : 4)          // OSCILLO: finer points on its finer dots
            for dy in -(R + 2)...(R + 2) { for dx in -(R + 2)...(R + 2) {
                let z = Double(dx * dx + dy * dy).squareRoot(), px = cx + dx, py = cy + dy
                if px < 0 || py < 0 || px >= n || py >= rows || z > Double(R) + 1.4 { continue }
                let ink: UInt8 = z > Double(R) + 0.4 ? EPix.None : (on ? (z > Double(R) - 1.6 || z < 2.3 ? white : EPix.None) : shades[4])
                b.Body.Set(px, top + py, ink)
            } }
        }
        b.Y += rows + 3
        if free {
            let q = recipe.FreePoints(md), k = min(max(freeSel, 0), max(0, q.count - 1))
            let t = q.isEmpty ? "" : "POINT \(k + 1)/\(q.count)   IN \(Int((q[k].x * 255).rounded()))   OUT \(Int((q[k].y * 255).rounded()))"
            b.Body.Text(t, 0, b.Y + 2, EPix.On)
            b.Body.Text("CLICK TO ADD · DRAG TO MOVE · DOUBLE-CLICK TO REMOVE", 0, b.Y + 12, EPix.Mid)
            b.Y += 22
            return
        }
        for i in 0..<5 {
            let x = i * b.C / 5, w = (i + 1) * b.C / 5 - x - 1, v = Int(pts[i]), sel2 = i == point
            let nm = Engine.Points[i], s = (v > 0 ? "+" : "") + "\(v)"
            if sel2 { b.Body.Pill(x, b.Y, w, 20) }
            let ink = sel2 ? EPix.None : (v != 0 ? EPix.On : EPix.Mid)
            b.Body.Text(nm, x + (w - EPix.W(nm)) / 2, b.Y + 2, ink); b.Body.Text(s, x + (w - EPix.W(s)) / 2, b.Y + 11, ink)
            b.Hits.append(Hit(CGRect(CGFloat(x) * Qp, CGFloat(b.Y) * Qp, CGFloat(w) * Qp, 20 * Qp), click: { self.point = i; Sound.Play("point\(i)"); self.Dirty(.Panel) }))
        }
        b.Y += 20
        Slider(b, Param(Engine.Points[point], "\(md)C\(Engine.Points[point])"), EPix.W("SHADOW") + 7)
    }

    // MARK: grading

    var GradePro: Bool { recipe["GPRO"] == 1 }
    /// GRADING PRO: 7 wheels (GLOBAL + 6 zones, kept at 3…9) instead of SHADOW / MID / HIGH (0…2), as on the phone.
    func TogglePro() {
        let on = !GradePro
        Step(on ? "unfold" : "fold") { recipe["GPRO"] = on ? 1 : 0 }
        mode["GRADING"] = on ? 3 : 0; Glitch("tab0")
    }

    func WheelHit(_ r: CGRect, _ z: Int, _ d: CGFloat) -> Hit {
        let h = Hit(r.insetBy(dx: -S(4), dy: -S(2)), kind: .Wheel); h.Zone = z; h.Len = d / CGFloat(Wheel.N) * (CGFloat(Wheel.N - 1) / 2 - 5); return h
    }

    func GradePro7(_ b: PanelBuild) {
        if Mode < 3 { mode["GRADING"] = 3 }
        let cur = Mode, W = CGFloat(b.C) * Q, gap = S(12), d = floor(min(S(132), (W - gap * 2) / 3)), gapY = S(30)
        let names = ["GLOBAL", "BLACK", "DARK", "SHADOW", "LIGHT", "HIGHLIGHT", "SPECULAR"]
        let top0 = CGFloat(b.Y) * Q + S(4), side = (W - d * 3 - gap * 2) / 2
        for k in 0..<7 {
            let z = k + 3, col = k == 0 ? 1 : (k - 1) % 3, row = k == 0 ? 0 : 1 + (k - 1) / 3
            let r = CGRect(side + CGFloat(col) * (d + gap), top0 + CGFloat(row) * (d + gapY), d, d)
            b.Discs.append((z, r))
            b.Hits.append(WheelHit(r, z, d))
            let w = EPix.W(names[k]), tx = min(max(Int(((r.midX) / Q).rounded()) - w / 2, 0), b.C - w), ty = Int(ceil((r.maxY + S(6)) / Q))
            b.Body.Text(names[k], tx, ty, z == cur ? EPix.On : EPix.Mid)
        }
        b.Y = Int(ceil((top0 + 3 * d + 3 * gapY) / Q)) + 4
        let ci = cur - 3
        b.Body.Text("\(names[ci])   HUE \(recipe["\(cur)GH"])   SAT \(recipe["\(cur)GS"])   LUM \(recipe["\(cur)GL"])", 0, b.Y, EPix.On); b.Y += 14
        nameW = max(EPix.W("BALANCE"), EPix.W(names[ci] + " LUM")) + 7
        Slider(b, Param(names[ci] + " LUM", "\(cur)GL"))
        Slider(b, Param("BLEND", "BLEND", 0, 100))
        Slider(b, Param("BALANCE"))
    }

    func Grade(_ b: PanelBuild) {
        if GradePro { GradePro7(b); return }
        if Mode > 2 { mode["GRADING"] = 0 }
        let cur = Mode, W = CGFloat(b.C) * Q, d = floor(min(S(170), W * 0.46)), gapY = S(14)
        let names = ["SHADOW", "MID", "HIGH"]
        let top0 = CGFloat(b.Y) * Q + S(4)
        for z in 0..<3 {
            let r = CGRect(S(2), top0 + CGFloat(z) * (d + gapY), d, d)
            b.Discs.append((z, r))
            b.Hits.append(WheelHit(r, z, d))
            let tx = Int(ceil((r.maxX + S(18)) / Q)), ty = Int(((r.minY + d / 2) / Q).rounded()) - 12
            let on = z == cur
            b.Body.Text(names[z], tx, ty, on ? EPix.On : EPix.Mid)
            b.Body.Text("HUE \(recipe["\(z)GH"])", tx, ty + 11, on ? EPix.On : EPix.Low)
            b.Body.Text("SAT \(recipe["\(z)GS"])", tx, ty + 20, on ? EPix.On : EPix.Low)
            b.Body.Text("LUM \(recipe["\(z)GL"])", tx, ty + 29, on ? EPix.On : EPix.Low)
            b.Hits.append(Hit(CGRect(CGFloat(tx) * Q - S(4), CGFloat(ty - 3) * Q, CGFloat(b.C - tx) * Q, 40 * Q), click: { self.mode["GRADING"] = z; Sound.Play("ball\(z)"); self.Invalidate() }))
        }
        b.Y = Int(ceil((top0 + 3 * d + 2 * gapY) / Q)) + 8
        nameW = max(EPix.W("BALANCE"), EPix.W(names[cur] + " LUM")) + 7
        Slider(b, Param(names[cur] + " LUM", "\(cur)GL"))
        Slider(b, Param("BLEND", "BLEND", 0, 100))
        Slider(b, Param("BALANCE"))
    }

    func Marker(_ g: Graphics, _ z: Int, _ r: CGRect) {
        let q = r.width / CGFloat(Wheel.N), R = Double(Wheel.N - 1) / 2
        let sat = Double(recipe["\(z)GS"]) / 100, hue = Double(recipe["\(z)GH"]) / 360
        let mx = Int((R + cos(hue * 2 * .pi) * (R - 5) * sat).rounded()), my = Int((R - sin(hue * 2 * .pi) * (R - 5) * sat).rounded())
        let ring = CGMutablePath(), whiteP = CGMutablePath(), inner = CGMutablePath()
        func Dot(_ p: CGMutablePath, _ x: Int, _ y: Int) { let k = q * 0.5; p.addEllipse(in: CGRect(r.minX + (CGFloat(x) + 0.5) * q - k, r.minY + (CGFloat(y) + 0.5) * q - k, k * 2, k * 2)) }
        if Mode == z {
            for y in 0..<Wheel.N { for x in 0..<Wheel.N {
                let d = ((Double(x) - R) * (Double(x) - R) + (Double(y) - R) * (Double(y) - R)).squareRoot()
                if d <= R + 0.35 && d > R - 0.65 { Dot(ring, x, y) }
            } }
        }
        for dy in -4...4 { for dx in -4...4 {
            let d = Double(dx * dx + dy * dy).squareRoot()
            if d <= 2 { Dot(inner, mx + dx, my + dy) } else if d <= 3.2 { Dot(whiteP, mx + dx, my + dy) }
        } }
        g.fillPath(GColor(245, 245, 245), ring)
        g.fillEllipse(GColor(4, 4, 4), r.minX + CGFloat(mx - 4) * q, r.minY + CGFloat(my - 4) * q, q * 9, q * 9)
        g.fillPath(sat > 0 ? Wheel.Tone(hue, 1) : GColor(18, 18, 18), inner)
        g.fillPath(.white, whiteP)
    }

    // MARK: LUT thumbnails

    func LutGrid(_ g: Graphics, _ r: CGRect, _ clip0: CGRect) {
        let cols = 3, gap = S(8), w = (r.width - gap * CGFloat(cols - 1)) / CGFloat(cols), h = w * 0.66, lab = S(18)
        lutMax = max(0, CGFloat((looks.count + cols) / cols) * (h + lab + gap) - r.height)
        lutScroll = min(max(lutScroll, 0), lutMax)
        let clip = CGRect(r.minX - S(4), r.minY - S(4), r.width + S(8), r.height + S(4)).intersection(clip0)
        g.save(); g.clip(clip)
        let pk = recipe.Look + 1
        Halo(g, "lut", recipe.Look, CGRect(r.minX + CGFloat(pk % cols) * (w + gap), r.minY + CGFloat(pk / cols) * (h + lab + gap) - lutScroll, w, h), S(6), .Panel)
        for i in -1..<looks.count {
            let k = i + 1
            let cr = CGRect(r.minX + CGFloat(k % cols) * (w + gap), r.minY + CGFloat(k / cols) * (h + lab + gap) - lutScroll, w, h)
            if cr.maxY + lab < clip.minY || cr.minY > clip.maxY { continue }
            let on = recipe.Look == i
            let path = RoundPath(cr, S(6))
            if let t = lutThumbs[i] {
                g.save(); g.clip(path)
                let kk = max(cr.width / CGFloat(t.width), cr.height / CGFloat(t.height))
                g.drawImage(t, CGRect(cr.minX + (cr.width - CGFloat(t.width) * kk) / 2, cr.minY + (cr.height - CGFloat(t.height) * kk) / 2, CGFloat(t.width) * kk, CGFloat(t.height) * kk))
                g.restore()
            } else { g.fillPath(GColor(38, 38, 38), path) }
            var name = i < 0 ? "NONE" : looks[i].Name
            let q = Q, fit = max(1, Int(w / (6 * q)))
            if name.count > fit { name = String(name.prefix(fit)) }
            let px = EPix(Int(w / q), 7, Sk); px.Text(name, (px.Cols - EPix.W(name)) / 2, 0, on ? EPix.On : EPix.Mid); px.Draw(g, cr.minX, cr.maxY + S(5), q)
            let look = i
            let hr = CGRect(cr.minX, cr.minY, w, h + lab).intersection(clip)
            if hr.height > 0 { hits.append(Hit(hr, key: "lut", click: { self.Step("film\((look + 1) % 4)") { self.recipe.Look = look } })) }
        }
        g.restore()
    }

    // MARK: the LED strip: the menu, as on the phone

    var barGrid: CGImage?, barGridKey = ""

    func DrawBar(_ g: Graphics, _ r: CGRect) {
        let q = Q
        g.fillPath(GColor(a: 178, 255, 255, 255), RoundPath(CGRect(r.minX, r.minY + S(1.5), r.width, r.height), r.height / 2))
        g.fillPath(GColor(3, 3, 3), RoundPath(r, r.height / 2))
        let cols = Int(r.width / q)
        g.save(); g.clip(RoundPath(r, r.height / 2))
        let gy = r.minY + (r.height - 28 * q) / 2
        // the dim dot grid behind is drawn once
        let gk = "\(cols)|\(q)|\(px)"
        if gk != barGridKey || barGrid == nil, let bm = GBitmap(Int(CGFloat(cols) * q * px), Int(28 * q * px), scale: px) {
            let grid = EPix(cols, 28, Skin.Of(0)); let ink = grid.Ink(GColor(20, 20, 20))
            for y in 0..<28 { for x in 0..<cols { grid.Set(x, y, ink) } }
            grid.Draw(bm.graphics, 0, 0, q)
            bm.touched(); barGrid = bm.image; barGridKey = gk
        }
        g.drawImage(barGrid, CGRect(r.minX, gy, CGFloat(cols) * q, 28 * q), quality: .none)
        let px = EPix(cols, 28, Skin.Of(0))
        let all = Engine.Groups + ["LIBRARY", "BACKUP"]
        let cur = screen == "edit" ? group : screen.uppercased()
        let wide = EPix.W(cur) + 36, each = max(26, min(44, (cols - 4 - wide) / max(1, all.count - 1)))
        var x0 = 2
        for gName in all {
            let isScreen = gName == "LIBRARY" || gName == "BACKUP"
            let on = gName == cur && (isScreen || page != "tools" || !panelHidden)
            let w = gName == cur ? wide : each
            if on {
                px.Pill(x0, 2, w, 24)
                px.Icon(EIcon.Of(gName), x0 + 10, 9, EPix.None)
                px.Run = glitch; px.Text(gName, x0 + 24, 10, EPix.None); px.Run = 0
            } else if gName == cur {
                px.Ring(x0, 2, w, 24, EPix.Mid)
                px.Icon(EIcon.Of(gName), x0 + 10, 9, EPix.On)
                px.Text(gName, x0 + 24, 10, EPix.On)
            } else {
                let t = Touched(gName), c = x0 + w / 2
                px.Icon(EIcon.Of(gName), c - 4, 9, t ? EPix.On : EPix.Mid)
                if t { for k in -1...1 { px.Set(c + k, 22, EPix.On) } }
            }
            hits.append(Hit(CGRect(r.minX + CGFloat(x0) * q, r.minY, CGFloat(w) * q, r.height), key: "bar", click: { if isScreen { self.ShowScreen(gName.lowercased()) } else { self.OpenGroup(gName) } }))
            x0 += w
        }
        px.Draw(g, r.minX, gy, q)
        g.restore()
    }

    func Touched(_ g: String) -> Bool {
        func any(_ ks: [String]) -> Bool { ks.contains { recipe[$0] != Recipe.Def($0) } }
        switch g {
        case "CURVE": return (0..<4).contains { m in recipe.IsFree(m) || any(Engine.Points.map { "\(m)C\($0)" }) }
        case "COLOR": return any(["TEMP", "TINT", "VIBRANCE", "SATURATION"]) || (0..<3).contains { m in any(Engine.Hues.map { "\(m)X\($0)" }) }
        case "GRADING": return any((0..<10).flatMap { ["\($0)GS", "\($0)GL"] } + ["BLEND", "BALANCE"])
        case "MASK": return !recipe.Masks.isEmpty
        case "TONE FX": return recipe.Look >= 0 || recipe.Mist > 0
        case "STYLE": return recipe.Fx > 0
        case "CROP": return recipe.Geometry
        case "WATERMARK": return recipe.Mark > 0
        case "SAVE", "LIBRARY", "BACKUP": return false
        default: return any(Engine.Params(g, 0).map { $0.Key })
        }
    }

    // MARK: photos on the left

    // 1 or 2 columns, or away (the screen takes the room). G changes it, so does GALLERY in the title bar
    var stripCols = 1, stripShown = true

    /// GALLERY ×1 → ×2 → OFF → ×1.
    func NextGallery() {
        if !stripShown { stripShown = true; stripCols = 1 } else if stripCols == 1 { stripCols = 2 } else { stripShown = false }
        folderMenu = false
        Sound.Play(stripShown ? "unfold" : "fold")
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        try? (stripShown ? "\(stripCols)" : "0").write(toFile: (Store.ConfigDir as NSString).appendingPathComponent("gallery"), atomically: true, encoding: .utf8)
        // keep the photo being edited in view
        if stripShown && sel >= 0 { let th = stripCols == 2 ? S(112) : S(102); stripTarget = max(0, CGFloat(sel / stripCols) * (th + S(10)) - S(120)); stripScroll = stripTarget }
        Invalidate()
    }

    func DrawStrip(_ g: Graphics, _ r: CGRect) {
        let p = P(1.5), ih = S(38)
        let imp = CGRect(r.minX, r.maxY - ih, r.width, ih)
        // one long screen: the name and the count at its top, the photos under them
        let scr = CGRect(r.minX, r.minY, r.width, imp.minY - S(12) - r.minY)
        ScreenBox(g, scr, S(20), .black)
        let head = CGRect(scr.minX, scr.minY, scr.width, S(34))
        let name = view == nil ? "ALL PHOTOS" : (view! as NSString).lastPathComponent.uppercased()
        let cnt = "\(files.count)", cw = Dots.width(cnt, p)
        Dots.draw(g, (folderMenu ? "▴ " : "▾ ") + Dots.fit(name, head.width - S(44) - cw, p), head.minX + S(14), head.minY + (head.height - Dots.height(p)) / 2, p, folderMenu ? Red : Lit)
        Dots.draw(g, cnt, head.maxX - S(14) - cw, head.minY + (head.height - Dots.height(p)) / 2, p, Dim)
        hits.append(Hit(head, key: "head", click: { self.folderMenu = !self.folderMenu; self.menuScroll = 0; Sound.Play(self.folderMenu ? "unfold" : "fold"); self.Invalidate() }))
        // a row of dots under the name
        let rule = CGMutablePath()
        var rx = head.minX + S(14)
        while rx < head.maxX - S(14) { rule.addEllipse(in: CGRect(rx - S(0.8), head.maxY - S(0.8), S(1.6), S(1.6))); rx += S(5) }
        g.fillPath(GColor(a: 110, Lit), rule)

        ScreenBox(g, imp, imp.height / 2, GColor(10, 10, 10))
        Dots.center(g, "+ IMPORT", imp, p, GColor(205, 205, 205))
        hits.append(Hit(imp, click: PickFiles))

        let pad = S(12)
        let list = CGRect(scr.minX + pad, head.maxY + S(10), scr.width - pad * 2, scr.maxY - S(10) - head.maxY - S(10))
        let cols = stripCols, gap = S(10), colW = (list.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let th = (cols == 2 ? colW * 0.8 : list.width * 0.68).rounded(), rows = (files.count + cols - 1) / cols
        let mx = max(0, CGFloat(rows) * (th + gap) - gap - list.height)
        stripTarget = min(max(stripTarget, 0), mx); stripScroll = min(max(stripScroll, 0), mx)
        // the photos slide under the screen's edge: clip to its inside
        g.save(); g.clip(RoundPath(CGRect(scr.minX + S(3), head.maxY + S(3), scr.width - S(6), scr.maxY - head.maxY - S(6)), S(16)))
        if files.isEmpty {
            let lines = ["NO PHOTOS", "DROP THEM ON", "THE WINDOW", "OR + IMPORT"]
            for (i, l) in lines.enumerated() { Dots.draw(g, l, list.minX + S(4), list.minY + CGFloat(i) * S(16), P(1.25), GColor(225, 225, 225)) }
        }
        func cell(_ i: Int) -> CGRect { CGRect((list.minX + CGFloat(i % cols) * (colW + gap)).rounded(), (list.minY + CGFloat(i / cols) * (th + gap) - stripScroll).rounded(), colW.rounded(), th) }
        // the halo first: the photos paint over its inside
        if sel >= 0 && sel < files.count { Halo(g, "strip", sel, cell(sel), S(10), .Strip) }
        let first = max(0, (Int(stripScroll / (th + gap)) - 1) * cols), last = min(files.count - 1, (Int((stripScroll + list.height) / (th + gap)) + 2) * cols - 1)
        if first <= last {
            for i in first...last {
                let cr = cell(i)
                if i != sel { g.fillPath(Rim, RoundPath(cr.inflated(S(1), S(1)), S(11))) }
                if !Cell(g, files[i], cr) {
                    g.fillPath(GColor(14, 14, 14), RoundPath(cr, S(10)))
                    if Store.IsVideo(files[i]) { Dots.center(g, "VIDEO", cr, P(1.25), Dim) }
                }
                if saved[files[i]] != nil { g.fillEllipse(Led, cr.maxX - S(13), cr.minY + S(6), S(7), S(7)) }
                let k2 = i
                hits.append(Hit(cr.intersection(list.inflated(0, S(8))), key: "strip", click: { self.Open(k2) }))
            }
        }
        g.restore()
        hits.insert(Hit(list, key: "strip"), at: 0)
    }

    func DrawMenu(_ g: Graphics) {
        let ma = MenuAnchor, head = CGRect(ma.minX, ma.minY, ma.width, S(32))
        let p = P(1.5)
        var items: [(String, () -> Void, Bool)] = [("ALL PHOTOS", { self.ShowFolder(nil) }, view == nil)]
        for d in store.Folders() {
            let rel = d.hasPrefix(store.Root) ? String(d.dropFirst(store.Root.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : d
            items.append(("  " + rel.uppercased(), { self.ShowFolder(d) }, view?.lowercased() == d.lowercased()))
        }
        let outside = view != nil && (store.Root.isEmpty || !view!.lowercased().hasPrefix(store.Root.lowercased()))
        items.append(("MAC PHOTOS…", PickPhotos, false))
        items.append(("OTHER FOLDER…", BrowseOther, outside))
        items.append(("BACKUP FOLDER…", ChooseFolder, false))
        let row = S(30)
        let menu = CGRect(head.minX, oscillo ? head.minY : head.maxY + S(8), S(300), min(CGFloat(items.count) * row + S(12), ma.height - S(60)))
        ScreenBox(g, menu, S(12), GColor(10, 10, 10))
        hits.append(Hit(menu, key: "menu"))
        g.save(); g.clip(menu)
        menuScroll = min(max(menuScroll, 0), max(0, CGFloat(items.count) * row + S(12) - menu.height))
        for (i, it) in items.enumerated() {
            let ir = CGRect(menu.minX + S(6), menu.minY + S(6) + CGFloat(i) * row - menuScroll, menu.width - S(12), row - S(2))
            if ir.maxY < menu.minY || ir.minY > menu.maxY { continue }
            if it.2 { g.fillRect(GColor(a: 50, Red), ir) }
            Dots.draw(g, Dots.fit(it.0, ir.width - S(16), p), ir.minX + S(8), ir.minY + (ir.height - Dots.height(p)) / 2, p, it.2 ? Red : Lit)
            hits.append(Hit(ir.intersection(menu), key: "menu", click: it.1))
        }
        g.restore()
    }

    // MARK: input

    func At(_ p: CGPoint) -> Hit? {
        for list in [overlay, layers[.Title]!.Hits, layers[.Bar]!.Hits, layers[.Strip]!.Hits] {
            if let h = list.last(where: { $0.R.contains(p) }) { return h }
        }
        if screen != "edit" { return layers[.Screen]!.Hits.last { $0.R.contains(p) } }
        if panelIn > 0.5 {
            let ph = layers[.Panel]!.Hits
            if let h = ph.last(where: { $0.R.contains(p) && $0.Key != "panel" })
                ?? ph.last(where: { $0.Kind == .Slider && $0.R.insetBy(dx: -S(18), dy: -S(3)).contains(p) })
                ?? ph.last(where: { $0.R.contains(p) }) { return h }
        }
        return layers[.Photo]!.Hits.last { $0.R.contains(p) } ?? layers[.Screen]!.Hits.last { $0.R.contains(p) }
    }

    func Keep() { if !kept { kept = true; Push() } }
    func loc(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) { Down(e, false) }
    override func rightMouseDown(with e: NSEvent) { Down(e, true) }
    override func mouseDragged(with e: NSEvent) { Drag(e) }
    override func mouseUp(with e: NSEvent) { Up(e) }
    override func rightMouseUp(with e: NSEvent) { Up(e) }

    func Down(_ e: NSEvent, _ right: Bool) {
        window?.makeFirstResponder(self)
        if introAt != nil { EndIntro(); return }
        let p = loc(e)
        let h = At(p)
        if Popping { if let c = h?.Click { c() }; return }
        if folderMenu && h?.Key != "menu" && h?.Key != "head" { folderMenu = false; Sound.Play("fold"); Invalidate(); return }
        // our own title bar: dragging the empty part moves the window, a double click zooms it
        if h == nil && p.y < TitleH {
            if e.clickCount == 2 { window?.zoom(nil) } else { window?.performDrag(with: e) }
            return
        }
        if e.clickCount == 2, h?.Kind == .Photo, !Masking {
            if zoom != 1 || pan != .zero { zoom = 1; pan = .zero; Sound.Play("zoom0"); Dirty(.Photo) }
            return
        }
        down = h; downAt = p; rightButton = right; axis = 0; kept = false; knob = nil
        if let h, h.Click != nil, h.R.width < S(320), h.R.height < S(120) { Pulse(h.R) }
        scroll0 = h?.Key == "lut" || h?.Key == "hlut" ? lutScroll : h?.Key == "strip" || h?.Key == "hstrip" ? stripTarget : h?.Key == "lib" ? libTarget : panelTarget
        guard let h, !right else { return }
        switch h.Kind {
        case .Slider, .Knob: v0 = h.P!.Key.hasPrefix("~") ? OscGet(h.P!.Key) : recipe[h.P!.Key]; fineAcc = 0; fineLast = 0; fineNow = 1
        case .Curve where recipe.IsFree(Mode):
            let side = CGFloat(h.Zone), wdt = h.R.width, plotTop = h.R.minY + (h.R.height - h.Len) / 2
            let u = (p.x - h.R.minX - side) / max(1, wdt - side * 2), w = 1 - (p.y - plotTop) / max(1, h.Len)
            free0 = CGPoint(x: u, y: w); freeIdx = -1
            let pts = recipe.FreePoints(Mode); var best = 22 * Q / 2 + 10
            for (k, q) in pts.enumerated() {
                let dd = (pow((q.x - u) * (wdt - side * 2), 2) + pow((q.y - w) * h.Len, 2)).squareRoot()
                if dd < best { best = dd; freeIdx = k }
            }
            if freeIdx >= 0 { freeStart = pts[freeIdx]; if freeSel != freeIdx { freeSel = freeIdx; Sound.Play("point\(freeIdx % 5)"); Dirty(.Panel) } }
        case .Curve:
            let side = CGFloat(h.Zone), wdt = h.R.width
            let i = min(max(Int(((p.x - h.R.minX - side) / max(1, wdt - side * 2) * 4).rounded()), 0), 4)
            if point != i { point = i; Sound.Play("point\(i)"); Dirty(.Panel) }
            v0 = recipe["\(Mode)C\(Engine.Points[point])"]
        case .Wheel:
            if Mode != h.Zone { mode["GRADING"] = h.Zone; Sound.Play("ball\(h.Zone % 3)"); Dirty(.Panel) }
            v0 = recipe["\(h.Zone)GS"]; a0 = recipe["\(h.Zone)GH"]
            if h.Key == "oscwheel" { OscWheelAt(h, p) }           // OSCILLO: the colour right under the pointer
        case .Crop: CropGrab(p)
        case .Photo:
            pan0 = pan
            if Masking && !comparing { if maskArm >= 0 { DrawMask(p) } else { MaskGrab(p) } }
        default: break
        }
    }

    func CropGrab(_ p: CGPoint) {
        if !shownWhole || imgW == 0 { down = nil; return }
        let k = imgRect.width / imgW
        let f0 = recipe.Frame(imgW, imgH)
        let f = CGRect(imgRect.minX + f0.minX * k, imgRect.minY + f0.minY * k, f0.width * k, f0.height * k)
        cropStart = f0
        let near = S(30), inX = min(near, f.width * 0.3), inY = min(near, f.height * 0.3)
        cl = false; cr = false; ct = false; cb = false
        if p.x > f.minX - near && p.x < f.maxX + near && p.y > f.minY - near && p.y < f.maxY + near {
            cl = p.x < f.minX + inX; cr = p.x > f.maxX - inX; ct = p.y < f.minY + inY; cb = p.y > f.maxY - inY
        }
    }

    func CropMoved(_ dx0: CGFloat, _ dy0: CGFloat) -> CGRect {
        let k = imgRect.width / imgW, dx = dx0 / k, dy = dy0 / k
        let f = cropStart, W = imgW, H = imgH, small = S(30) / k
        let sides = cl || cr || ct || cb
        if !sides { return CGRect(min(max(f.minX + dx, 0), W - f.width), min(max(f.minY + dy, 0), H - f.height), f.width, f.height) }
        if !recipe.ShapeHeld {
            var x0 = f.minX, x1 = f.maxX, y0 = f.minY, y1 = f.maxY
            if cl { x0 = min(max(x0 + dx, 0), x1 - small) }
            if cr { x1 = min(max(x1 + dx, x0 + small), W) }
            if ct { y0 = min(max(y0 + dy, 0), y1 - small) }
            if cb { y1 = min(max(y1 + dy, y0 + small), H) }
            return CGRect(x0, y0, max(1, x1 - x0), max(1, y1 - y0))
        }
        var sum: CGFloat = 0, n: CGFloat = 0
        if cl { sum += 1 - dx / f.width; n += 1 }
        if cr { sum += 1 + dx / f.width; n += 1 }
        if ct { sum += 1 - dy / f.height; n += 1 }
        if cb { sum += 1 + dy / f.height; n += 1 }
        let midX = f.midX, midY = f.midY
        let roomX = cl ? f.maxX : (cr ? W - f.minX : 2 * min(midX, W - midX))
        let roomY = ct ? f.maxY : (cb ? H - f.minY : 2 * min(midY, H - midY))
        let most = min(roomX / f.width, roomY / f.height), least = min(most, small / min(f.width, f.height))
        let kk = min(max(sum / max(1, n), least), most)
        let w = f.width * kk, h = f.height * kk
        let x = cl ? f.maxX - w : (cr ? f.minX : midX - w / 2), y = ct ? f.maxY - h : (cb ? f.minY : midY - h / 2)
        return CGRect(x, y, w, h)
    }

    func Drag(_ e: NSEvent) {
        guard let down else { return }
        let p = loc(e)
        let dx = p.x - downAt.x, dy = p.y - downAt.y
        if rightButton { return }
        if let k = down.Key, k.hasPrefix("maskkind:") {
            if axis == 0 && (dx * dx + dy * dy).squareRoot() >= 6 { axis = 3; NSCursor.closedHand.set() }
            return
        }
        if axis == 0 {
            if (dx * dx + dy * dy).squareRoot() < 4 { return }
            switch down.Kind {
            case .Curve, .Wheel, .Crop, .Photo, .Knob: axis = 1
            case .Slider: axis = abs(dx) >= abs(dy) ? 1 : 2
            default: axis = 2
            }
        }
        if axis == 2 {
            switch down.Key ?? "" {
            case "lut": lutScroll = min(max(scroll0 - dy, 0), lutMax); Dirty(.Panel)
            case "strip": stripTarget = scroll0 - dy; stripScroll = stripTarget; Dirty(.Strip)
            case "hlut": lutScroll = min(max(scroll0 - (abs(dx) >= abs(dy) ? dx : dy), 0), lutMax); Dirty(.Strip)
            case "hstrip": stripTarget = scroll0 - (abs(dx) >= abs(dy) ? dx : dy); stripScroll = stripTarget; Dirty(.Strip)
            case "lib": libTarget = scroll0 - dy; libScroll = libTarget; Dirty(.Screen)
            default: panelTarget = scroll0 - dy; panelScroll = panelTarget; Dirty(.Panel)
            }
            return
        }
        switch down.Kind {
        case .Knob: KnobDrag(down, dx, dy)
        case .Slider:
            guard let pr = down.P else { return }
            let def = down.Zone
            // FINE: the further the pointer goes off the bar (up or down), the finer it moves: 1/2, 1/4, 1/10
            let off = abs(dy) / S(1)
            let fine = off < 40 ? 1 : off < 90 ? 2 : off < 150 ? 4 : 10
            if fine != fineNow { fineNow = fine; note = fine > 1 ? "FINE 1/\(fine)" : ""; noteAt = Date(); Sound.Play("tab1"); Dirty(.Photo) }
            fineAcc += (dx - fineLast) / max(1, down.Len) * CGFloat(pr.Hi - pr.Lo) / CGFloat(fine); fineLast = dx
            let n = min(max(v0 + Int(fineAcc.rounded()), pr.Lo), pr.Hi), old2 = recipe[pr.Key]
            if n == old2 { return }
            Keep()
            let part = max(1, (pr.Hi - pr.Lo) / 50)
            if n == def || ((n > def) != (old2 > def) && old2 != def) { Sound.Play("zero") }
            else if n == pr.Lo || n == pr.Hi { Sound.Play("end") }
            else if (n - pr.Lo) / part != (old2 - pr.Lo) / part { Sound.Step(Double(n - pr.Lo) / Double(pr.Hi - pr.Lo)) }
            recipe[pr.Key] = n; Changed(true)
        case .Curve where recipe.IsFree(Mode):
            let md = Mode; var pts = recipe.FreePoints(md)
            if freeIdx < 0 || freeIdx >= pts.count { return }
            let i = freeIdx, last = pts.count - 1, side = CGFloat(down.Zone), wdt = down.R.width
            var x = freeStart.x + dx / max(1, wdt - side * 2)
            let y = min(max(freeStart.y - dy / max(1, down.Len), 0), 1)
            // the ends stay at the ends; the others keep their order
            x = i == 0 ? 0 : i == last ? 1 : min(max(x, pts[i - 1].x + 0.01), pts[i + 1].x - 0.01)
            if Int(y * 40) != Int(pts[i].y * 40) { Sound.Play("line\(min(max(Int(y * 12), 0), 11))") }
            pts[i] = CGPoint(x: x, y: y)
            Keep(); recipe.SetFree(md, pts); Changed(true)
        case .Curve:
            let k = "\(Mode)C\(Engine.Points[point])"
            let n = min(max(v0 - Int((dy / down.Len * 200).rounded()), -100), 100), old2 = recipe[k]
            if n == old2 { return }
            Keep()
            if n == 0 { Sound.Play("zero") } else if (n + 100) / 5 != (old2 + 100) / 5 { Sound.Play("line\(min(max((n + 100) * 12 / 201, 0), 11))") }
            recipe[k] = n; Changed(true)
        case .Wheel where down.Key == "oscwheel": OscWheelAt(down, p)
        case .Wheel:
            let z = down.Zone, a = Double(a0) * .pi / 180, rr = Double(v0) / 100
            let x = cos(a) * rr + Double(dx / down.Len), y = sin(a) * rr - Double(dy / down.Len)
            let sat = Int((min(1, (x * x + y * y).squareRoot()) * 100).rounded()), hue = (Int((atan2(y, x) * 180 / .pi).rounded()) + 360) % 360
            let os = recipe["\(z)GS"], oh = recipe["\(z)GH"]
            if sat == os && (sat == 0 ? 0 : hue) == oh { return }
            if hue / 30 != oh / 30 || sat / 10 != os / 10 { Sound.Play("hue\(min(max(hue * 12 / 360, 0), 11))") }
            Keep(); recipe["\(z)GS"] = sat; recipe["\(z)GH"] = sat == 0 ? 0 : hue; Changed(true)
        case .Crop:
            let f = CropMoved(dx, dy)
            let before = recipe.Json
            Keep()
            recipe.Place(f, imgW, imgH)
            if recipe.Json != before {
                let part = (f.width / imgW + f.height / imgH) / 2
                if (cl || cr || ct || cb) && Int(part * 40) != Int((cropStart.width / imgW + cropStart.height / imgH) / 2 * 40) { Sound.Step(Double(part)) }
                Dirty(.Photo, .Bar)
            }
        case .Photo:
            if Masking && knob != nil { MaskDrag(p); return }
            if zoom > 1.01 { pan = CGPoint(pan0.x + dx, pan0.y + dy); Dirty(.Photo) }
        default: break
        }
    }

    func Up(_ e: NSEvent) {
        let h = down; down = nil
        if fineNow > 1 { fineNow = 1; note = ""; Dirty(.Photo) }
        if axis == 3, let k = h?.Key, k.hasPrefix("maskkind:") {
            NSCursor.arrow.set(); axis = 0
            let p = loc(e)
            if imgRect.contains(p), let kind = Int(k.dropFirst(9)) { NewMask(kind, p) }
            return
        }
        if maskHold { maskHold = false; Dirty(.Photo) }
        if kept { kept = false; knob = nil; Changed(); return }
        knob = nil
        guard let h, axis == 0 else { return }
        if rightButton { h.Right?(); return }
        switch h.Kind {
        case .Key:
            if let c = h.Click { if h.Key != "head" && h.Key != "bar" && h.Key != "caption" { Sound.Play("tap") }; c() }
        case .Knob where h.P?.Key.hasPrefix("~") == true: OscClickKnob(h.P!)
        case .Slider, .Knob:
            if let pr = h.P, IsDouble(pr.Key), recipe[pr.Key] != h.Zone { let k = pr.Key, d = h.Zone; Step("zero") { recipe[k] = d } }
        case .Curve where recipe.IsFree(Mode):
            let md = Mode; var pts = recipe.FreePoints(md)
            if freeIdx >= 0 {
                // double-click on a point: it goes (not the two ends)
                if IsDouble("free\(freeIdx)") && freeIdx > 0 && freeIdx < pts.count - 1 {
                    pts.remove(at: freeIdx); freeSel = max(0, freeIdx - 1)
                    Step("zero") { recipe.SetFree(md, pts) }
                }
            } else if pts.count < 16 {
                // a click on the graph: a new point on the line, right there
                let u = min(max(free0.x, 0.01), 0.99), y = CGFloat(Core.CurveFree(recipe.FreeInput(md), Float(u)))
                pts.append(CGPoint(x: u, y: y)); pts.sort { $0.x < $1.x }
                freeSel = pts.firstIndex { $0.x == u } ?? 0
                Step("point\(max(0, freeSel) % 5)") { recipe.SetFree(md, pts) }
            }
        case .Curve:
            let k = "\(Mode)C\(Engine.Points[point])"
            if IsDouble(k) && recipe[k] != 0 { Step("zero") { recipe[k] = 0 } }
        case .Wheel:
            if IsDouble("w\(h.Zone)") { let z = h.Zone; Step("zero") { recipe["\(z)GS"] = 0; recipe["\(z)GH"] = 0 } }
        default: break
        }
    }

    func IsDouble(_ k: String) -> Bool {
        let d = k == tapKey && Date().timeIntervalSince(tapAt) < 0.4
        tapKey = d ? "" : k; tapAt = Date()
        return d
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with e: NSEvent) {
        let old = hover; hover = loc(e)
        if old.y < TitleH || hover.y < TitleH { Dirty(.Title) }
        if screen == "library" { let over = LibAt(hover); if over != libHover { libHover = over; Dirty(.Screen) } }
        if Masking && Cur?.`Type` == 3 { Dirty(.Photo) }
        if down == nil { (Masking && maskArm >= 0 && photoRect.contains(hover) ? NSCursor.crosshair : NSCursor.arrow).set() }
    }
    override func mouseExited(with e: NSEvent) { hover = CGPoint(x: -1, y: -1); Dirty(.Title) }

    /// Zoom so the point under `at` stays under it (both halves together when BEFORE | AFTER).
    func ZoomAt(_ at: CGPoint, _ nz0: CGFloat) {
        var nz = min(max(nz0, 1), 8)
        if nz < 1.03 { nz = 1 }
        let k = nz / zoom
        var box = photoRect, pic = imgRect
        if split, !halves.isEmpty { let hv = halves.first { $0.box.contains(at) } ?? halves[0]; box = hv.box; pic = hv.img }
        let ncx = at.x + (pic.midX - at.x) * k, ncy = at.y + (pic.midY - at.y) * k
        zoom = nz
        pan = nz == 1 ? .zero : CGPoint(ncx - box.midX, ncy - box.midY)
        imgRect = CGRect(ncx - pic.width * k / 2, ncy - pic.height * k / 2, pic.width * k, pic.height * k)
        Dirty(.Photo)
    }

    var OnPhoto: Bool { screen == "edit" && !Cropping && (split ? halves.count == 2 : imgRect.width > 0) }

    override func scrollWheel(with e: NSEvent) {
        let p = loc(e), h = At(p)
        // a trackpad gives fine steps (in points); a mouse wheel gives lines
        let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 40
        let dx = e.hasPreciseScrollingDeltas ? e.scrollingDeltaX : e.scrollingDeltaX * 40
        if folderMenu { menuScroll = max(0, menuScroll - dy); menuL.Dirty = true; needsDisplay = true; return }
        if screen == "library" && screenRect.contains(p) { libTarget -= dy * (e.hasPreciseScrollingDeltas ? 1 : 1.2); if e.hasPreciseScrollingDeltas { libScroll = libTarget }; Dirty(.Screen); return }
        if h?.Kind == .Photo && OnPhoto {
            // trackpad: two fingers move the zoomed photo, ⌘ zooms · mouse wheel: zoom where the pointer is
            if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) {
                if zoom > 1.01 { pan = CGPoint(pan.x + dx, pan.y + dy); Dirty(.Photo); WantHi() }
                return
            }
            ZoomAt(p, zoom * (e.hasPreciseScrollingDeltas ? exp(dy / 200) : (dy > 0 ? 1.2 : 1 / 1.2)))
            WantHi()
            return
        }
        if h?.Key == "lut" { lutScroll = min(max(lutScroll - dy, 0), lutMax); Dirty(.Panel); return }
        if h?.Kind == .Knob, let pr = h?.P { KnobWheel(pr, abs(dx) > abs(dy) ? -dx : dy, e.hasPreciseScrollingDeltas); return }
        if h?.Key == "hlut" { lutScroll = min(max(lutScroll - (abs(dx) > abs(dy) ? dx : dy), 0), lutMax); Dirty(.Strip); return }
        if oscillo && h?.Key == "hstrip" { stripTarget -= abs(dx) > abs(dy) ? dx : dy; if e.hasPreciseScrollingDeltas { stripScroll = stripTarget }; Dirty(.Strip); return }
        if !oscillo && (h?.Key == "strip" || stripRect.contains(p)) { stripTarget -= dy; if e.hasPreciseScrollingDeltas { stripScroll = stripTarget }; Dirty(.Strip); return }
        if !e.hasPreciseScrollingDeltas, h?.Kind == .Slider, let pr = h?.P, pb == nil || CGFloat(pb!.Y) * Q <= panelRect.height - CGFloat(HeadRows) * Q {
            let step = max(1, (pr.Hi - pr.Lo) / 100), n = min(max(recipe[pr.Key] + (dy > 0 ? step : -step), pr.Lo), pr.Hi)
            if n != recipe[pr.Key] { Step(nil) { recipe[pr.Key] = n }; Sound.Step(Double(n - pr.Lo) / Double(pr.Hi - pr.Lo)) }
            return
        }
        if panelRect.contains(p) { panelTarget -= dy; if e.hasPreciseScrollingDeltas { panelScroll = panelTarget }; Dirty(.Panel) }
    }

    /// Pinch on the trackpad: zoom where the fingers are.
    override func magnify(with e: NSEvent) {
        let p = loc(e)
        guard OnPhoto, photoRect.contains(p) || e.phase != .began else { return }
        if e.phase == .began { gesturing = true; hiTimer?.invalidate(); hiTimer = nil }
        ZoomAt(p, zoom * (1 + e.magnification))
        if e.phase == .ended || e.phase == .cancelled { gesturing = false; if zoom < 1.03 { zoom = 1; pan = .zero }; Dirty(.Photo); WantHi() }
    }

    override func smartMagnify(with e: NSEvent) {
        let p = loc(e)
        guard OnPhoto, photoRect.contains(p) else { return }
        if zoom > 1.01 { zoom = 1; pan = .zero; Sound.Play("zoom0"); Dirty(.Photo) } else { ZoomAt(p, 2.5); WantHi() }
    }

    override func keyDown(with e: NSEvent) {
        if introAt != nil { EndIntro(); return }
        let cmd = e.modifierFlags.contains(.command), shift = e.modifierFlags.contains(.shift)
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch e.keyCode {
        case 124, 125: Open(min(files.count - 1, sel + 1)); return            // → ↓
        case 123, 126: Open(max(0, sel - 1)); return                          // ← ↑
        case 49: if !comparing && original != nil && !e.isARepeat { comparing = true; Sound.Play("before"); Dirty(.Photo, .Screen) }; return
        case 53:                                                              // esc
            let wasCrop = Cropping
            if pairAnswer != nil { Answer(false); return }
            if ipAsk || qrShow { ipAsk = false; qrShow = false; Sound.Play("fold"); Invalidate(); return }
            if lassoOpen { CloseLasso(); return }
            if folderMenu { folderMenu = false } else if page != "tools" { page = "tools" } else if !oscillo { panelHidden = true }
            if wasCrop != Cropping { zoom = 1; pan = .zero; Render() }
            Invalidate(); return
        case 48:                                                              // tab
            let i = ((Engine.Groups.firstIndex(of: group) ?? 0) + (shift ? Engine.Groups.count - 1 : 1)) % Engine.Groups.count
            OpenGroup(Engine.Groups[i]); return
        default: break
        }
        if cmd && ch == "z" { if shift { Redo() } else { Undo() }; return }
        if cmd && ch == "y" { Redo(); return }
        if cmd && ch == "s" { if shift { ExportTo() } else { Export(EditsDir, "SAVED IN EDITS") }; return }
        if cmd && ch == "o" { PickFiles(); return }
        if !cmd && ch == "g" { if oscillo { folderMenu = false; ShowScreen("library") } else { NextGallery() }; return }
        super.keyDown(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 && comparing { comparing = false; Sound.Play("after"); Dirty(.Photo, .Screen) }
    }

    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); Invalidate() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); Invalidate() }
}
