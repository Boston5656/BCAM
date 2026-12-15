import CoreMotion
import MetalKit
import SwiftUI

/// Phone turning left / right, easing back to the middle when held still.
final class TiltSensor {
    static let shared = TiltSensor()
    private let mm = CMMotionManager()
    private var users = 0
    private var last: TimeInterval = 0
    private(set) var angle: Double = 0            // radians around the screen's upright axis

    func start() {
        users += 1
        guard users == 1, mm.isDeviceMotionAvailable else { return }
        angle = 0; last = 0
        mm.deviceMotionUpdateInterval = 1.0 / 100
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let m else { return }
            let dt = self.last == 0 ? 0 : min(0.05, m.timestamp - self.last)
            self.last = m.timestamp
            let o = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first ?? .landscapeRight
            let w = o == .landscapeRight ? m.rotationRate.x : (o == .landscapeLeft ? -m.rotationRate.x : m.rotationRate.y)
            self.angle = max(-0.3, min(0.3, (self.angle + w * dt) * exp(-dt / 4)))
        }
    }

    func stop() {
        users = max(0, users - 1)
        if users == 0 { mm.stopDeviceMotionUpdates() }
    }
}

/// Draws a 3D picture from wherever the phone is tilted to (GPU version of bc_view).
final class TiltRenderer: NSObject, MTKViewDelegate {
    static let gpu = MTLCreateSystemDefaultDevice()
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 p [[position]]; float2 uv; };
    vertex V bcv(uint i [[vertex_id]]) { float2 c = float2((i << 1) & 2, i & 2); V o; o.p = float4(c * float2(2, -2) + float2(-1, 1), 0, 1); o.uv = c; return o; }
    struct U { float t, d0, zoom, lo, hi; };
    static float nearD(texture2d<float> d, float x, float y) {
        int2 s = int2(d.get_width(), d.get_height());
        int2 q = clamp(int2(int(x * float(s.x)), int(y * float(s.y))), int2(0), s - 1);
        return d.read(uint2(q)).r;
    }
    static float meetD(texture2d<float> d, float x, float y, float off, float lo, float hi, thread float &miss) {
        const int N = 24; float prev = hi;
        for (int i = 0; i <= N; i++) {
            float c = hi + (lo - hi) * float(i) / float(N);
            if (nearD(d, x + off * c, y) >= c) {
                float a = c, b = prev;
                for (int k = 0; k < 4; k++) { float m = (a + b) * 0.5; if (nearD(d, x + off * m, y) >= m) a = m; else b = m; }
                miss = abs(nearD(d, x + off * a, y) - a);
                return a;
            }
            prev = c;
        }
        miss = 1; return lo;
    }
    fragment float4 bcf(V in [[stage_in]], constant U &u [[buffer(0)]], texture2d<float> L [[texture(0)]], texture2d<float> R [[texture(1)]],
                        texture2d<float> dl [[texture(2)]], texture2d<float> dr [[texture(3)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 q = (in.uv - 0.5) / u.zoom + 0.5; q.x -= (u.t - 0.5) * u.d0;
        float tol = max(0.0035, (u.hi - u.lo) * 0.09), ml, mr;
        float a = meetD(dl, q.x, q.y, u.t, u.lo, u.hi, ml), b = meetD(dr, q.x, q.y, u.t - 1, u.lo, u.hi, mr);
        float wl = clamp(1 - u.t, 0.02, 1.0), wr = clamp(u.t, 0.02, 1.0);
        bool okL = ml < tol, okR = mr < tol;
        if (okL && okR) { if (abs(a - b) > tol) { a = b = max(a, b); } }
        else if (okL) { b = a; if (u.t < 0.98) wr = 0; }
        else if (okR) { a = b; if (u.t > 0.02) wl = 0; }
        float3 c = (L.sample(s, float2(q.x + u.t * a, q.y)).rgb * wl + R.sample(s, float2(q.x + (u.t - 1) * b, q.y)).rgb * wr) / (wl + wr);
        return float4(c, 1);
    }
    """
    private struct U { var t: Float, d0: Float, zoom: Float, lo: Float, hi: Float }
    private static let pipeline: MTLRenderPipelineState? = {
        guard let g = gpu, let lib = try? g.makeLibrary(source: source, options: nil) else { return nil }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "bcv"); d.fragmentFunction = lib.makeFunction(name: "bcf")
        d.colorAttachments[0].pixelFormat = .bgra8Unorm
        return try? g.makeRenderPipelineState(descriptor: d)
    }()

    private let queue = TiltRenderer.gpu?.makeCommandQueue()
    private var tex: [MTLTexture] = []
    var info: StereoPair.Info?
    var strength = 1
    private var shown: Float = 0.5
    private var still: Float = 0

    func set(_ p: StereoPair) {
        guard let g = Self.gpu else { return }
        func make(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ bytes: UnsafeRawPointer) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            let t = g.makeTexture(descriptor: d)
            t?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
            return t
        }
        tex = [p.left.data.withUnsafeBytes { make(.rgba8Unorm, p.left.w, p.left.h, $0.baseAddress!) },
               p.right.data.withUnsafeBytes { make(.rgba8Unorm, p.right.w, p.right.h, $0.baseAddress!) },
               p.dl.withUnsafeBytes { make(.r32Float, p.info.dw, p.info.dh, $0.baseAddress!) },
               p.dr.withUnsafeBytes { make(.r32Float, p.info.dw, p.info.dh, $0.baseAddress!) }].compactMap { $0 }
        info = p.info; still = p.info.d0
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let i = info, tex.count == 4, let ps = Self.pipeline, let pass = view.currentRenderPassDescriptor,
              let dr = view.currentDrawable, let cb = queue?.makeCommandBuffer(), let e = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let s = StereoPair.span(i, strength: strength)
        let want = 0.5 - max(-1, min(1, Float(TiltSensor.shared.angle) / 0.2)) * s / 2
        shown += (want - shown) * 0.35
        still += (i.d0 - still) * 0.15                       // glide to a newly tapped spot
        var u = U(t: shown, d0: still, zoom: StereoPair.zoom(i, span: s), lo: i.lo, hi: i.hi)
        e.setRenderPipelineState(ps)
        e.setFragmentBytes(&u, length: MemoryLayout<U>.stride, index: 0)
        for (n, t) in tex.enumerated() { e.setFragmentTexture(t, index: n) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        cb.present(dr); cb.commit()
    }
}

private struct TiltMetal: UIViewRepresentable {
    let renderer: TiltRenderer
    func makeUIView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: TiltRenderer.gpu)
        v.colorPixelFormat = .bgra8Unorm
        (v.layer as? CAMetalLayer)?.colorspace = Pixels.space
        v.preferredFramesPerSecond = 60
        v.backgroundColor = .clear; v.isOpaque = false
        v.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        v.delegate = renderer
        return v
    }
    func updateUIView(_ uiView: MTKView, context: Context) {}
}

final class TiltModel: ObservableObject {
    @Published var info: StereoPair.Info?
    @Published var size = CGSize(width: 4, height: 3)
    let renderer = TiltRenderer()
    private var depth: [Float] = []
    private var name = ""
    private var flipped = false                  // eyes were exchanged while loading (L ⇄ R setting)

    func load(_ n: String, swap: Bool, ctx: CIContext, on q: DispatchQueue) {
        name = n; info = nil
        q.async {
            guard let p = StereoStore.load(n, swap: swap, ctx: ctx) else { return }
            let flipped = StereoStore.info(n)?.swapped != p.info.swapped
            DispatchQueue.main.async {
                guard self.name == n else { return }
                self.renderer.set(p)
                self.depth = p.dl
                self.flipped = flipped
                self.size = CGSize(width: p.left.w, height: p.left.h)
                self.info = p.info
            }
        }
    }

    /// Tap: this spot stands still from now on (kept for sharing too).
    func anchor(_ u: CGPoint) {
        guard var i = info, !depth.isEmpty else { return }
        let x = max(0, min(i.dw - 1, Int(u.x * CGFloat(i.dw)))), y = max(0, min(i.dh - 1, Int(u.y * CGFloat(i.dh))))
        i.d0 = depth[y * i.dw + x]
        info = i; renderer.info = i
        if var f = StereoStore.info(name) { f.d0 = flipped ? -i.d0 : i.d0; StereoStore.saveInfo(f, name) }
        Haptics.tick()
    }
}

/// 3D picture in the gallery: tilt the phone to look around, tap what should stand still.
struct TiltPhoto: View {
    @ObservedObject var cam: CameraModel
    let name: String
    @StateObject private var model = TiltModel()

    var body: some View {
        GeometryReader { g in
            if let i = model.info {
                ZStack {
                    TiltMetal(renderer: model.renderer)
                    if i.circle > 0 { CircleShade(colour: i.circle == 2 ? .white : .black) }
                }
                .aspectRatio(model.size, contentMode: .fit)
                .overlay(GeometryReader { p in
                    Color.clear.contentShape(Rectangle())
                        .simultaneousGesture(SpatialTapGesture().onEnded { v in
                            model.anchor(CGPoint(x: v.location.x / max(1, p.size.width), y: v.location.y / max(1, p.size.height)))
                        })
                })
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .onAppear { TiltSensor.shared.start(); reload() }
        .onDisappear { TiltSensor.shared.stop() }
        .onChange(of: name) { reload() }
        .onChange(of: cam.stereoDepth) { model.renderer.strength = cam.stereoDepth }
    }

    private func reload() {
        model.renderer.strength = cam.stereoDepth
        model.load(name, swap: cam.stereoSwap, ctx: cam.ciContext, on: cam.viewQ)
    }
}

/// Everything outside the circle covered (viewfinder + 3D viewer).
struct CircleShade: View {
    var colour: Color = .black
    var body: some View {
        GeometryReader { g in
            Path { p in
                let r = min(g.size.width, g.size.height) / 2
                p.addRect(CGRect(origin: .zero, size: g.size))
                p.addEllipse(in: CGRect(x: g.size.width / 2 - r, y: g.size.height / 2 - r, width: r * 2, height: r * 2))
            }
            .fill(colour, style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
    }
}
