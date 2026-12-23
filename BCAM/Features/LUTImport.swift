import CoreGraphics
import Foundation
import ImageIO

/// User-imported LUTs (.cube, or .png as HALD / square-tile / strip) kept in Documents/LUTs.
enum LUTImport {
    static var folder: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Copies the files in; returns the names (without extension) that parsed OK.
    static func importFiles(_ urls: [URL]) -> [String] {
        var ok: [String] = []
        for src in urls {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            let ext = src.pathExtension.lowercased()
            guard ext == "cube" || ext == "png", let data = try? Data(contentsOf: src) else { continue }
            let valid = ext == "cube" ? (String(data: data, encoding: .utf8).flatMap { LUTLoader.parse($0) } != nil) : (parsePNG(data) != nil)
            guard valid else { continue }
            let base = src.deletingPathExtension().lastPathComponent
            let dst = folder.appendingPathComponent(base + "." + ext)
            try? FileManager.default.removeItem(at: dst)
            if (try? data.write(to: dst, options: .atomic)) != nil { ok.append(base) }
        }
        return ok
    }

    /// First launch: copy the built-in LUTs into Documents/LUTs so they show up in the Files app
    /// (On My iPhone › B•CAM › LUTs) where they can be renamed, sorted into folders or deleted.
    /// Each built-in look is copied in once, so a new look in an update arrives too, and one you deleted stays deleted.
    static func seedIfNeeded() {
        let d = UserDefaults.standard, listKey = "bcam.lutsSeededList"
        var done = Set(d.stringArray(forKey: listKey) ?? (d.bool(forKey: "bcam.lutsSeeded") ? LUTLoader.firstSet : []))
        let urls = Bundle.main.urls(forResourcesWithExtension: "cube", subdirectory: "LUTs") ?? []
        for u in urls {
            let base = u.deletingPathExtension().lastPathComponent
            guard !done.contains(base) else { continue }
            let dst = folder.appendingPathComponent(u.lastPathComponent)
            if !FileManager.default.fileExists(atPath: dst.path) { try? FileManager.default.copyItem(at: u, to: dst) }
            done.insert(base)
        }
        d.set(Array(done).sorted(), forKey: listKey); d.set(true, forKey: "bcam.lutsSeeded")
    }

    /// The name shown: the OSMK name for a built-in look, KOYO joins the JP family, anything else from its file name.
    static func displayName(_ base: String) -> String {
        if let n = LUTLoader.own[base] { return n }
        let up = base.replacingOccurrences(of: "_", with: " ").uppercased()
        if up.hasPrefix("KOYO") { return String(("JP " + up).prefix(14)) }
        return String(up.prefix(12))
    }

    /// STD + every .cube / .png under Documents/LUTs (sub-folders included), sorted by path.
    static func loadLibrary() -> [Look] {
        seedIfNeeded()
        var out = [Look.standard]
        let root = folder
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return out }
        var files: [URL] = []
        for case let u as URL in en where ["cube", "png"].contains(u.pathExtension.lowercased()) { files.append(u) }
        let rootPath = root.standardizedFileURL.path
        // grouped by folder, then by the name shown, so each family (OSMK•G, OSMK•H, JP, TOY …) sits together
        func key(_ u: URL) -> String { u.deletingLastPathComponent().path + "/" + displayName(u.deletingPathExtension().lastPathComponent) }
        for u in files.sorted(by: { key($0).localizedStandardCompare(key($1)) == .orderedAscending }) {
            guard let data = try? Data(contentsOf: u) else { continue }
            let parsed: (Int, Data)? = u.pathExtension.lowercased() == "cube"
                ? String(data: data, encoding: .utf8).flatMap { LUTLoader.parse($0) }
                : parsePNG(data)
            guard let p = parsed else { continue }
            var rel = u.standardizedFileURL.path
            if rel.hasPrefix(rootPath) { rel = String(rel.dropFirst(rootPath.count)) }
            out.append(Look(id: "file:" + rel, name: displayName(u.deletingPathExtension().lastPathComponent), dimension: p.0, data: p.1))
        }
        return out
    }

    static func delete(_ look: Look) {
        guard look.id.hasPrefix("file:") else { return }
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: folder.standardizedFileURL.path + String(look.id.dropFirst(5))))
    }

    /// PNG LUTs: HALD (side = L³, cube = L²), square tiles (same size, b-slices in a grid), or a horizontal strip (w = h²).
    static func parsePNG(_ data: Data) -> (Int, Data)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        guard w > 0, h > 0, w * h <= 4096 * 4096 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        func at(_ x: Int, _ y: Int) -> (Float, Float, Float) {
            let i = (y * w + x) * 4
            return (Float(px[i]) / 255, Float(px[i + 1]) / 255, Float(px[i + 2]) / 255)
        }
        var n = 0
        var sample: (Int, Int, Int) -> (Float, Float, Float) = { _, _, _ in (0, 0, 0) }

        if w == h * h {                                  // strip: tile b along x, r inside tile, g along y
            n = h
            let down = at(0, n - 1).1 > at(0, 0).1
            sample = { r, g, b in at(b * n + r, down ? g : n - 1 - g) }
        } else if w == h {
            let l = Int((pow(Double(w), 1.0 / 3.0)).rounded())
            guard l > 1, l * l * l == w else { return nil }
            n = l * l
            let probe = at(n, 0)                         // index n: HALD → g steps, tiles → next b slice
            if probe.1 >= probe.2 {                      // HALD: raster order is already r, then g, then b
                sample = { r, g, b in
                    let idx = r + g * n + b * n * n
                    return at(idx % w, idx / w)
                }
            } else {                                     // square tiles: l×l grid of n×n slices
                let down = at(0, n - 1).1 > at(0, 0).1
                sample = { r, g, b in at((b % l) * n + r, (b / l) * n + (down ? g : n - 1 - g)) }
            }
        } else {
            return nil
        }
        guard n >= 2, n <= 128 else { return nil }
        var vals = [Float](repeating: 1, count: n * n * n * 4)
        var k = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = sample(r, g, b)
            vals[k] = c.0; vals[k + 1] = c.1; vals[k + 2] = c.2
            k += 4
        } } }
        let out = vals.withUnsafeBufferPointer { Data(buffer: $0) }
        return (n, out)
    }
}
