import SwiftUI
import Foundation
import UniformTypeIdentifiers

/// 3×5 mini font for the PHONE info header.
enum Font3 {
    static let raw: [Character: String] = [
        "0": "111101101101111", "1": "010110010010111", "2": "111001111100111", "3": "111001111001111", "4": "101101111001001",
        "5": "111100111001111", "6": "111100111101111", "7": "111001010010010", "8": "111101111101111", "9": "111101111001111",
        "A": "010101111101101", "B": "110101110101110", "C": "011100100100011", "E": "111100110100111", "F": "111100110100100",
        "I": "111010010010111", "K": "101101110101101", "L": "100100100100111", "M": "101111111101101", "N": "101111111111101", "O": "010101101101010", "P": "110101110100100",
        "R": "110101110101101", "S": "011100010001110", "T": "111010010010010", "V": "101101101101010", "/": "001001010100100", "X": "101101010101101", "Z": "111001010100111",
        ".": "000000000000010", "•": "000000010000000", "-": "000000111000000", " ": "000000000000000"]
    static func w(_ s: String) -> Int { max(0, s.count * 4 - 1) }
}

extension DotPix {
    mutating func text3b(_ s: String, _ x: Int, _ y: Int, _ c: Color) {
        var cx = x
        for ch in s {
            if let g = Font3.raw[ch] { for (k, b) in g.enumerated() where b == "1" { set(cx + k % 3, y + k / 3, c) } }
            cx += 4
        }
    }
}

/// PHONE mode: the same dot-matrix camera, laid out for one hand without the grip. Portrait or landscape.
struct PhoneScreen: View {
    @ObservedObject var cam: CameraModel
    /// TEMPORARY: red dot where the finger lands + red boxes round the landscape keys (to find the SETTING press offset).
    static let touchDebug = false
    @State private var touch: CGPoint?

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            ZStack {
                BodyBackground()
                if H > W { portrait(W, H) } else { landscape(W, H) }
                // bay round the Dynamic Island: REST and the live histogram
                IslandBay(cam: cam, edge: H > W ? .top : .left, size: CGSize(width: W, height: H),
                          depth: 50, first: H > W ? .rest : .hist, second: H > W ? .hist : .rest)
                if Self.touchDebug, let t = touch {
                    ZStack {
                        Circle().fill(Color.red.opacity(0.85)).frame(width: 20, height: 20)
                        Text("\(Int(t.x)),\(Int(t.y))").font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.red).offset(y: -20)
                    }
                    .position(t)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: W, height: H)
            .coordinateSpace(name: "phone")
            .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("phone"))
                .onChanged { v in if Self.touchDebug { touch = v.location } })
            .onAppear { cam.phonePortrait = H > W }
            .onChange(of: H > W) { _, v in cam.phonePortrait = v }
        }
        .ignoresSafeArea()
        .alert(cam.promptKind == "NAME" ? "LED NAME" : "— KEY TEXT", isPresented: Binding(
            get: { cam.promptKind != nil }, set: { if !$0 { cam.promptKind = nil } })) {
            TextField("", text: $cam.promptText).textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("OK") { cam.commitPrompt() }
            Button("CANCEL", role: .cancel) { cam.promptKind = nil }
        } message: { Text("A–Z  0–9  - . : / + #  ·  katakana") }
        .fileImporter(isPresented: $cam.importerOpen, allowedContentTypes: [.data], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { cam.importLUTs(urls) }
        }
    }

    private func portrait(_ W: CGFloat, _ H: CGFloat) -> some View {
        let pad = W * 0.05, w = W - pad * 2
        let gap = H * 0.013
        let led = H * 0.042, info = H * 0.088, keys = H * 0.078, zoom = H * 0.068
        let top = max(H * 0.065, 68), bottom = H * 0.035       // clear of the island bay
        let vf = H - top - bottom - led - info - keys - zoom - gap * 5 - 5
        let room = max(0, 30 - gap * 2)             // wider gap under the strip: iOS's label (1/200, SPEED) lands there
        let cc = max(0, 36 - pad)                    // room left for the side button's bar
        return ZStack(alignment: .topLeading) {
        VStack(spacing: gap) {
            // these three sit beside the side button: they stop short so iOS's bar (up to ~29 pt deep) never covers them
            Viewfinder(cam: cam).frame(width: w - cc, height: vf)
                .overlay { if cam.lensCaseOpen { LensCaseView(cam: cam) } }
                .frame(width: w, alignment: .leading)
            BottomStrip(cam: cam, hist: false).frame(width: w - cc, height: led).frame(width: w, alignment: .leading)
            Color.clear.frame(height: room)
            PhoneInfo(cam: cam).frame(width: w - cc, height: info).frame(width: w, alignment: .leading)
            keyRow(width: w, height: keys)
            PhoneZoom(cam: cam).frame(width: w, height: zoom)
        }
        .padding(.top, top)
        .frame(width: W, height: H, alignment: .top)
        CCNotch(cam: cam, edge: .right, size: CGSize(width: W, height: H), tab: false)
        }
    }

    /// Landscape: viewfinder full height on the left. Right column, top → bottom:
    /// exposure pill · LENS | ZOOM screens · GALLERY · SHOOTING · SETTING · long name / clock / histogram strip.
    private func landscape(_ W: CGFloat, _ H: CGFloat) -> some View {
        let padV = H * 0.047, leftPad = max(W * 0.07, 68), gapH = W * 0.023     // leftPad: clear of the island bay
        let ph = H - padV * 2
        let rw = W * 0.326
        let vfW = W - leftPad - rw - gapH - W * 0.022
        let gap = ph * 0.028
        let drop: CGFloat = 34                      // iOS's menu title (ISO, SPEED…) lands here, under the bay
        let cph = ph - drop
        let infoH = min(cph * 0.2, rw / 3.9), scrH = cph * 0.22, keysH = cph * 0.18, barH = cph * 0.11
        return HStack(alignment: .top, spacing: gapH) {
            Viewfinder(cam: cam).frame(width: vfW, height: ph - 12)
                .overlay { if cam.lensCaseOpen { LensCaseView(cam: cam) } }
                .padding(.top, 12)                                // clear of iOS's bar even when its menu is open
            VStack(spacing: gap) {
                Color.clear.frame(height: drop - gap)          // room for the side button's notch + little screen
                PhoneInfo(cam: cam).frame(width: rw, height: infoH)
                HStack(spacing: rw * 0.035) {
                    PhoneLensScreen(cam: cam).clipped()
                    PhoneZoomScreen(cam: cam).clipped()
                }
                .frame(width: rw, height: scrH)
                keyCluster(width: rw, height: keysH * 1.9).zIndex(2)
                Spacer(minLength: 0)
                BottomStrip(cam: cam, short: true, hist: false).frame(width: rw, height: barH)
                    .allowsHitTesting(cam.galleryFull)
            }
            .frame(width: rw, height: ph)
        }
        .padding(.leading, leftPad).padding(.top, padV)
        .frame(width: W, height: H, alignment: .topLeading)
        .overlay(alignment: .topLeading) { CCNotch(cam: cam, edge: .top, size: CGSize(width: W, height: H)) }
    }

    // MARK: keys — GALLERY · SHOOTING (+ focus) · SETTING
    private func keyRow(width w: CGFloat, height h: CGFloat) -> some View {
        let k = h
        let af = k * 0.46
        let shootW = max(k * 1.6, min(w * 0.48, w - k * 2 - af - w * 0.08))
        return HStack(alignment: .center, spacing: 0) {
            galleryKey.frame(width: k, height: k)
            Spacer(minLength: 0)
            shootKey.frame(width: shootW, height: k * 0.8)
            VStack { focusKey.frame(width: af, height: af); Spacer(minLength: 0); SunKey(cam: cam).frame(width: af, height: af) }
                .frame(width: af, height: k)
                .padding(.leading, k * 0.04)
            Spacer(minLength: 0)
            settingKey
            .frame(width: k, height: k)
            .contentShape(Rectangle())
        }
        .frame(width: w, height: h)
    }

    /// Landscape (the user's layout): big SHOOTING on the left with the focus key on its right,
    /// GALLERY and SETTING underneath in the free space. Every key placed by position.
    private func keyCluster(width w: CGFloat, height H: CGFloat) -> some View {
        let shootH = min(H * 0.44, w * 0.72 / 3.2), shootW = shootH * 3.2
        let af = shootH * 0.82
        let k = min(H * 0.42, w * 0.19)
        let row1 = shootH / 2, row2 = H - k / 2
        let afX = shootW + (w - shootW) / 2
        let dbg = Self.touchDebug ? Color.red : Color.clear
        return ZStack(alignment: .topLeading) {
            shootKey(aspect: 3.2).frame(width: shootW, height: shootH).contentShape(Rectangle())
                .overlay(Rectangle().stroke(dbg, lineWidth: 1).allowsHitTesting(false)).position(x: shootW / 2, y: row1)
            focusKey.frame(width: af, height: af).contentShape(Rectangle())
                .overlay(Rectangle().stroke(dbg, lineWidth: 1).allowsHitTesting(false)).position(x: afX, y: row1)
            galleryKey.frame(width: k, height: k).contentShape(Rectangle())
                .overlay(Rectangle().stroke(dbg, lineWidth: 1).allowsHitTesting(false)).position(x: shootW * 0.27, y: row2)
            settingKey.frame(width: k, height: k).contentShape(Rectangle())
                .overlay(Rectangle().stroke(dbg, lineWidth: 1).allowsHitTesting(false)).position(x: shootW * 0.73, y: row2)
            SunKey(cam: cam).frame(width: min(af, k), height: min(af, k)).contentShape(Rectangle())
                .position(x: afX, y: row2)
        }
        .frame(width: w, height: H)
        .overlay(Rectangle().stroke(dbg.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).allowsHitTesting(false))
    }

    private var settingKey: some View {
        ScreenKey(cols: 19, rows: 19, live: cam.quickAnimAt != nil, fps: 60,
                  onSwipe: { cam.quickSwipe() }, action: { cam.menuUp() }) { px, d in
            if let a = cam.quickAnimAt { KeyGlitch.icon(PhoneIcons.gear, 5, 5, d.timeIntervalSince(a), d, &px); return }
            px.bitmap(PhoneIcons.gear, 5, 5, cam.settingsOpen || cam.menuOpen ? Theme.accent : Theme.lit)
        }
    }

    private var galleryKey: some View {
        ScreenKey(cols: 19, rows: 19, live: cam.countdownEnd != nil, fps: 60,
                  action: { if cam.countdownEnd == nil { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } } }) { px, d in
            if let end = cam.countdownEnd, end > d {
                let left = end.timeIntervalSince(d)
                px.center7(String(Int(left.rounded(.up))), 6, Theme.lit)
                let frac = left - floor(left), n = Int(48 * frac)
                for i in 0..<n {
                    let a = -Double.pi / 2 + Double(i) / 48 * 2 * .pi
                    px.set(Int((9 + cos(a) * 8.6).rounded()), Int((9 + sin(a) * 8.6).rounded()), Theme.litMid)
                }
            } else {
                px.bitmap(PhoneIcons.gallery, 5, 5, cam.galleryOpen ? Theme.accent : Theme.lit)
            }
        }
    }

    private var focusKey: some View {
        ScreenKey(cols: 13, rows: 13, action: { cam.toggleAFLock() }) { px, _ in
            px.bitmap(PhoneIcons.af, 3, 3, cam.afLocked ? Theme.accent : Theme.lit)
        }
    }

    private var shootKey: some View { shootKey(aspect: 4.2) }

    private func shootKey(aspect: CGFloat) -> some View {
        // fewer columns on a taller key → bigger letters
        let C = aspect < 3.6 ? 52 : 60, R = aspect < 3.6 ? 14 : 11
        return ScreenKey(wide: true, aspect: aspect, shape: .capsule, cols: C, rows: R, live: true, fps: 120,
                  action: { cam.phoneShoot() }) { px, d in
            let y = (R - 7) / 2
            if cam.countdownEnd != nil {
                px.center7("TIMER", y, Int(d.timeIntervalSinceReferenceDate * 4) % 2 == 0 ? Theme.accent : Theme.lit)
                return
            }
            if cam.isRecording {
                px.center7("• REC", y, Int(d.timeIntervalSinceReferenceDate * 3) % 2 == 0 ? Theme.red : Theme.lit)
                return
            }
            let txt = cam.trioMode ? "TRIO" : cam.videoMode ? "RECORD" : (cam.stereoMode ? (cam.stereoCam ? "3DCAM" : "3D SHOOT") : "SHOOTING")
            let w = DotPix.w7(txt), cx = (C - w) / 2
            let e = d.timeIntervalSince(cam.shotAt)
            if cam.shutFx == 1 && e < 1.0 {
                let tick = Int(d.timeIntervalSinceReferenceDate * 1000 / 40)
                let pool = Glitch.pool
                if e < 0.13 {                                    // flash: whole key lit
                    for yy in 0..<R { for xx in 0..<C { px.set(xx, yy, Theme.lit) } }
                } else if e < 0.62 {                             // katakana + letters jitter
                    var s = ""
                    for i in 0..<9 { s.append(pool[abs(tick &* 11 &+ i &* 17 &+ i * i * 7) % pool.count]) }
                    px.text7(s, (C - DotPix.w7(s)) / 2 + (tick % 3) - 1, y, Theme.lit)
                } else {                                         // lock back in, left → right
                    let k = Int((e - 0.62) * 1000 / 45)
                    var s = ""
                    for (i, ch) in txt.enumerated() { s.append(i < k ? ch : pool[abs(tick &* 5 &+ i &* 13) % pool.count]) }
                    px.text7(s, cx, y, Theme.lit)
                }
                return
            }
            let c = (cam.shutFx == 0 && e < 0.3) ? Theme.accent : Theme.lit
            let m = d.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5)
            if m < 1.1 { px.text7(txt, Int(-Double(w) + Double(C + w) * m / 1.1), y, c) }   // runs left → right every 5 s
            else { px.text7(txt, cx, y, c) }
        }
    }
}

enum PhoneIcons {
    static let gallery = ["XXXXXXXXX", "X.......X", "X..X....X", "X.XXX...X", "XXXXXX..X", "X.XXXXX.X", "X.......X", "XXXXXXXXX"]
    static let gear = ["...XXX...", ".X.X.X.X.", "..XXXXX..", "XXX...XXX", "X.X...X.X", "XXX...XXX", "..XXXXX..", ".X.X.X.X.", "...XXX..."]
    static let af = ["XX...XX", "X.....X", "...X...", "..XXX..", "...X...", "X.....X", "XX...XX"]
}

// MARK: - top pill: header / SPEED · ISO · WB · LUT / values / value ruler

struct PhoneInfo: View {
    @ObservedObject var cam: CameraModel
    @State private var dragX: CGFloat?
    private let rows = 40
    private static let modes = ["SHUTTER", "ISO", "WB", "LOOK"]
    private static let names = ["SPEED", "ISO", "WB", "COLOR"]

    var body: some View {
        GeometryReader { g in
            let p = min(g.size.height * 0.9 / CGFloat(rows), g.size.width / 128)
            let ch = p * CGFloat(rows)
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .frame(height: ch)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let cols = Int(g.size.width / p)
                    let ox = (g.size.width - CGFloat(cols) * p) / 2
                    let dx = (v.location.x - ox) / p, dy = (v.location.y - (g.size.height - ch) / 2) / p
                    if dragX == nil {
                        if dy >= 9 && dy < 28 {
                            var best = 0, bd = CGFloat.infinity
                            for i in 0..<4 {
                                let w = DotPix.w7(Self.names[i])
                                let c = CGFloat(tabX(i, w, cols)) + CGFloat(w) / 2
                                if abs(dx - c) < bd { bd = abs(dx - c); best = i }
                            }
                            if best != cam.phoneTab { cam.phoneTab = best; Haptics.tick() }
                        }
                        dragX = dx
                        return
                    }
                    var d = dx - (dragX ?? dx)
                    let m = Self.modes[cam.phoneTab]
                    while d <= -6 { cam.stepMode(m, 1); dragX = (dragX ?? 0) - 6; d += 6; Haptics.tick(); cam.save() }   // drag left = next
                    while d >= 6 { cam.stepMode(m, -1); dragX = (dragX ?? 0) + 6; d -= 6; Haptics.tick(); cam.save() }
                }
                .onEnded { _ in dragX = nil })
        }
    }

    private func pad(_ cols: Int) -> Int { Int(Double(rows) * 0.26) }
    /// Four equal cells, text centred in each → SPEED and ISO never collide.
    private func tabX(_ i: Int, _ w: Int, _ cols: Int) -> Int {
        let p = pad(cols), cell = Double(cols - p * 2) / 4
        return p + Int(cell * (Double(i) + 0.5)) - w / 2
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        let p = size.height / CGFloat(rows)
        guard p > 0.4 else { return }
        let cols = Int(size.width / p)
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent
        let pd = pad(cols)
        // header (3×5): B•CAM ……… focal + MP ……… count
        px.text3b("OSMK", pd + 2, 3, W)
        px.set(pd, 5, RED)
        let head = cam.lensHeader
        let hz = Glitch.shared.render("ph.head", head, now)
        px.text3x(hz, (cols - Font3.w(hz)) / 2, 3, !cam.isFrontLens && cam.mpNow < 8 ? LensInk.orange : MID)
        let cnt = String(format: "%05d", cam.shots)
        px.text3b(cnt, cols - pd - Font3.w(cnt), 3, MID)
        // tabs + values
        var iso = cam.isoDisplay
        if iso.hasPrefix("ISO") { iso = String(iso.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
        var wb = cam.label("WB")
        if wb.hasPrefix("WB ") { wb = String(wb.dropFirst(3)) }
        let vals = [cam.shutterDisplay, iso, wb, String(cam.label("LOOK").uppercased().prefix(6))]
        let manual = [cam.shIdx > 0, cam.isoIdx > 0, cam.wbIdx > 0, true]
        for i in 0..<4 {
            let sel = cam.phoneTab == i
            let n = Self.names[i]
            px.text7(n, tabX(i, DotPix.w7(n), cols), 11, sel ? RED : MID)
            let v = manual[i] ? Glitch.shared.render("ph.v\(i)", vals[i], now) : vals[i]
            px.text7(v, tabX(i, DotPix.w7(v), cols), 20, sel ? W : MID)
        }
        // ruler: one tick per value of the selected setting, current one under the red marker
        let m = Self.modes[cam.phoneTab]
        let n = cam.optionList(m).count, cur = cam.currentOption(m)
        let yR = rows - 5, mc = cols / 2
        for j in 0..<max(0, n) {
            let x = mc + (j - cur) * 6
            guard x >= pd && x <= cols - pd else { continue }
            let major = j == 0 || j % 3 == 0
            for y in 0..<(major ? 3 : 2) { px.set(x, yR - y, j == cur ? W : (major ? MID : Color(white: 0.3))) }
        }
        for x in stride(from: pd, to: cols - pd, by: 2) { px.set(x, yR + 1, Color(white: 0.17)) }
        for y in (yR - 4)...(yR + 1) { px.set(mc, y, RED) }
        px.draw(ctx, size, shape: .capsule, pad: 0)
    }
}

// MARK: - bottom pill (portrait): zoom ruler held to the mounted lens · tap LENS = lens page (swipe ★) · long-press = case

struct PhoneZoom: View {
    @ObservedObject var cam: CameraModel
    @State private var startX: CGFloat?
    @State private var startZoom: CGFloat = 1
    @State private var moved = false
    @State private var onPage = false
    @GestureState private var touching = false
    @State private var car = LensCarousel()
    @State private var ease = Ease(rate: 20)
    private let rows = 30
    private let span = 1.2   // stops visible to each side
    private let tagW = 26

    var body: some View {
        GeometryReader { g in
            let p = g.size.height * 0.88 / CGFloat(rows)
            let cols = Int(g.size.width / p)
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in draw(ctx, size, tl.date) }
                }
                .padding(.vertical, g.size.height * 0.06)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touching) { _, s, _ in s = true }
                .onChanged { v in
                    guard !cam.isFrontLens else { return }
                    let x = v.location.x / p
                    if startX == nil {
                        startX = x; startZoom = cam.zoom; moved = false
                        onPage = Date() < car.until
                        if onPage { car.dragging = true; car.until = .distantFuture }
                        return
                    }
                    let dx = x - (startX ?? x)
                    if abs(dx) > 1.5 { moved = true }
                    guard moved else { return }
                    if onPage { car.drag = Double(dx); return }
                    if let L = cam.mountedLens, L.prime {
                        if abs(dx) > 14 { cam.swapPrime(dx < 0 ? 1 : -1); startX = x }
                        return
                    }
                    let old = cam.focalNow
                    cam.slideZoom(startZoom * pow(2, -dx / (CGFloat(cols) / 2) * span))
                    for f in CameraModel.focalStops where (old - f) * (cam.focalNow - f) < 0 { Haptics.tick() }
                }
                .onEnded { v in
                    defer { startX = nil }
                    guard !cam.isFrontLens, !cam.lensCaseOpen else { car.cancel(); return }
                    let x = v.location.x / p
                    let tagEnd = CGFloat(rows / 2 + 1 + tagW)
                    if onPage {
                        if moved, case .some(let n) = car.release(cam.lensItems, mounted: cam.lensName, width: cols) { cam.mountLens(n) }
                        car.dragging = false; car.drag = 0
                        if !moved { car.until = .distantPast; cam.lensCaseOpen = true; Haptics.tap(); return }   // tap the lens = all lenses
                        car.until = Date().addingTimeInterval(1.5)                                              // flips back 1.5 s after letting go
                        return
                    }
                    guard !moved else { return }
                    if x < tagEnd { car.until = Date().addingTimeInterval(2.6); car.pos = Double(cam.lensItems.firstIndex(where: { $0 == cam.lensName }) ?? 0); Haptics.tap(); return }
                    if cam.mountedLens?.prime == true { return }
                    var best: CGFloat?, bd: CGFloat = 7
                    for f in stops() {
                        let d = abs(fx(f, cols) - x)
                        if d < bd { bd = d; best = f }
                    }
                    if let f = best { cam.setFocal(f); Haptics.tap() }
                })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.55).onEnded { _ in
                guard !cam.isFrontLens else { return }
                car.cancel(); cam.lensCaseOpen = true; Haptics.tap()
            })
            .onChange(of: touching) { _, on in if !on { DispatchQueue.main.async { cancelDrag() } } }
        }
    }

    /// The system took the touch away (long-press, notification…): never leave a half-swiped card behind.
    private func cancelDrag() {
        guard startX != nil else { return }
        startX = nil; moved = false
        if onPage { car.cancel() }
    }

    private func stops() -> [CGFloat] {
        guard let L = cam.mountedLens else { return CameraModel.focalStops }
        if L.prime { return LensProfile.all.filter { $0.prime && cam.favLenses.contains($0.name) }.map { $0.a } }
        return [L.a] + CameraModel.focalStops.filter { $0 > L.a && $0 < L.b } + [L.b]
    }

    private func fx(_ f: CGFloat, _ cols: Int) -> CGFloat {
        let shown = CGFloat(ease.last ?? Double(cam.focalNow))
        let d: Double = (Foundation.log2(Double(f)) - Foundation.log2(Double(max(1, shown)))) / Double(span)
        return CGFloat(cols) / 2 + CGFloat(d) * CGFloat(cols) / 2
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        let p = size.height / CGFloat(rows)
        guard p > 0.4 else { return }
        let cols = Int(size.width / p)
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent
        let base = rows - 5, mc = cols / 2, tagX = rows / 2 + 1, tagEnd = tagX + tagW
        if cam.isFrontLens {
            px.center7("FRONT", (rows - 7) / 2, W)
            px.draw(ctx, size, shape: .capsule, pad: 0); return
        }
        if now < car.until {                                       // lens page
            let items = cam.lensItems
            car.step(items, mounted: cam.lensName, width: cols)
            for (k, n) in items.enumerated() {
                let off = car.off(k, cols)
                guard abs(off) < cols else { continue }
                px.lensCardWide(n, mounted: n == cam.lensName, fav: n.map { cam.favLenses.contains($0) } ?? false, off: off, big: rows >= 28)
            }
            let cur = items.firstIndex(where: { $0 == cam.lensName }) ?? 0
            let pg = "\(cur + 1)/\(items.count)"; px.text3x(pg, cols - tagX - 4 - Font3.w(pg), rows - 6, Color(white: 0.4))
            px.draw(ctx, size, shape: .capsule, pad: 0); return
        }
        let L = cam.mountedLens, prime = L?.prime ?? false
        let shownF = CGFloat(ease.value(Double(cam.focalNow)))     // the ruler glides to the new focal, one dot at a time
        let lo = L?.a ?? 13, hi = L?.b ?? 200
        // ticks every 1/8 stop; bright only inside the mounted lens
        var k = 0
        while true {
            let f = 12 * pow(2, CGFloat(k) / 8)
            if f > 230 { break }
            let x = Int(fx(f, cols).rounded())
            if x > tagEnd + 2 && x < cols - tagX {
                let inR = !prime && f >= lo * 0.98 && f <= hi * 1.02, major = k % 8 == 0
                for y in 0..<(major ? 4 : 2) { px.set(x, base - y, inR ? (major ? MID : Color(white: 0.3)) : Color(white: 0.15)) }
            }
            k += 1
        }
        if let L, !prime { for f in [L.a, L.b] { let x = Int(fx(f, cols).rounded()); if x > tagEnd + 2 && x < cols - tagX { for y in 0..<6 { px.set(x, base - y, W) } } } }
        // numbers (2× on the tall pill), skipping any that would touch a neighbour
        let sc = rows >= 28 ? 2 : 1, yl = base - 6 - sc * 7
        var lastR = Int.min / 2
        for f in stops().sorted() {
            let s = String(Int(f)), w = DotPix.w7(s) * sc, x0 = Int(fx(f, cols).rounded()) - w / 2
            guard x0 > tagEnd + 3, x0 + w < cols - tagX else { continue }
            let act = abs(log(shownF / f)) < 0.02
            if x0 < lastR + 8 && !act { continue }
            lastR = x0 + w
            if sc == 2 { px.text7x2(s, x0, yl, act ? RED : (prime ? Color(white: 0.4) : W)) } else { px.text7(s, x0, yl, act ? RED : (prime ? Color(white: 0.4) : W)) }
        }
        let ty = yl + sc * 7 / 2 - 6
        px.text3x("LENS", tagX, ty, RED)
        px.text3x(L?.name ?? "FREE", tagX, ty + 6, L == nil ? MID : W)
        for y in (ty - 1)..<(ty + 12) { px.set(tagEnd, y, Color(white: 0.2)) }
        for y in (base - 4)...(base + 1) { px.set(mc, y, RED) }
        px.set(mc - 1, base + 1, RED); px.set(mc + 1, base + 1, RED)
        px.draw(ctx, size, shape: .capsule, pad: 0)
    }
}
