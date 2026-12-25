import AppKit

/// DYNAMIC intro when Safelight opens, as on the iPhone and Windows: poured paint in dot matrix (PourCore.c, every core),
/// runs out until black, then "OSMK • SAFELIGHT" locks in the middle. A click or a key skips it.
extension MainView {
    func IntroTick() {
        guard let t0 = introAt else { return }
        let e = Date().timeIntervalSince(t0)
        if e >= PourFrame.length { EndIntro(); return }
        let W = bounds.width, H = bounds.height, s = px
        if W < 10 || H < 10 { return }
        let w = Int(W * s), h = Int(H * s)
        if introBm == nil || introBm!.width != w || introBm!.height != h { introBm = GBitmap(w, h, scale: s) }
        guard let bm = introBm, let data = bm.ctx.data else { return }
        let pitch: CGFloat = max(6, (S(8) * s).rounded())
        introPour.render(data.assumingMemoryBound(to: UInt8.self), stride: bm.ctx.bytesPerRow, w: bm.width, h: bm.height,
                         pitch: pitch, e: e, rgb: (Lit.r, Lit.g, Lit.b))
        // the small line, letters locking left to right, then fading
        let te = e - 1.95
        if te > 0 {
            let g = bm.graphics, line = "OSMK • BEWARE SAFELIGHT", n = line.count
            let p: CGFloat = max(2, (S(8) * 0.32).rounded())
            let shown = min(n, Int(te / 0.5 * Double(n)) + 1)
            let fade = 1 - min(max((e - 2.95) / 0.35, 0), 1), al = Int(255 * fade)
            let x = (W - Dots.width(line, p)) / 2, y = (H - Dots.height(p)) / 2
            let chars = Array(line)
            let a = String(chars.prefix(min(4, shown)))
            Dots.draw(g, a, x, y, p, GColor(a: al, 245, 245, 240))
            if shown > 5 { Dots.draw(g, " •", x + Dots.width("OSMK", p), y, p, GColor(a: al, 255, 46, 46)) }
            if shown > 6 { Dots.draw(g, String(chars[6..<shown]), x + Dots.width("OSMK • ", p), y, p, GColor(a: al, 185, 185, 180)) }
        }
        bm.touched()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        introLayer.frame = bounds; introLayer.contents = bm.image; introLayer.isHidden = false
        CATransaction.commit()
    }

    func EndIntro() {
        guard introAt != nil else { return }
        introAt = nil
        introLayer.isHidden = true; introLayer.contents = nil; introBm = nil
        Invalidate(); Glitch()
    }
}
