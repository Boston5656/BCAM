import MetalKit
import AVFoundation
import CoreImage
import SwiftUI

/// Draws the latest (LUT-processed) camera frame into an MTKView, cropped to the
/// selected aspect ratio and fitted inside the view.
final class PreviewRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice = MTLCreateSystemDefaultDevice()!
    private lazy var queue: MTLCommandQueue = device.makeCommandQueue()!
    private lazy var context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var _image: CIImage?
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    /// Hidden preview layer living in our window – only so Apple's RotationCoordinator knows the UI orientation.
    let anchorLayer = AVCaptureVideoPreviewLayer()

    /// width / height of the visible crop (already swapped when the camera is held upright)
    var ratio: CGFloat = 16.0 / 9.0
    /// PHONE mode held upright: turn the (always landscape) frames a quarter turn for display.
    var turn = false

    var image: CIImage? {
        get { lock.lock(); defer { lock.unlock() }; return _image }
        set { lock.lock(); _image = newValue; if frozen != nil { newFrames += 1 }; lock.unlock() }
    }

    // MARK: lens hop: hold the last frame, then cross-fade into the new camera (hides the reconfigure gap)
    private var frozen: CIImage?
    private var newFrames = 0
    private var fadeStart: CFTimeInterval = 0
    private var frozenAt: CFTimeInterval = 0

    func beginHop() {
        guard let img = image, img.extent.width > 0,
              let cg = context.createCGImage(img, from: img.extent) else { return }
        lock.lock()
        frozen = CIImage(cgImage: cg); newFrames = 0; fadeStart = 0; frozenAt = CACurrentMediaTime()
        lock.unlock()
    }

    /// Rect (in the given container size) that the cropped picture occupies.
    static func fitRect(in size: CGSize, ratio: CGFloat) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        var w = size.width, h = size.height
        if w / h > ratio { w = h * ratio } else { h = w / ratio }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// Normalised (0...1) size of the centre crop inside a sensor frame of the given aspect.
    static func cropSize(frameAspect: CGFloat, ratio: CGFloat) -> CGSize {
        frameAspect > ratio ? CGSize(width: ratio / frameAspect, height: 1)
                            : CGSize(width: 1, height: frameAspect / ratio)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer() else { return }
        let ds = view.drawableSize
        let bounds = CGRect(origin: .zero, size: ds)
        var out = CIImage(color: .black).cropped(to: bounds)
        lock.lock()
        var hold = frozen
        var mix: CGFloat = 0           // 0 = only frozen, 1 = only live
        let now = CACurrentMediaTime()
        if hold != nil {
            if newFrames >= 3 || now - frozenAt > 1.5 {
                if fadeStart == 0 { fadeStart = now }
                mix = CGFloat(min(1, (now - fadeStart) / 0.22))
                if mix >= 1 { frozen = nil; hold = nil }
            }
        }
        let live = _image
        lock.unlock()
        for (img0, isLive) in [(hold, false), (live, true)] {
            guard let img1 = img0, img1.extent.width > 0 else { continue }
            let img = turn ? img1.oriented(.right) : img1
            if hold != nil && isLive && mix <= 0 { continue }
            let e = img.extent
            let cs = Self.cropSize(frameAspect: e.width / e.height, ratio: ratio)
            let crop = CGRect(x: e.midX - e.width * cs.width / 2, y: e.midY - e.height * cs.height / 2,
                              width: e.width * cs.width, height: e.height * cs.height)
            let fit = Self.fitRect(in: ds, ratio: ratio)
            let s = fit.width / crop.width
            let placed = img.cropped(to: crop)
                .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
                .transformed(by: CGAffineTransform(translationX: fit.minX, y: ds.height - fit.maxY))
            if hold != nil && isLive {
                let faded = placed.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: mix)])
                out = faded.composited(over: out)
            } else {
                out = placed.composited(over: out)
            }
        }
        context.render(out, to: drawable.texture, commandBuffer: cb, bounds: bounds, colorSpace: colorSpace)
        cb.present(drawable)
        cb.commit()
    }
}

struct PreviewView: UIViewRepresentable {
    let renderer: PreviewRenderer
    /// Covered by Setting / Gallery: stop drawing.
    var paused = false

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: renderer.device)
        v.framebufferOnly = false
        v.colorPixelFormat = .bgra8Unorm
        v.preferredFramesPerSecond = 60
        v.enableSetNeedsDisplay = false
        v.isPaused = false
        v.backgroundColor = .black
        v.delegate = renderer
        renderer.anchorLayer.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
        renderer.anchorLayer.opacity = 0
        v.layer.addSublayer(renderer.anchorLayer)
        return v
    }

    func updateUIView(_ uiView: MTKView, context: Context) { if uiView.isPaused != paused { uiView.isPaused = paused } }
}
