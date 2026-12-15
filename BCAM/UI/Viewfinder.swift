import SwiftUI

struct Viewfinder: View {
    @ObservedObject var cam: CameraModel
    @State private var pinchBase: CGFloat?

    var body: some View {
        GeometryReader { g in
            let ratio = cam.renderer.ratio
            let fit = PreviewRenderer.fitRect(in: g.size, ratio: ratio)
            ZStack(alignment: .topLeading) {
                PreviewView(renderer: cam.renderer, paused: cam.cameraResting)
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
                    FocusMark(color: cam.afLocked ? Theme.accent : Theme.lit)
                        .frame(width: 30, height: 30)
                        .position(x: fit.width * (cam.afTarget?.x ?? 0.5), y: fit.height * (cam.afTarget?.y ?? 0.5))
                        .animation(.easeOut(duration: 0.15), value: cam.afTarget)
                }
                .frame(width: fit.width, height: fit.height)
                .offset(x: fit.minX, y: fit.minY)
                .allowsHitTesting(false)

                FlashOverlay(tick: cam.flashTick)

                if cam.menuOpen { QuickMenuOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.gripSetupOpen { GripSetupOverlay(cam: cam).scaleEffect(min(1, g.size.width / 460)).frame(width: g.size.width, height: g.size.height) }
                if cam.settingsOpen { SettingsGridOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.galleryOpen { GalleryOverlay(cam: cam).frame(width: g.size.width, height: g.size.height) }
                if cam.optionMode != nil { OptionPage(cam: cam).frame(width: g.size.width, height: g.size.height) }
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
                    Text("ALLOW CAMERA IN SETTINGS › B•CAM")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.black, lineWidth: 2))
            .shadow(color: .white.opacity(0.35), radius: 0, x: 0, y: 1)
        }
    }
}

/// Focus point: a dot-matrix "+" (7×7 dots). Sits where the camera focuses; red while focus is locked.
struct FocusMark: View {
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            let n = 7, pitch = min(size.width, size.height) / CGFloat(n), d = pitch * 0.76
            var p = Path()
            for i in 0..<n {
                for (x, y) in [(i, n / 2), (n / 2, i)] {
                    p.addEllipse(in: CGRect(x: (CGFloat(x) + 0.5) * pitch - d / 2, y: (CGFloat(y) + 0.5) * pitch - d / 2, width: d, height: d))
                }
            }
            ctx.fill(p, with: .color(color))
        }
        .shadow(color: .black.opacity(0.6), radius: 1.5)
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
            ctx.stroke(p, with: .color(Theme.lit.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.01, 6]))
        }
    }
}

/// Field of red squares that hunts and locks around the tapped point.
struct AFOverlay: View {
    var target: CGPoint?
    var stamp: Date
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: Date().timeIntervalSince(stamp) > 1.6)) { tl in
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
            Text(["TURN", "FN + TURN", "HALF PRESS + TURN"][cam.gripSetupLayer]).opacity(0.6)
            Text("DIAL  ASSIGN").opacity(0.6)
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
