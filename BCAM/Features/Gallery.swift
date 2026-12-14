import Photos
import SwiftUI
import UIKit

/// One photo taken with B•CAM (the picture itself lives in the Photos library).
struct ShotRecord: Codable, Identifiable, Equatable {
    let id: String          // PHAsset localIdentifier
    let number: Int
    let date: Date
    let meta: String        // 1/500 • ISO200 • F1.8
    let look: String
}

/// Index of B•CAM shots, newest first. Stored in the app's Documents folder.
final class GalleryStore: ObservableObject {
    static let shared = GalleryStore()
    @Published private(set) var items: [ShotRecord] = []
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let new = dir.appendingPathComponent("gallery.json")
        let old = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("gallery.json")
        if FileManager.default.fileExists(atPath: old.path) && !FileManager.default.fileExists(atPath: new.path) { try? FileManager.default.moveItem(at: old, to: new) }
        return new
    }()

    private init() {
        if let d = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([ShotRecord].self, from: d) { items = list }
    }

    func add(_ r: ShotRecord) {
        DispatchQueue.main.async {
            self.items.insert(r, at: 0)
            self.persist()
        }
    }

    func remove(_ id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: .atomic) }
    }

    static func asset(_ id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// Drops records whose photo was deleted outside the app.
    func prune() {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        let ids = items.map { $0.id }
        let found = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var alive = Set<String>()
        found.enumerateObjects { a, _, _ in alive.insert(a.localIdentifier) }
        if alive.count != ids.count { items.removeAll { !alive.contains($0.id) }; persist() }
    }
}

/// Loads a thumbnail / full image of a Photos asset.
final class AssetImage: ObservableObject {
    @Published var image: UIImage?
    private var reqID: PHImageRequestID?
    private var loadedKey = ""

    func load(_ id: String, size: CGFloat) {
        let key = "\(id)#\(Int(size))"
        guard key != loadedKey else { return }
        loadedKey = key
        image = nil
        if let r = reqID { PHImageManager.default().cancelImageRequest(r) }
        guard let asset = GalleryStore.asset(id) else { return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true
        o.resizeMode = .fast
        reqID = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                                      contentMode: .aspectFit, options: o) { [weak self] img, _ in
            DispatchQueue.main.async { if let img = img { self?.image = img } }
        }
    }
}

struct AssetThumb: View {
    let id: String
    var size: CGFloat = 400
    var fill = true
    @StateObject private var loader = AssetImage()

    var body: some View {
        Color(white: 0.11)
            .overlay {
                if let img = loader.image {
                    if fill { Image(uiImage: img).resizable().scaledToFill() } else { Image(uiImage: img).resizable().scaledToFit() }
                } else {
                    Text("PHOTO").font(Theme.dot(9)).foregroundStyle(Color(white: 0.4))
                }
            }
            .clipped()
        .onAppear { loader.load(id, size: size) }
        .onChange(of: id) { loader.load(id, size: size) }
    }
}

/// 4×2 dot-matrix gallery inside the viewfinder.
struct GalleryOverlay: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var store = GalleryStore.shared
    @State private var pinchStart: CGFloat? = nil
    @State private var pan: CGSize = .zero
    @State private var panStart: CGSize = .zero

    var body: some View {
        let items = store.items
        let sel = min(cam.gallerySel, max(0, items.count - 1))
        let page = sel / 8
        let pageItems = Array(items.dropFirst(page * 8).prefix(8))
        ZStack {
            Color(white: 0.03)
            if cam.galleryFull, items.indices.contains(sel) {
                full(items[sel], index: sel, total: items.count)
            } else {
                VStack(spacing: 8) {
                    HStack {
                        DotText(segments: [DotSegment(text: "GALLERY")], rows: 9).frame(width: 120, height: 20)
                        Spacer()
                        DotText(segments: [DotSegment(text: items.isEmpty ? "0/0" : "\(sel + 1)/\(items.count)")], rows: 9)
                            .frame(width: 110, height: 18)
                    }
                    if items.isEmpty {
                        Spacer()
                        Text("NO PHOTOS YET").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.6))
                        Spacer()
                    } else {
                        GeometryReader { gg in
                            let gap: CGFloat = 8
                            let cw = (gg.size.width - gap * 3) / 4
                            let chh = min(cw * 3 / 4, (gg.size.height - gap) / 2)
                            VStack(alignment: .leading, spacing: gap) {
                                ForEach(0..<2, id: \.self) { row in
                                    HStack(spacing: gap) {
                                        ForEach(0..<4, id: \.self) { col in
                                            let i = row * 4 + col
                                            if pageItems.indices.contains(i) {
                                                cell(pageItems[i], idx: page * 8 + i, sel: sel)
                                                    .frame(width: cw, height: chh)
                                            } else {
                                                Color.clear.frame(width: cw, height: chh)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    Text("DIAL  SELECT   ·   CENTER  VIEW / ZOOM   ·   ▶  EXIT")
                        .font(Theme.dot(9)).foregroundStyle(Color(white: 0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
            }
        }
        .onAppear { store.prune() }
    }

    private func cell(_ r: ShotRecord, idx: Int, sel: Int) -> some View {
        AssetThumb(id: r.id, size: 360)
            .overlay(alignment: .bottomLeading) {
                Text(String(format: "%04d", r.number))
                    .font(Theme.dot(10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(Color.black.opacity(0.7))
                    .padding(4)
            }
            .overlay(alignment: .topTrailing) {
                Text(r.look).font(Theme.dot(8))
                    .foregroundStyle(.white).padding(.horizontal, 3).background(Color.black.opacity(0.6)).padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(idx == sel ? Theme.accent : Color(white: 0.18), lineWidth: idx == sel ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture {
                if idx == sel { cam.galleryFull = true } else { cam.gallerySel = idx }
                Haptics.tick()
            }
    }

    private func full(_ r: ShotRecord, index: Int, total: Int) -> some View {
        ZStack(alignment: .bottom) {
            GeometryReader { g in
                let z = cam.galleryZoom
                let maxX = g.size.width * (z - 1) / 2, maxY = g.size.height * (z - 1) / 2
                AssetThumb(id: r.id, size: 4000, fill: false)
                    .frame(width: g.size.width, height: g.size.height)
                    .scaleEffect(z)
                    .offset(x: max(-maxX, min(maxX, pan.width)), y: max(-maxY, min(maxY, pan.height)))
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(MagnificationGesture()
                        .onChanged { v in
                            if pinchStart == nil { pinchStart = cam.galleryZoom }
                            cam.galleryZoom = max(1, min(6, (pinchStart ?? 1) * v))
                        }
                        .onEnded { _ in pinchStart = nil; if cam.galleryZoom < 1.05 { cam.galleryZoom = 1; pan = .zero; panStart = .zero } })
                    .simultaneousGesture(DragGesture(minimumDistance: 4)
                        .onChanged { v in if cam.galleryZoom > 1 { pan = CGSize(width: panStart.width + v.translation.width, height: panStart.height + v.translation.height) } }
                        .onEnded { _ in panStart = CGSize(width: max(-maxX, min(maxX, pan.width)), height: max(-maxY, min(maxY, pan.height))); pan = panStart })
                    .onTapGesture(count: 2) { cam.galleryZoom = cam.galleryZoom > 1 ? 1 : 2.5 }
            }
            .onChange(of: cam.galleryZoom) { _, z in if z <= 1 { pan = .zero; panStart = .zero } }
            .onChange(of: cam.gallerySel) { _, _ in pan = .zero; panStart = .zero }
            if cam.galleryZoom > 1 {
                VStack { HStack { Spacer(); Text(String(format: "%.1fX", cam.galleryZoom)).font(Theme.dot(11)).foregroundStyle(.white).padding(6).background(Color.black.opacity(0.6)).padding(8) }; Spacer() }
            }
            HStack(spacing: 10) {
                Button("SHARE") { cam.shareShot(r) }
                Button("DELETE") { cam.deleteShot(r) }
                Spacer()
                Button("BACK") { cam.galleryZoom = 1; cam.galleryFull = false }
            }
            .buttonStyle(.plain)
            .font(Theme.dot(12))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.black.opacity(0.65))
        }
    }
}

enum ShareSheet {
    static func present(_ items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.keyWindow?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(vc, animated: true)
    }
}
