import AVFoundation
import CoreImage
import ImageIO
import Photos
import SwiftUI

/// One thing to send out: a photo / video from the library, or the picture as it looks on the EDIT page right now.
struct ExportItem {
    let name: String
    var asset: PHAsset? = nil
    var asIs = false                                                 // 3D files must not be drawn again
    var hasPlace = false
    var make: (() -> (CIImage, [String: Any])?)? = nil
}

final class ExportJob: ObservableObject {
    static let formats = ["ORIGINAL", "JPEG", "HEIF"], sizes = ["FULL", "3840", "2048", "1080"], qualities = ["MAX", "HIGH", "SMALL"]
    let items: [ExportItem]
    @Published var format = UserDefaults.standard.integer(forKey: "bcam.x.format") { didSet { UserDefaults.standard.set(format, forKey: "bcam.x.format") } }
    @Published var size = UserDefaults.standard.integer(forKey: "bcam.x.size") { didSet { UserDefaults.standard.set(size, forKey: "bcam.x.size") } }
    @Published var quality = UserDefaults.standard.object(forKey: "bcam.x.quality") as? Int ?? 1 { didSet { UserDefaults.standard.set(quality, forKey: "bcam.x.quality") } }
    @Published var keepPlace = false                                 // asked anew every time: the safe answer comes first
    @Published var busy = ""
    @Published var failed = ""
    private var stopped = false

    var places: Int { items.filter { $0.hasPlace }.count }
    var redraws: Bool { items.contains { $0.asset?.mediaType != .video && !$0.asIs } }

    init(_ items: [ExportItem]) { self.items = items }
    func stop() { stopped = true }

    /// main
    func run(on q: DispatchQueue, ctx: CIContext, done: @escaping ([URL]) -> Void) {
        guard busy.isEmpty else { return }
        failed = ""
        let set = Settings(format: format, side: [0, 3840, 2048, 1080][max(0, min(3, size))], quality: [1.0, 0.9, 0.7][max(0, min(2, quality))], keep: keepPlace)
        busy = "1/\(items.count)"
        q.async {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var out: [URL] = [], bad = 0
            for (i, it) in self.items.enumerated() {
                if self.stopped { return }
                DispatchQueue.main.async { self.busy = "\(i + 1)/\(self.items.count)" }
                autoreleasepool { if let u = Self.file(it, set, ctx, dir) { out.append(u) } else { bad += 1 } }
            }
            DispatchQueue.main.async {
                self.busy = ""
                guard !self.stopped else { return }
                if bad > 0 { self.failed = "ส่งออกไม่ได้ \(bad) ไฟล์ จึงไม่ได้ใส่ในชุดที่แชร์" }
                if !out.isEmpty { done(out) }
            }
        }
    }

    // MARK: making the files (background)

    struct Settings { let format: Int, side: Int, quality: Double, keep: Bool }

    private static func file(_ it: ExportItem, _ s: Settings, _ ctx: CIContext, _ dir: URL) -> URL? {
        if let a = it.asset, a.mediaType == .video { return movie(a, it.name, s, dir) }
        var img: CIImage?, props: [String: Any] = [:], png = false
        if let make = it.make {
            guard let r = make() else { return nil }
            img = r.0; props = r.1
        } else if let a = it.asset {
            let o = PHImageRequestOptions()
            o.isSynchronous = true; o.isNetworkAccessAllowed = true; o.version = .current; o.deliveryMode = .highQualityFormat
            var data: Data?, uti = ""
            PHImageManager.default().requestImageDataAndOrientation(for: a, options: o) { d, u, _, _ in data = d; uti = u ?? "" }
            guard let data else { return nil }
            png = uti.contains("png")
            let ext = uti.contains("heic") || uti.contains("heif") ? "heic" : (png ? "png" : (uti.contains("gif") ? "gif" : "jpg"))
            if it.asIs || ext == "gif" || (s.format == 0 && s.side == 0) {                // the very same file, only without the position if wanted
                if s.keep || !hasPlace(data) { return write(data, it.name, ext, dir) }
                if let clean = withoutPlace(data) { return write(clean, it.name, ext, dir) }
            }
            guard let c = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
            img = c; props = c.properties
        }
        guard var p = img else { return nil }
        props[kCGImagePropertyOrientation as String] = 1
        if var t = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] { t[kCGImagePropertyTIFFOrientation as String] = 1; props[kCGImagePropertyTIFFDictionary as String] = t }
        if !s.keep { props[kCGImagePropertyGPSDictionary as String] = nil }
        let long = max(p.extent.width, p.extent.height)
        if s.side > 0, long > CGFloat(s.side) {
            let k = CGFloat(s.side) / long
            let w = (p.extent.width * k).rounded(), h = (p.extent.height * k).rounded()
            p = p.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
                .cropped(to: CGRect(x: (p.extent.minX * k).rounded(), y: (p.extent.minY * k).rounded(), width: w, height: h))
        }
        p = p.settingProperties(props)
        let opt = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): s.quality]
        var data: Data?, ext = "jpg"
        if s.format == 2 { data = ctx.heifRepresentation(of: p, format: .RGBA8, colorSpace: EditEngine.space, options: opt); ext = "heic" }
        else if s.format == 0, png { data = ctx.pngRepresentation(of: p, format: .RGBA8, colorSpace: EditEngine.space, options: [:]); ext = "png" }
        else { data = ctx.jpegRepresentation(of: p, colorSpace: EditEngine.space, options: opt) }
        guard var d = data else { return nil }
        if !s.keep, hasPlace(d) {                                                            // look, don't trust
            guard let clean = withoutPlace(d) else { return nil }
            d = clean
        }
        return write(d, it.name, ext, dir)
    }

    private static func write(_ d: Data, _ name: String, _ ext: String, _ dir: URL) -> URL? {
        var u = dir.appendingPathComponent(name + "." + ext), n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name)_\(n)." + ext); n += 1 }
        return (try? d.write(to: u)) != nil ? u : nil
    }

    static func hasPlace(_ d: Data) -> Bool {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return false }
        for i in 0..<max(1, CGImageSourceGetCount(s)) {
            let p = CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [String: Any]
            if let g = p?[kCGImagePropertyGPSDictionary as String] as? [String: Any], g[kCGImagePropertyGPSLatitude as String] != nil { return true }
        }
        return false
    }

    /// Same pixels, no position. nil when the position could not be taken out for certain.
    private static func withoutPlace(_ d: Data) -> Data? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let type = CGImageSourceGetType(s) else { return nil }
        let a = NSMutableData()
        if let dst = CGImageDestinationCreateWithData(a, type, CGImageSourceGetCount(s), nil) {
            let opt = [kCGImageMetadataShouldExcludeGPS as String: true] as CFDictionary
            if CGImageDestinationCopyImageSource(dst, s, opt, nil), a.length > 0, !hasPlace(a as Data) { return a as Data }
        }
        guard CGImageSourceGetCount(s) == 1 else { return nil }
        let b = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(b, type, 1, nil) else { return nil }
        let opt = [kCGImagePropertyGPSDictionary as String: kCFNull as Any, kCGImageDestinationLossyCompressionQuality as String: 0.97] as CFDictionary
        CGImageDestinationAddImageFromSource(dst, s, 0, opt)
        guard CGImageDestinationFinalize(dst), !hasPlace(b as Data) else { return nil }
        return b as Data
    }

    private static func movie(_ a: PHAsset, _ name: String, _ s: Settings, _ dir: URL) -> URL? {
        let o = PHVideoRequestOptions(); o.isNetworkAccessAllowed = true; o.version = .current; o.deliveryMode = .highQualityFormat
        let gate = DispatchSemaphore(value: 0)
        var av: AVAsset?
        PHImageManager.default().requestAVAsset(forVideo: a, options: o) { x, _, _ in av = x; gate.signal() }
        gate.wait()
        guard let av else { return nil }
        let u = dir.appendingPathComponent(name + ".mov")
        try? FileManager.default.removeItem(at: u)
        if s.keep, let f = av as? AVURLAsset { return (try? FileManager.default.copyItem(at: f.url, to: u)) != nil ? u : nil }
        guard let e = AVAssetExportSession(asset: av, presetName: AVAssetExportPresetPassthrough) else { return nil }
        e.outputURL = u; e.outputFileType = .mov
        if !s.keep { e.metadataItemFilter = .forSharing() }                                  // iOS's own filter: takes out position and personal data
        e.exportAsynchronously { gate.signal() }
        gate.wait()
        return e.status == .completed ? u : nil
    }
}

struct ExportPage: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject var job: ExportJob

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            VStack(alignment: .leading, spacing: land ? 12 : 20) {
                HStack {
                    DotText(segments: [DotSegment(text: "EXPORT")], rows: 9).frame(width: 100, height: 22)
                    Text(job.items.count == 1 ? "1 ไฟล์" : "\(job.items.count) ไฟล์").font(.system(size: 14)).foregroundStyle(Color(white: 0.6))
                    Spacer()
                    PageKey(text: "CLOSE") { close() }
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: land ? 12 : 20) {
                        if job.redraws {
                            choice("FORMAT", ExportJob.formats, job.format) { job.format = $0 }
                            choice("SIZE", ExportJob.sizes, job.size) { job.size = $0 }
                            if job.format != 0 || job.size != 0 { choice("QUALITY", ExportJob.qualities, job.quality) { job.quality = $0 } }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            if job.places > 0 {
                                choice("LOCATION", ["REMOVE", "KEEP"], job.keepPlace ? 1 : 0) { job.keepPlace = $0 == 1 }
                                Text(job.keepPlace ? "มีพิกัดติดไป \(job.places) จาก \(job.items.count) ไฟล์ คนที่ได้ไฟล์จะเห็นว่าถ่ายที่ไหน"
                                                   : "มีพิกัดอยู่ \(job.places) จาก \(job.items.count) ไฟล์ จะลบออกจากไฟล์ที่ส่ง รูปในเครื่องยังมีพิกัดเหมือนเดิม")
                                    .font(.system(size: 13)).foregroundStyle(job.keepPlace ? Theme.red : Color(white: 0.65))
                            } else {
                                Text("ไม่มีพิกัด GPS ในชุดนี้").font(.system(size: 13)).foregroundStyle(Color(white: 0.6))
                            }
                        }
                        if !job.failed.isEmpty { Text(job.failed).font(.system(size: 13)).foregroundStyle(Theme.red) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                PageKey(text: job.busy.isEmpty ? "SHARE" : "MAKING " + job.busy, on: true) { go() }.frame(maxWidth: .infinity)
            }
            .padding(.horizontal, land ? 70 : 22).padding(.top, land ? 24 : 70).padding(.bottom, land ? 24 : 44)
        }
        .background(Color.black)
        .ignoresSafeArea()
    }

    private func go() {
        job.run(on: cam.processQ, ctx: cam.ciContext) { urls in
            ShareSheet.present(urls)
            if job.failed.isEmpty { cam.export = nil; cam.selecting = false }
        }
    }

    private func close() { job.stop(); cam.export = nil }

    private func choice(_ title: String, _ names: [String], _ now: Int, _ set: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.dot(11)).foregroundStyle(Color(white: 0.6))
            HStack(spacing: 8) { ForEach(names.indices, id: \.self) { i in PageKey(text: names[i], on: i == now) { set(i) } } }
        }
    }
}
