import Combine
import Foundation

/// Sounds of the camera pages. Looks at what has changed instead of at who changed it,
/// so dial, grip, quick menu, setting pages and swipes all sound right. Silent while recording.
final class CameraSound {
    private struct Snap {
        var now: [String: Int] = [:]        // everything that is either on / off or a position
        var edit = false
    }
    private var last: Snap?
    private var waiting = false
    private var bag: AnyCancellable?

    func attach(_ cam: CameraModel) {
        guard bag == nil else { return }
        Sounds.shared.prepareSafe()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak cam] in       // saved settings are read by then
            guard let self, let cam else { return }
            self.last = self.look(cam)
            self.bag = cam.objectWillChange.sink { [weak self, weak cam] _ in
                guard let self, !self.waiting else { return }
                self.waiting = true
                DispatchQueue.main.async { [weak self, weak cam] in
                    guard let self else { return }
                    self.waiting = false
                    if let cam { self.check(cam) }
                }
            }
        }
    }

    private func look(_ c: CameraModel) -> Snap {
        var s = Snap()
        s.edit = c.edit != nil || c.restShown
        var n: [String: Int] = [:]
        n["gallery"] = c.galleryOpen ? 1 : 0; n["settings"] = c.settingsOpen ? 1 : 0; n["case"] = c.lensCaseOpen ? 1 : 0
        n["quick"] = c.menuOpen ? 1 : 0; n["grip"] = c.gripSetupOpen ? 1 : 0
        n["options"] = c.optionMode.map { (CameraModel.quickPool.firstIndex(of: $0) ?? 0) + 1 } ?? 0
        n["kind"] = c.trioMode ? 4 : c.stereoMode ? (c.stereoCam ? 3 : 2) : (c.videoMode ? 1 : 0)
        n["front"] = c.isFront ? 1 : 0; n["ui"] = c.uiMode == "PHONE" ? 1 : 0; n["skin"] = c.skinTick
        n["lens"] = c.lensName.map { (CameraModel.lensCatalog.firstIndex(of: Optional($0)) ?? 98) + 1 } ?? 0
        n["sh"] = c.shIdx; n["iso"] = c.isoIdx; n["ev"] = c.evIdx; n["wb"] = c.wbIdx
        n["look"] = c.lookIdx; n["fx"] = c.fxIdx; n["mist"] = c.mistIdx; n["flash"] = c.flashIdx; n["ratio"] = c.ratioIdx; n["mark"] = c.wmStyle
        n["grid"] = c.gridIdx; n["file"] = c.fileIdx; n["mp"] = c.mpIdx; n["vres"] = c.vresIdx; n["fps"] = c.fpsIdx; n["timer"] = c.timerSecs
        n["circle"] = c.circleBG; n["shutfx"] = c.shutFx; n["keep"] = c.keepOriginal ? 1 : 0; n["mirror"] = c.flipFront ? 1 : 0
        n["fav"] = c.favLooks.count; n["items"] = c.quickItems.count; n["lock"] = c.afLocked ? 1 : 0
        n["focal"] = Int((log2(Double(max(1, c.focalNow))) * 10).rounded())
        n["full"] = c.galleryFull ? 1 : 0; n["zoom"] = Int(c.galleryZoom.rounded()); n["photo"] = c.gallerySel
        n["tile"] = c.settingsSel; n["knob"] = c.gripSel; n["page"] = c.settingsPage; n["pick"] = c.optionSel; n["row"] = c.quickSel; n["mode"] = c.mode; n["tab"] = c.phoneTab; n["layer"] = c.gripSetupLayer
        s.now = n
        return s
    }

    private func check(_ c: CameraModel) {
        let s = look(c)
        guard let old = last else { last = s; return }
        last = s
        guard !s.edit, !old.edit, !c.isRecording else { return }
        let d = Set(s.now.keys.filter { s.now[$0] != old.now[$0] })
        guard !d.isEmpty else { return }
        func v(_ k: String) -> Int { s.now[k] ?? 0 }
        func on(_ k: String) -> Bool { d.contains(k) && v(k) > 0 }
        func off(_ k: String) -> Bool { d.contains(k) && v(k) == 0 }
        let a = Sounds.shared

        // a page opens
        if on("gallery") { a.safe("gopen"); return }
        if on("settings") { a.safe("sopen"); return }
        if on("case") { a.safe("case1"); return }
        if on("quick") { a.safe("quick1"); return }
        if on("grip") { a.safe("unfold"); return }
        if on("options") { a.safe("menu\(v("options") % 13)"); return }

        // something about the camera changes
        if d.intersection(["sh", "iso", "ev", "wb", "look", "fx", "mist", "ratio", "grid", "mark", "flash"]).count > 4 { a.safe("reset"); return }
        if d.contains("kind") { a.safe("kind\(v("kind"))"); return }
        if d.contains("front") { a.safe("turnover"); return }
        if d.contains("ui") { a.safe("flip"); return }
        if d.contains("skin") { a.safe("skin"); return }
        if d.contains("lens") { a.safe(v("lens") == 0 ? "unmount" : "mount"); return }
        for (k, family, mode) in [("sh", "shut", "SHUTTER"), ("iso", "iso", "ISO"), ("ev", "ev", "EV"), ("wb", "wb", "WB")] where d.contains(k) {
            let middle = k == "ev" ? 9 : 0                                // EV 0 / AUTO
            if v(k) == middle { a.safe("zero"); return }
            a.safeStep(family, Double(v(k)) / Double(max(1, c.optionList(mode).count - 1)))
            return
        }
        if d.contains("look") { a.safe("film\(v("look") % 4)"); return }
        if d.contains("fx") { a.safe("bit\(v("fx") % 5)"); return }
        if d.contains("mist") { a.safe("glass\(v("mist") % 4)"); return }
        if d.contains("ratio") { a.safe("ratio\(v("ratio") % 5)"); return }
        if d.contains("mark") { a.safe("stamp\(v("mark") % 5)"); return }
        if d.contains("flash") { a.safe("flash\(v("flash") % 3)"); return }
        if d.contains("fav") { a.safe("star"); return }
        if d.contains("items") { a.safe(v("items") > (old.now["items"] ?? 0) ? "split1" : "split0"); return }
        if off("lock") { a.safe("free"); return }
        for k in ["grid", "file", "mp", "vres", "fps", "timer", "circle", "shutfx"] where d.contains(k) { a.safe("tab\(v(k) % 4)"); return }
        for k in ["keep", "mirror"] where d.contains(k) { a.safe(v(k) > 0 ? "split1" : "split0"); return }

        // a page closes
        if off("gallery") { a.safe("gclose"); return }
        if off("settings") { a.safe("sclose"); return }
        if off("case") { a.safe("case0"); return }
        if off("quick") { a.safe("quick0"); return }
        if off("options") || off("grip") { a.safe("fold"); return }

        // moving around
        if d.contains("focal") { a.safeStep("focal", min(1, max(0, (Double(v("focal")) / 10 - 3.6) / 4))); return }
        if d.contains("full") { a.safe(v("full") > 0 ? "zoom1" : "zoom0"); return }
        if d.contains("zoom") { a.safe(v("zoom") > (old.now["zoom"] ?? 1) ? "zoom1" : "zoom0"); return }
        if d.contains("photo") { a.safe("page\(v("photo") % 6)"); return }
        if d.contains("page") { a.safe("page\(v("page") % 6)"); return }
        if d.contains("layer") { a.safe("tab\(v("layer") % 4)"); return }
        if d.contains("tab") { a.safe("point\(v("tab") % 5)"); return }
        for k in ["pick", "row", "mode", "tile", "knob"] where d.contains(k) { a.safeStep("step", Double(v(k) % 12) / 11.5); return }
    }
}
