import SwiftUI

/// Setting: nine tiles, eight groups and ABOUT. A group opens its own tiles, a tile opens its values.
/// Dial moves, ● opens, centre key goes one step back.
struct SettingsGridOverlay: View {
    @ObservedObject var cam: CameraModel

    var body: some View {
        let tiles = cam.settingsTiles
        let home = cam.settingsPage == 0
        ZStack {
            Color(white: 0.03)
            VStack(spacing: 8) {
                HStack {
                    DotText(segments: [DotSegment(text: home ? "OSMK SYSTEM" : CameraModel.settingsGroups[cam.settingsPage - 1].name)], rows: 9)
                        .frame(width: home ? 178 : 100, height: 20)
                    Spacer()
                    if home {
                        Text("V" + CameraModel.version).font(Theme.dot(10)).foregroundStyle(Color(white: 0.6)).frame(height: 28)
                    } else {
                        HStack(spacing: 5) {
                            ForEach(1...CameraModel.settingsGroups.count, id: \.self) { p in
                                Circle().fill(cam.settingsPage == p ? Theme.accent : Color(white: 0.35)).frame(width: 5, height: 5)
                            }
                        }
                        BackWord { cam.settingsHome(); Haptics.tap() }
                    }
                }
                .frame(height: 24)
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<3, id: \.self) { r in
                        GridRow {
                            ForEach(0..<3, id: \.self) { c in
                                let i = r * 3 + c
                                if tiles.indices.contains(i) { tile(tiles[i], i, home) } else { EmptyTile() }
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        // swipe left / right = next / previous group
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            guard cam.settingsPage > 0, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
            let n = CameraModel.settingsGroups.count
            cam.settingsPage = (cam.settingsPage - 1 + (v.translation.width < 0 ? 1 : n - 1)) % n + 1
            cam.settingsSel = 0
            Haptics.tick()
        })
    }

    @ViewBuilder private func tile(_ t: String, _ i: Int, _ home: Bool) -> some View {
        let sel = i == cam.settingsSel
        if home {
            SetTile(key: "home\(i)", title: t == "ABOUT" ? "OSMK" : "\(i + 1)", value: t, hint: CameraModel.settingsGroups[i].hint, on: sel)
                .onTapGesture { cam.tapTile(i) }
        } else if t == "RESET" {
            SetTile(key: t, title: CameraModel.tileTitles[t] ?? t, value: cam.tileValue(t), hint: CameraModel.tileHints[t] ?? "", on: sel)
                .onTapGesture { cam.settingsSel = i; cam.askReset() }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.8).onEnded { _ in cam.settingsSel = i; cam.resetAll(); Haptics.stop() })
        } else {
            SetTile(key: t, title: CameraModel.tileTitles[t] ?? t, value: cam.tileValue(t), hint: CameraModel.tileHints[t] ?? "", on: sel)
                .onTapGesture { cam.tapTile(i) }
        }
    }
}
