import SwiftUI
import UniformTypeIdentifiers

struct CameraScreen: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var grip: RetroBar

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = geo.size.height
            // laid out on the OSMK draft (1288 × 593), scaled to this screen
            let fx = W / 1288, fy = H / 593
            let k = min(48 * fx, 48 * fy)
            ZStack(alignment: .topLeading) {
                BodyBackground()
                place(fx, fy, Viewfinder(cam: cam).overlay { if cam.lensCaseOpen { LensCaseView(cam: cam) } }, 86, 76, 760, 440)   // centred on the screen
                place(fx, fy, BottomStrip(cam: cam), 86, 530, 760, 42)
                CCNotch(cam: cam, edge: .top, size: CGSize(width: W, height: H), depth: 27, tongue: 46, tongueW: 90)
                // top display (P / S / M + readout) beside the notch
                place(fx, fy, Group {
                    if cam.isRecording {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                            DotPanel(segments: [DotSegment(text: Meter.shared.dbText, accent: true)])
                        }
                    } else {
                        GlitchPanel(key: "top", accent: { true }, text: { cam.topDisplay })
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 14).onEnded { v in
                                guard abs(v.translation.width) > abs(v.translation.height) else { return }
                                cam.cycleProgram(v.translation.width < 0 ? 1 : -1)
                            })
                    }
                }, 1060, 14, 140, 34)
                ScreenKey(cols: 17, rows: 17, onDown: { cam.fnDown() }, action: { cam.fnUp() }) { px, _ in
                    px.center7("FN", 5, cam.fnHeld ? Theme.accent : Theme.lit)
                }
                .frame(width: 64 * min(fx, fy), height: 64 * min(fx, fy))
                .position(x: (1026 + 32) * fx, y: (64 + 32) * fy)
                place(fx, fy, GlitchPanel(key: "shot", text: { "SHOT " + String(format: "%04d", cam.shots) }), 1102, 80, 126, 30)
                // shutter · PHOTO/VIDEO · play
                shutterKey.frame(width: k, height: k).position(x: 934 * fx, y: 162 * fy)
                modeKeyView.frame(width: k, height: k).position(x: 934 * fx, y: 236 * fy)
                ScreenKey(action: { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } }) { px, _ in
                    px.bitmap(DotIcons.play, 8, 7, cam.galleryOpen ? Theme.accent : Theme.lit)
                }
                .frame(width: k, height: k).position(x: 934 * fx, y: 310 * fy)
                place(fx, fy, ScrollStrip(live: { Date() < cam.stripUntil }, onStep: { cam.stripStep($0) }), 984, 128, 36, 196)
                Dial(fraction: cam.dialFraction, recording: cam.isRecording,
                     onStep: { cam.step($0) }, onCenterDown: { cam.centerDown() }, onCenter: { cam.centerUp() })
                    .frame(width: 190 * min(fx, fy), height: 190 * min(fx, fy))
                    .position(x: (1048 + 95) * fx, y: (128 + 95) * fy)
                place(fx, fy, HStack(spacing: 6) {
                    Text("DIAL · \(cam.dialLabel)")
                    Circle().fill(grip.connected ? Theme.accent : Theme.metal(0.6)).frame(width: 5, height: 5)
                }
                .font(Theme.dot(max(8, H * 0.022)))
                .tracking(2)
                .foregroundStyle(Theme.ink.opacity(0.75)), 1048, 322, 190, 24)
                place(fx, fy, pillKey, 1042, 350, 196, 44)
                place(fx, fy, InfoPanel(cam: cam), 928, 404, 314, 150)
                RestKey(cam: cam, screen: CGSize(width: W, height: H)).frame(width: 44, height: 44).position(x: W * 0.035, y: H * 0.745)       // under the Dynamic Island
            }
            .frame(width: W, height: H, alignment: .topLeading)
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

    private func place<V: View>(_ fx: CGFloat, _ fy: CGFloat, _ v: V, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> some View {
        v.frame(width: w * fx, height: h * fy).position(x: (x + w / 2) * fx, y: (y + h / 2) * fy)
    }

    private var shutterKey: some View {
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
    }

    private var modeKeyView: some View {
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
