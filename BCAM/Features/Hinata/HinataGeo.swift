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

    /// The province a place is really in, from the province outlines (about 11 m), not the 6 km grid.
    /// Reads only the outlines whose box holds the place. Falls back to the grid if the outlines are missing.
    func exactProvince(_ lon: Double, _ lat: Double) -> Int {
        guard let iu = Bundle.main.url(forResource: "hinata_poly", withExtension: "idx", subdirectory: "Geo"),
              let bu = Bundle.main.url(forResource: "hinata_poly", withExtension: "bin", subdirectory: "Geo"),
              let idx = try? Data(contentsOf: iu, options: .alwaysMapped),
              let bin = try? Data(contentsOf: bu, options: .alwaysMapped) else { return province(lon, lat) }
        let X = Int32((lon * 1e4).rounded()), Y = Int32((lat * 1e4).rounded()), x = Double(X) + 0.5, y = Double(Y) + 0.5
        var inside: [Int: Bool] = [:]
        idx.withUnsafeBytes { ib in bin.withUnsafeBytes { bb in
            let n = idx.count / 26
            for r in 0..<n {
                let o = r * 26
                func i32(_ k: Int) -> Int32 { ib.loadUnaligned(fromByteOffset: o + k, as: Int32.self) }
                guard X >= i32(2), Y >= i32(6), X <= i32(10), Y <= i32(14) else { continue }
                let prov = Int(ib.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                var at = Int(ib.loadUnaligned(fromByteOffset: o + 18, as: UInt32.self))
                let count = Int(ib.loadUnaligned(fromByteOffset: o + 22, as: UInt32.self))
                func next() -> Int64 {
                    var v: UInt64 = 0, sh: UInt64 = 0
                    while at < bb.count { let b = bb[at]; at += 1; v |= UInt64(b & 0x7f) << sh; if b < 0x80 { break }; sh += 7 }
                    return Int64(bitPattern: (v >> 1) ^ (0 &- (v & 1)))
                }
                var px: Int64 = 0, py: Int64 = 0, pts: [(Double, Double)] = []
                pts.reserveCapacity(count)
                for _ in 0..<count { px += next(); py += next(); pts.append((Double(px), Double(py))) }
                var odd = false, j = pts.count - 1
                for i in 0..<pts.count {                                      // even-odd: holes cancel out
                    let (xi, yi) = pts[i], (xj, yj) = pts[j]
                    if (yi > y) != (yj > y), x < (xj - xi) * (y - yi) / (yj - yi) + xi { odd.toggle() }
                    j = i
                }
                if odd { inside[prov] = !(inside[prov] ?? false) }
            }
        } }
        return inside.first { $0.value }?.key ?? province(lon, lat)
    }
}
