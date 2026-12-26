import AppKit
import QuartzCore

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
                         pitch: pitch, e: e, rgb: (Lit.b, Lit.g, Lit.r))     // the bitmap keeps blue first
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

// MARK: - POUR: the change of photo, as the intro's paint
// The old photo melts into dots, the paint pours over it, then (once the new one is drawn) drains off on a slant;
// behind the drain the new photo already sits in dots, then it comes back whole. All the pixel work is in C
// (PourCore.c) on every core; one frame is a few milliseconds.
final class PourState {
    var at: Double = 0, seed = 0.0, ready: Double?
    var old: CGImage?, new: CGImage?
    var oldPx: [UInt8] = [], newPx: [UInt8] = [], pick: [UInt8] = []
    var cols = 0, rows = 0
    var sheets: [UInt8] = [], field: [Float] = []
    var out: GBitmap?, dots: GBitmap?, paint: GBitmap?
}

extension MainView {
    /// Starts the change from the photo shown now (nothing when there is none, or while cropping).
    func StartPour(from old: CGImage?) {
        guard let old, introAt == nil, screen == "edit", !Cropping, photoRect.width > S(80), photoRect.height > S(60) else { return }
        let p = PourState()
        p.at = CACurrentMediaTime(); p.seed = Double.random(in: 0...40); p.old = old
        pour = p
        pourAt = p.at
    }

    func EndPour() {
        pour = nil; pourAt = nil
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pourLayer.isHidden = true; pourLayer.contents = nil
        CATransaction.commit()
        Dirty(.Photo)
    }

    /// A picture squeezed to one pixel a dot (fitted as on the screen, black round it), 4 bytes a cell.
    private func PourCells(_ img: CGImage, _ cols: Int, _ rows: Int, _ box: CGSize) -> [UInt8] {
        guard let bm = GBitmap(cols, rows, scale: 1) else { return [] }
        let g = bm.graphics
        g.ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); g.ctx.fill(CGRect(x: 0, y: 0, width: cols, height: rows))
        let k = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
        let w = CGFloat(img.width) * k * CGFloat(cols) / box.width, h = CGFloat(img.height) * k * CGFloat(rows) / box.height
        g.drawImage(img, CGRect(x: (CGFloat(cols) - w) / 2, y: (CGFloat(rows) - h) / 2, width: w, height: h), quality: .medium)
        guard let data = bm.ctx.data else { return [] }
        let src = data.assumingMemoryBound(to: UInt8.self), bpr = bm.ctx.bytesPerRow
        var out = [UInt8](repeating: 0, count: cols * rows * 4)
        for y in 0..<rows { for x in 0..<(cols * 4) { out[y * cols * 4 + x] = src[y * bpr + x] } }
        return out
    }

    func PourTick() {
        guard let p = pour else { pourAt = nil; return }
        if Cropping || screen != "edit" { EndPour(); return }
        let e = CACurrentMediaTime() - p.at
        let box = photoRect, s = px
        let w = Int(box.width * s), h = Int(box.height * s)
        if w < 16 || h < 16 { EndPour(); return }
        let pitch: Float = Float(max(6, (S(4.5) * s).rounded()))
        let cols = Int(Float(w) / pitch) + 1, rows = Int(Float(h) / pitch) + 1
        if p.cols != cols || p.rows != rows {
            p.cols = cols; p.rows = rows
            p.oldPx = p.old.map { PourCells($0, cols, rows, box.size) } ?? []
            p.newPx = p.new.map { PourCells($0, cols, rows, box.size) } ?? []
            let ss = Int(pour_sheet_size(Int32(cols), Int32(rows)))
            p.sheets = [UInt8](repeating: 0, count: ss * 4); p.field = [Float](repeating: 0, count: cols * rows)
            p.pick = [UInt8](repeating: 0, count: cols * rows)
        }
        // the new photo, as soon as it is drawn
        if p.new == nil, let img = shown ?? original, img !== p.old {
            p.new = img; p.ready = e; p.newPx = PourCells(img, cols, rows, box.size)
        }
        if p.new == nil && e > 3 { EndPour(); return }
        let drainAt = p.ready.map { max(0.36, $0 + 0.05) } ?? 1e9
        let du = max(0, min(1, (e - drainAt) / 0.42)), fadeOut = max(0, min(1, (e - drainAt - 0.42) / 0.15))
        if fadeOut >= 1 { EndPour(); return }
        let g0 = max(0, min(1, (e - 0.03) / 0.2)), grow = Float(g0 * g0 * (3 - 2 * g0))
        let drain = du > 0 ? du * du * 1.4 - 0.2 : -1
        let inA = max(0, min(1, 1 - e / 0.16))
        // which cells the paint has drained from: there the new photo shows
        if drain >= 0 && !p.newPx.isEmpty {
            let ca = 0.82, sa = 0.57, span = Double(cols) * ca + Double(rows) * sa
            for j in 0..<rows { for i in 0..<cols { p.pick[j * cols + i] = (Double(i) * ca + Double(j) * sa) / span < drain + 0.06 ? 1 : 0 } }
        }
        func bm(_ b: inout GBitmap?) -> GBitmap? {
            if b == nil || b!.width != w || b!.height != h { b = GBitmap(w, h, scale: s) }
            return b
        }
        guard let out = bm(&p.out), let dots = bm(&p.dots), let paint = bm(&p.paint),
              let dd = dots.ctx.data, let pd = paint.ctx.data, !p.oldPx.isEmpty else { EndPour(); return }
        let c32 = Int32(cols), r32 = Int32(rows), w32 = Int32(w), h32 = Int32(h), bands = 8
        let rad: Float = pitch * 0.42
        // 1 · the photo in dots
        let dst = dd.assumingMemoryBound(to: UInt8.self), dstr = Int32(dots.ctx.bytesPerRow)
        p.oldPx.withUnsafeBufferPointer { a in p.newPx.withUnsafeBufferPointer { b in p.pick.withUnsafeBufferPointer { k in
            guard let ab = a.baseAddress else { return }
            let bb = b.baseAddress, kb = k.baseAddress
            DispatchQueue.concurrentPerform(iterations: bands) { n in
                pour_dots(dst, dstr, w32, h32, Int32(h * n / bands), Int32(h * (n + 1) / bands), ab, bb, drain >= 0 ? kb : nil, c32, r32, pitch, rad)
            }
        } } }
        dots.touched()
        // 2 · the paint (blue first: the bitmap's order)
        let t = p.seed + e * 3.6
        let pdst = pd.assumingMemoryBound(to: UInt8.self), pstr = Int32(paint.ctx.bytesPerRow), lit = Lit
        let ss = Int(pour_sheet_size(c32, r32))
        p.sheets.withUnsafeMutableBufferPointer { sp in
            guard let sb = sp.baseAddress else { return }
            DispatchQueue.concurrentPerform(iterations: 4) { k in pour_sheet(sb + ss * k, c32, r32, t, drain, Int32(k)) }
            p.field.withUnsafeMutableBufferPointer { fp in
                guard let fb = fp.baseAddress else { return }
                pour_combine_bg(sb, fb, c32, r32, drain, 0)
                DispatchQueue.concurrentPerform(iterations: bands) { n in
                    pour_raster(pdst, pstr, w32, h32, Int32(h * n / bands), Int32(h * (n + 1) / bands), fb, c32, r32, pitch, grow, lit.b, lit.g, lit.r)
                }
            }
        }
        paint.touched()
        // 3 · together: the whole old photo melting, the dots, the paint, the whole new photo coming back
        let g = out.graphics, sz = CGRect(x: 0, y: 0, width: box.width, height: box.height)
        g.ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1)); g.ctx.fill(sz)
        func whole(_ img: CGImage?, _ a: Double) {
            guard let img, a > 0 else { return }
            let k = min(box.width / CGFloat(img.width), box.height / CGFloat(img.height))
            let iw = CGFloat(img.width) * k, ih = CGFloat(img.height) * k
            g.drawImage(img, CGRect(x: (box.width - iw) / 2, y: (box.height - ih) / 2, width: iw, height: ih), quality: .medium, alpha: CGFloat(a))
        }
        whole(p.old, inA)
        g.drawImage(dots.image, sz, quality: .none, alpha: CGFloat(1 - max(inA, fadeOut)))
        g.drawImage(paint.image, sz, quality: .none)
        whole(p.new, fadeOut)
        out.touched()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        pourLayer.contents = out.image; pourLayer.contentsScale = s; pourLayer.isHidden = false
        pourLayer.frame = photoRect.offsetBy(dx: -screenRect.minX, dy: -screenRect.minY)
        CATransaction.commit()
    }
}
