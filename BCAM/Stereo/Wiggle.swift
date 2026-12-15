import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// "Reto" style loop: left · middle · right · middle, hard cuts.
enum Wiggle {
    static let speedNames = ["8 FPS", "10 FPS", "15 FPS"]
    static let outNames = ["VIDEO", "GIF"]

    static func frames(_ p: StereoPair, strength: Int) -> [Pixels] {
        let s = StereoPair.span(p.info, strength: strength), z = StereoPair.zoom(p.info, span: s)
        return [0.5 - s / 2, 0.5, 0.5 + s / 2].map { p.view($0, zoom: z) }
    }

    private static func finish(_ p: Pixels, longSide: CGFloat, circle: Int) -> CIImage? {
        guard let cg = p.cgImage else { return nil }
        let im = CIImage(cgImage: cg), k = min(1, longSide / max(im.extent.width, im.extent.height))
        let w = floor(im.extent.width * k / 2) * 2, h = floor(im.extent.height * k / 2) * 2
        let t = CGAffineTransform(scaleX: w / im.extent.width, y: h / im.extent.height)
        let s = im.transformed(by: t, highQualityDownsample: true).composited(over: im.clampedToExtent().transformed(by: t))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        return circle > 0 ? CircleMask.apply(s, background: circle - 1) : s
    }

    static func gif(_ p: StereoPair, strength: Int, speed: Int, ctx: CIContext) -> URL? {
        let f = frames(p, strength: strength).compactMap { finish($0, longSide: 720, circle: p.info.circle) }
            .compactMap { ctx.createCGImage($0, from: $0.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        guard f.count == 3 else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BCAM_3D_\(Int(Date().timeIntervalSince1970)).gif")
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 4, nil) else { return nil }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let t = [0.12, 0.10, 0.07][max(0, min(2, speed))]
        for i in [0, 1, 2, 1] {
            CGImageDestinationAddImage(d, f[i], [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: t, kCGImagePropertyGIFUnclampedDelayTime: t]] as CFDictionary)
        }
        return CGImageDestinationFinalize(d) ? url : nil
    }

    /// About four seconds, so it loops nicely on IG / TikTok.
    static func video(_ p: StereoPair, strength: Int, speed: Int, ctx: CIContext) -> URL? {
        let f = frames(p, strength: strength).compactMap { finish($0, longSide: 1440, circle: p.info.circle) }
        guard f.count == 3 else { return nil }
        let w = Int(f[0].extent.width), h = Int(f[0].extent.height)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BCAM_3D_\(Int(Date().timeIntervalSince1970)).mp4")
        guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let vi = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 16_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        vi.expectsMediaDataInRealTime = false
        let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vi, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        guard wr.canAdd(vi) else { return nil }
        wr.add(vi)
        guard wr.startWriting() else { return nil }
        wr.startSession(atSourceTime: .zero)
        var bufs: [CVPixelBuffer] = []
        for im in f {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
            guard let pb else { return nil }
            ctx.render(im, to: pb, bounds: im.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            bufs.append(pb)
        }
        let hold = [4, 3, 2][max(0, min(2, speed))]             // frames of 1/30 s per view
        let order = [0, 1, 2, 1], total = 120 / (hold * 4) * (hold * 4)
        for n in 0..<total {
            while !vi.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.004); if wr.status == .failed { return nil } }
            ad.append(bufs[order[(n / hold) % 4]], withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30))
        }
        vi.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        wr.finishWriting { done.signal() }
        done.wait()
        return wr.status == .completed ? url : nil
    }
}

/// Round picture: everything outside the largest centred circle becomes black, white or transparent.
enum CircleMask {
    static func apply(_ img: CIImage, background: Int) -> CIImage {
        let e = img.extent, r = min(e.width, e.height) / 2
        guard let m = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: e.midX, y: e.midY), "inputRadius0": max(0, r - 1.5), "inputRadius1": r,
            "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: 1), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])?.outputImage else { return img }
        let bg = CIImage(color: background == 1 ? .white : (background == 2 ? .clear : .black)).cropped(to: e)
        return img.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: m.cropped(to: e)]).cropped(to: e)
    }
}
