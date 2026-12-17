import AVFoundation
import SwiftUI
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// 3DCAM loop: left ↔ right exactly as both lenses saw it, or with a middle view in between. Hard cuts.
enum Wiggle {
    static let speedNames = ["SLOW", "NORMAL", "FAST"]
    static let outNames = ["VIDEO", "GIF"]

    static let viewNames = ["2 VIEWS", "3 VIEWS"]

    /// One round of the loop (indices into frames).
    static func order(_ n: Int) -> [Int] { n == 2 ? [0, 1] : [0, 1, 2, 1] }
    static func fps(_ speed: Int) -> Double { [7.5, 10, 15][max(0, min(2, speed))] }

    static func frames(_ p: StereoPair, views: Int) -> [Pixels] {
        var l = p.left, r = p.right
        let w = Int32(l.w), h = Int32(l.h), dw = Int32(p.info.dw), dh = Int32(p.info.dh), d0 = p.info.d0
        bc_match_sharpness(&l.data, &r.data, w, h)                       // otherwise the loop flickers soft – crisp – soft
        // … and the two lenses must agree on light and tint in every part of the picture, or it pulses
        if p.info.real { if p.mainEye == 1 { bc_match_local(l.data, &r.data, w, h) } else { bc_match_local(r.data, &l.data, w, h) } }
        let d = p.mainSheet()
        var m = 0.5 * abs(d0)
        if views == 3 { m = max(m, min(0.04, 0.5 * max(abs(p.info.lo), abs(p.info.hi)))) }
        let z = 1 / (1 - 2 * m)
        func draw(_ im: Pixels, _ off: Float, _ shift: Float) -> Pixels {
            var o = Pixels(w: im.w, h: im.h)
            bc_sheet(im.data, w, h, d, dw, dh, off, shift, d0, z, &o.data)
            return o
        }
        // the outer two are only moved as a whole (so the chosen spot stands still) — nothing is bent or cut
        var out = [draw(l, 0, -0.5), draw(r, 0, 0.5)]
        if views == 3 { out.insert(p.mainEye == 1 ? draw(l, 0.5, 0) : draw(r, -0.5, 0), at: 1) }
        return out.map { $0.turned(p.info.turn ?? 0) }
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

    static func gif(_ p: StereoPair, views: Int, speed: Int, ctx: CIContext) -> URL? {
        let f = frames(p, views: views).compactMap { finish($0, longSide: 900, circle: p.info.circle) }
            .compactMap { ctx.createCGImage($0, from: $0.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) }
        guard f.count == views else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BCAM_3DCAM_\(Int(Date().timeIntervalSince1970 * 10)).gif")
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, order(views).count, nil) else { return nil }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let t = 1 / fps(speed)
        for i in order(views) {
            CGImageDestinationAddImage(d, f[i], [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: t, kCGImagePropertyGIFUnclampedDelayTime: t]] as CFDictionary)
        }
        return CGImageDestinationFinalize(d) ? url : nil
    }

    /// About four seconds, so it loops nicely on IG / TikTok.
    static func video(_ p: StereoPair, views: Int, speed: Int, ctx: CIContext) -> URL? {
        let f = frames(p, views: views).compactMap { finish($0, longSide: 1440, circle: p.info.circle) }
        guard f.count == views else { return nil }
        let w = Int(f[0].extent.width), h = Int(f[0].extent.height)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("BCAM_3DCAM_\(Int(Date().timeIntervalSince1970 * 10)).mp4")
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
        let round = order(views), total = 120 / (hold * round.count) * (hold * round.count)
        for n in 0..<total {
            while !vi.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.004); if wr.status == .failed { return nil } }
            ad.append(bufs[round[(n / hold) % round.count]], withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 30))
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

/// 3DCAM shot in the gallery: the loop, playing.
struct CamLoop: View {
    @ObservedObject var cam: CameraModel
    let name: String
    @State private var pics: [CGImage] = []
    @State private var circle = 0

    var body: some View {
        GeometryReader { g in
            if !pics.isEmpty {
                let seq = Wiggle.order(pics.count), fps = Wiggle.fps(cam.stereoSpeed)
                TimelineView(.animation(minimumInterval: 1 / fps)) { tl in
                    let n = Int(tl.date.timeIntervalSinceReferenceDate * fps) % seq.count
                    Image(decorative: pics[min(pics.count - 1, seq[n])], scale: 1).resizable()
                        .overlay { if circle > 0 { CircleShade(colour: circle == 2 ? .white : .black) } }
                        .aspectRatio(CGFloat(pics[0].width) / CGFloat(pics[0].height), contentMode: .fit)
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { load() }
        .onChange(of: name) { load() }
        .onChange(of: cam.stereoViews) { load() }
    }

    private func load() {
        let n = name, views = cam.stereoViews + 2, swap = cam.stereoSwap, ctx = cam.ciContext
        cam.viewQ.async {
            guard let p = StereoStore.load(n, swap: swap, ctx: ctx) else { return }
            let f = Wiggle.frames(p, views: views).compactMap { $0.cgImage }
            DispatchQueue.main.async { if n == name { pics = f; circle = p.info.circle } }
        }
    }
}
