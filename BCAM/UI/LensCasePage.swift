import SwiftUI

/// All lenses as pictures: 16 slots a page (4×4), swipe for more. Tap a slot to mount the lens, tap its ★ to favourite it.
struct LensCaseView: View {
    @ObservedObject var cam: CameraModel
    @State private var page = 0
    @State private var dragX: CGFloat = 0
    @GestureState private var touching = false
    private let items = CameraModel.lensCatalog
    private let per = 16, gap: CGFloat = 6
    private var pages: Int { (items.count + per - 1) / per }

    var body: some View {
        ZStack {
            Color(white: 0.03)
            VStack(spacing: 6) {
                header
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .topLeading) {
                        ForEach(0..<pages, id: \.self) { p in
                            slots(p, g.size).offset(x: CGFloat(p - page) * (w + 14) + dragX)
                        }
                    }
                    .frame(width: w, height: g.size.height, alignment: .topLeading)
                    .clipped()
                    .contentShape(Rectangle())
                    .simultaneousGesture(DragGesture(minimumDistance: 12)
                        .updating($touching) { _, s, _ in s = true }
                        .onChanged { v in
                            let edge = (page == 0 && v.translation.width > 0) || (page == pages - 1 && v.translation.width < 0)
                            dragX = v.translation.width * (edge ? 0.25 : 1)
                        }
                        .onEnded { v in
                            let d = v.translation.width, far = abs(d) > w * 0.15 || abs(v.predictedEndTranslation.width) > w * 0.5
                            let n = far ? max(0, min(pages - 1, page + (d < 0 ? 1 : -1))) : page
                            if n != page { Haptics.tick(); Sounds.shared.safe("page\(n % 6)") }
                            withAnimation(.easeOut(duration: 0.22)) { page = n; dragX = 0 }
                        })
                }
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { showMounted() }
        .onChange(of: cam.lensName) { withAnimation(.easeOut(duration: 0.2)) { showMounted() } }     // dial walks through the lenses
        .onChange(of: touching) { _, on in
            if !on { DispatchQueue.main.async { if dragX != 0 { withAnimation(.easeOut(duration: 0.2)) { dragX = 0 } } } }
        }
    }

    private func showMounted() { page = (items.firstIndex(where: { $0 == cam.lensName }) ?? 0) / per }

    private var header: some View {
        HStack(spacing: 8) {
            DotText(segments: [DotSegment(text: "LENS")], rows: 9).frame(width: 70, height: 20)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<pages, id: \.self) { p in
                    Circle().fill(p == page ? Theme.accent : Color(white: 0.35)).frame(width: 6, height: 6)
                }
            }
            .frame(width: 44, height: 28).contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.22)) { page = (page + 1) % pages }; Haptics.tick() }
            Text("DONE").font(Theme.dot(13)).foregroundStyle(Theme.accent)
                .frame(width: 60, height: 28, alignment: .trailing).contentShape(Rectangle())
                .onTapGesture { cam.lensCaseOpen = false; Haptics.tap() }
        }
    }

    private func slots(_ p: Int, _ size: CGSize) -> some View {
        let w = (size.width - gap * 3) / 4, h = (size.height - gap * 3) / 4
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(0..<4, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0..<4, id: \.self) { c in
                        let i = p * per + r * 4 + c
                        Group {
                            if items.indices.contains(i) { slot(items[i]) }
                            else { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.09), lineWidth: 1) }
                        }
                        .frame(width: max(1, w), height: max(1, h))
                    }
                }
            }
        }
    }

    private func slot(_ name: String?) -> some View {
        let mounted = name == cam.lensName
        let fav = name.map { cam.favLenses.contains($0) } ?? false
        return Canvas { ctx, size in
            let cols = 60, rows = max(30, Int(size.height / size.width * CGFloat(cols)))
            var px = DotPix(cols, rows)
            px.lensCardTall(name, mounted: mounted, fav: false, off: 0, top: 4, big: false)
            px.draw(ctx, size, shape: .rect, pad: 1)
        }
        .background(mounted ? Color(red: 0.1, green: 0.04, blue: 0.04) : Color(white: 0.05))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(mounted ? Theme.accent : Color(white: 0.17), lineWidth: mounted ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture {
            if mounted { Haptics.tap() }
            cam.mountLens(name)
            cam.lensCaseOpen = false
        }
        .overlay(alignment: .topTrailing) {
            if let name {
                Text(fav ? "★" : "☆").font(.system(size: 12))
                    .foregroundStyle(fav ? Theme.accent : Color(white: 0.4))
                    .padding(.top, 3).padding(.trailing, 4)
                    .frame(width: 32, height: 28, alignment: .topTrailing).contentShape(Rectangle())
                    .onTapGesture { cam.toggleFavLens(name) }
            }
        }
    }
}
