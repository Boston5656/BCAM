import SwiftUI

/// Safelight for Mac: the gallery down the left of EDIT, as on Safelight PC. Click a photo to go on with it.
struct MacGallery: View {
    @ObservedObject var m: EditModel
    @ObservedObject private var store = GalleryStore.shared

    static func shots(_ store: GalleryStore) -> [ShotRecord] { store.items.filter { $0.cam != true && $0.stereo == nil } }

    var body: some View {
        let skin = ESkin(.black), list = Self.shots(store)
        VStack(spacing: 8) {
            HStack {
                Text("GALLERY").font(Theme.dot(13)).foregroundStyle(skin.on)
                Spacer()
                Button { Sounds.shared.safe("tap"); m.choose() } label: {
                    Text("+ PHOTOS").font(Theme.dot(11)).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(skin.on))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10).padding(.top, 10)
            GeometryReader { g in
                let w = g.size.width - 16
                ScrollViewReader { pr in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 10) {
                            ForEach(list) { r in cell(r, w, skin).id(r.id) }
                        }
                        .padding(8)
                    }
                    .onAppear { pr.scrollTo(m.shot.id, anchor: .center) }
                    .onChange(of: m.shot.id) { _, id in withAnimation(.easeOut(duration: 0.2)) { pr.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.86)))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.55)).offset(y: 1.5))
    }

    private func cell(_ r: ShotRecord, _ w: CGFloat, _ skin: ESkin) -> some View {
        let sel = r.id == m.shot.id
        return AssetThumb(id: r.id, size: 360)
            .frame(width: w, height: w * 0.75).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { if sel { RoundedRectangle(cornerRadius: 10).strokeBorder(skin.on, lineWidth: 2.5).padding(-4) } }
            .overlay(alignment: .topTrailing) { if r.edit == true { Circle().fill(skin.on).frame(width: 7, height: 7).padding(6) } }
            .contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); m.goTo(r) }
            .accessibilityLabel("Photo \(r.number)")
    }
}

/// Keyboard on the Mac: ⌘Z undo, ⇧⌘Z redo, ⌘S save, ← → the photo before / after, Esc close.
struct MacKeys: View {
    @ObservedObject var m: EditModel

    var body: some View {
        ZStack {
            key("z", [.command]) { m.undo() }
            key("z", [.command, .shift]) { m.redo() }
            key("s", [.command]) { if m.ready { m.page = .save; m.hidden = false; m.runGlitch("ask"); m.refresh() } }
            key(.leftArrow, []) { step(-1) }
            key(.rightArrow, []) { step(1) }
            key(.escape, []) { m.close() }
        }
        .frame(width: 0, height: 0).opacity(0).allowsHitTesting(false)
    }

    private func key(_ k: KeyEquivalent, _ mods: EventModifiers, _ go: @escaping () -> Void) -> some View {
        Button("") { go() }.keyboardShortcut(k, modifiers: mods)
    }

    private func step(_ d: Int) {
        let list = MacGallery.shots(GalleryStore.shared)
        guard let i = list.firstIndex(where: { $0.id == m.shot.id }) else { return }
        let j = i + d
        guard list.indices.contains(j) else { return }
        m.goTo(list[j])
    }
}
