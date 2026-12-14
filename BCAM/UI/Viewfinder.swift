import SwiftUI

struct Viewfinder: View {
    @ObservedObject var cam: CameraModel
    @State private var pinchBase: CGFloat?

    var body: some View {
        GeometryReader { g in
            let ratio = cam.renderer.ratio
            let fit = PreviewRenderer.fitRect(in: g.size, ratio: ratio)
            ZStack(alignment: .topLeading) {
                PreviewView(renderer: cam.renderer)
                    .opacity(cam.galleryOpen ? 0 : 1)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { v in
                        guard fit.contains(v.location) else { return }
                        cam.tapFocus(CGPoint(x: (v.location.x - fit.minX) / fit.width,
                                             y: (v.location.y - fit.minY) / fit.height))
                    })
                    .simultaneousGesture(MagnificationGesture()
                        .onChanged { v in
                            if pinchBase == nil { pinchBase = cam.zoom }
                            cam.pinchZoom(base: pinchBase ?? cam.zoom, scale: v)
                        }
                        .onEnded { _ in pinchBase = nil })
                    .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                        let h = v.translation.height, w = v.translation.width
                        if abs(h) > 60 && abs(h) > abs(w) * 1.5 { cam.toggleFront() }
                    })

                Group {
                    GridOverlay(kind: CameraModel.grids[cam.gridIdx])
                    AFOverlay(target: cam.afTarget, stamp: cam.afStamp)
                    hud(size: fit.size)
                }
                .frame(width: fit.width, height: fit.height)
                .offset(x: fit.minX, y: fit.minY)
                .allowsHitTesting(false)

                FlashOverlay(tick: cam.flashTick)

                if cam.menuOpen { MenuOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.gripSetupOpen { GripSetupOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.settingsOpen { SettingsGridOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.galleryOpen { GalleryOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.optionMode != nil { OptionMenuOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.isRecording {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        HStack(spacing: 6) {
                            Circle().fill(Theme.accent).frame(width: 9, height: 9)
                            Text("REC " + cam.recordingTime)
                        }
                        .font(Theme.dot(15)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.black.opacity(0.6)).clipShape(Capsule())
                    }
                    .frame(width: g.size.width, height: g.size.height, alignment: .top)
                    .padding(.top, 10)
                    .allowsHitTesting(false)
                }
                if !cam.toast.isEmpty {
                    Text(cam.toast)
                        .font(Theme.dot(12))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.black.opacity(0.8)).clipShape(Capsule())
                        .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                        .padding(.bottom, 14)
                        .allowsHitTesting(false)
                }

                if cam.showPlayback {
                    ZStack {
                        Color.black
                        if let img = cam.lastPhoto {
                            Image(uiImage: img).resizable().scaledToFit()
                        } else {
                            Text("NO PHOTO").font(Theme.dot(14)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    .onTapGesture { cam.showPlayback = false }
                }

                if !cam.authorized {
                    Text("เปิดสิทธิ์กล้องใน Settings › B•CAM")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.black, lineWidth: 2))
            .shadow(color: .white.opacity(0.35), radius: 0, x: 0, y: 1)
        }
    }

    // MARK: HUD
    private func hud(size: CGSize) -> some View {
        let fs = max(8, size.height * 0.045)
        let font = Theme.dot(fs)
        let pad = size.height * 0.07
        let ev = CameraModel.evValues[cam.evIdx]
        let meter = cam.isoIdx > 0 && cam.shIdx > 0 ? cam.meterOffset : ev
        return ZStack {
            Brackets().stroke(Color.white.opacity(0.9), lineWidth: 1.2)
            VStack(spacing: 0) {
                HStack {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.accent).frame(width: fs * 0.55, height: fs * 0.55)
                        Text(cam.label("LOOK"))
                    }
                    Spacer()
                    Text(String(format: "%04d", cam.shots))
                    Spacer()
                    HStack(spacing: 4) {
                        Text("ISO").foregroundStyle(.black).padding(.horizontal, 3).background(Color.white)
                        Text("\(CameraModel.safeInt(cam.liveISO))")
                    }
                }
                .padding(.horizontal, pad * 1.4).padding(.top, pad)
                Spacer()
                HStack(alignment: .bottom) {
                    Image(systemName: "battery.75percent").font(.system(size: fs * 1.1))
                    Spacer()
                    EVScale(value: meter).frame(width: size.width * 0.32, height: fs * 2.2)
                    Spacer()
                    Text(String(format: "F%.1f ", cam.aperture.isFinite ? cam.aperture : 0) + cam.shutterDisplay)
                }
                .padding(.horizontal, pad * 1.4).padding(.bottom, pad)
            }
            VStack(alignment: .leading, spacing: fs * 0.8) {
                Text("AF-C")
                Text(cam.label("WB")).foregroundStyle(cam.currentMode == "WB" ? Theme.accent : .white)
                Text(cam.label("RATIO"))
                Text(cam.label("FILE") + " " + cam.label("MP"))
                Text(cam.label("LENS") == "FRONT" ? "FRONT " + cam.zoomDisplay : cam.zoomDisplay)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, pad * 1.4)
        }
        .font(font)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 1.5)
    }
}

struct Brackets: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let i = min(r.width, r.height) * 0.03, l = min(r.width, r.height) * 0.1
        p.addRect(r.insetBy(dx: i, dy: i))
        let c = CGPoint(x: r.midX, y: r.midY)
        p.move(to: CGPoint(x: c.x - 10, y: c.y)); p.addLine(to: CGPoint(x: c.x + 10, y: c.y))
        p.move(to: CGPoint(x: c.x, y: c.y - 10)); p.addLine(to: CGPoint(x: c.x, y: c.y + 10))
        p.addEllipse(in: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
        let j = i * 3.5
        p.move(to: CGPoint(x: r.minX + j, y: r.minY + j + l)); p.addLine(to: CGPoint(x: r.minX + j, y: r.minY + j)); p.addLine(to: CGPoint(x: r.minX + j + l, y: r.minY + j))
        p.move(to: CGPoint(x: r.maxX - j, y: r.minY + j + l)); p.addLine(to: CGPoint(x: r.maxX - j, y: r.minY + j)); p.addLine(to: CGPoint(x: r.maxX - j - l, y: r.minY + j))
        p.move(to: CGPoint(x: r.minX + j, y: r.maxY - j - l)); p.addLine(to: CGPoint(x: r.minX + j, y: r.maxY - j)); p.addLine(to: CGPoint(x: r.minX + j + l, y: r.maxY - j))
        p.move(to: CGPoint(x: r.maxX - j, y: r.maxY - j - l)); p.addLine(to: CGPoint(x: r.maxX - j, y: r.maxY - j)); p.addLine(to: CGPoint(x: r.maxX - j - l, y: r.maxY - j))
        return p
    }
}

struct EVScale: View {
    var value: Float
    var body: some View {
        Canvas { ctx, size in
            let n = 19
            let y0 = size.height * 0.15, y1 = size.height * 0.6
            for k in 0..<n {
                let x = size.width * (0.08 + 0.84 * CGFloat(k) / CGFloat(n - 1))
                let major = k % 3 == 0
                var p = Path()
                p.move(to: CGPoint(x: x, y: major ? y0 : (y0 + y1) / 2))
                p.addLine(to: CGPoint(x: x, y: y1))
                ctx.stroke(p, with: .color(.white), lineWidth: major ? 1.4 : 1)
            }
            let v = CGFloat(value.isFinite ? max(-3, min(3, value)) : 0)
            let x = size.width * (0.5 + 0.42 * v / 3)
            var t = Path()
            t.move(to: CGPoint(x: x, y: y1 + 3))
            t.addLine(to: CGPoint(x: x - 5, y: size.height))
            t.addLine(to: CGPoint(x: x + 5, y: size.height))
            t.closeSubpath()
            ctx.fill(t, with: .color(abs(v) > 0.05 ? Theme.accent : .white))
        }
    }
}

struct GridOverlay: View {
    var kind: String
    var body: some View {
        Canvas { ctx, s in
            let W = s.width, H = s.height
            var p = Path()
            func line(_ a: CGPoint, _ b: CGPoint) { p.move(to: a); p.addLine(to: b) }
            func v(_ f: CGFloat) { line(CGPoint(x: W * f, y: 0), CGPoint(x: W * f, y: H)) }
            func h(_ f: CGFloat) { line(CGPoint(x: 0, y: H * f), CGPoint(x: W, y: H * f)) }
            switch kind {
            case "3×3": [1.0 / 3, 2.0 / 3].forEach { v($0); h($0) }
            case "4×4": [0.25, 0.5, 0.75].forEach { v($0); h($0) }
            case "PHI": [0.382, 0.618].forEach { v($0); h($0) }
            case "DIAG": line(.zero, CGPoint(x: W, y: H)); line(CGPoint(x: W, y: 0), CGPoint(x: 0, y: H)); [1.0 / 3, 2.0 / 3].forEach { v($0); h($0) }
            case "CROSS": v(0.5); h(0.5)
            case "SPIRAL", "SPIRAL R":
                // golden spiral (Fibonacci squares + quarter arcs), drawn in a 1.618×1 box stretched to the frame
                let flip = kind == "SPIRAL R"
                let phi = 1.6180339887
                func P(_ x: Double, _ y: Double) -> CGPoint {
                    let nx = x / phi
                    return CGPoint(x: (flip ? 1 - nx : nx) * W, y: y * H)
                }
                var x = 0.0, y = 0.0, w = phi, hh = 1.0
                for k in 0..<9 {
                    var c = (0.0, 0.0), r = 0.0, a0 = 0.0
                    switch k % 4 {
                    case 0: r = hh; c = (x + hh, y + hh); a0 = .pi
                        line(P(x + hh, y), P(x + hh, y + hh)); x += hh; w -= hh
                    case 1: r = w; c = (x, y + w); a0 = 1.5 * .pi
                        line(P(x, y + w), P(x + w, y + w)); y += w; hh -= w
                    case 2: r = hh; c = (x + w - hh, y); a0 = 0
                        line(P(x + w - hh, y), P(x + w - hh, y + hh)); w -= hh
                    default: r = w; c = (x + w, y + hh - w); a0 = 0.5 * .pi
                        line(P(x, y + hh - w), P(x + w, y + hh - w)); hh -= w
                    }
                    var arc = Path()
                    for i in 0...16 {
                        let t = a0 + Double(i) / 16 * 0.5 * .pi
                        let pt = P(c.0 + r * cos(t), c.1 + r * sin(t))
                        if i == 0 { arc.move(to: pt) } else { arc.addLine(to: pt) }
                    }
                    p.addPath(arc)
                }
            default: break
            }
            ctx.stroke(p, with: .color(.white.opacity(0.45)), lineWidth: 1)
        }
    }
}

/// Field of red squares that hunts and locks around the tapped point.
struct AFOverlay: View {
    var target: CGPoint?
    var stamp: Date
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: Date().timeIntervalSince(stamp) > 1.6)) { tl in
            Canvas { ctx, s in
                guard let t = target else { return }
                let e = tl.date.timeIntervalSince(stamp)
                guard e < 1.5 else { return }
                let cols = 20, rows = 9
                let cw = s.width / CGFloat(cols + 1), rh = s.height / CGFloat(rows + 1)
                let sq = min(cw, rh) * 0.45
                let tx = t.x * s.width, ty = t.y * s.height
                let spread = max(0.12, 1 - e * 1.8) * s.width * 0.5
                var hunt = Path(), lock = Path()
                for r in 0..<rows {
                    for c in 0..<cols {
                        let x = cw * CGFloat(c + 1), y = rh * CGFloat(r + 1)
                        let d = hypot(x - tx, (y - ty) * 1.3)
                        let rect = CGRect(x: x - sq / 2, y: y - sq / 2, width: sq, height: sq)
                        if e < 0.5 {
                            if d < spread && Double.random(in: 0...1) < 0.35 { hunt.addRect(rect) }
                        } else if d < s.width * 0.09 {
                            lock.addRect(rect)
                        }
                    }
                }
                ctx.stroke(hunt, with: .color(Theme.accent.opacity(0.85)), lineWidth: 1.4)
                let pulse = 0.75 + 0.25 * sin(e * 11)
                ctx.fill(lock, with: .color(Theme.accent.opacity(0.18)))
                ctx.stroke(lock, with: .color(Theme.accent.opacity(pulse)), lineWidth: 1.6)
            }
        }
    }
}

struct FlashOverlay: View {
    var tick: Int
    @State private var on = false
    var body: some View {
        Color.white.opacity(on ? 0.85 : 0)
            .allowsHitTesting(false)
            .onChange(of: tick) {
                on = true
                withAnimation(.easeOut(duration: 0.35)) { on = false }
            }
    }
}

struct MenuOverlay: View {
    @ObservedObject var cam: CameraModel
    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                ForEach(Array(CameraModel.modes.enumerated()), id: \.offset) { i, m in
                    HStack {
                        Text(m)
                        Spacer()
                        Text(cam.label(m))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 3)
                    .background(i == cam.mode ? Theme.accent : Color.clear)
                    .contentShape(Rectangle())
                    .id(i)
                    .onTapGesture { cam.mode = i; cam.openOptions(m) }
                }
                }
                }
                .onAppear { proxy.scrollTo(cam.mode, anchor: .center) }
                .onChange(of: cam.mode) { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(cam.mode, anchor: .center) } }
                }
                .frame(maxHeight: 190)
                ForEach(["SETTINGS", "GALLERY", "GRIP SETUP"], id: \.self) { item in
                    HStack {
                        Text(item)
                        Spacer()
                        Text("›")
                    }
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .overlay(Rectangle().frame(height: 1).foregroundStyle(Color.white.opacity(0.25)), alignment: .top)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        cam.menuOpen = false
                        switch item {
                        case "SETTINGS": cam.openSettings()
                        case "GALLERY": cam.openGallery()
                        default: cam.gripSetupOpen = true; Haptics.tap()
                        }
                    }
                }
            }
            .font(Theme.dot(12))
            .foregroundStyle(.white)
            .padding(.vertical, 8)
            .frame(width: 230)
            .background(Color(white: 0.04).opacity(0.86))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.25)))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .padding(.trailing, 14)
        }
    }
}

/// Assign what each Retro Bar control does. Turn a knob while this is open to test it.
struct GripSetupOverlay: View {
    @ObservedObject var cam: CameraModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GRIP SETUP").bold()
                ForEach(0..<3, id: \.self) { l in
                    Text(["NORMAL", "FN HOLD", "HALF"][l])
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(cam.gripSetupLayer == l ? Theme.accent : Color.white.opacity(0.12))
                        .clipShape(Capsule())
                        .onTapGesture { cam.gripSetupLayer = l; Haptics.tick() }
                }
                Spacer()
                Text("DONE")
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Theme.accent).clipShape(Capsule())
                    .onTapGesture { cam.gripSetupOpen = false; Haptics.tap() }
            }
            ForEach(0..<3, id: \.self) { i in
                HStack(spacing: 8) {
                    Text(CameraModel.gripControls[i]).frame(width: 96, alignment: .leading)
                    Text("◀").frame(width: 34, height: 30).background(Color.white.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 5))
                        .onTapGesture { cam.cycleGrip(i, -1) }
                    Text(cam.gripTargetName(i)).frame(width: 78)
                    Text("▶").frame(width: 34, height: 30).background(Color.white.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 5))
                        .onTapGesture { cam.cycleGrip(i, 1) }
                    Text(cam.gripRev[i] ? "REVERSE" : "NORMAL")
                        .frame(width: 78, height: 30)
                        .background(cam.gripRev[i] ? Theme.accent : Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .onTapGesture { cam.toggleGripReverse(i) }
                }
            }
            Text(["หมุนเฉยๆ", "กดปุ่ม FN ค้าง + หมุน", "กดชัตเตอร์ครึ่ง แล้วหมุนภายใน 3 วิ"][cam.gripSetupLayer] + "  ·  กดปุ่มกลางค้าง 1 วิ = SETTINGS").opacity(0.6)
            Text("DIAL = ปรับหัวข้อที่เลือกอยู่บนจอ  ·  ลองหมุน knob ได้เลย").opacity(0.6)
            Text(cam.gripEcho.isEmpty ? (cam.gripConnectedHint) : cam.gripEcho)
                .foregroundStyle(Theme.accent)
        }
        .font(Theme.dot(12))
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 440)
        .background(Color(white: 0.04).opacity(0.9))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.25)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Sub-menu: every value of one setting. Dial / knob moves, ● or tap picks, centre key backs out.
/// In LOOK, ••• (or the star) toggles ★ favourite.
struct OptionMenuOverlay: View {
    @ObservedObject var cam: CameraModel

    var body: some View {
        let m = cam.optionMode ?? ""
        let items = cam.optionList(m)
        let current = cam.currentOption(m)
        HStack {
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    DotText(segments: [DotSegment(text: CameraModel.tileTitles[m] ?? m)], rows: 9).frame(width: 150, height: 18)
                    Spacer()
                    Text("✕").font(Theme.dot(14)).foregroundStyle(.white)
                        .frame(width: 30, height: 26).contentShape(Rectangle())
                        .onTapGesture { cam.closeOptions() }
                }
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.offset) { i, label in
                                HStack(spacing: 6) {
                                    Text(i == current ? "●" : " ").foregroundStyle(Theme.accent)
                                    Text(label)
                                    Spacer()
                                    if m == "LOOK" && i > 0 {
                                        Text(label.hasPrefix("★") ? "★" : "☆")
                                            .foregroundStyle(label.hasPrefix("★") ? Color.yellow : Color(white: 0.5))
                                            .frame(width: 30).contentShape(Rectangle())
                                            .onTapGesture { cam.toggleFavorite(orderIndex: i) }
                                    }
                                }
                                .font(Theme.dot(13))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(i == cam.optionSel ? Theme.accent.opacity(0.85) : Color.clear)
                                .contentShape(Rectangle())
                                .id(i)
                                .onTapGesture { cam.optionSel = i; cam.commitOption() }
                            }
                        }
                    }
                    .onAppear { proxy.scrollTo(cam.optionSel, anchor: .center) }
                    .onChange(of: cam.optionSel) { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(cam.optionSel, anchor: .center) } }
                }
                Text(m == "LOOK" ? "DIAL = เลื่อน · ● = เลือก · ••• = ★ · กดกลาง = ออก" : "DIAL = เลื่อน · ● = เลือก · กดกลาง = ออก")
                    .font(.system(size: 9)).foregroundStyle(Color(white: 0.5))
            }
            .padding(10)
            .frame(width: 260)
            .background(Color(white: 0.04).opacity(0.92))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.25)))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.vertical, 8).padding(.trailing, 10)
        }
    }
}
