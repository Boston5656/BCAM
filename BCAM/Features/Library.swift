import CoreImage
import Photos
import PhotosUI
import SwiftUI

// Photos from the whole library, and several pictures at once.

extension CameraModel {
    // MARK: choosing photos

    /// Gallery: the chosen ones join B•CAM's gallery (a single one goes straight to EDIT). EDIT: the chosen one replaces the open picture.
    func pickPhotos(forEdit: Bool) {
        var c = PHPickerConfiguration(photoLibrary: .shared())
        c.filter = .images
        c.selectionLimit = forEdit ? 1 : 50
        c.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: c)
        vc.delegate = SpatialPick.shared
        SpatialPick.shared.done = { [weak self] ids in self?.took(ids, forEdit) }
        ShareSheet.top?.present(vc, animated: true)
    }

    private func took(_ ids: [String], _ forEdit: Bool) {
        guard !ids.isEmpty else { return }
        let found = ids.filter { GalleryStore.asset($0) != nil }
        guard let one = found.first else {                         // "only some photos" is switched on and this one is not among them
            if let e = edit { e.tell("PHOTO NOT ALLOWED", "no") } else { say("NOT ALLOWED • SEE PERMISSIONS", 4) }
            return
        }
        GalleryStore.shared.addLibrary(found)
        guard let r = GalleryStore.shared.items.first(where: { $0.id == one }) else { return }
        if forEdit, let old = edit {
            guard canEdit(r) else { old.tell("PHOTOS ONLY", "no"); return }
            old.stop()
            let e = EditModel(shot: r, cam: self)
            e.intro = false; e.ground = old.ground
            edit = e
            e.runGlitch("unfold")
            return
        }
        gallerySel = GalleryStore.shared.items.firstIndex(of: r) ?? 0
        if found.count == 1, canEdit(r) {
            galleryFull = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { if self.galleryOpen { self.openEdit(r) } }       // after the picker has gone
        } else { galleryFull = false; say("\(found.count) ADDED") }
    }

    // MARK: several at once

    var pickedShots: [ShotRecord] { GalleryStore.shared.items.filter { picked.contains($0.id) } }

    func toggle(_ r: ShotRecord) {
        if picked.contains(r.id) { picked.remove(r.id) } else { picked.insert(r.id) }
        Haptics.tick(); Sounds.shared.safe(picked.contains(r.id) ? "split1" : "split0")
    }

    func exportItem(_ r: ShotRecord) -> ExportItem? {
        guard let a = GalleryStore.asset(r.id) else { return nil }
        let name = r.lib == true ? "PHOTO_\((GalleryStore.shared.items.firstIndex(of: r) ?? 0) + 1)" : String(format: "BCAM_%04d", r.number)
        return ExportItem(name: name, asset: a, asIs: r.stereo != nil, hasPlace: a.location != nil)
    }

    func openExport(_ shots: [ShotRecord]) {
        let l = shots.compactMap { exportItem($0) }
        guard !l.isEmpty else { say(shots.isEmpty ? "PICK PHOTOS FIRST" : "ALLOW PHOTOS ACCESS"); Sounds.shared.safe("no"); return }
        export = ExportJob(l)
        Sounds.shared.safe("ask")
    }

    func deletePicked() {
        let l = pickedShots
        guard !l.isEmpty else { say("PICK PHOTOS FIRST"); Sounds.shared.safe("no"); return }
        let own = l.filter { !$0.imported }, others = l.filter { $0.imported }        // photos that are not ours only leave B•CAM
        func gone(_ x: [ShotRecord]) {
            for r in x { GalleryStore.shared.remove(r.id) }
            gallerySel = max(0, min(gallerySel, GalleryStore.shared.items.count - 1))
            selecting = false
            say("\(x.count) REMOVED")
            Sounds.shared.safe("bin")
        }
        let assets = own.compactMap { GalleryStore.asset($0.id) }
        guard !assets.isEmpty else { gone(own + others); return }
        PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(assets as NSArray) }) { ok, _ in
            DispatchQueue.main.async { if ok { gone(own + others) } }
        }
    }

    /// PRESET on many photos: every result is a new copy, nothing is replaced.
    func choosePreset() {
        let l = pickedShots.filter { canEdit($0) }
        guard !l.isEmpty else { say(picked.isEmpty ? "PICK PHOTOS FIRST" : "PHOTOS ONLY"); Sounds.shared.safe("no"); return }
        let mine = EditModel.storedPresets
        let sheet = UIAlertController(title: "PRESET", message: "\(l.count) รูป บันทึกเป็นรูปใหม่ รูปเดิมไม่เปลี่ยน", preferredStyle: .alert)
        for (i, p) in mine.enumerated() { sheet.addAction(UIAlertAction(title: "MY \(i + 1)", style: .default) { _ in self.wear(p, on: l) }) }
        if let c = EditModel.clipboard { sheet.addAction(UIAlertAction(title: "COPIED EDIT", style: .default) { _ in self.wear(c, on: l) }) }
        if mine.isEmpty, EditModel.clipboard == nil { sheet.message = "ยังไม่มี Preset สร้างได้ใน EDIT › PRESETS › + NEW" }
        sheet.addAction(UIAlertAction(title: "CANCEL", style: .cancel))
        ShareSheet.top?.present(sheet, animated: true)
    }

    private func wear(_ p: EditRecipe, on l: [ShotRecord]) {
        selecting = false
        let list = looks, heif = fileIdx == 0
        var number = shots
        shots += l.count; save()
        toast = "PRESET 1/\(l.count)"
        processQ.async {
            var ok = 0
            for (i, r) in l.enumerated() {
                number += 1
                DispatchQueue.main.async { self.toast = "PRESET \(i + 1)/\(l.count)" }
                autoreleasepool {
                    guard let a = GalleryStore.asset(r.id) else { return }
                    let o = PHImageRequestOptions()
                    o.isSynchronous = true; o.isNetworkAccessAllowed = true; o.version = .current; o.deliveryMode = .highQualityFormat
                    var data: Data?
                    PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { d, _, _, _ in data = d }
                    guard let data, let src = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return }
                    let (img, _) = EditModel.finished(src, p, r, list, self.ciContext)
                    let q = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.95]
                    guard let out = heif ? self.ciContext.heifRepresentation(of: img, format: .RGBA8, colorSpace: EditEngine.space, options: q)
                                         : self.ciContext.jpegRepresentation(of: img, colorSpace: EditEngine.space, options: q) else { return }
                    var id: String?
                    let place = a.location
                    try? PHPhotoLibrary.shared().performChangesAndWait {
                        let req = PHAssetCreationRequest.forAsset()
                        req.addResource(with: .photo, data: out, options: nil)
                        req.location = place
                        id = req.placeholderForCreatedAsset?.localIdentifier
                    }
                    guard let id else { return }
                    ok += 1
                    let name = p.look.flatMap { x in list.first { $0.id == x }?.name } ?? r.look
                    GalleryStore.shared.add(ShotRecord(id: id, number: number, date: Date(), meta: r.meta, look: name))
                }
            }
            DispatchQueue.main.async { self.say(ok == l.count ? "\(ok) COPIES SAVED" : "\(ok) OF \(l.count) SAVED", 3); Sounds.shared.safe(ok > 0 ? "save" : "no") }
        }
    }
}
