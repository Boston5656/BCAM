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
    var wholeWanted = false                              // CROP shows the whole photo; the rest the finished one
    private var rev = -1
    private var photoTask: Task<Void, Never>?
    private var photoBusy = false, photoAgain = false, photoAskedAt = Date.distantPast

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
                             "id": UIDevice.current.identifierForVendor?.uuidString ?? UIDevice.current.name, "code": code,
                             "body": Theme.bodyIdx, "dots": Theme.dotIdx])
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
                    photoBusy = false
                    if photoAgain { photoAgain = false; pullPhoto() }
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
        if newFile { photo = nil; photoWhole = nil }
        // the PC finished a new picture: fetch it (a little later, so a moving finger doesn't ask for every step)
        let r = (m["rev"] as? NSNumber)?.intValue ?? 0
        if remoteOpen, r != rev || newFile {
            rev = r
            pullPhoto()
        }
    }

    /// Live picture: ask right away; while one is on its way, remember to ask once more when it lands.
    private func pullPhoto() {
        if photoBusy && Date().timeIntervalSince(photoAskedAt) < 1.5 { photoAgain = true; return }
        photoBusy = true; photoAskedAt = Date()
        askPhoto(whole: wholeWanted)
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
    var nameWidth: CGFloat = 104
    let change: (Int) -> Void
    var end: () -> Void = {}
    var stacked = false                       // name and number above the bar (the narrow wings beside CURVE / GRADING)
    @State private var start: Int?
    @State private var held = false
    var body: some View {
        if stacked {
            VStack(spacing: 2) {
                HStack {
                    nameText
                    Spacer(minLength: 4)
                    numText
                }
                bar
            }
        } else {
            HStack(spacing: 10) {
                nameText.frame(width: nameWidth, alignment: .leading)
                bar
                numText.frame(width: 48, alignment: .trailing)
            }
        }
    }
    private var nameText: some View {
        Text(name).font(Theme.dot(11)).foregroundStyle(value != 0 || held ? Theme.lit : Color(white: 0.58)).lineLimit(1).minimumScaleFactor(0.6)
    }
    private var numText: some View {
        Text(div > 1 ? String(format: div >= 20 ? "%+.2f" : "%+.1f", Double(value) / Double(div)) : (value > 0 && lo < 0 ? "+\(value)" : "\(value)"))
            .font(Theme.dot(11)).foregroundStyle(held ? Theme.accent : Theme.lit)
    }
    private var bar: some View {
            GeometryReader { g in
                Canvas { ctx, size in
                    // like Safelight: a dotted line, the stretch from 0 lit, a tall tick where the value is
                    let pitch: CGFloat = 4.2, n = max(10, Int(size.width / pitch))
                    var f = DotField(pitch: size.width / CGFloat(n), origin: CGPoint(x: 0, y: (size.height - size.width / CGFloat(n) * 7) / 2))
                    let pos = Int((Double(value - lo) / Double(hi - lo) * Double(n - 1)).rounded())
                    let zero = lo < 0 ? Int((Double(-lo) / Double(hi - lo) * Double(n - 1)).rounded()) : 0
                    for i in 0..<n {
                        let on = i >= min(pos, zero) && i <= max(pos, zero) && pos != zero
                        f.dot(i, 3, on ? Theme.lit : Color(white: 0.2), scale: on ? 0.9 : 0.6)
                        if on && held { f.dot(i, 2, Theme.lit.opacity(0.35), scale: 0.6); f.dot(i, 4, Theme.lit.opacity(0.35), scale: 0.6) }
                    }
                    if lo < 0 { f.dot(zero, 2, Color(white: 0.35), scale: 0.6); f.dot(zero, 4, Color(white: 0.35), scale: 0.6) }
                    for j in 0..<7 { f.dot(pos, j, held ? Theme.accent : .white, scale: 0.95) }
                    f.draw(ctx)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    if start == nil { start = value; withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { held = true } }
                    let span = Double(hi - lo)
                    let v = Int((Double(start ?? value) + Double(d.translation.width) / Double(g.size.width) * span).rounded())
                    let c = min(hi, max(lo, v))
                    if c != value { if c == 0 || c == lo || c == hi { Haptics.tick() }; change(c) }
                }.onEnded { _ in start = nil; withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { held = false }; end() })
            }
            .frame(height: 30)
            .scaleEffect(y: held ? 1.25 : 1)
    }
}

// MARK: - the remote page, laid out like Safelight on the PC
//   left (inside the screen): UNDO · REDO · BEFORE · LIBRARY
//   middle: the photo (or the big curve / the colour wheels)      right: the panel of the tool
//   bottom: the LED tool bar with dot icons

struct PCIcon: View {
    let rows: [String]
    var color: Color = Theme.lit
    var dot: CGFloat = 3
    var body: some View {
        Canvas { ctx, size in
            let m = rows.first?.count ?? 9, n = rows.count
            var f = DotField(pitch: dot, origin: CGPoint(x: (size.width - dot * CGFloat(m)) / 2, y: (size.height - dot * CGFloat(n)) / 2))
            for (j, r) in rows.enumerated() { for (i, c) in r.enumerated() where c == "#" { f.dot(i, j, color, scale: 0.86) } }
            f.draw(ctx)
        }
        .frame(width: dot * CGFloat(rows.first?.count ?? 9), height: dot * CGFloat(rows.count))
    }
}

/// The dim dot grid Safelight has behind everything.
struct DotGround: View {
    var pitch: CGFloat = 6
    var tone: Double = 0.36
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            let r = pitch * 0.22
            var y = pitch / 2
            while y < size.height { var x = pitch / 2; while x < size.width { p.addEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)); x += pitch }; y += pitch }
            ctx.fill(p, with: .color(Color(white: tone)))
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

/// A key in the left column: a dot icon, springs when pressed.
struct SideKey: View {
    let icon: [String]
    var lit = false
    var dim = false
    var action: () -> Void = {}
    var hold: ((Bool) -> Void)? = nil
    @State private var down = false
    var body: some View {
        PCIcon(rows: icon, color: dim ? Color(white: 0.3) : (lit || down ? Theme.accent : Theme.lit), dot: 3.4)
            .frame(width: 54, height: 54)
            .contentShape(Rectangle())
            .scaleEffect(down ? 0.84 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.5), value: down)
            .onLongPressGesture(minimumDuration: hold == nil ? 0.4 : 0, maximumDistance: 60, pressing: { p in
                down = p
                if let hold { hold(p); Haptics.tick() }
            }, perform: {})
            .simultaneousGesture(TapGesture().onEnded { if hold == nil && !dim { Haptics.tick(); Sounds.shared.safe("tap"); action() } })
    }
}

struct RemotePage: View {
    @ObservedObject var link: LinkSession
    let close: () -> Void
    @State private var tab = "LIGHTING"
    @State private var before = false
    @State private var point: Int?            // CURVE: the point held
    @State private var focus: Int?            // GRADING: one big wheel
    @State private var armed: Int?            // MASK: the kind about to be drawn

    private var tools: [String] { link.catalog.isEmpty ? ["LIGHTING", "CURVE", "COLOR", "GRADING", "MASK", "CROP"] : link.catalog.map(\.id) }

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            let panelW = land ? min(420, max(300, g.size.width * 0.34)) : g.size.width - 40
            let padTop: CGFloat = land ? 10 : 54, padBottom: CGFloat = land ? 12 : 24
            // everything must fit the screen: the box gets what is left after the top line and the tool bar
            let boxH = max(160, g.size.height - padTop - padBottom - 38 - 50 - 20)
            ZStack {
                BodyBackground()                               // the same body metal as the camera (SILVER / BLACK / WHITE)
                VStack(spacing: 10) {
                    topBar
                    ZStack {
                        RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(white: 0.012))
                            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                            .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
                        if land && (tab == "CURVE" || tab == "GRADING") {
                            let wing = min(250, max(180, g.size.width * 0.19))
                            HStack(spacing: 0) {
                                sideKeys.frame(width: 70)
                                if tab == "CURVE" { wingView(left: true).frame(width: wing).padding(.vertical, 16).padding(.leading, 6) }
                                center.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 14).padding(.horizontal, 12)
                                wingView(left: false).frame(width: wing).padding(.vertical, 16).padding(.trailing, 18)
                            }
                        } else if land {
                            HStack(spacing: 0) {
                                sideKeys.frame(width: 70)
                                center.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 14)
                                panel.frame(width: panelW).padding(.vertical, 16).padding(.trailing, 18).padding(.leading, 10)
                            }
                        } else {
                            VStack(spacing: 8) {
                                HStack { sideKeysRow }
                                center.frame(maxWidth: .infinity).frame(height: g.size.height * 0.36)
                                panel.padding(.horizontal, 14)
                            }
                            .padding(.vertical, 12)
                        }
                    }
                    .frame(height: boxH)
                    ledBar
                }
                .padding(.horizontal, land ? 56 : 12).padding(.top, padTop).padding(.bottom, padBottom)
                .frame(width: g.size.width, height: g.size.height, alignment: .top)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            link.remoteOpen = true; link.wholeWanted = false
            if let t = tools.first, !tools.contains(tab) { tab = t }
            link.tool(tab); link.askPhoto(whole: false)
        }
        .onDisappear { link.remoteOpen = false; if before { link.send(["t": "before", "on": 0]) } }
        .onChange(of: tab) { _, t in
            link.tool(t); Haptics.tick(); Sounds.shared.safe("tap")
            link.wholeWanted = t == "CROP"
            link.askPhoto(whole: t == "CROP")
        }
    }

    // MARK: parts

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("OSMK").font(Theme.dot(13)).foregroundStyle(Theme.lit)
            Circle().fill(Theme.accent).frame(width: 7, height: 7)
            Text("REMOTE • " + link.pcName).font(Theme.dot(13)).foregroundStyle(link.linked ? Color.green : Theme.accent).lineLimit(1)
            Spacer()
            Text(link.count > 0 ? "\(link.file.uppercased()) • \(link.index + 1)/\(link.count)" : "").font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(white: 0.7)).lineLimit(1)
            RemoteKey(text: "", icon: RemoteKey.left) { link.send(["t": "nav", "d": -1]) }
            RemoteKey(text: "", icon: RemoteKey.right) { link.send(["t": "nav", "d": 1]) }
            RemoteKey(text: "SAVE", on: true) { link.send(["t": "save"]); Sounds.shared.safe("save") }
            BackWord(text: "DONE") { close() }
        }
        .padding(.horizontal, 18)
        .frame(height: 38)
        .background(Capsule().fill(Color(white: 0.012))
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
            .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5))
    }

    private var sideKeys: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            SideKey(icon: PCIcons.all["UNDO"] ?? [], action: { link.send(["t": "undo"]) })
            Spacer()
            SideKey(icon: PCIcons.all["REDO"] ?? [], action: { link.send(["t": "redo"]) })
            Spacer()
            SideKey(icon: PCIcons.all["COMPARE"] ?? [], lit: before, hold: { p in before = p; link.send(["t": "before", "on": p ? 1 : 0]) })
            Spacer()
            SideKey(icon: PCIcons.all["LIBRARY"] ?? [], action: { link.send(["t": "screen", "s": "library"]) })
            Spacer(minLength: 8)
        }
    }

    private var sideKeysRow: some View {
        HStack(spacing: 18) {
            SideKey(icon: PCIcons.all["UNDO"] ?? [], action: { link.send(["t": "undo"]) })
            SideKey(icon: PCIcons.all["REDO"] ?? [], action: { link.send(["t": "redo"]) })
            SideKey(icon: PCIcons.all["COMPARE"] ?? [], lit: before, hold: { p in before = p; link.send(["t": "before", "on": p ? 1 : 0]) })
            SideKey(icon: PCIcons.all["LIBRARY"] ?? [], action: { link.send(["t": "screen", "s": "library"]) })
        }
    }

    @ViewBuilder private var center: some View {
        Group {
            switch tab {
            case "CURVE": CurveCanvas(link: link, point: $point)
            case "GRADING": GradeCenter(link: link, focus: $focus)
            case "MASK": MaskPhoto(link: link, armed: $armed)
            case "CROP": CropPhoto(link: link)
            default: PreviewPhoto(link: link)
            }
        }
        .id(tab)
        .transition(.asymmetric(insertion: .scale(scale: 0.95).combined(with: .opacity), removal: .opacity))
    }

    /// Bars beside the big curve / wheels: half on the left, half on the right.
    @ViewBuilder private func wingView(left: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if left {
                Text(tab).font(Theme.dot(17)).foregroundStyle(Theme.lit)
            } else if tab == "GRADING" {
                HStack { Text(tab).font(Theme.dot(15)).foregroundStyle(Theme.lit); Spacer(); RemoteKey(text: "RESET") { link.send(["t": "reset"]); Haptics.tap() } }
            } else {
                HStack { Spacer(); RemoteKey(text: "RESET") { link.send(["t": "reset"]); Haptics.tap() } }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if tab == "CURVE" { CurveWing(link: link, point: point, left: left) }
                    else { GradeWing(link: link, focus: focus, left: left) }
                }
            }
            Spacer(minLength: 0)
            if !link.linked && (left || tab == "GRADING") {
                Text(link.phase == .lost ? "LINK LOST…" : "NOT LINKED").font(Theme.dot(11)).foregroundStyle(Theme.accent)
            }
        }
        .transition(.opacity)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tab).font(Theme.dot(17)).foregroundStyle(Theme.lit)
                Spacer()
                RemoteKey(text: "RESET") { link.send(["t": "reset"]); Haptics.tap() }
            }
            Group {
                switch tab {
                case "CURVE": ScrollView(.vertical, showsIndicators: false) { CurveControls(link: link, point: point) }
                case "GRADING": ScrollView(.vertical, showsIndicators: false) { GradeControls(link: link, focus: $focus) }
                case "MASK": MaskControls(link: link, armed: $armed)
                case "CROP": ScrollView(.vertical, showsIndicators: false) { CropControls(link: link) }
                case "TONE FX", "STYLE", "WATERMARK", "SAVE": ChoicePad(link: link, group: tab)
                default: BarsPad(link: link, group: tab)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .id(tab)
            .transition(.move(edge: .trailing).combined(with: .opacity))
            Spacer(minLength: 0)
            if !link.linked {
                Text(link.phase == .lost ? "LINK LOST • LOOKING AGAIN…" : "NOT LINKED").font(Theme.dot(11)).foregroundStyle(Theme.accent)
            }
        }
    }

    /// The LED bar of Safelight: every tool as a dot icon, the chosen one as a white pill with its name.
    private var ledBar: some View {
        ZStack {
            Capsule().fill(Color(white: 0.012))
                .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
                .shadow(color: .white.opacity(0.7), radius: 0, x: 0, y: 1.5)
            ScrollViewReader { sv in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tools, id: \.self) { n in
                            let on = n == tab
                            Group {
                                if on { DotPill(text: n, icon: PCIcons.all[n] ?? PCIcons.all["LIGHTING"] ?? [], on: true, height: 36) }
                                else { PCIcon(rows: PCIcons.all[n] ?? PCIcons.all["LIGHTING"] ?? [], color: Color(white: 0.78), dot: 2.6).padding(.horizontal, 13) }
                            }
                            .frame(height: 38)
                            .contentShape(Capsule())
                            .id(n)
                            .onTapGesture { withAnimation(.spring(response: 0.34, dampingFraction: 0.64)) { tab = n; sv.scrollTo(n, anchor: .center) } }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
        .frame(height: 50)
    }
}

// MARK: middle: the edited photo from the PC (refreshes after each change)

struct PreviewPhoto: View {
    @ObservedObject var link: LinkSession
    var body: some View {
        GeometryReader { g in
            if let img = link.photo {
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(width: g.size.width, height: g.size.height)
                    .animation(.easeOut(duration: 0.15), value: img)
            } else {
                Text("LOADING THE PHOTO…").font(Theme.dot(11)).foregroundStyle(Color(white: 0.45)).frame(width: g.size.width, height: g.size.height)
            }
        }
    }
}

// MARK: the other tools: bars, one under the other, filling the panel

struct BarsPad: View {
    @ObservedObject var link: LinkSession
    let group: String
    @State private var mode = 0

    var body: some View {
        let def = link.catalog.first { $0.id == group }
        let list = def.map { $0.params[safe: min(mode, $0.params.count - 1)] ?? [] } ?? []
        VStack(alignment: .leading, spacing: 10) {
            if let def, !def.modes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(0..<def.modes.count, id: \.self) { m in
                        RemoteKey(text: def.modes[m], on: mode == m) { withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { mode = m }; link.send(["t": "mode", "g": group, "i": m]) }
                    }
                }
            }
            if list.isEmpty { Text("WAITING FOR THE PC…").font(Theme.dot(11)).foregroundStyle(Color(white: 0.5)) }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: list.count > 8 ? 6 : 14) {
                    ForEach(list, id: \.self) { p in
                        DotSlider(name: p.name, value: link.values[p.key] ?? 0, lo: p.lo, hi: p.hi, div: p.div) { v in
                            link.holding = p.key; link.set(p.key, v)
                        } end: { link.holding = nil }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// TONE FX (FILTER + LUT), STYLE, WATERMARK, SAVE (presets): pick one, and the amounts as bars.
struct ChoicePad: View {
    @ObservedObject var link: LinkSession
    let group: String

    private var sections: [(title: String, key: String, none: Bool)] {
        group == "TONE FX" ? [("FILTER", "FILTER", false), ("LUT", "TONE FX", true)] : [(group, group, false)]
    }

    var body: some View {
        let bars = link.catalog.first { $0.id == group }?.params.first ?? []
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(bars, id: \.self) { p in
                    DotSlider(name: p.name, value: link.values[p.key] ?? 0, lo: p.lo, hi: p.hi, div: p.div) { v in
                        link.holding = p.key; link.set(p.key, v)
                    } end: { link.holding = nil }
                }
                if group == "SAVE" {
                    RemoteKey(text: "SAVE COPY ON THE PC", on: true) { link.send(["t": "save"]); Sounds.shared.safe("save") }
                }
                ForEach(0..<sections.count, id: \.self) { k in
                    let sec = sections[k]
                    let names = link.choices[sec.key] ?? []
                    let on = link.picked[sec.key] ?? 0
                    Text(group == "SAVE" ? "PRESETS" : sec.title).font(Theme.dot(11)).foregroundStyle(Color(white: 0.55)).padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading, spacing: 8) {
                        if sec.none { RemoteKey(text: "NONE", on: on == -1) { link.send(["t": "choose", "g": sec.key, "i": -1]) } }
                        ForEach(0..<names.count, id: \.self) { i in
                            RemoteKey(text: names[i], on: on == i) { link.send(["t": "choose", "g": sec.key, "i": i]) }
                        }
                    }
                    if names.isEmpty { Text(group == "SAVE" ? "NO PRESETS SAVED ON THE PC YET" : "WAITING FOR THE PC…").font(Theme.dot(10)).foregroundStyle(Color(white: 0.5)) }
                }
            }
        }
    }
}

// MARK: CURVE: in the middle, as big as it fits, ~96 × 96 small dots

struct CurveCanvas: View {
    @ObservedObject var link: LinkSession
    @Binding var point: Int?

    private func key(_ i: Int) -> String { "\(link.curveMode)C" + ToneCurve.names[i] }
    private var pts: [Double] { (0..<5).map { Double(link.values[key($0)] ?? 0) } }

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width - 10, g.size.height)
            Canvas { ctx, size in
                let n = 104, pitch = size.width / CGFloat(n)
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
                        if j >= top && j <= bot { f.dot(i, j, tint, scale: 0.92); continue }
                        if n - 1 - j < col[i] { f.dot(i, j, Color(white: 0.18)); continue }
                        if i + j == n - 1 { f.dot(i, j, Color(white: 0.24)); continue }
                        if i % 26 == 0 || j % 26 == 0 { f.dot(i, j, Color(white: 0.12)); continue }
                        f.dot(i, j, Color(white: 0.06))
                    }
                }
                f.draw(ctx)
                for k in 0..<5 {
                    let x = CGFloat(k) / 4 * size.width, y = (1 - CGFloat(min(1, max(0, Double(k) / 4 + p[k] / 200)))) * size.height
                    let r: CGFloat = point == k ? 14 : 9
                    ctx.stroke(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(point == k ? Theme.accent : .white), style: StrokeStyle(lineWidth: 2.4, dash: [2, 2.6]))
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if point == nil {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) { point = min(4, max(0, Int((d.startLocation.x / side * 4).rounded()))) }
                    link.holding = key(point ?? 0); Haptics.tick()
                }
                guard let k = point else { return }
                let yn = 1 - Double(d.location.y / side)
                link.set(key(k), min(100, max(-100, Int(((yn - Double(k) / 4) * 200).rounded()))))
            }.onEnded { _ in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { point = nil }; link.holding = nil })
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}

struct CurveControls: View {
    @ObservedObject var link: LinkSession
    let point: Int?
    private func key(_ i: Int) -> String { "\(link.curveMode)C" + ToneCurve.names[i] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { m in
                    RemoteKey(text: ["RGB", "R", "G", "B"][m], on: link.curveMode == m) { link.curveMode = m; link.send(["t": "mode", "g": "CURVE", "i": m]) }
                }
            }
            ForEach(0..<5, id: \.self) { k in
                DotSlider(name: ToneCurve.names[k], value: link.values[key(k)] ?? 0) { v in link.holding = key(k); link.set(key(k), v) } end: { link.holding = nil }
                    .opacity(point == nil || point == k ? 1 : 0.4)
            }
            Text("DRAG A POINT ON THE CURVE UP OR DOWN").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
        }
    }
}

struct CurveWing: View {
    @ObservedObject var link: LinkSession
    let point: Int?
    let left: Bool
    private func key(_ i: Int) -> String { "\(link.curveMode)C" + ToneCurve.names[i] }
    var body: some View {
        if left {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], alignment: .leading, spacing: 8) {
                ForEach(0..<4, id: \.self) { m in
                    RemoteKey(text: ["RGB", "R", "G", "B"][m], on: link.curveMode == m) { link.curveMode = m; link.send(["t": "mode", "g": "CURVE", "i": m]) }
                }
            }
        }
        ForEach(left ? [0, 1] : [2, 3, 4], id: \.self) { k in
            DotSlider(name: ToneCurve.names[k], value: link.values[key(k)] ?? 0, change: { v in link.holding = key(k); link.set(key(k), v) }, end: { link.holding = nil }, stacked: true)
                .opacity(point == nil || point == k ? 1 : 0.4)
        }
    }
}

struct GradeWing: View {
    @ObservedObject var link: LinkSession
    let focus: Int?
    let left: Bool
    private let names = ["SHADOW", "MID", "HIGH"]
    var body: some View {
        let z = focus ?? link.zone
        if !left {
            Text(names[z]).font(Theme.dot(12)).foregroundStyle(Theme.accent)
            DotSlider(name: "HUE", value: link.values["\(z)GH"] ?? 0, lo: 0, hi: 359, change: { link.holding = "\(z)GH"; link.set("\(z)GH", $0) }, end: { link.holding = nil }, stacked: true)
            DotSlider(name: "SAT", value: link.values["\(z)GS"] ?? 0, lo: 0, hi: 100, change: { link.holding = "\(z)GS"; link.set("\(z)GS", $0) }, end: { link.holding = nil }, stacked: true)
            DotSlider(name: "LUM", value: link.values["\(z)GL"] ?? 0, change: { link.holding = "\(z)GL"; link.set("\(z)GL", $0) }, end: { link.holding = nil }, stacked: true)
            DotSlider(name: "BLEND", value: link.values["BLEND"] ?? 50, lo: 0, hi: 100, change: { link.holding = "BLEND"; link.set("BLEND", $0) }, end: { link.holding = nil }, stacked: true)
            DotSlider(name: "BALANCE", value: link.values["BALANCE"] ?? 0, change: { link.holding = "BALANCE"; link.set("BALANCE", $0) }, end: { link.holding = nil }, stacked: true)
            Text(focus == nil ? "DOUBLE TAP A WHEEL = BIG" : "DOUBLE TAP = ALL THREE").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
        }
    }
}

// MARK: GRADING: three wheels in a row in the middle; double tap = one big

struct GradeCenter: View {
    @ObservedObject var link: LinkSession
    @Binding var focus: Int?
    private let names = ["SHADOW", "MID", "HIGH"]

    var body: some View {
        GeometryReader { g in
            if let z = focus {
                VStack(spacing: 6) {
                    GradeWheel(link: link, z: z, dots: 75, active: true)
                        .frame(width: min(g.size.width, g.size.height - 24), height: min(g.size.width, g.size.height - 24))
                        .onTapGesture(count: 2) { withAnimation(.spring(response: 0.36, dampingFraction: 0.66)) { focus = nil } }
                    Text(names[z] + "  \(link.values["\(z)GH"] ?? 0)° • \(link.values["\(z)GS"] ?? 0)").font(Theme.dot(11)).foregroundStyle(Theme.lit)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .leading)
                .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
            } else {
                let w = min((g.size.width - 40) / 3, g.size.height - 30)
                HStack(spacing: 18) {
                    ForEach(0..<3, id: \.self) { z in
                        VStack(spacing: 8) {
                            GradeWheel(link: link, z: z, dots: 53, active: link.zone == z)
                                .frame(width: w, height: w)
                                .onTapGesture(count: 2) {
                                    withAnimation(.spring(response: 0.36, dampingFraction: 0.66)) { focus = z }
                                    link.zone = z; link.send(["t": "mode", "g": "GRADING", "i": z])
                                }
                            Text(names[z]).font(Theme.dot(11)).foregroundStyle(link.zone == z ? Theme.lit : Color(white: 0.55))
                        }
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
                .transition(.scale(scale: 1.1).combined(with: .opacity))
            }
        }
    }
}

struct GradeControls: View {
    @ObservedObject var link: LinkSession
    @Binding var focus: Int?
    private let names = ["SHADOW", "MID", "HIGH"]

    var body: some View {
        let z = focus ?? link.zone
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { k in
                    VStack(spacing: 4) {
                        GradeWheel(link: link, z: k, dots: 23).frame(width: 58, height: 58)
                        Text(names[k]).font(Theme.dot(9)).foregroundStyle(k == z ? Theme.accent : Color(white: 0.55))
                    }
                    .scaleEffect(k == z ? 1.08 : 1)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) { if focus != nil { focus = k } }
                        link.zone = k; link.send(["t": "mode", "g": "GRADING", "i": k])
                    }
                }
            }
            Text(names[z] + " • HUE \(link.values["\(z)GH"] ?? 0) • SAT \(link.values["\(z)GS"] ?? 0)").font(Theme.dot(11)).foregroundStyle(Theme.accent)
            DotSlider(name: names[z] + " LUM", value: link.values["\(z)GL"] ?? 0) { link.holding = "\(z)GL"; link.set("\(z)GL", $0) } end: { link.holding = nil }
            DotSlider(name: "BLEND", value: link.values["BLEND"] ?? 50, lo: 0, hi: 100) { link.holding = "BLEND"; link.set("BLEND", $0) } end: { link.holding = nil }
            DotSlider(name: "BALANCE", value: link.values["BALANCE"] ?? 0) { link.holding = "BALANCE"; link.set("BALANCE", $0) } end: { link.holding = nil }
            Text(focus == nil ? "DRAG ON A WHEEL • DOUBLE TAP = BIG" : "DOUBLE TAP THE BIG WHEEL = ALL THREE").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
        }
    }
}

// MARK: MASK: the photo in the middle; pick a kind on the right, then drag on the photo

struct MaskPhoto: View {
    @ObservedObject var link: LinkSession
    @Binding var armed: Int?
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let img = link.photo
            let asp = img.map { $0.size.width / max(1, $0.size.height) } ?? 1.5
            let w = min(g.size.width, g.size.height * asp), h = w / asp
            let box = CGRect(x: (g.size.width - w) / 2, y: (g.size.height - h) / 2, width: w, height: h)
            ZStack(alignment: .topLeading) {
                if let img { Image(uiImage: img).resizable().frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                else {
                    RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.06)).frame(width: w, height: h).position(x: box.midX, y: box.midY)
                    Text("LOADING THE PHOTO…").font(Theme.dot(10)).foregroundStyle(Color(white: 0.5)).position(x: box.midX, y: box.midY)
                }
                Canvas { ctx, _ in
                    ctx.clip(to: Path(box))
                    for (i, m) in link.masks.enumerated() {
                        let on = i == link.maskSel
                        let c = CGPoint(x: box.minX + CGFloat((m["u"] ?? 0) / Double(asp)) * w, y: box.minY + CGFloat(m["v"] ?? 0) * h)
                        let col: Color = on ? .white : Color(white: 1, opacity: 0.45)
                        let style = StrokeStyle(lineWidth: on ? 2 : 1.2, dash: [2, 3])
                        let a = (m["a"] ?? 0) * .pi / 180
                        switch Int(m["type"] ?? 0) {
                        case 0:
                            var p = Path(); let L = Double(w + h)
                            p.move(to: CGPoint(x: c.x - CGFloat(-sin(a) * L), y: c.y - CGFloat(cos(a) * L)))
                            p.addLine(to: CGPoint(x: c.x + CGFloat(-sin(a) * L), y: c.y + CGFloat(cos(a) * L)))
                            ctx.stroke(p, with: .color(col), style: style)
                        case 1:
                            let rx = CGFloat(m["rx"] ?? 0.2) * h, ry = CGFloat(m["ry"] ?? 0.2) * h
                            let t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: CGFloat(a))
                            ctx.stroke(Path(ellipseIn: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)).applying(t), with: .color(col), style: style)
                        case 2:
                            var p = Path(); let r = CGFloat(m["reach"] ?? 0.5) * h
                            p.move(to: c); p.addLine(to: CGPoint(x: c.x + cos(CGFloat(a)) * r, y: c.y + sin(CGFloat(a)) * r))
                            ctx.stroke(p, with: .color(col), style: style)
                        default: break
                        }
                        let r: CGFloat = on ? 11 : 7
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(col), style: StrokeStyle(lineWidth: 2, dash: [1.5, 2.5]))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let fx = Double((d.startLocation.x - box.minX) / w), fy = Double((d.startLocation.y - box.minY) / h)
                let gx = Double((d.location.x - box.minX) / w), gy = Double((d.location.y - box.minY) / h)
                let brush = Int(link.masks[safe: link.maskSel]?["type"] ?? 0) == 3
                if !dragging {
                    dragging = true; link.holding = "mask"; Haptics.tick()
                    if let k = armed { link.send(["t": "mask", "op": "new", "kind": k, "x0": fx, "y0": fy]) }
                    else if link.maskSel >= 0, brush { link.send(["t": "mask", "op": "stroke", "x0": fx, "y0": fy]) }
                    else if link.maskSel >= 0 { link.send(["t": "mask", "op": "move", "start": 1, "x0": gx, "y0": gy]) }
                    return
                }
                if armed != nil || brush { link.send(["t": "mask", "op": "draw", "x0": fx, "y0": fy, "x1": gx, "y1": gy]) }
                else if link.maskSel >= 0 { link.send(["t": "mask", "op": "move", "x0": gx, "y0": gy]) }
            }.onEnded { _ in
                dragging = false; link.holding = nil
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { armed = nil }
            })
        }
    }
}

struct MaskControls: View {
    @ObservedObject var link: LinkSession
    @Binding var armed: Int?
    private let kinds = ["LINEAR", "RADIAL", "CONE", "BRUSH"]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(0..<4, id: \.self) { k in
                        RemoteKey(text: "+ " + kinds[k], on: armed == k) { withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { armed = armed == k ? nil : k } }
                    }
                }
                Text(armed == nil ? "PICK A KIND, THEN DRAG ON THE PHOTO (FROM WHERE IT STARTS, TO WHERE IT FADES)" : "NOW DRAG ON THE PHOTO")
                    .font(.system(size: 9, design: .monospaced)).foregroundStyle(armed == nil ? Color(white: 0.45) : Theme.accent)
                if !link.masks.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(0..<link.masks.count, id: \.self) { i in
                            RemoteKey(text: "\(i + 1)", on: link.maskSel == i) { link.maskSel = i; link.send(["t": "mask", "op": "select", "i": i]) }
                        }
                        Spacer()
                        if link.maskSel >= 0 { RemoteKey(text: "DELETE") { link.send(["t": "mask", "op": "delete"]) } }
                    }
                }
                if link.maskSel >= 0, let m = link.masks[safe: link.maskSel] {
                    let i = link.maskSel
                    DotSlider(name: "EXPOSURE", value: Int(m["exp"] ?? 0)) { v in link.holding = "mask"; link.set("@\(i):EXP", v) } end: { link.holding = nil }
                    DotSlider(name: "AMOUNT", value: Int(m["amt"] ?? 100), lo: 0, hi: 100) { v in link.holding = "mask"; link.set("@\(i):AMT", v) } end: { link.holding = nil }
                }
            }
        }
    }
}

// MARK: CROP: the whole photo in the middle; drag the corners or the inside

struct CropPhoto: View {
    @ObservedObject var link: LinkSession
    @State private var grab: Int?
    @State private var start = CGRect.zero

    var body: some View {
        GeometryReader { g in
            let img = link.photoWhole
            let asp = img.map { $0.size.width / max(1, $0.size.height) } ?? 1.5
            let w = min(g.size.width - 24, (g.size.height - 24) * asp), h = w / asp
            let box = CGRect(x: (g.size.width - w) / 2, y: (g.size.height - h) / 2, width: w, height: h)
            let fr = link.frame
            let f = CGRect(x: box.minX + fr.minX * w, y: box.minY + fr.minY * h, width: fr.width * w, height: fr.height * h)
            ZStack(alignment: .topLeading) {
                if let img { Image(uiImage: img).resizable().frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                else { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.06)).frame(width: w, height: h).position(x: box.midX, y: box.midY) }
                Canvas { ctx, size in
                    var outside = Path(box); outside.addRect(f)
                    ctx.fill(outside, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
                    ctx.stroke(Path(f), with: .color(.white), lineWidth: 1.5)
                    for k in 1...2 {
                        var p = Path()
                        p.move(to: CGPoint(x: f.minX + f.width * CGFloat(k) / 3, y: f.minY)); p.addLine(to: CGPoint(x: f.minX + f.width * CGFloat(k) / 3, y: f.maxY))
                        p.move(to: CGPoint(x: f.minX, y: f.minY + f.height * CGFloat(k) / 3)); p.addLine(to: CGPoint(x: f.maxX, y: f.minY + f.height * CGFloat(k) / 3))
                        ctx.stroke(p, with: .color(.white.opacity(0.35)), lineWidth: 1)
                    }
                    for (k, c) in [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)].enumerated() {
                        let s: CGFloat = grab == k ? 18 : 12
                        ctx.fill(Path(CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)), with: .color(grab == k ? Theme.accent : .white))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                if grab == nil {
                    let cs = [CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.maxX, y: f.minY), CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY)]
                    let dist = cs.map { hypot($0.x - d.startLocation.x, $0.y - d.startLocation.y) }
                    let k = dist.firstIndex(of: dist.min() ?? 0) ?? 0
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { grab = dist[k] < 50 ? k : 4 }
                    start = fr; link.holding = "crop"; Haptics.tick()
                }
                let dx = d.translation.width / w, dy = d.translation.height / h
                var r: CGRect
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
                link.send(["t": "crop", "x": r.minX, "y": r.minY, "w": r.width, "h": r.height, "start": d.translation == .zero ? 1 : 0])
            }.onEnded { _ in withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { grab = nil }; link.holding = nil })
        }
    }
}

struct CropControls: View {
    @ObservedObject var link: LinkSession
    private let ratios = [("ORIG", 0), ("1:1", 1), ("4:3", 3), ("3:2", 4), ("16:9", 6), ("4:5", 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
                RemoteKey(text: "FREE", on: link.freeCrop) { link.send(["t": "freecrop"]) }
                ForEach(0..<ratios.count, id: \.self) { k in
                    let r = ratios[k]
                    RemoteKey(text: r.0, on: !link.freeCrop && link.ratio == r.1) { link.send(["t": "ratio", "i": r.1]) }
                }
            }
            HStack(spacing: 8) {
                RemoteKey(text: "ROTATE") { link.send(["t": "rotate"]) }
                RemoteKey(text: "FLIP") { link.send(["t": "flip"]) }
            }
            DotSlider(name: "STRAIGHTEN", value: (link.values["ANG"] ?? 0) / 10, lo: -45, hi: 45) { v in link.holding = "ANG"; link.set("ANG", v * 10) } end: { link.holding = nil }
            Text("DRAG A CORNER • DRAG INSIDE = MOVE").font(.system(size: 9, design: .monospaced)).foregroundStyle(Color(white: 0.45))
        }
    }
}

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


// generated from safelight-pc/EditUI.cs (EIcon): the same 9 × 9 dot icons as Safelight
enum PCIcons {
    static let all: [String: [String]] = [
        "LIGHTING": ["....#....", ".#.....#.", "...###...", "..#####..", "#.#####.#", "..#####..", "...###...", ".#.....#.", "....#...."],
        "COLOR": ["....#....", "....#....", "...###...", "..#####..", ".#######.", ".##.####.", ".##.####.", ".###.###.", "...###..."],
        "CURVE": ["#......##", "#.....#..", "#....#...", "#....#...", "#...#....", "#...#....", "#..#.....", "###......", "#########"],
        "GRADING": ["..##.##..", ".#..#..#.", "#...#...#", "#...#...#", "#########", "#..#.#..#", "#.#...#.#", ".#.....#.", "..#####.."],
        "DETAIL": ["....#....", "...###...", "...#.#...", "..##.##..", "..#...#..", ".##...##.", ".#.....#.", "##.....##", "#########"],
        "EFFECTS": ["...#.....", "...#.....", "..###...#", "#######..", "..###....", "...#...#.", "...#..###", ".......#.", ".#......."],
        "TONE FX": ["#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#..#..#.#", "#########", "#..#..#.#", "#########"],
        "STYLE": [".......##", "......###", ".....###.", "....###..", "...###...", "..#.#....", ".###.....", "####.....", "##......."],
        "SAVE": ["....#....", "....#....", "....#....", "..#.#.#..", "...###...", "....#....", "#.......#", "#.......#", "#########"],
        "LIBRARY": ["##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", ".........", "##.##.##.", "##.##.##.", "........."],
        "BACKUP": ["..#####..", "..#...#..", "..#.#.#..", "..#.#.#..", "..#####..", "....#....", "..#.#.#..", "...###...", "....#...."],
        "MASK": ["..#.#.#..", ".........", "#...#...#", "...###...", "#..###..#", "...###...", "#...#...#", ".........", "..#.#.#.."],
        "WATERMARK": ["#########", "#.......#", "#.#...#.#", "#.##.##.#", "#.#.#.#.#", "#.#...#.#", "#.......#", "#########", "........."],
        "CROP": ["..#......", "..#......", "#######..", "..#...#..", "..#...#..", "..#...#..", "..#######", "......#..", "......#.."],
        "UNDO": ["..#......", ".##......", "######...", ".##...#..", "..#....#.", ".......#.", ".......#.", "......#..", "..####..."],
        "REDO": ["......#..", "......##.", "...######", "..#...##.", ".#....#..", ".#.......", ".#.......", "..#......", "...####.."],
        "COMPARE": ["#########", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#...#####", "#########"],
    ]
}

extension Array {
    subscript(safe i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}


// MARK: dot-matrix keys for the remote (Safelight look: no smooth lines, everything made of dots)

/// A key drawn exactly like Safelight's: on = a pill of dots with the letters cut out of it, off = a ring of dots.
struct DotPill: View {
    let text: String
    var icon: [String] = []
    var on: Bool
    var height: CGFloat = 32
    var body: some View {
        let rows = 15, iw = icon.first?.count ?? 0, ih = icon.count
        let tw = EPix.w(text)
        let cols = 12 + tw + (iw > 0 ? iw + (tw > 0 ? 4 : 0) : 0)
        let q = height / CGFloat(rows)
        Canvas { ctx, _ in
            var px = EPix(cols, rows, ESkin(.black))
            let ink: UInt8 = on ? EPix.none : EPix.on
            if on { px.pill(0, 0, cols, rows) } else { px.ring(0, 0, cols, rows, EPix.low) }
            var x = 6
            if iw > 0 { px.icon(icon, x, (rows - ih) / 2, ink); x += iw + 4 }
            if tw > 0 { px.text(text, x, 4, ink) }
            px.draw(ctx, pitch: q)
        }
        .frame(width: CGFloat(cols) * q, height: height)
    }
}

/// A capsule drawn as dots: filled with a dot grid when on, a ring of dots when off.
struct DotCapsule: View {
    var on: Bool
    var color: Color
    var outline = true
    var pitch: CGFloat = 3.2
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, r = h / 2, p = pitch, dr: CGFloat = on ? 1.15 : 0.95
            func dot(_ x: CGFloat, _ y: CGFloat, _ c: Color) { ctx.fill(Path(ellipseIn: CGRect(x: x - dr, y: y - dr, width: dr * 2, height: dr * 2)), with: .color(c)) }
            if on {
                var y = (h - (h / p).rounded(.down) * p) / 2 + p / 2
                while y < h {
                    var x = p / 2
                    while x < w {
                        let cx = min(max(x, r), w - r)
                        if hypot(x - cx, y - r) <= r - 0.6 { dot(x, y, color) }
                        x += p
                    }
                    y += p
                }
            } else if outline {
                let rr = r - 1.2, straight = max(0, w - 2 * r), L = 2 * straight + 2 * .pi * rr
                let n = max(8, Int(L / p))
                for i in 0..<n {
                    var s = CGFloat(i) / CGFloat(n) * L
                    if s < straight { dot(r + s, r - rr, color.opacity(0.55)); continue }; s -= straight
                    if s < .pi * rr { let a = -CGFloat.pi / 2 + s / rr; dot(w - r + cos(a) * rr, r + sin(a) * rr, color.opacity(0.55)); continue }; s -= .pi * rr
                    if s < straight { dot(w - r - s, r + rr, color.opacity(0.55)); continue }; s -= straight
                    let a = CGFloat.pi / 2 + s / rr; dot(r + cos(a) * rr, r + sin(a) * rr, color.opacity(0.55))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The remote's keys: Safelight's dot pills.
struct RemoteKey: View {
    let text: String
    var icon: [String] = []
    var on = false
    var action: () -> Void
    static let left = ["...#", "..##", ".###", "####", ".###", "..##", "...#"]
    static let right = ["#...", "##..", "###.", "####", "###.", "##..", "#..."]
    var body: some View {
        DotPill(text: text, icon: icon, on: on)
            .contentShape(Rectangle().inset(by: -7))
            .onTapGesture { Haptics.tap(); Sounds.shared.safe("tap"); action() }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(text.isEmpty ? (icon == Self.left ? "PREVIOUS" : "NEXT") : text)
    }
}
