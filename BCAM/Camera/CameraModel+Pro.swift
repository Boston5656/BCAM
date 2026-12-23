import AVFoundation
import CoreImage
import Photos
import UIKit

// Video, option sub-menus, LUT favourites, 8/16-bit FX, flash and smooth zoom.
extension CameraModel {
    static let fxNames = ["OFF", "8BIT", "16BIT", "VHS", "COMPACT", "FILM"]
    static let flashNames = ["OFF", "AUTO", "ON"]
    static let vresNames = ["4K", "1080P"]
    static let fpsValues = [24, 30, 60]
    static let onOff = ["OFF", "ON"]
    /// What the on-screen dial / scroll strip do while FN is on (OFF = the same as without FN).
    static let fnTargets = ["OFF", "SHUTTER", "ISO", "EV", "WB", "LOOK", "FX", "MIST", "RATIO", "ZOOM"]
    static let actionTiles: Set<String> = ["HINATA", "GRIP", "LEARN", "LENSTEST", "BACKUP", "LUT+", "3DIMPORT", "GALLERY", "RESET", "ABOUT", "NAME", "WIDGET"]
    static let pillNames = ["DASH", "TEXT", "CLOCK", "SHOTS"]

    // MARK: - option sub-menu (small ••• list and big grid both open this)

    func openOptions(_ m: String) {
        guard !Self.actionTiles.contains(m), !optionList(m).isEmpty else { return }
        optionMode = m
        optionSel = currentOption(m)
        if let i = Self.modes.firstIndex(of: m) { mode = i }
        Haptics.tap()
    }

    func closeOptions() { optionMode = nil }

    /// FILE › PRORAW+HEIF needs ProRAW switched on in the photo output (it changes how the camera works, so only then).
    func applyProRAW() {
        let want = fileIdx == 3 || fileIdx == 5
        sessionQ.async {
            guard self.photoOut.isAppleProRAWSupported, self.photoOut.isAppleProRAWEnabled != want else { return }
            self.session.beginConfiguration()
            self.photoOut.isAppleProRAWEnabled = want
            self.session.commitConfiguration()
        }
    }

    func optionTitle(_ m: String) -> String {
        if m == "KNOB" { return ["", "FN + ", "HALF + "][max(0, min(2, gripSetupLayer))] + knobName(gripKnob) }
        return m == "MYGRIP" ? "MY GRIP" : (Self.tileTitles[m] ?? m)
    }

    func commitOption() {
        guard let m = optionMode else { return }
        pick(m, optionSel)
        if m == "QUICK" { Haptics.tick(); return }          // tick list: stays open until DONE
        optionMode = nil
        Haptics.tap()
    }

    func optionList(_ m: String) -> [String] {
        switch m {
        case "MODE": return Self.modeNames
        case "KNOB": return knobOptions
        case "MYGRIP": return deviceOptions.map { $0.name }
        case "MIST": return Mist.names
        case "3DVIEWS": return Wiggle.viewNames
        case "3DDEPTH": return StereoPair.depthNames
        case "3DSPEED": return Wiggle.speedNames
        case "3DOUT": return Wiggle.outNames
        case "3DSWAP": return ["L • R", "R • L"]
        case "CIRCLEBG": return Self.circleNames
        case "PILL": return Self.pillNames
        case "QUICK": return Self.quickPool.map { Self.tileTitles[$0] ?? $0 }
        case "BODY": return Theme.bodyNames
        case "DOTS": return Theme.dotNames
        case "SLIDER": return Self.stripTargets
        case "UI": return ["CAMERA", "PHONE"]
        case "SHUTFX": return Self.shutFxNames
        case "TIMER": return ["OFF", "3S", "10S"]
        case "EV": return Self.evValues.map { ($0 >= 0 ? "+" : "") + String(format: "%.1f EV", $0) }
        case "SHUTTER": return ["AUTO"] + shValues.map { Self.shutterLabel($0) }
        case "ISO": return ["AUTO"] + isoValues.map { "ISO \($0)" }
        case "WB": return Self.wbValues.map { $0 == 0 ? "AUTO" : "\($0)K" }
        case "LOOK": return lookOrder.map { (favLooks.contains(looks[$0].id) ? "★ " : "  ") + looks[$0].name }
        case "FX": return Self.fxNames
        case "GRAIN": return FilmFX.sizeNames
        case "GRAINAMT": return FilmFX.amountNames
        case "FLASH": return Self.flashNames
        case "RATIO": return Self.ratioNames
        case "FILE": return Self.files
        case "MP" where trioMode: return ["12MP", "48MP"]
        case "MP":
            var l = mpValues.map { "\(Self.mpOf($0))MP" }
            if !videoMode, !isFront, !backPhysical.isEmpty, !mpValues.contains(where: { Self.mpOf($0) >= 40 }) { l.append("48MP") }
            return l
        case "GRID": return Self.grids
        case "LENS", "ZOOM": return lenses.map { $0.label }
        case "WMARK": return WatermarkStyle.allCases.map { $0.label }
        case "WMTHEME": return WatermarkTheme.allCases.map { $0.label }
        case "VRES": return Self.vresNames
        case "FPS": return Self.fpsValues.map { "\($0) FPS" }
        case "KEEP", "FLIP", "SOUND", "FAVONLY", "GPS", "HDR": return Self.onOff
        case "LUTTURN": return ["ALL", "★ ONLY"]
        case "FNDIAL", "FNSTRIP": return Self.fnTargets
        default: return []
        }
    }

    func currentOption(_ m: String) -> Int {
        switch m {
        case "MODE": return captureMode
        case "KNOB":
            guard grip.knobs.indices.contains(gripKnob) else { return 0 }
            return grip.knobs[gripKnob].map[max(0, min(2, gripSetupLayer))]
        case "MYGRIP": return deviceOptions.firstIndex { $0.id == gripID } ?? 0
        case "MIST": return mistIdx
        case "3DVIEWS": return stereoViews
        case "3DDEPTH": return stereoDepth
        case "3DSPEED": return stereoSpeed
        case "3DOUT": return stereoOut
        case "3DSWAP": return stereoSwap ? 1 : 0
        case "CIRCLEBG": return circleBG
        case "PILL": return pillStyle
        case "BODY": return Theme.bodyIdx
        case "DOTS": return Theme.dotIdx
        case "SLIDER": return Self.stripTargets.firstIndex(of: stripTarget) ?? 0
        case "UI": return uiMode == "PHONE" ? 1 : 0
        case "SHUTFX": return shutFx
        case "TIMER": return timerSecs == 3 ? 1 : (timerSecs == 10 ? 2 : 0)
        case "EV": return evIdx
        case "SHUTTER": return shIdx
        case "ISO": return isoIdx
        case "WB": return wbIdx
        case "LOOK": return lookOrder.firstIndex(of: lookIdx) ?? 0
        case "FX": return fxIdx
        case "GRAIN": return FilmFX.size
        case "GRAINAMT": return FilmFX.amount
        case "FLASH": return flashIdx
        case "RATIO": return ratioIdx
        case "FILE": return fileIdx
        case "MP" where trioMode: return trioBig ? 1 : 0
        case "MP": return mpWant >= 40 && !mpValues.contains(where: { Self.mpOf($0) >= 40 }) ? optionList("MP").count - 1 : mpIdx
        case "GRID": return gridIdx
        case "LENS", "ZOOM": return max(0, lensIdx)
        case "WMARK": return wmStyle
        case "WMTHEME": return WatermarkTheme.current.rawValue
        case "VRES": return vresIdx
        case "FPS": return fpsIdx
        case "KEEP": return keepOriginal ? 1 : 0
        case "FLIP": return flipFront ? 1 : 0
        case "SOUND": return Sounds.shared.enabled ? 1 : 0
        case "GPS": return Locator.shared.on && Locator.shared.allowed ? 1 : 0
        case "FAVONLY": return favOnly ? 1 : 0
        case "HDR": return hdrOn ? 1 : 0
        case "LUTTURN": return favTurn ? 1 : 0
        case "FNDIAL": return Self.fnTargets.firstIndex(of: fnDial) ?? 0
        case "FNSTRIP": return Self.fnTargets.firstIndex(of: fnStrip) ?? 0
        default: return 0
        }
    }

    func pick(_ m: String, _ i: Int) {
        let n = optionList(m).count
        guard n > 0 else { return }
        let i = max(0, min(n - 1, i))
        let wasManual = manualActive
        switch m {
        case "MODE": if captureMode != i { setCaptureMode(i); animateModeKey() }
        case "KNOB": pickKnobOption(i)
        case "MYGRIP": pickDeviceOption(i)
        case "MIST": mistIdx = i; updatePreviewLook()
        case "3DVIEWS": stereoViews = i
        case "3DDEPTH": stereoDepth = i
        case "3DSPEED": stereoSpeed = i
        case "3DOUT": stereoOut = i
        case "3DSWAP": stereoSwap = i == 1
        case "CIRCLEBG": circleBG = i
        case "BODY": Theme.bodyIdx = i; skinTick += 1
        case "DOTS": Theme.dotIdx = i; skinTick += 1
        case "SLIDER": stripTarget = Self.stripTargets[i]
        case "QUICK":
            let q = Self.quickPool[i]
            let on = Set(quickItems).symmetricDifference([q])
            quickItems = Self.quickPool.filter { on.contains($0) }      // always listed in the same order
        case "UI": uiMode = i == 1 ? "PHONE" : "CAMERA"
        case "SHUTFX": shutFx = i
        case "TIMER": timerSecs = [0, 3, 10][i]
        case "PILL": pillStyle = i; if i == 1 { DispatchQueue.main.async { self.askText("PILL") } }
        case "EV": evIdx = i; applyExposure()
        case "SHUTTER": shIdx = i; manualChanged(from: wasManual) { applyExposure() }
        case "ISO": isoIdx = i; manualChanged(from: wasManual) { applyExposure() }
        case "WB": wbIdx = i; manualChanged(from: wasManual) { applyWB() }
        case "LOOK": lookIdx = lookOrder[i]; updatePreviewLook()
        case "FX": fxIdx = i; updatePreviewLook()
        case "GRAIN": FilmFX.size = i; objectWillChange.send()
        case "GRAINAMT": FilmFX.amount = i; objectWillChange.send()
        case "FLASH": flashIdx = i
        case "RATIO": ratioIdx = i
        case "FILE": fileIdx = i; applyProRAW()
        case "MP" where trioMode: setTrioBig(i == 1)
        case "MP":
            let label = optionList("MP")[i]
            mpWant = Int(label.dropLast(2)) ?? 24
            if mpValues.indices.contains(i) { mpIdx = i }
            if let r = resolveRoute(), r.0 !== activeDevice { applyRoute(animated: false) }
        case "GRID": gridIdx = i
        case "LENS", "ZOOM": selectLens(i)
        case "WMARK": wmStyle = i
        case "WMTHEME": WatermarkTheme.current = WatermarkTheme(rawValue: i) ?? .carbonGloss
        case "VRES": vresIdx = i; if videoMode { reconfigureForMode() }
        case "FPS": fpsIdx = i; if videoMode { reconfigureForMode() }
        case "KEEP": keepOriginal = i == 1
        case "FLIP": if flipFront != (i == 1) { stepMode("FLIP", 1) }
        case "SOUND": Sounds.shared.enabled = i == 1
        case "GPS":
            Locator.shared.on = i == 1
            if i == 1, !Locator.shared.allowed { if Locator.shared.status == .notDetermined { Locator.shared.ask() } else { permsOpen = true } }
        case "FAVONLY": favOnly = i == 1
        case "HDR": hdrOn = i == 1
        case "LUTTURN": favTurn = i == 1
        case "FNDIAL": fnDial = Self.fnTargets[i]
        case "FNSTRIP": fnStrip = Self.fnTargets[i]
        default: break
        }
        save()
    }

    // MARK: - LUT favourites

    /// STD first, then favourites, then (unless FAV ONLY) everything else.
    var lookOrder: [Int] {
        guard !looks.isEmpty else { return [0] }
        let fav = looks.indices.filter { $0 > 0 && favLooks.contains(looks[$0].id) }
        let rest = looks.indices.filter { $0 > 0 && !favLooks.contains(looks[$0].id) }
        return [0] + fav + (favOnly && !fav.isEmpty ? [] : rest)
    }

    func toggleFavorite(orderIndex: Int) {
        let order = lookOrder
        guard order.indices.contains(orderIndex), order[orderIndex] > 0 else { return }
        let id = looks[order[orderIndex]].id
        let keep = order[orderIndex]
        if favLooks.contains(id) { favLooks.remove(id) } else { favLooks.insert(id) }
        if let ni = lookOrder.firstIndex(of: keep) { optionSel = ni }
        store.set(Array(favLooks), forKey: "bcam.favLooks")
        Haptics.tick()
    }

    func stepLook(_ dir: Int) {
        // turning: ★ ONLY steps through STD + starred looks; ALL through every look (whatever the list shows)
        let fav = looks.indices.filter { $0 > 0 && favLooks.contains(looks[$0].id) }
        let rest = looks.indices.filter { $0 > 0 && !favLooks.contains(looks[$0].id) }
        let order = looks.isEmpty ? [0] : (favTurn && !fav.isEmpty ? [0] + fav : [0] + fav + rest)
        let pos = order.firstIndex(of: lookIdx) ?? 0
        lookIdx = order[((pos + dir) % order.count + order.count) % order.count]
        updatePreviewLook()
    }

    // MARK: - 8 / 16-bit FX

    /// Pixel blocks + reduced palette. Block size is relative to the frame width, so preview, photo and video match.
    /// `angle`: how far the frame is turned for viewing (VHS lines must run across the upright picture).
    static func applyFX(_ img: CIImage, level: Int, angle: Int = 0) -> CIImage {
        guard level > 0 else { return img }
        if level == 3 { return TapeFX.vhs(img, angle: angle) }
        if level == 4 { return TapeFX.compact(img, angle: angle) }
        if level == 5 { return FilmFX.film(img) }
        let e = img.extent
        let blocks: CGFloat = level == 1 ? 120 : 240
        let px = CIFilter(name: "CIPixellate")
        px?.setValue(img, forKey: kCIInputImageKey)
        px?.setValue(max(2, e.width / blocks), forKey: kCIInputScaleKey)
        px?.setValue(CIVector(x: e.minX, y: e.minY), forKey: kCIInputCenterKey)
        var out = px?.outputImage ?? img
        let po = CIFilter(name: "CIColorPosterize")
        po?.setValue(out, forKey: kCIInputImageKey)
        po?.setValue(level == 1 ? 5 : 10, forKey: "inputLevels")
        out = po?.outputImage ?? out
        return out.cropped(to: e)
    }

    // MARK: - flash

    var isFront: Bool { lenses.indices.contains(lensIdx) && lenses[lensIdx].device.position == .front }

    /// Front camera: white screen at full brightness instead of an LED.
    func wantsScreenFlash() -> Bool {
        guard isFront else { return false }
        return flashIdx == 2 || (flashIdx == 1 && liveISO > 640)
    }

    func photoFlashMode() -> AVCaptureDevice.FlashMode {
        let m: AVCaptureDevice.FlashMode = flashIdx == 2 ? .on : (flashIdx == 1 ? .auto : .off)
        return photoOut.supportedFlashModes.contains(m) ? m : .off
    }

    func screenFlash(on: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        if on {
            savedBrightness = scene.screen.brightness
            scene.screen.brightness = 1
            screenFlashOn = true
        } else {
            screenFlashOn = false
            if savedBrightness >= 0 { scene.screen.brightness = savedBrightness; savedBrightness = -1 }
        }
    }

    // MARK: - smooth zoom

    /// Pinch on the viewfinder: continuous, no ramp lag.
    func pinchZoom(base: CGFloat, scale: CGFloat) {
        zoom = clampZoom(base * scale)
        applyRoute(animated: false)
    }

    // MARK: - video

    func setVideoMode(_ on: Bool) {
        guard on != videoMode else { return }
        if isRecording { stopRecording() }
        videoMode = on
        if on {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.reconfigureForMode() }
            }
        } else {
            reconfigureForMode()
        }
        updateRenderRatio()
        save()
    }

    func presetForMode(_ dev: AVCaptureDevice) -> AVCaptureSession.Preset {
        guard videoMode else { return .photo }
        if vresIdx == 0, dev.supportsSessionPreset(.hd4K3840x2160) { return .hd4K3840x2160 }
        return .hd1920x1080
    }

    func reconfigureForMode() {
        guard let d = device else { return }
        let wantAudio = videoMode && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let fps = Self.fpsValues[max(0, min(Self.fpsValues.count - 1, fpsIdx))]
        sessionQ.async {
            self.session.beginConfiguration()
            let preset = self.presetForMode(d)
            if self.session.canSetSessionPreset(preset) { self.session.sessionPreset = preset }
            if wantAudio {
                if self.audioInput == nil, let mic = AVCaptureDevice.default(for: .audio),
                   let inp = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(inp) {
                    self.session.addInput(inp); self.audioInput = inp
                }
                if !self.session.outputs.contains(self.audioOut), self.session.canAddOutput(self.audioOut) {
                    self.audioOut.setSampleBufferDelegate(self, queue: self.videoQ)
                    self.session.addOutput(self.audioOut)
                }
            } else {
                if let a = self.audioInput { self.session.removeInput(a); self.audioInput = nil }
                if self.session.outputs.contains(self.audioOut) { self.session.removeOutput(self.audioOut) }
            }
            self.session.commitConfiguration()
            if self.videoMode { self.applyFrameRate(d, fps: fps) }
            DispatchQueue.main.async { self.applyExposure(); self.applyWB() }
        }
    }

    /// sessionQ
    func applyFrameRate(_ d: AVCaptureDevice, fps: Int) {
        let ok = d.activeFormat.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate }
        guard ok, (try? d.lockForConfiguration()) != nil else { return }
        let dur = CMTime(value: 1, timescale: CMTimeScale(fps))
        d.activeVideoMinFrameDuration = dur
        d.activeVideoMaxFrameDuration = dur
        d.unlockForConfiguration()
    }

    func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        let angle = captureAngle
        let torch = flashIdx == 2 && !isFront
        let r = Self.ratios[ratioIdx], shape = CGFloat(r.0) / CGFloat(r.1), round: Int? = isCircle ? circleBG : nil
        recStart = Date()
        isRecording = true
        Sounds.shared.playFocus()
        Haptics.shutter()
        sessionQ.async {
            if torch, let d = self.device, d.hasTorch, (try? d.lockForConfiguration()) != nil {
                d.torchMode = .on; d.unlockForConfiguration()
            }
        }
        videoQ.async {
            self.recordAngle = angle - self.connAngle     // frames may already be upright in PHONE mode
            self.recordRatio = shape; self.recordCircle = round
            self.writerState = 1          // start on next video frame
        }
    }

    func stopRecording() {
        isRecording = false
        Haptics.shutter()
        Sounds.shared.playFocus()
        sessionQ.async {
            if let d = self.device, d.hasTorch, d.torchMode == .on, (try? d.lockForConfiguration()) != nil {
                d.torchMode = .off; d.unlockForConfiguration()
            }
        }
        videoQ.async { self.finishWriter() }
    }

    /// videoQ
    func appendVideo(_ full: CIImage, _ sb: CMSampleBuffer) {
        // same shape as the viewfinder shows (even pixel counts for the encoder)
        let e = full.extent
        var w = min(e.width, e.height * recordRatio), h = w / recordRatio
        if e.width - w < 4 && e.height - h < 4 { w = e.width; h = e.height }
        w = (w / 2).rounded(.down) * 2; h = (h / 2).rounded(.down) * 2
        var img = full.cropped(to: CGRect(x: (e.midX - w / 2).rounded(), y: (e.midY - h / 2).rounded(), width: w, height: h))
        if let c = recordCircle { img = CircleMask.apply(img, background: c == 1 ? 1 : 0) }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        if writerState == 1 {
            let w = Int(img.extent.width), h = Int(img.extent.height)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("BCAM_\(Int(Date().timeIntervalSince1970)).mov")
            guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mov) else { writerState = 0; return }
            if let l = Locator.shared.current { wr.metadata = [Locator.movie(l)] }
            let vi = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h])
            vi.expectsMediaDataInRealTime = true
            vi.transform = CGAffineTransform(rotationAngle: recordAngle * .pi / 180)
            let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vi, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
            if wr.canAdd(vi) { wr.add(vi) }
            var ai: AVAssetWriterInput?
            if session.outputs.contains(audioOut) {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000, AVEncoderBitRateKey: 128000])
                a.expectsMediaDataInRealTime = true
                if wr.canAdd(a) { wr.add(a); ai = a }
            }
            guard wr.startWriting() else { writerState = 0; return }
            wr.startSession(atSourceTime: pts)
            assetWriter = wr; videoInput = vi; audioWriterInput = ai; pixelAdaptor = ad; writerURL = url
            writerState = 2
        }
        guard writerState == 2, let vi = videoInput, vi.isReadyForMoreMediaData, let ad = pixelAdaptor,
              let pool = ad.pixelBufferPool else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let buf = pb else { return }
        let src = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        ciContext.render(src, to: buf, bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buf), height: CVPixelBufferGetHeight(buf)),
                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        ad.append(buf, withPresentationTime: pts)
    }

    /// videoQ
    func appendAudio(_ sb: CMSampleBuffer) {
        guard writerState == 2, let a = audioWriterInput, a.isReadyForMoreMediaData else { return }
        a.append(sb)
    }

    /// videoQ
    func finishWriter() {
        guard writerState == 2, let wr = assetWriter, let url = writerURL else { writerState = 0; return }
        writerState = 3
        videoInput?.markAsFinished()
        audioWriterInput?.markAsFinished()
        let number = shots + 1
        let lookName = looks.indices.contains(lookIdx) ? looks[lookIdx].name : "STD"
        let meta = "VIDEO • " + Self.vresNames[max(0, min(1, vresIdx))] + " \(Self.fpsValues[max(0, min(2, fpsIdx))])P"
        let place = Locator.shared.current
        wr.finishWriting {
            self.videoQ.async {
                self.assetWriter = nil; self.videoInput = nil; self.audioWriterInput = nil; self.pixelAdaptor = nil
                self.writerState = 0
            }
            guard wr.status == .completed else { return }
            var newID: String?
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .video, fileURL: url, options: nil)
                req.location = place
                newID = req.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { ok, _ in
                try? FileManager.default.removeItem(at: url)
                guard ok, let id = newID else { return }
                GalleryStore.shared.add(ShotRecord(id: id, number: number, date: Date(), meta: meta, look: lookName))
                DispatchQueue.main.async { self.shots += 1; self.save() }
            })
        }
    }

    var recordingTime: String {
        let t = Int(Date().timeIntervalSince(recStart))
        return String(format: "%02d:%02d", t / 60, t % 60)
    }
}

// MARK: - dot-matrix keys
extension CameraModel {
    static let stripTargets = ["ZOOM", "EV", "SHUTTER", "ISO", "WB", "LOOK"]
    static let shutFxNames = ["RED", "GLITCH"]
    static let focalStops: [CGFloat] = [13, 16, 24, 28, 35, 50, 100, 135, 200]

    var isFrontLens: Bool { lenses.indices.contains(lensIdx) && lenses[lensIdx].device.position == .front }
    var focalNow: CGFloat { 24 * zoom / max(zoomBase, 0.01) }
    func setFocal(_ f: CGFloat) { setZoom(f / 24 * zoomBase) }

    // MARK: PHONE mode
    /// Upright PHONE layout → frames rotated 90° (portrait) for both cameras; otherwise back camera 0°, front follows its observer.
    func applyPhoneAngle() {
        // The capture stays landscape on every lens (lens hops can't reset it); the renderer turns the picture instead.
        renderer.turn = uiMode == "PHONE" && phonePortrait
        updateRenderRatio()
    }

    /// Smooth zoom for touch sliders: short ramps instead of jumping the factor on every finger move.
    func slideZoom(_ z: CGFloat) {
        zoom = clampZoom(z)
        guard let route = resolveRoute() else { return }
        if route.0 !== activeDevice { applyRoute(animated: false); return }
        let target = route.1, want = route.0
        sessionQ.async {
            guard let d = self.device, d === want, (try? d.lockForConfiguration()) != nil else { return }   // factor belongs to this lens only
            defer { d.unlockForConfiguration() }
            d.ramp(toVideoZoomFactor: max(d.minAvailableVideoZoomFactor, min(d.maxAvailableVideoZoomFactor, target)), withRate: 24)
        }
    }

    func applyOrientation() {
        AppDelegate.mask = uiMode == "PHONE" ? [.portrait, .landscapeRight] : .landscapeRight
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if uiMode != "PHONE" { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in } }
        }
    }

    /// SHOOTING key: honours the self-timer (press again to cancel).
    func phoneShoot() {
        if countdownEnd != nil { countdownEnd = nil; Haptics.tick(); return }
        if backToCamera() { return }
        if timerSecs > 0 && !videoMode && !isRecording {
            let end = Date().addingTimeInterval(TimeInterval(timerSecs))
            countdownEnd = end
            for k in 0..<timerSecs { DispatchQueue.main.asyncAfter(deadline: .now() + Double(k)) { if self.countdownEnd == end { Haptics.tap(); Sounds.shared.safe("count") } } }
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(timerSecs)) {
                guard self.countdownEnd == end else { return }
                self.countdownEnd = nil; self.shotAt = Date(); self.shoot()
            }
            return
        }
        shotAt = Date()
        shoot()
    }

    /// Focus key = half press: focus + exposure lock; press again to release.
    func toggleAFLock() {
        guard !cameraResting else { return }
        if afLocked {
            afLocked = false
            sessionQ.async { [weak self] in
                guard let d = self?.device, (try? d.lockForConfiguration()) != nil else { return }
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                if d.exposureMode == .locked, d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                d.unlockForConfiguration()
            }
            Haptics.tick()
            return
        }
        afLocked = true
        tapFocus(afTarget ?? CGPoint(x: 0.5, y: 0.5))
        Sounds.shared.playFocus(); Haptics.tap()
        sessionQ.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.afLocked, let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
            if !self.manualActive, d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
            d.unlockForConfiguration()
        }
    }

    /// Focal length (35 mm equivalent) of what the back camera currently frames.
    var focalText: String {
        guard lenses.indices.contains(lensIdx) else { return "--MM" }
        if lenses[lensIdx].device.position == .front { return "FRONT" }
        if trioMode { return "TRIO" }
        return "\(Int((24 * zoom / max(zoomBase, 0.01)).rounded()))MM"
    }

    /// Scroll strip: one ridge = one step of its target.
    func stripStep(_ d: Int) {
        if fnStrip != "OFF", fnActive() { fnStep(fnStrip, d); Haptics.tick(); return }   // FN on: the strip's second job
        stripUntil = Date().addingTimeInterval(1.2); stripShown = stripTarget
        if stripTarget == "ZOOM" { setZoom(zoom * pow(1.06, CGFloat(d))) }
        else { stepMode(stripTarget, d); save() }
        Haptics.tick()
        objectWillChange.send()
    }

    /// Top display: what the strip is changing (for a moment), otherwise the usual readout.
    var topDisplay: String {
        if Date() < stripUntil { return stripShown == "ZOOM" ? focalText : label(stripShown) }
        if galleryOpen || settingsOpen || gripSetupOpen || menuOpen { return topText }
        return program + " " + topText          // P / S / M first (swipe the display to change)
    }

    /// ● key: PHOTO → VIDEO → 3D → 3DCAM (in sub-menus / gallery / settings it still selects).
    func modeKey() {
        if optionMode != nil || galleryOpen || settingsOpen || gripSetupOpen { nextMode(); return }
        if menuOpen { activateQuick(quickSel); return }
        guard !isRecording else { Haptics.tick(); return }
        setCaptureMode((captureMode + 1) % Self.modeNames.count)
        animateModeKey()
    }

    func animateModeKey() {
        let t = Date()
        modeAnimAt = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { if self.modeAnimAt == t { self.modeAnimAt = nil } }
    }

    /// 0…1 position of the setting the dial controls (for the water fill).
    var dialFraction: Double {
        let m = currentMode
        let n = optionList(m).count
        guard n > 1 else { return 0.5 }
        return Double(max(0, min(n - 1, currentOption(m)))) / Double(n - 1)
    }

    func askText(_ kind: String) {
        promptText = kind == "NAME" ? ledName : pillText
        promptKind = kind
    }

    /// Keep only characters the 5×7 font can show; split ボ → ホ゛ so katakana with dakuten works.
    static func dotSafe(_ s: String, max n: Int) -> String {
        var out = ""
        for u in s.decomposedStringWithCanonicalMapping.uppercased().unicodeScalars {
            var ch = Character(u)
            if u.value == 0x3099 { ch = "゛" } else if u.value == 0x309A { ch = "゜" }
            if ch == " " || Font7.has(ch) { out.append(ch) }
            if out.count >= n { break }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    func commitPrompt() {
        guard let k = promptKind else { return }
        if k == "NAME" {
            let s = Self.dotSafe(promptText, max: 12)
            ledName = s.isEmpty ? "ホ゛ストン" : s
        } else {
            let s = Self.dotSafe(promptText, max: 24)
            pillText = s.isEmpty ? "BOSTON" : s
            pillStyle = 1
        }
        promptKind = nil
    }
}
