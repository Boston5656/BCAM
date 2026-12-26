import Foundation
import Darwin

/// OSMK LINK server, the same as Safelight for Windows (Link.cs): the iPhone connects here (TCP 47820), found by Bonjour "_osmk._tcp".
/// One line of JSON per message; files follow their "size" line as raw bytes.
final class LinkServer: NSObject, NetServiceDelegate {
    static let Port: UInt16 = 47820
    let store: Store
    var Status: ((String) -> Void)?              // a short line for the screen
    var Arrived: ((String) -> Void)?             // a new file is in the folder
    var Progress: (() -> Void)?                  // counts below changed (the BACKUP page redraws)
    var LinkChanged: (() -> Void)?
    var Remote: (([String: Any]) -> Void)?       // a command from the linked iPhone
    /// (device, code, answer) — answer(true) lets this iPhone link.
    var AskPair: ((String, String, @escaping (Bool) -> Void) -> Void)?

    var Phone = ""
    var Busy = false
    var Total = 0, Index = 0, NewFiles = 0, Bytes: Int64 = 0, Now = "", Started = Date()
    var FileSize: Int64 = 0, FileGot: Int64 = 0
    var State = ""                               // how the last backup ended: done / paused / stopped / lost
    // LANES: one backup may come over several lines at once; they share one "job" and are counted as one backup
    // The numbers above are read by the screen on the main thread, so they are only ever changed there (Show);
    // the lines keep their own copy here, under a lock (several lines at once wrote one String and crashed the app).
    private let jobLock = NSLock()
    private var job = "", endState = "", lanes = 0
    private var jTotal = 0, jIndex = 0, jNew = 0, jBytes: Int64 = 0, jPhone = ""

    /// Hands the lines' numbers to the screen (on the main thread).
    private func Show(now: String? = nil, size: Int64? = nil, got: Int64? = nil, busy: Bool? = nil, state: String? = nil, fresh: Bool = false) {
        jobLock.lock(); let t = jTotal, i = jIndex, n = jNew, b = jBytes, ph = jPhone; jobLock.unlock()
        Ui {
            if fresh { self.Started = Date(); self.Now = ""; self.FileSize = 0; self.FileGot = 0 }
            self.Total = t; self.Index = i; self.NewFiles = n; self.Bytes = b; self.Phone = ph
            if let now { self.Now = now }
            if let size { self.FileSize = size }
            if let got { self.FileGot = got }
            if let busy { self.Busy = busy }
            if let state { self.State = state }
            self.Progress?()
        }
    }
    var Speed: Double { Busy && Bytes > 0 ? Double(Bytes) / 1048576 / max(1, Date().timeIntervalSince(Started)) : 0 }

    var Link: Session?                           // the iPhone linked right now
    var LostPhone = "", LostAt = Date.distantPast
    var PhoneSkin = (body: -1, dots: -1)
    private(set) var Paired: [String: String] = [:]   // iPhone id → name
    private let pairLock = NSLock()
    private var listenFd: Int32 = -1
    private var bonjour: NetService?
    var Running = false

    static var PairFile: String { (Store.ConfigDir as NSString).appendingPathComponent("paired.json") }
    static var MachineName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }

    init(_ s: Store) {
        store = s
        super.init()
        if let d = try? Data(contentsOf: URL(fileURLWithPath: LinkServer.PairFile)), let m = try? JSONDecoder().decode([String: String].self, from: d) { Paired = m }
    }

    func PairedList() -> [(String, String)] { pairLock.lock(); defer { pairLock.unlock() }; return Paired.sorted { $0.value < $1.value }.map { ($0.key, $0.value) } }
    private func SavePaired() {
        pairLock.lock(); let m = Paired; pairLock.unlock()
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: URL(fileURLWithPath: LinkServer.PairFile)) }
    }
    func Forget(_ id: String) {
        pairLock.lock(); Paired.removeValue(forKey: id); pairLock.unlock()
        SavePaired()
        if Link?.Id == id { Link?.Close() }
    }

    func Free() -> Int64 {
        guard !store.Root.isEmpty, let v = try? URL(fileURLWithPath: store.Root).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else { return 0 }
        return v.volumeAvailableCapacityForImportantUsage ?? 0
    }

    // MARK: starting

    func Start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        if fd < 0 { throw NSError(domain: "LINK", code: 1, userInfo: [NSLocalizedDescriptionKey: "no socket"]) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET)
        a.sin_port = LinkServer.Port.bigEndian; a.sin_addr.s_addr = in_addr_t(0)
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if ok != 0 || listen(fd, 8) != 0 { close(fd); throw NSError(domain: "LINK", code: 2, userInfo: [NSLocalizedDescriptionKey: "port \(LinkServer.Port) busy"]) }
        listenFd = fd; Running = true
        Thread.detachNewThread { [weak self] in self?.Accept() }
        let ns = NetService(domain: "local.", type: "_osmk._tcp.", name: LinkServer.MachineName, port: Int32(LinkServer.Port))
        ns.delegate = self
        ns.publish()
        bonjour = ns
    }

    private func Accept() {
        while true {
            let c = accept(listenFd, nil, nil)
            if c < 0 {
                // a phone that went away while it was knocking (ECONNABORTED) must not stop the door for the next one
                if errno == EBADF || errno == EINVAL { return }
                usleep(50_000); continue
            }
            var one: Int32 = 1
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
            // a phone that vanished (killed, out of Wi-Fi) is noticed in about 40 s instead of never
            setsockopt(c, SOL_SOCKET, SO_KEEPALIVE, &one, socklen_t(MemoryLayout<Int32>.size))
            var idle: Int32 = 20, intvl: Int32 = 5, cnt: Int32 = 4
            setsockopt(c, IPPROTO_TCP, TCP_KEEPALIVE, &idle, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(c, IPPROTO_TCP, TCP_KEEPINTVL, &intvl, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(c, IPPROTO_TCP, TCP_KEEPCNT, &cnt, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { [weak self] in self?.Serve(Conn(c)) }
        }
    }

    private func Ui(_ a: @escaping () -> Void) { DispatchQueue.main.async(execute: a) }
    private func Moved() { Ui { self.Progress?() } }

    // MARK: the LINK line: one iPhone stays connected (pairing, BACKUP NOW from the Mac)

    private func ServeLink(_ c: Conn, _ r: [String: Any]) {
        let id = r["id"] as? String ?? "", dev = r["device"] as? String ?? "IPHONE", code = r["code"] as? String ?? ""
        if let b = r["body"] as? Int, let d = r["dots"] as? Int { PhoneSkin = (b, d) }
        pairLock.lock(); let known = !id.isEmpty && Paired[id] != nil; pairLock.unlock()
        if !known {
            c.Say(["t": "pair"])
            let wait = DispatchSemaphore(value: 0)
            var ok = false
            Ui { if let ask = self.AskPair { ask(dev, code) { yes in ok = yes; wait.signal() } } else { wait.signal() } }
            if wait.wait(timeout: .now() + 90) == .timedOut { ok = false }
            if !ok { c.Say(["t": "denied"]); return }
            pairLock.lock(); Paired[id] = dev; pairLock.unlock()
            SavePaired()
        }
        let ses = Session(c, dev, id)
        // Link and the names are read by the screen: swap them on the main thread
        var old: Session?
        DispatchQueue.main.sync { old = self.Link; self.Link = ses; self.Phone = dev; self.LostPhone = "" }
        old?.Close()
        ses.Send(["t": "ok", "name": LinkServer.MachineName, "dest": store.Root, "free": Free()])
        Ui { self.LinkChanged?() }
        c.Timeout(15)                                  // the phone says "ping" every few seconds
        while let m = c.ReadLine() {
            let t = m["t"] as? String ?? ""
            if t == "ping" { ses.Send(["t": "pong"]); continue }
            if t == "bye" { break }
            Ui { self.Remote?(m) }
        }
        Ui { if self.Link === ses { self.Link = nil; self.LostPhone = dev; self.LostAt = Date(); self.LinkChanged?() } }
        c.Close()
    }

    // MARK: a backup

    private func Serve(_ c: Conn) {
        var v2 = false, inJob = false, ended = false
        var linkMode = false
        var held: String?                                  // the name this line is writing (given back however it ends)
        defer {
            if !linkMode { c.Close() }
            store.Release(held)
            if inJob && !ended {
                // this line dropped: the backup is lost only when it was the last line still open
                jobLock.lock(); lanes -= 1; let lastLine = lanes <= 0; jobLock.unlock()
                if lastLine { Lost() }
            }
        }
        while let m = c.ReadLine() {
            guard let t = m["t"] as? String else { continue }
            switch t {
            case "hello":
                if m["mode"] as? String == "link" { linkMode = true; ServeLink(c, m); return }
                let dev = m["device"] as? String ?? "IPHONE"
                Report("● LINK " + dev.uppercased())
                v2 = (m["v"] as? Int ?? 0) >= 2
                var jb = m["job"] as? String ?? ""
                if jb.isEmpty { jb = UUID().uuidString }          // an older iPhone: every line its own backup
                jobLock.lock()
                let fresh = jb != job
                if fresh { job = jb; endState = ""; lanes = 0; jTotal = 0; jIndex = 0; jNew = 0; jBytes = 0 }
                jPhone = dev; lanes += 1; inJob = true
                jobLock.unlock()
                Show(busy: true, state: "", fresh: fresh)
                c.Say(["t": "ok", "name": LinkServer.MachineName, "dest": store.Root, "v": 3])
            case "plan":
                jobLock.lock(); jTotal = m["total"] as? Int ?? 0; jobLock.unlock()
                Show()
            case "known":
                // a whole batch at once: which of these the folder already has
                let ids = (m["ids"] as? [String] ?? []).filter { store.Has($0) }
                c.Say(["t": "known", "ids": ids])
            case "have":
                guard let id = m["id"] as? String, let name = m["name"] as? String else { c.Say(["t": "skip"]); continue }
                if let n = m["n"] as? Int { jobLock.lock(); jIndex = max(jIndex, n); jobLock.unlock() }
                Show(now: name)
                let when = Date(timeIntervalSince1970: m["date"] as? Double ?? Date().timeIntervalSince1970)
                let album = m["album"] as? String
                if store.Root.isEmpty { c.Say(["t": "skip"]); continue }
                if let al = album, !al.trimmingCharacters(in: .whitespaces).isEmpty {
                    // an album goes in its own folder (ROOT/ALBUMS/name); a photo the Mac already has is copied there, not sent again
                    let key = id + "@" + al
                    if store.Has(key) { c.Say(["t": "skip"]); continue }
                    if let had = store.PathOf(id), FileManager.default.fileExists(atPath: had) {
                        let dest = store.PlaceFor(name, when, al)
                        if (try? FileManager.default.copyItem(atPath: had, toPath: dest)) != nil { store.Remember(key, dest); Ui { self.Arrived?(dest) } }
                        store.Release(dest)
                        c.Say(["t": "skip"]); continue
                    }
                } else if store.Has(id) { c.Say(["t": "skip"]); continue }
                // a file cut off last time waits as .part: a new iPhone sends only the rest
                var path = store.PlaceFor(name, when, album)
                held = path
                let part = path + ".part"
                let partHave: Int64 = v2 ? ((try? FileManager.default.attributesOfItem(atPath: part))?[.size] as? Int64 ?? 0) : 0
                c.Say(["t": "send", "from": partHave])
                guard let d = c.ReadLine() else { return }
                let size = (d["size"] as? NSNumber)?.int64Value ?? 0
                var fromAt = v2 ? ((d["from"] as? NSNumber)?.int64Value ?? 0) : 0
                if size > 0 {
                    if fromAt <= 0 || fromAt != partHave { fromAt = 0 }
                    Show(now: name, size: size, got: fromAt)
                    if fromAt == 0 { FileManager.default.createFile(atPath: part, contents: nil) }
                    guard let f = FileHandle(forWritingAtPath: part) else { return }
                    if fromAt > 0 { f.seekToEndOfFile() } else { f.truncateFile(atOffset: 0) }
                    var lastTell = Date(), fileGot = fromAt
                    let ok = c.Copy(size - fromAt) { chunk in
                        f.write(chunk)
                        fileGot += Int64(chunk.count)
                        self.jobLock.lock(); self.jBytes += Int64(chunk.count); self.jobLock.unlock()
                        if Date().timeIntervalSince(lastTell) > 0.1 { lastTell = Date(); self.Show(now: name, size: size, got: fileGot) }
                    }
                    try? f.close()
                    if !ok { return }
                    if FileManager.default.fileExists(atPath: path) { let again = store.PlaceFor(name, when, album); store.Release(path); path = again; held = again }
                    try? FileManager.default.moveItem(atPath: part, toPath: path)
                    try? FileManager.default.setAttributes([.creationDate: when, .modificationDate: when], ofItemAtPath: path)
                    store.Remember(id, path)
                    if let al = album, !al.trimmingCharacters(in: .whitespaces).isEmpty { store.Remember(id + "@" + al, path) }
                    jobLock.lock(); jNew += 1; let nf = jNew, mb = jBytes / 1048576; jobLock.unlock()
                    Show(got: size)
                    Report("↓ BACKUP \(nf) • \(mb) MB • \(name)")
                    let arrived = path
                    Ui { self.Arrived?(arrived) }
                }
                store.Release(held); held = nil
                c.Say(["t": "done"])
            case "inbox":
                c.Say(["t": "list", "files": store.OutboxFiles()])
            case "get":
                let n = ((m["name"] as? String ?? "") as NSString).lastPathComponent
                let p = (store.Outbox as NSString).appendingPathComponent(n)
                guard !n.isEmpty, let data = FileManager.default.contents(atPath: p) else { c.Say(["t": "file", "size": 0]); continue }
                c.Say(["t": "file", "size": data.count])
                c.Write(data)
                Report("↑ SENT " + n)
            case "got":
                let n = ((m["name"] as? String ?? "") as NSString).lastPathComponent
                let p = (store.Outbox as NSString).appendingPathComponent(n), sent = (store.Outbox as NSString).appendingPathComponent("SENT")
                try? FileManager.default.createDirectory(atPath: sent, withIntermediateDirectories: true)
                let q = (sent as NSString).appendingPathComponent(n)
                if FileManager.default.fileExists(atPath: p) { try? FileManager.default.removeItem(atPath: q); try? FileManager.default.moveItem(atPath: p, toPath: q) }
            case "end":
                let st = m["state"] as? String ?? "done"
                jobLock.lock(); if st != "done" { endState = st }; lanes -= 1; let lastLine = lanes <= 0; jobLock.unlock()
                ended = true
                if !lastLine { c.Close(); return }              // the other lines of this backup are still going
                jobLock.lock()
                let fin = endState.isEmpty ? "done" : endState
                if jTotal > 0 && fin == "done" { jIndex = jTotal }
                let nf = jNew, line = fin.uppercased() + " · \(jNew) NEW" + (jTotal > 0 ? " · \(jIndex) / \(jTotal)" : "") + " · " + jPhone.uppercased()
                jobLock.unlock()
                store.Log(line)
                Show(now: "", busy: false, state: fin)
                Report(nf > 0 ? "BACKUP DONE • \(nf) NEW" : "UP TO DATE")
                c.Close(); return
            default: break
            }
        }
    }

    private func Lost() {
        Report("LINK LOST")
        jobLock.lock(); let line = "LINK LOST AT \(jIndex) / \(jTotal) · \(jNew) NEW · WAITING TO GO ON"; jobLock.unlock()
        store.Log(line)
        Show(busy: false, state: "lost")
    }

    private func Report(_ s: String) { Ui { self.Status?(s) } }

    // MARK: addresses

    /// Every IPv4 address this Mac has right now, with what it is (Wi-Fi, a cable to the iPhone, LAN).
    static func Addresses() -> [(ip: String, kind: String)] {
        var o: [(String, String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let a = p {
            defer { p = a.pointee.ifa_next }
            let flags = Int32(a.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            let ip = String(cString: host), name = String(cString: a.pointee.ifa_name)
            if ip.hasPrefix("169.254.") { continue }
            let kind = ip.hasPrefix("172.20.10.") ? "IPHONE HOTSPOT" : name == "en0" ? "WI-FI" : name.hasPrefix("en") ? "LAN / CABLE" : name.uppercased()
            o.append((ip, kind))
        }
        return o
    }
    static func Address() -> String { Addresses().first?.ip ?? "—" }
    static var OnHotspot: Bool { Addresses().contains { $0.ip.hasPrefix("172.20.10.") } }
}

/// One TCP connection: lines of JSON, and raw bytes after them.
final class Conn {
    let fd: Int32
    private var buf = [UInt8](), pos = 0
    private let w = NSLock()
    init(_ fd: Int32) { self.fd = fd }

    func Timeout(_ secs: Int) {
        var tv = timeval(tv_sec: secs, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private func Fill() -> Bool {
        if pos >= buf.count { buf.removeAll(keepingCapacity: true); pos = 0 }
        var tmp = [UInt8](repeating: 0, count: 1 << 16)
        let n = tmp.withUnsafeMutableBytes { recv(fd, $0.baseAddress, 1 << 16, 0) }
        if n <= 0 { return false }
        buf.append(contentsOf: tmp[0..<n])
        return true
    }

    func ReadLine() -> [String: Any]? {
        while true {
            if let nl = buf[pos...].firstIndex(of: 10) {
                let line = Data(buf[pos..<nl]); pos = nl + 1
                if line.isEmpty { continue }
                return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? [:]
            }
            if !Fill() { return nil }
        }
    }

    /// `n` raw bytes, handed over in chunks as they come.
    func Copy(_ n0: Int64, _ got: (Data) -> Void) -> Bool {
        var n = n0
        while n > 0 {
            if pos >= buf.count && !Fill() { return false }
            let k = min(Int64(buf.count - pos), n)
            got(Data(buf[pos..<(pos + Int(k))])); pos += Int(k); n -= k
        }
        return true
    }

    func Write(_ d: Data) {
        w.lock(); defer { w.unlock() }
        d.withUnsafeBytes { b in
            var off = 0
            while off < b.count { let k = send(fd, b.baseAddress! + off, b.count - off, 0); if k <= 0 { return }; off += k }
        }
    }

    func Say(_ o: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: o) else { return }
        d.append(10); Write(d)
    }

    private var closed = false
    private let cl = NSLock()
    func Close() { cl.lock(); defer { cl.unlock() }; if closed { return }; closed = true; shutdown(fd, SHUT_RDWR); close(fd) }
}

/// The open line to the linked iPhone.
final class Session {
    let c: Conn, Device: String, Id: String
    init(_ c: Conn, _ dev: String, _ id: String) { self.c = c; Device = dev; Id = id }
    func Send(_ o: [String: Any]) { c.Say(o) }
    func SendImage(_ head: [String: Any], _ jpg: Data) {
        guard var d = try? JSONSerialization.data(withJSONObject: head) else { return }
        d.append(10); d.append(jpg); c.Write(d)
    }
    func Close() { c.Close() }
}
