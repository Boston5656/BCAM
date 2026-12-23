import AVFoundation
import Foundation

// Quick menu (swipe the setting key right → left) and resting the camera while Setting / Gallery covers the picture.

struct QuickRow: Identifiable, Equatable {
    enum Kind { case option, page }
    let id: String
    let title: String
    let value: String
    let kind: Kind
}

extension CameraModel {
    static let quickDefault = ["MODE", "EV", "SHUTTER", "ISO", "WB", "LOOK", "FX", "MIST", "FLASH", "RATIO", "TIMER"]
    /// Everything that may be put in the quick menu.
    static let quickPool = modes + ["MIST", "TIMER", "3DVIEWS", "3DSPEED", "3DDEPTH", "CIRCLEBG", "SLIDER", "SHUTFX", "PILL", "BODY", "DOTS"]
    static let quickPages = ["UI", "SETTINGS", "GALLERY", "HINATA", "GRIP SETUP", "REST"]

    /// The user's own rows first, then the fixed ones.
    var quickRows: [QuickRow] {
        let own = quickItems.map { QuickRow(id: $0, title: Self.tileTitles[$0] ?? $0, value: tileValue($0), kind: .option) }
        let fixed = Self.quickPages.map { p in
            QuickRow(id: p, title: p == "UI" ? "UI MODE" : p, value: p == "UI" ? uiMode : "›", kind: .page)
        }
        return own + fixed
    }

    var quickCurrent: QuickRow? {
        let r = quickRows
        return r.indices.contains(quickSel) ? r[quickSel] : nil
    }

    /// Setting key swiped: open (or close) the quick menu, with a short glitch on the key.
    func quickSwipe() {
        let t = Date()
        quickAnimAt = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { if self.quickAnimAt == t { self.quickAnimAt = nil } }
        Haptics.tap()
        if menuOpen { menuOpen = false; return }
        optionMode = nil; lensCaseOpen = false; gripSetupOpen = false
        galleryOpen = false; settingsOpen = false
        quickSel = quickItems.firstIndex(of: currentMode) ?? 0
        menuOpen = true
    }

    func moveQuick(_ dir: Int) {
        let n = quickRows.count
        quickSel = ((quickSel + dir) % n + n) % n
        if let q = quickCurrent, let i = Self.modes.firstIndex(of: q.id) { mode = i }   // the dial keeps this setting afterwards
    }

    func activateQuick(_ i: Int) {
        let rows = quickRows
        guard rows.indices.contains(i) else { return }
        quickSel = i
        let q = rows[i]
        if q.kind == .option { openOptions(q.id); return }
        menuOpen = false
        switch q.id {
        case "UI": pick("UI", uiMode == "PHONE" ? 0 : 1); Haptics.tap()
        case "SETTINGS": openSettings()
        case "GALLERY": openGallery()
        case "REST": startRest()
        case "HINATA": hinataOpen = true
        default: openGrip()
        }
    }

    // MARK: - lens case with the dial

    static var lensCatalog: [String?] { [nil] + LensProfile.all.map { Optional($0.name) } }

    func stepLensCase(_ dir: Int) {
        let l = Self.lensCatalog
        let cur = l.firstIndex(where: { $0 == lensName }) ?? 0
        mountLens(l[max(0, min(l.count - 1, cur + dir))])
    }

    // MARK: - rest: no camera while a full page covers the picture

    var cameraResting: Bool { (galleryOpen || settingsOpen || edit != nil || restOn || gripSetupOpen || (hinataOpen && !hinataAR)) && !isRecording }

    /// Shutter pressed on a full page → back to the camera first (no photo is taken).
    func backToCamera() -> Bool {
        if restShown { endRest(); return true }
        if hinataOpen, edit == nil, export == nil { hinataOpen = false; Haptics.tap(); Sounds.shared.safe("fold"); return true }   // shutter in HINATA = back to shooting
        if edit != nil || export != nil || permsOpen || widgetOpen || testOpen || backupOpen || lesson != nil { return true }                  // shutter / volume keys do nothing while a photo is being edited
        guard cameraResting else { return false }
        galleryOpen = false; settingsOpen = false; gripSetupOpen = false; optionMode = nil
        Haptics.tap()
        return true
    }

    /// Setting → Gallery closes one page and opens the other: look only at where things end up.
    func restCheck() {
        guard !restPending else { return }
        restPending = true
        DispatchQueue.main.async { self.restPending = false; self.applyRest() }
    }

    private func applyRest() {
        let rest = cameraResting
        Locator.shared.sync(!rest)
        guard rest != resting else { return }
        resting = rest
        if rest {
            sessionQ.async {
                if self.session.isRunning { self.session.stopRunning() }
                DispatchQueue.main.async { if self.resting { self.hist = [Float](repeating: 0, count: 64) } }
            }
            return
        }
        renderer.beginHop()                 // hold the last picture, fade into the live one
        sessionQ.async {
            if !self.session.isRunning, !self.session.inputs.isEmpty { self.session.startRunning() }
        }
        applyRoute(animated: false)         // zoom / exposure may have been changed while the camera was off
        if !afLocked { applyExposure() }
        applyWB()
    }
}
