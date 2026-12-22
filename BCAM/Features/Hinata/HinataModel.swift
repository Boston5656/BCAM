import SwiftUI
import CoreLocation
import CoreMotion
import AVFoundation

/// HINATA: where the sun is. Three views — KŌSEKI (map + sun arc), TENKYŪ (the earth below, the sky above), SHŌJUN (AR).
/// Location is asked coarse (about a kilometre) and never leaves the phone. The camera runs only in SHŌJUN.
final class HinataModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Mode: Int, CaseIterable { case map, earth, ar
        var name: String { ["KŌSEKI", "TENKYŪ", "SHŌJUN"][rawValue] }
        var key: String { ["MAP", "EARTH", "AR"][rawValue] }
    }
    @Published var mode: Mode = .map { didSet { if mode != oldValue { appeared(); camera.run(mode == .ar) } } }
    @Published var zoom2 = false { didSet { appeared() } }
    @Published var geo: HinataGeo?
    @Published var lat: Double?
    @Published var lon: Double?
    @Published var noFix = false
    @Published var live = true
    @Published var minute: Double = 0
    @Published var facing: Double = 0                    // where the phone looks (camera) or points (when flat), degrees from true north
    @Published var pitch: Double = 0
    @Published var intro = true
    @Published var redraw = 0                            // nudged when an appear animation ends
    var enter = Date()
    let camera = HinataCamera()
    // camera axes in the world (X north, Y west, Z up) for the AR projection
    var fwd = SIMD3<Double>(1, 0, 0), right = SIMD3<Double>(0, -1, 0), up = SIMD3<Double>(0, 0, 1)

    private let lm = CLLocationManager()
    private let mm = CMMotionManager()
    private var clock: Timer?

    var tz: Double { Double(TimeZone.current.secondsFromGMT(for: Date())) / 3600 }
    var day: (Int, Int, Int) { let c = Calendar.current.dateComponents([.year, .month, .day], from: Date()); return (c.year ?? 2026, c.month ?? 1, c.day ?? 1) }
    var animating: Bool { Date().timeIntervalSince(enter) < 1.8 }

    func appeared() {
        enter = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { [weak self] in self?.redraw &+= 1 }
    }

    func start() {
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyKilometer
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        lm.startUpdatingLocation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.lat == nil { self?.noFix = true } }
        nowTick()
        clock = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.nowTick() }
        if mm.isDeviceMotionAvailable {
            let frames = CMMotionManager.availableAttitudeReferenceFrames()
            let ref: CMAttitudeReferenceFrame = frames.contains(.xTrueNorthZVertical) ? .xTrueNorthZVertical : .xMagneticNorthZVertical
            mm.deviceMotionUpdateInterval = 1.0 / 30
            mm.startDeviceMotionUpdates(using: ref, to: .main) { [weak self] d, _ in if let d { self?.motion(d) } }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let g = HinataGeo()
            DispatchQueue.main.async { self.geo = g; self.appeared() }
        }
    }

    func stop() {
        lm.stopUpdatingLocation()
        mm.stopDeviceMotionUpdates()
        clock?.invalidate(); clock = nil
        camera.run(false)
        geo = nil
    }

    func nowTick() {
        guard live else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        minute = Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        // rounded to about a kilometre: enough for the sun, not enough to find a house
        lat = (l.coordinate.latitude * 100).rounded() / 100
        lon = (l.coordinate.longitude * 100).rounded() / 100
        noFix = false
        if manager.desiredAccuracy == kCLLocationAccuracyKilometer, l.horizontalAccuracy < 3000 { manager.stopUpdatingLocation() }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways { manager.startUpdatingLocation() }
    }

    private func motion(_ d: CMDeviceMotion) {
        let m = d.attitude.rotationMatrix
        let x = SIMD3(m.m11, m.m12, m.m13), y = SIMD3(m.m21, m.m22, m.m23), z = SIMD3(m.m31, m.m32, m.m33)
        let landscape = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation.isLandscape ?? false
        fwd = -z
        if landscape { up = x; right = -y } else { up = y; right = x }
        func az(_ v: SIMD3<Double>) -> Double { let a = atan2(-v.y, v.x) * 180 / .pi; return a < 0 ? a + 360 : a }
        let f = abs(fwd.z) < 0.8 ? az(fwd) : az(up)                 // flat on the table: the top of the screen points
        let p = asin(max(-1, min(1, fwd.z))) * 180 / .pi
        guard mode != .map else { return }                           // the map does not turn: no redraw for it
        if abs(f - facing) > 0.4 || abs(p - pitch) > 0.4 || mode == .ar { facing = f; pitch = p }
    }

    /// Unit vector to a sky direction, in the same world axes as `fwd`.
    static func sky(_ az: Double, _ alt: Double) -> SIMD3<Double> {
        let a = az * .pi / 180, e = alt * .pi / 180
        return SIMD3(cos(e) * cos(a), -cos(e) * sin(a), sin(e))
    }
}

/// The live picture for SHŌJUN only: started when that view opens, stopped as soon as it closes.
final class HinataCamera {
    let session = AVCaptureSession()
    private let q = DispatchQueue(label: "hinata.camera")
    private var ready = false
    private(set) var fov: Double = 69                     // horizontal field of view of the wide lens, degrees

    func run(_ on: Bool) {
        q.async {
            if on {
                if !self.ready { self.setup() }
                if self.ready, !self.session.isRunning { self.session.startRunning() }
            } else if self.session.isRunning { self.session.stopRunning() }
        }
    }
    private func setup() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: dev) else { return }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()
        fov = Double(dev.activeFormat.videoFieldOfView)
        ready = true
    }
}

struct HinataPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class V: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            let o = window?.windowScene?.interfaceOrientation ?? .portrait
            if let c = preview.connection { let a: CGFloat = o.isLandscape ? 0 : 90; if c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a } }
        }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.preview.session = session; v.preview.videoGravity = .resizeAspectFill; v.backgroundColor = .black; return v }
    func updateUIView(_ v: V, context: Context) { v.setNeedsLayout() }
}
