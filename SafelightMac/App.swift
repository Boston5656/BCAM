import AppKit

/// OSMK • SAFELIGHT for Mac: one window, our own title bar (as on Windows), the edit drawn by MainView.
@main
final class AppMain: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!

    static func main() {
        let app = NSApplication.shared
        let d = AppMain()
        app.delegate = d
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        Menu()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(screen.width - 40, max(1100, screen.width * 0.86)), h = min(screen.height - 40, max(700, screen.height * 0.86))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // we draw our own close / full screen / minimise keys on the right, like the PC
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
        window.title = "OSMK • SAFELIGHT"
        window.minSize = NSSize(width: 1000, height: 640)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        let vc = NSViewController()
        let v = MainView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        vc.view = v
        window.contentViewController = vc
        window.setFrameAutosaveName("SafelightMain")
        if !window.setFrameUsingName("SafelightMain") { window.center() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(v)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func windowDidEnterFullScreen(_ n: Notification) { (window.contentView as? MainView)?.Invalidate() }
    func windowDidExitFullScreen(_ n: Notification) { (window.contentView as? MainView)?.Invalidate() }

    /// The Mac's menu bar: the usual app and window items (⌘Q, ⌘W, ⌘M, full screen).
    func Menu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let am = NSMenu()
        am.addItem(withTitle: "About OSMK Safelight", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        am.addItem(.separator())
        am.addItem(withTitle: "Hide Safelight", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: "Quit Safelight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = am
        let winItem = NSMenuItem(); main.addItem(winItem)
        let wm = NSMenu(title: "Window")
        wm.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        wm.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fs = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"); fs.keyEquivalentModifierMask = [.command, .control]
        wm.addItem(fs)
        winItem.submenu = wm
        NSApp.mainMenu = main
        NSApp.windowsMenu = wm
    }
}
