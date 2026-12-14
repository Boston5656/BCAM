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
                        LEDBar(hist: cam.hist, name: cam.ledName, info: cam.galleryInfo).frame(width: vfW, height: barH)
                    }
                    rightPanel(width: rw, height: vfH + barH + gapV)
                }
                .padding(.leading, leftPad)
                .padding(.top, pad)
                .frame(width: W, height: H, alignment: .topLeading)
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
        let key = ph * 0.135
        let dial = min(rw * 0.52, ph * 0.29)
        return VStack(spacing: 0) {
            let topH = min(ph * 0.14, rw * 0.7 / 3.4)
            HStack(spacing: rw * 0.04) {
                ScreenKey(cols: 17, rows: 17, onDown: { cam.fnDown() }, action: { cam.fnUp() }) { px, _ in
                    px.center7("FN", 5, cam.fnHeld ? Theme.accent : Theme.lit)
                }
                .frame(width: topH * 0.92, height: topH * 0.92)
                Group {
                    if cam.isRecording {
                        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                            DotPanel(segments: [DotSegment(text: Meter.shared.dbText, accent: true)])
                        }
                    } else {
                        DotPanel(segments: [DotSegment(text: cam.topText, accent: cam.menuOpen || cam.settingsEditing || cam.fnHeld)])
                    }
                }
                .frame(width: rw * 0.7, height: topH)
            }
            Spacer(minLength: dial * 0.16)
            Dial(fraction: cam.dialFraction, recording: cam.isRecording,
                 onStep: { cam.step($0) }, onCenterDown: { cam.centerDown() }, onCenter: { cam.centerUp() })
                .frame(width: dial, height: dial)
            Spacer(minLength: dial * 0.12)
            HStack(spacing: 6) {
                Text("DIAL · \(cam.dialLabel)")
                Circle().fill(grip.connected ? Theme.accent : Color(white: 0.6)).frame(width: 5, height: 5)
            }
            .font(Theme.dot(max(8, ph * 0.03)))
            .tracking(2)
            .foregroundStyle(Theme.ink.opacity(0.75))
            Spacer(minLength: 4)
            Grid(horizontalSpacing: rw * 0.06, verticalSpacing: ph * 0.03) {
                GridRow {
                    ScreenKey(live: cam.isRecording, fps: 12, action: { cam.shoot() }) { px, d in
                        if cam.videoMode {
                            let on = !cam.isRecording || Int(d.timeIntervalSinceReferenceDate / 0.32) % 2 == 0
                            for y in 5...15 { for x in 5...15 {
                                if on { px.set(x, y, Theme.accent) }
                                else if x == 5 || x == 15 || y == 5 || y == 15 { px.set(x, y, Color(red: 0.35, green: 0.1, blue: 0.09)) }
                            } }
                        } else {
                            for y in 0..<21 { for x in 0..<21 where pow(Double(x) - 10, 2) + pow(Double(y) - 10, 2) <= 44 { px.set(x, y, Theme.accent) } }
                        }
                    }
                    .frame(height: key)
                    ScreenKey(wide: true, shape: .capsule, cols: 42, rows: 11,
                              live: cam.pillStyle == 2 || (cam.pillStyle == 1 && DotPix.w7(cam.pillText) > 36), fps: 20,
                              onDown: { cam.menuDown() }, action: { cam.menuUp() }) { px, d in
                        switch cam.pillStyle {
                        case 1, 2, 3:
                            let str: String
                            if cam.pillStyle == 1 { str = cam.pillText }
                            else if cam.pillStyle == 2 {
                                let f = DateFormatter(); f.dateFormat = "HH:mm"; f.timeZone = TimeZone(identifier: "Asia/Bangkok"); str = f.string(from: d)
                            } else { str = String(format: "%04d", cam.shots) }
                            let w = DotPix.w7(str)
                            if w <= 36 { px.center7(str, 2, Theme.lit) }
                            else {
                                let L = w + 42 + 8
                                let off = Int(d.timeIntervalSinceReferenceDate * 1000 / 45) % L
                                px.text7(str, 42 - off, 2, Theme.lit)
                            }
                        default:
                            for x in 9..<33 { px.set(x, 5, Theme.lit) }
                        }
                    }
                    .frame(height: key)
                }
                GridRow {
                    ScreenKey(live: cam.modeAnimAt != nil, action: { cam.modeKey() }) { px, d in
                        if let a = cam.modeAnimAt {
                            let e = d.timeIntervalSince(a) * 1000
                            if cam.videoMode {
                                px.text3("VIDEO", Int(e / 22) - 19, 8, Theme.accent)
                            } else if Int(e / 170) % 2 == 0 {
                                px.text3("PHOTO", 1, 8, Theme.lit)
                            }
                        } else if cam.videoMode {
                            px.bitmap(DotIcons.video, 4, 6, Theme.lit)
                        } else {
                            px.bitmap(DotIcons.photo, 4, 5, Theme.lit)
                        }
                    }
                    .frame(height: key)
                    Group {
                        if cam.isRecording {
                            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                                DotPanel(segments: [DotSegment(text: "•" + cam.recordingTime)])
                            }
                        } else {
                            DotPanel(segments: [DotSegment(text: cam.shutterDisplay, accent: cam.currentMode == "SHUTTER")])
                        }
                    }
                    .frame(width: key * 2.2, height: key * 0.82)
                }
                GridRow {
                    ScreenKey(action: { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } }) { px, _ in
                        px.bitmap(DotIcons.play, 8, 7, cam.galleryOpen ? Theme.accent : Theme.lit)
                    }
                    .frame(height: key)
                    DotPanel(segments: [DotSegment(text: cam.isoDisplay, accent: cam.currentMode == "ISO")])
                        .frame(width: key * 2.2, height: key * 0.82)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: rw, height: ph)
    }
}
