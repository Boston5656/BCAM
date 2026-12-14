import SwiftUI
import UniformTypeIdentifiers

/// 3×5 mini font for the PHONE info header.
enum Font3 {
    static let raw: [Character: String] = [
        "0": "111101101101111", "1": "010110010010111", "2": "111001111100111", "3": "111001111001111", "4": "101101111001001",
        "5": "111100111001111", "6": "111100111101111", "7": "111001010010010", "8": "111101111101111", "9": "111101111001111",
        "A": "010101111101101", "B": "110101110101110", "C": "011100100100011", "E": "111100110100111", "F": "111100110100100",
        "L": "100100100100111", "M": "101111111101101", "N": "101111111111101", "O": "010101101101010", "P": "110101110100100",
        "R": "110101110101101", "S": "011100010001110", "T": "111010010010010", "X": "101101010101101", "Z": "111001010100111",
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

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            ZStack {
                BodyBackground()
                if H > W { portrait(W, H) } else { landscape(W, H) }
            }
            .frame(width: W, height: H)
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
        let led = H * 0.042, info = H * 0.088, keys = H * 0.078, zoom = H * 0.062
        let top = H * 0.065, bottom = H * 0.035
        let vf = H - top - bottom - led - info - keys - zoom - gap * 5
        return VStack(spacing: gap) {
            Viewfinder(cam: cam).frame(width: w, height: vf)
            LEDBar(hist: cam.hist, name: cam.ledName, info: cam.galleryInfo).frame(width: w, height: led)
            PhoneInfo(cam: cam).frame(width: w, height: info)
            keyRow(width: w, height: keys)
            PhoneZoom(cam: cam).frame(width: w, height: zoom)
        }
        .padding(.top, top)
        .frame(width: W, height: H, alignment: .top)
    }

    private func landscape(_ W: CGFloat, _ H: CGFloat) -> some View {
        let padV = H * 0.05, leftPad = W * 0.07, gapH = W * 0.025
        let barH = H * 0.095, gapV = H * 0.025
        let ph = H - padV * 2
        let rw = W * 0.33
        let vfW = W - leftPad - rw - gapH - W * 0.025
        let vfH = ph - barH - gapV
        return HStack(alignment: .top, spacing: gapH) {
            VStack(spacing: gapV) {
                Viewfinder(cam: cam).frame(width: vfW, height: vfH)
                LEDBar(hist: cam.hist, name: cam.ledName, info: cam.galleryInfo).frame(width: vfW, height: barH)
            }
            VStack(spacing: 0) {
                PhoneInfo(cam: cam).frame(width: rw, height: min(ph * 0.32, rw / 2.5))
                Spacer(minLength: 0)
                keyRow(width: rw, height: min(ph * 0.2, rw * 0.22))
                Spacer(minLength: 0)
                PhoneZoom(cam: cam).frame(width: rw, height: barH)
            }
            .frame(width: rw, height: ph)
        }
        .padding(.leading, leftPad).padding(.top, padV)
        .frame(width: W, height: H, alignment: .topLeading)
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
            VStack { focusKey.frame(width: af, height: af); Spacer(minLength: 0) }
                .frame(width: af, height: k)
                .padding(.leading, k * 0.04)
            Spacer(minLength: 0)
            ScreenKey(cols: 19, rows: 19, action: { if cam.settingsOpen { cam.settingsOpen = false } else { cam.openSettings() } }) { px, _ in
                px.bitmap(PhoneIcons.gear, 5, 5, cam.settingsOpen ? Theme.accent : Theme.lit)
            }
            .frame(width: k, height: k)
        }
        .frame(width: w, height: h)
    }

    private var galleryKey: some View {
        ScreenKey(cols: 19, rows: 19, live: cam.countdownEnd != nil, fps: 20,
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

    private var shootKey: some View {
        ScreenKey(wide: true, aspect: 4.2, shape: .capsule, cols: 60, rows: 11, live: true, fps: 30,
                  action: { cam.phoneShoot() }) { px, d in
            let y = 2
            if cam.countdownEnd != nil {
                px.center7("TIMER", y, Int(d.timeIntervalSinceReferenceDate * 4) % 2 == 0 ? Theme.accent : Theme.lit)
                return
            }
            if cam.isRecording {
                px.center7("• REC", y, Int(d.timeIntervalSinceReferenceDate * 3) % 2 == 0 ? Theme.red : Theme.lit)
                return
            }
            let txt = cam.videoMode ? "RECORD" : "SHOOTING"
            let w = DotPix.w7(txt), cx = (60 - w) / 2
            let e = d.timeIntervalSince(cam.shotAt)
            if cam.shutFx == 1 && e < 1.0 {
                let tick = Int(d.timeIntervalSinceReferenceDate * 1000 / 40)
                let pool = Glitch.pool
                if e < 0.13 {                                    // flash: whole key lit
                    for yy in 0..<11 { for xx in 0..<60 { px.set(xx, yy, Theme.lit) } }
                } else if e < 0.62 {                             // katakana + letters jitter
                    var s = ""
                    for i in 0..<9 { s.append(pool[abs(tick &* 11 &+ i &* 17 &+ i * i * 7) % pool.count]) }
                    px.text7(s, (60 - DotPix.w7(s)) / 2 + (tick % 3) - 1, y, Theme.lit)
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
            if m < 1.1 { px.text7(txt, Int(-Double(w) + Double(60 + w) * m / 1.1), y, c) }   // runs left → right every 5 s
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
    private static let names = ["SPEED", "ISO", "WB", "LUT"]

    var body: some View {
        GeometryReader { g in
            let p = min(g.size.height * 0.9 / CGFloat(rows), g.size.width / 128)
            let ch = p * CGFloat(rows)
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.periodic(from: .now, by: 1.0 / 20)) { tl in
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
    private func tabX(_ i: Int, _ w: Int, _ cols: Int) -> Int {
        let p = pad(cols), span = cols - p * 2
        if i == 0 { return p }
        if i == 3 { return cols - p - w }
        return p + span * i / 3 - w / 2
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ now: Date) {
        let p = size.height / CGFloat(rows)
        guard p > 0.4 else { return }
        let cols = Int(size.width / p)
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent
        let pd = pad(cols)
        // header (3×5): B•CAM ……… focal + MP ……… count
        px.text3b("B•CAM", pd + 2, 3, W)
        px.set(pd, 5, RED)
        let mp = cam.label("MP")
        let head = cam.isFrontLens ? "FRONT" : "\(Int(cam.focalNow.rounded()))MM \(mp)"
        let hz = Glitch.shared.render("ph.head", head, now)
        px.text3b(hz, (cols - Font3.w(hz)) / 2, 3, MID)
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

// MARK: - bottom pill: zoom ruler in focal lengths (tap a number = lens, slide = smooth zoom)

struct PhoneZoom: View {
    @ObservedObject var cam: CameraModel
    @State private var startX: CGFloat?
    @State private var startZoom: CGFloat = 1
    @State private var moved = false
    @State private var slide = false
    private let rows = 18
    private let span = 1.2   // stops visible to each side

    var body: some View {
        GeometryReader { g in
            let p = g.size.height * 0.88 / CGFloat(rows)
            let cols = Int(g.size.width / p)
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                Canvas { ctx, size in draw(ctx, size) }
                    .padding(.vertical, g.size.height * 0.06)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    guard !cam.isFrontLens else { return }
                    let x = v.location.x / p
                    if startX == nil { startX = x; startZoom = cam.zoom; moved = false; return }
                    let dx = x - (startX ?? x)
                    if abs(dx) > 1.5 { moved = true; slide = true }
                    if moved {
                        let old = cam.focalNow
                        cam.slideZoom(startZoom * pow(2, -dx / (CGFloat(cols) / 2) * span))
                        for f in CameraModel.focalStops where (old - f) * (cam.focalNow - f) < 0 { Haptics.tick() }
                    }
                }
                .onEnded { v in
                    defer { startX = nil }
                    guard !cam.isFrontLens, !moved else { return }
                    let x = v.location.x / p
                    var best: CGFloat?, bd: CGFloat = 7
                    for f in CameraModel.focalStops {
                        let d = abs(fx(f, cols) - x)
                        if d < bd { bd = d; best = f }
                    }
                    if let f = best { slide = false; cam.setFocal(f); Haptics.tap() }
                })
        }
    }

    private func fx(_ f: CGFloat, _ cols: Int) -> CGFloat {
        CGFloat(cols) / 2 + (log2(f) - log2(max(1, cam.focalNow))) / span * CGFloat(cols) / 2
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let p = size.height / CGFloat(rows)
        guard p > 0.4 else { return }
        let cols = Int(size.width / p)
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent
        let base = rows - 4, mc = cols / 2, tagX = rows / 2 + 1, tagEnd = tagX + 16
        if cam.isFrontLens {
            px.center7("FRONT", (rows - 7) / 2, W)
            px.draw(ctx, size, shape: .capsule, pad: 0); return
        }
        // ticks every 1/8 stop from 12 mm to 200 mm
        var k = 0
        while true {
            let f = 12 * pow(2, CGFloat(k) / 8)
            if f > 201 { break }
            let x = Int(fx(f, cols).rounded())
            if x > 2 && x < cols - 3 {
                let major = k % 8 == 0
                for y in 0..<(major ? 3 : 2) { px.set(x, base - y, major ? MID : Color(white: 0.3)) }
            }
            k += 1
        }
        for f in CameraModel.focalStops {
            let s = String(Int(f)), w = DotPix.w7(s), x = Int(fx(f, cols).rounded())
            guard x - w / 2 > tagEnd + 2, x + w / 2 < cols - tagX else { continue }
            let act = abs(log(cam.focalNow / f)) < 0.02
            px.text7(s, x - w / 2, base - 11, act ? RED : W)
        }
        px.text3b(slide ? "ZOOM" : "LENS", tagX, 2, slide ? RED : Color(white: 0.4))
        for y in (base - 3)...(base + 1) { px.set(mc, y, RED) }
        px.draw(ctx, size, shape: .capsule, pad: 0)
    }
}
