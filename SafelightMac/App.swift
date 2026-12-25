import AppKit
import ServiceManagement
import UserNotifications

/// OSMK • SAFELIGHT for Mac: one window, our own title bar (as on Windows), the edit drawn by MainView.
@main
final class AppMain: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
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
        StatusItem()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(screen.width - 40, max(1100, screen.width * 0.86)), h = min(screen.height - 40, max(700, screen.height * 0.86))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // we draw our own close / full screen / minimise keys on the right, like the PC
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true }
        window.title = "BEWARE SAFELIGHT"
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
        window.makeFirstResponder(v)
        // started by "Open at Login": stay in the background (menu bar) until asked
        if let e = NSAppleEventManager.shared().currentAppleEvent, e.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil {
            NSApp.setActivationPolicy(.accessory)
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: in the background: closing the window keeps Safelight running (BACKUP goes on), like the PC's tray

    var status: NSStatusItem!
    var watch: Timer?
    var busyActivity: NSObjectProtocol?
    var wasBusy = false
    var View: MainView? { window.contentViewController?.view as? MainView }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }

    /// The close key (ours, ⌘W, the menu): the window goes away, the app stays in the menu bar.
    func windowShouldClose(_ w: NSWindow) -> Bool {
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
        w.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)            // off the Dock while it waits in the background
        return false
    }

    func Show() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        View?.Invalidate()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { if !hasVisibleWindows { Show() }; return true }

    func StatusItem() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: "Beware Safelight")
        status.button?.imagePosition = .imageLeading
        status.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let m = NSMenu()
        m.delegate = self
        status.menu = m
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        watch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.Watch() }
    }

    /// Once a second: the menu bar shows the backup; the Mac stays awake while photos come in; a note when it ends.
    func Watch() {
        guard let l = View?.link else { return }
        status.button?.title = l.Busy ? (l.Total > 0 ? " \(l.Index)/\(l.Total)" : " \(l.NewFiles)") : ""
        if l.Busy && busyActivity == nil {
            busyActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Receiving photos from the iPhone")
        }
        if !l.Busy, let a = busyActivity { ProcessInfo.processInfo.endActivity(a); busyActivity = nil }
        if wasBusy && !l.Busy && !window.isVisible {
            let c = UNMutableNotificationContent()
            c.title = "BEWARE SAFELIGHT"
            c.body = l.State == "done" ? (l.NewFiles > 0 ? "Backup done • \(l.NewFiles) new" : "Up to date") : l.State == "lost" ? "Backup stopped: the iPhone went away" : "Backup \(l.State)"
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
        wasBusy = l.Busy
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        if let l = View?.link {
            let line = l.Busy ? "Backing up \(l.Phone) • \(l.Total > 0 ? "\(l.Index) / \(l.Total)" : "\(l.NewFiles) new")"
                     : l.Link != nil ? "Linked: \(l.Link!.Device)" : "Waiting for the iPhone"
            let i = NSMenuItem(title: line, action: nil, keyEquivalent: ""); i.isEnabled = false; m.addItem(i)
            m.addItem(.separator())
        }
        m.addItem(withTitle: "Open Beware Safelight", action: #selector(OpenFromMenu), keyEquivalent: "").target = self
        let login = NSMenuItem(title: "Open at Login", action: #selector(ToggleLogin), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Beware Safelight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc func OpenFromMenu() { Show() }

    /// Starts by itself when the Mac starts (in the background), so the iPhone can back up any time.
    @objc func ToggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(); a.messageText = "Couldn't change Open at Login"; a.informativeText = error.localizedDescription; a.runModal()
        }
    }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard let l = View?.link, l.Busy else { return .terminateNow }
        let a = NSAlert(); a.messageText = "A backup is still coming in"; a.informativeText = "Quit anyway? The iPhone can go on from the same photo next time."
        a.addButton(withTitle: "Keep Running"); a.addButton(withTitle: "Quit")
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func windowDidEnterFullScreen(_ n: Notification) { View?.Invalidate() }
    func windowDidExitFullScreen(_ n: Notification) { View?.Invalidate() }

    /// The Mac's menu bar: the usual app and window items (⌘Q, ⌘W, ⌘M, full screen).
    func Menu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let am = NSMenu()
        am.addItem(withTitle: "About Beware Safelight", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        am.addItem(.separator())
        am.addItem(withTitle: "Hide Beware Safelight", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: "Quit Beware Safelight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
