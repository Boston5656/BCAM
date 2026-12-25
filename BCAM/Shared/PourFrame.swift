import Foundation
import CoreGraphics

/// The DYNAMIC intro's paint for one frame, worked in C (PourCore.c) on every core: the four sheets side by side,
/// then the dots drawn in bands. A frame takes a few milliseconds, so the intro runs at the screen's full rate.
/// Shared by OSUMIKA (iPhone) and Safelight for Mac; Safelight for Windows has the same in C#.
final class PourFrame {
    static let length = 3.3
    private var sheets: [UInt8] = [], field: [Float] = []

    /// How far the paint has run at `e` seconds: nil once it has all run out (only the line is left).
    static func phase(_ e: Double) -> (t: Double, drain: Double, grow: Float)? {
        let u = max(0, min(1, (e - 0.8) / 1.2))
        if u >= 1 { return nil }
        let k = min(1, e / 0.5), g = k * k * (3 - 2 * k)
        return (e * 4.8 + u * u * 3, u > 0 ? u * u * 1.4 - 0.2 : -1, Float(g))
    }

    /// Draws the paint into premultiplied RGBA (top row first, black where there is no paint).
    /// `w`×`h` pixels; `pitch` = dot spacing in pixels.
    func render(_ px: UnsafeMutablePointer<UInt8>, stride: Int, w: Int, h: Int, pitch: CGFloat, e: Double, rgb: (UInt8, UInt8, UInt8)) {
        guard let ph = PourFrame.phase(e) else {
            for y in 0..<h { memset(px + y * stride, 0, w * 4) }
            return
        }
        let cols = Int(CGFloat(w) / pitch) + 1, rows = Int(CGFloat(h) / pitch) + 1
        let ss = Int(pour_sheet_size(Int32(cols), Int32(rows)))
        if sheets.count != ss * 4 { sheets = [UInt8](repeating: 0, count: ss * 4) }
        if field.count != cols * rows { field = [Float](repeating: 0, count: cols * rows) }
        let c32 = Int32(cols), r32 = Int32(rows), t = ph.t, drain = ph.drain
        sheets.withUnsafeMutableBufferPointer { sp in
            guard let sb = sp.baseAddress else { return }
            DispatchQueue.concurrentPerform(iterations: 4) { k in pour_sheet(sb + ss * k, c32, r32, t, drain, Int32(k)) }
            field.withUnsafeMutableBufferPointer { fp in
                guard let fb = fp.baseAddress else { return }
                pour_combine(sb, fb, c32, r32, drain)
                let bands = 8, h32 = Int32(h), w32 = Int32(w), st = Int32(stride), p = Float(pitch), grow = ph.grow
                DispatchQueue.concurrentPerform(iterations: bands) { i in
                    let y0 = Int32(h * i / bands), y1 = Int32(h * (i + 1) / bands)
                    pour_raster(px, st, w32, h32, y0, y1, fb, c32, r32, p, grow, rgb.0, rgb.1, rgb.2)
                }
            }
        }
    }
}
