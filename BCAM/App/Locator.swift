import AVFoundation
import CoreLocation
import ImageIO

/// Where the photo was taken. Runs only while the camera picture is on the screen, never in the background,
/// and the position goes nowhere but into the picture that is being saved.
final class Locator: NSObject, CLLocationManagerDelegate {
    static let shared = Locator()
    private let m = CLLocationManager()
    private let lock = NSLock()
    private var last: CLLocation?
    private var running = false, wanted = false

    /// The switch in Setting (on once iOS has allowed it).
    var on: Bool {
        get { UserDefaults.standard.object(forKey: "bcam.gps") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "bcam.gps"); lock.lock(); if !newValue { last = nil }; lock.unlock(); sync(wanted) }
    }
    var status: CLAuthorizationStatus { m.authorizationStatus }
    var allowed: Bool { status == .authorizedWhenInUse || status == .authorizedAlways }

    private override init() {
        super.init()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        m.distanceFilter = 8
    }

    /// main
    func ask() { if status == .notDetermined { m.requestWhenInUseAuthorization() } }

    /// main: `camera` = the live picture is showing.
    func sync(_ camera: Bool) {
        wanted = camera
        let go = camera && on && allowed
        guard go != running else { return }
        running = go
        if go { m.startUpdatingLocation() } else { m.stopUpdatingLocation() }
    }

    /// Any thread. nil = switched off, not allowed, or nothing fresh.
    var current: CLLocation? {
        lock.lock(); defer { lock.unlock() }
        guard let l = last, abs(l.timestamp.timeIntervalSinceNow) < 300 else { return nil }
        return l
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard running, let n = l.last, n.horizontalAccuracy >= 0 else { return }
        lock.lock(); last = n; lock.unlock()
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if !allowed { lock.lock(); last = nil; lock.unlock() }
        sync(wanted)
    }

    static func exif(_ l: CLLocation) -> [String: Any] {
        let c = l.coordinate
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy:MM:dd"; let day = f.string(from: l.timestamp)
        f.dateFormat = "HH:mm:ss"; let time = f.string(from: l.timestamp)
        var d: [String: Any] = [kCGImagePropertyGPSLatitude as String: abs(c.latitude), kCGImagePropertyGPSLatitudeRef as String: c.latitude >= 0 ? "N" : "S",
                                kCGImagePropertyGPSLongitude as String: abs(c.longitude), kCGImagePropertyGPSLongitudeRef as String: c.longitude >= 0 ? "E" : "W",
                                kCGImagePropertyGPSDateStamp as String: day, kCGImagePropertyGPSTimeStamp as String: time,
                                kCGImagePropertyGPSHPositioningError as String: l.horizontalAccuracy]
        if l.verticalAccuracy > 0 { d[kCGImagePropertyGPSAltitude as String] = abs(l.altitude); d[kCGImagePropertyGPSAltitudeRef as String] = l.altitude >= 0 ? 0 : 1 }
        return d
    }

    static func movie(_ l: CLLocation) -> AVMetadataItem {
        let i = AVMutableMetadataItem()
        i.identifier = .quickTimeMetadataLocationISO6709
        i.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        i.value = String(format: "%+09.5f%+010.5f%+.3f/", l.coordinate.latitude, l.coordinate.longitude, l.altitude) as NSString
        return i
    }
}
