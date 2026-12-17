import SwiftUI

/// One tile of the 3×3 pages (Setting, Grip, Access).
struct SetTile: View {
    var key: String
    var title: String
    var value: String
    var hint: String
    var on: Bool
    var hintOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.dot(9)).tracking(1.2)
                .foregroundStyle(Color(white: 0.55))
                .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 0)
            GlitchText(key: "tile." + key, text: value, accent: on)
                .frame(height: 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text(hint)
                .font(Theme.dot(8))
                .foregroundStyle(hintOn ? Theme.accent : Color(white: 0.45))
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .modifier(TileFrame(on: on))
    }
}

struct TileFrame: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        content
            .background(on ? Color(red: 0.1, green: 0.04, blue: 0.04) : Color(white: 0.07))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Theme.accent : Color(white: 0.17), lineWidth: on ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

/// Place without a tile: the page keeps its nine fields.
struct EmptyTile: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.1), lineWidth: 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// BACK in the head of a page.
struct BackWord: View {
    var text = "BACK"
    var action: () -> Void
    var body: some View {
        Text(text).font(Theme.dot(13)).foregroundStyle(Theme.accent)
            .frame(width: 60, height: 28, alignment: .trailing)
            .contentShape(Rectangle().inset(by: -6))
            .onTapGesture { action() }
            .accessibilityAddTraits(.isButton)
    }
}
