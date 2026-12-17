import AVFoundation
import CoreBluetooth
import Photos
import SwiftUI

/// Everything B•CAM may ask iOS for, why, and what was answered.
enum Permit: Int, CaseIterable, Identifiable {
    case camera, photos, location, mic, grip
    var id: Int { rawValue }

    var title: String { ["กล้อง", "รูปภาพ", "ตำแหน่ง (GPS)", "ไมโครโฟน", "Bluetooth"][rawValue] }
    var why: String {
        ["ใช้ถ่ายภาพและวิดีโอ กล้องเปิดเฉพาะหน้าถ่ายภาพ",
         "ใช้บันทึก แสดง แต่ง และลบรูปที่คุณเลือก ถ้าอนุญาตทั้งหมด แอพจะมองเห็นทุกรูปในเครื่อง หรือจะให้เฉพาะบางรูปก็ได้",
         "ใช้ใส่พิกัดลงในรูปที่ถ่าย เพื่อให้หาเจอในแผนที่ ทำงานเฉพาะตอนเปิดหน้าถ่ายภาพ คนที่ได้ไฟล์รูปอาจเห็นพิกัดนี้",
         "ใช้อัดเสียงตอนถ่ายวิดีโอเท่านั้น",
         "ใช้เชื่อมต่อกริป Retro Bar ถ้าไม่มีกริป ไม่ต้องอนุญาตก็ได้"][rawValue]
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
        case nil: return "ยังไม่ถาม"
        case false?: return "ไม่อนุญาต"
        default:
            if self == .photos, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited { return "บางรูป" }
            return "อนุญาต"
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

/// First start: says what is asked and why, then asks for everything in one go. Later the same page in Setting shows the answers.
struct PermissionPage: View {
    let grip: RetroBar
    var first = true
    var onDone: () -> Void
    @State private var tick = 0
    @State private var asking = false

    private var open: Bool { Permit.allCases.contains { $0.granted == nil } }

    var body: some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            VStack(spacing: 14) {
                HStack {
                    DotText(segments: [DotSegment(text: "PERMISSIONS")], rows: 9).frame(width: 170, height: 22)
                    Spacer()
                    if !first { key("CLOSE", false) { onDone() } }
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        if first {
                            Text("B•CAM ขอใช้สิทธิ์ต่อไปนี้ กดปุ่มด้านล่างแล้ว iOS จะถามทีละข้อ ข้อไหนไม่สะดวก กดไม่อนุญาตได้ ส่วนอื่นยังใช้ได้ปกติ")
                                .font(.system(size: 14)).foregroundStyle(Color(white: 0.75))
                        }
                        LazyVGrid(columns: [GridItem](repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: land ? 2 : 1), spacing: 10) {
                            ForEach(Permit.allCases) { p in row(p) }
                        }
                        .id(tick)
                        Text("รูป วิดีโอ และตำแหน่งอยู่ในเครื่องคุณเท่านั้น B•CAM ไม่มีส่วนที่ส่งข้อมูลออกอินเทอร์เน็ต รูปจะออกจากเครื่องเมื่อคุณกดแชร์เอง หรือถ้าคุณเปิด iCloud Photos ไว้")
                            .font(.system(size: 13)).foregroundStyle(Color(white: 0.6))
                        if !first { Text("แตะแต่ละข้อเพื่อเปิดหรือปิดในการตั้งค่า iOS").font(.system(size: 13)).foregroundStyle(Color(white: 0.6)) }
                    }
                }
                if first { key(asking ? "..." : (open ? "ASK ME NOW" : "START"), true) { go() }.frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, land ? 70 : 22).padding(.top, land ? 24 : 70).padding(.bottom, land ? 24 : 44)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in tick += 1 }
    }

    private func row(_ p: Permit) -> some View {
        let ok = p.granted
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(p.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                Spacer()
                Text(p.state).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ok == nil ? Color(white: 0.6) : (ok == true ? Color(red: 0.24, green: 1, blue: 0.48) : Theme.red))
            }
            Text(p.why).font(.system(size: 13)).foregroundStyle(Color(white: 0.65)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.07))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(white: 0.18)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !first, !asking else { return }
            Haptics.tap()
            if ok == nil { asking = true; Task { @MainActor in await p.ask(grip); asking = false; tick += 1 } }
            else if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        }
    }

    private func go() {
        guard !asking else { return }
        guard open else { onDone(); return }
        asking = true
        Task { @MainActor in
            for p in Permit.allCases { await p.ask(grip); tick += 1 }
            asking = false
            onDone()
        }
    }

    private func key(_ s: String, _ solid: Bool, _ action: @escaping () -> Void) -> some View {
        PageKey(text: s, on: solid, action: action)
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
