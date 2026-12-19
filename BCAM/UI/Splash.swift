import SwiftUI

/// OSMK • OSUMIKA カメラシステム — one line of tiny dots on pure black, the same run-and-lock as Safelight. ~2 s, tap skips.
struct SplashView: View {
    var onDone: () -> Void
    @State private var start = Date()
    private let still = UIAccessibility.isReduceMotionEnabled

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
            Canvas { ctx, size in OSMKLine.draw(ctx, size, still ? 1.0 : tl.date.timeIntervalSince(start), OSMKLine.camera, still: still) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onDone() }
        .task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            onDone()
        }
        .accessibilityLabel("OSMK OSUMIKA camera system")
    }
}
