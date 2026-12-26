import AppKit
import AVFoundation
import CryptoKit
import ImageIO

/// Where the backup lives and what is in it (the Store part of Link.cs).
final class Store {
    static let ConfigDir: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.path
        return (base as NSString).appendingPathComponent("OSMK/Safelight")
    }()
    static var ConfigFile: String { (ConfigDir as NSString).appendingPathComponent("settings.json") }

    var Root = ""
    var Outbox: String { (Root as NSString).appendingPathComponent("OUTBOX") }
    var Edits: String { (Root as NSString).appendingPathComponent("EDITS") }

    static func Load() -> Store {
        let s = Store()
        if let d = try? Data(contentsOf: URL(fileURLWithPath: ConfigFile)), let m = try? JSONDecoder().decode([String: String].self, from: d) { s.Root = m["root"] ?? "" }
        var dir: ObjCBool = false
        if !s.Root.isEmpty && !(FileManager.default.fileExists(atPath: s.Root, isDirectory: &dir) && dir.boolValue) { s.Root = "" }
        s.LoadIndex()
        return s
    }

    func SetRoot(_ r: String) {
        Root = r
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(["root": r]) { try? d.write(to: URL(fileURLWithPath: Store.ConfigFile)) }
        LoadIndex()
    }

    // MARK: the ledger of what the iPhone already sent (ROOT/.osmk/index.txt), the same file as on the PC

    private var have: [String: String] = [:]        // id → path (relative to ROOT)
    private var taken = Set<String>()                // names a line is writing right now (LANES)
    private let gate = NSLock()
    private var IndexFile: String { (Root as NSString).appendingPathComponent(".osmk/index.txt") }
    private var HistoryFile: String { (Root as NSString).appendingPathComponent(".osmk/history.txt") }

    func LoadIndex() {
        gate.lock(); defer { gate.unlock() }
        have.removeAll()
        guard !Root.isEmpty, let t = try? String(contentsOfFile: IndexFile, encoding: .utf8) else { return }
        for l in t.split(separator: "\n") { if let tab = l.firstIndex(of: "\t") { have[String(l[..<tab])] = String(l[l.index(after: tab)...]) } }
    }

    /// Already in the folder: listed in the ledger and the file is still there.
    func Has(_ id: String) -> Bool {
        gate.lock(); defer { gate.unlock() }
        guard let rel = have[id] else { return false }
        if FileManager.default.fileExists(atPath: (Root as NSString).appendingPathComponent(rel)) { return true }
        have.removeValue(forKey: id)                    // someone deleted it: it is sent again
        return false
    }
    var Known: Int { gate.lock(); defer { gate.unlock() }; return have.count }
    func PathOf(_ id: String) -> String? { gate.lock(); defer { gate.unlock() }; return have[id].map { (Root as NSString).appendingPathComponent($0) } }

    func Remember(_ id: String, _ path: String) {
        gate.lock(); defer { gate.unlock() }
        let rel = path.hasPrefix(Root + "/") ? String(path.dropFirst(Root.count + 1)) : path
        have[id] = rel
        try? FileManager.default.createDirectory(atPath: (IndexFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        Append(IndexFile, id + "\t" + rel + "\n")
    }

    private func Append(_ file: String, _ line: String) {
        if !FileManager.default.fileExists(atPath: file) { FileManager.default.createFile(atPath: file, contents: nil) }
        if let h = FileHandle(forWritingAtPath: file) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
    }

    /// One line per backup: when, what happened. Newest first.
    func Log(_ line: String) {
        if Root.isEmpty { return }
        try? FileManager.default.createDirectory(atPath: (HistoryFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; f.locale = Locale(identifier: "en_US_POSIX")
        Append(HistoryFile, f.string(from: Date()) + "\t" + line + "\n")
    }
    func History(_ n: Int) -> [(String, String)] {
        guard !Root.isEmpty, let t = try? String(contentsOfFile: HistoryFile, encoding: .utf8) else { return [] }
        return t.split(separator: "\n").reversed().prefix(n).compactMap { l in
            guard let tab = l.firstIndex(of: "\t") else { return nil }
            return (String(l[..<tab]), String(l[l.index(after: tab)...]))
        }
    }

    /// A free name in ROOT/yyyy/yyyy-MM (or ROOT/ALBUMS/name) for a new file.
    func PlaceFor(_ name0: String, _ when: Date, _ album: String? = nil) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy"; let y = f.string(from: when); f.dateFormat = "yyyy-MM"; let ym = f.string(from: when)
        let dir: String
        if let a = album, !a.trimmingCharacters(in: .whitespaces).isEmpty { dir = (Root as NSString).appendingPathComponent("ALBUMS/" + Store.Clean(a)) }
        else { dir = (Root as NSString).appendingPathComponent(y + "/" + ym) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let name = String(name0.map { "/:\\".contains($0) ? "_" : $0 })
        var path = (dir as NSString).appendingPathComponent(name), i = 1
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        // the name is held until Release: two lines (LANES) bringing two files of one name never write into one
        gate.lock(); defer { gate.unlock() }
        while FileManager.default.fileExists(atPath: path) || taken.contains(path) { path = (dir as NSString).appendingPathComponent("\(stem)_\(i)" + (ext.isEmpty ? "" : "." + ext)); i += 1 }
        taken.insert(path)
        return path
    }
    func Release(_ path: String?) { guard let path else { return }; gate.lock(); taken.remove(path); gate.unlock() }

    /// An album's name as a folder name (Thai and other letters kept).
    static func Clean(_ s: String) -> String {
        var t = String(s.trimmingCharacters(in: .whitespaces).map { "/:\\".contains($0) ? "_" : $0 })
        while t.hasSuffix(".") || t.hasSuffix(" ") { t.removeLast() }
        return t.isEmpty ? "ALBUM" : t
    }

    func OutboxFiles() -> [String] {
        guard !Root.isEmpty, let fs = try? FileManager.default.contentsOfDirectory(atPath: Outbox) else { return [] }
        return fs.filter(Store.Media).sorted()
    }

    static let Pictures: Set<String> = [".jpg", ".jpeg", ".png", ".heic", ".heif", ".tif", ".tiff", ".dng", ".webp", ".bmp", ".avif",
                                        ".cr2", ".cr3", ".nef", ".arw", ".raf", ".rw2", ".orf"]
    static let Videos: Set<String> = [".mov", ".mp4", ".m4v"]
    static func Ext(_ f: String) -> String { let e = (f as NSString).pathExtension.lowercased(); return e.isEmpty ? "" : "." + e }
    static func Media(_ f: String) -> Bool { let e = Ext(f); return Pictures.contains(e) || Videos.contains(e) }
    static func IsVideo(_ f: String) -> Bool { Videos.contains(Ext(f)) }

    /// Every photo and video in a folder (default: the backup folder, without OUTBOX), newest first.
    func All(_ dir0: String? = nil) -> [String] {
        let dir = dir0 ?? Root
        if dir.isEmpty { return [] }
        let url = URL(fileURLWithPath: dir)
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var list: [(String, Date)] = []
        let out = Root.isEmpty ? nil : Outbox.lowercased()
        for case let u as URL in en {
            let f = u.path
            if let out, f.lowercased().hasPrefix(out) { continue }
            if f.contains("/.osmk") || f.hasSuffix(".part") || !Store.Media(f) { continue }
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            if v?.isRegularFile == false { continue }
            list.append((f, v?.contentModificationDate ?? .distantPast))
        }
        return list.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    /// Folders inside the backup folder that hold photos (for the menu), newest first.
    func Folders() -> [String] {
        if Root.isEmpty { return [] }
        var o: [String] = []
        guard let en = FileManager.default.enumerator(at: URL(fileURLWithPath: Root), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        for case let u as URL in en {
            guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if let fs = try? FileManager.default.contentsOfDirectory(atPath: u.path), fs.contains(where: Store.Media) { o.append(u.path) }
        }
        return o.sorted { $0.lowercased() > $1.lowercased() }
    }
}

/// The phone's own sounds (Sounds/sl_*.wav), switched on and off from the title bar.
enum Sound {
    private static var bank: [String: [AVAudioPlayer]] = [:]
    private static var lastStep = Date.distantPast
    private static var flag: String { (Store.ConfigDir as NSString).appendingPathComponent("mute") }
    static var On: Bool = !FileManager.default.fileExists(atPath: (Store.ConfigDir as NSString).appendingPathComponent("mute"))

    static func Toggle() {
        On = !On
        try? FileManager.default.createDirectory(atPath: Store.ConfigDir, withIntermediateDirectories: true)
        if On { try? FileManager.default.removeItem(atPath: flag) } else { FileManager.default.createFile(atPath: flag, contents: Data("1".utf8)) }
        if On { Play("tab0") }
    }

    static func Play(_ k: String) {
        if !On { return }
        if bank[k] == nil {
            let u = Res.url("Sounds/sl_" + k + ".wav") ?? Res.url("Sounds/" + k + ".wav")
            // two players each, so a quick second press still sounds
            bank[k] = u.map { u in (0..<2).compactMap { _ in try? AVAudioPlayer(contentsOf: u) } } ?? []
            bank[k]?.forEach { $0.prepareToPlay() }
        }
        guard let ps = bank[k], !ps.isEmpty else { return }
        let p = ps.first(where: { !$0.isPlaying }) ?? ps[0]
        p.currentTime = 0; p.play()
    }

    /// Slider ticks: 12 notes from left to right, not faster than the ear.
    static func Step(_ at: Double) {
        if Date().timeIntervalSince(lastStep) < 0.04 { return }
        lastStep = Date()
        Play("step\(min(max(Int(at * 11.99), 0), 11))")
    }
}

/// Small pictures for the strip and the LIBRARY: our own cache on the disk, else ImageIO's embedded preview / decode.
/// A few at a time, the newest request first (the ones on screen).
enum Thumbs {
    static let Size = 400
    static let Dir: String = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.path
        return (base as NSString).appendingPathComponent("OSMK/Safelight/thumbs")
    }()
    private static var queue: [(String, (CGImage?) -> Void)] = []
    private static var drops: [String: () -> Void] = [:]
    private static let gate = NSLock()
    private static var running = 0
    private static let most = min(max(ProcessInfo.processInfo.activeProcessorCount - 2, 2), 6)

    static func Ask(_ path: String, _ done: @escaping (CGImage?) -> Void, _ dropped: (() -> Void)? = nil) {
        var gone: [() -> Void] = []
        gate.lock()
        queue.insert((path, done), at: 0)
        drops[path] = dropped
        while queue.count > 160 { let old = queue.removeLast(); if let d = drops.removeValue(forKey: old.0) { gone.append(d) } }
        if running < most { running += 1; DispatchQueue.global(qos: .userInitiated).async(execute: Work) }
        gate.unlock()
        gone.forEach { $0() }
    }

    private static func Work() {
        while true {
            gate.lock()
            if queue.isEmpty { running -= 1; gate.unlock(); return }
            let job = queue.removeFirst(); drops.removeValue(forKey: job.0)
            gate.unlock()
            let b = autoreleasepool { Load(job.0) }
            job.1(b)
        }
    }

    private static func Load(_ p: String) -> CGImage? {
        let a = try? FileManager.default.attributesOfItem(atPath: p)
        let key = Hash(p + "|" + "\((a?[.size] as? Int) ?? 0)" + "|" + "\(((a?[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970)")
        let cached = (Dir as NSString).appendingPathComponent(key + ".jpg")
        if FileManager.default.fileExists(atPath: cached), let img = Files.read(cached) { return img }
        guard let img = Files.read(p, Size) else { return nil }
        try? FileManager.default.createDirectory(atPath: Dir, withIntermediateDirectories: true)
        Files.saveJpeg(img, cached, quality: 0.85)
        return img
    }

    private static func Hash(_ s: String) -> String { Insecure.SHA1.hash(data: Data(s.utf8)).prefix(12).map { String(format: "%02X", $0) }.joined() }
}
