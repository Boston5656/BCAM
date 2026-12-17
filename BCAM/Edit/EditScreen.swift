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
        let land = s.width > s.height
        let barH: CGFloat = 42
        let left: CGFloat = land ? max(56, s.width * 0.066) : 10
        let bottom: CGFloat = land ? 8 : 48                         // upright: clear of the home bar and easy for the thumb
        let right: CGFloat = land ? 20 : 10                         // room for the thumb next to the edge of the phone
        let bar = CGRect(x: left, y: s.height - bottom - barH, width: s.width - left - right, height: barH)
        let screen = CGRect(x: left, y: 10, width: bar.width, height: bar.minY - 8 - 10)
        return ZStack(alignment: .topLeading) {
            EditStage(m: m, size: screen.size, land: land)
                .frame(width: screen.width, height: screen.height)
                .background(m.ground.color)
                .clipShape(RoundedRectangle(cornerRadius: land ? 24 : 38, style: .continuous))
                .background(RoundedRectangle(cornerRadius: land ? 24 : 38, style: .continuous).fill(Color.white.opacity(0.55)).offset(y: 1.5))
                .offset(x: screen.minX, y: screen.minY)
            EditBar(m: m, width: bar.width)
                .frame(width: bar.width, height: bar.height)
                .offset(x: bar.minX, y: bar.minY)
        }
        .frame(width: s.width, height: s.height, alignment: .topLeading)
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
            let w: CGFloat = curve ? min(370, W * 0.48) : 262
            panel = CGRect(x: W - 20 - w, y: 14, width: w, height: H - 22)
        } else {
            let h: CGFloat = curve ? min(376, H * 0.5) : 174
            panel = CGRect(x: 17, y: H - 12 - h, width: W - 34, height: h)
        }
        let photo: CGRect
        if land { photo = CGRect(x: 76, y: 7, width: (showPanel ? panel.minX - 12 : W - 12) - 76, height: H - 14) }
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
            ? [0, 1, 2, 3, 4].map { CGPoint(x: 17, y: 8 + CGFloat($0) * (H - 112) / 4.2) }
            : [8, 62, 108, W * 0.45, W * 0.45 + 52].map { CGPoint(x: $0, y: 42) }
        return ZStack(alignment: .topLeading) {
            EditKey(icon: EIcon.x, dim: false, skin: ESkin(m.ground), label: "Close") { m.close() }.offset(x: at[0].x, y: at[0].y)
            EditKey(icon: EIcon.undo, dim: u, skin: ESkin(m.ground), label: "Undo") { m.undo() }.offset(x: at[1].x, y: at[1].y)
            EditKey(icon: EIcon.redo, dim: r, skin: ESkin(m.ground), label: "Redo") { m.redo() }.offset(x: at[2].x, y: at[2].y)
            GroundKey(m: m).offset(x: at[3].x, y: at[3].y)
            CompareKey(m: m, land: land)
                .offset(x: at[4].x, y: at[4].y)
            SaveKey(skin: ESkin(m.ground)) { if m.ready { m.page = .save; m.hidden = false; m.runGlitch(); m.refresh() } }
                .offset(x: land ? 5 : W - 83, y: land ? H - 52 : 42)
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
            px.draw(ctx, at: CGPoint(x: (s.width - 13.5) / 2, y: (s.height - 13.5) / 2))
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($down) { _, s, _ in s = true }
            .onEnded { v in if hold == nil, CGRect(x: -12, y: -12, width: 68, height: 68).contains(v.location) { Haptics.tap(); action() } })
        .onChange(of: down) { _, d in hold?(d); if d, hold != nil { Haptics.tick(); Sounds.shared.play(.key) } }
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
            px.draw(ctx, at: CGPoint(x: (s.width - 13.5) / 2, y: (s.height - 13.5) / 2))
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle().inset(by: -6))
        .gesture(DragGesture(minimumDistance: 0)
            .updating($touching) { _, s, _ in s = true }
            .onChanged { v in
                if downAt == nil {
                    downAt = Date(); swiped = false; wasOn = m.comparing
                    if !m.split, m.before != nil { m.comparing = true; Haptics.tick(); Sounds.shared.play(.key) }
                }
                if !swiped, hypot(v.translation.width, v.translation.height) > 20 { swiped = true; m.toggleSplit() }
            }
            .onEnded { _ in
                let held = Date().timeIntervalSince(downAt ?? Date())
                downAt = nil
                if swiped { return }
                if m.split { m.toggleSplit() } else if wasOn || held > 0.35 { m.comparing = false }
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
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .onTapGesture { m.ground = EditGround(rawValue: (m.ground.rawValue + 1) % 4) ?? .black; Haptics.tick(); Sounds.shared.play(.key) }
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
            px.draw(ctx, at: CGPoint(x: (s.width - CGFloat(w) * EPix.q) / 2, y: (s.height - 22.5) / 2))
        }
        .frame(width: 68, height: 44)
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
    @State private var grab: (EditRecipe, Bool)? = nil          // recipe when the finger came down · by a corner?
    @State private var size0: Double? = nil
    @GestureState private var touching = false
    @State private var press = 0                                // finger down, not moved yet
    @State private var pressed = false

    private struct Fit { var w: CGFloat, h: CGFloat, mx: CGFloat, my: CGFloat }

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
                    let f = fit(shown, size, z)
                    pane(shown, size, z, crop: crop, tag: was ? "BEFORE" : nil)
                        .contentShape(Rectangle())
                        .gesture(crop ? nil : look(f.mx, f.my))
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
            .overlay(alignment: .topLeading) { if let tag { PhotoTag(text: tag).offset(x: x, y: y) } }
    }

    private func letGo() {
        press += 1; pressed = false
        m.peek(false)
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
                m.comparing = false
                withAnimation(.easeOut(duration: 0.18)) { if zoom > 1 { zoom = 1; pan = .zero } else { zoom = 2.5 } }
                pan0 = .zero
            })
    }

    /// Drag the frame, pull a corner or pinch to change its size.
    private func frameDrag(_ s: CGSize) -> some Gesture {
        let ox = (size.width - s.width) / 2, oy = (size.height - s.height) / 2
        return DragGesture(minimumDistance: 3)
            .onChanged { v in
                guard size0 == nil else { return }
                if grab == nil {
                    m.checkpoint()
                    let f = m.recipe.frame(in: s), x = v.startLocation.x - ox, y = v.startLocation.y - oy
                    let corner = min(abs(x - f.minX), abs(x - f.maxX)) < 32 && min(abs(y - f.minY), abs(y - f.maxY)) < 32
                    grab = (m.recipe, corner)
                }
                guard let (r0, corner) = grab else { return }
                let f = r0.frame(in: s)
                m.change { r in
                    if corner {
                        let a = hypot(v.startLocation.x - ox - f.midX, v.startLocation.y - oy - f.midY), b = hypot(v.location.x - ox - f.midX, v.location.y - oy - f.midY)
                        r.size = max(0.2, min(1, r0.size * Double(b / max(1, a))))
                        r.cx = Double(f.midX / s.width); r.cy = Double(f.midY / s.height)
                    } else {
                        let x = f.midX + v.translation.width, y = f.midY + v.translation.height
                        r.cx = Double(max(f.width / 2, min(s.width - f.width / 2, x)) / s.width)
                        r.cy = Double(max(f.height / 2, min(s.height - f.height / 2, y)) / s.height)
                    }
                }
            }
            .onEnded { _ in grab = nil }
            .simultaneously(with: MagnificationGesture()
                .onChanged { v in
                    if size0 == nil { if grab == nil { m.checkpoint() }; size0 = m.recipe.size }
                    m.change { $0.size = max(0.2, min(1, (size0 ?? 1) * Double(v))) }
                }
                .onEnded { _ in size0 = nil; grab = nil })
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
                .frame(width: CGFloat(cols) * EPix.q, height: 42)
                .background(alignment: .topLeading) {
                    HStack(spacing: 0) { ForEach(sp, id: \.0) { s in Color.clear.frame(width: CGFloat(s.2) * EPix.q, height: 42).id(s.0) } }.padding(.leading, 3)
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
        .frame(width: width, height: 42)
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

// MARK: - B•CAM - SAFELIGHT MODE セーフライト

/// Tiny dots in the middle of pure black; letters run and lock left → right, one blink, gone. Tap skips.
struct EditIntro: View {
    var onDone: () -> Void
    @State private var start = Date()
    private static let text = Array("B•CAM - SAFELIGHT MODE セーフライト")
    private static let end = 1.28
    private let still = UIAccessibility.isReduceMotionEnabled

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in draw(ctx, size, still ? 1.0 : tl.date.timeIntervalSince(start)) }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { Sounds.shared.stop(.open); onDone() }
        .task {
            try? await Task.sleep(nanoseconds: UInt64((still ? 0.8 : Self.end - 0.17) * 1_000_000_000))
            if !Task.isCancelled { onDone() }
        }
        .accessibilityLabel("B•CAM Safelight mode")
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ e: Double) {
        let q: CGFloat = 1.4, n = Self.text.count
        var px = EPix(n * 6, 9, ESkin(.black))
        let white = px.ink(Color(white: 0.96)), grey = px.ink(Color(white: 0.70)), dark = px.ink(Color(white: 0.49)), run = px.ink(Color(white: 0.85)),
            red = px.ink(Theme.red), off = px.ink(Color(white: 0.22))
        let blink = e > 0.92 && e < 1.01 && Int((e - 0.92) / 0.045) % 2 == 0
        let tick = Int(e / 0.034)
        for (i, ch) in Self.text.enumerated() {
            let at = Double(i) * 0.005
            if e < at { continue }
            let locked = still || ch == " " || e >= 0.22 + Double(i) * 0.019
            let v = Int(ch.unicodeScalars.first?.value ?? 0)
            let g = locked ? ch : Glitch.pool[abs(tick * 7 + i * 13 + v) % Glitch.pool.count]
            let ink: UInt8 = !locked ? run : (ch == "•" ? red : (blink ? off : (i < 5 ? white : (i < 23 ? grey : dark))))
            px.text(String(g), i * 6, 1, ink)
        }
        px.draw(ctx, at: CGPoint(x: (size.width - CGFloat(px.cols) * q) / 2, y: (size.height - 9 * q) / 2), pitch: q)
    }
}
