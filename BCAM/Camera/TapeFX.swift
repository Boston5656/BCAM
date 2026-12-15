import CoreImage
import Foundation

/// Soft "old machine" looks. A LUT can only change colours; these also throw detail away, smear colour, glow and add noise.
/// The picture is worked on small (that is where the softness comes from — and why it stays cheap at 4K), then enlarged.
enum TapeFX {
    /// `angle`: how the frame is turned when it is watched (0 / 90 / 180 / 270), so scan lines always run across.
    static func vhs(_ img: CIImage, angle: Int) -> CIImage {
        upright(img, angle) { src in
            let e = src.extent, k = min(1, 720 / max(e.width, e.height))
            let s = shrink(src, k)
            let luma = blurX(s, 1.3)
            let chroma = blurX(s, 8).transformed(by: CGAffineTransform(translationX: 3, y: -1))       // colour lags behind the picture
            var p = chroma.applyingFilter("CIColorBlendMode", parameters: [kCIInputBackgroundImageKey: luma])
            p = p.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 2.4, kCIInputIntensityKey: 0.6])
            p = p.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.15, kCIInputContrastKey: 0.9, kCIInputBrightnessKey: 0.0])
            p = tint(p, gain: (1.05, 0.99, 0.94), lift: (0.035, 0.03, 0.05))
            p = grain(p, size: CGSize(width: e.width * k, height: e.height * k), stretch: 3, amount: 0.3)
            let big = enlarge(p, k, e)

            // faint scan lines
            let pitch = e.height / 240
            let lines = CIFilter(name: "CIStripesGenerator", parameters: [
                "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0.82, green: 0.82, blue: 0.82),
                "inputWidth": pitch / 2, "inputSharpness": 0.2])?.outputImage?
                .transformed(by: CGAffineTransform(rotationAngle: .pi / 2))
            var out = big
            if let lines { out = lines.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: big]) }

            // head-switching tear along the bottom, and now and then a loose line somewhere else
            func tear(_ y: CGFloat, _ h: CGFloat, _ dx: CGFloat) {
                let band = CGRect(x: e.minX, y: y, width: e.width, height: h)
                out = out.transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: band).composited(over: out)
            }
            let u = e.width / 720
            tear(e.minY, e.height * 0.012, CGFloat.random(in: 14...34) * u)
            tear(e.minY + e.height * 0.012, e.height * 0.01, CGFloat.random(in: 3...9) * u)
            if Int.random(in: 0..<18) == 0 { tear(e.minY + CGFloat.random(in: 0.1...0.9) * e.height, e.height * 0.006, CGFloat.random(in: -8...8) * u) }
            return out.cropped(to: e)
        }
    }

    /// Early-2000s compact camera: few pixels, glowing highlights, crunchy sharpening, slightly green shadows.
    static func compact(_ img: CIImage, angle: Int) -> CIImage {
        upright(img, angle) { src in
            let e = src.extent, k = min(1, 1000 / max(e.width, e.height))
            let size = CGSize(width: e.width * k, height: e.height * k)
            var p = shrink(src, k).applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.9])
            let glow = p.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.7, kCIInputBrightnessKey: -0.25, kCIInputSaturationKey: 1.0])
                .applyingFilter("CIColorClamp", parameters: [:])
                .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 13])
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 0.34, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.33, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: 0.36, w: 0)])
            p = p.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.6, kCIInputIntensityKey: 0.55])
            p = glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: p])
            p = p.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1, kCIInputContrastKey: 1.0, kCIInputBrightnessKey: 0.0])
            p = tint(p, gain: (1.02, 1.0, 0.95), lift: (0.012, 0.022, 0.024))
            p = grain(p, size: size, stretch: 1, amount: 0.16)
            return enlarge(p, k, e).cropped(to: e)
        }
    }

    // MARK: steps

    private static func upright(_ img: CIImage, _ angle: Int, _ work: (CIImage) -> CIImage) -> CIImage {
        let a = ((angle % 360) + 360) % 360, e = img.extent
        let turn: (CGImagePropertyOrientation, CGImagePropertyOrientation) =
            a == 90 ? (.right, .left) : (a == 180 ? (.down, .down) : (a == 270 ? (.left, .right) : (.up, .up)))
        if a == 0 { return work(img) }
        let out = work(img.oriented(turn.0)).oriented(turn.1)
        return out.transformed(by: CGAffineTransform(translationX: e.minX - out.extent.minX, y: e.minY - out.extent.minY)).cropped(to: e)
    }

    /// Core Image works in linear light, where contrast / noise / lifted blacks wreck the shadows → the small picture is
    /// switched to normal (sRGB) values here and back again in enlarge().
    /// Scaled down to the origin, edges extended so blurs don't pull in black.
    private static func shrink(_ img: CIImage, _ k: CGFloat) -> CIImage {
        let e = img.extent
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: k, y: k))
        let s = img.transformed(by: t, highQualityDownsample: true)
        return s.cropped(to: CGRect(x: 1, y: 1, width: floor(e.width * k) - 2, height: floor(e.height * k) - 2))
            .applyingFilter("CILinearToSRGBToneCurve").clampedToExtent()
    }

    private static func enlarge(_ img: CIImage, _ k: CGFloat, _ e: CGRect) -> CIImage {
        img.applyingFilter("CISRGBToneCurveToLinear").transformed(by: CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(CGAffineTransform(translationX: e.minX, y: e.minY)))
    }

    private static func blurX(_ img: CIImage, _ r: Double) -> CIImage {
        img.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: r, kCIInputAngleKey: 0.0])
    }

    private static func tint(_ img: CIImage, gain: (CGFloat, CGFloat, CGFloat), lift: (CGFloat, CGFloat, CGFloat)) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain.0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: gain.1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gain.2, w: 0), "inputBiasVector": CIVector(x: lift.0, y: lift.1, z: lift.2, w: 0)])
    }

    /// Moving noise: the random field is shifted to a new place on every frame.
    private static func grain(_ img: CIImage, size: CGSize, stretch: CGFloat, amount: CGFloat) -> CIImage {
        guard let field = CIFilter(name: "CIRandomGenerator")?.outputImage else { return img }
        let area = CGRect(x: -4, y: -4, width: size.width + 8, height: size.height + 8)
        let moved = field
            .transformed(by: CGAffineTransform(translationX: -CGFloat(Int.random(in: 0..<4000)), y: -CGFloat(Int.random(in: 0..<4000)))
                .concatenating(CGAffineTransform(scaleX: stretch, y: 1)))
            .cropped(to: area).settingAlphaOne(in: area)
        let row = CIVector(x: amount, y: 0, z: 0, w: 0), mid = 0.5 - amount / 2
        let grey = moved.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": row, "inputGVector": row, "inputBVector": row, "inputBiasVector": CIVector(x: mid, y: mid, z: mid, w: 0)])
        return grey.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img])
    }
}
