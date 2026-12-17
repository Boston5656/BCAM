import AVFoundation
import ImageIO
import SwiftUI

/// ABOUT › LENS TEST: what this iPhone really allows with three lenses (before TRIO is built).
/// Uses sessions of its own while the camera rests. No photo is kept.
final class LensTest: ObservableObject {
    struct Line: Identifiable { let id = UUID(); let text: String; var kind = 0 }        // 0 text · 1 good · 2 bad · 3 heading
    @Published private(set) var lines: [Line] = []
    @Published private(set) var running = false
    @Published private(set) var done = false

    private let q = DispatchQueue(label: "bcam.lenstest", qos: .userInitiated)
    private let lock = NSLock()
    private var stop = false
    private var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stop }

    private static let order: [AVCaptureDevice.DeviceType] = [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera]
    private static func name(_ t: AVCaptureDevice.DeviceType?) -> String {
        switch t {
        case .builtInUltraWideCamera?: return "0.5X"
        case .builtInWideAngleCamera?: return "1X"
        case .builtInTelephotoCamera?: return "TELE"
        default: return "?"
        }
    }

    func start(_ cam: CameraModel) {
        guard !running else { return }
        lock.lock(); stop = false; lock.unlock()
        lines = []; running = true; done = false
        UIApplication.shared.isIdleTimerDisabled = true
        cam.sessionQ.async {                                        // the app's own camera lets go first
            if cam.session.isRunning { cam.session.stopRunning() }
            self.q.async {
                let all = AVCaptureDevice.DiscoverySession(deviceTypes: Self.order + [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera], mediaType: .video, position: .back).devices
                let before = all.map { ($0, $0.activeFormat) }
                self.run()
                for (d, f) in before where d.activeFormat != f {            // every lens as we found it
                    if (try? d.lockForConfiguration()) != nil { d.activeFormat = f; d.unlockForConfiguration() }
                }
                cam.sessionQ.async { if let d = cam.device { cam.configure(d) } }        // and the camera set up afresh
                DispatchQueue.main.async {
                    self.running = false; self.done = true
                    UIApplication.shared.isIdleTimerDisabled = false
                }
            }
        }
    }
    func cancel() { lock.lock(); stop = true; lock.unlock() }

    var report: String { lines.map { $0.text }.joined(separator: "\n") }

    private func say(_ s: String, _ kind: Int = 0) { DispatchQueue.main.async { self.lines.append(Line(text: s, kind: kind)) } }

    // MARK: the three tests

    private func run() {
        var sys = utsname(); uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { b in String(decoding: b.prefix { $0 != 0 }, as: UTF8.self) }
        say("\(model.uppercased()) • IOS \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)")
        let lenses = Self.order.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }
        if AVCaptureDevice.authorizationStatus(for: .video) != .authorized { say("NO CAMERA ACCESS", 2) }
        else {
            for d in lenses { say("\(Self.name(d.deviceType)) ALONE UP TO \(Self.best(d.formats))MP") }
            if lenses.count < 3 { say("ONLY \(lenses.count) LENSES", 2) }
            if !cancelled { system() }
            if !cancelled { multi(lenses) }
            if !cancelled { oneByOne(lenses) }
        }
    }

    /// A: the triple camera hands out one photo per lens.
    private func system() {
        say("A • TRIPLE CAMERA", 3)
        guard let d = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) else { say("NOT THERE", 2); return }
        say("OFFERS UP TO \(Self.best(d.formats))MP")
        let big = d.formats.filter { Self.top($0) > 13 && Self.photoShape($0) }.max { Self.top($0) < Self.top($1) }
        for (label, format) in [("PLAIN", nil), ("BIG", big)] as [(String, AVCaptureDevice.Format?)] {
            if cancelled { return }
            if label == "BIG", format == nil { continue }
            let s = AVCaptureSession(), out = AVCapturePhotoOutput()
            var ok = false
            let no = BCTry {
                s.beginConfiguration()
                s.sessionPreset = .photo
                if let i = try? AVCaptureDeviceInput(device: d), s.canAddInput(i), s.canAddOutput(out) {
                    s.addInput(i); s.addOutput(out)
                    if let format, (try? d.lockForConfiguration()) != nil { d.activeFormat = format; d.unlockForConfiguration() }
                    out.maxPhotoQualityPrioritization = .quality
                    if out.isVirtualDeviceConstituentPhotoDeliverySupported { out.isVirtualDeviceConstituentPhotoDeliveryEnabled = true; ok = true }
                    if let m = d.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width < $1.width }) { out.maxPhotoDimensions = m }
                }
                s.commitConfiguration()
            }
            if let no { say("\(label): " + Self.short(no), 2); continue }
            guard ok else { say("\(label): NOT SUPPORTED", 2); continue }
            s.startRunning()
            settle([d])
            let shot = LensShot()
            let t0 = CACurrentMediaTime()
            let refused = BCTry {
                let p = Self.settings(out)
                p.virtualDeviceConstituentPhotoDeliveryEnabledDevices = d.constituentDevices
                p.maxPhotoDimensions = out.maxPhotoDimensions
                out.capturePhoto(with: p, delegate: shot)
            }
            if let refused { say("\(label): " + Self.short(refused), 2) }
            else {
                wait(12) { shot.finished }
                tell(label, [shot], t0)
            }
            s.stopRunning()
        }
    }

    /// B: three cameras open at the same time.
    private func multi(_ lenses: [AVCaptureDevice]) {
        say("B • 3 CAMERAS OPEN", 3)
        guard AVCaptureMultiCamSession.isMultiCamSupported else { say("NOT SUPPORTED", 2); return }
        guard lenses.count == 3 else { return }
        for d in lenses { say("\(Self.name(d.deviceType)) OFFERS \(Self.best(d.formats.filter { $0.isMultiCamSupported }))MP") }
        var tried = Set<String>()
        for limit in [50, 25, 13] {                                 // the biggest first, then smaller until it fits
            if cancelled { return }
            let formats = lenses.map { d -> AVCaptureDevice.Format? in
                let all = d.formats.filter { $0.isMultiCamSupported && Self.photoShape($0) }
                let top = all.filter { Self.top($0) <= limit }.map { Self.top($0) }.max() ?? 0
                return all.filter { Self.top($0) == top }.min { Self.stream($0) < Self.stream($1) }           // light stream, big still
            }
            guard !formats.contains(where: { $0 == nil }) else { say("\(limit): NO FORMAT", 2); continue }
            let key = formats.map { $0.map { "\(Self.top($0))" } ?? "" }.joined(separator: "+")
            guard tried.insert(key).inserted else { continue }
            let s = AVCaptureMultiCamSession()
            var outs: [AVCapturePhotoOutput] = []
            let no = BCTry {
                s.beginConfiguration()
                for (d, f) in zip(lenses, formats) {
                    guard let f, (try? d.lockForConfiguration()) != nil else { continue }
                    d.activeFormat = f
                    d.unlockForConfiguration()
                    let o = AVCapturePhotoOutput()
                    guard let i = try? AVCaptureDeviceInput(device: d), s.canAddInput(i) else { continue }
                    s.addInputWithNoConnections(i)
                    guard s.canAddOutput(o), let port = i.ports(for: .video, sourceDeviceType: d.deviceType, sourceDevicePosition: .back).first else { continue }
                    s.addOutputWithNoConnections(o)
                    let c = AVCaptureConnection(inputPorts: [port], output: o)
                    guard s.canAddConnection(c) else { continue }
                    s.addConnection(c)
                    o.maxPhotoQualityPrioritization = .quality
                    if let m = f.supportedMaxPhotoDimensions.max(by: { $0.width < $1.width }) { o.maxPhotoDimensions = m }
                    outs.append(o)
                }
                s.commitConfiguration()
            }
            if let no { say("\(key): " + Self.short(no), 2); continue }
            let cost = Int((s.hardwareCost * 100).rounded())
            guard outs.count == 3 else { say("\(key): ONLY \(outs.count) FIT • LOAD \(cost)%", 2); continue }
            guard s.hardwareCost <= 1 else { say("\(key)MP: TOO MUCH • LOAD \(cost)%", 2); continue }
            s.startRunning()
            guard s.isRunning else { say("\(key)MP: DID NOT START • LOAD \(cost)%", 2); continue }
            settle(lenses)
            var shots: [LensShot] = []
            let t0 = CACurrentMediaTime()
            let refused = BCTry {
                for o in outs {
                    let shot = LensShot()
                    shots.append(shot)
                    let p = Self.settings(o)
                    p.maxPhotoDimensions = o.maxPhotoDimensions
                    o.capturePhoto(with: p, delegate: shot)
                }
            }
            if let refused { say("\(key)MP: " + Self.short(refused), 2) }
            else {
                wait(15) { shots.allSatisfy { $0.finished } }
                tell("LOAD \(cost)%", shots, t0, names: lenses.map { Self.name($0.deviceType) })
            }
            s.stopRunning()
            if shots.count == 3, shots.allSatisfy({ !$0.parts.isEmpty }) { return }        // the best that works is enough
        }
    }

    /// C: 48MP, one lens after the other.
    private func oneByOne(_ lenses: [AVCaptureDevice]) {
        say("C • 48MP ONE BY ONE", 3)
        let s = AVCaptureSession(), out = AVCapturePhotoOutput()
        var first: Double?, t0 = 0.0
        for d in lenses.sorted(by: { a, _ in a.deviceType == .builtInWideAngleCamera }) {
            if cancelled { break }
            let f = d.formats.filter { Self.photoShape($0) }.max { (Self.top($0), -Self.stream($0)) < (Self.top($1), -Self.stream($1)) }
            let no = BCTry {
                s.beginConfiguration()
                for i in s.inputs { s.removeInput(i) }
                if let i = try? AVCaptureDeviceInput(device: d), s.canAddInput(i) { s.addInput(i) }
                if s.outputs.isEmpty, s.canAddOutput(out) { s.addOutput(out); out.maxPhotoQualityPrioritization = .quality }
                if let f, (try? d.lockForConfiguration()) != nil { d.activeFormat = f; d.unlockForConfiguration() }
                if let m = d.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width < $1.width }) { out.maxPhotoDimensions = m }
                s.commitConfiguration()
            }
            let n = Self.name(d.deviceType)
            if let no { say("\(n): " + Self.short(no), 2); continue }
            if !s.isRunning { s.startRunning() }
            settle([d], least: first == nil ? 1.2 : 0.25)
            if first == nil { t0 = CACurrentMediaTime() }              // the first lens is already open when the key is pressed
            let shot = LensShot()
            let refused = BCTry {
                let p = Self.settings(out)
                p.maxPhotoDimensions = out.maxPhotoDimensions
                out.capturePhoto(with: p, delegate: shot)
            }
            if let refused { say("\(n): " + Self.short(refused), 2); continue }
            wait(15) { shot.finished }
            if first == nil { first = shot.taken ?? t0 }
            if let p = shot.parts.first { say("\(n) \(p.mp)MP • SHOT AT \(Self.sec((shot.taken ?? t0) - t0)) • READY \(Self.sec(CACurrentMediaTime() - t0))", p.mp > 40 ? 1 : 0) }
            else { say("\(n): NO PHOTO " + Self.short(shot.error), 2) }
        }
        s.stopRunning()
    }

    // MARK: helpers

    private func tell(_ label: String, _ shots: [LensShot], _ t0: Double, names: [String] = []) {
        var got: [(String, Int, Double)] = []
        for (k, s) in shots.enumerated() { for p in s.parts { got.append((names.indices.contains(k) ? names[k] : Self.name(p.lens), p.mp, p.at)) } }
        guard !got.isEmpty else { say("\(label): NO PHOTO " + Self.short(shots.map { $0.error }.joined(separator: " ")), 2); return }
        say("\(label): " + got.map { "\($0.0) \($0.1)MP" }.joined(separator: " + "), got.count == 3 ? 1 : 2)
        let at = got.map { $0.2 }
        say("APART \(Int(((at.max() ?? 0) - (at.min() ?? 0)) * 1000)) MS • READY \(Self.sec(CACurrentMediaTime() - t0))")
    }

    /// Exposure and focus find their values.
    private func settle(_ d: [AVCaptureDevice], least: Double = 1.2) {
        let t = CACurrentMediaTime()
        wait(3) { CACurrentMediaTime() - t > least && !d.contains { $0.isAdjustingExposure || $0.isAdjustingFocus } }
    }
    private func wait(_ most: Double, _ ok: () -> Bool) {
        let end = CACurrentMediaTime() + most
        while !ok(), CACurrentMediaTime() < end, !cancelled { usleep(15_000) }
    }

    private static func settings(_ o: AVCapturePhotoOutput) -> AVCapturePhotoSettings {
        let p = o.availablePhotoCodecTypes.contains(.hevc) ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
        if o.isShutterSoundSuppressionSupported { p.isShutterSoundSuppressionEnabled = true }
        p.photoQualityPrioritization = .balanced
        p.flashMode = .off
        return p
    }
    private static func mp(_ w: Int, _ h: Int) -> Int { Int((Double(w) * Double(h) / 1_000_000).rounded()) }
    private static func top(_ f: AVCaptureDevice.Format) -> Int { f.supportedMaxPhotoDimensions.map { mp(Int($0.width), Int($0.height)) }.max() ?? 0 }
    private static func best(_ f: [AVCaptureDevice.Format]) -> Int { f.map { top($0) }.max() ?? 0 }
    private static func stream(_ f: AVCaptureDevice.Format) -> Int {
        let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        return Int(d.width) * Int(d.height)
    }
    /// 4:3 and a usable stream.
    private static func photoShape(_ f: AVCaptureDevice.Format) -> Bool {
        let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        return d.width >= 1000 && abs(Double(d.width) / Double(max(1, d.height)) - 4.0 / 3) < 0.03
    }
    private static func sec(_ t: Double) -> String { String(format: "%.1f S", max(0, t)) }
    private static func short(_ s: String) -> String { String(s.uppercased().prefix(110)) }
}

/// One press: collects what comes back.
private final class LensShot: NSObject, AVCapturePhotoCaptureDelegate {
    struct Part { let lens: AVCaptureDevice.DeviceType?; let mp: Int; let at: Double }
    private let lock = NSLock()
    private var _parts: [Part] = [], _done = false, _taken: Double?, _error = ""
    private func sync<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    var parts: [Part] { sync { _parts } }
    var finished: Bool { sync { _done } }
    var taken: Double? { sync { _taken } }
    var error: String { sync { _error } }

    func photoOutput(_ output: AVCapturePhotoOutput, didCapturePhotoFor r: AVCaptureResolvedPhotoSettings) {
        let t = CACurrentMediaTime()
        sync { if _taken == nil { _taken = t } }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        var size = 0
        if let d = photo.fileDataRepresentation(), let s = CGImageSourceCreateWithData(d as CFData, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
           let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            size = Int((Double(w) * Double(h) / 1_000_000).rounded())
        }
        let part = Part(lens: photo.sourceDeviceType, mp: size, at: photo.timestamp.seconds)
        sync { if let error { _error = error.localizedDescription } else { _parts.append(part) } }
    }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor r: AVCaptureResolvedPhotoSettings, error: Error?) {
        sync { if let error, _error.isEmpty { _error = error.localizedDescription }; _done = true }
    }
}

/// Full page with the answers, made to be photographed (screenshot).
struct LensTestPage: View {
    @ObservedObject var cam: CameraModel
    @StateObject private var test = LensTest()
    @State private var copied = false

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    DotText(segments: [DotSegment(text: "LENS TEST")], rows: 9).frame(width: 140, height: 22)
                    Spacer()
                    if test.done { PageKey(text: copied ? "COPIED" : "COPY") { UIPasteboard.general.string = test.report; copied = true } }
                    BackWord { test.cancel(); cam.testOpen = false; Haptics.tap(); Sounds.shared.safe("fold") }
                }
                .frame(height: 32)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 5) {
                            if test.lines.isEmpty {
                                Text("Opens the three back cameras in different ways and measures what comes back. Point the phone at something bright, 2 m or more away, and hold it still. About 20 seconds. No photo is kept.")
                                    .font(.system(size: 13, design: .monospaced)).foregroundStyle(Color(white: 0.8))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(test.lines) { l in
                                Text(l.text).font(.system(size: land ? 12 : 11, weight: l.kind == 3 ? .bold : .regular, design: .monospaced))
                                    .foregroundStyle(l.kind == 1 ? Color(red: 0.24, green: 1, blue: 0.48) : (l.kind == 2 ? Theme.red : Color(white: l.kind == 3 ? 1 : 0.78)))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, l.kind == 3 ? 6 : 0)
                                    .id(l.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: test.lines.count) { if let l = test.lines.last { proxy.scrollTo(l.id, anchor: .bottom) } }
                }
                PageKey(text: test.running ? "TESTING" : (test.done ? "AGAIN" : "START"), on: !test.running) { copied = false; test.start(cam) }
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, land ? 70 : 20).padding(.top, land ? 18 : 70).padding(.bottom, land ? 22 : 44)
        }
        .background(Color(white: 0.03))
        .ignoresSafeArea()
        .onDisappear { test.cancel() }
    }
}
