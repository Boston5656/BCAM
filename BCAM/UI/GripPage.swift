import SwiftUI

/// Up to ten knobs of the grip and what they do; + teaches a new one.
struct GripPage: View {
    @ObservedObject var cam: CameraModel

    var body: some View {
        ZStack {
            Color(white: 0.03)
            if let l = cam.lesson { LessonPage(cam: cam, l: l) } else { knobs }
        }
        .contentShape(Rectangle())
    }

    private var knobs: some View {
        let tiles = cam.gripTiles
        let page = cam.gripSel / 9, pages = (tiles.count + 8) / 9
        return VStack(spacing: 8) {
            HStack(spacing: 10) {
                DotText(segments: [DotSegment(text: "GRIP")], rows: 9).frame(width: 56, height: 20)
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Text(["TURN", "FN", "HALF"][i]).font(Theme.dot(10)).lineLimit(1).fixedSize()
                            .foregroundStyle(cam.gripSetupLayer == i ? Theme.accent : Color(white: 0.6))
                            .padding(.horizontal, 8).frame(height: 24)
                            .overlay(Capsule().strokeBorder(cam.gripSetupLayer == i ? Theme.accent : Color(white: 0.22)))
                            .contentShape(Rectangle().inset(by: -5))
                            .onTapGesture { cam.gripSetupLayer = i; Haptics.tick() }
                    }
                }
                Spacer(minLength: 0)
                if pages > 1 {
                    Text("\(page + 1)/\(pages)").font(Theme.dot(10)).foregroundStyle(Color(white: 0.6))
                        .frame(height: 28).contentShape(Rectangle().inset(by: -6))
                        .onTapGesture { turn(1) }
                }
                BackWord { cam.gripBack() }
            }
            .frame(height: 24)
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<3, id: \.self) { r in
                    GridRow {
                        ForEach(0..<3, id: \.self) { c in
                            let i = page * 9 + r * 3 + c
                            if tiles.indices.contains(i) { tile(tiles[i], i) } else { EmptyTile() }
                        }
                    }
                }
            }
        }
        .padding(12)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            if abs(v.translation.width) > abs(v.translation.height) * 1.5 { turn(v.translation.width < 0 ? 1 : -1) }
        })
    }

    private func turn(_ d: Int) {
        let pages = (cam.gripTiles.count + 8) / 9
        guard pages > 1 else { return }
        cam.gripSel = ((cam.gripSel / 9 + d + pages) % pages) * 9
        Haptics.tick()
    }

    private func tile(_ t: GripTile, _ i: Int) -> some View {
        let sel = i == cam.gripSel
        return Group {
            switch t {
            case .knob(let k):
                let lit = cam.gripLit == k
                SetTile(key: "knob\(k)", title: cam.knobName(k), value: cam.gripTarget(k, cam.gripSetupLayer),
                        hint: lit ? "TURNING" : (cam.grip.knobs[k].rev ? "REVERSE" : "NORMAL"), on: sel, hintOn: lit)
                    .overlay(alignment: .topTrailing) { KnobDots(at: cam.gripTurns[k] ?? 0, lit: lit).frame(width: 26, height: 26).padding(6) }
            case .add: SetTile(key: "add", title: "\(cam.grip.knobs.count)/\(GripProfile.limit)", value: "+ KNOB", hint: "LEARN A NEW ONE", on: sel)
            case .half: press("HALF PRESS", cam.grip.half, GripLesson.half, "FOCUS", sel)
            case .full: press("FULL PRESS", cam.grip.full, GripLesson.full, "SHOOT", sel)
            case .device: SetTile(key: "device", title: "MY GRIP", value: cam.gripName, hint: cam.gripState, on: sel, hintOn: cam.gripLink?.connected == true)
            }
        }
        .onTapGesture { cam.gripSel = i; cam.gripPress() }
    }

    private func press(_ title: String, _ code: String?, _ id: Int, _ does: String, _ sel: Bool) -> some View {
        let lit = cam.gripLit == id
        return SetTile(key: "press\(id)", title: title, value: code == nil ? "LEARN" : does,
                       hint: lit ? "PRESSED" : (code == nil ? "NOT LEARNED" : "TAP = LEARN AGAIN"), on: sel, hintOn: lit)
    }
}

/// A ring of dots with a red one that follows the knob.
struct KnobDots: View {
    var at: Int
    var lit: Bool
    var n = 12
    var body: some View {
        Canvas { ctx, s in
            let r = min(s.width, s.height) / 2, d = r * 0.2
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
                let here = ((at % n) + n) % n == i
                let c: Color = here ? Theme.accent : (lit ? Theme.lit : Color(white: 0.3))
                let p = CGPoint(x: s.width / 2 + cos(a) * (r - d), y: s.height / 2 + sin(a) * (r - d))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)), with: .color(c))
            }
        }
    }
}

/// What to do now, in big dots, and what the grip answers.
private struct LessonPage: View {
    @ObservedObject var cam: CameraModel
    let l: GripLesson

    private var title: String { l.target == GripLesson.half ? "HALF PRESS" : (l.target == GripLesson.full ? "FULL PRESS" : cam.knobName(l.target)) }
    private var on: Bool { cam.gripLink?.connected == true }
    private var word: String {
        switch l.part {
        case .right: return "TURN RIGHT"
        case .rest: return "STOP"
        case .left: return "TURN LEFT"
        case .press: return l.target == GripLesson.half ? "PRESS HALF" : "PRESS FULL"
        case .done: return "LEARNED"
        case .failed: return "TRY AGAIN"
        }
    }
    private var line: String {
        if l.part == .failed { return l.error + " • TAP TO START OVER" }
        if !on { return cam.gripState + " • CHOOSE IT IN MY GRIP" }
        if l.part == .done { return "SAVED FOR " + cam.gripName }
        if !l.last.isEmpty { return "SIGNAL " + l.last }
        if l.target == GripLesson.full { return "TWICE, ALL THE WAY DOWN" }
        return l.target == GripLesson.half ? "TWICE, LET GO IN BETWEEN" : "A FEW CLICKS, ONLY THIS KNOB"
    }
    private var steps: (Int, Int) {
        if l.part == .done { return (8, 8) }
        if l.target >= GripLesson.half { return (min(7, (l.counts[0].values.max() ?? 0) * 4), 8) }
        let a = min(4, l.counts[0].values.max() ?? 0)
        let b = min(4, l.counts[1].filter { l.counts[0][$0.key] == nil }.values.max() ?? 0)
        return (a + b, 8)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                DotText(segments: [DotSegment(text: "LEARN")], rows: 9).frame(width: 72, height: 20)
                Text(title).font(Theme.dot(11)).foregroundStyle(Color(white: 0.6)).lineLimit(1)
                Spacer()
                BackWord { cam.gripBack() }
            }
            .frame(height: 24)
            VStack(spacing: 12) {
                Spacer(minLength: 0)
                if l.target < GripLesson.half {
                    KnobDots(at: l.turned, lit: true, n: 20).frame(width: 84, height: 84)
                }
                GlitchText(key: "lesson", text: word, accent: l.part == .failed || l.part == .rest)
                    .frame(maxWidth: 300).frame(height: 34)
                HStack(spacing: 7) {
                    ForEach(0..<steps.1, id: \.self) { i in
                        Circle().fill(i < steps.0 ? Theme.accent : Color(white: 0.2)).frame(width: 7, height: 7)
                    }
                }
                Text(line).font(Theme.dot(10)).foregroundStyle(Color(white: 0.62)).lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(TileFrame(on: l.part == .failed))
            .onTapGesture { cam.gripPress() }
        }
        .padding(12)
    }
}
