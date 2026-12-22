import Foundation

/// Where the sun is, worked out here from date, time, time zone and place (NOAA solar equations). No service is asked.
enum Solar {
    struct Pos { var az: Double; var alt: Double; var dec: Double; var eot: Double; var subLat: Double; var subLon: Double }
    struct Events {
        var rise: Double?, set: Double?, noon: Double
        var civilDawn: Double?, civilDusk: Double?
        var goldenAM: (Double, Double)?, goldenPM: (Double, Double)?
        var blueAM: (Double, Double)?, bluePM: (Double, Double)?
        var path: [(Double, Double)]                 // (minute, altitude) every 4 minutes
    }
    private static let R = Double.pi / 180

    private static func julian(_ y0: Int, _ m0: Int, _ d: Int) -> Double {
        var y = y0, m = m0
        if m <= 2 { y -= 1; m += 12 }
        let a = y / 100, b = 2 - a + a / 4
        return floor(365.25 * Double(y + 4716)) + floor(30.6001 * Double(m + 1)) + Double(d) + Double(b) - 1524.5
    }

    /// `minute` = minutes after local midnight on `day` (y, m, d); `tz` = hours east of UTC.
    static func pos(_ day: (Int, Int, Int), _ minute: Double, lat: Double, lon: Double, tz: Double) -> Pos {
        let t = (julian(day.0, day.1, day.2) + minute / 1440 - tz / 24 - 2451545) / 36525
        let l0 = (280.46646 + t * (36000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + t * (35999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let c = sin(m * R) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * m * R) * (0.019993 - 0.000101 * t) + sin(3 * m * R) * 0.000289
        let om = 125.04 - 1934.136 * t, lam = l0 + c - 0.00569 - 0.00478 * sin(om * R)
        let eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let eps = eps0 + 0.00256 * cos(om * R)
        let dec = asin(sin(eps * R) * sin(lam * R)) / R
        let y = pow(tan(eps / 2 * R), 2)
        let eot = 4 / R * (y * sin(2 * l0 * R) - 2 * e * sin(m * R) + 4 * e * y * sin(m * R) * cos(2 * l0 * R)
                           - 0.5 * y * y * sin(4 * l0 * R) - 1.25 * e * e * sin(2 * m * R))
        var tst = (minute + eot + 4 * lon - 60 * tz).truncatingRemainder(dividingBy: 1440); if tst < 0 { tst += 1440 }
        let ha = tst / 4 < 0 ? tst / 4 + 180 : tst / 4 - 180
        let zen = acos(max(-1, min(1, sin(lat * R) * sin(dec * R) + cos(lat * R) * cos(dec * R) * cos(ha * R)))) / R
        var alt = 90 - zen
        if alt > -0.575 {                                                     // atmospheric refraction
            let te = tan(alt * R)
            let r = alt > 85 ? 0 : alt > 5 ? 58.1 / te - 0.07 / pow(te, 3) + 0.000086 / pow(te, 5)
                : 1735 + alt * (-518.2 + alt * (103.4 + alt * (-12.79 + alt * 0.711)))
            alt += r / 3600
        }
        let den = cos(lat * R) * sin(zen * R)
        var az = den == 0 ? 180 : acos(max(-1, min(1, (sin(lat * R) * cos(zen * R) - sin(dec * R)) / den))) / R
        az = ha > 0 ? (az + 180).truncatingRemainder(dividingBy: 360) : (540 - az).truncatingRemainder(dividingBy: 360)
        var sl = -((minute - tz * 60) / 4) + 180 - eot / 4
        sl = (sl + 540).truncatingRemainder(dividingBy: 360) - 180
        return Pos(az: az, alt: alt, dec: dec, eot: eot, subLat: dec, subLon: sl)
    }

    static func events(_ day: (Int, Int, Int), lat: Double, lon: Double, tz: Double) -> Events {
        var p: [(Double, Double)] = []
        for m in stride(from: 0.0, through: 1440, by: 4) { p.append((m, pos(day, m, lat: lat, lon: lon, tz: tz).alt)) }
        func cross(_ h: Double, up: Bool) -> Double? {
            for i in 1..<p.count {
                let a = p[i - 1], b = p[i]
                if up ? (a.1 < h && b.1 >= h) : (a.1 >= h && b.1 < h) { return a.0 + (h - a.1) / (b.1 - a.1) * 4 }
            }
            return nil
        }
        func span(_ a: Double?, _ b: Double?) -> (Double, Double)? { if let a, let b { return (min(a, b), max(a, b)) }; return nil }
        let noonPos = pos(day, 720, lat: lat, lon: lon, tz: tz)
        return Events(rise: cross(-0.833, up: true), set: cross(-0.833, up: false), noon: 720 - 4 * lon - noonPos.eot + tz * 60,
                      civilDawn: cross(-6, up: true), civilDusk: cross(-6, up: false),
                      goldenAM: span(cross(-4, up: true), cross(6, up: true)), goldenPM: span(cross(6, up: false), cross(-4, up: false)),
                      blueAM: span(cross(-6, up: true), cross(-4, up: true)), bluePM: span(cross(-4, up: false), cross(-6, up: false)), path: p)
    }

    static func hm(_ m: Double?) -> String {
        guard let m else { return "--:--" }
        let v = Int(((m.truncatingRemainder(dividingBy: 1440)) + 1440).truncatingRemainder(dividingBy: 1440))
        return String(format: "%02d:%02d", v / 60, v % 60)
    }
    static func dir(_ a: Double) -> String { ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((a / 45).rounded()) % 8] }
}
