import SwiftUI

/// SAFELIGHT: one big screen (photo + adjusters) and the LED strip as the menu. Upright: adjusters below the photo; on its side: to the right.
struct EditScreen: View {
    @ObservedObject var m: EditModel

    var body: some View {
        ZStack {
            BodyBackground()
            GeometryReader { g in page(g.size) }
            if let h = m.hack { EditHack(shot: h) { m.endHack() }.transition(.identity).zIndex(3) }
            else if m.intro { EditIntro { m.endIntro() }.transition(.asymmetric(insertion: .identity, removal: .opacity)).zIndex(2) }
        }
        .ignoresSafeArea()
    }

    private func page(_ s: CGSize) -> some View {
        if Mac.on { return AnyView(macPage(s)) }
        return AnyView(phonePage(s))
    }

    /// Safelight for Mac, laid out like Safelight PC: the gallery down the left, the big screen (photo + adjusters on the right),
    /// the tools along the bottom. Keyboard: ⌘Z / ⇧⌘Z, ⌘S save, ← → another photo, Esc close.
    private func macPage(_ s: CGSize) -> some View {
        let galW = max(150, min(240, s.width * 0.12)), gap: CGFloat = 12
        let barH = 28 * EPix.q
        let x0 = gap + galW + gap
        let bar = CGRect(x: x0, y: s.height - gap - barH, width: s.width - x0 - gap, height: barH)
        let screen = CGRect(x: x0, y: gap, width: bar.width, height: bar.minY - 8 - gap)
        return ZStack(alignment: .topLeading) {
            MacGallery(m: m)
                .frame(width: galW, height: s.height - gap * 2)
                .offset(x: gap, y: gap)
            EditStage(m: m, size: screen.size, land: true)
                .frame(width: screen.width, height: screen.height)
                .background(m.ground.color)
                .animation(.easeInOut(duration: 0.4), value: m.ground)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white.opacity(0.55)).offset(y: 1.5))
                .offset(x: screen.minX, y: screen.minY)
            EditBar(m: m, width: bar.width)
                .frame(width: bar.width, height: bar.height)
                .offset(x: bar.minX, y: bar.minY)
            MacKeys(m: m)
        }
        .frame(width: s.width, height: s.height, alignment: .topLeading)
    }

    private func phonePage(_ s: CGSize) -> some View {
        let land = s.width > s.height
        let barH: CGFloat = 42
        let edge: CGFloat = land ? max(56, s.width * 0.066) : 10
        // on its side: the GALLERY down the left (1 or 2 columns, or away), the big screen next to it
        let galW: CGFloat = land && m.galCols > 0 ? (m.galCols == 2 ? 196 : 104) : 0
        let left: CGFloat = land && galW > 0 ? edge + galW + 10 : edge
        let bottom: CGFloat = land ? 8 : 48                         // upright: clear of the home bar and easy for the thumb
        let right: CGFloat = land ? 20 : 10                         // room for the thumb next to the edge of the phone
        let bar = CGRect(x: left, y: s.height - bottom - barH, width: s.width - left - right, height: barH)
        let screen = CGRect(x: left, y: 10, width: bar.width, height: bar.minY - 8 - 10)
        return ZStack(alignment: .topLeading) {
            EditStage(m: m, size: screen.size, land: land)
                .frame(width: screen.width, height: screen.height)
                .background(m.ground.color)
                .animation(.easeInOut(duration: 0.4), value: m.ground)     // dims like a light dimmer, no flash
                .clipShape(RoundedRectangle(cornerRadius: land ? 24 : 38, style: .continuous))
                .background(RoundedRectangle(cornerRadius: land ? 24 : 38, style: .continuous).fill(Color.white.opacity(0.55)).offset(y: 1.5))
                .offset(x: screen.minX, y: screen.minY)
                // the photo screen takes its new width at once: resizing it every frame of the spring was the stutter
                .animation(nil, value: m.galCols)
            EditBar(m: m, width: bar.width)
                .frame(width: bar.width, height: bar.height)
                .offset(x: bar.minX, y: bar.minY)
                .animation(nil, value: m.galCols)
            if galW > 0 {
                // a new gallery for 1 or 2 columns (no grid reflowing frame by frame): it slides in, the old one fades
                EditGallery(m: m, cols: m.galCols, close: nil)
                    .frame(width: galW, height: s.height - 18)
                    .offset(x: edge, y: 10)
                    .id(m.galCols)
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity))
            }
            if !land && m.galSheet {
                // upright: half the screen from the bottom, big enough to pick a photo; tap above it to close
                Color.black.opacity(0.45).ignoresSafeArea()
                    .onTapGesture { m.galSheet = false; Sounds.shared.safe("fold") }
                    .transition(.opacity)
                EditGallery(m: m, cols: 3, close: { m.galSheet = false; Sounds.shared.safe("fold") })
                    .frame(width: s.width - 16, height: s.height * 0.52)
                    .offset(x: 8, y: s.height * 0.48 - 26)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.easeOut(duration: 0.22), value: m.galCols)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: m.galSheet)
        .frame(width: s.width, height: s.height, alignment: .topLeading)
    }
}

/// GALLERY in SAFELIGHT on the iPhone: OSUMIKA's photos (and the ones brought in), newest first; tap one to go on with it.
/// On its side it stands beside the screen (1 or 2 columns); upright it fills the lower half (3 columns).
struct EditGallery: View {
    @ObservedObject var m: EditModel
    let cols: Int
    let close: (() -> Void)?
    @ObservedObject private var store = GalleryStore.shared

    var body: some View {
        let skin = ESkin(.black), list = MacGallery.shots(store)
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(close == nil && cols == 1 ? "\(list.count)" : "GALLERY • \(list.count)").font(Theme.dot(close == nil ? 11 : 13)).foregroundStyle(skin.on).lineLimit(1)
                Spacer(minLength: 2)
                Button { Sounds.shared.safe("tap"); m.galSheet = false; m.choose() } label: {
                    Text("+").font(Theme.dot(13)).foregroundStyle(.black)
                        .frame(width: 26, height: 22).background(Capsule().fill(skin.on))
                }
                .buttonStyle(.plain).accessibilityLabel("Photos from the library")
                if let close {
                    Button(action: close) {
                        Text("✕").font(Theme.dot(13)).foregroundStyle(skin.on)
                            .frame(width: 26, height: 22).background(Capsule().strokeBorder(skin.on.opacity(0.6), lineWidth: 1.2))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Close the gallery")
                }
            }
            .padding(.horizontal, 10).padding(.top, 10)
            GeometryReader { g in
                let gap: CGFloat = 8, w = floor((g.size.width - 16 - gap * CGFloat(cols - 1)) / CGFloat(cols))
                ScrollViewReader { pr in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: cols), spacing: gap) {
                            ForEach(list) { r in cell(r, w, skin).id(r.id) }
                        }
                        .padding(8)
                    }
                    .onAppear { pr.scrollTo(m.shot.id, anchor: .center) }
                    .onChange(of: m.shot.id) { _, id in withAnimation(.easeOut(duration: 0.2)) { pr.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.9)))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.55)).offset(y: 1.5))
    }

    private func cell(_ r: ShotRecord, _ w: CGFloat, _ skin: ESkin) -> some View {
        let sel = r.id == m.shot.id
        return AssetThumb(id: r.id, size: 300)
            .frame(width: w, height: w * (cols == 1 ? 0.75 : 1)).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { if sel { RoundedRectangle(cornerRadius: 10).strokeBorder(skin.on, lineWidth: 2.5).padding(-3) } }
            .overlay(alignment: .topTrailing) { if r.edit == true { Circle().fill(skin.on).frame(width: 7, height: 7).padding(5) } }
            .contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); m.galSheet = false; m.goTo(r) }
            .accessibilityLabel("Photo \(r.number)")
    }
}

// MARK: - big screen

private struct EditStage: View {
    @ObservedObject var m: EditModel
    let size: CGSize
    let land: Bool

    private var showPanel: Bool {
        if case .tools = m.page { return !m.hidden }
        return true
    }

    var body: some View {
        let W = size.width, H = size.height
        var curve = false
        if case .tools = m.page { curve = m.group == .curve && showPanel }
        let panel: CGRect
        if land {
            let w: CGFloat = Mac.on ? (curve ? min(620, W * 0.45) : max(380, min(560, W * 0.3))) : (curve ? min(370, W * 0.48) : 262)
            panel = CGRect(x: W - 20 - w, y: 14, width: w, height: H - 22)
        } else {
            let h: CGFloat = curve ? min(376, H * 0.5) : 174
            panel = CGRect(x: 17, y: H - 12 - h, width: W - 34, height: h)
        }
        let photo: CGRect
        let px0 = 76 * EPix.k
        if land { photo = CGRect(x: px0, y: 7, width: (showPanel ? panel.minX - 12 : W - 12) - px0, height: H - 14) }
        else { photo = CGRect(x: 4, y: 88, width: W - 8, height: (showPanel ? panel.minY - 6 : H - 14) - 88) }
        return ZStack(alignment: .topLeading) {
            EditPhoto(m: m, size: photo.size, land: land)
                .frame(width: photo.width, height: photo.height)
                .offset(x: photo.minX, y: photo.minY)
            if showPanel {
                EditPanelView(m: m, size: panel.size, land: land).offset(x: panel.minX, y: panel.minY)
            }
            tools(W, H)
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    private func tools(_ W: CGFloat, _ H: CGFloat) -> some View {
        let u = m.undoStack.isEmpty, r = m.redoStack.isEmpty
        // x (or y) of each key
        let at: [CGPoint] = land
            ? [0, 1, 2, 3, 4, 5].map { CGPoint(x: 17, y: 6 + CGFloat($0) * (H - 108 * EPix.k) / 5.05) }
            : [0, 1, 2, 3, 4, 5].map { CGPoint(x: 6 + CGFloat($0) * min(47, (W - 137) / 5), y: 42) }
        return ZStack(alignment: .topLeading) {
            EditKey(icon: EIcon.x, dim: false, skin: ESkin(m.ground), label: "Close") { m.close() }.offset(x: at[0].x, y: at[0].y)
            EditKey(icon: EIcon.undo, dim: u, skin: ESkin(m.ground), label: "Undo") { m.undo() }.offset(x: at[1].x, y: at[1].y)
            EditKey(icon: EIcon.redo, dim: r, skin: ESkin(m.ground), label: "Redo") { m.redo() }.offset(x: at[2].x, y: at[2].y)
            EditKey(icon: EIcon.photo, dim: false, skin: ESkin(m.ground), label: "Gallery") { Mac.on ? m.choose() : m.galleryKey(land) }.offset(x: at[3].x, y: at[3].y)
            GroundKey(m: m).offset(x: at[4].x, y: at[4].y)
            CompareKey(m: m, land: land)
                .offset(x: at[5].x, y: at[5].y)
            SaveKey(skin: ESkin(m.ground)) { if m.ready { m.page = .save; m.hidden = false; m.runGlitch("ask"); m.refresh() } }
                .offset(x: land ? 5 : W - 83, y: land ? H - 52 * EPix.k : 42)
        }
    }
}

private struct EditKey: View {
    let icon: [String]
    let dim: Bool
    let skin: ESkin
    let label: String
    var hold: ((Bool) -> Void)? = nil
    let action: () -> Void
    @GestureState private var down = false

    var body: some View {
        Canvas { ctx, s in
            var px = EPix(9, 9, skin)
            px.icon(icon, 0, 0, dim ? EPix.low : (down ? EPix.hi : EPix.on))
            px.draw(ctx, at: CGPoint(x: (s.width - 9 * EPix.q) / 2, y: (s.height - 9 * EPix.q) / 2))
        }
        .frame(width: 44 * EPix.k, height: 44 * EPix.k)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($down) { _, s, _ in s = true }
            .onEnded { v in if hold == nil, CGRect(x: -12, y: -12, width: 68, height: 68).contains(v.location) { Haptics.tap(); action() } })
        .onChange(of: down) { _, d in hold?(d); if d, hold != nil { Haptics.tick() } }
        .accessibilityLabel(label).accessibilityAddTraits(.isButton).accessibilityAction { action() }
    }
}

/// Tap: BEFORE, tap again: back. Hold: BEFORE while held. Swipe: both pictures.
private struct CompareKey: View {
    @ObservedObject var m: EditModel
    let land: Bool
    @GestureState private var touching = false
    @State private var downAt: Date? = nil
    @State private var wasOn = false
    @State private var swiped = false

    var body: some View {
        let on = m.split || m.comparing
        Canvas { ctx, s in
            var px = EPix(9, 12, ESkin(m.ground))
            px.icon(m.split ? (land ? EIcon.sides : EIcon.stack) : EIcon.compare, 0, 0, on ? EPix.hi : EPix.on)
            if on { for i in 0..<9 { px.set(i, 11, EPix.hi) } }
            px.draw(ctx, at: CGPoint(x: (s.width - 9 * EPix.q) / 2, y: (s.height - 9 * EPix.q) / 2))
        }
        .frame(width: 44 * EPix.k, height: 44 * EPix.k)
        .contentShape(Rectangle().inset(by: -2))
        .gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { v in
                if downAt == nil {
                    downAt = Date(); swiped = false; wasOn = m.comparing
                    if !m.split, m.before != nil { m.comparing = true; Haptics.tick(); if !wasOn { Sounds.shared.safe("before") } }
                }
                if !swiped, hypot(v.translation.width, v.translation.height) > 20 { swiped = true; m.toggleSplit() }
            }
            .onEnded { _ in
                let held = Date().timeIntervalSince(downAt ?? Date())
                downAt = nil
                if swiped { return }
                if m.split { m.toggleSplit() } else if wasOn || held > 0.35 { m.comparing = false; Sounds.shared.safe("after") }
            })
        .onChange(of: touching) { _, t in
            if !t { DispatchQueue.main.async { if downAt != nil, !touching { downAt = nil; m.comparing = false } } }        // taken away by iOS
        }
        .accessibilityLabel("Before and after").accessibilityAddTraits(.isButton)
        .accessibilityAction { m.comparing.toggle() }
        .accessibilityAction(named: "Both pictures") { m.toggleSplit() }
    }
}

/// Background: black → nearly black → grey → white.
private struct GroundKey: View {
    @ObservedObject var m: EditModel
    var body: some View {
        Canvas { ctx, s in
            var px = EPix(11, 14, ESkin(m.ground))
            for i in 1..<10 { px.set(i, 0, EPix.on); px.set(i, 10, EPix.on); px.set(0, i, EPix.on); px.set(10, i, EPix.on) }
            let spots: [(Double, Int, Int)] = [(0, 2, 2), (0.17, 6, 2), (0.5, 2, 6), (1, 6, 6)]
            for (w, x, y) in spots { let c = px.ink(Color(white: w)); for j in 0..<3 { for i in 0..<3 { px.set(x + i, y + j, c) } } }
            for k in 0..<4 { let c = k == m.ground.rawValue ? EPix.on : EPix.low; px.set(k * 3, 13, c); px.set(k * 3 + 1, 13, c) }
            px.draw(ctx, at: CGPoint(x: (s.width - 16.5) / 2, y: (s.height - 21) / 2))
        }
        .frame(width: 44 * EPix.k, height: 44 * EPix.k)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.easeInOut(duration: 0.4)) { m.ground = EditGround(rawValue: (m.ground.rawValue + 1) % 4) ?? .black }; Haptics.tick(); Sounds.shared.safe("bg\(m.ground.rawValue)") }
        .accessibilityLabel("Background colour").accessibilityAddTraits(.isButton)
    }
}

private struct SaveKey: View {
    let skin: ESkin
    let action: () -> Void
    var body: some View {
        Canvas { ctx, s in
            let w = EPix.w("SAVE") + 12
            var px = EPix(w, 15, skin)
            px.pill(0, 0, w, 15); px.text("SAVE", 6, 4, EPix.none)
            px.draw(ctx, at: CGPoint(x: (s.width - CGFloat(w) * EPix.q) / 2, y: (s.height - 15 * EPix.q) / 2))
        }
        .frame(width: 68 * EPix.k, height: 44 * EPix.k)
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tap(); action() }
        .accessibilityLabel("Save").accessibilityAddTraits(.isButton)
    }
}

// MARK: - photo + crop frame

private struct EditPhoto: View {
    @ObservedObject var m: EditModel
    let size: CGSize
    let land: Bool
    @State private var zoom: CGFloat = 1
    @State private var zoom0: CGFloat? = nil
    @State private var pan = CGSize.zero
    @State private var pan0 = CGSize.zero
    @State private var grab: CropGrab? = nil
    @State private var pinch0: CGRect? = nil
    @State private var notch = 0
    @GestureState private var touching = false
    @State private var press = 0                                // finger down, not moved yet
    @State private var pressed = false
    @State private var hand = MaskHand()
    @GestureState private var onMask = false

    private struct Fit { var w: CGFloat, h: CGFloat, mx: CGFloat, my: CGFloat }

    /// While cropping the picture keeps clear of the edges: a finger on a side or a corner needs room all round.
    private var cropBox: CGSize { CGSize(width: max(20, size.width - (land ? 44 : 36)), height: max(20, size.height - (land ? 20 : 44))) }

    private func fit(_ pic: CGImage, _ box: CGSize, _ z: CGFloat) -> Fit {
        let a = CGFloat(pic.width) / CGFloat(pic.height)
        let w = min(box.width, box.height * a), h = w / a
        return Fit(w: w, h: h, mx: max(0, (w * z - box.width) / 2), my: max(0, (h * z - box.height) / 2))
    }

    var body: some View {
        ZStack {
            if let pic = m.picture, size.width > 10, size.height > 10 {
                let crop = m.cropping
                let z = crop ? 1 : zoom
                if m.split, !crop, let old = m.before {
                    let gap: CGFloat = 6
                    let box = land ? CGSize(width: (size.width - gap) / 2, height: size.height) : CGSize(width: size.width, height: (size.height - gap) / 2)
                    let f = fit(pic, box, z)
                    let both = land ? AnyLayout(HStackLayout(spacing: gap)) : AnyLayout(VStackLayout(spacing: gap))
                    both {
                        pane(old, box, z, crop: false, tag: "BEFORE")
                        pane(pic, box, z, crop: false, tag: "AFTER")
                    }
                    .contentShape(Rectangle())
                    .gesture(look(f.mx, f.my))
                } else {
                    let was = m.comparing && !crop
                    let shown = was ? (m.before ?? pic) : pic
                    let box = crop ? cropBox : size
                    let f = fit(shown, box, z)
                    let masks = m.masking
                    let map = maskMap(pic, f, z)
                    pane(shown, box, z, crop: crop, tag: was ? "BEFORE" : (masks ? m.maskArm.map { $0 == .brush ? "PAINT ON THE PHOTO" : "DRAG ON THE PHOTO" } : nil))
                        .frame(width: size.width, height: size.height)
                        .overlay { if masks { MaskLayer(m: m, map: map).clipped() } }
                        .contentShape(Rectangle())
                        .gesture(crop || masks ? nil : look(f.mx, f.my))
                        .gesture(masks ? onMasks(map, f.mx, f.my) : nil)
                        .gesture(crop ? frameDrag(CGSize(width: f.w, height: f.h)) : nil)
                }
            } else if !m.intro {
                Canvas { ctx, s in
                    var px = EPix(EPix.w("LOADING"), 7, ESkin(m.ground)); px.text("LOADING", 0, 0, EPix.mid)
                    px.draw(ctx, at: CGPoint(x: (s.width - CGFloat(px.cols) * EPix.q) / 2, y: s.height / 2))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: m.group) { _, g in if g == .crop { zoom = 1; pan = .zero; pan0 = .zero } }
        .onChange(of: m.split) { zoom = 1; pan = .zero; pan0 = .zero }
        .onChange(of: touching) { _, on in if !on { letGo() } }
        .onChange(of: onMask) { _, on in if !on { DispatchQueue.main.async { if !onMask { hand.end(m) } } } }
    }

    private func pane(_ pic: CGImage, _ box: CGSize, _ z: CGFloat, crop: Bool, tag: String?) -> some View {
        let f = fit(pic, box, z)
        let x: CGFloat = max(0, (box.width - f.w * z) / 2) + 8, y: CGFloat = max(0, (box.height - f.h * z) / 2) + 8
        return Image(decorative: pic, scale: 1).resizable().interpolation(.high)
            .frame(width: f.w, height: f.h)
            .overlay { if crop { CropFrame(m: m).allowsHitTesting(false) } }
            .scaleEffect(z)
            .offset(x: max(-f.mx, min(f.mx, pan.width)), y: max(-f.my, min(f.my, pan.height)))
            .frame(width: box.width, height: box.height)
            .clipped()
            .overlay(alignment: .topLeading) {
                if let tag { PhotoTag(text: tag).offset(x: x, y: y) }
                else if crop, !m.recipe.isCircle {
                    let c = m.recipe.frame(in: CGSize(width: f.w, height: f.h))
                    if c.width > 110, c.height > 50 { PhotoTag(text: shape(c)).offset(x: x + c.minX + 6, y: y + c.minY + 6) }
                }
            }
    }

    private func letGo() {
        press += 1; pressed = false
        m.peek(false)
    }

    private func maskMap(_ pic: CGImage, _ f: Fit, _ z: CGFloat) -> MaskMap {
        let w = f.w * z, h = f.h * z
        let x = (size.width - w) / 2 + max(-f.mx, min(f.mx, pan.width)), y = (size.height - h) / 2 + max(-f.my, min(f.my, pan.height))
        return MaskMap(m.sourceSize, m.recipe, shaped: CGSize(width: pic.width, height: pic.height), at: CGRect(x: x, y: y, width: w, height: h), box: size)
    }

    /// MASK: one finger places, moves and paints (or moves the zoomed photo where there is nothing to grab), two fingers zoom.
    private func onMasks(_ map: MaskMap, _ mx: CGFloat, _ my: CGFloat) -> some Gesture {
        MagnificationGesture()
            .onChanged { v in
                if zoom0 == nil { zoom0 = zoom; hand.cancel(m) }
                zoom = max(1, min(6, (zoom0 ?? 1) * v))
            }
            .onEnded { _ in zoom0 = nil; if zoom < 1.05 { withAnimation(.easeOut(duration: 0.15)) { zoom = 1; pan = .zero }; pan0 = .zero } }
            .simultaneously(with: DragGesture(minimumDistance: 0)
                .updating($onMask) { _, s, _ in s = true }
                .onChanged { v in
                    guard zoom0 == nil else { return }
                    if !hand.down { if v.translation == .zero || hypot(v.translation.width, v.translation.height) < 12 { hand.start(v.startLocation, m, map) } else { return } }
                    if hand.panning { if zoom > 1 { pan = CGSize(width: pan0.width + v.translation.width, height: pan0.height + v.translation.height) } }
                    else { hand.drag(v.location, m, map) }
                }
                .onEnded { _ in
                    pan = CGSize(width: max(-mx, min(mx, pan.width)), height: max(-my, min(my, pan.height))); pan0 = pan
                    hand.end(m)
                })
    }

    /// Pinch to look closer, drag to move, double-tap in and out.
    private func look(_ mx: CGFloat, _ my: CGFloat) -> some Gesture {
        MagnificationGesture()
            .onChanged { v in if zoom0 == nil { zoom0 = zoom; letGo(); pressed = true }; zoom = max(1, min(5, (zoom0 ?? 1) * v)) }
            .onEnded { _ in zoom0 = nil; if zoom < 1.05 { withAnimation(.easeOut(duration: 0.15)) { zoom = 1; pan = .zero }; pan0 = .zero } }
            .simultaneously(with: DragGesture(minimumDistance: 8)
                .onChanged { v in if zoom > 1 { pan = CGSize(width: pan0.width + v.translation.width, height: pan0.height + v.translation.height) } }
                .onEnded { _ in pan = CGSize(width: max(-mx, min(mx, pan.width)), height: max(-my, min(my, pan.height))); pan0 = pan })
            .simultaneously(with: DragGesture(minimumDistance: 0)                   // finger resting on the photo = BEFORE
                .updating($touching) { _, s, _ in s = true }
                .onChanged { v in
                    if !pressed {
                        pressed = true; press += 1
                        let id = press
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { if press == id { m.peek(true) } }
                    } else if hypot(v.translation.width, v.translation.height) > 10 { press += 1; m.peek(false) }
                })
            .simultaneously(with: TapGesture(count: 2).onEnded {
                m.comparing = false; Sounds.shared.safe(zoom > 1 ? "zoom0" : "zoom1")
                withAnimation(.easeOut(duration: 0.18)) { if zoom > 1 { zoom = 1; pan = .zero } else { zoom = 2.5 } }
                pan0 = .zero
            })
    }

    /// Drag inside = move, a side or corner = change the size (FREE: every side on its own), pinch = larger / smaller.
    private func frameDrag(_ s: CGSize) -> some Gesture {
        let ox = (size.width - s.width) / 2, oy = (size.height - s.height) / 2
        return DragGesture(minimumDistance: 3)
            .onChanged { v in
                guard pinch0 == nil else { return }
                if grab == nil {
                    m.checkpoint()
                    grab = CropGrab(m.recipe, s, CGPoint(x: v.startLocation.x - ox, y: v.startLocation.y - oy))
                }
                guard let g = grab else { return }
                let f = g.moved(v.translation, in: s)
                crop(f, s, sound: g.sides)
            }
            .onEnded { _ in grab = nil }
            .simultaneously(with: MagnificationGesture()
                .onChanged { v in
                    if pinch0 == nil { if grab == nil { m.checkpoint() }; pinch0 = m.recipe.frame(in: s) }
                    guard let f = pinch0 else { return }
                    let most = min(s.width / f.width, s.height / f.height), least = min(most, 30 / min(f.width, f.height))
                    let k = max(least, min(most, v)), w = f.width * k, h = f.height * k
                    let x = max(w / 2, min(s.width - w / 2, f.midX)), y = max(h / 2, min(s.height - h / 2, f.midY))
                    crop(CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), s, sound: true)
                }
                .onEnded { _ in pinch0 = nil; grab = nil })
    }

    private func crop(_ f: CGRect, _ s: CGSize, sound: Bool) {
        let part = Double(f.width / s.width + f.height / s.height) / 2, n = Int(part * 40)
        if sound, n != notch { notch = n; Sounds.shared.safeStep("step", part) }
        let before = m.recipe
        m.change { $0.place(f, in: s) }
        if m.recipe != before { Haptics.glide(sound ? 0.4 + 0.5 * part : 0.42) }
    }

    private func shape(_ f: CGRect) -> String {
        let a = Double(f.width / max(1, f.height))
        let s = a >= 1 ? String(format: "%.2f:1", a) : String(format: "1:%.2f", 1 / a)
        return s.replacingOccurrences(of: ".00", with: "")
    }
}

/// Which part of the crop frame the finger has.
private struct CropGrab {
    let start: CGRect, held: Bool
    var l = false, r = false, t = false, b = false
    var sides: Bool { l || r || t || b }

    init(_ recipe: EditRecipe, _ s: CGSize, _ p: CGPoint) {
        let f = recipe.frame(in: s)
        start = f; held = recipe.shapeHeld
        let near: CGFloat = 30, inX = min(near, f.width * 0.3), inY = min(near, f.height * 0.3)       // a small frame can still be moved
        guard p.x > f.minX - near, p.x < f.maxX + near, p.y > f.minY - near, p.y < f.maxY + near else { return }
        l = p.x < f.minX + inX; r = p.x > f.maxX - inX
        t = p.y < f.minY + inY; b = p.y > f.maxY - inY
    }

    func moved(_ d: CGSize, in s: CGSize) -> CGRect {
        let f = start, small: CGFloat = 30
        if !sides {
            let x = max(0, min(s.width - f.width, f.minX + d.width)), y = max(0, min(s.height - f.height, f.minY + d.height))
            return CGRect(x: x, y: y, width: f.width, height: f.height)
        }
        if !held {
            var x0 = f.minX, x1 = f.maxX, y0 = f.minY, y1 = f.maxY
            if l { x0 = max(0, min(x1 - small, x0 + d.width)) }
            if r { x1 = min(s.width, max(x0 + small, x1 + d.width)) }
            if t { y0 = max(0, min(y1 - small, y0 + d.height)) }
            if b { y1 = min(s.height, max(y0 + small, y1 + d.height)) }
            return CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
        }
        var sum: CGFloat = 0, n: CGFloat = 0
        if l { sum += 1 - d.width / f.width; n += 1 }
        if r { sum += 1 + d.width / f.width; n += 1 }
        if t { sum += 1 - d.height / f.height; n += 1 }
        if b { sum += 1 + d.height / f.height; n += 1 }
        let roomX = l ? f.maxX : (r ? s.width - f.minX : 2 * min(f.midX, s.width - f.midX))
        let roomY = t ? f.maxY : (b ? s.height - f.minY : 2 * min(f.midY, s.height - f.midY))
        let most = min(roomX / f.width, roomY / f.height), least = min(most, small / min(f.width, f.height))
        let k = max(least, min(most, sum / max(1, n)))
        let w = f.width * k, h = f.height * k
        let x = l ? f.maxX - w : (r ? f.minX : f.midX - w / 2), y = t ? f.maxY - h : (b ? f.minY : f.midY - h / 2)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

/// Small name plate on a picture.
private struct PhotoTag: View {
    let text: String
    var body: some View {
        let w = EPix.w(text) + 12
        Canvas { ctx, _ in
            var px = EPix(w, 13, ESkin(.black))
            px.text(text, 6, 3, EPix.hi)
            px.draw(ctx)
        }
        .frame(width: CGFloat(w) * EPix.q, height: 13 * EPix.q)
        .background(Capsule().fill(Color.black.opacity(0.72)))
        .allowsHitTesting(false)
    }
}

private struct CropFrame: View {
    @ObservedObject var m: EditModel
    var body: some View {
        Canvas { ctx, s in
            let f = m.recipe.frame(in: s), q: CGFloat = 3
            var shade = Path(CGRect(origin: .zero, size: s))
            if m.recipe.isCircle { shade.addEllipse(in: f) } else { shade.addRect(f) }
            ctx.fill(shade, with: .color(m.ground.color.opacity(m.ground.light ? 0.78 : 0.7)), style: FillStyle(eoFill: true))
            var dots = Path(), thirds = Path(), corner = Path()
            func dot(_ p: inout Path, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat = 1.3) { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
            let b = f.insetBy(dx: q / 2, dy: q / 2)
            if m.recipe.isCircle {
                let n = max(24, Int(b.width * .pi / 6))
                for i in 0..<n { let a = Double(i) / Double(n) * 2 * .pi; dot(&dots, b.midX + cos(a) * b.width / 2, b.midY + sin(a) * b.height / 2) }
            } else {
                for x in stride(from: b.minX, through: b.maxX, by: q * 2) { dot(&dots, x, b.minY); dot(&dots, x, b.maxY) }
                for y in stride(from: b.minY, through: b.maxY, by: q * 2) { dot(&dots, b.minX, y); dot(&dots, b.maxX, y) }
                for k in [1.0, 2.0] {
                    let gx = b.minX + b.width * k / 3, gy = b.minY + b.height * k / 3
                    for x in stride(from: b.minX, through: b.maxX, by: q * 3) { dot(&thirds, x, gy, 1.1) }
                    for y in stride(from: b.minY, through: b.maxY, by: q * 3) { dot(&thirds, gx, y, 1.1) }
                }
            }
            for i in 0..<7 { for e in 0..<2 {
                let a = CGFloat(i) * q, c = CGFloat(e) * q
                for (x, y) in [(b.minX + a, b.minY + c), (b.maxX - a, b.minY + c), (b.minX + a, b.maxY - c), (b.maxX - a, b.maxY - c),
                               (b.minX + c, b.minY + a), (b.maxX - c, b.minY + a), (b.minX + c, b.maxY - a), (b.maxX - c, b.maxY - a)] { dot(&corner, x, y, 1.5) }
            } }
            if !m.recipe.isCircle {                                     // handles in the middle of the sides
                for i in -3...3 { for e in 0..<2 {
                    let a = CGFloat(i) * q, c = CGFloat(e) * q
                    dot(&corner, b.midX + a, b.minY + c, 1.5); dot(&corner, b.midX + a, b.maxY - c, 1.5)
                    dot(&corner, b.minX + c, b.midY + a, 1.5); dot(&corner, b.maxX - c, b.midY + a, 1.5)
                } }
            }
            ctx.fill(thirds, with: .color(Color(white: 0.75)))
            ctx.fill(dots, with: .color(Color(white: 0.92)))
            ctx.fill(corner, with: .color(Theme.lit))
        }
    }
}

// MARK: - LED strip = menu

private struct EditBar: View {
    @ObservedObject var m: EditModel
    let width: CGFloat

    /// Place of every tool, in dots.
    private func spots() -> [(EditGroup, Int, Int)] {
        let all = EditGroup.allCases, cols = Int(width / EPix.q)
        let wide = EPix.w(m.group.rawValue) + 36
        let each = max(29, min(44, (cols - 4 - wide) / max(1, all.count - 1)))
        var x = 2
        return all.map { g in
            let w = g == m.group ? wide : each
            defer { x += w }
            return (g, x, w)
        }
    }

    var body: some View {
        let sp = spots(), cols = max(Int((width / EPix.q).rounded(.up)), (sp.last.map { $0.1 + $0.2 } ?? 0) + 4)
        let skin = ESkin(.black)
        ScrollViewReader { pr in
            ScrollView(.horizontal, showsIndicators: false) {
                Canvas { ctx, size in
                    var px = EPix(cols, 28, skin)
                    for (g, x, w) in sp {
                        if g == m.group {
                            px.pill(x, 2, w, 24)
                            px.icon(EIcon.of(g), x + 10, 9, EPix.none)
                            px.run = m.glitch
                            px.text(g.rawValue, x + 24, 10, EPix.none)
                            px.run = 0
                        } else {
                            let t = m.touched(g), c = x + w / 2
                            px.icon(EIcon.of(g), c - 4, 9, t ? EPix.on : EPix.mid)
                            if t { for k in -1...1 { px.set(c + k, 22, EPix.on) } }
                        }
                    }
                    px.draw(ctx)
                }
                .frame(width: CGFloat(cols) * EPix.q, height: 28 * EPix.q)
                .background(alignment: .topLeading) {
                    HStack(spacing: 0) { ForEach(sp, id: \.0) { s in Color.clear.frame(width: CGFloat(s.2) * EPix.q, height: 28 * EPix.q).id(s.0) } }.padding(.leading, 3)
                }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    let d = Int(p.x / EPix.q)
                    if let s = sp.first(where: { d >= $0.1 && d < $0.1 + $0.2 }) { m.open(s.0) }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: m.group) { _, g in withAnimation(.easeOut(duration: 0.2)) { pr.scrollTo(g, anchor: .center) } }
        }
        .frame(width: width, height: 28 * EPix.q)
        .background {
            ZStack {
                Capsule().fill(Color(white: 0.012))
                Canvas { ctx, s in
                    let c = Int(s.width / EPix.q)
                    if let g = DotGridCache.image(cols: c, rows: 28, shape: .rect, size: s, p: EPix.q, ox: 0, oy: 0) { ctx.draw(g, in: CGRect(origin: .zero, size: s)) }
                }
            }
        }
        .clipShape(Capsule())
        .background(Capsule().fill(Color.white.opacity(0.7)).offset(y: 1.5))
    }
}

// MARK: - OSMK • SAFELIGHT フォトエディットシステム

/// DYNAMIC intro: poured paint in dot matrix flows, runs out until black, then the small line "OSMK • SAFELIGHT …" locks.
/// About 3.3 s; tap skips.
struct EditIntro: View {
    var onDone: () -> Void
    static let fade = 0.45
    var body: some View {
        LiquidIntro(line: OSMKLine.safelight) { Sounds.shared.hush("open"); onDone() }
            .accessibilityLabel("OSMK Beware Safelight photo edit system")
    }
}

/// One line of tiny dots that runs and locks left → right: OSMK white, • red, the name grey, the Japanese dark grey.
enum OSMKLine {
    static let camera = Array("OSMK • OSUMIKA カメラシステム")
    static let safelight = Array("OSMK • BEWARE SAFELIGHT フォトエディットシステム")
    static let hinata = Array("OSMK • HINATA ひなたシステム")

    static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ e: Double, _ text: [Character], still: Bool) {
        let n = text.count
        let q: CGFloat = min(1.4, (size.width * 0.9) / CGFloat(n * 6))
        var px = EPix(n * 6, 9, ESkin(.black))
        let white = px.ink(Color(white: 0.96)), grey = px.ink(Color(white: 0.70)), dark = px.ink(Color(white: 0.49)), red = px.ink(Theme.red)
        let jp: Int = text.firstIndex(where: { ($0.unicodeScalars.first?.value ?? 0) > 0x2FFF }) ?? n
        let tick = Int(e / 0.042)
        for (i, ch) in text.enumerated() {
            let locked = still || ch == " " || e >= 0.12 + Double(i) * 0.012
            let v = Int(ch.unicodeScalars.first?.value ?? 0)
            let g = locked ? ch : Glitch.pool[abs(tick * 7 + i * 13 + v) % Glitch.pool.count]
            let own: UInt8 = i < 4 ? white : (i < jp ? grey : dark)
            px.text(String(g), i * 6, 1, locked && ch == "•" ? red : own)
        }
        let k = max(0, min(1, e / 0.5)), soft = k * k * (3 - 2 * k)
        let at = CGPoint(x: (size.width - CGFloat(px.cols) * q) / 2, y: (size.height - 9 * q) / 2)
        var glow = ctx
        glow.opacity = soft * 0.45
        glow.addFilter(.blur(radius: 5))
        px.draw(glow, at: at, pitch: q)
        var c = ctx
        c.opacity = soft
        px.draw(c, at: at, pitch: q)
    }
}
