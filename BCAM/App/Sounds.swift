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
