import Photos
import SwiftUI

// REST: the camera is off, two shells close over it and the photos taken go round as dots.

extension CameraModel {
    func startRest() {
        guard !restShown, edit == nil, export == nil, !permsOpen else { return }
        guard !isRecording else { say("STOP RECORDING FIRST"); Sounds.shared.safe("no"); return }
        countdownEnd = nil
        menuOpen = false; galleryOpen = false; settingsOpen = false; optionMode = nil; lensCaseOpen = false; gripSetupOpen = false
        restLeaving = false
        restShown = true
        restOn = true                               // the camera stops now, not when the case has closed
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Shutter, key, two swipes up: the shells part, the camera starts behind them.
    func endRest() {
        guard restShown, !restLeaving else { return }
        restLeaving = true
        restOn = false
    }

    /// RestScreen: the shells are gone.
    func restGone() {
        restShown = false; restLeaving = false; restClosed = false; restOn = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// SAFELIGHT with the photo that is showing; afterwards we are in the gallery on that photo.
    func restToEdit(_ id: String?) {
        let items = GalleryStore.shared.items
        let want = items.first { $0.id == id && canEdit($0) } ?? items.first { canEdit($0) }
        guard let r = want else { Sounds.shared.safe("no"); endRest(); return }
        galleryZoom = 1; selecting = false
        openEdit(r)
        guard edit != nil else { return }
        gallerySel = items.firstIndex(of: r) ?? 0
        galleryFull = true; galleryOpen = true
        restGone()
    }

    /// iOS says the phone is getting hot: invite to a rest (it gives levels, no degrees).
    func watchHeat() {
        func look() {
            let s = ProcessInfo.processInfo.thermalState
            let now = s == .serious || s == .critical
            if now, !hot, !restShown, edit == nil { say("PHONE IS HOT • PRESS REST", 6); Haptics.stop() }
            if hot != now { hot = now }
        }
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in look() }
        look()
    }
}

/// Small round key next to the Dynamic Island.
struct RestKey: View {
    @ObservedObject var cam: CameraModel
    let screen: CGSize
    @State private var held = false
    private static let icon = ["#########", "#.......#", "#.......#", "####....#", "...###..#", "##...####", "#.###....", "#...#####", "#########"]
    var body: some View {
        ScreenKey(cols: 17, rows: 17, live: cam.hot, fps: 12, held: held, action: {}) { px, t in
            let c = cam.hot ? (Int(t.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? Theme.red : Theme.lit) : Theme.lit
            for (j, r) in Self.icon.enumerated() { for (i, k) in r.enumerated() where k == "#" { px.set(4 + i, 4 + j, c) } }
        }
        .allowsHitTesting(false)
        .background(IslandTouch(allowed: { !cam.restShown && cam.edit == nil && cam.export == nil && !cam.permsOpen },
                                press: { d in held = d; if d { Haptics.tap(); Sounds.shared.safe("press") } },
                                action: { cam.startRest() }))
        .accessibilityLabel("Rest")
        .accessibilityAction { cam.startRest() }
        .onChange(of: screen, initial: true) { _, s in RestArt.prepare(s) }        // the case is drawn before it is needed
    }
}

/// The photos on the rest screen, each turned into dots once.
final class RestShow: ObservableObject {
    @Published private(set) var now: UIImage?
    @Published private(set) var old: UIImage?
    @Published private(set) var since = Date()
    private(set) var id: String?
    private var list: [String] = [], at = 0
    private var box = CGSize.zero, mono = false, scale: CGFloat = 3
    private var ticket = 0, running = false
    private let q = DispatchQueue(label: "bcam.rest", qos: .utility)

    func start(_ box: CGSize, mono: Bool) {
        let same = running && box == self.box && mono == self.mono
        self.box = box; self.mono = mono; scale = UIScreen.main.scale
        if same { return }
        running = true
        if list.isEmpty { list = GalleryStore.shared.items.prefix(80).map { $0.id } }
        load(0)
    }
    func stop() { running = false; ticket += 1 }
    var isEmpty: Bool { list.isEmpty }

    func move(_ d: Int) { if list.count > 1 { load(d) } }

    private func load(_ d: Int, tries: Int = 0) {
        ticket += 1
        guard running, !list.isEmpty, tries < 6 else { return }
        at = ((at + d) % list.count + list.count) % list.count
        let t = ticket, id = list[at], box = box, scale = scale, led: UIColor? = mono ? UIColor(Theme.lit) : nil
        guard let a = GalleryStore.asset(id) else { load(d == 0 ? 1 : d, tries: tries + 1); return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat; o.isNetworkAccessAllowed = true; o.resizeMode = .fast
        PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 420, height: 420), contentMode: .aspectFill, options: o) { [weak self] img, _ in
            guard let self else { return }
            self.q.async {
                // upright first: a CGImage alone forgets how the phone was held
                let up: CGImage? = img.flatMap { i in
                    let f = UIGraphicsImageRendererFormat.default(); f.scale = 1
                    return UIGraphicsImageRenderer(size: i.size, format: f).image { _ in i.draw(at: .zero) }.cgImage
                }
                let pic = up.flatMap { RestArt.dots($0, box, led: led, scale: scale) }
                DispatchQueue.main.async {
                    guard t == self.ticket, self.running else { return }
                    guard let pic else { self.load(d == 0 ? 1 : d, tries: tries + 1); return }
                    self.old = self.now; self.now = pic; self.id = id; self.since = Date()
                    guard self.list.count > 1 else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if t == self.ticket { self.load(1) } }
                }
            }
        }
    }
}

struct RestScreen: View {
    @ObservedObject var cam: CameraModel
    @StateObject private var show = RestShow()
    @State private var began = Date()
    @State private var moving = true
    @State private var leaving = false
    @State private var lit = false
    @State private var run = 0
    @State private var metal = RestMetal.now
    @State private var mono = UserDefaults.standard.bool(forKey: "bcam.rest.mono")
    @State private var down: Int?                                   // key under the finger
    @State private var held = 0
    @State private var pressed = false
    @State private var done = false
    @State private var lastUp = Date.distantPast
    @State private var dimmed = false
    @State private var dimTicket = 0
    @GestureState private var touching = false
    private let still = UIAccessibility.isReduceMotionEnabled

    init(cam: CameraModel) { self.cam = cam }

    // soft close: quick, slower just before the end, then a magnet takes the last bit (the sound is cut to `meet`)
    private static let meet = 0.46, leave = 0.52

    private func gap(_ e: Double) -> Double {
        if leaving {
            if e < 0.07 { return 0.006 * e / 0.07 }
            let k = min(1, (e - 0.07) / (Self.leave - 0.07))
            return 0.006 + 0.994 * k * k * (1.6 - 0.6 * k)
        }
        if e >= Self.meet { return 0 }
        let turn = 0.37, rest = 0.035
        if e < turn { let k = 1 - e / turn; return rest + (1 - rest) * k * k * (0.35 + 0.65 * k) }
        let k = (e - turn) / (Self.meet - turn)
        return rest * (1 - k * k)
    }

    var body: some View {
        GeometryReader { g in
            let geo = RestGeo(size: g.size)
            let art = RestArt.get(geo, metal, UIScreen.main.scale)
            ZStack(alignment: .topLeading) {
                TimelineView(.animation(paused: !moving)) { tl in shells(geo, art, moving ? gap(tl.date.timeIntervalSince(began)) : (leaving ? 1 : 0)) }
                if lit { lights(geo).transition(.opacity) }
                Color.black.opacity(dimmed ? 0.5 : 0).allowsHitTesting(false)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Rectangle())
            .gesture(touch(geo))
            .onChange(of: g.size) { if lit { show.start(geo.window.size, mono: mono) } }
            .onChange(of: cam.restLeaving) { _, v in if v { open() } }
            .onChange(of: touching) { _, t in if !t { pressed = false; done = false; down = nil; held += 1 } }
            .onAppear { close(geo) }
            .onDisappear { show.stop() }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Camera at rest")
        .accessibilityAction(named: "Camera") { cam.endRest() }
        .accessibilityAction(named: "Safelight") { cam.restToEdit(show.id) }
    }

    // MARK: moving

    private func close(_ geo: RestGeo) {
        guard !cam.restLeaving else { cam.restGone(); return }
        began = still ? Date().addingTimeInterval(-Self.meet) : Date()
        Sounds.shared.safe("rest_close", from: still ? Self.meet : 0)
        let t = still ? 0 : Self.meet
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { if !leaving { Feel.shared.cushion() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.12) {
            guard !leaving else { return }
            moving = false
            cam.restClosed = true
            withAnimation(.easeOut(duration: 0.5)) { lit = true }
            show.start(geo.window.size, mono: mono)
            letters()
            wake()
        }
        // the photos go round for a quarter of an hour, then the phone may go dark as usual
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { if cam.restOn { UIApplication.shared.isIdleTimerDisabled = false } }
    }

    private func open() {
        guard !leaving else { return }
        cam.restClosed = false                                      // the camera page comes back under the shells
        show.stop()
        withAnimation(.easeOut(duration: 0.12)) { lit = false; dimmed = false }
        dimTicket += 1
        Sounds.shared.safe("rest_open"); Haptics.middle()
        began = still ? Date().addingTimeInterval(-Self.leave) : Date()
        leaving = true; moving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0.05 : Self.leave)) { cam.restGone() }
    }

    private func letters() {
        run = EPix.runFrames
        func next() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.042) { if run > 0 { run -= 1; next() } } }
        next()
    }

    /// Bright while somebody is there, half as bright after a moment.
    private func wake() {
        if dimmed { withAnimation(.easeOut(duration: 0.2)) { dimmed = false } }
        dimTicket += 1
        let t = dimTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if t == dimTicket, !leaving { withAnimation(.easeInOut(duration: 1.5)) { dimmed = true } } }
    }

    // MARK: drawing

    private func shells(_ geo: RestGeo, _ art: RestArt, _ gap: Double) -> some View {
        let far = geo.land ? geo.size.width * 0.76 : geo.size.height * 0.65, d = CGFloat(gap) * far
        let a = geo.land ? CGSize(width: -d, height: 0) : CGSize(width: 0, height: -d), b = CGSize(width: -a.width, height: -a.height)
        return ZStack {
            Color.black.opacity(0.6 * (1 - gap))
            if gap > 0.004 {
                Image(uiImage: art.shade).resizable().offset(a)
                Image(uiImage: art.shade).resizable().offset(b)
            }
            Image(uiImage: art.first).resizable().offset(a)
            Image(uiImage: art.second).resizable().offset(b)
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .clipped()
        .allowsHitTesting(false)
    }

    private func lights(_ geo: RestGeo) -> some View {
        let w = geo.window
        return ZStack(alignment: .topLeading) {
            RestPhoto(show: show, empty: show.isEmpty)
                .frame(width: w.width, height: w.height)
                .clipShape(Path(geo.opening).offsetBy(dx: -w.minX, dy: -w.minY))
                .offset(x: w.minX, y: w.minY)
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down)), by: 1)) { tl in
                Canvas { ctx, size in line(ctx, size, [RestScreen.time.string(from: tl.date)], 2.3 * geo.k) }
            }
            .frame(width: geo.clock.width, height: geo.clock.height).offset(x: geo.clock.minX, y: geo.clock.minY)
            RestBar(cam: cam, run: run, k: geo.k)
                .frame(width: geo.bar.width, height: geo.bar.height).offset(x: geo.bar.minX, y: geo.bar.minY)
            ForEach(0..<2, id: \.self) { i in
                Canvas { ctx, s in
                    var px = EPix(9, 9, ESkin(.black))
                    px.icon(i == 0 ? Self.camera : Self.lamp, 0, 0, down == i ? EPix.hi : EPix.on)
                    let q = 2.3 * geo.k
                    if down == i { ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: s)), with: .color(.white.opacity(0.14))) }
                    px.draw(ctx, at: CGPoint(x: (s.width - 9 * q) / 2, y: (s.height - 9 * q) / 2), pitch: q)
                }
                .frame(width: geo.keyR * 2, height: geo.keyR * 2).offset(x: geo.keys[i].x - geo.keyR, y: geo.keys[i].y - geo.keyR)
            }
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func line(_ ctx: GraphicsContext, _ size: CGSize, _ s: [String], _ q: CGFloat) {
        let t = s[0]
        var px = EPix(EPix.w(t), 7, ESkin(.black))
        px.run = run
        px.text(t, 0, 0, EPix.on)
        px.draw(ctx, at: CGPoint(x: (size.width - CGFloat(px.cols) * q) / 2, y: (size.height - 7 * q) / 2), pitch: q)
    }

    private static let time: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm:ss"; return f }()
    private static let camera = ["..###....", "#########", "#.......#", "#..###..#", "#.#...#.#", "#.#...#.#", "#..###..#", "#.......#", "#########"]
    private static let lamp = ["....#....", "....#....", "..#####..", ".#######.", "#########", ".........", "..#.#.#..", ".#..#..#.", "........."]

    // MARK: finger

    private func key(_ p: CGPoint, _ geo: RestGeo) -> Int? { geo.keys.firstIndex { hypot($0.x - p.x, $0.y - p.y) < geo.keyR + 14 } }

    private func touch(_ geo: RestGeo) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { v in
                guard lit, !leaving, !done else { return }
                if !pressed {
                    pressed = true; wake()
                    down = key(v.startLocation, geo)
                    if down != nil { Haptics.tap(); Sounds.shared.safe("press") }
                    else if !geo.window.contains(v.startLocation), !geo.bar.contains(v.startLocation) {
                        held += 1                                   // holding the case = next colour
                        let h = held
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { if h == held, pressed, !leaving { done = true; nextMetal() } }
                    }
                }
                if hypot(v.translation.width, v.translation.height) > 12 { held += 1; down = nil }
            }
            .onEnded { v in
                held += 1
                let wasDone = done, k = down
                pressed = false; done = false; down = nil
                guard lit, !leaving, !wasDone else { return }
                let d = v.translation
                if d.height < -45, abs(d.height) > abs(d.width) {                    // twice quickly = camera
                    if Date().timeIntervalSince(lastUp) < 1.1 { lastUp = .distantPast; cam.endRest() } else { lastUp = Date(); Haptics.tick() }
                    return
                }
                if abs(d.width) > 40, abs(d.width) > abs(d.height), geo.window.contains(v.startLocation) {
                    show.move(d.width < 0 ? 1 : -1); Haptics.tick(); Sounds.shared.safe("page\(Int.random(in: 0..<6))")
                    return
                }
                guard hypot(d.width, d.height) < 12 else { return }
                if let k { if k == 0 { cam.endRest() } else { cam.restToEdit(show.id) }; return }
                if geo.window.contains(v.location) {
                    mono.toggle(); UserDefaults.standard.set(mono, forKey: "bcam.rest.mono")
                    Haptics.tick(); Sounds.shared.safe(mono ? "split1" : "split0")
                    show.start(geo.window.size, mono: mono)
                }
            }
    }

    private func nextMetal() {
        metal = RestMetal(rawValue: (metal.rawValue + 1) % RestMetal.allCases.count) ?? .steel
        RestMetal.now = metal
        Haptics.middle(); Sounds.shared.safe("bg\(metal.rawValue)")
    }
}

/// One photo gives way to the next, dot by dot.
private struct RestPhoto: View {
    @ObservedObject var show: RestShow
    let empty: Bool
    @State private var busy = false
    private static let length = 1.2

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !busy)) { tl in
            Canvas { ctx, size in
                guard let now = show.now else {
                    if empty {
                        var px = EPix(EPix.w("NO PHOTOS YET"), 7, ESkin(.black)); px.text("NO PHOTOS YET", 0, 0, EPix.mid)
                        let q = min(2, size.width * 0.8 / CGFloat(px.cols))
                        px.draw(ctx, at: CGPoint(x: (size.width - CGFloat(px.cols) * q) / 2, y: size.height * 0.4), pitch: q)
                    }
                    return
                }
                let e = busy ? tl.date.timeIntervalSince(show.since) / Self.length : 1
                if e >= 1 { ctx.draw(Image(uiImage: now), in: CGRect(origin: .zero, size: now.size)); return }
                // two dots form a cell, every cell has its moment
                let c = RestArt.pitch * 2, cols = Int(size.width / c) + 1, rows = Int(size.height / c) + 1
                var out = Path(), still = Path()
                for j in 0..<rows { for i in 0..<cols {
                    let n = sin(Double(i) * 12.9898 + Double(j) * 78.233) * 43758.5453, r = n - n.rounded(.down)
                    let at = (Double(i) / Double(cols) * 0.55 + Double(j) / Double(rows) * 0.45) * 0.62 + r * 0.22
                    let box = CGRect(x: CGFloat(i) * c, y: CGFloat(j) * c, width: c, height: c)
                    if e > at + 0.14 { out.addRect(box) } else if e < at { still.addRect(box) }                       // dark for a moment in between
                } }
                if let old = show.old { var a = ctx; a.clip(to: still); a.draw(Image(uiImage: old), in: CGRect(origin: .zero, size: old.size)) }
                var b = ctx; b.clip(to: out); b.draw(Image(uiImage: now), in: CGRect(origin: .zero, size: now.size))
            }
        }
        .background(Color(white: 0.008))
        .onChange(of: show.since) { _, s in
            busy = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.length + 0.1) { if show.since == s { busy = false } }
        }
    }
}

/// B•CAM │ text of the key under the dial │ date
private struct RestBar: View {
    @ObservedObject var cam: CameraModel
    let run: Int
    let k: CGFloat
    private static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "dd.MM.yyyy"; return f }()

    var body: some View {
        GeometryReader { g in
            let q = 1.76 * k, key = LEDBar.plain(cam.pillText)
            let parts = ["B•CAM", key, Self.day.string(from: Date())].filter { !$0.isEmpty }
            let wide = parts.reduce(0) { $0 + EPix.w($1) } + (parts.count - 1) * 11
            let room = Int((g.size.width - 28 * k) / q)
            if wide <= room {
                Canvas { ctx, s in draw(ctx, s, parts, wide, (s.width - CGFloat(wide) * q) / 2, q, nil) }
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 14)) { tl in                // one dot at a time, like a sign
                    Canvas { ctx, s in draw(ctx, s, parts, wide, 14 * k, q, run > 0 ? 0 : Int(tl.date.timeIntervalSinceReferenceDate * 14) % (wide + 18)) }
                }
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ s: CGSize, _ parts: [String], _ wide: Int, _ x0: CGFloat, _ q: CGFloat, _ roll: Int?) {
        let cols = roll == nil ? wide : Int((s.width - x0 * 2) / q)
        var px = EPix(cols, 9, ESkin(.black))
        px.run = run
        for turn in 0..<(roll == nil ? 1 : 2) {
            var x = turn * (wide + 18) - (roll ?? 0)
            for (i, p) in parts.enumerated() {
                px.text(p, x, 1, i == parts.count - 1 && i > 0 ? EPix.mid : EPix.on)
                x += EPix.w(p)
                if i < parts.count - 1 { for y in 0..<9 { px.set(x + 5, y, EPix.low) }; x += 11 }
            }
        }
        px.draw(ctx, at: CGPoint(x: x0, y: (s.height - 9 * q) / 2), pitch: q)
    }
}
