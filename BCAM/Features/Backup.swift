import Foundation
import Network
import Photos
import PhotosUI
import SwiftUI

// MARK: - OSMK LINK: find Safelight for Windows on the same Wi-Fi and talk to it
//
// Wire (TCP, one JSON object per line, file bytes raw after a "data" line):
//   phone → PC  {"t":"hello","device":"…"}                     PC → phone {"t":"ok","name":"…","dest":"…"}
//   phone → PC  {"t":"have","id":"…","name":"…","date":…}      PC → phone {"t":"skip"} | {"t":"send"}
//   phone → PC  {"t":"data","size":N}  + N bytes                PC → phone {"t":"done"}
//   phone → PC  {"t":"end"}

/// A Safelight for Windows that answered on the network.
struct LinkPC: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

/// Looks for Safelight for Windows (Bonjour "_osmk._tcp") while the page is open.
final class LinkFinder: ObservableObject {
    @Published private(set) var found: [LinkPC] = []
    @Published private(set) var state = "LOOKING"
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let p = NWParameters()
        p.includePeerToPeer = false
        let b = NWBrowser(for: .bonjour(type: "_osmk._tcp", domain: nil), using: p)
        b.stateUpdateHandler = { [weak self] s in
            DispatchQueue.main.async {
                switch s {
                case .ready: self?.state = "LOOKING"
                case .failed, .waiting: self?.state = "NO LOCAL NETWORK ACCESS"
                default: break
                }
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { r -> LinkPC? in
                if case let .service(name, _, _, _) = r.endpoint { return LinkPC(id: name, name: name.uppercased(), endpoint: r.endpoint) }
                return nil
            }.sorted { $0.name < $1.name }
            DispatchQueue.main.async { self?.found = list }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() { browser?.cancel(); browser = nil }

    /// Typed in by hand ("192.168.1.20" or "192.168.1.20:47820") when Bonjour is blocked on the network.
    static func manual(_ text: String) -> LinkPC? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard let host = parts.first, !host.isEmpty else { return nil }
        let port = parts.count > 1 ? UInt16(parts[1]) ?? 47820 : 47820
        guard let p = NWEndpoint.Port(rawValue: port) else { return nil }
        return LinkPC(id: text, name: "PC BY IP", endpoint: .hostPort(host: NWEndpoint.Host(String(host)), port: p))       // the IP is private: never shown
    }
}

/// One TCP line-and-bytes conversation, written as async calls.
final class LinkWire {
    private let c: NWConnection
    private var buffer = Data()
    private let q = DispatchQueue(label: "osmk.link")

    /// How this line reaches the PC: Wi-Fi, or the iPhone's own hotspot (by Wi-Fi or by the USB cable).
    var via: String {
        guard let p = c.currentPath else { return "" }
        if p.usesInterfaceType(.wifi) { return "WI-FI" }
        if p.usesInterfaceType(.wiredEthernet) { return "CABLE" }
        return "HOTSPOT / CABLE"
    }

    init(_ e: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        c = NWConnection(to: e, using: NWParameters(tls: nil, tcp: tcp))
    }

    func open() async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            var done = false
            c.stateUpdateHandler = { s in
                guard !done else { return }
                switch s {
                case .ready: done = true; k.resume()
                case .failed(let e): done = true; k.resume(throwing: e)
                case .waiting(let e): done = true; k.resume(throwing: e)
                case .cancelled: done = true; k.resume(throwing: CancellationError())
                default: break
                }
            }
            c.start(queue: q)
        }
    }

    func close() { c.cancel() }

    func send(_ d: Data) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { e in if let e { k.resume(throwing: e) } else { k.resume() } })
        }
    }

    func say(_ o: [String: Any]) async throws {
        var d = try JSONSerialization.data(withJSONObject: o)
        d.append(0x0A)
        try await send(d)
    }

    /// Exactly n raw bytes (after a line).
    func take(_ n: Int, _ got: (Int) -> Void) async throws -> Data {
        var out = Data(); out.reserveCapacity(n)
        if !buffer.isEmpty { let k = min(n, buffer.count); out.append(buffer.prefix(k)); buffer.removeFirst(k); got(k) }
        while out.count < n {
            let more: Data = try await withCheckedThrowingContinuation { k in
                c.receive(minimumIncompleteLength: 1, maximumLength: min(1 << 20, n - out.count)) { d, _, end, e in
                    if let e { k.resume(throwing: e) } else if let d, !d.isEmpty { k.resume(returning: d) } else if end { k.resume(throwing: CancellationError()) } else { k.resume(returning: Data()) }
                }
            }
            out.append(more); got(more.count)
        }
        return out
    }

    func hear() async throws -> [String: Any] {
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<i]
                buffer.removeSubrange(buffer.startIndex...i)
                return (try? JSONSerialization.jsonObject(with: line) as? [String: Any]) ?? [:]
            }
            let more: Data = try await withCheckedThrowingContinuation { k in
                c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { d, _, end, e in
                    if let e { k.resume(throwing: e) } else if let d, !d.isEmpty { k.resume(returning: d) } else if end { k.resume(throwing: CancellationError()) } else { k.resume(returning: Data()) }
                }
            }
            buffer.append(more)
        }
    }
}

// MARK: - OSMK BACKUP: the Photos library (or one album) to the PC, only what it does not have yet

@MainActor
final class BackupJob: ObservableObject {
    enum Scope: Hashable { case all, album(String), albums([String]), picked([String]) }
    @Published private(set) var running = false
    @Published private(set) var line = "READY"
    @Published private(set) var done = 0
    @Published private(set) var skipped = 0
    @Published private(set) var failed = 0
    @Published private(set) var total = 0
    @Published private(set) var current = ""
    @Published private(set) var bytes: Int64 = 0
    @Published private(set) var pcName = ""
    @Published private(set) var dest = ""
    private var stopAsked = false

    struct Album: Identifiable { let id: String; let name: String; let count: Int; let cover: PHAsset? }
    /// The whole library first (id ""), then Favorites, then the user's albums; each with how many items and a cover.
    static func albums() -> [Album] {
        let all = PHAsset.fetchAssets(with: nil)
        var out: [Album] = [Album(id: "", name: "WHOLE LIBRARY", count: all.count, cover: all.lastObject)]
        func add(_ c: PHAssetCollection, _ name: String) {
            let f = PHAsset.fetchAssets(in: c, options: nil)
            if f.count > 0 { out.append(Album(id: c.localIdentifier, name: name, count: f.count, cover: f.lastObject)) }
        }
        let fav = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil)
        fav.enumerateObjects { c, _, _ in add(c, "FAVORITES") }
        let user = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        user.enumerateObjects { c, _, _ in add(c, (c.localizedTitle ?? "ALBUM").uppercased()) }
        return out
    }

    /// How much would be sent for an album ("" = whole library): the original files' sizes, iCloud-only ones included.
    nonisolated static func size(of id: String) -> Int64 {
        let f: PHFetchResult<PHAsset>
        if id.isEmpty { f = PHAsset.fetchAssets(with: nil) }
        else if let c = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject { f = PHAsset.fetchAssets(in: c, options: nil) }
        else { return 0 }
        var t: Int64 = 0
        f.enumerateObjects { a, _, _ in
            for r in resources(a) { t += (r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0 }
        }
        return t
    }

    func stop() { stopAsked = true; line = "STOPPING" }

    func run(to pc: LinkPC, scope: Scope) {
        guard !running else { return }
        running = true; stopAsked = false
        done = 0; skipped = 0; failed = 0; total = 0; bytes = 0; current = ""
        line = "CONNECTING"
        UIApplication.shared.isIdleTimerDisabled = true           // iOS only lets the app work while it is open
        Task {
            let wire = LinkWire(pc.endpoint)
            defer { wire.close(); UIApplication.shared.isIdleTimerDisabled = false; running = false }
            do {
                try await wire.open()
                try await wire.say(["t": "hello", "device": UIDevice.current.name, "app": "OSMK"])
                let hi = try await wire.hear()
                pcName = (hi["name"] as? String ?? pc.name).uppercased()
                dest = hi["dest"] as? String ?? ""
                if dest.isEmpty { line = "PICK A FOLDER ON THE PC FIRST"; Sounds.shared.safe("no"); return }
                let assets = Self.fetch(scope)                   // (photo, the album folder it goes in on the PC)
                total = assets.count
                line = "BACKUP → " + pcName
                try await wire.say(["t": "plan", "total": total])        // the PC shows the progress too (older PCs ignore it)
                var index = 0
                for (a, folder) in assets {
                    index += 1
                    if stopAsked { break }
                    var sent = false
                    let list = Self.resources(a)
                    let base = ((list.first { $0.type == .photo || $0.type == .video }?.originalFilename ?? "IMG") as NSString).deletingPathExtension
                    for r in list {
                        if stopAsked { break }
                        let id = a.localIdentifier + "|" + String(r.type.rawValue)
                        let ext = (r.originalFilename as NSString).pathExtension
                        let name = [PHAssetResourceType.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo].contains(r.type) ? base + "_EDIT." + ext
                                 : (r.type == .pairedVideo ? base + "_LIVE." + ext : r.originalFilename)
                        current = name
                        var ask: [String: Any] = ["t": "have", "id": id, "name": name, "n": index,
                                                  "date": (a.creationDate ?? Date()).timeIntervalSince1970,
                                                  "kind": a.mediaType == .video ? "video" : "photo"]
                        if let folder { ask["album"] = folder }
                        try await wire.say(ask)
                        let answer = try await wire.hear()
                        if (answer["t"] as? String) == "skip" { continue }
                        let shown = name
                        guard let file = await Self.write(r, cloud: { p in Task { @MainActor in self.current = "☁ ICLOUD \(Int(p * 100))% • " + shown } }) else {
                            failed += 1
                            try await wire.say(["t": "data", "size": 0]); _ = try await wire.hear()
                            continue
                        }
                        defer { try? FileManager.default.removeItem(at: file) }
                        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
                        try await wire.say(["t": "data", "size": size])
                        try await Self.stream(file, wire) { n in self.bytes += Int64(n) }
                        _ = try await wire.hear()
                        sent = true
                    }
                    if sent { done += 1 } else { skipped += 1 }
                }
                try? await wire.say(["t": "end"])
                line = stopAsked ? "STOPPED" : "DONE"
                Sounds.shared.safe("save"); Feel.shared.latch()
            } catch {
                line = "LINK LOST"
                Sounds.shared.safe("no")
            }
        }
    }


    /// GET FROM PC: what Safelight put in its OUTBOX comes into Photos (album OSUMIKA).
    func receive(from pc: LinkPC) {
        guard !running else { return }
        running = true; stopAsked = false
        done = 0; skipped = 0; failed = 0; total = 0; bytes = 0; current = ""
        line = "CONNECTING"
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            let wire = LinkWire(pc.endpoint)
            defer { wire.close(); UIApplication.shared.isIdleTimerDisabled = false; running = false }
            do {
                try await wire.open()
                try await wire.say(["t": "hello", "device": UIDevice.current.name, "app": "OSMK"])
                let hi = try await wire.hear()
                pcName = (hi["name"] as? String ?? pc.name).uppercased()
                try await wire.say(["t": "inbox"])
                let list = try await wire.hear()
                let names = list["files"] as? [String] ?? []
                total = names.count
                line = names.isEmpty ? "NOTHING TO GET" : "GET ← " + pcName
                for n in names {
                    if stopAsked { break }
                    current = n
                    try await wire.say(["t": "get", "name": n])
                    let head = try await wire.hear()
                    let size = (head["size"] as? NSNumber)?.intValue ?? 0
                    guard size > 0 else { failed += 1; continue }
                    let data = try await wire.take(size) { k in self.bytes += Int64(k) }
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "_" + n)
                    try data.write(to: url)
                    let ok = await Self.toPhotos(url)
                    try? FileManager.default.removeItem(at: url)
                    if ok { done += 1; try await wire.say(["t": "got", "name": n]) } else { failed += 1 }
                }
                try? await wire.say(["t": "end"])
                if !names.isEmpty { line = stopAsked ? "STOPPED" : "DONE" }
                Sounds.shared.safe("save"); Feel.shared.latch()
            } catch {
                line = "LINK LOST"
                Sounds.shared.safe("no")
            }
        }
    }

    private static func toPhotos(_ url: URL) async -> Bool {
        let album = Self.album()
        let video = ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
        var newID: String?
        let ok: Bool = await withCheckedContinuation { k in
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: video ? .video : .photo, fileURL: url, options: nil)
                newID = req.placeholderForCreatedAsset?.localIdentifier
                if let album, let place = req.placeholderForCreatedAsset {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([place] as NSArray)
                }
            }) { ok, _ in k.resume(returning: ok) }
        }
        // a photo edited in Safelight on the PC shows in the OSUMIKA gallery too (SAFELIGHT filter), not only in Photos
        if ok, !video, let id = newID {
            GalleryStore.shared.add(ShotRecord(id: id, number: 0, date: Date(), meta: "SAFELIGHT PC", look: "EDIT", edit: true))
        }
        return ok
    }

    /// The album OSUMIKA (made the first time).
    private static func album() -> PHAssetCollection? {
        let o = PHFetchOptions(); o.predicate = NSPredicate(format: "title == %@", "OSUMIKA")
        if let a = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: o).firstObject { return a }
        var id: String?
        try? PHPhotoLibrary.shared().performChangesAndWait {
            id = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "OSUMIKA").placeholderForCreatedAssetCollection.localIdentifier
        }
        return id.flatMap { PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject }
    }

    /// What to send, oldest first, and the album folder each goes in on the PC (nil: the year/month folders).
    private static func fetch(_ s: Scope) -> [(PHAsset, String?)] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var out: [(PHAsset, String?)] = []
        func take(_ r: PHFetchResult<PHAsset>, _ folder: String?) { r.enumerateObjects { a, _, _ in out.append((a, folder)) } }
        func albumIn(_ id: String) {
            guard let c = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else { return }
            let title = c.assetCollectionSubtype == .smartAlbumFavorites ? "Favorites" : (c.localizedTitle ?? "Album")
            take(PHAsset.fetchAssets(in: c, options: o), title)
        }
        switch s {
        case .all: take(PHAsset.fetchAssets(with: o), nil)
        case .album(let id): albumIn(id)
        case .albums(let ids): ids.forEach(albumIn)
        case .picked(let ids): take(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: o), "OSMK BACKUP")
        }
        return out
    }

    /// The original files: photo, RAW pair, video, the movie half of a Live Photo, and the edited version if there is one.
    nonisolated private static func resources(_ a: PHAsset) -> [PHAssetResource] {
        let keep: Set<PHAssetResourceType> = [.photo, .alternatePhoto, .video, .pairedVideo, .fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo]
        return PHAssetResource.assetResources(for: a).filter { keep.contains($0.type) }
    }

    /// Copies one file out of Photos (downloads it from iCloud when only a small copy is on the phone).
    private static func write(_ r: PHAssetResource, cloud: @escaping (Double) -> Void = { _ in }) async -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "_" + r.originalFilename)
        let o = PHAssetResourceRequestOptions()
        o.isNetworkAccessAllowed = true                        // only on iCloud: download it to the phone first
        o.progressHandler = { p in cloud(p) }                   // called only while it comes down from iCloud
        return await withCheckedContinuation { k in
            PHAssetResourceManager.default().writeData(for: r, toFile: url, options: o) { e in k.resume(returning: e == nil ? url : nil) }
        }
    }

    private static func stream(_ url: URL, _ wire: LinkWire, _ sent: (Int) -> Void) async throws {
        guard let h = try? FileHandle(forReadingFrom: url) else { throw CancellationError() }
        defer { try? h.close() }
        while true {
            let chunk = try h.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            try await wire.send(chunk)
            sent(chunk.count)
        }
    }
}

// MARK: - page (ABOUT › BACKUP)

struct BackupPage: View {
    @ObservedObject var cam: CameraModel
    @StateObject private var finder = LinkFinder()
    @StateObject private var job = BackupJob()
    @State private var pc: LinkPC?
    @State private var scope: BackupJob.Scope = .all
    @State private var chosen: [String] = []                 // albums ticked (in the order they were ticked); empty = whole library
    @State private var albums: [BackupJob.Album] = []
    @State private var sizes: [String: Int64] = [:]
    @State private var asking = false
    @State private var ipWarn = false
    @State private var typed = UserDefaults.standard.string(forKey: "osmk.link.ip") ?? ""
    @State private var access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var picking = false
    @StateObject private var link = LinkSession()
    @State private var remote = false
    @State private var scanning = false

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    DotText(segments: [DotSegment(text: "OSMK BACKUP")], rows: 9).frame(width: 170, height: 22)
                    Spacer()
                    BackWord { if job.running { job.stop() } else { finder.stop(); cam.backupOpen = false; Haptics.tap(); Sounds.shared.safe("fold") } }
                }
                .frame(height: 32)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        note("Copies the photos and videos in Photos to Safelight for Windows on the same Wi-Fi, as the original files. Only what the PC does not have yet is sent. Keep this page open until it says DONE.")
                        if access != .authorized {
                            note("Photos: only some photos are allowed. For the whole library choose Full Access in Settings › Privacy › Photos › OSUMIKA.", red: true)
                        }
                        head("1  PC")
                        if pc != nil { linkCard }
                        if finder.found.isEmpty { note(finder.state == "LOOKING" ? "LOOKING FOR SAFELIGHT ON THIS WI-FI (OR THE IPHONE HOTSPOT)…" : finder.state, red: finder.state != "LOOKING") }
                        ForEach(finder.found) { p in choice(p.name, on: pc?.id == p.id) { pc = p } }
                        HStack(spacing: 10) {
                            if QRScanner.ready { PageKey(text: "SCAN QR") { scanning = true } }
                            PageKey(text: "BY IP") { ipWarn = true }
                            if let p = pc, !finder.found.contains(p) { Text(p.name).font(Theme.dot(12)).foregroundStyle(Theme.lit) }
                        }
                        HStack(spacing: 10) {
                            head("2  WHAT")
                            Spacer()
                            PageKey(text: "SELECT ALL", on: !chosen.isEmpty && chosen.count == albums.count - 1) {
                                chosen = albums.filter { !$0.id.isEmpty }.map(\.id); scope = .albums(chosen)
                            }
                            PageKey(text: "CLEAR") { chosen = []; scope = .all }
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: land ? 5 : 3), alignment: .leading, spacing: 16) {
                            ForEach(albums) { a in
                                albumCard(a, on: a.id.isEmpty ? chosen.isEmpty : chosen.contains(a.id), mark: chosen.firstIndex(of: a.id).map { $0 + 1 }) {
                                    if a.id.isEmpty { chosen = [] }
                                    else if let i = chosen.firstIndex(of: a.id) { chosen.remove(at: i) } else { chosen.append(a.id) }
                                    scope = chosen.isEmpty ? .all : .albums(chosen)
                                }
                            }
                        }
                        note(summary())
                        head("3  GO")
                        if job.running || job.line != "READY" {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(job.line).font(Theme.dot(14)).foregroundStyle(job.line == "LINK LOST" ? Theme.red : Theme.accent)
                                Text("\(job.done) NEW • \(job.skipped) ALREADY THERE • \(job.failed) FAILED • OF \(job.total)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.8))
                                Text(ByteCountFormatter.string(fromByteCount: job.bytes, countStyle: .file) + (job.current.isEmpty ? "" : " • " + job.current)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.6))
                                if !job.dest.isEmpty { Text("PC FOLDER: " + job.dest).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color(white: 0.6)) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if job.running {
                    PageKey(text: "STOP", on: true) { job.stop() }.frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 10) {
                        if job.line == "LINK LOST", let p = pc { PageKey(text: "RESUME", on: true) { job.run(to: p, scope: scope) } }
                        PageKey(text: "BACKUP", on: pc != nil) { if let p = pc { job.run(to: p, scope: scope) } }
                        if link.linked { PageKey(text: "REMOTE") { remote = true } }
                        PageKey(text: "SEND TO PC") { if pc != nil { picking = true } }
                        PageKey(text: "GET FROM PC") { if let p = pc { job.receive(from: p) } }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, land ? 70 : 20).padding(.top, land ? 18 : 70).padding(.bottom, land ? 22 : 44)
        }
        .background(Color(white: 0.03))
        .ignoresSafeArea()
        .onAppear {
            link.onCommand = { c in
                if c == "backup", let p = pc, !job.running { job.run(to: p, scope: scope) }
                if c == "stop" { job.stop() }
            }
            finder.start(); albums = BackupJob.albums()
            // sizes: small albums first (they finish fast), the whole library last
            let ids = albums.sorted { ($0.id.isEmpty ? Int.max : $0.count) < ($1.id.isEmpty ? Int.max : $1.count) }.map(\.id)
            Task.detached(priority: .userInitiated) {
                for id in ids {
                    let n = BackupJob.size(of: id)
                    await MainActor.run { sizes[id] = n }
                }
            }
        }
        .onDisappear { finder.stop(); link.disconnect() }
        .onChange(of: pc) { _, p in if let p { link.connect(p) } }
        .onChange(of: summary()) { _, t in link.send(["t": "pick", "text": t.components(separatedBy: " • PHOTOS ONLY").first ?? t]) }
        .onChange(of: link.phase) { _, ph in if ph == .linked { link.send(["t": "pick", "text": summary().components(separatedBy: " • PHOTOS ONLY").first ?? "" ]) } }
        .fullScreenCover(isPresented: $remote) { RemotePage(link: link) { remote = false } }
        .sheet(isPresented: $scanning) {
            QRScanner { text in
                scanning = false
                if let p = QRScanner.pc(text) { pc = p; Haptics.tap(); Sounds.shared.safe("save") }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $picking) {
            PhotoPicker { ids in
                picking = false
                if let p = pc, !ids.isEmpty { job.run(to: p, scope: .picked(ids)) }
            }
            .ignoresSafeArea()
        }
        .alert("YOUR IP ADDRESS IS PRIVATE", isPresented: $ipWarn) {
            Button("I UNDERSTAND") { asking = true }
            Button("CANCEL", role: .cancel) {}
        } message: {
            Text("It says where your PC is on your network. Don't show it, screenshot it, stream it or send it to anyone. Use it only to link your own iPhone. OSUMIKA keeps it on this phone only and shows it as PC BY IP.")
        }
        .alert("PC ADDRESS", isPresented: $asking) {
            TextField("192.168.1.20", text: $typed).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
            Button("OK") { UserDefaults.standard.set(typed, forKey: "osmk.link.ip"); pc = LinkFinder.manual(typed) }
            Button("CANCEL", role: .cancel) {}
        } message: { Text("In Safelight for Windows: SETTINGS › SHOW IP. Keep it to yourself.") }
    }

    /// The PC we talk to: linking, the code to check, linked, or lost.
    @ViewBuilder private var linkCard: some View {
        let ph = link.phase
        HStack(alignment: .center, spacing: 12) {
            Circle().fill(ph == .linked ? Color.green : (ph == .lost || ph == .pairing ? Color.orange : Color(white: 0.4))).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(link.pcName.isEmpty ? (pc?.name ?? "") : link.pcName).font(Theme.dot(13)).foregroundStyle(Theme.lit)
                Text(cardLine(ph)).font(.system(size: 10, design: .monospaced)).foregroundStyle(ph == .linked ? Color.green : Color.orange)
            }
            Spacer()
            if ph == .pairing {
                HStack(spacing: 6) {
                    ForEach(0..<link.code.count, id: \.self) { i in
                        Text(String(Array(link.code)[i])).font(Theme.dot(26)).foregroundStyle(Color.orange)
                            .frame(width: 38, height: 48).background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.06)))
                    }
                }
            }
        }
        .padding(12)
        .overlay(alignment: .bottomLeading) {
            if ph == .pairing {
                Text("ONLY ON YOUR OWN PC • NEVER SHARE THIS CODE OR SEND A SCREENSHOT OF IT")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundStyle(Color.orange)
                    .padding(.leading, 34).padding(.bottom, 4)
            }
        }
        .padding(.bottom, ph == .pairing ? 12 : 0)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(white: 0.15)))
    }

    private func cardLine(_ ph: LinkSession.Phase) -> String {
        switch ph {
        case .connecting: return "LINKING…"
        case .pairing: return "CHECK THIS CODE ON THE PC, THEN PRESS ALLOW THERE"
        case .linked: return "LINKED" + (link.via.isEmpty ? "" : " VIA " + link.via) + " • " + (link.dest.isEmpty ? "PICK A FOLDER ON THE PC" : link.dest) + (link.free > 0 ? " • " + ByteCountFormatter.string(fromByteCount: link.free, countStyle: .file) + " FREE" : "")
        case .lost: return "LINK LOST • LOOKING AGAIN…"
        case .denied: return "THE PC SAID NO"
        case .idle: return ""
        }
    }

    /// What BACKUP will do, in one line.
    private func summary() -> String {
        func gb(_ n: Int64?) -> String { n.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "COUNTING…" }
        let tail = " • PHOTOS ONLY IN ICLOUD ARE DOWNLOADED FIRST • WHAT THE PC ALREADY HAS IS SKIPPED"
        if chosen.isEmpty {
            let a = albums.first
            return "WHOLE LIBRARY • \(a?.count ?? 0) ITEMS • " + gb(sizes[""]) + " → PC FOLDERS BY YEAR/MONTH" + tail
        }
        let picked = albums.filter { chosen.contains($0.id) }
        let items = picked.reduce(0) { $0 + $1.count }
        let known = picked.allSatisfy { sizes[$0.id] != nil }
        let bytes: Int64? = known ? picked.reduce(Int64(0)) { $0 + (sizes[$1.id] ?? 0) } : nil
        return "\(picked.count) ALBUM" + (picked.count == 1 ? "" : "S") + " • \(items) ITEMS • " + gb(bytes) + " → PC FOLDER ALBUMS/<ALBUM NAME>" + tail
    }

    /// One album as a card: cover, name, items • size, and a bar for its share of the whole library.
    private func albumCard(_ a: BackupJob.Album, on: Bool, mark: Int? = nil, _ tap: @escaping () -> Void) -> some View {
        let total = Double(max(1, sizes[""] ?? 1)), mine = sizes[a.id]
        let share = a.id.isEmpty ? 1 : min(1, Double(mine ?? 0) / total)
        return VStack(alignment: .leading, spacing: 5) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay(AssetCover(asset: a.cover))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Theme.accent : Color(white: 0.18), lineWidth: on ? 2.5 : 1))
                .overlay(alignment: .topTrailing) {
                    if on {
                        ZStack {
                            Circle().fill(Theme.accent)
                            if let mark { Text("\(mark)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.black) }
                            else { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black) }
                        }
                        .frame(width: 22, height: 22).padding(6)
                    }
                }
            Text(a.name).font(Theme.dot(11)).foregroundStyle(on ? Theme.lit : Color(white: 0.75)).lineLimit(1)
            Text("\(a.count) • " + (mine.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…"))
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(Color(white: 0.55)).lineLimit(1)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(white: 0.14))
                    Capsule().fill(on ? Theme.accent : Color(white: 0.55)).frame(width: max(3, g.size.width * (mine == nil ? 0 : share)))
                }
            }
            .frame(height: 4)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tick(); Sounds.shared.safe("tap"); tap() }
    }

    private func head(_ s: String) -> some View { Text(s).font(Theme.dot(13)).foregroundStyle(Theme.lit).padding(.top, 4) }
    private func note(_ s: String, red: Bool = false) -> some View {
        Text(s).font(.system(size: 12, design: .monospaced)).foregroundStyle(red ? Theme.red : Color(white: 0.75)).fixedSize(horizontal: false, vertical: true)
    }
    private func choice(_ s: String, on: Bool, _ a: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Circle().fill(on ? Theme.accent : Color.clear).overlay(Circle().strokeBorder(Theme.lit.opacity(0.5), lineWidth: 1)).frame(width: 10, height: 10)
            Text(s).font(Theme.dot(12)).foregroundStyle(on ? Theme.lit : Color(white: 0.7)).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { Haptics.tick(); Sounds.shared.safe("tap"); a() }
    }
}

/// SEND TO PC: choose photos and videos from Photos (originals are read through PhotoKit, so the IDs are enough).
struct PhotoPicker: UIViewControllerRepresentable {
    let done: ([String]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var c = PHPickerConfiguration(photoLibrary: .shared())
        c.selectionLimit = 0
        c.selection = .ordered
        c.preferredAssetRepresentationMode = .current
        let v = PHPickerViewController(configuration: c)
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let done: ([String]) -> Void
        init(_ d: @escaping ([String]) -> Void) { done = d }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            done(results.compactMap { $0.assetIdentifier })
        }
    }
}

/// A small square picture of an asset (from iCloud too, small size).
struct AssetCover: View {
    let asset: PHAsset?
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            Color(white: 0.08)
            if let img { Image(uiImage: img).resizable().scaledToFill() }
        }
        .clipped()
        .onAppear {
            guard img == nil, let a = asset else { return }
            let o = PHImageRequestOptions()
            o.isNetworkAccessAllowed = true; o.deliveryMode = .opportunistic; o.resizeMode = .fast
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 260, height: 260), contentMode: .aspectFill, options: o) { i, _ in
                if let i { DispatchQueue.main.async { img = i } }
            }
        }
    }
}
