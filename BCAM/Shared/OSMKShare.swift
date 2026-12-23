import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// What the app hands to the OSUMIKA widgets: the rough place (for the sun) and the latest photo with its details.
/// Kept in the shared App Group. AltStore may rename the group for your Apple ID and writes the real name into
/// ALTAppGroups, so that is read first.
enum OSMKShare {
    static var groupID: String {
        if let g = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first, !g.isEmpty { return g }
        return "group.com.boston.bcam"
    }
    static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }
    static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) }

    /// Rounded to about a kilometre, as HINATA keeps it.
    static func savePlace(lat: Double, lon: Double, name: String? = nil) {
        guard let d = defaults else { return }
        d.set((lat * 100).rounded() / 100, forKey: "lat"); d.set((lon * 100).rounded() / 100, forKey: "lon")
        if let name { d.set(name, forKey: "place") }
    }
    static func place() -> (lat: Double, lon: Double, name: String?)? {
        guard let d = defaults, d.object(forKey: "lat") != nil else { return nil }
        return (d.double(forKey: "lat"), d.double(forKey: "lon"), d.string(forKey: "place"))
    }

    /// The newest photo, made small for the widget (long side 900 px), plus the lines shown beside it.
    static func savePhoto(_ image: CGImage, info: [String: String]) {
        guard let dir = folder else { return }
        let s = min(1, 900 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * s)), h = max(1, Int(Double(image.height) * s))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return }
        let url = dir.appendingPathComponent("widget_photo.jpg")
        if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
        if let data = try? JSONSerialization.data(withJSONObject: info) { try? data.write(to: dir.appendingPathComponent("widget_photo.json")) }
    }
    static func photo() -> (CGImage, [String: String])? {
        guard let dir = folder,
              let src = CGImageSourceCreateWithURL(dir.appendingPathComponent("widget_photo.jpg") as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let info = (try? Data(contentsOf: dir.appendingPathComponent("widget_photo.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
        return (img, info)
    }

    /// A short line per widget size saying how far its last picture got (shown under VERSION in the app).
    static func log(_ tag: String, _ line: String) {
        guard let dir = folder else { return }
        try? line.write(to: dir.appendingPathComponent("widget_\(tag).txt"), atomically: false, encoding: .utf8)
    }
    static func logs() -> String {
        guard let dir = folder else { return "NO GROUP" }
        return ["S", "M", "L"].map { t in t + " " + ((try? String(contentsOf: dir.appendingPathComponent("widget_\(t).txt"), encoding: .utf8)) ?? "-") }
            .joined(separator: " - ")
    }

    /// Which photo the widgets show: the newest one (follows each new shot and Safelight edit) or one picked in WIDGET.
    static var photoPinned: String? {
        get { defaults?.string(forKey: "photoPinned") }
        set { defaults?.set(newValue, forKey: "photoPinned") }
    }
}
