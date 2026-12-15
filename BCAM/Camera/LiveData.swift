import Foundation
import QuartzCore

/// Readouts that change many times a second (meter, histogram). Not observed: views read them on their own timeline.
final class LiveData {
    static let shared = LiveData()
    var hist: [Float] = Array(repeating: 0, count: 64)
    var iso: Float = 0
    var shutter: Double = 0
    var meter: Float = 0
}

/// Eases a shown number toward its target frame by frame (time based, so 60 and 120 Hz feel the same).
final class Ease {
    private var v: Double?
    private var t: CFTimeInterval = 0
    let rate: Double
    init(rate: Double = 18) { self.rate = rate }
    var last: Double? { v }

    func value(_ target: Double) -> Double {
        let now = CACurrentMediaTime()
        guard let cur = v, target.isFinite else { v = target; t = now; return target }
        let dt = min(0.1, max(0, now - t))
        t = now
        let k = 1 - exp(-dt * rate)
        var n = cur + (target - cur) * k
        if abs(target - n) < abs(target) * 0.0005 + 1e-6 { n = target }
        v = n
        return n
    }
}
