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
            let k1 = min(fx, fy)
            ZStack(alignment: .topLeading) {
                BodyBackground()
                place(fx, fy, Viewfinder(cam: cam).overlay { if cam.lensCaseOpen { LensCaseView(cam: cam) } }, 100, 46, 760, 472)   // as big as the space allows: clear of the bay above and the keys on the right
                place(fx, fy, BottomStrip(cam: cam), 100, 528, 760, 42)
                CCNotch(cam: cam, edge: .top, size: CGSize(width: W, height: H))
                // top display (P / S / M + readout)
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
                }, 1040, 10, 210, 48)
                ScreenKey(cols: 17, rows: 17, onDown: { cam.fnDown() }, action: { cam.fnUp() }) { px, _ in
                    px.center7("FN", 5, cam.fnHeld ? Theme.accent : Theme.lit)
                }
                .frame(width: 58 * k1, height: 58 * k1)
                .position(x: 990 * fx, y: 100 * fy)
                place(fx, fy, GlitchPanel(key: "shot", text: { "SHOT " + String(format: "%04d", cam.shots) }), 1040, 74, 210, 40)
                SunKey(cam: cam).frame(width: 58 * k1, height: 58 * k1).position(x: 912 * fx, y: 100 * fy)   // HINATA
                // shutter · PHOTO/VIDEO · play
                shutterKey.frame(width: 64 * k1, height: 64 * k1).position(x: 912 * fx, y: 176 * fy)
                modeKeyView.frame(width: 64 * k1, height: 64 * k1).position(x: 912 * fx, y: 260 * fy)
                ScreenKey(action: { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } }) { px, _ in
                    px.bitmap(DotIcons.play, 8, 7, cam.galleryOpen ? Theme.accent : Theme.lit)
                }
                .frame(width: 64 * k1, height: 64 * k1).position(x: 912 * fx, y: 344 * fy)
                place(fx, fy, ScrollStrip(live: { Date() < cam.stripUntil }, onStep: { cam.stripStep($0) }), 976, 136, 42, 240)
                Dial(fraction: cam.dialFraction, recording: cam.isRecording,
                     onStep: { cam.step($0) }, onCenterDown: { cam.centerDown() }, onCenter: { cam.centerUp() })
                    .frame(width: 210 * k1, height: 210 * k1)
                    .position(x: (1040 + 105) * fx, y: (130 + 105) * fy)
                place(fx, fy, HStack(spacing: 6) {
                    Text("DIAL · \(cam.dialLabel)")
                    Circle().fill(grip.connected ? Theme.accent : Theme.metal(0.6)).frame(width: 5, height: 5)
                }
                .font(Theme.dot(max(8, H * 0.022)))
                .tracking(2)
                .foregroundStyle(Theme.ink.opacity(0.75)), 1036, 342, 214, 22)
                place(fx, fy, pillKey, 1036, 368, 214, 48)
                place(fx, fy, InfoPanel(cam: cam), 880, 428, 370, 142)
                // bay round the Dynamic Island: colour look (tap = next) and REST
                IslandBay(cam: cam, edge: .left, size: CGSize(width: W, height: H), depth: 50, first: .look, second: .rest)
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
