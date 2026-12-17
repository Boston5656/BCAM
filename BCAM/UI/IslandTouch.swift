import SwiftUI
import UIKit

/// Finger on a key beside the Dynamic Island. SwiftUI does not reliably pass on touches outside the safe area,
/// so this listens on the window itself, in the place where the key is drawn.
struct IslandTouch: UIViewRepresentable {
    /// Intro or first start is covering everything.
    static var blocked = true
    var allowed: () -> Bool
    var press: (Bool) -> Void
    var action: () -> Void

    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; v.owner = self; return v }
    func updateUIView(_ v: Probe, context: Context) { v.owner = self }
    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.release() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var owner: IslandTouch?
        private lazy var finger: UILongPressGestureRecognizer = {
            let r = UILongPressGestureRecognizer(target: self, action: #selector(moved(_:)))
            r.minimumPressDuration = 0
            r.delegate = self
            return r
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            release()
            window?.addGestureRecognizer(finger)
        }
        func release() { finger.view?.removeGestureRecognizer(finger) }

        private func near(_ p: CGPoint, _ more: CGFloat) -> Bool { convert(bounds, to: nil).insetBy(dx: -more, dy: -more).contains(p) }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let w = window, !IslandTouch.blocked, w.rootViewController?.presentedViewController == nil, owner?.allowed() == true else { return false }
            return near(touch.location(in: nil), 7)
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private var sideways: Bool { window.map { $0.bounds.width > $0.bounds.height } ?? false }

        @objc private func moved(_ r: UILongPressGestureRecognizer) {
            switch r.state {
            case .began:
                owner?.press(true)
                // held sideways the key is under the edge of the hand and iOS may take the touch away before it ends: go at once
                if sideways { DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in self?.owner?.press(false); self?.owner?.action() } }
            case .ended:
                owner?.press(false)
                if !sideways, near(r.location(in: nil), 30) { owner?.action() }
            case .cancelled, .failed: owner?.press(false)
            default: break
            }
        }
    }
}
