import AVFoundation
import ImageIO
import SwiftUI

// TRIO: one press, three separate photos – 0.5X, 1X and tele.
// 12MP: all lenses in the same moment (the triple camera hands out one photo per lens).
// 48MP: iOS gives that to one lens at a time, so the lenses follow each other; the one on the screen goes first.

/// sessionQ only: the three 48MP photos on their way.
struct TrioRun {
    let job: ShotJob
    let lenses: [AVCaptureDevice]
    let angle: CGFloat
    var next = 0
    var wait: Int64 = 0                     // the photo we are waiting for
    var step = 0                            // a late timer must not push a newer step
    var taken = 0
}

extension CameraModel {
    /// The camera TRIO looks through: wide open, so that all three pictures are on the screen.
    func trioRoute() -> (AVCaptureDevice, CGFloat)? {
        if trioBig, let u = backPhysical.first?.dev { return (u, 1) }
        return trioDevice.map { ($0, 1) }
    }

    /// Size of the 1X and tele pictures inside the widest one.
    var trioFrames: [(label: String, part: CGFloat)] {
        guard let sw = trioDevice?.virtualDeviceSwitchOverVideoZoomFactors.map({ CGFloat(truncating: $0) }), sw.count >= 2, let a = sw.first, let b = sw.last, a > 1, b > a else { return [] }
        return [("1X", 1 / a), (Self.zoomLabel(b / a), 1 / b)]
    }

    func setTrioBig(_ on: Bool) {
        guard trioBig != on, !trioBusy else { return }
        trioBig = on
        UserDefaults.standard.set(on, forKey: "bcam.trioBig")
        guard trioMode else { return }
        renderer.beginHop()
        applyRoute(animated: false)
        say(on ? "TRIO • 48MP ONE BY ONE" : "TRIO • 12MP SAME MOMENT")
    }

    func shootTrio(_ job: ShotJob) {
        let angle = captureAngle
        if trioBig {
            guard backPhysical.count >= 3 else { say("TRIO NEEDS 3 LENSES"); return }
            trioBusy = true
            toast = "HOLD STILL 1/3"
            sessionQ.async {
                self.trioRun = TrioRun(job: job, lenses: self.backPhysical.map { $0.dev }, angle: angle)
                self.trioNext()
            }
        } else {
            sessionQ.async { self.trioTogether(job, angle) }
        }
    }

    // MARK: 12MP, one moment

    /// sessionQ
    private func trioTogether(_ job: ShotJob, _ angle: CGFloat) {
        guard session.isRunning, trioPairOn, photoOut.isVirtualDeviceConstituentPhotoDeliveryEnabled, let d = device, d.constituentDevices.count >= 3,
              let c = photoOut.connection(with: .video), c.isActive else {
            DispatchQueue.main.async { self.say("TRIO NOT READY") }
            return
        }
        if c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        var why = ""
        for attempt in 0..<3 {                                      // the system may refuse a combination: plainer ones follow
            var id: Int64 = 0
            let no = BCTry {
                let s = self.trioSettings(job)
                if attempt > 0 { s.isAutoVirtualDeviceFusionEnabled = false }
                s.virtualDeviceConstituentPhotoDeliveryEnabledDevices = d.constituentDevices
                s.photoQualityPrioritization = attempt == 2 ? .speed : .balanced
                id = s.uniqueID
                self.jobs[id] = job
                self.photoOut.capturePhoto(with: s, delegate: self)
            }
            guard let no else { return }
            jobs[id] = nil
            why = no
        }
        DispatchQueue.main.async { self.say("TRIO REFUSED • " + String(why.uppercased().prefix(90)), 8) }
    }

    private func trioSettings(_ job: ShotJob) -> AVCapturePhotoSettings {
        let codec: AVVideoCodecType = job.heif ? .hevc : .jpeg
        let s = photoOut.availablePhotoCodecTypes.contains(codec) ? AVCapturePhotoSettings(format: [AVVideoCodecKey: codec]) : AVCapturePhotoSettings()
        if photoOut.isShutterSoundSuppressionSupported { s.isShutterSoundSuppressionEnabled = true }
        s.flashMode = .off
        return s
    }

    /// sessionQ: one of the photos of a press; the lens it came from decides its number and focal length.
    func trioPart(_ photo: AVCapturePhoto, _ job: ShotJob) -> ShotJob {
        var j = job
        j.focal = ((photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any])?[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber)?.intValue ?? 0
        let id = photo.resolvedSettings.uniqueID
        trioGot[id, default: 0] += 1
        if trioRun?.wait == id { trioRun?.taken += 1; j.number = job.number + max(0, (trioRun?.next ?? 1) - 1) }
        else { j.number = job.number + (photo.sourceDeviceType == .builtInUltraWideCamera ? 0 : (photo.sourceDeviceType == .builtInWideAngleCamera ? 1 : 2)) }
        return j
    }

    /// sessionQ: everything this capture had to give is here.
    func trioCaptured(_ id: Int64) {
        let n = trioGot[id] ?? 0
        trioGot[id] = nil; jobs[id] = nil
        if trioRun?.wait == id { trioNext(); return }
        DispatchQueue.main.async { self.say(n >= 3 ? "3 PHOTOS" : (n == 0 ? "TRIO FAILED" : "ONLY \(n) OF 3")) }
    }

    // MARK: 48MP, one after the other

    /// sessionQ: opens the next lens, or finishes.
    private func trioNext() {
        guard var run = trioRun else { return }
        guard run.next < run.lenses.count, !resting, session.isRunning else { trioEnd(); return }
        let d = run.lenses[run.next]
        run.next += 1; run.step += 1; run.wait = 0
        let step = run.step, k = run.next
        trioRun = run
        if k > 1 { DispatchQueue.main.async { if self.trioBusy { self.toast = "HOLD STILL \(k)/3" } } }
        if device !== d {
            configure(d)
            if (try? d.lockForConfiguration()) != nil { d.cancelVideoZoomRamp(); d.videoZoomFactor = 1; d.unlockForConfiguration() }
            trioSettle(step, since: CACurrentMediaTime(), least: 0.3)
        } else {
            trioSettle(step, since: CACurrentMediaTime(), least: 0)        // already on the screen: at once
        }
        sessionQ.asyncAfter(deadline: .now() + 9) { if self.trioRun?.step == step { self.trioNext() } }          // never get stuck
    }

    /// sessionQ: waits until exposure and focus stand still.
    private func trioSettle(_ step: Int, since t: CFTimeInterval, least: Double) {
        guard let run = trioRun, run.step == step, let d = device else { return }
        guard !resting, session.isRunning else { trioEnd(); return }
        let e = CACurrentMediaTime() - t, live = photoOut.connection(with: .video)?.isActive == true
        let busy = least > 0 && (d.isAdjustingExposure || d.isAdjustingFocus)
        if !live || e < least || (busy && e < 1.8) {
            guard e < 5 else { trioNext(); return }
            sessionQ.asyncAfter(deadline: .now() + 0.03) { self.trioSettle(step, since: t, least: least) }
            return
        }
        if let c = photoOut.connection(with: .video), c.isVideoRotationAngleSupported(run.angle) { c.videoRotationAngle = run.angle }
        var id: Int64 = 0
        let no = BCTry {
            let s = self.trioSettings(run.job)
            s.maxPhotoDimensions = self.photoOut.maxPhotoDimensions
            s.photoQualityPrioritization = .balanced
            id = s.uniqueID
            self.jobs[id] = run.job
            self.trioRun?.wait = id
            self.photoOut.capturePhoto(with: s, delegate: self)
        }
        if no != nil { jobs[id] = nil; trioNext(); return }
        if run.next > 1 { DispatchQueue.main.async { Haptics.shutter(); Sounds.shared.playShutter() } }
    }

    /// sessionQ
    private func trioEnd() {
        let n = trioRun?.taken ?? 0
        trioRun = nil
        DispatchQueue.main.async {
            self.trioBusy = false
            self.renderer.beginHop()
            self.applyRoute(animated: false)            // back to the wide view
            self.say(n >= 3 ? "3 PHOTOS • 48MP" : (n == 0 ? "TRIO FAILED" : "ONLY \(n) OF 3"))
            Haptics.middle()
        }
    }
}

/// Dotted frames over the live picture: what the 1X and the tele photo will show.
struct TrioFrames: View {
    let frames: [(label: String, part: CGFloat)]
    var body: some View {
        Canvas { ctx, s in
            for (i, f) in frames.enumerated() {
                let ink = i == 0 ? Theme.lit : Theme.accent
                let w = s.width * f.part, h = s.height * f.part
                let box = CGRect(x: (s.width - w) / 2, y: (s.height - h) / 2, width: w, height: h)
                let gap: CGFloat = i == 0 ? 6 : 4, r: CGFloat = i == 0 ? 1.1 : 0.9
                let nx = max(2, Int((w / gap).rounded())), ny = max(2, Int((h / gap).rounded()))
                var dots = Path(), shade = Path()
                func dot(_ x: CGFloat, _ y: CGFloat) {
                    shade.addEllipse(in: CGRect(x: x - r - 0.6, y: y - r - 0.6, width: r * 2 + 1.2, height: r * 2 + 1.2))
                    dots.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                }
                for k in 0...nx { let x = box.minX + w * CGFloat(k) / CGFloat(nx); dot(x, box.minY); dot(x, box.maxY) }
                for k in 1..<ny { let y = box.minY + h * CGFloat(k) / CGFloat(ny); dot(box.minX, y); dot(box.maxX, y) }
                ctx.fill(shade, with: .color(.black.opacity(0.45)))
                ctx.fill(dots, with: .color(ink))
                // name: inside the big frame, next to the small one
                var px = EPix(EPix.w(f.label), 7, ESkin(.black))
                let tone = px.ink(ink)
                px.text(f.label, 0, 0, tone)
                let q: CGFloat = 1.3, pw = CGFloat(px.cols) * q, ph = 7 * q
                let at = i == 0 ? CGPoint(x: box.minX + 9, y: box.minY + 8) : CGPoint(x: box.maxX + 9, y: box.midY - ph / 2)
                ctx.fill(Path(roundedRect: CGRect(x: at.x - 4, y: at.y - 3, width: pw + 8, height: ph + 6), cornerRadius: (ph + 6) / 2), with: .color(.black.opacity(0.55)))
                px.draw(ctx, at: at, pitch: q)
            }
        }
        .allowsHitTesting(false)
    }
}
