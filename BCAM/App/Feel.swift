import CoreHaptics
import UIKit

/// Weight under the finger. Core Haptics with almost no sharpness: a deep, round push instead of a knock.
/// `drag` = one unbroken rumble for as long as the finger moves, stronger or weaker as it goes; `bump` = a single push in four weights.
final class Feel {
    static let shared = Feel()
    private let can = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var engine: CHHapticEngine?
    private var running = false
    private var rumble: CHHapticAdvancedPatternPlayer?
    private var rumbling = false
    private var bumps: [Int: CHHapticPatternPlayer] = [:]
    private var sentAt = 0.0, usedAt = 0.0
    private var watch = 0
    private let spare = UIImpactFeedbackGenerator(style: .heavy)

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.rest() }
    }

    /// Main thread. Starts the engine when it is needed; it goes to sleep by itself after a while.
    @discardableResult func wake() -> Bool {
        guard can else { return false }
        usedAt = CACurrentMediaTime()
        if running { return true }
        if engine == nil {
            guard let e = try? CHHapticEngine() else { return false }
            e.playsHapticsOnly = true
            e.stoppedHandler = { [weak self] _ in DispatchQueue.main.async { self?.lost() } }
            e.resetHandler = { [weak self] in DispatchQueue.main.async { self?.lost() } }
            engine = e
        }
        guard (try? engine?.start()) != nil else { lost(); engine = nil; return false }
        running = true
        sleepLater()
        return true
    }

    private func lost() { running = false; rumble = nil; rumbling = false; bumps = [:] }
    private func rest() { if running { engine?.stop(completionHandler: nil) }; lost() }

    private func sleepLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.running else { return }
            if CACurrentMediaTime() - self.usedAt > 9 { self.rest() } else { self.sleepLater() }
        }
    }

    /// 0…1. Call on every movement; it fades out by itself when the finger rests.
    func drag(_ power: Double) {
        let now = CACurrentMediaTime()
        guard now - sentAt > 0.015 else { return }
        sentAt = now
        guard wake() else { return }
        if rumble == nil {
            let ev = CHHapticEvent(eventType: .hapticContinuous,
                                   parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.08)],
                                   relativeTime: 0, duration: 20)
            guard let p = try? CHHapticPattern(events: [ev], parameters: []), let r = try? engine?.makeAdvancedPlayer(with: p) else { return }
            r.loopEnabled = true
            rumble = r
        }
        let v = Float(max(0.2, min(1, power)))
        if !rumbling { rumbling = (try? rumble?.start(atTime: CHHapticTimeImmediate)) != nil }
        set(v)
        watch += 1
        let id = watch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in if let self, id == self.watch { self.set(0) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in if let self, id == self.watch { self.release() } }
    }

    private func set(_ v: Float) {
        guard rumbling else { return }
        try? rumble?.sendParameters([CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: v, relativeTime: 0)], atTime: CHHapticTimeImmediate)
    }

    func release() {
        watch += 1
        guard rumbling else { return }
        rumbling = false
        try? rumble?.stop(atTime: CHHapticTimeImmediate)
    }

    /// A soft lid closing: swells, gives way, one small rounded step after it.
    func cushion() {
        guard wake() else { spare.impactOccurred(intensity: 0.9); return }
        func part(_ at: Double, _ long: Double, _ power: Float) -> CHHapticEvent {
            CHHapticEvent(eventType: .hapticContinuous, parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: power), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0),
                                                                     CHHapticEventParameter(parameterID: .attackTime, value: 0.015), CHHapticEventParameter(parameterID: .releaseTime, value: 0.12)], relativeTime: at, duration: long)
        }
        guard let p = try? CHHapticPattern(events: [part(0, 0.07, 1), part(0.15, 0.03, 0.4)], parameters: []), let r = try? engine?.makePlayer(with: p) else { return }
        try? r.start(atTime: CHHapticTimeImmediate)
    }

    /// 1 light · 2 key · 3 middle of a slider · 4 end stop
    func bump(_ level: Int) {
        let l = max(1, min(4, level))
        guard wake() else { spare.impactOccurred(intensity: [0.45, 0.65, 0.85, 1][l - 1]); return }
        if bumps[l] == nil {
            let power: Float = [0.55, 0.75, 0.92, 1][l - 1], tail: Double = [0.025, 0.04, 0.07, 0.11][l - 1]
            let hit = CHHapticEvent(eventType: .hapticTransient,
                                    parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: power), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.12)], relativeTime: 0)
            let body = CHHapticEvent(eventType: .hapticContinuous,
                                     parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: power), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.02)], relativeTime: 0, duration: tail)
            guard let p = try? CHHapticPattern(events: [hit, body], parameters: []) else { return }
            bumps[l] = try? engine?.makePlayer(with: p)
        }
        try? bumps[l]?.start(atTime: CHHapticTimeImmediate)
    }

    /// Latch: a soft push that swells strong, slides, then clicks into place — two moves, like a lever locking.
    func latch() {
        guard wake() else { spare.impactOccurred(intensity: 1); return }
        let swell = CHHapticEvent(eventType: .hapticContinuous,
                                  parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.04),
                                               CHHapticEventParameter(parameterID: .attackTime, value: 0.09), CHHapticEventParameter(parameterID: .releaseTime, value: 0.03)],
                                  relativeTime: 0, duration: 0.11)
        let click = CHHapticEvent(eventType: .hapticTransient,
                                  parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.22)],
                                  relativeTime: 0.16)
        guard let p = try? CHHapticPattern(events: [swell, click], parameters: []), let r = try? engine?.makePlayer(with: p) else { return }
        try? r.start(atTime: CHHapticTimeImmediate)
    }
}
