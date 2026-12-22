import Foundation

/// The HINATA map: provinces on a 0.06° grid (made at build time from Natural Earth, public domain).
/// Loaded when HINATA opens and dropped when it closes. Coarse on purpose: country and province, never streets.
final class HinataGeo {
    struct Area { let name: String; let box: [Double] }               // box = [west, south, east, north]
    let w: Int, h: Int
    private let grid: [UInt16]
    let provinces: [Area]
    let provinceCountry: [Int]
    let countries: [Area]

    init?() {
        guard let gu = Bundle.main.url(forResource: "hinata", withExtension: "grid", subdirectory: "Geo"),
              let ju = Bundle.main.url(forResource: "hinata", withExtension: "json", subdirectory: "Geo"),
              let packed = try? Data(contentsOf: gu),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
              let jd = try? Data(contentsOf: ju),
              let j = try? JSONSerialization.jsonObject(with: jd) as? [String: Any],
              let w = j["w"] as? Int, let h = j["h"] as? Int,
              let ps = j["p"] as? [[String: Any]], let cs = j["c"] as? [[String: Any]],
              raw.count == w * h * 2 else { return nil }
        self.w = w; self.h = h
        grid = raw.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }
        provinces = ps.map { Area(name: $0["n"] as? String ?? "?", box: $0["b"] as? [Double] ?? [0, 0, 0, 0]) }
        provinceCountry = ps.map { $0["c"] as? Int ?? -1 }
        countries = cs.map { Area(name: $0["n"] as? String ?? "?", box: $0["b"] as? [Double] ?? [-12, -9, 12, 9]) }
    }

    /// Province index at a place, or -1 for sea.
    @inline(__always) func province(_ lon: Double, _ lat: Double) -> Int {
        var l = lon.truncatingRemainder(dividingBy: 360); if l > 180 { l -= 360 } else if l < -180 { l += 360 }
        let x = Int((l + 180) / 360 * Double(w)), y = Int((90 - lat) / 180 * Double(h))
        guard x >= 0, x < w, y >= 0, y < h else { return -1 }
        return Int(grid[y * w + x]) - 1
    }
    @inline(__always) func country(ofProvince p: Int) -> Int { p >= 0 && p < provinceCountry.count ? provinceCountry[p] : -1 }
}
