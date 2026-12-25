import Photos
import SwiftUI
import UIKit
import WidgetKit

/// Puts a gallery photo on the OSUMIKA widgets (a small copy in the shared App Group, never the original).
enum WidgetPhoto {
    static func use(_ r: ShotRecord, done: ((Bool) -> Void)? = nil) {
        guard let asset = GalleryStore.asset(r.id) else { done?(false); return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat; o.isNetworkAccessAllowed = true; o.resizeMode = .exact
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 900, height: 900), contentMode: .aspectFit, options: o) { img, _ in
            guard let cg = img?.cgImage else { DispatchQueue.main.async { done?(false) }; return }
            let df = DateFormatter(); df.dateFormat = "yyyy.MM.dd"; let tf = DateFormatter(); tf.dateFormat = "HH:mm"
            let when = asset.creationDate ?? r.date
            OSMKShare.savePhoto(cg, info: ["meta": r.meta, "look": r.look, "date": df.string(from: when), "time": tf.string(from: when),
                                           "place": OSMKShare.place()?.name ?? ""])
            WidgetCenter.shared.reloadAllTimelines()
            DispatchQueue.main.async { done?(true) }
        }
    }
    /// A new shot or Safelight edit: shown on the widgets unless a photo is pinned there.
    static func newest(_ r: ShotRecord) { if OSMKShare.photoPinned == nil { use(r) } }
}

/// SETTINGS › ABOUT › WIDGET: the photo on the widgets. NEWEST follows every new shot and Safelight edit; or pin one.
struct WidgetPhotoPage: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject private var store = GalleryStore.shared
    @State private var pinned = OSMKShare.photoPinned
    @State private var filter = 0                                  // 0 all · 1 camera · 2 Safelight edits
    @State private var busy = false

    private var list: [ShotRecord] {
        store.items.filter { r in
            r.cam != true && r.stereo == nil && (filter == 0 || (filter == 1 ? r.edit != true && r.lib != true : r.edit == true))
        }
    }

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height, cols = land ? 6 : 4
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    DotText(segments: [DotSegment(text: "WIDGET")], rows: 9).frame(width: 100, height: 22)
                    Text(busy ? "SAVING" : (pinned == nil ? "NEWEST PHOTO" : "PINNED")).font(Theme.dot(11)).foregroundStyle(Color(white: 0.6))
                    Spacer()
                    BackWord { cam.widgetOpen = false; Haptics.tap(); Sounds.shared.safe("fold") }
                }
                .frame(height: 28)
                HStack(spacing: 8) {
                    key("NEWEST", pinned == nil) {
                        pinned = nil; OSMKShare.photoPinned = nil
                        if let r = store.items.first(where: { $0.cam != true && $0.stereo == nil }) { busy = true; WidgetPhoto.use(r) { _ in busy = false } }
                    }
                    Spacer().frame(width: 10)
                    key("ALL", filter == 0) { filter = 0 }
                    key("CAMERA", filter == 1) { filter = 1 }
                    key("BEWARE", filter == 2) { filter = 2 }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: cols), spacing: 6) {
                        ForEach(list) { r in
                            AssetThumb(id: r.id, size: 240)
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(pinned == r.id ? Theme.red : Color(white: 0.2), lineWidth: pinned == r.id ? 3 : 1))
                                .onTapGesture {
                                    Haptics.tap(); Sounds.shared.safe("tap")
                                    pinned = r.id; OSMKShare.photoPinned = r.id
                                    busy = true; WidgetPhoto.use(r) { _ in busy = false }
                                }
                        }
                    }
                }
                if list.isEmpty {
                    Text(filter == 2 ? "No Beware Safelight edits yet. Edit a photo and save it as a new photo." : "No photos yet.")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(Color(white: 0.6))
                }
                Text("NEWEST shows each new shot and each Beware Safelight edit. Tap a photo to keep that one on the widget. The widget gets a small copy; the photo stays in your library.")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, land ? 70 : 20).padding(.top, land ? 20 : 70).padding(.bottom, land ? 20 : 40)
        }
        .background(Color(white: 0.03))
        .ignoresSafeArea()
    }

    private func key(_ t: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Text(t).font(Theme.dot(11)).foregroundStyle(on ? Color.black : Color(white: 0.7))
            .padding(.horizontal, 10).frame(height: 26)
            .background(Capsule().fill(on ? Theme.accent : Color(white: 0.1)))
            .overlay(Capsule().stroke(Color(white: 0.3), lineWidth: on ? 0 : 1))
            .onTapGesture { Haptics.tap(); Sounds.shared.safe("tap"); act() }
    }
}
