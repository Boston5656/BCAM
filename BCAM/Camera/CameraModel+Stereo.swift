import AVFoundation
import CoreImage
import Photos
import PhotosUI
import UIKit

// 3D mode: main lens + ultra wide in one press → both eyes, depth, a spatial photo for Photos and a loop to share.
extension CameraModel {
    static let modeNames = ["PHOTO", "VIDEO", "3D", "3DCAM", "TRIO"]
    static let circleNames = ["BLACK", "WHITE", "CLEAR PNG"]

    var captureMode: Int { trioMode ? 4 : stereoMode ? (stereoCam ? 3 : 2) : (videoMode ? 1 : 0) }

    func say(_ s: String, _ t: Double = 2.5) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { if self.toast == s { self.toast = "" } }
    }

    /// Each mode keeps its own picture shape (3D starts with 3:4, like the Reto).
    func setCaptureMode(_ m: Int) {
        let old = captureMode
        guard m != old, Self.modeNames.indices.contains(m), !isRecording, !trioBusy else { return }
        func family(_ k: Int) -> Int { k == 4 ? 2 : (k >= 2 ? 1 : 0) }           // 0 one lens · 1 both eyes · 2 three lenses
        if family(m) == 1 {
            guard let d = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back) else { say("3D NOT SUPPORTED"); return }
            stereoDevice = d
        } else if m == 4 {
            let back = lenses.first { $0.device.position == .back }?.device
            guard let d = back ?? AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back), d.constituentDevices.count >= 3, backPhysical.count >= 3 else { say("TRIO NEEDS 3 LENSES"); return }
            trioDevice = d
        }
        if family(m) > 0, isFrontLens { afTarget = nil; selectLens(lenses.indices.contains(lastBackIdx) ? lastBackIdx : 0) }
        var mem = (store.array(forKey: "bcam.ratioMem") as? [Int]) ?? [ratioIdx]
        let usual = [ratioIdx, 0, 10, 10, 1]                       // PHOTO · VIDEO 16:9 · 3D 3:4 · 3DCAM 3:4 · TRIO 4:3
        while mem.count < usual.count { mem.append(usual[mem.count]) }
        mem[old] = ratioIdx
        store.set(mem, forKey: "bcam.ratioMem")
        if family(old) == 0, family(m) > 0 { stereoZoomBack = zoom }
        if (m == 1) != videoMode {
            stereoMode = false; trioMode = false                    // the mode being left must not answer for the new one
            setVideoMode(m == 1)
        }
        stereoMode = family(m) == 1
        stereoCam = m == 3
        trioMode = m == 4
        switch family(m) {
        case 1: zoom = zoomBase; if manualActive { say("3D • AUTO EXPOSURE") }
        case 2: zoom = 1; if manualActive, !trioBig { say("TRIO 12MP • AUTO EXPOSURE") }
        default: if family(old) > 0 { zoom = clampZoom(stereoZoomBack) }
        }
        ratioIdx = max(0, min(Self.ratios.count - 1, mem[m]))
        if family(old) != family(m) { renderer.beginHop(); applyRoute(animated: false) } else { updateRenderRatio() }
        save()
    }

    /// sessionQ: one press on both lenses. The system may refuse a combination, so plainer ones follow.
    func captureStereo(_ job: ShotJob, flash: AVCaptureDevice.FlashMode) {
        let cons = (device?.constituentDevices ?? []).filter { $0.deviceType == .builtInWideAngleCamera || $0.deviceType == .builtInUltraWideCamera }
        guard session.isRunning, photoOut.isVirtualDeviceConstituentPhotoDeliveryEnabled, cons.count == 2,
              let c = photoOut.connection(with: .video), c.isActive else {
            DispatchQueue.main.async { self.say("3D NOT READY") }
            return
        }
        if c.isVideoRotationAngleSupported(0) { c.videoRotationAngle = 0 }
        var why = ""
        for attempt in 0..<3 {
            let lamp = attempt == 2 && flash != .off
            if lamp { torch(true) }
            var id: Int64 = 0
            let no = BCTry {
                let s = self.photoOut.availablePhotoCodecTypes.contains(.hevc) ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
                if self.photoOut.isShutterSoundSuppressionSupported { s.isShutterSoundSuppressionEnabled = true }
                if attempt > 0 { s.isAutoVirtualDeviceFusionEnabled = false }
                s.virtualDeviceConstituentPhotoDeliveryEnabledDevices = cons
                s.photoQualityPrioritization = attempt == 2 ? .speed : .balanced
                s.flashMode = attempt == 2 ? .off : flash
                id = s.uniqueID
                self.jobs[id] = job
                self.photoOut.capturePhoto(with: s, delegate: self)
            }
            guard let no else {
                if lamp { sessionQ.asyncAfter(deadline: .now() + 0.8) { self.torch(false) } }
                return
            }
            jobs[id] = nil
            if lamp { torch(false) }
            why = no
        }
        NSLog("B•CAM 3D refused: %@", why)
        DispatchQueue.main.async { self.say("3D REFUSED • " + String(why.uppercased().prefix(90)), 8) }
    }

    /// sessionQ
    private func torch(_ on: Bool) {
        guard let d = device, d.hasTorch, (try? d.lockForConfiguration()) != nil else { return }
        d.torchMode = on ? .on : .off
        d.unlockForConfiguration()
    }

    /// sessionQ: one callback per lens; both in → work.
    func stereoPart(_ photo: AVCapturePhoto, _ job: ShotJob) {
        let id = photo.resolvedSettings.uniqueID
        if let d = photo.fileDataRepresentation() {
            stereoParts[id, default: []].append((d, photo.sourceDeviceType == .builtInUltraWideCamera))
        }
        guard let p = stereoParts[id], p.count >= 2 else { return }
        finishStereo(id, job)
    }

    /// sessionQ
    func finishStereo(_ id: Int64, _ job: ShotJob) {
        let p = stereoParts[id] ?? []
        stereoParts[id] = nil; jobs[id] = nil
        DispatchQueue.main.async { if !p.isEmpty { self.toast = "MAKING 3D" } else { self.say("3D FAILED") } }
        processQ.async {
            let wide = p.first { !$0.1 }?.0, ultra = p.first { $0.1 }?.0
            guard let wide else { return }
            if let ultra, self.processStereo(wide: wide, ultra: ultra, job: job) { return }
            // no second eye or the two could not be matched (plain wall, dark…): keep the ordinary photo
            DispatchQueue.main.async { self.say("NO DEPTH • SAVED 2D", 4) }
            self.process(wide, job: job)
        }
    }

    /// processQ
    private func processStereo(wide: Data, ultra: Data, job: ShotJob) -> Bool {
        guard let a = CIImage(data: wide, options: [.applyOrientationProperty: true]),
              let b = CIImage(data: ultra, options: [.applyOrientationProperty: true]) else { return false }
        let q = (((Int(job.angle.isFinite ? job.angle.rounded() : 0) / 90) % 4) + 4) % 4
        // seen from behind the screen held sideways (island on the left) the ultra wide is the left lens
        guard let raw = StereoPair.build(a: a, b: b, hint: 0.54, bIsLeft: !job.swap, quarter: q, ratio: Self.upright(job.ratio, q % 2 == 1),
                                         focus: job.focus, swapped: job.swap, circle: job.circle.map { $0 == 1 ? 2 : 1 } ?? 0, cam: job.cam, ctx: ciContext) else { return false }
        let pair = styled(raw, job)
        let exif = a.properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let t = exif[kCGImagePropertyExifExposureTime as String] as? Double ?? 0
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int])?.first ?? 0
        let meta = (job.cam ? "3DCAM" : "3D") + " • 24MM • \(Self.shutterLabel(t)) • ISO\(iso)"
        var keep: [CFString: Any] = [:]
        for k in [kCGImagePropertyExifExposureTime, kCGImagePropertyExifISOSpeedRatings, kCGImagePropertyExifFNumber, kCGImagePropertyExifDateTimeOriginal] {
            if let v = exif[k as String] { keep[k] = v }
        }
        if job.cam { return storeLoop(pair, number: job.number, meta: meta, look: job.look.name) }
        return storeStereo(pair, exif: keep, number: job.number, meta: meta, look: job.look.name)
    }

    /// Width : height of the upright picture.
    static func upright(_ r: (Int, Int), _ turned: Bool) -> CGFloat {
        let v = CGFloat(r.0) / CGFloat(r.1)
        return turned ? 1 / v : v
    }

    /// LUT + effect on both eyes.
    private func styled(_ p: StereoPair, _ job: ShotJob) -> StereoPair {
        guard job.look.data != nil || job.fx > 0 || job.mist > 0 else { return p }
        var o = p
        func go(_ x: Pixels) -> Pixels {
            guard let cg = x.cgImage else { return x }
            return Pixels(Self.applyFX(job.look.apply(Mist.apply(CIImage(cgImage: cg), level: job.mist)), level: job.fx, angle: 90 * (p.info.turn ?? 0)), w: x.w, h: x.h, ctx: ciContext)
        }
        o.left = go(p.left); o.right = go(p.right)
        return o
    }

    /// processQ: 3DCAM → the finished loop (video or GIF) goes to Photos, both pictures stay in the app.
    private func storeLoop(_ pair: StereoPair, number: Int, meta: String, look: String) -> Bool {
        guard let name = StereoStore.save(pair) else { return false }
        let views = stereoViews + 2, speed = stereoSpeed, gif = stereoOut == 1
        guard let url = gif ? Wiggle.gif(pair, views: views, speed: speed, ctx: ciContext) : Wiggle.video(pair, views: views, speed: speed, ctx: ciContext) else {
            StereoStore.delete(name); return false
        }
        let place = Locator.shared.current
        let thumb = pair.mainPicture.turned(pair.info.turn ?? 0).cgImage.map { UIImage(cgImage: $0) }
        var newID: String?
        PHPhotoLibrary.shared().performChanges({
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: gif ? .photo : .video, fileURL: url, options: nil)
            req.location = place
            newID = req.placeholderForCreatedAsset?.localIdentifier
        }, completionHandler: { ok, _ in
            try? FileManager.default.removeItem(at: url)
            if ok, let id = newID {
                GalleryStore.shared.add(ShotRecord(id: id, number: number, date: Date(), meta: meta, look: look, stereo: name, cam: true))
            } else { StereoStore.delete(name) }
            DispatchQueue.main.async {
                if ok { self.lastPhoto = thumb; self.shots += 1; self.save() }
                self.say(ok ? "3DCAM READY" : "3DCAM NOT SAVED", 2)
            }
        })
        return true
    }

    /// processQ: spatial photo → Photos, eyes + depth → app.
    private func storeStereo(_ pair: StereoPair, exif: [CFString: Any], number: Int, meta: String, look: String) -> Bool {
        guard let name = StereoStore.save(pair) else { return false }
        let place = Locator.shared.current
        var exif = exif
        if let l = place { exif[kCGImagePropertyGPSDictionary] = Locator.exif(l) }
        var out = pair
        if pair.info.circle > 0 {
            for k in [\StereoPair.left, \StereoPair.right] {
                let x = pair[keyPath: k]
                if let cg = x.cgImage { out[keyPath: k] = Pixels(CircleMask.apply(CIImage(cgImage: cg), background: pair.info.circle - 1), w: x.w, h: x.h, ctx: ciContext) }
            }
        }
        guard let data = out.spatialHEIC(exif: exif) ?? out.left.cgImage.flatMap({ UIImage(cgImage: $0).jpegData(compressionQuality: 0.93) }) else {
            StereoStore.delete(name); return false
        }
        let thumb = out.left.cgImage.map { UIImage(cgImage: $0) }
        var newID: String?
        PHPhotoLibrary.shared().performChanges({
            let req = PHAssetCreationRequest.forAsset()
            req.addResource(with: .photo, data: data, options: nil)
            req.location = place
            newID = req.placeholderForCreatedAsset?.localIdentifier
        }, completionHandler: { ok, _ in
            if ok, let id = newID {
                GalleryStore.shared.add(ShotRecord(id: id, number: number, date: Date(), meta: meta, look: look, stereo: name))
            } else { StereoStore.delete(name) }
            DispatchQueue.main.async {
                if ok { self.lastPhoto = thumb; self.shots += 1; self.save() }
                self.say(ok ? "3D READY" : "3D NOT SAVED", 2)
            }
        })
        return true
    }

    // MARK: share

    func shareStereo(_ r: ShotRecord, _ name: String) {
        guard !exporting else { return }
        exporting = true
        toast = "MAKING 3D"
        let views = stereoViews + 2, speed = stereoSpeed, gif = stereoOut == 1, swap = stereoSwap
        viewQ.async {
            let url = StereoStore.load(name, swap: swap, ctx: self.ciContext).flatMap {
                gif ? Wiggle.gif($0, views: views, speed: speed, ctx: self.ciContext) : Wiggle.video($0, views: views, speed: speed, ctx: self.ciContext)
            }
            DispatchQueue.main.async {
                self.exporting = false
                self.toast = ""
                if let url { ShareSheet.present([url]) } else { self.say("3D SHARE FAILED") }
            }
        }
    }

    // MARK: spatial photos taken with Apple's camera

    func openSpatialImport() {
        var c = PHPickerConfiguration(photoLibrary: .shared())
        c.filter = .images
        c.selectionLimit = 5
        let vc = PHPickerViewController(configuration: c)
        vc.delegate = SpatialPick.shared
        SpatialPick.shared.done = { [weak self] ids in self?.importSpatial(ids) }
        ShareSheet.top?.present(vc, animated: true)
    }

    private func importSpatial(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        toast = "MAKING 3D"
        let swap = stereoSwap
        processQ.async {
            var ok = 0, last = "NOT A SPATIAL PHOTO"
            for id in ids {
                guard let asset = GalleryStore.asset(id) else { last = "ALLOW PHOTOS ACCESS"; continue }
                let o = PHImageRequestOptions()
                o.isSynchronous = true; o.isNetworkAccessAllowed = true; o.version = .original; o.deliveryMode = .highQualityFormat
                var data: Data?
                PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) { d, _, _, _ in data = d }
                guard let data, let (l, r) = StereoPair.eyes(of: data) else { continue }
                // the files say which eye is which, so the L ⇄ R setting only marks them
                guard var p = StereoPair.build(a: l, b: r, hint: 1, bIsLeft: false, quarter: 0, ratio: nil, focus: CGPoint(x: 0.5, y: 0.55),
                                               swapped: swap, circle: 0, ctx: self.ciContext) else { last = "NO DEPTH FOUND"; continue }
                p.info.fixed = true
                guard let name = StereoStore.save(p) else { last = "3D NOT SAVED"; continue }
                ok += 1
                DispatchQueue.main.sync {
                    if GalleryStore.shared.items.contains(where: { $0.id == id }) { GalleryStore.shared.remove(id) }
                    self.shots += 1
                    GalleryStore.shared.add(ShotRecord(id: id, number: self.shots, date: Date(), meta: "3D • SPATIAL", look: "ORIGINAL", stereo: name))
                }
            }
            DispatchQueue.main.async {
                self.save()
                if ok > 0 { self.say("\(ok) ADDED", 2); self.openGallery() } else { self.say(last, 4) }
            }
        }
    }
}

final class SpatialPick: NSObject, PHPickerViewControllerDelegate {
    static let shared = SpatialPick()
    var done: (([String]) -> Void)?
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        done?(results.compactMap { $0.assetIdentifier })
    }
}
