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
        try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)        // otherwise iOS switches every vibration off in VIDEO mode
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

    // MARK: SAFELIGHT and the camera pages

    // about 200 small sounds, sl_<name>.wav: every tool, key and slider has its own
    private var bank: [String: AVAudioPlayer] = [:]
    private var safeAsked = false
    private var lastStep = Date.distantPast
    var recording = false                                // the microphone is open: no key sounds in the film
    private static let safeVolume: Float = 0.8

    /// Read in the background when the app starts.
    func prepareSafe() {
        guard enabled, !safeAsked else { return }
        safeAsked = true
        DispatchQueue.global(qos: .userInitiated).async {
            var d: [String: AVAudioPlayer] = [:]
            for u in Bundle.main.urls(forResourcesWithExtension: "wav", subdirectory: nil) ?? [] {
                let n = u.deletingPathExtension().lastPathComponent
                guard n.hasPrefix("sl_"), let p = try? AVAudioPlayer(contentsOf: u) else { continue }
                let key = String(n.dropFirst(3))
                if key.hasPrefix("step") || key == "open" || key == "press" { p.prepareToPlay() }
                d[key] = p
            }
            DispatchQueue.main.async { self.bank.merge(d) { old, _ in old } }
        }
    }

    private func player(_ k: String) -> AVAudioPlayer? {
        if let p = bank[k] { return p }
        guard let u = Bundle.main.url(forResource: "sl_" + k, withExtension: "wav"), let p = try? AVAudioPlayer(contentsOf: u) else { return nil }
        bank[k] = p
        return p
    }

    func safe(_ k: String, from: TimeInterval = 0) {
        guard enabled, !recording, let p = player(k) else { return }
        p.volume = Self.safeVolume
        p.currentTime = from
        p.play()
    }

    /// Sliders: `at` 0…1 chooses the pitch. A fast finger must not turn into noise.
    func safeStep(_ family: String, _ at: Double) {
        guard Date().timeIntervalSince(lastStep) > 0.034 else { return }
        lastStep = Date()
        safe(family + "\(max(0, min(11, Int(at * 11.99))))")
    }

    func hush(_ k: String) { bank[k]?.setVolume(0, fadeDuration: 0.15) }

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
