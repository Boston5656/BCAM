import Photos
import SwiftUI
import UIKit

/// One photo taken with B•CAM (the picture itself lives in the Photos library).
struct ShotRecord: Codable, Identifiable, Equatable {
    let id: String          // PHAsset localIdentifier
    let number: Int
    let date: Date
    let meta: String        // 1/500 • ISO200 • F1.8
    var look: String
    var stereo: String? = nil       // folder with both eyes + depth (3D pictures)
    var cam: Bool? = nil            // 3DCAM loop
    var lib: Bool? = nil            // chosen from the photo library, not taken with B•CAM
    var edit: Bool? = nil           // saved from Safelight (EDIT) as a new photo
    var imported: Bool { lib == true || (stereo != nil && look == "ORIGINAL") }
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

    /// main: photos from the library, in the order they were chosen.
    func addLibrary(_ ids: [String]) {
        let have = Set(items.map { $0.id })
        let new = ids.filter { !have.contains($0) }.map { ShotRecord(id: $0, number: 0, date: Self.asset($0)?.creationDate ?? Date(), meta: "PHOTOS", look: "ORIGINAL", lib: true) }
        guard !new.isEmpty else { return }
        items.insert(contentsOf: new, at: 0)
        persist()
    }

    /// main: the photo itself was edited.
    func setLook(_ id: String, _ look: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].look = look
        persist()
    }

    func remove(_ id: String) {
        for r in items where r.id == id { if let s = r.stereo { StereoStore.delete(s) } }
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
        for r in items where !alive.contains(r.id) { if let s = r.stereo { StereoStore.delete(s) } }
        if alive.count != ids.count { items.removeAll { !alive.contains($0.id) }; persist() }
    }
}

/// Loads a thumbnail / full image of a Photos asset.
final class AssetImage: ObservableObject {
    @Published var image: UIImage?
    private var reqID: PHImageRequestID?
    private var loadedKey = ""
    private var loadedID = ""

    func load(_ id: String, size: CGFloat) {
        let key = "\(id)#\(Int(size))"
        guard key != loadedKey else { return }
        loadedKey = key
        if id != loadedID { image = nil }            // same photo at another size: keep showing it until the new one is in
        loadedID = id
        if let r = reqID { PHImageManager.default().cancelImageRequest(r) }
        guard let asset = GalleryStore.asset(id) else { return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true
        o.resizeMode = .fast
        reqID = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                                      contentMode: .aspectFit, options: o) { [weak self] img, info in
            let rough = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            DispatchQueue.main.async {
                guard let self, let img, self.loadedKey == key, !(rough && self.image != nil) else { return }
                self.image = img
            }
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
        .onChange(of: size) { loader.load(id, size: size) }
    }
}

enum ShareSheet {
    static var top: UIViewController? {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { return nil }
        while let p = top.presentedViewController { top = p }
        return top
    }

    static func present(_ items: [Any]) {
        guard let top = Self.top else { return }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        top.present(vc, animated: true)
    }
}
