import Foundation

// Grips: up to ten knobs, each taught by turning it once each way. Every grip keeps its own set.

struct GripKnob: Codable, Equatable {
    var name: String? = nil
    var plus: [String]                      // signals for one click to the right
    var minus: [String]
    var map: [Int]                          // index into gripTargets: turn · FN + turn · half press + turn
    var rev = false
}

struct GripProfile: Codable, Equatable {
    var knobs: [GripKnob] = []
    var half: String? = nil
    var full: String? = nil

    static let limit = 10
    static var retro: GripProfile {
        GripProfile(knobs: [GripKnob(name: "LEFT KNOB", plus: ["FFE1:11"], minus: ["FFE1:10"], map: [0, 7, 6]),
                            GripKnob(name: "RIGHT KNOB", plus: ["FFE1:09"], minus: ["FFE1:08"], map: [1, 4, 8]),
                            GripKnob(name: "RING", plus: ["FFE1:06"], minus: ["FFE1:05"], map: [2, 3, 5])],
                    half: "FFE1:01", full: "FFE1:18")
    }
}

/// One lesson: a knob (right, rest, left) or a press (twice).
struct GripLesson: Equatable {
    enum Part { case right, rest, left, press, done, failed }
    var target: Int                         // knob number, or 100 = half, 101 = full press
    var part: Part
    var counts: [[String: Int]] = [[:], [:]]
    var order: [String] = []
    var turned = 0                          // for the drawing
    var last = ""
    var error = ""
    var at = Date()
    static let half = 100, full = 101
}

enum GripTile: Hashable {
    case knob(Int), add, half, full, device
}

extension CameraModel {
    // MARK: profiles

    func loadGrip() {
        let d = UserDefaults.standard
        if let raw = d.data(forKey: "bcam.grips"), let all = try? JSONDecoder().decode([String: GripProfile].self, from: raw) { gripAll = all }
        if gripAll[RetroBar.builtIn] == nil {                       // first time: take over what was set before
            var p = GripProfile.retro
            let n = Self.gripTargets.count
            for (layer, key) in ["bcam.gripMap", "bcam.gripL1", "bcam.gripL2"].enumerated() {
                guard let m = d.array(forKey: key) as? [Int], m.count == 3 else { continue }
                for i in 0..<3 { p.knobs[i].map[layer] = max(0, min(n - 1, m[i])) }
            }
            if let r = d.array(forKey: "bcam.gripRev") as? [Bool], r.count == 3 { for i in 0..<3 { p.knobs[i].rev = r[i] } }
            gripAll[RetroBar.builtIn] = p
        }
        gripID = d.string(forKey: "bcam.grip.id") ?? RetroBar.builtIn
        grip = gripAll[gripID] ?? GripProfile()
    }

    func saveGrip() {
        gripAll[gripID] = grip
        if let raw = try? JSONEncoder().encode(gripAll) { UserDefaults.standard.set(raw, forKey: "bcam.grips") }
    }

    func attachGrip(_ g: RetroBar) {
        gripLink = g
        g.onSignal = { [weak self] s in self?.gripSignal(s) }
        g.onState = { [weak self] in self?.gripStateChanged() }
        gripStateChanged()
    }

    private func gripStateChanged() {
        guard let g = gripLink else { return }
        if gripID != g.chosen {
            gripID = g.chosen
            grip = gripAll[gripID] ?? GripProfile()
            gripSel = 0
        }
        objectWillChange.send()
    }

    var gripName: String { Self.gripText(gripLink?.chosenName ?? "GRIP") }
    var gripState: String {
        guard let g = gripLink else { return "OFF" }
        return g.connected ? "CONNECTED" : (g.silent ? "SENDS NOTHING" : "NOT CONNECTED")
    }
    /// Only what the dot font can show, not too long for a tile.
    static func gripText(_ s: String) -> String {
        let t = String(s.uppercased().filter { $0 == " " || Font7.has($0) }.prefix(14)).trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "DEVICE" : t
    }
    func knobName(_ i: Int) -> String { grip.knobs.indices.contains(i) ? (grip.knobs[i].name ?? "KNOB \(i + 1)") : "KNOB \(i + 1)" }

    // MARK: signals

    func gripSignal(_ s: String) {
        guard edit == nil, export == nil, !permsOpen, !widgetOpen, !testOpen, !backupOpen else { return }
        if lesson != nil { hear(s); return }
        let full = s == grip.full, half = s == grip.half
        if restShown { if full || half { endRest() }; return }
        if full || half {
            if gripSetupOpen { gripLight(full ? GripLesson.full : GripLesson.half); return }       // trying it out, no photo
            halfArmedUntil = .distantPast
            if galleryOpen || settingsOpen { galleryOpen = false; settingsOpen = false; optionMode = nil; return }
            if full { shoot() } else {
                halfArmedUntil = Date().addingTimeInterval(3)
                tapFocus(CGPoint(x: 0.5, y: 0.5))
            }
            return
        }
        if let i = grip.knobs.firstIndex(where: { $0.plus.contains(s) }) { gripTurn(i, 1) }
        else if let i = grip.knobs.firstIndex(where: { $0.minus.contains(s) }) { gripTurn(i, -1) }
    }

    private func gripLight(_ i: Int) {
        gripLit = i
        let t = Date()
        gripLitAt = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.gripLitAt == t { self.gripLit = nil } }
    }

    private func gripTurn(_ i: Int, _ dir: Int) {
        let k = grip.knobs[i]
        let d = k.rev ? -dir : dir
        if gripSetupOpen, optionMode == nil {                         // shows which knob it is, changes nothing
            gripLight(i)
            gripTurns[i, default: 0] += d
            return
        }
        if galleryOpen || settingsOpen || optionMode != nil { step(d); return }
        var layer = 0
        if menuKeyHeld || fnLatched { layer = 1; if menuKeyHeld { menuKeyUsed = true } }
        else if Date() < halfArmedUntil { layer = 2; halfArmedUntil = Date().addingTimeInterval(3) }
        switch gripTarget(i, layer) {
        case "OFF": return
        case "DIAL": step(d)
        case let t: direct(t, d)
        }
    }

    func gripTarget(_ i: Int, _ layer: Int) -> String {
        guard grip.knobs.indices.contains(i), grip.knobs[i].map.indices.contains(layer) else { return "OFF" }
        return Self.gripTargets[max(0, min(Self.gripTargets.count - 1, grip.knobs[i].map[layer]))]
    }

    // MARK: the page

    var gripTiles: [GripTile] {
        var t: [GripTile] = grip.knobs.indices.map { .knob($0) }
        if grip.knobs.count < GripProfile.limit { t.append(.add) }
        return t + [.half, .full, .device]
    }

    func openGrip(devices: Bool = false) {
        menuOpen = false; lensCaseOpen = false; optionMode = nil
        lesson = nil; gripSel = 0; gripSetupLayer = 0
        gripSetupOpen = true
        if devices { pickDevice() }
        Haptics.tap()
    }

    /// One step back: lesson → knobs → where we came from.
    func gripBack() {
        if lesson != nil { lesson = nil } else { gripSetupOpen = false }
        Haptics.tap()
    }

    func gripStep(_ d: Int) {
        guard lesson == nil else { return }
        let n = gripTiles.count
        gripSel = ((gripSel + d) % n + n) % n
    }

    func gripPress() {
        if let l = lesson {
            if l.part == .failed { teach(l.target) } else if l.part == .done { endLesson() }
            return
        }
        let t = gripTiles
        guard t.indices.contains(gripSel) else { return }
        switch t[gripSel] {
        case .knob(let i): optionMode = "KNOB"; gripKnob = i; optionSel = currentOption("KNOB")
        case .add: teach(grip.knobs.count)
        case .half: teach(GripLesson.half)
        case .full: teach(GripLesson.full)
        case .device: pickDevice()
        }
        Haptics.tap()
    }

    private func pickDevice() {
        gripLink?.look(true)
        optionMode = "MYGRIP"
        optionSel = currentOption("MYGRIP")
    }

    var knobOptions: [String] {
        let rev = grip.knobs.indices.contains(gripKnob) && grip.knobs[gripKnob].rev
        return Self.gripTargets + [rev ? "REVERSE ON" : "REVERSE OFF", "LEARN AGAIN", "REMOVE"]
    }

    func pickKnobOption(_ i: Int) {
        guard grip.knobs.indices.contains(gripKnob) else { return }
        let n = Self.gripTargets.count
        switch i {
        case 0..<n: grip.knobs[gripKnob].map[max(0, min(2, gripSetupLayer))] = i
        case n: grip.knobs[gripKnob].rev.toggle()
        case n + 1: let k = gripKnob; DispatchQueue.main.async { self.teach(k) }
        default: grip.knobs.remove(at: gripKnob); gripSel = 0
        }
        saveGrip()
    }

    var deviceOptions: [(id: String, name: String)] {
        [(RetroBar.builtIn, "OSMK GRIP")] + (gripLink?.found ?? []).map { ($0.id, Self.gripText($0.name)) }
    }

    func pickDeviceOption(_ i: Int) {
        let l = deviceOptions
        guard l.indices.contains(i), let g = gripLink else { return }
        saveGrip()
        let name = l[i].id == RetroBar.builtIn ? l[i].name : (g.found.first { $0.id == l[i].id }?.name ?? l[i].name)
        g.choose(l[i].id, name)
        gripStateChanged()
    }

    // MARK: teaching

    func teach(_ target: Int) {
        guard target >= GripLesson.half || target < GripProfile.limit else { Sounds.shared.safe("no"); return }
        gripSetupOpen = true
        lesson = GripLesson(target: target, part: target >= GripLesson.half ? .press : .right)
        Sounds.shared.safe("ask")
    }

    private func hear(_ s: String) {
        guard var l = lesson, l.part != .done, l.part != .failed else { return }
        let body = s.split(separator: ":").last ?? ""
        if body.allSatisfy({ $0 == "0" }) { return }                    // many grips say "nothing pressed" after each click
        l.last = String(body.prefix(12))
        l.at = Date()
        defer { if lesson != nil { lesson = l } }
        let owner = user(of: s, except: l.target)

        switch l.part {
        case .press:
            if !l.order.contains(s) { l.order.append(s) }
            l.counts[0][s, default: 0] += 1
            l.turned += 1
            // a full press goes through the half press first: take the first signal nobody uses yet
            guard let mine = l.order.first(where: { user(of: $0, except: l.target) == nil }) else {
                if (l.counts[0][s] ?? 0) >= 4 { fail(&l, "ALREADY " + (owner ?? "USED")) }
                return
            }
            guard (l.counts[0][mine] ?? 0) >= 2 else {
                if l.counts[0].count > 10 { fail(&l, "SIGNAL KEEPS CHANGING") }
                return
            }
            if l.target == GripLesson.half { grip.half = mine } else { grip.full = mine }
            finish(&l)
        case .right:
            l.counts[0][s, default: 0] += 1
            l.turned += 1
            Haptics.tick()
            if let owner, (l.counts[0][s] ?? 0) >= 3 { fail(&l, "ALREADY " + owner); return }
            if (l.counts[0].values.max() ?? 0) >= 4 { l.part = .rest; waitForRest(l.at) }
            else if l.counts[0].count > 12 { fail(&l, "SIGNAL KEEPS CHANGING") }
        case .rest:
            l.counts[0][s, default: 0] += 1                             // still turning
            waitForRest(l.at)
        case .left:
            l.counts[1][s, default: 0] += 1
            let only = l.counts[1].filter { l.counts[0][$0.key] == nil }
            if l.counts[0][s] == nil { l.turned -= 1; Haptics.tick() }
            if (only.values.max() ?? 0) >= 4 {
                func mine(_ a: [String: Int], _ b: [String: Int]) -> [String] {
                    a.filter { b[$0.key] == nil && user(of: $0.key, except: l.target) == nil }.sorted { $0.value > $1.value }.prefix(8).map { $0.key }
                }
                let plus = mine(l.counts[0], l.counts[1]), minus = mine(l.counts[1], l.counts[0])
                guard !plus.isEmpty, !minus.isEmpty else { fail(&l, "TURN ONE WAY AT A TIME"); return }
                if grip.knobs.indices.contains(l.target) {
                    grip.knobs[l.target].plus = plus; grip.knobs[l.target].minus = minus
                } else {
                    let used = Set(grip.knobs.compactMap { $0.map.first })
                    let free = Self.gripTargets.indices.first { !used.contains($0) } ?? 9
                    grip.knobs.append(GripKnob(plus: plus, minus: minus, map: [free, 10, 10]))
                    l.target = grip.knobs.count - 1
                }
                finish(&l)
            } else if l.counts[1].values.reduce(0, +) > 16 {
                fail(&l, only.isEmpty ? "SAME SIGNAL BOTH WAYS" : "SIGNAL KEEPS CHANGING")
            }
        default: break
        }
    }

    /// The knob has to be still for a moment, otherwise its last clicks would count for the other direction.
    private func waitForRest(_ t: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard self.lesson?.part == .rest, self.lesson?.at == t else { return }
            self.lesson?.part = .left
            Haptics.middle(); Sounds.shared.safe("turnover")
        }
    }

    private func user(of s: String, except target: Int) -> String? {
        if target != GripLesson.half, grip.half == s { return "HALF PRESS" }
        if target != GripLesson.full, grip.full == s { return "FULL PRESS" }
        for (i, k) in grip.knobs.enumerated() where i != target && (k.plus.contains(s) || k.minus.contains(s)) { return knobName(i) }
        return nil
    }

    private func fail(_ l: inout GripLesson, _ why: String) {
        l.part = .failed; l.error = why
        Haptics.stop(); Sounds.shared.safe("no")
    }

    private func finish(_ l: inout GripLesson) {
        l.part = .done
        saveGrip()
        Haptics.middle(); Sounds.shared.safe("save")
        let t = l.target
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { if self.lesson?.part == .done, self.lesson?.target == t { self.endLesson() } }
    }

    private func endLesson() {
        guard let l = lesson else { return }
        lesson = nil
        gripSel = gripTiles.firstIndex(of: l.target == GripLesson.half ? .half : (l.target == GripLesson.full ? .full : .knob(l.target))) ?? 0
        if l.target < GripLesson.half { gripPress() }                  // now say what it should do
    }
}
