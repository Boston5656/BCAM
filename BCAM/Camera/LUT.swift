import CoreImage
import Foundation

/// A colour look: either "STD" (no LUT) or a 3D LUT loaded from a .cube file.
struct Look: Identifiable {
    let id: String
    let name: String
    let dimension: Int
    let data: Data?

    static let standard = Look(id: "none", name: "STD", dimension: 0, data: nil)

    func makeFilter() -> CIFilter? {
        guard let data = data, dimension > 1 else { return nil }
        let f = CIFilter(name: "CIColorCubeWithColorSpace")
        f?.setValue(dimension, forKey: "inputCubeDimension")
        f?.setValue(data, forKey: "inputCubeData")
        f?.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        return f
    }

    func apply(_ image: CIImage) -> CIImage {
        guard let f = makeFilter() else { return image }
        f.setValue(image, forKey: kCIInputImageKey)
        return f.outputImage ?? image
    }
}

enum LUTLoader {
    static let order = ["GR_Positive", "GR_Negative", "GR_HighContrast_BW", "GR_Night", "PT_Red", "PT_Green", "PT_Blue", "PT_Yellow",
                        "HS_Natural", "HS_Portrait", "HS_Deep", "HS_Mono", "DK_Film", "JP_Clear", "JP_Moss", "JP_Nex", "JP_Toy", "JP_Win", "JP_Sepia", "JP_Koyo",
                        "TOY_Lomo", "TOY_Holga", "8BIT_GameBoy", "8BIT_Color", "16BIT_Color"]

    /// Parses an Adobe/Resolve style .cube (red changes fastest) into RGBA float data for CIColorCube.
    static func parse(_ text: String) -> (Int, Data)? {
        var size = 0
        var vals: [Float] = []
        vals.reserveCapacity(65 * 65 * 65 * 4)
        text.enumerateLines { line, _ in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { return }
            if t.hasPrefix("LUT_3D_SIZE") {
                size = Int(t.split(separator: " ").last ?? "") ?? 0
                return
            }
            if let first = t.first, first.isLetter { return }
            let p = t.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if p.count >= 3, let r = Float(p[0]), let g = Float(p[1]), let b = Float(p[2]) {
                vals.append(r); vals.append(g); vals.append(b); vals.append(1)
            }
        }
        guard size > 1, vals.count == size * size * size * 4 else { return nil }
        let data = vals.withUnsafeBufferPointer { Data(buffer: $0) }
        return (size, data)
    }

    /// OSMK COLOR names for the built-in looks. The files keep their names, so stars and edits keep pointing at them;
    /// only the name shown changes. Families: OSMK•G, OSMK•H, OSMK•DK, TOY.
    static let own = ["GR_Positive": "OSMK•G POSI", "GR_Negative": "OSMK•G NEX", "GR_HighContrast_BW": "OSMK•G HC MONO", "GR_Night": "OSMK•G NIGHT", "PT_Red": "OSMK•PT RED", "PT_Green": "OSMK•PT GREEN", "PT_Blue": "OSMK•PT BLUE", "PT_Yellow": "OSMK•PT YELLOW",
                      "HS_Natural": "OSMK•H NATURAL", "HS_Portrait": "OSMK•H PORTRAIT", "HS_Deep": "OSMK•H DEEP", "HS_Mono": "OSMK•H MONO",
                      "DK_Film": "OSMK•DK FILM", "JP_Clear": "OSMK•JP CLEAR", "JP_Moss": "OSMK•JP MOSS", "JP_Nex": "OSMK•JP NEX", "JP_Toy": "OSMK•JP TOY", "JP_Win": "OSMK•JP WIN", "JP_Sepia": "OSMK•JP SEPIA", "JP_Koyo": "OSMK•JP KOYO",
                      "8BIT_GameBoy": "TOYBOY", "8BIT_Color": "TOY 8BIT", "16BIT_Color": "TOY 16BIT"]
    /// The built-in looks as they were before this list grew (already copied into the LUTs folder on older installs).
    static let firstSet = ["GR_Positive", "GR_Negative", "GR_HighContrast_BW", "GR_Night", "HS_Natural", "HS_Portrait", "HS_Mono",
                           "TOY_Lomo", "TOY_Holga", "8BIT_GameBoy", "8BIT_Color", "16BIT_Color"]

    static func shortName(_ s: String) -> String {
        if let n = own[s] { return n }
        var n = s.uppercased()
        let map = ["HIGHCONTRAST": "HC", "POSITIVE": "POS", "NEGATIVE": "NEG", "NATURAL": "NAT",
                   "PORTRAIT": "PORT", "COLOR": "COL", "_": " "]
        for (k, v) in map { n = n.replacingOccurrences(of: k, with: v) }
        return n
    }

    static func loadAll() -> [Look] {
        var looks = [Look.standard]
        let urls = Bundle.main.urls(forResourcesWithExtension: "cube", subdirectory: "LUTs") ?? []
        let sorted = urls.sorted { a, b in
            let ia = order.firstIndex(of: a.deletingPathExtension().lastPathComponent) ?? 999
            let ib = order.firstIndex(of: b.deletingPathExtension().lastPathComponent) ?? 999
            return ia == ib ? a.lastPathComponent < b.lastPathComponent : ia < ib
        }
        for u in sorted {
            guard let s = try? String(contentsOf: u, encoding: .utf8), let parsed = parse(s) else { continue }
            let base = u.deletingPathExtension().lastPathComponent
            looks.append(Look(id: base, name: shortName(base), dimension: parsed.0, data: parsed.1))
        }
        return looks
    }
}
