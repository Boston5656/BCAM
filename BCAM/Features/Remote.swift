import Foundation
import Network
import SwiftUI
import UIKit
import VisionKit

// MARK: - OSMK LINK line: the iPhone stays linked to Safelight for Windows
//
//   phone → PC  {"t":"hello","mode":"link","id":…,"device":…,"code":"4827"}
//   PC → phone  {"t":"pair"} (new phone: the PC asks, same code on both)  then {"t":"ok",…} | {"t":"denied"}
//   then both ways, one JSON per line:
//     phone → PC  ping · hi · group · mode · set · nav · before · undo · save · photo · crop · ratio · rotate · flip · mask · pick
//     PC → phone  pong · state · img (+ JPEG bytes) · cmd (backup / stop)

@MainActor
final class LinkSession: ObservableObject {
    enum Phase: Equatable { case idle, connecting, pairing, linked, lost, denied }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var pc: LinkPC?
    @Published private(set) var pcName = ""
    @Published private(set) var dest = ""
    @Published private(set) var free: Int64 = 0
    @Published private(set) var code = ""
    @Published private(set) var via = ""

    // what the PC shows right now
    @Published var values: [String: Int] = [:]
    @Published private(set) var file = ""
    @Published private(set) var index = 0
    @Published private(set) var count = 0
    @Published private(set) var group = ""
    @Published var curveMode = 0
    @Published var zone = 0
    @Published private(set) var masks: [[String: Double]] = []
    @Published var maskSel = -1
    @Published var frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    @Published private(set) var ratio = 0
    @Published private(set) var freeCrop = false
    @Published private(set) var hist: [Double] = []
    @Published private(set) var catalog: [ToolDef] = []  // every tool and slider of Safelight
    @Published private(set) var choices: [String: [String]] = [:]
    @Published private(set) var picked: [String: Int] = [:]   // LUT / FILTER / FX / WATERMARK / PRESETS: which one is on
    @Published private(set) var photo: UIImage?          // edited, cropped (MASK)
    @Published private(set) var photoWhole: UIImage?     // edited, not cropped (CROP)

    var onCommand: ((String) -> Void)?
    var holding: String?                                 // the value the finger has: the PC's echo doesn't move it
    var remoteOpen = false

    private var wire: LinkWire?
    private var loop: Task<Void, Never>?
    private var chain: Task<Void, Never>?
    private var wanted = false
    private var lastSent: [String: Date] = [:]
    private var pending: [String: Int] = [:]

    var linked: Bool { phase == .linked }

    func connect(_ p: LinkPC) {
        if pc?.id == p.id, phase == .linked || phase == .connecting || phase == .pairing { return }
        pc = p; wanted = true
        code = String(format: "%04d", Int.random(in: 0...9999))
        loop?.cancel(); wire?.close()
        phase = .connecting
        loop = Task { [weak self] in
            while let me = self, me.wanted, !Task.isCancelled {
                await me.session(p)
                if !me.wanted || me.phase == .denied { break }
                me.phase = .lost
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { break }
                me.phase = .connecting
            }
        }
    }

    func disconnect() {
        wanted = false
        if let w = wire { Task { try? await w.say(["t": "bye"]); w.close() } }
        loop?.cancel(); loop = nil; wire = nil
        phase = .idle
    }

    private func session(_ p: LinkPC) async {
        let w = LinkWire(p.endpoint)
        wire = w
        defer { w.close(); if wire === w { wire = nil } }
        do {
            try await w.open()
            try await w.say(["t": "hello", "mode": "link", "device": UIDevice.current.name, "app": "OSMK",
                             "id": UIDevice.current.identifierForVendor?.uuidString ?? UIDevice.current.name, "code": code])
            var first = try await w.hear()
            if (first["t"] as? String) == "pair" { phase = .pairing; Sounds.shared.safe("unfold"); first = try await w.hear() }
            if (first["t"] as? String) == "denied" { phase = .denied; wanted = false; Sounds.shared.safe("no"); return }
            guard (first["t"] as? String) == "ok" else { return }
            pcName = ((first["name"] as? String) ?? p.name).uppercased()
            dest = first["dest"] as? String ?? ""
            free = (first["free"] as? NSNumber)?.int64Value ?? 0
            phase = .linked; via = w.via
            Sounds.shared.safe("save"); Haptics.tap()
            let pinger = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    self?.send(["t": "ping"])
                }
            }
            defer { pinger.cancel() }
            send(["t": "hi"])
            if remoteOpen { askPhotos() }
            while true {
                let m = try await w.hear()
                switch m["t"] as? String {
                case "img":
                    let n = (m["size"] as? NSNumber)?.intValue ?? 0
                    let d = try await w.take(n) { _ in }
                    if let img = UIImage(data: d) {
                        if (m["whole"] as? Bool) == true { photoWhole = img } else { photo = img }
                    }
                case "state": apply(m)
                case "catalog": readCatalog(m)
                case "cmd": onCommand?(m["do"] as? String ?? "")
                default: break
                }
            }
        } catch {}
    }

    private func readCatalog(_ m: [String: Any]) {
        var out: [ToolDef] = []
        for g in m["groups"] as? [[String: Any]] ?? [] {
            let name = g["g"] as? String ?? ""
            let modes = g["modes"] as? [String] ?? []
            let ps: [[ParamDef]] = (g["p"] as? [[[String: Any]]] ?? []).map { list in
                list.map { q in
                    ParamDef(name: q["name"] as? String ?? "", key: q["key"] as? String ?? "",
                             lo: (q["lo"] as? NSNumber)?.intValue ?? -100, hi: (q["hi"] as? NSNumber)?.intValue ?? 100, div: (q["div"] as? NSNumber)?.intValue ?? 1)
                }
            }
            out.append(ToolDef(id: name, modes: modes, params: ps))
        }
        catalog = out
        choices = m["choices"] as? [String: [String]] ?? [:]
    }

    private func apply(_ m: [String: Any]) {
        var v: [String: Int] = [:]
        for (k, x) in (m["v"] as? [String: Any] ?? [:]) { if let n = x as? NSNumber { v[k] = n.intValue } }
        if let h = holding, let mine = values[h] { v[h] = mine }
        values = v
        let f = m["file"] as? String ?? ""
        let newFile = f != file
        file = f
        index = (m["i"] as? NSNumber)?.intValue ?? 0
        count = (m["n"] as? NSNumber)?.intValue ?? 0
        group = m["group"] as? String ?? ""
        if holding == nil {
            curveMode = (m["curve"] as? NSNumber)?.intValue ?? curveMode
            zone = (m["zone"] as? NSNumber)?.intValue ?? zone
        }
        if holding?.hasPrefix("mask") != true {
            masks = (m["masks"] as? [[String: Any]] ?? []).map { d in d.compactMapValues { ($0 as? NSNumber)?.doubleValue } }
            maskSel = (m["sel"] as? NSNumber)?.intValue ?? -1
        }
        if holding != "crop", let fr = m["frame"] as? [NSNumber], fr.count == 4 {
            frame = CGRect(x: fr[0].doubleValue, y: fr[1].doubleValue, width: fr[2].doubleValue, height: fr[3].doubleValue)
        }
        ratio = (m["ratio"] as? NSNumber)?.intValue ?? 0
        freeCrop = (m["free"] as? Bool) ?? false
        hist = (m["hist"] as? [NSNumber] ?? []).map(\.doubleValue)
        var pk: [String: Int] = [:]
        for (g, k) in [("TONE FX", "look"), ("FILTER", "mist"), ("STYLE", "fx"), ("WATERMARK", "mark"), ("SAVE", "preset")] { pk[g] = (m[k] as? NSNumber)?.intValue ?? 0 }
        picked = pk
        if newFile { photo = nil; photoWhole = nil; if remoteOpen { askPhotos() } }
    }

    // MARK: sending

    func send(_ o: [String: Any]) {
        guard let w = wire else { return }
        if phase != .linked, (o["t"] as? String) != "ping" { return }
        let prev = chain
        chain = Task { await prev?.value; try? await w.say(o) }
    }

    /// A value while a finger moves it: at most ~25 a second, the last one always arrives.
    func set(_ k: String, _ v: Int) {
        values[k] = v
        let now = Date()
        if let t = lastSent[k], now.timeIntervalSince(t) < 0.04 {
            let first = pending[k] == nil
            pending[k] = v
            if first {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 45_000_000)
                    guard let me = self, let p = me.pending.removeValue(forKey: k) else { return }
                    me.lastSent[k] = Date(); me.send(["t": "set", "k": k, "v": p])
                }
            }
            return
        }
        lastSent[k] = now; pending[k] = nil
        send(["t": "set", "k": k, "v": v])
    }

    func tool(_ g: String) { send(["t": "group", "g": g]) }
    func askPhotos() { send(["t": "photo", "whole": 0]); send(["t": "photo", "whole": 1]) }
    func askPhoto(whole: Bool) { send(["t": "photo", "whole": whole ? 1 : 0]) }
}

struct ParamDef: Hashable { let name: String; let key: String; let lo: Int; let hi: Int; let div: Int }
struct ToolDef: Identifiable { let id: String; let modes: [String]; let params: [[ParamDef]] }

// MARK: - QR: scan the code on the PC's BACKUP page ("osmk:IP:PORT:NAME")

struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    static var ready: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .fast,
                                          recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: DataScannerViewController, context: Context) {
        if !v.isScanning { try? v.startScanning() }
    }
    func makeCoordinator() -> Coordinator { Coordinator(found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        var done = false
        init(_ f: @escaping (String) -> Void) { found = f }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for i in items {
                if case let .barcode(b) = i, let t = b.payloadStringValue, t.hasPrefix("osmk:") { done = true; s.stopScanning(); found(t); return }
            }
        }
    }

    /// "osmk:192.168.1.20:47820:NAME" → a PC to link to.
    static func pc(_ text: String) -> LinkPC? {
        let p = text.split(separator: ":", maxSplits: 3).map(String.init)
        guard p.count >= 3, p[0] == "osmk" else { return nil }
        guard let pc = LinkFinder.manual(p[1] + ":" + p[2]) else { return nil }
        return LinkPC(id: pc.id, name: p.count > 3 ? p[3].uppercased() : pc.name, endpoint: pc.endpoint)
    }
}

// MARK: - dot matrix drawing

/// Many small dots in a few colours, one Path per colour (fast enough for ~10,000 dots at 60 fps).
struct DotField {
    var paths: [Color: Path] = [:]
    let pitch: CGFloat
    let origin: CGPoint
    mutating func dot(_ i: Int, _ j: Int, _ c: Color, scale: CGFloat = 0.74) {
        let r = pitch * scale / 2
        let x = origin.x + (CGFloat(i) + 0.5) * pitch, y = origin.y + (CGFloat(j) + 0.5) * pitch
        paths[c, default: Path()].addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func draw(_ g: GraphicsContext) { for (c, p) in paths { g.fill(p, with: .color(c)) } }
}

/// The tone curve through its five points, the same maths as the PC (EditCore.c).
enum ToneCurve {
    static let names = ["BLACK", "SHADOW", "MID", "LIGHT", "WHITE"]
    static func y(_ p: [Double], _ x: Double) -> Double {
        var y = [Double](repeating: 0, count: 5), d = [Double](repeating: 0, count: 5), s = [Double](repeating: 0, count: 4)
        var flat = true
        for i in 0..<5 { y[i] = min(1, max(0, Double(i) / 4 + p[i] / 200)); if abs(p[i]) > 0.01 { flat = false } }
        if flat { return x }
        for i in 0..<4 { s[i] = (y[i + 1] - y[i]) * 4 }
        d[0] = s[0]; d[4] = s[3]
        for i in 1..<4 { d[i] = s[i - 1] * s[i] <= 0 ? 0 : 2 * s[i - 1] * s[i] / (s[i - 1] + s[i]) }
        let xx = min(1, max(0, x)); var i = Int(xx * 4); if i > 3 { i = 3 }
        let t = xx * 4 - Double(i), a = t * t, b = a * t
        return min(1, max(0, (2 * b - 3 * a + 1) * y[i] + (b - 2 * a + t) * d[i] / 4 + (3 * a - 2 * b) * y[i + 1] + (b - a) * d[i + 1] / 4))
    }
}

/// A slider drawn in dots, dragged sideways.
struct DotSlider: View {
    let name: String
    let value: Int
    var lo = -100, hi = 100
    var div = 1
    let change: (Int) -> Void
    var end: () -> Void = {}
    @State private var start: Int?
    var body: some View {
        HStack(spacing: 10) {
            Text(name).font(Theme.dot(11)).foregroundStyle(value != 0 ? Theme.lit : Color(white: 0.6)).frame(width: 108, alignment: .leading).lineLimit(1).minimumScaleFactor(0.7)
            GeometryReader { g in
                Canvas { ctx, size in
                    let n = max(10, Int(size.width / 5)); let pitch = size.width / CGFloat(n)
                    var f = DotField(pitch: pitch, origin: CGPoint(x: 0, y: (size.height - pitch * 4) / 2))
                    let pos = Int(Double(value - lo) / Double(hi - lo) * Double(n - 1))
                    let zero = lo < 0 ? Int(Double(-lo) / Double(hi - lo) * Double(n - 1)) : 0
                    for i in 0..<n {
                        let on = (i >= min(pos, zero) && i <= max(pos, zero))
                        for j in 0..<4 { f.dot(i, j, i == pos ? .white : (on ? Theme.lit.opacity(0.85) : Color(white: 0.16))) }
                    }
                    f.draw(ctx)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if start == nil { start = value }
                    let span = Double(hi - lo)
                    let v = Int((Double(start ?? value) + Double(d.translation.width) / Double(g.size.width) * span).rounded())
                    let c = min(hi, max(lo, v))
                    if c != value { if c == 0 || c == lo || c == hi { Haptics.tick() }; change(c) }
                }.onEnded { _ in start = nil; end() })
            }
            .frame(height: 30)
            Text(div > 1 ? String(format: div >= 20 ? "%.2f" : "%.1f", Double(value) / Double(div)) : "\(value)")
                .font(Theme.dot(11)).foregroundStyle(Theme.lit).frame(width: 46, alignment: .trailing)
        }
    }
}

// MARK: - the remote page

struct RemotePage: View {
    @ObservedObject var link: LinkSession
    let close: () -> Void
    @State private var tab = "CURVE"
    @State private var before = false

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("REMOTE • " + link.pcName).font(Theme.dot(12)).foregroundStyle(link.linked ? Color.green : Theme.accent).lineLimit(1)
                    Spacer()
                    Text(link.count > 0 ? "\(link.file.uppercased()) • \(link.index + 1)/\(link.count)" : "").font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(white: 0.6)).lineLimit(1)
                    PageKey(text: "◀") { link.send(["t": "nav", "d": -1]) }
                    PageKey(text: "▶") { link.send(["t": "nav", "d": 1]) }
                    PageKey(text: "UNDO") { link.send(["t": "undo"]) }
                    Text("BEFORE").font(Theme.dot(13)).foregroundStyle(before ? Color.black : Theme.lit)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(Capsule().fill(before ? Theme.lit : Color.clear))
                        .overlay(Capsule().strokeBorder(Theme.lit.opacity(0.45), lineWidth: 1.2))
                        .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, pressing: { p in
                            before = p; Haptics.tick(); link.send(["t": "before", "on": p ? 1 : 0])
                        }, perform: {})
                    PageKey(text: "SAVE", on: true) { link.send(["t": "save"]); Sounds.shared.safe("save") }
                    BackWord(text: "DONE") { close() }
                }
                .frame(height: 36)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(link.catalog.isEmpty ? ["CURVE", "GRADING", "MASK", "CROP"] : link.catalog.map(\.id), id: \.self) { n in
                            PageKey(text: n, on: tab == n) { withAnimation(.spring(response: 0.34, dampingFraction: 0.66)) { tab = n } }
                        }
                    }
                }
                .frame(height: 36)
                Group {
                    switch tab {
                    case "GRADING": GradePad(link: link)
                    case "MASK": MaskPad(link: link)
                    case "CROP": CropPad(link: link)
                    case "CURVE": CurvePad(link: link)
                    case "TONE FX", "STYLE", "WATERMARK", "SAVE": ChoicePad(link: link, group: tab, wide: land)
                    default: BarsPad(link: link, group: tab, wide: land)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(tab)
                .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                if !link.linked {
                    Text(link.phase == .lost ? "LINK LOST • LOOKING AGAIN…" : "NOT LINKED").font(Theme.dot(11)).foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, land ? 64 : 16).padding(.top, land ? 14 : 60).padding(.bottom, land ? 14 : 30)
        }
        .background(Color(white: 0.02))
        .ignoresSafeArea()
        .onAppear { link.remoteOpen = true; link.tool(tab); link.askPhotos() }
        .onDisappear { link.remoteOpen = false; if before { link.send(["t": "before", "on": 0]) } }
        .onChange(of: tab) { _, t in
            link.tool(t)
            Haptics.tick(); Sounds.shared.safe("tap")
            if t == "MASK" { link.askPhoto(whole: false) }
            if t == "CROP" { link.askPhoto(whole: true) }
        }
    }
}

// MARK: the other tools: every slider as a big dot bar

struct BarsPad: View {
    @ObservedObject var link: LinkSession
    let group: String
    let wide: Bool
    @State private var mode = 0

    var body: some View {
        let def = link.catalog.first { $0.id == group }
        let list = def.map { $0.params[safe: min(mode, $0.params.count - 1)] ?? [] } ?? []
        VStack(alignment: .leading, spacing: 12) {
            if let def, !def.modes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(0..<def.modes.count, id: \.self) { m in
                        PageKey(text: def.modes[m], on: mode == m) { mode = m; link.send(["t": "mode", "g": group, "i": m]) }
                    }
                }
            }
            if list.isEmpty { Text("WAITING FOR THE PC…").font(Theme.dot(11)).foregroundStyle(Color(white: 0.5)) }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: wide && list.count > 4 ? 2 : 1), alignment: .leading, spacing: 14) {
                    ForEach(list, id: \.self) { p in
                        DotSlider(name: p.name, value: link.values[p.key] ?? 0, lo: p.lo, hi: p.hi, div: p.div) { v in
                            link.holding = p.key; link.set(p.key, v)
                        } end: { link.holding = nil }
                    }
                }
            }
        }
    }
}

/// TONE FX (FILTER + LUT), STYLE, WATERMARK, SAVE (presets): pick one (keys), and the amounts as bars.
struct ChoicePad: View {
    @ObservedObject var link: LinkSession
    let group: String
    let wide: Bool

    private var sections: [(title: String, key: String, none: Bool)] {
        group == "TONE FX" ? [("FILTER", "FILTER", false), ("LUT", "TONE FX", true)] : [(group, group, false)]
    }

    var body: some View {
        let bars = link.catalog.first { $0.id == group }?.params.first ?? []
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(bars, id: \.self) { p in
                    DotSlider(name: p.name, value: link.values[p.key] ?? 0, lo: p.lo, hi: p.hi, div: p.div) { v in
                        link.holding = p.key; link.set(p.key, v)
                    } end: { link.holding = nil }
                }
                if group == "SAVE" {
                    HStack(spacing: 8) {
                        PageKey(text: "SAVE COPY ON THE PC", on: true) { link.send(["t": "save"]); Sounds.shared.safe("save") }
                    }
                }
                ForEach(0..<sections.count, id: \.self) { k in
                    let sec = sections[k]
                    let names = link.choices[sec.key] ?? []
                    let on = link.picked[sec.key] ?? 0
                    if sections.count > 1 || group == "SAVE" {
                        Text(group == "SAVE" ? "PRESETS" : sec.title).font(Theme.dot(11)).foregroundStyle(Color(white: 0.55))
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 150 : 120), spacing: 8)], alignment: .leading, spacing: 8) {
                        if sec.none { PageKey(text: "NONE", on: on == -1) { link.send(["t": "choose", "g": sec.key, "i": -1]) } }
                        ForEach(0..<names.count, id: \.self) { i in
                            PageKey(text: names[i], on: on == i) { link.send(["t": "choose", "g": sec.key, "i": i]) }
                        }
                    }
                    if names.isEmpty { Text(group == "SAVE" ? "NO PRESETS SAVED ON THE PC YET" : "WAITING FOR THE PC…").font(Theme.dot(11)).foregroundStyle(Color(white: 0.5)) }
                }
            }
        }
    }
}

// MARK: CURVE: the whole height is the curve, ~96 × 96 small dots

struct CurvePad: View {
    @ObservedObject var link: LinkSession
    @State private var point: Int?

    private func key(_ i: Int) -> String { "\(link.curveMode)C" + ToneCurve.names[i] }
    private var pts: [Double] { (0..<5).map { Double(link.values[key($0)] ?? 0) } }

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.height, g.size.width * 0.62)
            HStack(alignment: .top, spacing: 22) {
                Canvas { ctx, size in
                    let n = 96, pitch = size.width / CGFloat(n)
                    var f = DotField(pitch: pitch, origin: .zero)
                    let p = pts
                    let tint: Color = [Theme.lit, Color(red: 1, green: 0.35, blue: 0.3), Color(red: 0.3, green: 0.9, blue: 0.45), Color(red: 0.3, green: 0.6, blue: 1)][min(3, link.curveMode)]
                    var col = [Int](repeating: 0, count: n)
                    if link.hist.count == 64 { for i in 0..<n { col[i] = Int(link.hist[min(63, i * 64 / n)] * Double(n) * 0.5) } }
                    for i in 0..<n {
                        let u0 = Double(i) / Double(n), u1 = Double(i + 1) / Double(n)
                        let ya = ToneCurve.y(p, u0), yb = ToneCurve.y(p, u1)
                        let top = Int((1 - max(ya, yb)) * Double(n - 1) - 0.4), bot = Int((1 - min(ya, yb)) * Double(n - 1) + 0.4)
                        for j in 0..<n {
                            if j >= top && j <= bot { f.dot(i, j, tint, scale: 0.9); continue }
                            if n - 1 - j < col[i] { f.dot(i, j, Color(white: 0.17)); continue }
                            if i + j == n - 1 { f.dot(i, j, Color(white: 0.22)); continue }
                            if i % 24 == 0 || j % 24 == 0 { f.dot(i, j, Color(white: 0.11)); continue }
                            f.dot(i, j, Color(white: 0.055))
                        }
                    }
                    f.draw(ctx)
                    for k in 0..<5 {
                        let x = CGFloat(k) / 4 * size.width, y = (1 - CGFloat(min(1, max(0, Double(k) / 4 + p[k] / 200)))) * size.height
                        let r: CGFloat = point == k ? 11 : 8
                        ctx.stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(point == k ? Theme.accent : .white), style: StrokeStyle(lineWidth: 2.2, dash: [2, 2.5]))
                    }
                }
                .frame(width: side, height: side)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.black))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if point == nil {
                        point = min(4, max(0, Int((d.startLocation.x / side * 4).rounded())))
                        link.holding = key(point!); Haptics.tick()
                    }
                    guard let k = point else { return }
                    let yn = 1 - Double(d.location.y / side)
                    let v = Int(((yn - Double(k) / 4) * 200).rounded())
                    link.set(key(k), min(100, max(-100, v)))
                }.onEnded { _ in point = nil; link.holding = nil })

                VStack(alignment: .leading, spacing: 12) {
                    Text("CURVE").font(Theme.dot(16)).foregroundStyle(Theme.lit)
                    HStack(spacing: 6) {
                        ForEach(0..<4, id: \.self) { m in
                            PageKey(text: ["RGB", "R", "G", "B"][m], on: link.curveMode == m) {
                                link.curveMode = m; link.send(["t": "mode", "g": "CURVE", "i": m])
                            }
                        }
                    }
                    if let k = point {
                        Text(ToneCurve.names[k]).font(Theme.dot(11)).foregroundStyle(Color(white: 0.6))
                        Text("\(link.values[key(k)] ?? 0)").font(Theme.dot(22)).foregroundStyle(Theme.accent)
                    } else {
                        ForEach(0..<5, id: \.self) { k in
                            Text(ToneCurve.names[k] + "  \(link.values[key(k)] ?? 0)").font(Theme.dot(10)).foregroundStyle(Color(white: 0.7))
                        }
                    }
                    PageKey(text: "FLAT") { for k in 0..<5 { link.set(key(k), 0) } }
                    Text("DRAG A POINT UP OR DOWN").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: GRADING: three big wheels in a row; double tap = one big + two small

struct GradeWheel: View {
    @ObservedObject var link: LinkSession
    let z: Int
    let dots: Int
    var active = false

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            Canvas { ctx, size in
                let n = dots, pitch = size.width / CGFloat(n)
                var f = DotField(pitch: pitch, origin: .zero)
                let R = Double(n - 1) / 2
                let hue = Double(link.values["\(z)GH"] ?? 0), sat = Double(link.values["\(z)GS"] ?? 0) / 100
                let mx = R + cos(hue * .pi / 180) * (R - 3) * sat, my = R - sin(hue * .pi / 180) * (R - 3) * sat
                for j in 0..<n {
                    for i in 0..<n {
                        let dx = Double(i) - R, dy = Double(j) - R, d = (dx * dx + dy * dy).squareRoot()
                        if d > R + 0.3 { continue }
                        let m2 = (Double(i) - mx) * (Double(i) - mx) + (Double(j) - my) * (Double(j) - my)
                        let ring = Double(n) / 22
                        if m2 <= ring * ring { f.dot(i, j, .black, scale: 1); continue }
                        if m2 <= (ring + 1.6) * (ring + 1.6) { f.dot(i, j, .white, scale: 1); continue }
                        if active && d > R - 0.9 { f.dot(i, j, .white); continue }
                        let h = (atan2(-dy, dx) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                        let hq = (h * 48).rounded() / 48, sq = (min(1, d / R) * 10).rounded() / 10        // few colours = fast
                        f.dot(i, j, Color(hue: hq, saturation: sq * 0.92, brightness: 0.96))
                    }
                }
                f.draw(ctx)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 4).onChanged { d in
                link.holding = "\(z)GS"
                let c = side / 2, dx = Double(d.location.x - c), dy = Double(c - d.location.y)
                let r = min(1, (dx * dx + dy * dy).squareRoot() / Double(c * 0.92))
                let sat = Int((r * 100).rounded()), hue = (Int((atan2(dy, dx) * 180 / .pi).rounded()) + 360) % 360
                if link.zone != z { link.zone = z; link.send(["t": "mode", "g": "GRADING", "i": z]) }
                link.set("\(z)GH", sat == 0 ? 0 : hue); link.set("\(z)GS", sat)
            }.onEnded { _ in link.holding = nil })
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}

struct GradePad: View {
    @ObservedObject var link: LinkSession
    @State private var focus: Int?
    private let names = ["SHADOW", "MID", "HIGH"]

    var body: some View {
        if let z = focus {
            HStack(alignment: .top, spacing: 22) {
                GradeWheel(link: link, z: z, dots: 71, active: true)
                    .aspectRatio(1, contentMode: .fit)
                    .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { focus = nil } }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        ForEach([0, 1, 2].filter { $0 != z }, id: \.self) { k in
                            VStack(spacing: 4) {
                                GradeWheel(link: link, z: k, dots: 25).frame(width: 74, height: 74)
                                    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { focus = k }; link.zone = k; link.send(["t": "mode", "g": "GRADING", "i": k]) }
                                Text(names[k]).font(Theme.dot(9)).foregroundStyle(Color(white: 0.6))
                            }
                        }
                    }
                    Text(names[z] + " • HUE \(link.values["\(z)GH"] ?? 0) • SAT \(link.values["\(z)GS"] ?? 0)").font(Theme.dot(11)).foregroundStyle(Theme.accent)
                    DotSlider(name: "LUM", value: link.values["\(z)GL"] ?? 0) { link.holding = "\(z)GL"; link.set("\(z)GL", $0) } end: { link.holding = nil }
                    DotSlider(name: "BLEND", value: link.values["BLEND"] ?? 50, lo: 0, hi: 100) { link.holding = "BLEND"; link.set("BLEND", $0) } end: { link.holding = nil }
                    DotSlider(name: "BALANCE", value: link.values["BALANCE"] ?? 0) { link.holding = "BALANCE"; link.set("BALANCE", $0) } end: { link.holding = nil }
                    Text("DOUBLE TAP THE BIG WHEEL = ALL THREE").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
                }
            }
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 18) {
                    ForEach(0..<3, id: \.self) { z in
                        VStack(spacing: 6) {
                            GradeWheel(link: link, z: z, dots: 51, active: link.zone == z)
                                .aspectRatio(1, contentMode: .fit)
                                .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { focus = z }; link.zone = z; link.send(["t": "mode", "g": "GRADING", "i": z]) }
                            Text(names[z] + "  \(link.values["\(z)GH"] ?? 0)° • \(link.values["\(z)GS"] ?? 0)").font(Theme.dot(10)).foregroundStyle(link.zone == z ? Theme.lit : Color(white: 0.6))
                        }
                    }
                }
                Text("DRAG ON A WHEEL • DOUBLE TAP = BIG").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
            }
        }
    }
}

// MARK: MASK: the photo on the phone; pick a kind, then drag on it

struct MaskPad: View {
    @ObservedObject var link: LinkSession
    @State private var armed: Int?
    @State private var dragging = false
    private let kinds = ["LINEAR", "RADIAL", "CONE", "BRUSH"]

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            GeometryReader { g in
                let img = link.photo
                let asp = img.map { $0.size.width / max(1, $0.size.height) } ?? 1.5
                let w = min(g.size.width, g.size.height * asp), h = w / asp
                let box = CGRect(x: (g.size.width - w) / 2, y: (g.size.height - h) / 2, width: w, height: h)
                ZStack(alignment: .topLeading) {
                    if let img { Image(uiImage: img).resizable().frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                    else { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.06)).frame(width: w, height: h).position(x: box.midX, y: box.midY)
                        Text("LOADING THE PHOTO…").font(Theme.dot(10)).foregroundStyle(Color(white: 0.5)).position(x: box.midX, y: box.midY) }
                    Canvas { ctx, _ in
                        for (i, m) in link.masks.enumerated() {
                            let on = i == link.maskSel
                            let c = CGPoint(x: box.minX + CGFloat((m["u"] ?? 0) / Double(asp)) * w, y: box.minY + CGFloat(m["v"] ?? 0) * h)
                            let col: Color = on ? .white : Color(white: 1, opacity: 0.45)
                            let style = StrokeStyle(lineWidth: on ? 2 : 1.2, dash: [2, 3])
                            let a = (m["a"] ?? 0) * .pi / 180
                            switch Int(m["type"] ?? 0) {
                            case 0:
                                var p = Path(); let L = Double(w)
                                p.move(to: CGPoint(x: c.x - CGFloat(-sin(a) * L), y: c.y - CGFloat(cos(a) * L)))
                                p.addLine(to: CGPoint(x: c.x + CGFloat(-sin(a) * L), y: c.y + CGFloat(cos(a) * L)))
                                ctx.stroke(p, with: .color(col), style: style)
                            case 1:
                                let rx = CGFloat(m["rx"] ?? 0.2) * h, ry = CGFloat(m["ry"] ?? 0.2) * h
                                let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(a))
                                let p = Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)).applying(t)
                                ctx.stroke(p, with: .color(col), style: style)
                            case 2:
                                var p = Path(); let r = CGFloat(m["reach"] ?? 0.5) * h
                                p.move(to: c); p.addLine(to: CGPoint(x: c.x + cos(CGFloat(a)) * r, y: c.y + sin(CGFloat(a)) * r))
                                ctx.stroke(p, with: .color(col), style: style)
                            default: break
                            }
                            let r: CGFloat = on ? 10 : 7
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(col), style: StrokeStyle(lineWidth: 2, dash: [1.5, 2.5]))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    let fx = Double((d.startLocation.x - box.minX) / w), fy = Double((d.startLocation.y - box.minY) / h)
                    let gx = Double((d.location.x - box.minX) / w), gy = Double((d.location.y - box.minY) / h)
                    if !dragging {
                        dragging = true; link.holding = "mask"; Haptics.tick()
                        if let k = armed {
                            link.send(["t": "mask", "op": "new", "kind": k, "x0": fx, "y0": fy])
                        } else if link.maskSel >= 0, Int(link.masks[safe: link.maskSel]?["type"] ?? 0) == 3 {
                            link.send(["t": "mask", "op": "stroke", "x0": fx, "y0": fy])
                        } else if link.maskSel >= 0 {
                            link.send(["t": "mask", "op": "move", "start": 1, "x0": gx, "y0": gy])
                        }
                        return
                    }
                    if armed != nil || Int(link.masks[safe: link.maskSel]?["type"] ?? 0) == 3 {
                        link.send(["t": "mask", "op": "draw", "x0": fx, "y0": fy, "x1": gx, "y1": gy])
                    } else if link.maskSel >= 0 {
                        link.send(["t": "mask", "op": "move", "x0": gx, "y0": gy])
                    }
                }.onEnded { _ in
                    dragging = false; armed = nil; link.holding = nil
                    Task { try? await Task.sleep(nanoseconds: 450_000_000); link.askPhoto(whole: false) }
                })
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("MASK").font(Theme.dot(16)).foregroundStyle(Theme.lit)
                ForEach(0..<4, id: \.self) { k in
                    PageKey(text: "+ " + kinds[k], on: armed == k) { armed = armed == k ? nil : k }
                }
                if !link.masks.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(0..<link.masks.count, id: \.self) { i in
                            PageKey(text: "\(i + 1)", on: link.maskSel == i) { link.maskSel = i; link.send(["t": "mask", "op": "select", "i": i]) }
                        }
                    }
                }
                if link.maskSel >= 0, let m = link.masks[safe: link.maskSel] {
                    let i = link.maskSel
                    DotSlider(name: "EXPOSURE", value: Int(m["exp"] ?? 0)) { v in link.holding = "mask"; link.set("@\(i):EXP", v) } end: { link.holding = nil }
                    DotSlider(name: "AMOUNT", value: Int(m["amt"] ?? 100), lo: 0, hi: 100) { v in link.holding = "mask"; link.set("@\(i):AMT", v) } end: { link.holding = nil }
                    PageKey(text: "DELETE") { link.send(["t": "mask", "op": "delete"]) }
                }
                Text(armed == nil ? "PICK A KIND, THEN DRAG ON THE PHOTO • DRAG = MOVE THE CHOSEN ONE" : "NOW DRAG ON THE PHOTO").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
            }
            .frame(width: 230)
        }
    }
}

// MARK: CROP: the whole photo; drag the corners or the middle

struct CropPad: View {
    @ObservedObject var link: LinkSession
    @State private var grab: Int?                 // 0-3 corners, 4 = move
    @State private var start = CGRect.zero
    private let ratios = [("ORIGINAL", 0), ("1:1", 1), ("4:3", 3), ("3:2", 4), ("16:9", 6), ("4:5", 10)]

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            GeometryReader { g in
                let img = link.photoWhole
                let asp = img.map { $0.size.width / max(1, $0.size.height) } ?? 1.5
                let w = min(g.size.width, g.size.height * asp), h = w / asp
                let box = CGRect(x: (g.size.width - w) / 2, y: (g.size.height - h) / 2, width: w, height: h)
                let fr = link.frame
                let f = CGRect(x: box.minX + fr.minX * w, y: box.minY + fr.minY * h, width: fr.width * w, height: fr.height * h)
                ZStack(alignment: .topLeading) {
                    if let img { Image(uiImage: img).resizable().frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                    else { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.06)).frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                    Canvas { ctx, size in
                        var outside = Path(CGRect(origin: .zero, size: size)); outside.addRect(f)
                        ctx.fill(outside, with: .color(.black.opacity(0.6)), style: FillStyle(eoFill: true))
                        ctx.stroke(Path(f), with: .color(.white), lineWidth: 1.5)
                        for k in 1...2 {
                            var p = Path()
                            p.move(to: CGPoint(x: f.minX + f.width * CGFloat(k) / 3, y: f.minY)); p.addLine(to: CGPoint(x: f.minX + f.width * CGFloat(k) / 3, y: f.maxY))
                            p.move(to: CGPoint(x: f.minX, y: f.minY + f.height * CGFloat(k) / 3)); p.addLine(to: CGPoint(x: f.maxX, y: f.minY + f.height * CGFloat(k) / 3))
                            ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 1)
                        }
                        for c in [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)] {
                            ctx.fill(Path(CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.white))
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if grab == nil {
                        let cs = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)]
                        let near = cs.enumerated().min { hypot($0.element.x - d.startLocation.x, $0.element.y - d.startLocation.y) < hypot($1.element.x - d.startLocation.x, $1.element.y - d.startLocation.y) }!
                        grab = hypot(near.element.x - d.startLocation.x, near.element.y - d.startLocation.y) < 44 ? near.offset : 4
                        start = fr; link.holding = "crop"; Haptics.tick()
                    }
                    let dx = d.translation.width / w, dy = d.translation.height / h
                    var r = start
                    switch grab ?? 4 {
                    case 0: r = CGRect(x: start.minX + dx, y: start.minY + dy, width: start.width - dx, height: start.height - dy)
                    case 1: r = CGRect(x: start.minX, y: start.minY + dy, width: start.width + dx, height: start.height - dy)
                    case 2: r = CGRect(x: start.minX + dx, y: start.minY, width: start.width - dx, height: start.height + dy)
                    case 3: r = CGRect(x: start.minX, y: start.minY, width: start.width + dx, height: start.height + dy)
                    default: r = start.offsetBy(dx: dx, dy: dy)
                    }
                    r = r.standardized
                    r.size.width = max(0.05, min(1, r.width)); r.size.height = max(0.05, min(1, r.height))
                    r.origin.x = min(max(0, r.minX), 1 - r.width); r.origin.y = min(max(0, r.minY), 1 - r.height)
                    link.frame = r
                    let first = (d.translation == .zero)
                    link.send(["t": "crop", "x": r.minX, "y": r.minY, "w": r.width, "h": r.height, "start": first ? 1 : 0])
                }.onEnded { _ in grab = nil; link.holding = nil })
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("CROP").font(Theme.dot(16)).foregroundStyle(Theme.lit)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], alignment: .leading, spacing: 6) {
                    PageKey(text: "FREE", on: link.freeCrop) { link.send(["t": "freecrop"]) }
                    ForEach(0..<ratios.count, id: \.self) { k in
                        let r = ratios[k]
                        PageKey(text: r.0 == "ORIGINAL" ? "ORIG" : r.0, on: !link.freeCrop && link.ratio == r.1) { link.send(["t": "ratio", "i": r.1]) }
                    }
                }
                HStack(spacing: 6) {
                    PageKey(text: "ROTATE") { link.send(["t": "rotate"]); Task { try? await Task.sleep(nanoseconds: 500_000_000); link.askPhoto(whole: true) } }
                    PageKey(text: "FLIP") { link.send(["t": "flip"]); Task { try? await Task.sleep(nanoseconds: 500_000_000); link.askPhoto(whole: true) } }
                }
                DotSlider(name: "STRAIGHTEN", value: (link.values["ANG"] ?? 0) / 10, lo: -45, hi: 45) { v in link.holding = "ANG"; link.set("ANG", v * 10) } end: { link.holding = nil }
                Text("DRAG A CORNER • DRAG INSIDE = MOVE").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
            }
            .frame(width: 230)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}
