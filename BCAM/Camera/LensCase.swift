import SwiftUI

/// A "lens" from the case: a focal range the zoom is held to (prime = one focal), plus the shape drawn for it.
struct LensProfile: Equatable {
    let name: String
    let a: CGFloat, b: CGFloat          // focal range, 35 mm equivalent
    let tag: String
    let r: Double, h: Double            // drawing: radius, length
    var white = false, foot = false, hood = false, bulb = false
    var prime: Bool { a == b }

    static let all: [LensProfile] = [
        // primes
        LensProfile(name: "14", a: 14, b: 14, tag: "ULTRA WIDE", r: 2.7, h: 3.4, bulb: true),
        LensProfile(name: "20", a: 20, b: 20, tag: "WIDE", r: 2.5, h: 3.2),
        LensProfile(name: "24", a: 24, b: 24, tag: "WIDE", r: 2.4, h: 3.0),
        LensProfile(name: "28", a: 28, b: 28, tag: "STREET", r: 2.2, h: 1.5),
        LensProfile(name: "35", a: 35, b: 35, tag: "STREET", r: 2.3, h: 2.9),
        LensProfile(name: "40", a: 40, b: 40, tag: "PANCAKE", r: 2.2, h: 1.2),
        LensProfile(name: "50", a: 50, b: 50, tag: "NORMAL", r: 2.5, h: 3.4),
        LensProfile(name: "85", a: 85, b: 85, tag: "PORTRAIT", r: 2.9, h: 4.0),
        LensProfile(name: "100", a: 100, b: 100, tag: "MACRO", r: 2.3, h: 4.8),
        LensProfile(name: "135", a: 135, b: 135, tag: "TELE", r: 2.7, h: 5.2),
        LensProfile(name: "200", a: 200, b: 200, tag: "SUPER TELE", r: 2.7, h: 6.6, hood: true),
        // zooms
        LensProfile(name: "14-24", a: 14, b: 24, tag: "ULTRA WIDE ZOOM", r: 2.9, h: 5.0, bulb: true),
        LensProfile(name: "16-35", a: 16, b: 35, tag: "WIDE ZOOM", r: 2.5, h: 4.6),
        LensProfile(name: "24-70", a: 24, b: 70, tag: "STANDARD ZOOM", r: 2.6, h: 5.4),
        LensProfile(name: "28-70", a: 28, b: 70, tag: "FAST ZOOM", r: 2.8, h: 5.6),
        LensProfile(name: "24-105", a: 24, b: 105, tag: "TRAVEL ZOOM", r: 2.4, h: 5.0),
        LensProfile(name: "24-120", a: 24, b: 120, tag: "ALL ROUND", r: 2.5, h: 4.8),
        LensProfile(name: "35-150", a: 35, b: 150, tag: "PORTRAIT ZOOM", r: 2.7, h: 6.4),
        LensProfile(name: "70-200", a: 70, b: 200, tag: "TELE ZOOM", r: 2.5, h: 9.2, white: true, foot: true),
        LensProfile(name: "100-400", a: 100, b: 400, tag: "WILDLIFE", r: 2.6, h: 8.6, white: true, foot: true),
        LensProfile(name: "150-600", a: 150, b: 600, tag: "SPORTS", r: 2.8, h: 11, white: true, foot: true, hood: true)]

    static func named(_ n: String?) -> LensProfile? { n.flatMap { n in all.first { $0.name == n } } }

    /// Real detail left after cropping from the nearest real camera (13 / 24 / 100 mm, 48MP each).
    static func mp(_ f: CGFloat) -> Int {
        let src: CGFloat = f < 24 ? 13 : (f < 100 ? 24 : 100)
        return max(1, Int((48 / pow(max(f, src) / src, 2)).rounded()))
    }
    var mpRange: (lo: Int, hi: Int) {
        var lo = 99, hi = 0
        for f in stride(from: a, through: b, by: 1) { let m = Self.mp(f); lo = min(lo, m); hi = max(hi, m) }
        return (lo, hi)
    }
    var mpText: String { prime ? "\(Self.mp(a))MP" : "\(mpRange.lo)-\(mpRange.hi)MP" }
    var lowMP: Bool { mpRange.lo < 5 }
}

extension CameraModel {
    var mountedLens: LensProfile? { LensProfile.named(lensName) }

    /// Swipe list: FREE, then the ★ lenses, then every other lens in the case.
    var lensItems: [String?] {
        let fav = LensProfile.all.filter { favLenses.contains($0.name) }.map { Optional($0.name) }
        let rest = LensProfile.all.filter { !favLenses.contains($0.name) }.map { Optional($0.name) }
        return [nil] + fav + rest
    }

    /// Zoom factor kept inside the camera's range and the mounted lens.
    func clampZoom(_ z: CGFloat) -> CGFloat {
        if stereoMode { return zoomBase }                 // 3D needs both lenses: always 24 mm
        if trioMode { return 1 }                          // TRIO looks through the widest lens
        var v = max(1, min(zoomBase * 40, z))
        if !isFrontLens, let L = mountedLens {
            v = max(L.a / 24 * zoomBase, min(L.b / 24 * zoomBase, v))
        }
        return max(1, v)
    }

    func mountLens(_ name: String?) {
        guard name != lensName else { return }
        lensName = name
        Haptics.tap()
        if let L = mountedLens, !isFrontLens {
            let f = max(L.a, min(L.b, focalNow))
            setZoom(f / 24 * zoomBase)
        }
    }

    /// Slide on a prime: swap to the next ★ prime.
    func swapPrime(_ dir: Int) {
        let primes = LensProfile.all.filter { $0.prime && favLenses.contains($0.name) }.map { $0.name }
        guard let cur = lensName, let k = primes.firstIndex(of: cur) else { return }
        let n = k + dir
        guard primes.indices.contains(n) else { return }
        mountLens(primes[n])
    }

    func toggleFavLens(_ name: String) {
        if favLenses.contains(name) { favLenses.remove(name) } else { favLenses.insert(name) }
        Haptics.tick()
    }

    var mpNow: Int { trioMode ? (trioBig ? 48 : 12) : LensProfile.mp(focalNow) }
    /// "70-200 · 85MM 4MP" / "35MM 23MP"
    var lensHeader: String {
        if isFrontLens { return "FRONT" }
        if trioMode { return "TRIO 3 X \(mpNow)MP" }
        let f = "\(Int(focalNow.rounded()))MM \(mpNow)MP"
        return lensName.map { "\($0) · " + f } ?? f
    }
}

// MARK: - shooting program (swipe the top display in CAMERA mode): P all auto · S shutter set · M shutter + ISO set
extension CameraModel {
    var program: String { shIdx == 0 && isoIdx == 0 ? "P" : (isoIdx == 0 ? "S" : (shIdx == 0 ? "I" : "M")) }

    func cycleProgram(_ dir: Int) {
        let order = ["P", "S", "M"]
        let i = order.firstIndex(of: program) ?? 2
        setProgram(order[(i + dir + order.count) % order.count])
    }

    /// Entering S / M starts from what the camera is doing now, so the picture doesn't jump.
    func setProgram(_ p: String) {
        let w = manualActive
        func nearSh() -> Int {
            let t = max(liveShutter, 1e-5)
            return 1 + (shValues.indices.min { abs(log(shValues[$0] / t)) < abs(log(shValues[$1] / t)) } ?? 0)
        }
        func nearISO() -> Int {
            let t = Double(max(liveISO, 1))
            return 1 + (isoValues.indices.min { abs(log(Double(isoValues[$0]) / t)) < abs(log(Double(isoValues[$1]) / t)) } ?? 0)
        }
        switch p {
        case "P": shIdx = 0; isoIdx = 0; if let m = Self.modes.firstIndex(of: "EV") { mode = m }
        case "S":
            if shIdx == 0, !shValues.isEmpty { shIdx = nearSh() }
            isoIdx = 0; if let m = Self.modes.firstIndex(of: "SHUTTER") { mode = m }
        default:
            if shIdx == 0, !shValues.isEmpty { shIdx = nearSh() }
            if isoIdx == 0, !isoValues.isEmpty { isoIdx = nearISO() }
            if let m = Self.modes.firstIndex(of: "SHUTTER") { mode = m }
        }
        menuOpen = false
        manualChanged(from: w) { applyExposure() }
        save()
        Haptics.tap()
    }
}
