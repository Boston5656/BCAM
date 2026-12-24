import SwiftUI
import AVKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// CAMERA mode is landscape only; PHONE mode may also stand upright.
    static var mask: UIInterfaceOrientationMask = UserDefaults.standard.string(forKey: "bcam.ui") == "PHONE" ? [.portrait, .landscapeRight] : .landscapeRight

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Remember the last Objective-C exception so the next launch can show what went wrong.
        NSSetUncaughtExceptionHandler { e in
            let msg = "\(e.name.rawValue): \(e.reason ?? "")\n" + e.callStackSymbols.prefix(6).joined(separator: "\n")
            UserDefaults.standard.set(msg, forKey: "bcam.crash")
            UserDefaults.standard.synchronize()
        }
        return true
    }

    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }
}

@main
struct BCAMApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct RootView: View {
    @StateObject private var cam = CameraModel()
    @StateObject private var grip = RetroBar()
    @State private var sound = CameraSound()
    @State private var asking = !Permit.asked && !Mac.on      // first start: what we need and why, before anything runs (not on a Mac: no camera)
    @State private var showSplash = true
    @Environment(\.scenePhase) private var phase
    @State private var crash = UserDefaults.standard.string(forKey: "bcam.crash")

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Group {
                if cam.restClosed { Color.black }                  // the case is shut: nothing is drawn behind it
                else if let e = cam.edit { EditScreen(m: e).id(ObjectIdentifier(e)) }
                else if Mac.on { MacHome(cam: cam) }                // Safelight for Mac: no camera, straight to editing
                else if cam.uiMode == "PHONE" { PhoneScreen(cam: cam) } else { CameraScreen(cam: cam, grip: grip) }
            }
                .id(cam.skinTick)                     // rebuild with the new body / dot colours
                .opacity(showSplash ? 0 : 1)
            if cam.restShown { RestScreen(cam: cam).transition(.identity).zIndex(3) }
            if cam.screenFlashOn { Color.white.ignoresSafeArea().allowsHitTesting(false) }
            if let j = cam.export { ExportPage(cam: cam, job: j).transition(.opacity).zIndex(4) }
            if cam.testOpen { LensTestPage(cam: cam).zIndex(5) }
            if cam.backupOpen { BackupPage(cam: cam).zIndex(5) }
            if cam.widgetOpen { WidgetPhotoPage(cam: cam).zIndex(5) }
            if cam.permsOpen { PermissionPage(grip: grip, first: false) { cam.permsOpen = false; Sounds.shared.safe("fold") }.zIndex(5) }
            if asking {
                PermissionPage(grip: grip) {
                    Permit.asked = true
                    withAnimation(.easeOut(duration: 0.3)) { asking = false }
                    begin()
                }
                .transition(.opacity).zIndex(6)
            }
            if showSplash {
                SplashView {
                    guard showSplash else { return }
                    withAnimation(.easeOut(duration: 0.45)) { showSplash = false }
                }
                .transition(.opacity).zIndex(7)
            }
            if let c = crash, !showSplash {
                VStack(alignment: .leading, spacing: 6) {
                    Text("LAST CRASH — TAP TO CLOSE").bold()
                    Text(c).textSelection(.enabled)
                }
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white)
                .padding(12)
                .frame(maxWidth: 520, alignment: .leading)
                .background(Color.red.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onTapGesture { UserDefaults.standard.removeObject(forKey: "bcam.crash"); crash = nil }
                .zIndex(8)
            }
        }
        // Volume buttons / Camera Control (and the grip shutter, which sends volume keys)
        .onCameraCaptureEvent { event in
            if event.phase == .ended { cam.shoot() }
        }
        .onChange(of: showSplash || asking, initial: true) { _, v in IslandTouch.blocked = v }
        .onOpenURL { url in cam.importLUTs([url]) }
        .onChange(of: phase) {
            if phase == .active { cam.reloadLooks() }
            if !asking { Locator.shared.sync(phase == .active && !cam.cameraResting) }
        }
        .onAppear { if !asking { begin() } }
    }

    private func begin() {
        if Mac.on { return }                                // a Mac: no camera, no grip, no heat watch
        cam.start()
        grip.start()
        sound.attach(cam)
        Feel.shared.wake()
        cam.watchHeat()
        cam.attachGrip(grip)
    }
}

/// Every vibration of the app. Deep and round, in four weights; the shutter keeps its crisp snap.
enum Haptics {
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    static func tick() { Feel.shared.bump(1) }
    static func tap() { Feel.shared.bump(2) }
    static func middle() { Feel.shared.bump(3) }
    static func stop() { Feel.shared.bump(4) }
    static func shutter() { rigid.impactOccurred() }
    /// A finger is moving something: 0…1 = how heavy it feels right now.
    static func glide(_ power: Double) { Feel.shared.drag(power) }
}
