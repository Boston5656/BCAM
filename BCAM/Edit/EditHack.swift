import SwiftUI

/// What was on the screen when EDIT was pressed, split into its red and its green + blue part.
struct HackShot {
    let red: Image, cyan: Image
    let size: CGSize

    static func take() -> HackShot? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let win = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first,
              win.bounds.width > 10, win.bounds.height > 10 else { return nil }
        let f = UIGraphicsImageRendererFormat.preferred()
        f.opaque = true; f.scale = 1.5                       // it is torn apart anyway
        let box = win.bounds
        let shot = UIGraphicsImageRenderer(bounds: box, format: f).image { _ in win.drawHierarchy(in: box, afterScreenUpdates: false) }
        func only(_ c: UIColor) -> Image {
            Image(uiImage: UIGraphicsImageRenderer(bounds: box, format: f).image { g in
                shot.draw(in: box)
                g.cgContext.setBlendMode(.multiply)
                g.cgContext.setFillColor(c.cgColor)
                g.cgContext.fill(box)
            })
        }
        return HackShot(red: only(UIColor(red: 1, green: 0, blue: 0, alpha: 1)), cyan: only(UIColor(red: 0, green: 1, blue: 1, alpha: 1)), size: box.size)
    }
}

/// EDIT was pressed: the page tears, running letters take it over, then it is sucked in to a line, a dot, black.
struct EditHack: View {
    let shot: HackShot
    var onDone: () -> Void
    @State private var start = Date()
    private static let tear = 0.60, squeeze = 0.18, line = 0.12, dark = 0.10       // the sound (sl_open.wav) is cut to these
    static let length = tear + squeeze + line + dark
    private static let q: CGFloat = 2.2                     // dots of the running letters

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { tl in
            Canvas { ctx, size in draw(ctx, size, tl.date.timeIntervalSince(start)) }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { Sounds.shared.safe("open", from: Self.length); onDone() }
        .onAppear { start = Date(); Sounds.shared.safe("open") }
        .task {
            try? await Task.sleep(nanoseconds: UInt64(Self.length * 1_000_000_000))
            if !Task.isCancelled { onDone() }
        }
        .accessibilityHidden(true)
    }

    private static func rnd(_ a: Int, _ b: Int) -> Double {
        let s = sin(Double(a) * 127.1 + Double(b) * 311.7) * 43758.5453
        return s - s.rounded(.down)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ e: Double) {
        if e < Self.tear + Self.squeeze {
            var c = ctx
            let k = max(0, min(1, (e - Self.tear) / Self.squeeze))
            if k > 0 {                                       // flat, faster and faster
                c.translateBy(x: 0, y: size.height / 2)
                c.scaleBy(x: 1, y: max(0.006, CGFloat(pow(1 - k, 2.2))))
                c.translateBy(x: 0, y: -size.height / 2)
            }
            let p = min(1, max(0, e / Self.tear))
            torn(c, size, p, Int(e  / 0.034))
            letters(c, size, p, Int(e  / 0.034))
            if k > 0 { c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.75 * k * k))) }
        } else if e < Self.tear + Self.squeeze + Self.line {
            let k = CGFloat((e - Self.tear - Self.squeeze) / Self.line)
            let w = max(3, size.width * (1 - k) * (1 - k)), h: CGFloat = 2.5
            for (grow, a) in [(CGFloat(9), 0.10), (CGFloat(4), 0.25), (CGFloat(0), 1.0)] {
                let r = CGRect(x: size.width / 2 - w / 2 - grow, y: size.height / 2 - h / 2 - grow, width: w + grow * 2, height: h + grow * 2)
                ctx.fill(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(.white.opacity(a)))
            }
        }
    }

    /// Bands slip sideways, red and green + blue come apart.
    private func torn(_ ctx: GraphicsContext, _ size: CGSize, _ p: Double, _ tick: Int) {
        let red = ctx.resolve(shot.red), cyan = ctx.resolve(shot.cyan)
        let k = max(size.width / max(1, shot.size.width), size.height / max(1, shot.size.height))
        let w = shot.size.width * k, h = shot.size.height * k
        let at = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        let force = CGFloat(0.12 + p * p)
        var y: CGFloat = 0, i = 0
        while y < size.height {
            let bh = 8 + CGFloat(Self.rnd(i, tick / 2)) * 46
            let hit = Self.rnd(i + 40, tick) < 0.25 + p * 0.6
            let slip = hit ? CGFloat(Self.rnd(i + 90, tick) - 0.5) * force * 190 : 0
            let apart = force * CGFloat(hit ? 20 : 7)
            var c = ctx
            c.clip(to: Path(CGRect(x: 0, y: y, width: size.width, height: bh + 0.5)))
            c.blendMode = .plusLighter
            c.draw(red, in: at.offsetBy(dx: slip - apart, dy: 0))
            c.draw(cyan, in: at.offsetBy(dx: slip + apart, dy: 0))
            y += bh; i += 1
        }
    }

    /// Rows of running katakana, letters and numbers; more and longer until they own the screen.
    private func letters(_ ctx: GraphicsContext, _ size: CGSize, _ p: Double, _ tick: Int) {
        let cw = Self.q * 6, ch = Self.q * 9
        let cols = Int(size.width / cw) + 1, rows = Int(size.height / ch) + 1
        let pool = Glitch.pool
        let gw: CGFloat = Self.q * 5, gh: CGFloat = Self.q * 7
        var lit: [Character: GraphicsContext.ResolvedImage] = [:], hot: [Character: GraphicsContext.ResolvedImage] = [:]
        var black = Path()
        var todo: [(Int, Int, Int, Bool)] = []               // row · from · to · red
        for r in 0..<rows {
            let born = Self.rnd(r, 7) * 0.85                 // when this row is taken
            guard p > born else { continue }
            let grow = min(1, (p - born) / 0.3)
            let share: Double = grow * (0.35 + 0.65 * Self.rnd(r, 3))
            let len: Int = max(3, Int(Double(cols) * share))
            let from = Int(Double(max(0, cols - len)) * Self.rnd(r, 11))
            black.addRect(CGRect(x: CGFloat(from) * cw - 3, y: CGFloat(r) * ch, width: CGFloat(len) * cw + 4, height: ch))
            todo.append((r, from, min(cols, from + len), Self.rnd(r, 19) < 0.14))
        }
        ctx.fill(black, with: .color(.black))
        for (r, a, b, isRed) in todo {
            for x in a..<max(a, b) {
                if Self.rnd(x + r * 71, tick / 3) < 0.10 { continue }
                let seed: Int = tick * 7 + x * 13 + r * 29 + x * r
                let g: Character = pool[seed % pool.count]
                let img: GraphicsContext.ResolvedImage
                if isRed {
                    if let i = hot[g] { img = i } else { img = ctx.resolve(Self.glyph(g, true)); hot[g] = img }
                } else {
                    if let i = lit[g] { img = i } else { img = ctx.resolve(Self.glyph(g, false)); lit[g] = img }
                }
                let px: CGFloat = CGFloat(x) * cw, py: CGFloat = CGFloat(r) * ch + Self.q
                ctx.draw(img, in: CGRect(x: px, y: py, width: gw, height: gh))
            }
        }
    }

    private static var glyphs: [String: Image] = [:]
    private static func glyph(_ ch: Character, _ isRed: Bool) -> Image {
        let color = UIColor(isRed ? Theme.red : Theme.lit)
        let key = "\(ch)|\(isRed)|\(color)"
        if let i = glyphs[key] { return i }
        let f = UIGraphicsImageRendererFormat.preferred(); f.opaque = false
        let g = Font7.glyph(ch)
        let dot: CGFloat = q * 0.92
        let img = Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: q * 5, height: q * 7), format: f).image { c in
            c.cgContext.setFillColor(color.cgColor)
            for j in 0..<7 { for k in 0..<5 where g[j * 5 + k] {
                let dx: CGFloat = (CGFloat(k) + 0.04) * q, dy: CGFloat = (CGFloat(j) + 0.04) * q
                c.cgContext.fillEllipse(in: CGRect(x: dx, y: dy, width: dot, height: dot))
            } }
        })
        glyphs[key] = img
        return img
    }
}
