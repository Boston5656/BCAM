import SwiftUI

/// The strip under the viewfinder: name · clock · histogram, or the photo's keys while one is open full size.
struct BottomStrip: View {
    @ObservedObject var cam: CameraModel
    var short = false
    var hist = true                 // PHONE shows its histogram in the island bay instead
    var body: some View {
        if cam.hinataOpen { HinataBar(cam: cam) }
        else if cam.galleryOpen && (cam.galleryFull || cam.selecting) { GalleryBar(cam: cam) }
        else { LEDBar(hist: cam.hist, name: cam.ledName, info: cam.galleryInfo, note: cam.toast, short: short, showHist: hist) }
    }
}

/// BACK │ EDIT │ SHARE │ bin — four equal keys
struct GalleryBar: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var store = GalleryStore.shared
    @GestureState private var touch: CGPoint? = nil
    private let rows = 15
    private static let bin = ["...XXX...", "XXXXXXXXX", ".X.....X.", ".X.X.X.X.", ".X.X.X.X.", ".X.X.X.X.", ".X.X.X.X.", ".X.....X.", "..XXXXX.."]

    private enum Zone: Int, CaseIterable { case back, edit, share, bin }

    private func zone(_ col: Int, _ cols: Int) -> Zone { Zone(rawValue: max(0, min(3, col * 4 / max(1, cols)))) ?? .back }

    private var shot: ShotRecord? {
        let i = min(cam.gallerySel, store.items.count - 1)
        return store.items.indices.contains(i) ? store.items[i] : nil
    }

    var body: some View {
        GeometryReader { g in
            let p = g.size.height * 0.76 / CGFloat(rows)
            let inset = g.size.width * 0.035
            let cols = max(100, Int(g.size.width * 0.93 / max(0.5, p)))
            let at = { (x: CGFloat) -> Zone in zone(Int(((x - inset) / max(0.5, p)).rounded(.down)), cols) }
            let held = touch.map { at($0.x) }
            ZStack {
                Capsule().fill(Color(white: 0.012))
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: cam.toast.isEmpty)) { tl in
                    Canvas { ctx, size in draw(ctx, size, cols, held, tl.date) }
                }
                .padding(.vertical, g.size.height * 0.12)
                .padding(.horizontal, inset)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($touch) { v, s, _ in s = v.startLocation }
                .onEnded { v in
                    let z = at(v.startLocation.x)
                    guard z == at(v.location.x), abs(v.translation.height) < 40 else { return }     // slid off the key = nothing happens
                    press(z)
                })
        }
    }

    private func pressMany(_ z: Zone) {
        Haptics.tap()
        switch z {
        case .back: cam.selecting = false; Sounds.shared.safe("fold")
        case .edit: cam.choosePreset()
        case .share: cam.openExport(cam.pickedShots)
        case .bin: cam.deletePicked()
        }
    }

    private func press(_ z: Zone) {
        if cam.selecting { pressMany(z); return }
        switch z {
        case .back: cam.galleryZoom = 1; cam.galleryFull = false; Haptics.tap()
        case .edit: if let r = shot { if cam.canEdit(r) { cam.openEdit(r) } else { Sounds.shared.safe("no"); cam.say("PHOTOS ONLY") } }
        case .share: if let r = shot { Haptics.tap(); cam.shareShot(r) }
        case .bin: if let r = shot { Haptics.tap(); Sounds.shared.safe("warn"); cam.deleteShot(r) }        // iOS asks before anything is deleted
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ cols: Int, _ held: Zone?, _ now: Date) {
        var px = DotPix(cols, rows)
        if !cam.toast.isEmpty {                                                  // a message takes the strip for a moment
            let s = LEDBar.plain(cam.toast), w = DotPix.w7(s)
            if w <= cols { px.text7(s, (cols - w) / 2, 4, Theme.litMid) }
            else {
                let L = w + 18, off = Int(now.timeIntervalSinceReferenceDate * 1000 / 50) % L
                px.text7(s, -off, 4, Theme.litMid); px.text7(s, L - off, 4, Theme.litMid)
            }
            px.draw(ctx, size, shape: .rect, pad: 0)
            return
        }
        func ink(_ z: Zone) -> Color { held == z ? Theme.accent : Theme.lit }
        func mid(_ z: Zone) -> Int { (z.rawValue * 2 + 1) * cols / 8 }
        let many = cam.selecting, any = !cam.picked.isEmpty, tight = cols < 160
        let can = many ? any : (shot.map { cam.canEdit($0) } ?? false)
        let names = many ? (tight ? ["BACK", "LOOK", "SEND"] : ["CANCEL", "PRESET", "EXPORT"]) : ["BACK", "EDIT", "SHARE"]
        for (z, n) in zip([Zone.back, .edit, .share], names) {
            let dim = (z == .edit && !can) || (many && z == .share && !any)
            px.text7(n, mid(z) - DotPix.w7(n) / 2, 4, dim ? Color(white: 0.26) : ink(z))
        }
        px.bitmap(Self.bin, mid(.bin) - 4, 3, held == .bin ? Theme.lit : Theme.red)
        for k in 1...3 { for y in 2..<(rows - 2) { px.set(k * cols / 4, y, Color(white: 0.30)) } }
        px.draw(ctx, size, shape: .rect, pad: 0)
    }
}

/// Dot-matrix gallery inside the viewfinder: 3×3 pages, or one photo full size. Both follow the finger sideways.
struct GalleryOverlay: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var store = GalleryStore.shared
    @State private var pinchStart: CGFloat? = nil
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize = .zero
    @State private var dragX: CGFloat = 0
    @State private var shape: CGFloat = 4.0 / 3              // width : height of the open photo
    @GestureState private var touching = false
    private let per = 9

    var body: some View {
        let items = store.items
        let sel = min(cam.gallerySel, max(0, items.count - 1))
        ZStack {
            Color(white: 0.03)
            if cam.galleryFull, items.indices.contains(sel) { full(items, sel) } else { grid(items, sel) }
        }
        .onAppear { store.prune() }
        .onChange(of: touching) { _, on in                       // touch taken away mid-swipe → slide back
            if !on { DispatchQueue.main.async { if dragX != 0 { withAnimation(.easeOut(duration: 0.2)) { dragX = 0 } } } }
        }
        .onChange(of: cam.galleryFull) { pan = .zero; panStart = .zero; dragX = 0 }
    }

    /// Where a swipe ends: −1, 0 or +1.
    private func turn(_ v: DragGesture.Value, _ w: CGFloat) -> Int {
        let d = v.translation.width
        guard abs(d) > w * 0.16 || (abs(d) > 15 && abs(v.predictedEndTranslation.width) > w * 0.45) else { return 0 }
        return d < 0 ? 1 : -1
    }

    // MARK: 3×3 pages

    private func grid(_ items: [ShotRecord], _ sel: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                DotText(segments: [DotSegment(text: cam.selecting ? "\(cam.picked.count) PICKED" : (items.isEmpty ? "GALLERY" : "\(sel + 1)/\(items.count)"))], rows: 9)
                    .frame(maxWidth: 130).frame(height: 20)
                Spacer(minLength: 0)
                if cam.selecting {
                    small(cam.picked.count == items.count ? "NONE" : "ALL") {
                        cam.picked = cam.picked.count == items.count ? [] : Set(items.map { $0.id })
                    }
                    small("DONE") { cam.selecting = false }
                } else {
                    if items.indices.contains(sel) {
                        small("SAFELIGHT") {                                  // the framed photo goes straight to EDIT
                            let r = items[sel]
                            guard cam.canEdit(r) else { Sounds.shared.safe("no"); cam.say("PHOTOS ONLY"); return }
                            cam.galleryFull = true; cam.openEdit(r)
                        }
                    }
                    small("+ PHOTOS") { cam.pickPhotos(forEdit: false) }
                    if !items.isEmpty { small("SELECT") { cam.selecting = true } }
                }
            }
            .frame(height: 28)
            if items.isEmpty {
                Spacer()
                Text("NO PHOTOS YET").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.6))
                Spacer()
            } else {
                GeometryReader { g in pager(items, sel, g.size) }
            }
        }
        .padding(12)
    }

    private func small(_ s: String, _ go: @escaping () -> Void) -> some View {
        Text(s).font(Theme.dot(11)).foregroundStyle(Theme.lit).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 26)
            .overlay(Capsule().strokeBorder(Theme.lit.opacity(0.4), lineWidth: 1))
            .contentShape(Rectangle().inset(by: -8))
            .onTapGesture { Haptics.tap(); Sounds.shared.safe("tap"); go() }
    }

    private func pager(_ items: [ShotRecord], _ sel: Int, _ size: CGSize) -> some View {
        let page = sel / per, last = (items.count - 1) / per
        let w = size.width
        return ZStack(alignment: .topLeading) {
            ForEach(Array(max(0, page - 1)...min(last, page + 1)), id: \.self) { p in
                pageView(items, p, sel, size)
                    .offset(x: CGFloat(p - page) * (w + 16) + dragX)
                    .transition(.identity)
            }
        }
        .frame(width: w, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { v in
                let d = v.translation.width
                dragX = d * ((page == 0 && d > 0) || (page == last && d < 0) ? 0.25 : 1)
            }
            .onEnded { v in
                let n = max(0, min(last, page + turn(v, w)))
                if n != page { Haptics.tick() }
                withAnimation(.easeOut(duration: 0.22)) {
                    if n != page { cam.gallerySel = n * per }
                    dragX = 0
                }
            })
    }

    private func pageView(_ items: [ShotRecord], _ page: Int, _ sel: Int, _ size: CGSize) -> some View {
        let gap: CGFloat = 6
        let cw = max(1, (size.width - gap * 2) / 3), ch = max(1, (size.height - gap * 2) / 3)      // nine cells fill the page exactly
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let i = page * per + row * 3 + col
                        Group {
                            if items.indices.contains(i) { cell(items[i], idx: i, sel: sel) }
                            else { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.1), lineWidth: 1) }
                        }
                        .frame(width: cw, height: ch)
                    }
                }
            }
        }
    }

    private func cell(_ r: ShotRecord, idx: Int, sel: Int) -> some View {
        let on = cam.selecting && cam.picked.contains(r.id)
        return AssetThumb(id: r.id, size: 360)
            .opacity(cam.selecting && !on ? 0.5 : 1)
            .overlay(alignment: .bottomLeading) {
                Text(r.lib == true ? "PHOTOS" : String(format: "%04d", r.number))
                    .font(Theme.dot(10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.black.opacity(0.7))
                    .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                if r.stereo != nil {
                    Text(r.cam == true ? "3DCAM" : "3D").font(Theme.dot(10)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 4).padding(.vertical, 1).background(Color.black.opacity(0.7)).padding(4)
                }
            }
            .overlay(alignment: .topLeading) {
                if cam.selecting {
                    ZStack {
                        Circle().fill(on ? Theme.lit : Color.black.opacity(0.55))
                        Circle().strokeBorder(Theme.lit, lineWidth: 1.5)
                        if on { Image(systemName: "checkmark").font(.system(size: 10, weight: .black)).foregroundStyle(.black) }
                    }
                    .frame(width: 20, height: 20).padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Theme.lit : (idx == sel ? Theme.accent : Color(white: 0.18)), lineWidth: on || idx == sel ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture {
                if cam.selecting { cam.toggle(r); return }
                cam.gallerySel = idx; cam.galleryFull = true          // one tap opens the photo
                Haptics.tick()
            }
    }

    // MARK: one photo — swipe = previous / next, pinch or double-tap = zoom (then drag = pan)

    private func measure(_ id: String) {
        if let a = GalleryStore.asset(id), a.pixelHeight > 0 { shape = CGFloat(a.pixelWidth) / CGFloat(a.pixelHeight) }
    }

    private func full(_ items: [ShotRecord], _ sel: Int) -> some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let z = cam.galleryZoom
            // pan only as far as the photo itself reaches (it is often narrower than the screen)
            let fw = min(w, h * shape), fh = min(h, w / max(0.01, shape))
            let maxX = max(0, (fw * z - w) / 2), maxY = max(0, (fh * z - h) / 2)
            let near = Array(max(0, sel - 1)...min(items.count - 1, sel + 1))
            ZStack {
                ForEach(near.map { items[$0] }) { r in
                    let i = items.firstIndex(of: r) ?? sel
                    let here = i == sel
                    AssetThumb(id: r.id, size: here ? 4000 : 1600, fill: false)
                        .overlay {
                            if here, let s = r.stereo {
                                if r.cam == true { CamLoop(cam: cam, name: s) } else { TiltPhoto(cam: cam, name: s) }       // 3DCAM plays, 3D follows the phone
                            }
                        }
                        .frame(width: w, height: h)
                        .scaleEffect(here ? z : 1)
                        .offset(x: here ? max(-maxX, min(maxX, pan.width)) : 0, y: here ? max(-maxY, min(maxY, pan.height)) : 0)
                        .offset(x: CGFloat(i - sel) * (w + 12) + dragX)
                        .transition(.identity)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .contentShape(Rectangle())
            .gesture(MagnificationGesture()
                .onChanged { v in
                    if pinchStart == nil { pinchStart = cam.galleryZoom; dragX = 0 }
                    cam.galleryZoom = max(1, min(6, (pinchStart ?? 1) * v))
                }
                .onEnded { _ in pinchStart = nil; if cam.galleryZoom < 1.05 { cam.galleryZoom = 1 } })
            .simultaneousGesture(DragGesture(minimumDistance: 8)
                .updating($touching) { _, s, _ in s = true }
                .onChanged { v in
                    if cam.galleryZoom > 1 {
                        pan = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height)
                    } else if pinchStart == nil {
                        let d = v.translation.width
                        dragX = d * ((sel == 0 && d > 0) || (sel == items.count - 1 && d < 0) ? 0.25 : 1)
                    }
                }
                .onEnded { v in
                    if cam.galleryZoom > 1 {
                        panStart = CGSize(width: max(-maxX, min(maxX, pan.width)), height: max(-maxY, min(maxY, pan.height)))
                        pan = panStart
                        return
                    }
                    guard pinchStart == nil, dragX != 0 else { return }
                    let n = max(0, min(items.count - 1, sel + turn(v, w)))
                    if n != sel { Haptics.tick() }
                    withAnimation(.easeOut(duration: 0.22)) { cam.gallerySel = n; dragX = 0 }
                })
            .onAppear { measure(items[sel].id) }
            .onChange(of: items[sel].id) { _, id in measure(id) }
            .onTapGesture(count: 2) { cam.galleryZoom = cam.galleryZoom > 1 ? 1 : 2.5 }
            .onChange(of: cam.galleryZoom) { _, v in if v <= 1 { pan = .zero; panStart = .zero } }
            .onChange(of: cam.gallerySel) { pan = .zero; panStart = .zero }
            .overlay(alignment: .topTrailing) {
                if z > 1 {
                    Text(String(format: "%.1fX", z)).font(Theme.dot(11)).foregroundStyle(.white)
                        .padding(6).background(Color.black.opacity(0.6)).padding(8)
                }
            }
        }
    }
}
