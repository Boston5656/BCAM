import AVFoundation
import SwiftUI

// MARK: - Camera Control (the side button) — iOS draws its own overlay; we give it OSMK's settings and echo them in dots.

/// Needed for the controls to work at all. Called on the main queue.
final class OSMKControlsDelegate: NSObject, AVCaptureSessionControlsDelegate {
    weak var cam: CameraModel?
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) { cam?.ccActive = true; cam?.ccNote("ACTIVE") }
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) { cam?.ccFull = true; cam?.ccNote("FULL+") }
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) { cam?.ccFull = false; cam?.ccNote("FULL-") }
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) { cam?.ccActive = false; cam?.ccFull = false; cam?.ccNote("INACTIVE") }
}

/// What the meter saw: shutter and ISO that give a normal exposure now, and the light as EV (ISO 100).
struct MeterReading: Equatable {
    var sh: Double
    var iso: Int
    var ev: Double
    var at: Date
    var text: String { "\(CameraModel.shutterLabel(sh)) • ISO\(iso)" }
    var evText: String { String(format: "EV %.1f", ev) }
}

extension CameraModel {
    static let ccOrder = ["SPEED", "ISO", "WB", "EV", "COLOR"]

    /// sessionQ, once.
    func setupControls() {
        guard session.supportsControls else { return }
        ccDelegate.cam = self
        session.setControlsDelegate(ccDelegate, queue: .main)
    }

    /// sessionQ, inside the configuration block of configure(): (re)builds the pickers only when their lists changed.
    func installControlsLocked(_ dev: AVCaptureDevice) {
        guard session.supportsControls else { return }
        let fmt = dev.activeFormat
        var isos = Self.isoStops.filter { Float($0) >= fmt.minISO - 0.5 && Float($0) <= fmt.maxISO + 0.5 }
        let lo = Int(fmt.minISO.rounded()), hi = Int(fmt.maxISO.rounded())
        if isos.first != lo { isos.insert(lo, at: 0) }
        if isos.last != hi { isos.append(hi) }
        let minD = fmt.minExposureDuration.seconds, maxD = fmt.maxExposureDuration.seconds
        let shs = Self.shutterStops.filter { $0 >= minD * 0.99 && $0 <= maxD * 1.01 }
        let lookNames = ccLookNames
        let want: [String: (String, [String])] = [
            "SPEED": ("timer", ["AUTO"] + shs.map { Self.shutterLabel($0) }),
            "ISO": ("camera.aperture", ["AUTO"] + isos.map { "\($0)" }),
            "WB": ("thermometer.sun", Self.wbValues.map { $0 == 0 ? "AUTO" : "\($0)K" }),
            "EV": ("plusminus.circle", Self.evValues.map { ($0 >= 0 ? "+" : "") + String(format: "%.1f", $0) }),
            "COLOR": ("paintpalette", lookNames.isEmpty ? ["STD"] : lookNames)]
        guard want.mapValues({ $0.1 }) != ccTitles else { return }
        for c in session.controls { session.removeControl(c) }
        var made: [String: AVCaptureIndexPicker] = [:]
        for key in Self.ccOrder {
            guard let item = want[key] else { continue }
            let sym = item.0, titles = item.1
            let title = key == "COLOR" ? "OSMK COLOR" : key
            let p = AVCaptureIndexPicker(title, symbolName: sym, localizedIndexTitles: titles)
            p.setActionQueue(.main) { [weak self] i in self?.controlPicked(key, i) }
            guard session.canAddControl(p) else { break }
            session.addControl(p)
            made[key] = p
        }
        ccTitles = want.mapValues { $0.1 }
        DispatchQueue.main.async { self.ccPickers = made; self.syncControls() }
    }

    /// main: the look list changed → rebuild the COLOR picker (cheap: nothing else in the session changes).
    func refreshControls() {
        sessionQ.async {
            guard self.session.supportsControls, let d = self.device else { return }
            self.session.beginConfiguration()
            self.installControlsLocked(d)
            self.session.commitConfiguration()
        }
    }

    /// main: put the pickers on the values the camera has now (after a dial / strip / meter change).
    func syncControls() {
        func put(_ k: String, _ i: Int) {
            guard let p = ccPickers[k], i >= 0, i < p.localizedIndexTitles.count, p.selectedIndex != i else { return }
            p.selectedIndex = i
        }
        put("SPEED", shIdx); put("ISO", isoIdx); put("WB", wbIdx); put("EV", evIdx); put("COLOR", lookIdx)
    }

    /// main: a value chosen with the side button. Our dots echo it and lock it in.
    func controlPicked(_ key: String, _ i: Int) {
        ccPickAt = Date(); ccNote("PICK " + key)
        let w = manualActive
        switch key {
        case "SPEED": guard i != shIdx else { return }; shIdx = i; manualChanged(from: w) { applyExposure() }; ccEcho("SHUTTER")
        case "ISO": guard i != isoIdx else { return }; isoIdx = i; manualChanged(from: w) { applyExposure() }; ccEcho("ISO")
        case "WB": guard i != wbIdx else { return }; wbIdx = i; manualChanged(from: w) { applyWB() }; ccEcho("WB")
        case "EV": guard i != evIdx else { return }; evIdx = i; applyExposure(); ccEcho("EV")
        case "COLOR":
            guard i != lookIdx, looks.indices.contains(i) else { return }
            lookIdx = i; updatePreviewLook(); toast = ""; say("OSMK COLOR — " + looks[i].name, 1.6); save(); return
        default: return
        }
        save()
    }

    /// main: remember a signal from iOS (TEMPORARY log on screen).
    func ccNote(_ s: String) {
        ccEvents.append((s, Date()))
        if ccEvents.count > 4 { ccEvents.removeFirst(ccEvents.count - 4) }
        ccTick()
    }

    /// main, 10× a second: best guess of iOS's step. A value being slid = step 1; the bar open with no value moving
    /// for a moment = step 2 (iOS's menu). To be checked on the phone with the log below.
    func ccTick() {
        let now = Date()
        let step = ccInUse && now.timeIntervalSince(ccPickAt) > 1.0 && now.timeIntervalSince(ccEvents.last(where: { $0.0 == "FULL+" || $0.0 == "ACTIVE" })?.1 ?? .distantPast) > 0.6 ? 2 : 1
        if step != ccStep { ccStep = step }
        // no running clock in the text: it changes only when a signal arrives (cheap)
        let lines = ccEvents.reversed().enumerated().map { "\($0.offset == 0 ? ">" : " ") \($0.element.0)" }
        let log = "ACT \(ccActive ? 1 : 0) FULL \(ccFull ? 1 : 0) STEP \(ccStep)\n" + lines.joined(separator: "\n")
        if log != ccLog { ccLog = log }
    }

    private func ccEcho(_ m: String) {
        if let i = Self.modes.firstIndex(of: m) { mode = i }
        say(label(m), 1.4)
        objectWillChange.send()
    }

    // MARK: - METER (in the notch): tap = measure · tap twice = use it · hold = back to AUTO

    /// The exposure the camera is aiming at right now, as shutter + ISO on this lens's stops.
    func measure() -> MeterReading? {
        let sh0 = liveShutter, iso0 = Double(liveISO)
        guard sh0.isFinite, sh0 > 0, iso0.isFinite, iso0 > 0 else { return nil }
        let off = Double(meterOffset).isFinite ? Double(meterOffset) : 0
        let ev0 = Double(Self.evValues[evIdx])
        // what is needed for a normal picture (plus the EV the user set): scale the light by the offset
        var need = sh0 * iso0 * pow(2, -(off - ev0))
        if !need.isFinite || need <= 0 { need = sh0 * iso0 }
        let isos = isoValues.isEmpty ? [Int(iso0.rounded())] : isoValues
        let shs = shValues.isEmpty ? [sh0] : shValues
        // keep ISO low: the slowest shutter that is still safe to hold (1/60, or 1/(2×focal-ish) on tele)
        let hand = zoom > 2.5 ? 1.0 / 250 : 1.0 / 60
        var iso = isos.first ?? 100
        for v in isos { iso = v; if need / Double(v) >= hand { break } }
        let shWant = need / Double(iso)
        let sh = shs.min { abs(log($0 / shWant)) < abs(log($1 / shWant)) } ?? shWant
        let ap = Double(aperture > 0 ? aperture : 1.8)
        let ev = log2(ap * ap / shWant) - log2(Double(iso) / 100)
        return MeterReading(sh: sh, iso: iso, ev: ev, at: Date())
    }

    /// Live EV of the scene (for the idle notch).
    var liveEV: Double? {
        let sh = liveShutter, iso = Double(liveISO), ap = Double(aperture > 0 ? aperture : 1.8)
        guard sh.isFinite, sh > 0, iso.isFinite, iso > 0 else { return nil }
        let off = Double(meterOffset).isFinite ? Double(meterOffset) : 0
        return log2(ap * ap / sh) - log2(iso / 100) - off
    }

    func meterTap() {
        let now = Date()
        let second = now.timeIntervalSince(meterTapAt) < 0.32
        meterTapAt = second ? .distantPast : now
        if second { meterApply(); return }
        guard let r = measure() else { Haptics.tick(); return }
        meterRead = r
        Sounds.shared.safe("tap")
        Haptics.tap()
    }

    func meterApply() {
        guard let r = meterRead ?? measure(), !shValues.isEmpty, !isoValues.isEmpty else { Haptics.tick(); return }
        let w = manualActive
        shIdx = 1 + (shValues.indices.min { abs(log(shValues[$0] / r.sh)) < abs(log(shValues[$1] / r.sh)) } ?? 0)
        isoIdx = 1 + (isoValues.indices.min { abs(log(Double(isoValues[$0]) / Double(r.iso))) < abs(log(Double(isoValues[$1]) / Double(r.iso))) } ?? 0)
        if let m = Self.modes.firstIndex(of: "SHUTTER") { mode = m }
        manualChanged(from: w) { applyExposure() }
        meterRead = nil
        save()
        syncControls()
        say("METER • SET " + r.text, 2)
        Sounds.shared.safe("lock")
        Feel.shared.latch()
    }

    func meterAuto() {
        let w = manualActive
        shIdx = 0; isoIdx = 0
        if let m = Self.modes.firstIndex(of: "EV") { mode = m }
        manualChanged(from: w) { applyExposure() }
        meterRead = nil
        save()
        syncControls()
        say("METER • AUTO", 1.6)
        Sounds.shared.safe("reset")
        Haptics.middle()
    }
}
