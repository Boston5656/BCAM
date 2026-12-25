import Photos
import PhotosUI
import SwiftUI

/// Safelight on a Mac (the iPhone app running on Apple silicon): no camera, straight to editing.
enum Mac {
    static let on = ProcessInfo.processInfo.isiOSAppOnMac
}

/// The first page on a Mac: open a photo from Photos, or go on with the last one. EDIT opens over it; closing EDIT comes back here.
struct MacHome: View {
    @ObservedObject var cam: CameraModel
    @ObservedObject private var store = GalleryStore.shared

    var body: some View {
        ZStack {
            BodyBackground()
            VStack(spacing: 22) {
                Text("BEWARE SAFELIGHT")
                    .font(.custom("Doto", size: 64).weight(.heavy))
                    .foregroundStyle(Theme.lit)
                    .shadow(color: Theme.lit.opacity(0.6), radius: 8)
                Text("FOR MAC • OSUMIKA")
                    .font(.custom("Doto", size: 18).weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
                HStack(spacing: 14) {
                    key("OPEN FROM PHOTOS") { pick() }
                    if let last = store.items.first(where: { cam.canEdit($0) }) { key("LAST PHOTO") { cam.openEdit(last) } }
                }
                .padding(.top, 10)
                Text("A PHOTO OPENS IN BEWARE SAFELIGHT • GALLERY IN THERE SHOWS THE REST")
                    .font(.custom("Doto", size: 13).weight(.bold))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(40)
            .background(RoundedRectangle(cornerRadius: 28).fill(.black.opacity(0.82)))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(.white.opacity(0.25), lineWidth: 1))
        }
    }

    private func key(_ t: String, _ go: @escaping () -> Void) -> some View {
        Button(action: { Sounds.shared.safe("tap"); go() }) {
            Text(t)
                .font(.custom("Doto", size: 20).weight(.heavy))
                .foregroundStyle(.black)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Capsule().fill(Theme.lit))
        }
        .buttonStyle(.plain)
    }

    /// One photo from Photos: it joins the gallery and opens in EDIT.
    private func pick() {
        var c = PHPickerConfiguration(photoLibrary: .shared())
        c.filter = .images
        c.selectionLimit = 1
        c.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: c)
        vc.delegate = SpatialPick.shared
        SpatialPick.shared.done = { ids in
            let found = ids.filter { GalleryStore.asset($0) != nil }
            guard let one = found.first else { if !ids.isEmpty { cam.say("PHOTO NOT ALLOWED", 4) }; return }
            GalleryStore.shared.addLibrary(found)
            guard let r = GalleryStore.shared.items.first(where: { $0.id == one }) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { cam.openEdit(r) }      // after the picker has gone
        }
        ShareSheet.top?.present(vc, animated: true)
    }
}
