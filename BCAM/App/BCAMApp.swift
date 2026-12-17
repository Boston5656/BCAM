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
    @State private var showSplash = true
    @Environment(\.scenePhase) private var phase
    @State private var crash = UserDefaults.standard.string(forKey: "bcam.crash")

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            Group {
                if let e = cam.edit { EditScreen(m: e) }
                else if cam.uiMode == "PHONE" { PhoneScreen(cam: cam) } else { CameraScreen(cam: cam, grip: grip) }
            }
                .id(cam.skinTick)                     // rebuild with the new body / dot colours
                .opacity(showSplash ? 0 : 1)
            if cam.screenFlashOn { Color.white.ignoresSafeArea().allowsHitTesting(false) }
            if showSplash {
                SplashView {
                    guard showSplash else { return }
                    withAnimation(.easeOut(duration: 0.45)) { showSplash = false }
                }
                .transition(.opacity)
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
            }
        }
        // Volume buttons / Camera Control (and the grip shutter, which sends volume keys)
        .onCameraCaptureEvent { event in
            if event.phase == .ended { cam.shoot() }
        }
        .onOpenURL { url in cam.importLUTs([url]) }
        .onChange(of: phase) { if phase == .active { cam.reloadLooks() } }
        .onAppear {
            cam.start()
            let c = cam
            grip.onCode = { [weak c] code in c?.handleGrip(code) }
        }
    }
}

enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    static func tick() { light.impactOccurred(intensity: 0.6) }
    static func tap() { light.impactOccurred() }
    private static let cushion = UIImpactFeedbackGenerator(style: .soft)
    private static var cushionAt = Date.distantPast
    /// Sliders: a soft purr instead of hard ticks.
    static func glide() {
        guard Date().timeIntervalSince(cushionAt) > 0.045 else { return }
        cushionAt = Date(); cushion.impactOccurred(intensity: 0.32); cushion.prepare()
    }
    static func soft(_ i: CGFloat = 0.65) { cushionAt = Date(); cushion.impactOccurred(intensity: i) }
    static func shutter() { rigid.impactOccurred() }
}
