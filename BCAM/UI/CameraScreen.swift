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
                        LEDBar(hist: cam.hist, info: cam.galleryInfo).frame(width: vfW, height: barH)
                    }
                    rightPanel(width: rw, height: vfH + barH + gapV)
                }
                .padding(.leading, leftPad)
                .padding(.top, pad)
                .frame(width: W, height: H, alignment: .topLeading)
            }
        }
        .ignoresSafeArea()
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
                MetalKey(onDown: { cam.fnDown() }, action: { cam.fnUp() }) {
                    Text("FN").font(Theme.dot(topH * 0.26))
                        .foregroundStyle(cam.fnHeld ? Theme.accent : Theme.ink)
                }
                .frame(width: topH * 0.92, height: topH * 0.92)
                DotPanel(segments: [DotSegment(text: cam.topText, accent: cam.menuOpen || cam.settingsEditing || cam.fnHeld)])
                    .frame(width: rw * 0.7, height: topH)
            }
            Spacer(minLength: dial * 0.16)
            Dial(onStep: { cam.step($0) }, onCenterDown: { cam.centerDown() }, onCenter: { cam.centerUp() })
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
                    MetalKey(action: { cam.shoot() }) {
                        if cam.videoMode {
                            RoundedRectangle(cornerRadius: cam.isRecording ? 3 : key * 0.15)
                                .fill(Theme.accent).frame(width: key * 0.28, height: key * 0.28)
                        } else {
                            Circle().fill(Theme.accent).frame(width: key * 0.26, height: key * 0.26)
                        }
                    }
                    .frame(height: key)
                    MetalKey(wide: true, onDown: { cam.menuDown() }, action: { cam.menuUp() }) { Text("•••") }
                        .frame(height: key)
                }
                GridRow {
                    MetalKey(action: { cam.nextMode() }) {
                        Circle().fill(Theme.ink).frame(width: key * 0.22, height: key * 0.22)
                    }
                    .frame(height: key)
                    DotPanel(segments: [DotSegment(text: cam.shutterDisplay, accent: cam.currentMode == "SHUTTER")])
                        .frame(width: key * 2.2, height: key * 0.82)
                }
                GridRow {
                    MetalKey(action: { if cam.galleryOpen { cam.galleryOpen = false } else { cam.openGallery() } }) {
                        Image(systemName: "play.fill").font(.system(size: key * 0.26, weight: .black))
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
