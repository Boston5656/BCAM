import SwiftUI

/// Dot-matrix label; names the 5×7 font can't show (Thai LUT names, ★ …) fall back to normal text.
struct DotLabel: View {
    var text: String
    var accent = false
    var body: some View {
        if text.allSatisfy({ Font7.has($0) }) {
            DotText(segments: [DotSegment(text: text, accent: accent)], rows: 9)
        } else {
            Text(text).font(Theme.dot(13)).foregroundStyle(accent ? Theme.accent : Theme.lit)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Dot text that scrambles and locks back in whenever it changes; redraws only while it is moving.
struct GlitchText: View {
    var key: String
    var text: String
    var accent = false
    @State private var moving = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moving)) { tl in
            DotText(segments: [DotSegment(text: moving ? Glitch.shared.render(key, text, tl.date) : text, accent: accent)], rows: 9)
        }
        .onAppear { _ = Glitch.shared.render(key, text, Date()); run() }
        .onChange(of: text) { run() }
    }

    private func run() {
        moving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { moving = false }
    }
}

/// Every value of one setting, filling the whole viewfinder. Tap picks and goes back; dial / knob moves, ● picks, centre backs out.
/// "QUICK" is the same page as a tick list: which settings the quick menu shows.
struct OptionPage: View {
    @ObservedObject var cam: CameraModel
    private let gap: CGFloat = 8

    var body: some View {
        let m = cam.optionMode ?? ""
        let items = cam.optionList(m)
        ZStack {
            Color(white: 0.03)
            VStack(spacing: gap) {
                header(m, items.count)
                GeometryReader { g in grid(m, items, g.size) }
            }
            .padding(12)
        }
        .contentShape(Rectangle())
    }

    private func header(_ m: String, _ n: Int) -> some View {
        HStack {
            DotText(segments: [DotSegment(text: (CameraModel.tileTitles[m] ?? m).filter { Font7.has($0) })], rows: 9)
                .frame(width: 150, height: 20)
            Spacer()
            Text(m == "QUICK" ? "\(cam.quickItems.count) ON" : "\(min(n, cam.currentOption(m) + 1))/\(n)")
                .font(Theme.dot(10)).foregroundStyle(Color(white: 0.6))
            Text(m == "QUICK" ? "DONE" : "BACK")
                .font(Theme.dot(13)).foregroundStyle(Theme.accent)
                .frame(width: 60, height: 28, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture { cam.closeOptions(); Haptics.tap() }
        }
    }

    private func columns(_ n: Int, _ size: CGSize) -> Int {
        if size.width > size.height { return n <= 4 ? max(1, min(n, 2)) : (n <= 9 ? 3 : 4) }
        return n <= 4 ? 1 : (n <= 8 ? 2 : 3)
    }

    private func grid(_ m: String, _ items: [String], _ size: CGSize) -> some View {
        let nc = columns(items.count, size)
        let rows = max(1, (items.count + nc - 1) / nc)
        let fill = (size.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        let h = max(50, fill)                                   // few values fill the page, long lists scroll
        let current = m == "QUICK" ? -1 : cam.currentOption(m)
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: nc), spacing: gap) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, label in
                        cell(m, i, label, on: m == "QUICK" ? cam.quickItems.contains(CameraModel.quickPool[i]) : i == current)
                            .frame(height: h)
                            .id(i)
                    }
                }
            }
            .scrollDisabled(fill >= 50)
            .onAppear { proxy.scrollTo(cam.optionSel, anchor: .center) }
            .onChange(of: cam.optionSel) { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(cam.optionSel, anchor: .center) } }
        }
    }

    private func cell(_ m: String, _ i: Int, _ label: String, on: Bool) -> some View {
        let star = m == "LOOK" && i > 0
        let fav = label.hasPrefix("★")
        let name = m == "LOOK" ? String(label.dropFirst(2)) : label
        let line: Color = on ? Theme.accent : (i == cam.optionSel ? Theme.litMid : Color(white: 0.17))
        return DotLabel(text: name, accent: on)
            .frame(height: 22)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? Color(red: 0.1, green: 0.04, blue: 0.04) : Color(white: 0.07))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line, lineWidth: on ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .onTapGesture { cam.optionSel = i; cam.commitOption() }
            .overlay(alignment: .topTrailing) {
                if star {
                    Text(fav ? "★" : "☆").font(.system(size: 13))
                        .foregroundStyle(fav ? Color.yellow : Color(white: 0.45))
                        .frame(width: 34, height: 28).contentShape(Rectangle())
                        .onTapGesture { cam.toggleFavorite(orderIndex: i) }
                }
            }
    }
}

/// Small menu over the live picture: the rows the user chose, then UI MODE · SETTINGS · GALLERY · GRIP SETUP.
struct QuickMenuOverlay: View {
    @ObservedObject var cam: CameraModel
    private let rowH: CGFloat = 25, pageH: CGFloat = 27, headH: CGFloat = 26

    var body: some View {
        GeometryReader { g in
            let rows = cam.quickRows
            let own = cam.quickItems.count
            let room = g.size.height - headH - pageH * CGFloat(rows.count - own) - 28
            HStack {
                Spacer()
                VStack(spacing: 0) {
                    HStack {
                        Text("QUICK").foregroundStyle(Theme.accent)
                        Spacer()
                        Text("EDIT").foregroundStyle(Color(white: 0.6))
                            .frame(width: 60, height: headH, alignment: .trailing)
                            .contentShape(Rectangle())
                            .onTapGesture { cam.openOptions("QUICK") }
                    }
                    .padding(.horizontal, 12).frame(height: headH)
                    if own > 0 {
                        ScrollViewReader { proxy in
                            ScrollView(.vertical, showsIndicators: false) {
                                VStack(spacing: 0) {
                                    ForEach(0..<own, id: \.self) { i in row(rows[i], i).frame(height: rowH).id(i) }
                                }
                            }
                            .frame(height: min(CGFloat(own) * rowH, max(rowH * 2, room)))
                            .onAppear { if cam.quickSel < own { proxy.scrollTo(cam.quickSel, anchor: .center) } }
                            .onChange(of: cam.quickSel) {
                                if cam.quickSel < own { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(cam.quickSel, anchor: .center) } }
                            }
                        }
                    }
                    ForEach(own..<rows.count, id: \.self) { i in
                        row(rows[i], i).frame(height: pageH)
                            .overlay(Rectangle().frame(height: 1).foregroundStyle(Color.white.opacity(0.22)), alignment: .top)
                    }
                }
                .font(Theme.dot(12))
                .foregroundStyle(.white)
                .padding(.vertical, 6)
                .frame(width: 236)
                .background(Color(white: 0.04).opacity(0.9))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.25)))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(.trailing, 12)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private func row(_ q: QuickRow, _ i: Int) -> some View {
        HStack {
            Text(q.title)
            Spacer()
            Text(q.value)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(i == cam.quickSel ? Theme.red.opacity(0.85) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { cam.activateQuick(i) }
    }
}

/// Glitch on the setting key after a swipe (same feel as SHOOTING).
enum KeyGlitch {
    private static func scramble(_ n: Int, _ tick: Int) -> String {
        var s = ""
        for i in 0..<n { s.append(Glitch.pool[abs(tick &* 11 &+ i &* 17 &+ i * i * 7) % Glitch.pool.count]) }
        return s
    }
    private static func tick(_ d: Date) -> Int { Int(d.timeIntervalSinceReferenceDate * 1000 / 40) }

    private static func flash(_ px: inout DotPix) {
        for y in 0..<px.rows { for x in 0..<px.cols { px.set(x, y, Theme.lit) } }
    }

    static func word(_ txt: String, _ e: TimeInterval, _ d: Date, _ px: inout DotPix) {
        let y = (px.rows - 7) / 2, t = tick(d)
        if e < 0.1 { flash(&px); return }
        if e < 0.42 {
            let s = scramble(7, t)
            px.text7(s, (px.cols - DotPix.w7(s)) / 2 + (t % 3) - 1, y, Theme.lit)
            return
        }
        let k = Int((e - 0.42) * 1000 / 45), noise = scramble(txt.count, t)
        var s = ""
        for (i, pair) in zip(txt, noise).enumerated() { s.append(i < k ? pair.0 : pair.1) }
        px.center7(s, y, Theme.lit)
    }

    static func icon(_ art: [String], _ x: Int, _ y: Int, _ e: TimeInterval, _ d: Date, _ px: inout DotPix) {
        let t = tick(d)
        if e < 0.1 { flash(&px); return }
        if e < 0.42 { px.text7(scramble(3, t), (px.cols - 17) / 2, (px.rows - 7) / 2, Theme.lit); return }
        let k = Int((e - 0.42) * 1000 / 35)                      // rows slide back into place, top → bottom
        for (j, r) in art.enumerated() {
            let off = j < k ? 0 : abs(t &* 5 &+ j &* 7) % 7 - 3
            px.bitmap([r], x + off, y + j, Theme.lit)
        }
    }
}
