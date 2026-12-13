import SwiftUI
import AVKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .landscapeRight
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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraScreen(cam: cam, grip: grip)
                .opacity(showSplash ? 0 : 1)
            if showSplash {
                SplashView {
                    guard showSplash else { return }
                    withAnimation(.easeOut(duration: 0.45)) { showSplash = false }
                }
                .transition(.opacity)
            }
        }
        // Volume buttons / Camera Control (and the grip shutter, which sends volume keys)
        .onCameraCaptureEvent { event in
            if event.phase == .ended { cam.shoot() }
        }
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
    static func shutter() { rigid.impactOccurred() }
}
