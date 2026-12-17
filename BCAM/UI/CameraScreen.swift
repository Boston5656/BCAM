import SwiftUI
import UniformTypeIdentifiers

struct CameraScreen: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var grip: RetroBar

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            let pad = H * 0.05
            let leftPad = W * 0.07          // clear of the Dynamic Island
            let barH = H * 0.095, gapV = H * 0.025
            let vfH = H - pad * 2 - barH - gapV
            let vfW = vfH * 16 / 9
            let gapH = W * 0.03
            let rw = max(120, W - leftPad - vfW - gapH - pad * 0.6)

            ZStack {
                BodyBackground()
                HStack(alignment: .top, spacing: gapH) {
                    VStack(spacing: gapV) {
                        Viewfinder(cam: cam).frame(width: vfW, height: vfH)
                            .overlay { if cam.lensCaseOpen { LensCaseView(cam: cam) } }
                        BottomStrip(cam: cam).frame(width: vfW, height: barH)
                    }
                    rightPanel(width: rw, height: vfH + barH + gapV)
                }
                .padding(.leading, leftPad)
                .padding(.top, pad)
                .frame(width: W, height: H, alignment: .topLeading)
                RestKey(cam: cam, screen: CGSize(width: W, height: H)).frame(width: 44, height: 44).position(x: leftPad / 2, y: H * 0.745)       // under the Dynamic Island
            }
        }
        .ignoresSafeArea()
        .alert(cam.promptKind == "NAME" ? "LED NAME" : "— KEY TEXT", isPresented: Binding(
            get: { cam.promptKind != nil }, set: { if !$0 { cam.promptKind = nil } })) {
            TextField("", text: $cam.promptText)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("OK") { cam.commitPrompt() }
            Button("CANCEL", role: .cancel) { cam.promptKind = nil }
        } message: {
            Text("A–Z  0–9  - . : / + #  ·  katakana")
        }
        .fileImporter(isPresented: $cam.importerOpen, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { cam.importLUTs(urls) }
        }
    }

    private func rightPanel(width rw: CGFloat, height ph: CGFloat) -> some View {
        let topH = min(ph * 0.13, rw * 0.7 / 3.4)
        let key = min(rw * 0.2, ph * 0.13)
        let gap = rw * 0.035
        let stripW = key * 0.62
        let dial = min(rw - key - stripW - gap * 2, ph * 0.36)
        let infoH = ph * 0.27
        return VStack(spacing: 0) {
            // FN + top display
            HStack(spacing: rw * 0.04) {
                ScreenKey(cols: 17, rows: 17, onDown: { cam.fnDown() }, action: { cam.fnUp() }) { px, _ in
                    px.center7("FN", 5, cam.fnHeld ? Theme.accent : Theme.lit)
                }
                .frame(width: topH * 0.92, height: topH * 0.92)
                Group {
                    if cam.isRecording {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                            DotPanel(segments: [DotSegment(text: Meter.shared.dbText, accent: true)])
                        }
                    } else {
                        GlitchPanel(key: "top", accent: { true }, text: { cam.topDisplay })
                            .contentShape(Rectangle())
                            // swipe sideways = shooting program P · S · M
                            .gesture(DragGesture(minimumDistance: 14).onEnded { v in
                                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                                cam.cycleProgram(v.translation.width < 0 ? 1 : -1)
                            })
                    }
                }
                .frame(height: topH)
            }
            .frame(width: rw)
            Spacer(minLength: ph * 0.03)
            HStack(alignment: .top, spacing: gap) {
                // keys stacked under FN: shutter · PHOTO/VIDEO · play
                VStack(spacing: key * 0.22) {
                    ScreenKey(live: cam.isRecording, fps: 12, action: { cam.shoot() }) { px, d in
                        if cam.videoMode {
                            let on = !cam.isRecording || Int(d.timeIntervalSinceReferenceDate / 0.32) % 2 == 0
                            for y in 5...15 { for x in 5...15 {
                                if on { px.set(x, y, Theme.red) }
                                else if x == 5 || x == 15 || y == 5 || y == 15 { px.set(x, y, Color(red: 0.35, green: 0.1, blue: 0.09)) }
                            } }
                        } else {
                            for y in 0..<21 { for x in 0..<21 where pow(Double(x) - 10, 2) + pow(Double(y) - 10, 2) <= 44 { px.set(x, y, Theme.red) } }
                        }
                    }
                    .frame(width: key, height: key)
                    ScreenKey(live: cam.modeAnimAt != nil, action: { cam.modeKey() }) { px, d in
                        if let a = cam.modeAnimAt {
                            let e = d.timeIntervalSince(a) * 1000
                            if cam.trioMode { if Int(e / 170) % 2 == 0 { px.text3x("TRIO", 3, 8, Theme.accent) } }
                            else if cam.stereoMode { if Int(e / 170) % 2 == 0 { if cam.stereoCam { px.text3x("3DCAM", 1, 8, Theme.accent) } else { px.center7("3D", 7, Theme.accent) } } }
                            else if cam.videoMode { px.text3("VIDEO", Int(e / 22) - 19, 8, Theme.accent) }
                            else if Int(e / 170) % 2 == 0 { px.text3("PHOTO", 1, 8, Theme.lit) }
                        } else if cam.trioMode { px.text3x("TRIO", 3, 8, Theme.lit) }
                        else if cam.stereoMode { if cam.stereoCam { px.text3x("3DCAM", 1, 8, Theme.lit) } else { px.center7("3D", 7, Theme.lit) } }
                        else if cam.videoMode { px.bitmap(DotIcons.video, 4, 6, Theme.lit) }
                        else { px.bitmap(DotIcons.photo, 4, 5, Theme.lit) }
                    }
                    .frame(width: key, height: key)
                    ScreenKey(action: { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } }) { px, _ in
                        px.bitmap(DotIcons.play, 8, 7, cam.galleryOpen ? Theme.accent : Theme.lit)
                    }
                    .frame(width: key, height: key)
                }
                VStack(alignment: .trailing, spacing: ph * 0.012) {
                    HStack(alignment: .center, spacing: gap) {
                        ScrollStrip(live: { Date() < cam.stripUntil }, onStep: { cam.stripStep($0) })
                            .frame(width: stripW, height: dial * 0.94)
                        Dial(fraction: cam.dialFraction, recording: cam.isRecording,
                             onStep: { cam.step($0) }, onCenterDown: { cam.centerDown() }, onCenter: { cam.centerUp() })
                            .frame(width: dial, height: dial)
                    }
                    HStack(spacing: 6) {
                        Text("DIAL · \(cam.dialLabel)")
                        Circle().fill(grip.connected ? Theme.accent : Theme.metal(0.6)).frame(width: 5, height: 5)
                    }
                    .font(Theme.dot(max(8, ph * 0.028)))
                    .tracking(2)
                    .foregroundStyle(Theme.ink.opacity(0.75))
                    .frame(width: dial)
                    pillKey
                        .frame(width: dial + stripW + gap, height: key * 0.92)
                }
            }
            Spacer(minLength: ph * 0.03)
            InfoPanel(cam: cam)
                .frame(width: rw, height: infoH)
        }
        .frame(width: rw, height: ph)
    }

    private var pillKey: some View {
        ScreenKey(wide: true, aspect: 3.4, shape: .capsule, cols: 52, rows: 11,
                  live: cam.quickAnimAt != nil || cam.pillStyle == 2 || (cam.pillStyle == 1 && DotPix.w7(cam.pillText) > 46), fps: cam.quickAnimAt != nil ? 60 : 20,
                  onSwipe: { cam.quickSwipe() }, action: { cam.menuUp() }) { px, d in
            if let a = cam.quickAnimAt { KeyGlitch.word("QUICK", d.timeIntervalSince(a), d, &px); return }
            switch cam.pillStyle {
            case 1, 2, 3:
                let str: String
                if cam.pillStyle == 1 { str = cam.pillText }
                else if cam.pillStyle == 2 {
                    let f = DateFormatter(); f.dateFormat = "HH:mm"; f.timeZone = TimeZone(identifier: "Asia/Bangkok"); str = f.string(from: d)
                } else { str = String(format: "%04d", cam.shots) }
                let w = DotPix.w7(str)
                if w <= 46 { px.center7(str, 2, Theme.lit) }
                else {
                    let L = w + 52 + 8
                    let off = Int(d.timeIntervalSinceReferenceDate * 1000 / 45) % L
                    px.text7(str, 52 - off, 2, Theme.lit)
                }
            default:
                for x in 12..<40 { px.set(x, 5, Theme.lit) }
            }
        }
    }
}
