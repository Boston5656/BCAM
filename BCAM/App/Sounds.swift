import AVFoundation

/// Own shutter / dial-click sounds. Plays even with the ring switch on silent (like a real camera);
/// can be turned off in the ••• menu (SOUND).
final class Sounds {
    static let shared = Sounds()

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "bcam.sound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "bcam.sound") }
    }

    private var shutter: AVAudioPlayer?
    private var focus: AVAudioPlayer?
    private var ticks: [AVAudioPlayer] = []
    private var next = 0

    private init() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
        shutter = load("shutter", volume: 1)
        focus = load("focus", volume: 0.5)
        ticks = (0..<4).compactMap { _ in load("tick", volume: 0.45) }
    }

    private func load(_ name: String, volume: Float) -> AVAudioPlayer? {
        guard let u = Bundle.main.url(forResource: name, withExtension: "wav"),
              let p = try? AVAudioPlayer(contentsOf: u) else { return nil }
        p.volume = volume
        p.prepareToPlay()
        return p
    }

    // MARK: SAFELIGHT

    enum Safe: String, CaseIterable { case open = "sl_open", menu = "sl_menu", key = "sl_key", step = "sl_step", zero = "sl_zero", save = "sl_save", close = "sl_close" }
    private var safe: [Safe: [AVAudioPlayer]] = [:]
    private var safeNext = 0
    private var stepAt = Date.distantPast

    /// Loaded when EDIT is opened for the first time.
    func prepareSafe() {
        guard enabled, safe.isEmpty else { return }
        for k in Safe.allCases {
            let n = k == .step ? 5 : (k == .key ? 3 : 1)
            let v: Float = k == .open ? 0.7 : 0.6
            safe[k] = (0..<n).compactMap { _ in load(k.rawValue, volume: v) }
        }
    }

    func play(_ k: Safe, from: TimeInterval = 0) {
        guard enabled else { return }
        prepareSafe()
        guard let l = safe[k], !l.isEmpty else { return }
        if k == .step {                                  // a fast finger must not turn into noise
            guard Date().timeIntervalSince(stepAt) > 0.032 else { return }
            stepAt = Date()
        }
        safeNext += 1
        let p = l[safeNext % l.count]
        p.currentTime = from
        p.play()
    }

    func stop(_ k: Safe) { safe[k]?.forEach { $0.stop() } }

    func playShutter() {
        guard enabled, let p = shutter else { return }
        p.currentTime = 0
        p.play()
    }

    func playFocus() {
        guard enabled, let p = focus else { return }
        p.currentTime = 0
        p.play()
    }

    func playTick() {
        guard enabled, !ticks.isEmpty else { return }
        let p = ticks[next % ticks.count]
        next += 1
        p.currentTime = 0
        p.play()
    }
}
