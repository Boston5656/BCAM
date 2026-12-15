import SwiftUI
import Foundation
import QuartzCore

// Lens case drawing: flat side view in dots (front element to the LEFT, mount to the right), cards,
// and the two landscape PHONE screens (LENS | ZOOM).

enum LensInk {
    static func hx(_ v: Int) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    static let orange = hx(0xff8a1e)
    static let glass = hx(0x4f7299), glassDeep = hx(0x2c4460)
    static let sep = Color(white: 0.2)
}

extension Font3 {
    static let more: [Character: String] = [
        "D": "110101101101110", "G": "011100101101011", "H": "101101111101101", "I": "111010010010111", "K": "101101110101101",
        "U": "101101101101111", "V": "101101101101010", "W": "101101111111101", "Y": "101101010010010", "/": "001001010100100", "·": "000000010000000"]
}

extension DotPix {
    /// 3×5 text with the extra letters the lens tags need.
    mutating func text3x(_ s: String, _ x: Int, _ y: Int, _ c: Color) {
        var cx = x
        for ch in s {
            if let g = Font3.raw[ch] ?? Font3.more[ch] { for (k, b) in g.enumerated() where b == "1" { set(cx + k % 3, y + k / 3, c) } }
            cx += 4
        }
    }

    static let star = ["..X..", "XXXXX", ".XXX.", ".X.X."]

    /// Flat side view of a lens. `s` = dots per unit, shrunk so the body fits `maxLen`.
    mutating func lensArt(_ L: LensProfile, _ cx: Double, _ cy: Int, _ s0: Double, _ maxLen: Double) {
        let s = min(s0, maxLen / (L.h * 1.7))
        let len = Int((L.h * s * 1.7).rounded()), rad = Int((L.r * s).rounded())
        guard len > 2, rad > 1 else { return }
        let x0 = Int((cx - Double(len) / 2).rounded()), x1 = x0 + len
        let ink = L.white ? LensInk.hx(0xf3f3ef) : LensInk.hx(0xcfcfca)
        let fill = L.white ? LensInk.hx(0xd9d9d4) : LensInk.hx(0x2f2f2d)
        let rib = L.white ? LensInk.hx(0x3a3a38) : LensInk.hx(0x8c8c87)
        let secs: [(Double, Double, Double)] = [(0, 0.1, 1.06), (0.1, 0.9, 1), (0.9, 1, 0.8)]
        func rAt(_ u: Double) -> Double {
            for q in secs where u >= q.0 && u <= q.1 { return Double(rad) * q.2 }
            return Double(rad)
        }
        let bands: [(Double, Double)] = L.prime ? [(0.24, 0.5)] : [(0.16, 0.44), (0.54, 0.66)]
        for x in x0...x1 {
            let u = Double(x - x0) / Double(len), r = Int(rAt(u).rounded())
            for y in -r...r {
                var c = fill
                if abs(y) == r { c = ink }
                else if bands.contains(where: { u >= $0.0 && u <= $0.1 }) && abs(y) < r - 1 && (x - x0) % 2 == 0 { c = rib }
                set(x, cy + y, c)
            }
        }
        func seam(_ u: Double) {
            let x = Int((Double(x0) + u * Double(len)).rounded())
            let r = Int(max(rAt(u - 0.001), rAt(u + 0.001)).rounded())
            for y in -r...r { set(x, cy + y, ink) }
        }
        for u in [0, 0.1, 0.9, 1] { seam(u) }
        for b in bands { seam(b.0); seam(b.1) }
        let xr = Int((Double(x0) + Double(len) * 0.12).rounded())
        for y in (-rad + 1)..<rad { set(xr, cy + y, Theme.red) }                       // red ring near the front
        if L.foot {                                                                       // tripod collar + foot
            let fx0 = Int((Double(x0) + Double(len) * 0.7).rounded()), fx1 = Int((Double(x0) + Double(len) * 0.8).rounded())
            let r = rad + 1, fh = Int((Double(rad) * 0.7).rounded())
            for x in fx0...max(fx0, fx1) { set(x, cy - r, ink); set(x, cy + r, ink) }
            for y in r..<(r + fh) { set(fx0 + 1, cy + y, ink); set(fx1 - 1, cy + y, ink) }
            for x in (fx0 - 3)...(fx1 + 3) { set(x, cy + r + fh, ink) }
        }
        if L.hood {                                                                       // hood out in front
            let hl = Int((s * 1.3).rounded()), hr = Int((Double(rad) * 1.18).rounded())
            for x in (x0 - hl)...x0 { set(x, cy - hr, ink); set(x, cy + hr, ink) }
            for y in -hr...hr { set(x0 - hl, cy + y, ink) }
        }
        let gr = Int((Double(rad) * 0.86).rounded())                                     // front glass: convex curve
        let bulge = L.bulb ? max(2, Int((s * 0.6).rounded())) : max(1, Int((s * 0.3).rounded()))
        for y in -gr...gr {
            let q = Double(y) / Double(max(1, gr))
            let x = Int((Double(x0) - Double(bulge) * (1 - q * q).squareRoot()).rounded())
            set(x, cy + y, LensInk.glass)
            if abs(y) < gr / 2 { set(x + 2, cy + y, LensInk.glassDeep) }
        }
        set(x0 - bulge + 1, cy - Int((Double(gr) * 0.45).rounded()), .white)
    }

    /// "FREE" (no lens): a little ruler glyph.
    mutating func freeGlyph(_ cx: Int, _ cy: Int, _ half: Int) {
        for x in -half...half { set(cx + x, cy + 3, Theme.litMid) }
        for x in stride(from: -half, through: half, by: 4) { for y in 0..<(x % 8 == 0 ? 5 : 3) { set(cx + x, cy + 2 - y, Theme.lit) } }
    }

    /// The lens drawn as large as it fits inside a box and centred in it — hood, bulging glass and tripod foot included.
    mutating func lensArtFit(_ L: LensProfile, x: Int, y: Int, w: Int, h: Int) {
        guard w > 8, h > 6 else { return }
        let front = L.hood ? 1.3 : (L.bulb ? 0.6 : 0.3)                          // sticks out in front of the body
        let upU = L.r * (L.hood ? 1.18 : 1.06), downU = L.foot ? L.r * 1.7 : upU
        let s = min(5, Double(w - 4) / (L.h * 1.7 + front), Double(h - 4) / (upU + downU))
        let cx = Double(x) + Double(w) / 2 + front * s / 2
        let cy = Double(y) + Double(h - 1) / 2 + (upU - downU) * s / 2
        lensArt(L, cx, Int(cy.rounded()), s, .greatestFiniteMagnitude)
    }

    /// Card for a wide screen (portrait pill): art on the left, name · tag · MP on the right.
    mutating func lensCardWide(_ name: String?, mounted: Bool, fav: Bool, off: Int, big: Bool) {
        let L = LensProfile.named(name), H = rows
        let side = H / 2 + 2, tx0 = Int(Double(cols) * 0.5), tx = off + tx0       // keep clear of the pill's round ends
        let nm = name ?? "FREE"
        let sc = big && tx0 + nm.count * 12 - 2 <= cols - side ? 2 : 1
        if let L { lensArtFit(L, x: off + side, y: 2, w: tx0 - side - 8, h: H - 4) }
        else { freeGlyph(off + (side + tx0 - 8) / 2, H / 2, 14) }
        let y0 = (H - (sc * 7 + 14)) / 2
        if sc == 2 { text7x2(nm, tx, y0, mounted ? Theme.accent : Theme.lit) } else { text7(nm, tx, y0, mounted ? Theme.accent : Theme.lit) }
        text3x(L?.tag ?? "13-200 ZOOM", tx, y0 + sc * 7 + 3, Theme.litMid)
        let m = L?.mpText ?? "48-12MP"
        text3x(m, tx, y0 + sc * 7 + 9, (L?.lowMP ?? false) ? LensInk.orange : Theme.litMid)
        if fav { bitmap(Self.star, tx + Font3.w(m) + 3, y0 + sc * 7 + 9, Theme.accent) }
    }

    /// Card for a squarish screen: art on top, name, MP + ★ below — everything centred. Double-size name where it fits.
    mutating func lensCardTall(_ name: String?, mounted: Bool, fav: Bool, off: Int, top: Int = 8, big: Bool = true) {
        let L = LensProfile.named(name), cx = off + cols / 2
        let nm = name ?? "FREE"
        let sc = big && rows >= 50 && nm.count * 12 - 2 <= cols - 4 ? 2 : 1
        let yName = rows - 8 - sc * 7 - 1
        if let L { lensArtFit(L, x: off + 3, y: top, w: cols - 6, h: yName - top - 2) }
        else { freeGlyph(cx, (top + yName) / 2 - 2, 16) }
        let c = mounted ? Theme.accent : Theme.lit
        if sc == 2 { text7x2(nm, cx - (nm.count * 12 - 2) / 2, yName, c) } else { text7(nm, cx - DotPix.w7(nm) / 2, yName, c) }
        let m = L?.mpText ?? "48-12MP", w = Font3.w(m) + (fav ? 7 : 0), x0 = cx - w / 2
        text3x(m, x0, rows - 6, (L?.lowMP ?? false) ? LensInk.orange : Theme.litMid)
        if fav { bitmap(Self.star, x0 + Font3.w(m) + 2, rows - 6, Theme.accent) }
    }
}

/// Swipe state for a row of lens cards (reference type so the Canvas can ease it frame by frame).
final class LensCarousel {
    var pos: Double = 0
    var drag: Double = 0          // in dots
    var dragging = false
    var until = Date.distantPast  // page shown until (screens that flip back to their status page)
    private var t = CACurrentMediaTime()

    /// Ease toward the mounted lens; returns the offset of card k in dots.
    func step(_ items: [String?], mounted: String?, width: Int) {
        let i = Double(items.firstIndex(where: { $0 == mounted }) ?? 0)
        let now = CACurrentMediaTime(), dt = min(0.1, max(0, now - t)); t = now
        if !dragging { pos += (i - pos) * (1 - exp(-dt * 14)); if abs(i - pos) < 0.002 { pos = i } }   // time-based ease, same feel at 60 / 120 Hz
    }
    func off(_ k: Int, _ width: Int) -> Int { Int(((Double(k) - pos) * Double(width) + drag).rounded()) }

    /// Touch was cancelled: put the card straight back in the middle.
    func cancel() { dragging = false; drag = 0; until = .distantPast }

    /// Finger lifted: move one card if dragged far enough; returns the lens to mount.
    func release(_ items: [String?], mounted: String?, width: Int) -> String?? {
        dragging = false
        let cur = items.firstIndex(where: { $0 == mounted }) ?? 0
        pos -= drag / Double(width)
        var n = cur
        if drag < -Double(width) * 0.12 { n = min(items.count - 1, cur + 1) }
        else if drag > Double(width) * 0.12 { n = max(0, cur - 1) }
        drag = 0
        return n != cur ? .some(items[n]) : .none
    }
}

// MARK: - landscape PHONE: LENS screen (swipe = next lens, tap = all lenses)

struct PhoneLensScreen: View {
    @ObservedObject var cam: CameraModel
    @State private var car = LensCarousel()
    @State private var startX: CGFloat?
    @GestureState private var touching = false
    private let cols = 76, rows = 44

    var body: some View {
        GeometryReader { g in
            let p = min(g.size.width / CGFloat(cols + 2), g.size.height / CGFloat(rows + 2))
            ZStack {
                RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous).fill(Color(white: 0.012))
                    .overlay(RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { _ in
                    Canvas { ctx, size in draw(ctx, size) }
                }
                .clipShape(RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .updating($touching) { _, s, _ in s = true }
                .onChanged { v in
                    if startX == nil { startX = v.startLocation.x; car.dragging = true }
                    car.drag = Double((v.location.x - (startX ?? 0)) / p)
                }
                .onEnded { _ in
                    startX = nil
                    if case .some(let n) = car.release(cam.lensItems, mounted: cam.lensName, width: cols) { cam.mountLens(n) }
                })
            .simultaneousGesture(TapGesture().onEnded { if !cam.lensCaseOpen { cam.lensCaseOpen = true; Haptics.tap() } })      // tap = all lenses
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in car.cancel(); cam.lensCaseOpen = true; Haptics.tap() })
            .onChange(of: touching) { _, on in
                if !on { DispatchQueue.main.async { if startX != nil { startX = nil; car.cancel() } } }  // cancelled swipe left the card off centre
            }
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        var px = DotPix(cols, rows)
        let items = cam.lensItems
        car.step(items, mounted: cam.lensName, width: cols)
        for (k, n) in items.enumerated() {
            let off = car.off(k, cols)
            guard abs(off) < cols else { continue }
            px.lensCardTall(n, mounted: n == cam.lensName, fav: n.map { cam.favLenses.contains($0) } ?? false, off: off)
        }
        px.text3x("LENS", 3, 2, Theme.accent)
        let cur = items.firstIndex(where: { $0 == cam.lensName }) ?? 0
        let pg = "\(cur + 1)/\(items.count)"; px.text3x(pg, cols - 3 - Font3.w(pg), 2, Color(white: 0.4))
        px.draw(ctx, size, shape: .rect, pad: 1)
    }
}

// MARK: - landscape PHONE: ZOOM screen (big focal, MP, ruler held to the mounted lens)

struct PhoneZoomScreen: View {
    @ObservedObject var cam: CameraModel
    @State private var startX: CGFloat?
    @State private var startZoom: CGFloat = 1
    @State private var ease = Ease(rate: 20)
    private let cols = 76, rows = 44
    private let span = 1.2

    var body: some View {
        GeometryReader { g in
            let p = min(g.size.width / CGFloat(cols + 2), g.size.height / CGFloat(rows + 2))
            ZStack {
                RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous).fill(Color(white: 0.012))
                    .overlay(RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                    .shadow(color: .white.opacity(0.5), radius: 0, x: 0, y: 1.5)
                TimelineView(.animation) { _ in
                    Canvas { ctx, size in draw(ctx, size) }
                }
                .clipShape(RoundedRectangle(cornerRadius: g.size.height * 0.2, style: .continuous))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    guard !cam.isFrontLens else { return }
                    let x = v.location.x / p
                    if startX == nil { startX = v.startLocation.x / p; startZoom = cam.zoom }
                    let dx = x - (startX ?? x)
                    if let L = cam.mountedLens, L.prime {                  // prime: slide = next ★ prime
                        if abs(dx) > 8 { cam.swapPrime(dx < 0 ? 1 : -1); startX = x }
                        return
                    }
                    let old = cam.focalNow
                    cam.slideZoom(startZoom * pow(2, -dx / (CGFloat(cols) / 2) * span))
                    for f in CameraModel.focalStops where (old - f) * (cam.focalNow - f) < 0 { Haptics.tick() }
                }
                .onEnded { _ in startX = nil })
        }
    }

    private func fx(_ f: CGFloat) -> CGFloat {
        let shown = CGFloat(ease.last ?? Double(cam.focalNow))
        let d: Double = (Foundation.log2(Double(f)) - Foundation.log2(Double(max(1, shown)))) / Double(span)
        return CGFloat(cols) / 2 + CGFloat(d) * CGFloat(cols) / 2
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        var px = DotPix(cols, rows)
        let W = Theme.lit, MID = Theme.litMid, RED = Theme.accent
        px.text3x("ZOOM", 3, 2, RED)
        if cam.isFrontLens {
            px.center7("FRONT", 18, W); px.draw(ctx, size, shape: .rect, pad: 1); return
        }
        let L = cam.mountedLens, prime = L?.prime ?? false
        let shownF = ease.value(Double(cam.focalNow))           // ruler + number glide to the new focal
        let tg = prime ? "PRIME" : (L?.name ?? "FREE")
        px.text3x(tg, cols - 3 - Font3.w(tg), 2, Color(white: 0.4))
        let fs = String(Int(shownF.rounded())), wb = fs.count * 12 - 2 + 4 + Font3.w("MM"), x0 = (cols - wb) / 2
        px.text7x2(fs, x0, 10, W)
        px.text3x("MM", x0 + fs.count * 12 + 2, 19, MID)
        let m = cam.mpNow, mt = "\(m)MP"
        px.text3x(mt, (cols - Font3.w(mt)) / 2, 28, m < 8 ? LensInk.orange : MID)
        let base = rows - 4, mc = cols / 2
        let lo = L?.a ?? 13, hi = L?.b ?? 200
        var k = 0
        while true {
            let f = 12 * pow(2, CGFloat(k) / 8)
            if f > 230 { break }
            let x = Int(fx(f).rounded())
            if x > 1 && x < cols - 2 {
                let inR = !prime && f >= lo * 0.98 && f <= hi * 1.02, major = k % 8 == 0
                for y in 0..<(major ? 4 : 2) { px.set(x, base - y, inR ? (major ? MID : Color(white: 0.3)) : Color(white: 0.15)) }
            }
            k += 1
        }
        if let L, !prime { for f in [L.a, L.b] { let x = Int(fx(f).rounded()); if x > 1 && x < cols - 2 { for y in 0..<6 { px.set(x, base - y, W) } } } }
        for y in (base - 5)...(base + 1) { px.set(mc, y, RED) }
        px.set(mc - 1, base + 1, RED); px.set(mc + 1, base + 1, RED)
        px.draw(ctx, size, shape: .rect, pad: 1)
    }
}
