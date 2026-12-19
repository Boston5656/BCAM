import AVFoundation
import CoreBluetooth
import Photos
import SwiftUI

/// Everything B•CAM may ask iOS for, why, and what was answered.
enum Permit: Int, CaseIterable, Identifiable {
    case camera, photos, location, mic, grip
    var id: Int { rawValue }

    var title: String { ["CAMERA", "PHOTOS", "GPS", "MIC", "GRIP"][rawValue] }
    /// In the tile.
    var short: String { ["TAKES PHOTO · VIDEO", "SAVES · SHOWS · EDITS", "PLACE IN NEW PHOTOS", "SOUND IN VIDEO", "BLUETOOTH · OPTIONAL"][rawValue] }
    var why: String {
        ["Takes photos and video. The camera is on only while you are shooting.",
         "Saves, shows, edits and deletes the photos you pick. With full access OSUMIKA can see every photo on this iPhone. You can also allow only some of them.",
         "Adds the place to new photos, only while you are shooting. Anyone who gets the file may see it.",
         "Records sound, only while you film.",
         "Uses Bluetooth to connect your camera grip. No grip? You can say no."][rawValue]
    }
    var icon: [String] {
        [["...........", "...###.....", "###########", "#.........#", "#...###...#", "#..#...#..#", "#..#.#.#..#", "#..#...#..#", "#...###...#", "#.........#", "###########"],
         ["..#########", "..#.......#", "#########.#", "#.......#.#", "#.##....#.#", "#.##....#.#", "#.....#.#.#", "#.#..####.#", "#######.###", "#.......#..", "#########.."],
         ["...#####...", "..#.....#..", ".#..###..#.", ".#.#...#.#.", ".#.#...#.#.", ".#..###..#.", "..#.....#..", "...#...#...", "....#.#....", ".....#.....", "..#######.."],
         ["....###....", "....###....", "....###....", "....###....", ".#..###..#.", ".#..###..#.", ".#.......#.", "..#.....#..", "...#####...", ".....#.....", "...#####..."],
         [".....#.....", ".....##....", ".....#.#...", "..#..#..#..", "...#.#.#...", "....###....", "...#.#.#...", "..#..#..#..", ".....#.#...", ".....##....", ".....#....."]][rawValue]
    }

    /// nil = not asked yet
    var granted: Bool? {
        switch self {
        case .camera: return Self.av(.video)
        case .mic: return Self.av(.audio)
        case .photos:
            let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            return s == .notDetermined ? nil : (s == .authorized || s == .limited)
        case .location: return Locator.shared.status == .notDetermined ? nil : Locator.shared.allowed
        case .grip: return CBManager.authorization == .notDetermined ? nil : CBManager.authorization == .allowedAlways
        }
    }
    private static func av(_ t: AVMediaType) -> Bool? {
        let s = AVCaptureDevice.authorizationStatus(for: t)
        return s == .notDetermined ? nil : s == .authorized
    }

    var state: String {
        switch granted {
        case nil: return "NOT ASKED"
        case false?: return "DENIED"
        default:
            if self == .photos, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited { return "SOME PHOTOS" }
            return "ALLOWED"
        }
    }

    @MainActor func ask(_ grip: RetroBar) async {
        guard granted == nil else { return }
        switch self {
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .mic: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .photos: _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .location: Locator.shared.ask(); await answered()
        case .grip: grip.start(); await answered()
        }
    }

    /// These two report back through a delegate. If iOS shows no question at all (the service is switched off), carry on after a moment.
    @MainActor private func answered() async {
        var quiet = 0
        while granted == nil, quiet < 10 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            quiet = UIApplication.shared.applicationState == .active ? quiet + 1 : 0
        }
    }

    // MARK: the first start

    static var asked: Bool {
        get { UserDefaults.standard.integer(forKey: "bcam.perms") >= 1 }
        set { UserDefaults.standard.set(newValue ? 1 : 0, forKey: "bcam.perms") }
    }
}

/// ACCESS. First start: says what is asked and why, then asks for everything in one go. Later (ABOUT › PERMISSIONS) it shows the answers.
struct PermissionPage: View {
    let grip: RetroBar
    var first = true
    var onDone: () -> Void
    @State private var tick = 0
    @State private var asking = false
    @State private var sel = Permit.camera
    private static let arrow = ["...........", "......#....", "......##...", "......###..", "#########..", "##########.", "#########..", "......###..", "......##...", "......#....", "..........."]

    private var open: Bool { Permit.allCases.contains { $0.granted == nil } }

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            let n = land ? 3 : 2, rows = land ? 2 : 3
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    DotText(segments: [DotSegment(text: "ACCESS")], rows: 9).frame(width: 100, height: 22)
                    Text("\(Permit.allCases.filter { $0.granted == true }.count)/\(Permit.allCases.count)").font(Theme.dot(11)).foregroundStyle(Color(white: 0.6))
                    Spacer()
                    if !first { BackWord { onDone() } }
                }
                .frame(height: 28)
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<rows, id: \.self) { r in
                        GridRow { ForEach(0..<n, id: \.self) { c in tile(r * n + c) } }
                    }
                }
                .id(tick)
                Text(sel.why).font(.system(size: 13, design: .monospaced)).foregroundStyle(Color(white: 0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: land ? 36 : 84, alignment: .topLeading)
                Text((first ? "iOS asks for each one. Say no to any of them, the rest still works. " : "")
                     + "Photos, video and places stay on this iPhone. OSUMIKA sends nothing to the internet. They leave only when you share them, or if iCloud Photos is on.")
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, land ? 70 : 20).padding(.top, land ? 20 : 70).padding(.bottom, land ? 24 : 44)
        }
        .background(Color(white: 0.03))
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tick += 1 }
    }

    @ViewBuilder private func tile(_ i: Int) -> some View {
        if let p = Permit(rawValue: i) {
            let ok = p.granted, now = asking && sel == p
            let ink: Color = ok == true ? Color(red: 0.24, green: 1, blue: 0.48) : (ok == false ? Theme.red : Theme.lit)
            face(p.icon, ink, p.title, now && ok == nil ? "ASKING" : p.state, ok == nil ? Color(white: 0.6) : ink, p.short, sel == p, now && ok == nil)
                .onTapGesture {
                    guard !asking else { return }
                    Haptics.tap(); Sounds.shared.safe("tap")
                    sel = p
                    if !first, ok == nil { asking = true; Task { @MainActor in await p.ask(grip); asking = false; tick += 1 } }
                }
        } else {
            let word = first ? (open ? "ASK ALL" : "START") : "CHANGE"
            face(Self.arrow, Theme.accent, word, first ? (open ? "ONE BY ONE" : "ALL ANSWERED") : "IOS SETTINGS", Color(white: 0.6), first ? (open ? "TAP HERE" : "TO THE CAMERA") : "OPENS ›", false, false)
                .onTapGesture {
                    Haptics.tap(); Sounds.shared.safe("tap")
                    if first { go() } else if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .accessibilityAddTraits(.isButton)
        }
    }

    private func face(_ icon: [String], _ ink: Color, _ title: String, _ state: String, _ stateInk: Color, _ hint: String, _ on: Bool, _ busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                DotIcon(rows: icon, color: ink, busy: busy).frame(maxWidth: 52, maxHeight: 52)
                Spacer(minLength: 4)
                Text(state).font(Theme.dot(9)).foregroundStyle(stateInk).lineLimit(1).minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                DotText(segments: [DotSegment(text: title)], rows: 9).frame(width: CGFloat(title.count * 6 + 3) * 2.1, height: 19)
                Spacer(minLength: 0)
            }
            Text(hint).font(Theme.dot(8)).foregroundStyle(Color(white: 0.55)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .modifier(TileFrame(on: on))
        .accessibilityElement(children: .combine)
    }

    private func go() {
        guard !asking else { return }
        guard open else { onDone(); return }
        asking = true
        Task { @MainActor in
            for p in Permit.allCases where p.granted == nil { sel = p; await p.ask(grip); tick += 1 }
            asking = false
            onDone()
        }
    }
}

/// Picture made of dots. While iOS is asking, its rows light up from top to bottom.
struct DotIcon: View {
    let rows: [String]
    var color: Color
    var busy = false
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !busy)) { tl in
            Canvas { ctx, s in
                let n = rows.count, q = min(s.width, s.height) / CGFloat(max(1, n))
                let line = busy ? Int(tl.date.timeIntervalSinceReferenceDate * 14) % (n + 6) : n
                var dim = Path(), on = Path(), wait = Path()
                for (j, r) in rows.enumerated() { for (i, k) in r.enumerated() {
                    let d = k == "#" ? q * 0.78 : q * 0.4
                    let box = CGRect(x: (CGFloat(i) + 0.5) * q - d / 2, y: (CGFloat(j) + 0.5) * q - d / 2, width: d, height: d)
                    if k != "#" { dim.addEllipse(in: box) } else if j <= line { on.addEllipse(in: box) } else { wait.addEllipse(in: box) }
                } }
                ctx.fill(dim, with: .color(Theme.dimDot))
                ctx.fill(wait, with: .color(Color(white: 0.3)))
                ctx.fill(on, with: .color(color))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Capsule key of the full pages.
struct PageKey: View {
    let text: String
    var on = false
    var action: () -> Void
    var body: some View {
        Text(text).font(Theme.dot(13)).lineLimit(1).fixedSize()
            .foregroundStyle(on ? Color.black : Theme.lit)
            .padding(.horizontal, 14).frame(height: 32)
            .background(Capsule().fill(on ? Theme.lit : Color.clear))
            .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.lit.opacity(0.45), lineWidth: 1.2))
            .contentShape(Rectangle().inset(by: -7))
            .onTapGesture { Haptics.tap(); Sounds.shared.safe("tap"); action() }
            .accessibilityAddTraits(.isButton)
    }
}
