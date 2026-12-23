import CoreImage
import Foundation

/// EFFECT › FILM: film grain, live in the viewfinder, in photos, video and EDIT. GRAIN sets the size, GRAIN AMT how much.
/// Filter › CHROMIUM: the colours of a simple lens part at the edges — red spreads out, blue pulls in — so edges get a rainbow.
enum FilmFX {
    static let sizeNames = ["FINE", "MEDIUM", "COARSE", "HEAVY"]
    static let amountNames = ["LIGHT", "MEDIUM", "STRONG"]
    static var size: Int {
        get { UserDefaults.standard.object(forKey: "bcam.grainSize") == nil ? 1 : UserDefaults.standard.integer(forKey: "bcam.grainSize") }
        set { UserDefaults.standard.set(newValue, forKey: "bcam.grainSize") }
    }
    static var amount: Int {
        get { UserDefaults.standard.object(forKey: "bcam.grainAmt") == nil ? 1 : UserDefaults.standard.integer(forKey: "bcam.grainAmt") }
        set { UserDefaults.standard.set(newValue, forKey: "bcam.grainAmt") }
    }

    /// Grain over the picture. The grain is laid on a new spot each frame, so in the viewfinder and in video it moves like film.
    static func film(_ i: CIImage) -> CIImage {
        let e = i.extent
        guard let field = CIFilter(name: "CIRandomGenerator")?.outputImage else { return i }
        let s = [0.12, 0.38, 0.68, 1.0][max(0, min(3, size))], a = [0.32, 0.5, 0.74][max(0, min(2, amount))]
        let cell = max(0.6, max(e.width, e.height) / 2600 * (1 + s * 2.4))
        let area = e.insetBy(dx: -4, dy: -4)
        let amt = a * 0.7, row = CIVector(x: amt, y: 0, z: 0, w: 0), mid = 0.5 - amt / 2
        let shift = CGAffineTransform(translationX: CGFloat.random(in: 0...2000), y: CGFloat.random(in: 0...2000))
        let grey = field.transformed(by: shift.concatenating(CGAffineTransform(scaleX: cell, y: cell)))
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
            .cropped(to: area).settingAlphaOne(in: area)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": row, "inputGVector": row, "inputBVector": row,
                                                         "inputBiasVector": CIVector(x: mid, y: mid, z: mid, w: 0)])
        let base = i.applyingFilter("CILinearToSRGBToneCurve")
        return grey.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: base])
            .applyingFilter("CISRGBToneCurveToLinear").cropped(to: e)
    }

    /// Lateral colour fringing, growing toward the edges. `k`: how far red moves out (and blue in) at the frame's edge, as a part of its size.
    static func chroma(_ i: CIImage, _ k: CGFloat) -> CIImage {
        let e = i.extent, c = CGPoint(x: e.midX, y: e.midY), src = i.clampedToExtent()
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ scale: CGFloat) -> CIImage {
            let m = src.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
            let t = CGAffineTransform(translationX: -c.x, y: -c.y).concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: c.x, y: c.y))
            return m.transformed(by: t)
        }
        let red = channel(1, 0, 0, 1 + k), green = channel(0, 1, 0, 1), blue = channel(0, 0, 1, 1 - k)
        func add(_ a: CIImage, _ b: CIImage) -> CIImage { a.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b]) }
        return add(add(red, green), blue).cropped(to: e).settingAlphaOne(in: e)
    }
}
