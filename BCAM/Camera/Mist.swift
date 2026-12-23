import CoreImage

/// Diffusion filters in front of the lens: bright light spreads out. Worked out in linear light and before the LUT, where a glass filter sits.
enum Mist {
    static let names = ["OFF", "BLACK 1/8", "BLACK 1/4", "BLACK 1/2", "WHITE 1/8", "WHITE 1/4", "WHITE 1/2", "CHROMIUM 1/8", "CHROMIUM 1/4", "CHROMIUM 1/2"]

    static func apply(_ img: CIImage, level: Int) -> CIImage {
        guard level > 0, level < names.count else { return img }
        if level >= 7 { return FilmFX.chroma(img, [0.0028, 0.0055, 0.010][level - 7]) }
        let white = level > 3, i = (level - 1) % 3
        // light taken from the picture, light spread around, haze over everything
        let set: [(CGFloat, CGFloat, CGFloat)] = white ? [(0.06, 0.24, 0.002), (0.11, 0.44, 0.004), (0.18, 0.72, 0.008)]
                                                       : [(0.02, 0.28, 0), (0.04, 0.52, 0), (0.07, 0.90, 0)]
        let (take, spread, haze) = set[i]
        let e = img.extent, k = min(1, 512 / max(e.width, e.height))
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY).concatenating(CGAffineTransform(scaleX: k, y: k))
        let small = img.transformed(by: t, highQualityDownsample: true)
            .cropped(to: CGRect(x: 1, y: 1, width: floor(e.width * k) - 2, height: floor(e.height * k) - 2)).clampedToExtent()
        // black mist: almost only lamps and highlights glow, shadows stay deep. White mist: everything glows
        let curve = white ? CIVector(x: 0, y: 0.9, z: 0, w: 0.6) : CIVector(x: 0, y: 0.3, z: 0, w: 1.7)
        let hot = small.applyingFilter("CIColorPolynomial", parameters: ["inputRedCoefficients": curve, "inputGreenCoefficients": curve, "inputBlueCoefficients": curve])
        func ring(_ r: Double, _ g: CGFloat) -> CIImage { gain(hot.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: r]), g) }
        let glow = add(add(ring(5, 0.45 * spread), ring(16, 0.33 * spread)), ring(44, 0.22 * spread))
            .transformed(by: CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(CGAffineTransform(translationX: e.minX, y: e.minY)))
        return add(glow, gain(img, 1 - take, haze)).settingAlphaOne(in: e).cropped(to: e)
    }

    private static func add(_ a: CIImage, _ b: CIImage) -> CIImage { a.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: b]) }

    private static func gain(_ img: CIImage, _ g: CGFloat, _ lift: CGFloat = 0) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: g, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0),
            "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0)])
    }
}
