import SwiftUI

/// Big 3×3 settings pages. One tap opens a tile (its values fill the page); dial moves, ● opens, centre key backs out.
struct SettingsGridOverlay: View {
    @ObservedObject var cam: CameraModel

    var body: some View {
        let tiles = CameraModel.settingsPages[max(0, min(CameraModel.settingsPages.count - 1, cam.settingsPage))]
        ZStack {
            Color(white: 0.03)
            VStack(spacing: 8) {
                HStack {
                    DotText(segments: [DotSegment(text: "SETTINGS")], rows: 9).frame(width: 130, height: 20)
                    Spacer()
                    HStack(spacing: 6) {
                        Text("PAGE \(cam.settingsPage + 1)/\(CameraModel.settingsPages.count)")
                        ForEach(0..<CameraModel.settingsPages.count, id: \.self) { p in
                            Circle().fill(cam.settingsPage == p ? Theme.accent : Color(white: 0.35)).frame(width: 6, height: 6)
                        }
                    }
                    .font(Theme.dot(10))
                    .foregroundStyle(Color(white: 0.6))
                    .contentShape(Rectangle())
                    .onTapGesture { cam.settingsPage = (cam.settingsPage + 1) % CameraModel.settingsPages.count; cam.settingsEditing = false; Haptics.tick() }
                }
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<3, id: \.self) { r in
                        GridRow {
                            ForEach(0..<3, id: \.self) { c in
                                tile(tiles[r * 3 + c], index: r * 3 + c)
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        // swipe left / right = next / previous page
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            let n = CameraModel.settingsPages.count
            cam.settingsPage = (cam.settingsPage + (v.translation.width < 0 ? 1 : n - 1)) % n
            cam.settingsEditing = false
            Haptics.tick()
        })
    }

    private func tile(_ t: String, index: Int) -> some View {
        let sel = index == cam.settingsSel
        let editing = sel && cam.settingsEditing
        return VStack(alignment: .leading, spacing: 2) {
            Text(CameraModel.tileTitles[t] ?? t)
                .font(Theme.dot(9))
                .tracking(1.2)
                .foregroundStyle(Color(white: 0.55))
            Spacer(minLength: 0)
            GlitchText(key: "tile." + t, text: cam.tileValue(t), accent: sel)
                .frame(height: 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text(editing ? "DIAL  ADJUST   ·   CENTER  DONE" : (CameraModel.tileHints[t] ?? ""))
                .font(Theme.dot(8))
                .foregroundStyle(editing ? Theme.accent : Color(white: 0.42))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(sel ? Color(red: 0.1, green: 0.04, blue: 0.04) : Color(white: 0.07))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(sel ? Theme.accent : Color(white: 0.17), lineWidth: sel ? 2 : 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { cam.tapTile(index) }
    }
}
