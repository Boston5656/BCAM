import BackgroundTasks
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
// v3: a backup may open several lines at once (LANES); each says the same "job" in its hello and the PC
// counts them as one backup. Each line takes its own photos, so no two lines send the same file.

/// Keeps a backup going after you leave OSUMIKA. iOS 26+: a continued background task, so iOS shows its progress
/// (on the Lock Screen and in the Dynamic Island) and lets it run to the end, unless the system needs the power.
/// Older iOS: the usual short grace period (about half a minute), then it pauses and RESUME goes on from the same photo.
final class KeepGoing {
    static let shared = KeepGoing()
    private var task: AnyObject?                         // BGContinuedProcessingTask (iOS 26)
    private var grace: UIBackgroundTaskIdentifier = .invalid
    private var expire: (() -> Void)?

    func begin(_ title: String, _ subtitle: String, expire: @escaping () -> Void) {
        end(true)
        self.expire = expire
        grace = UIApplication.shared.beginBackgroundTask(withName: "OSMK BACKUP") { [weak self] in
            // the short grace ran out (no iOS 26 task): pause cleanly, RESUME goes on later
            guard let self else { return }
            if self.task == nil { self.expire?() }
            self.endGrace()
        }
        if #available(iOS 26.0, *) {
            let id = "com.boston.bcam.backup." + String(UUID().uuidString.prefix(8))
            BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
                guard let self, let t = t as? BGContinuedProcessingTask else { t.setTaskCompleted(success: false); return }
                self.task = t
                t.progress.totalUnitCount = 1
                t.expirationHandler = { [weak self] in DispatchQueue.main.async { self?.expire?(); self?.end(false) } }
            }
            let r = BGContinuedProcessingTaskRequest(identifier: id, title: title, subtitle: subtitle)
            r.strategy = .fail                                   // start now, while the app is open, or not at all
            try? BGTaskScheduler.shared.submit(r)
        }
    }

    func update(_ done: Int, _ total: Int, _ subtitle: String) {
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.progress.totalUnitCount = Int64(max(1, total))
            t.progress.completedUnitCount = Int64(min(done, max(1, total)))
            t.updateTitle(t.title, subtitle: subtitle)
        }
    }

    func end(_ ok: Bool) {
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.progress.completedUnitCount = t.progress.totalUnitCount
            t.setTaskCompleted(success: ok)
        }
        task = nil; expire = nil
        endGrace()
    }

    private func endGrace() {
        if grace != .invalid { UIApplication.shared.endBackgroundTask(grace); grace = .invalid }
    }
}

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
    @Published private(set) var paused = false              // PAUSE pressed: RESUME goes on from the same photo
    @Published private(set) var line = "READY"
    @Published private(set) var done = 0
    @Published private(set) var skipped = 0
    @Published private(set) var failed = 0
    @Published private(set) var total = 0
    @Published private(set) var index = 0                   // how far through the list (sent + already there)
    @Published private(set) var current = ""
    @Published private(set) var currentID: String?          // the photo going over now (for the big picture)
    @Published private(set) var fileFrac = 0.0              // how much of that file is over
    @Published private(set) var fileSize: Int64 = 0
    @Published private(set) var recent: [String] = []        // the last photos sent, newest last (the film strip)
    @Published private(set) var bytes: Int64 = 0
    @Published private(set) var speed = 0.0                  // bytes a second, smoothed
    @Published private(set) var pcName = ""
    @Published private(set) var dest = ""
    @Published private(set) var via = ""
    private var stopAsked = false, pauseAsked = false
    private var last: (LinkPC, Scope)?
    private var tick = (Date(), Int64(0))

    /// Left over from last time (paused or the link was lost): RESUME is offered when the page opens.
    static var unfinished: Bool { UserDefaults.standard.bool(forKey: "osmk.backup.unfinished") }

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

    func stop() { stopAsked = true; pauseAsked = false; line = "STOPPING" }
    func pause() { guard running else { return }; stopAsked = true; pauseAsked = true; line = "PAUSING" }
    /// Goes on where it stopped: the PC says what it already has, so those are passed over at once.
    func resume(_ pc: LinkPC?, _ scope: Scope) {
        if let l = last { run(to: l.0, scope: l.1) } else if let pc { run(to: pc, scope: scope) }
    }

    private func count(_ n: Int64) {
        bytes += n
        let now = Date(), dt = now.timeIntervalSince(tick.0)
        if dt >= 0.7 {
            let v = Double(bytes - tick.1) / dt
            speed = speed == 0 ? v : speed * 0.6 + v * 0.4
            tick = (now, bytes)
        }
    }
    /// Seconds left at this speed (nil while it is not known).
    var secondsLeft: Double? {
        guard running, speed > 1, total > 0, index > 0, bytes > 0 else { return nil }
        let per = Double(bytes) / Double(max(1, index))              // on average, per photo looked at
        return Double(total - index) * per / speed
    }

    // MARK: lanes: several files go over at once, each on its own line to the PC

    /// LANES: 0 = AUTO (starts with 2, adds one while the speed still climbs, up to 6; gives one back when a line drops).
    static let LaneChoices = [0, 1, 2, 4, 6]
    @Published var lanesPick: Int = UserDefaults.standard.object(forKey: "osmk.backup.lanes") as? Int ?? 0 {
        didSet { UserDefaults.standard.set(lanesPick, forKey: "osmk.backup.lanes") }
    }
    @Published private(set) var lanesNow = 0               // lines open right now
    private var items: [(PHAsset, String?)] = []            // what to send, oldest first
    private var nextAt = 0                                   // the next chunk starts here
    private var requeued: [Range<Int>] = []                  // chunks a dropped line did not finish
    private var finished = Set<Int>()                        // the photos (by place in the list) that are over or skipped
    private var lanesAlive = 0, lanesStarted = 0, lanesLost = 0, laneCap = 6, showLane = -1
    private var fatal = ""                                   // why the whole backup cannot go on (no folder on the PC)
    private static let chunkSize = 40

    func run(to pc: LinkPC, scope: Scope) {
        guard !running else { return }
        running = true; paused = false; stopAsked = false; pauseAsked = false
        last = (pc, scope)
        done = 0; skipped = 0; failed = 0; total = 0; index = 0; bytes = 0; speed = 0; current = ""; currentID = nil; fileFrac = 0
        tick = (Date(), 0)
        line = "CONNECTING"
        UserDefaults.standard.set(true, forKey: "osmk.backup.unfinished")
        UIApplication.shared.isIdleTimerDisabled = true           // while open, the screen stays on
        // leaving the app: iOS 26 keeps the backup going (its progress shows outside the app); before that, it pauses
        KeepGoing.shared.begin("OSMK BACKUP", "TO " + pc.name.uppercased()) { [weak self] in self?.pause() }
        items = Self.fetch(scope)                                  // (photo, the album folder it goes in on the PC)
        total = items.count
        nextAt = 0; requeued = []; finished = []
        lanesAlive = 0; lanesStarted = 0; lanesLost = 0; lanesNow = 0; showLane = -1; fatal = ""
        let pick = lanesPick
        laneCap = pick == 0 ? 6 : pick
        let job = UUID().uuidString
        Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false; running = false; lanesNow = 0; KeepGoing.shared.end(!self.stopAsked || self.pauseAsked) }
            let first = pick == 0 ? 2 : pick
            for _ in 0..<first { startLane(pc, job) }
            if pick == 0 { Task { await self.autoLanes(pc, job) } }
            while lanesAlive > 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
            finish()
        }
    }

    private func startLane(_ pc: LinkPC, _ job: String) {
        let id = lanesStarted
        lanesStarted += 1; lanesAlive += 1; lanesNow = lanesAlive
        Task {
            await lane(id, pc, job)
            lanesAlive -= 1; lanesNow = lanesAlive
        }
    }

    /// AUTO: every few seconds, one more line while that still makes it faster (and there is work left for it).
    private func autoLanes(_ pc: LinkPC, _ job: String) async {
        var best = 0.0
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        while running && !stopAsked {
            let s = speed
            let left = nextAt < items.count || !requeued.isEmpty
            if !left || lanesAlive == 0 { return }
            if lanesAlive >= laneCap { best = max(best, s); try? await Task.sleep(nanoseconds: 6_000_000_000); continue }
            if best == 0 || s > best * 1.1 {
                best = max(best, s)
                startLane(pc, job)
            } else {
                laneCap = lanesAlive                                  // one more did not help: stay at this many
            }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        }
    }

    /// The next chunk of photos for a line (a dropped line's chunk first).
    private func takeChunk() -> Range<Int>? {
        if let r = requeued.popLast() { return r }
        guard nextAt < items.count else { return nil }
        let r = nextAt..<min(items.count, nextAt + Self.chunkSize)
        nextAt = r.upperBound
        return r
    }

    /// One line to the PC: takes chunks until there are none, tries again on its own when the Wi-Fi drops.
    private func lane(_ id: Int, _ pc: LinkPC, _ job: String) async {
        var tries = 0
        while !stopAsked {
            let wire = LinkWire(pc.endpoint)
            var held: Range<Int>?
            do {
                try await wire.open()
                if via.isEmpty { via = wire.via }
                try await wire.say(["t": "hello", "device": UIDevice.current.name, "app": "OSMK", "v": 3, "job": job, "lane": id])
                let hi = try await wire.hear()
                pcName = (hi["name"] as? String ?? pc.name).uppercased()
                dest = hi["dest"] as? String ?? ""
                let v2 = (hi["v"] as? Int ?? 1) >= 2                       // the PC answers in batches and keeps half-sent files
                if dest.isEmpty { fatal = "PICK A FOLDER ON THE PC FIRST"; stopAsked = true; wire.close(); return }
                // an older Safelight takes one line only: the others step back
                if (hi["v"] as? Int ?? 1) < 3 && id > 0 { laneCap = 1; wire.close(); return }
                if line == "CONNECTING" || line.hasPrefix("LINK LOST") { line = "BACKUP → " + pcName }
                tries = 0
                try await wire.say(["t": "plan", "total": total])
                while !stopAsked, let r = takeChunk() {
                    held = r
                    try await chunk(r, wire, v2, id)
                    held = nil
                }
                if let r = held { requeued.append(r) }
                try? await wire.say(["t": "end", "state": stopAsked ? (pauseAsked ? "paused" : "stopped") : "done"])
                wire.close()
                return
            } catch {
                wire.close()
                if let r = held { requeued.append(r) }
                tries += 1
                // AUTO: while other lines still run, a dropped one is given back (fewer lines on a weak Wi-Fi)
                if lanesPick == 0 && lanesAlive > 1 { laneCap = max(1, lanesAlive - 1); return }
                if stopAsked || tries > 30 { lanesLost += 1; return }
                line = "LINK LOST • TRYING AGAIN"
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    /// One chunk of photos on one line: ask once what the PC has, then send the rest file by file.
    private func chunk(_ r: Range<Int>, _ wire: LinkWire, _ v2: Bool, _ laneID: Int) async throws {
        let part = Array(items[r])
        let lists = part.map { Self.resources($0.0) }
        var have = Set<String>()
        if v2 {
            var ids: [String] = []
            for ((a, folder), list) in zip(part, lists) where folder == nil { for res in list { ids.append(a.localIdentifier + "|" + String(res.type.rawValue)) } }
            if !ids.isEmpty {
                try await wire.say(["t": "known", "ids": ids])
                let k = try await wire.hear()
                have = Set(k["ids"] as? [String] ?? [])
            }
        }
        for (j, ((a, folder), list)) in zip(part, lists).enumerated() {
            let pos = r.lowerBound + j, n = pos + 1
            if finished.contains(pos) { continue }
            if stopAsked { return }
            var sent = false
            let base = ((list.first { $0.type == .photo || $0.type == .video }?.originalFilename ?? "IMG") as NSString).deletingPathExtension
            for res in list {
                if stopAsked { return }
                let id = a.localIdentifier + "|" + String(res.type.rawValue)
                if have.contains(id) { continue }
                let ext = (res.originalFilename as NSString).pathExtension
                let name = [PHAssetResourceType.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo].contains(res.type) ? base + "_EDIT." + ext
                         : (res.type == .pairedVideo ? base + "_LIVE." + ext : res.originalFilename)
                var ask: [String: Any] = ["t": "have", "id": id, "name": name, "n": n,
                                          "date": (a.creationDate ?? Date()).timeIntervalSince1970,
                                          "kind": a.mediaType == .video ? "video" : "photo"]
                if let folder { ask["album"] = folder }
                try await wire.say(ask)
                let answer = try await wire.hear()
                if (answer["t"] as? String) == "skip" { continue }
                // the big picture follows the line that started a file last
                showLane = laneID; current = name; currentID = a.localIdentifier; fileFrac = 0
                let shown = name
                guard let file = await Self.write(res, cloud: { p in Task { @MainActor in if self.showLane == laneID { self.current = "☁ ICLOUD \(Int(p * 100))% • " + shown } } }) else {
                    failed += 1
                    try await wire.say(["t": "data", "size": 0]); _ = try await wire.hear()
                    continue
                }
                defer { try? FileManager.default.removeItem(at: file) }
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
                // a file cut off last time: the PC kept what came, so only the rest goes over
                let have0 = (answer["from"] as? NSNumber)?.int64Value ?? 0
                let from = v2 && have0 > 0 && have0 < size ? have0 : 0
                if showLane == laneID { fileSize = size; current = name }
                try await wire.say(["t": "data", "size": size, "from": from])
                var got = from
                try await Self.stream(file, wire, from: from) { k in
                    self.count(Int64(k)); got += Int64(k)
                    if self.showLane == laneID { self.fileFrac = size > 0 ? Double(got) / Double(size) : 1 }
                }
                _ = try await wire.hear()
                sent = true
            }
            finished.insert(pos)
            index = finished.count
            KeepGoing.shared.update(index, total, "\(index) / \(total) • \(done + (sent ? 1 : 0)) NEW → " + pcName)
            if sent { done += 1; recent.append(a.localIdentifier); if recent.count > 12 { recent.removeFirst() } } else { skipped += 1 }
        }
    }

    /// Every line has ended: say how it went.
    private func finish() {
        currentID = nil
        if !fatal.isEmpty { line = fatal; Sounds.shared.safe("no"); return }
        if !stopAsked && lanesLost > 0 && (nextAt < items.count || !requeued.isEmpty || finished.count < items.count) {
            line = "LINK LOST"; Sounds.shared.safe("no"); return
        }
        if stopAsked {
            line = pauseAsked ? "PAUSED" : "STOPPED"; paused = pauseAsked
            if !pauseAsked { UserDefaults.standard.set(false, forKey: "osmk.backup.unfinished") }
        } else {
            index = total
            line = "DONE"; UserDefaults.standard.set(false, forKey: "osmk.backup.unfinished")
            let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "dd MMM HH:mm"
            UserDefaults.standard.set(df.string(from: Date()).uppercased() + " · \(done) NEW", forKey: "osmk.backup.last")
        }
        Sounds.shared.safe("save"); Feel.shared.latch()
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

    private static func stream(_ url: URL, _ wire: LinkWire, from: Int64 = 0, _ sent: (Int) -> Void) async throws {
        guard let h = try? FileHandle(forReadingFrom: url) else { throw CancellationError() }
        defer { try? h.close() }
        if from > 0 { try h.seek(toOffset: UInt64(from)) }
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
            let sx: CGFloat = land ? 60 : 14, top: CGFloat = land ? 14 : 58, bottom: CGFloat = land ? 16 : 34
            VStack(spacing: 12) {
                topBar(land)
                if link.phase == .pairing { linkCard.frame(maxWidth: .infinity, alignment: .leading).glassCard(18) }
                if land {
                    HStack(alignment: .top, spacing: 14) {
                        whatCard(cols: 3).frame(width: (g.size.width - sx * 2) * 0.37)
                        nowCard.frame(width: (g.size.width - sx * 2) * 0.21)
                        countCard
                    }
                    .frame(maxHeight: .infinity)
                    stripCard.frame(height: min(170, g.size.height * 0.27))
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 12) {
                            countCard
                            HStack(alignment: .top, spacing: 12) { nowCard.frame(height: 250) }
                            stripCard.frame(height: 150)
                            whatCard(cols: 3).frame(height: 520)
                        }
                    }
                }
            }
            .padding(.horizontal, sx).padding(.top, top).padding(.bottom, bottom)
        }
        .background(BodyBackground())
        .ignoresSafeArea()
        .onAppear {
            link.onCommand = { c in
                if c == "backup", let p = pc, !job.running { job.run(to: p, scope: scope) }
                if c == "stop" { job.stop() }
                if c == "pause" { job.pause() }
                if c == "resume", !job.running { job.resume(pc, scope) }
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
        } message: { Text("In BEWARE SAFELIGHT for Windows: SETTINGS › SHOW IP. Keep it to yourself.") }
    }

    // MARK: tablet layout: the link on top, what / now / count in a row, the film strip below

    private func topBar(_ land: Bool) -> some View {
        HStack(spacing: 12) {
            DotText(segments: [DotSegment(text: "OSMK BACKUP")], rows: 9).frame(width: 150, height: 20)
                .padding(.horizontal, 18).frame(height: 40).glassCard(20)
            HStack(spacing: 10) {
                Circle().fill(link.phase == .linked || job.running ? Color.green : (pc == nil ? Color(white: 0.35) : Color.orange)).frame(width: 9, height: 9)
                    .shadow(color: (link.phase == .linked || job.running ? Color.green : Color.orange).opacity(0.7), radius: 4)
                if let p = pc {
                    Text(link.pcName.isEmpty ? p.name : link.pcName).font(Theme.dot(12)).foregroundStyle(Theme.lit).lineLimit(1)
                    Text(linkLine()).font(Theme.dot(10)).foregroundStyle(Theme.accent).lineLimit(1)
                } else if finder.found.isEmpty {
                    Text(finder.state == "LOOKING" ? "LOOKING FOR BEWARE SAFELIGHT ON THIS WI-FI…" : finder.state).font(Theme.dot(10)).foregroundStyle(finder.state == "LOOKING" ? Color(white: 0.6) : Theme.red).lineLimit(1)
                }
                ForEach(finder.found.filter { $0.id != pc?.id }) { p in PageKey(text: p.name) { pc = p } }
                Spacer(minLength: 6)
                if QRScanner.ready { PageKey(text: "SCAN QR") { scanning = true } }
                PageKey(text: "BY IP") { ipWarn = true }
                if link.linked { PageKey(text: "REMOTE") { remote = true } }
            }
            .padding(.horizontal, 16).frame(height: 40).glassCard(20)
            BackWord { if job.running { job.stop() } else { finder.stop(); cam.backupOpen = false; Haptics.tap(); Sounds.shared.safe("fold") } }
                .padding(.horizontal, 14).frame(height: 40).glassCard(20)
        }
    }

    private func linkLine() -> String {
        var parts: [String] = []
        let v = job.via.isEmpty ? link.via : job.via
        if !v.isEmpty { parts.append(v) }
        if job.running, job.speed > 0 { parts.append(String(format: "%.1f MB/S", job.speed / 1_048_576)) }
        if link.free > 0 { parts.append(ByteCountFormatter.string(fromByteCount: link.free, countStyle: .file) + " FREE") }
        if parts.isEmpty { parts.append(cardLine(link.phase)) }
        return parts.joined(separator: " · ")
    }

    private func whatCard(cols: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("WHAT").font(Theme.dot(10)).foregroundStyle(Color(white: 0.55))
                Spacer()
                Text("SELECT ALL").font(Theme.dot(10)).foregroundStyle(Theme.accent)
                    .onTapGesture { Haptics.tick(); chosen = albums.filter { !$0.id.isEmpty }.map(\.id); scope = .albums(chosen) }
                Text("·").font(Theme.dot(10)).foregroundStyle(Color(white: 0.4))
                Text("CLEAR").font(Theme.dot(10)).foregroundStyle(Theme.accent)
                    .onTapGesture { Haptics.tick(); chosen = []; scope = .all }
            }
            if access != .authorized {
                Text("ONLY SOME PHOTOS ARE ALLOWED • SETTINGS › PRIVACY › PHOTOS › OSUMIKA › FULL ACCESS").font(Theme.dot(9)).foregroundStyle(Theme.red)
            }
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: cols), alignment: .leading, spacing: 14) {
                    ForEach(albums) { a in
                        albumCard(a, on: a.id.isEmpty ? chosen.isEmpty : chosen.contains(a.id), mark: chosen.firstIndex(of: a.id).map { $0 + 1 }) {
                            if a.id.isEmpty { chosen = [] }
                            else if let i = chosen.firstIndex(of: a.id) { chosen.remove(at: i) } else { chosen.append(a.id) }
                            scope = chosen.isEmpty ? .all : .albums(chosen)
                        }
                    }
                }
            }
            Text(summary()).font(Theme.dot(8)).foregroundStyle(Color(white: 0.5)).lineLimit(2)
        }
        .padding(16).frame(maxHeight: .infinity, alignment: .top).glassCard(18)
    }

    private var nowCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NOW").font(Theme.dot(10)).foregroundStyle(Color(white: 0.55))
                Spacer()
                Circle().fill(job.running ? Theme.accent : Color(white: 0.3)).frame(width: 7, height: 7)
            }
            let id = job.currentID ?? job.recent.last ?? albums.first?.cover?.localIdentifier
            Group {
                if let id { AssetThumb(id: id, size: 700) } else { Color(white: 0.06) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .id(id ?? "")
            Text(job.current.isEmpty ? "—" : job.current.uppercased()).font(Theme.dot(12)).foregroundStyle(Theme.accent).lineLimit(1)
            Text(job.fileSize > 0 ? ByteCountFormatter.string(fromByteCount: job.fileSize, countStyle: .file) : " ").font(Theme.dot(9)).foregroundStyle(Color(white: 0.55))
            DotsBar(frac: job.fileFrac, tint: Theme.accent).frame(height: 6)
        }
        .padding(14).frame(maxHeight: .infinity).glassCard(18)
    }

    private var countCard: some View {
        let frac = job.total > 0 ? Double(job.index) / Double(job.total) : 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(job.line).font(Theme.dot(10)).foregroundStyle(job.line.hasPrefix("LINK LOST") ? Theme.red : Color(white: 0.6)).lineLimit(1)
                Spacer()
                if job.skipped > 0 { Text("PC HAS \(job.skipped.formatted()) · SKIPPED").font(Theme.dot(9)).foregroundStyle(Color(white: 0.55)) }
            }
            Text(job.index.formatted()).font(Theme.dot(54)).foregroundStyle(Theme.accent).lineLimit(1).minimumScaleFactor(0.5)
            HStack(alignment: .firstTextBaseline) {
                Text("/ " + (job.total > 0 ? job.total.formatted() : "—")).font(Theme.dot(18)).foregroundStyle(Color(white: 0.6))
                Spacer()
                Text("\(Int(frac * 100)) %").font(Theme.dot(18)).foregroundStyle(Theme.accent)
            }
            DotsBar(frac: frac, tint: job.line == "DONE" ? Color.green : Theme.accent).frame(height: 8)
            HStack {
                Text(job.speed > 0 ? String(format: "%.1f MB/S", job.speed / 1_048_576) + (job.lanesNow > 1 ? " · \(job.lanesNow) LANES" : "") : "\(job.done.formatted()) NEW").font(Theme.dot(11)).foregroundStyle(Theme.lit)
                Spacer()
                Text(leftText()).font(Theme.dot(11)).foregroundStyle(Theme.lit)
            }
            Spacer(minLength: 4)
            HStack(spacing: 10) {
                if job.running {
                    BigKey(text: "PAUSE", on: true, icon: "pause.fill") { job.pause() }
                    BigKey(text: "STOP") { job.stop() }
                } else if job.paused || job.line.hasPrefix("LINK LOST") || (job.line == "READY" && BackupJob.unfinished) {
                    BigKey(text: "RESUME", on: pc != nil, icon: "play.fill") { job.resume(pc, scope) }
                    BigKey(text: "BACKUP") { if let p = pc { job.run(to: p, scope: scope) } }
                } else {
                    BigKey(text: "BACKUP", on: pc != nil, icon: "arrow.up") { if let p = pc { job.run(to: p, scope: scope) } }
                }
            }
            HStack(spacing: 10) {
                BigKey(text: "SEND TO PC", small: true) { if pc != nil { picking = true } }
                BigKey(text: "GET FROM PC", small: true) { if let p = pc { job.receive(from: p) } }
            }
            lanesRow
        }
        .padding(16).frame(maxHeight: .infinity).glassCard(18)
    }

    /// LANES: how many files go over at once. AUTO finds the most this Wi-Fi takes; the choice is kept for next time.
    private var lanesRow: some View {
        HStack(spacing: 6) {
            Text("LANES").font(Theme.dot(10)).foregroundStyle(Color(white: 0.55))
            ForEach(BackupJob.LaneChoices, id: \.self) { v in
                let on = job.lanesPick == v
                Text(v == 0 ? "AUTO" : "\(v)").font(Theme.dot(10)).lineLimit(1).fixedSize()
                    .foregroundStyle(on ? Color.black : Theme.lit)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(Capsule().fill(on ? Theme.accent : Color.clear))
                    .overlay(Capsule().strokeBorder(on ? Color.clear : Theme.lit.opacity(0.4), lineWidth: 1))
                    .contentShape(Rectangle())
                    .onTapGesture { Haptics.tick(); Sounds.shared.safe("tap"); job.lanesPick = v }
                    .accessibilityAddTraits(.isButton)
            }
            Spacer(minLength: 0)
            if job.running && job.lanesNow > 0 { Text("\(job.lanesNow) OPEN").font(Theme.dot(9)).foregroundStyle(Theme.accent).lineLimit(1) }
        }
    }

    private func leftText() -> String {
        guard let s = job.secondsLeft else { return job.failed > 0 ? "\(job.failed) FAILED" : (job.dest.isEmpty ? "" : "→ PC FOLDER") }
        if s < 90 { return "ABOUT \(max(1, Int(s))) SEC LEFT" }
        if s < 5400 { return "ABOUT \(Int(s / 60)) MIN LEFT" }
        return String(format: "ABOUT %.1f HR LEFT", s / 3600)
    }

    private var stripCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("IPHONE → PC").font(Theme.dot(10)).foregroundStyle(Color(white: 0.55))
                Spacer()
                Text(UserDefaults.standard.string(forKey: "osmk.backup.last").map { "LAST BACKUP " + $0 + " · " } ?? "" ).font(Theme.dot(9)).foregroundStyle(Color(white: 0.5))
                Text("STOPPED? IT GOES ON FROM THE SAME PHOTO").font(Theme.dot(9)).foregroundStyle(Theme.accent)
            }
            GeometryReader { g in
                let h = g.size.height, w = h * 1.1
                HStack(spacing: 10) {
                    if job.recent.isEmpty {
                        Text("THE PHOTOS GOING OVER SHOW HERE").font(Theme.dot(10)).foregroundStyle(Color(white: 0.4))
                    }
                    ForEach(Array(job.recent.suffix(max(1, Int(g.size.width / (w + 10))))).reversed(), id: \.self) { id in
                        AssetThumb(id: id, size: 300)
                            .frame(width: w, height: h)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay { if id == job.recent.last { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2).padding(-3) } }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14).glassCard(18)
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

/// A dark glass card, as the camera's displays: black border and the hard white lip under it.
extension View {
    func glassCard(_ r: CGFloat) -> some View {
        self.background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color(white: 0.012)))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(Color.white.opacity(0.6)).offset(y: 1.5))
    }
}

/// A row of LED dots, lit up to `frac`.
struct DotsBar: View {
    var frac: Double
    var tint: Color
    var body: some View {
        Canvas { ctx, size in
            let r = max(1, size.height / 2 - 0.5), step = r * 3.2, n = max(1, Int(size.width / step))
            let lit = Int((Double(n) * min(1, max(0, frac))).rounded())
            for i in 0..<n {
                let rect = CGRect(x: CGFloat(i) * step + (step - r * 2) / 2, y: size.height / 2 - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(i < lit ? tint : Color(white: 0.16)))
            }
        }
    }
}

/// A big round key on the BACKUP page.
struct BigKey: View {
    let text: String
    var on = false
    var icon: String? = nil
    var small = false
    var action: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            if let icon { Image(systemName: icon).font(.system(size: small ? 11 : 15, weight: .heavy)) }
            Text(text).font(Theme.dot(small ? 11 : 14)).lineLimit(1)
        }
        .foregroundStyle(on ? Color.black : Theme.accent)
        .frame(maxWidth: .infinity).frame(height: small ? 34 : 50)
        .background(Capsule().fill(on ? Theme.accent : Color(white: 0.012)))
        .overlay(Capsule().strokeBorder(Color.black.opacity(0.7), lineWidth: 1))
        .background(Capsule().fill(Color.white.opacity(0.6)).offset(y: 1.5))
        .contentShape(Capsule())
        .onTapGesture { Haptics.tap(); Sounds.shared.safe("tap"); action() }
        .accessibilityAddTraits(.isButton)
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
