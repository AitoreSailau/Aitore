import Cocoa
import SwiftUI
import CoreText

// MARK: - Lyrics lines with snow lying on the letters and hats on some of them
//
// The line is laid out here with Core Text, so the exact outline of every letter is known. Layouts are
// cached: a line is measured once per size, and only colours change while a song plays.

final class LetterLayout {
    struct Hat { let center: CGPoint; let width: CGFloat; let angle: Double }      // center of the brim

    let size: CGSize
    let glyphs: CGPath          // y grows downwards, like in SwiftUI
    let snow: CGPath
    let hats: [Hat]

    private init(size: CGSize, glyphs: CGPath, snow: CGPath, hats: [Hat]) {
        self.size = size; self.glyphs = glyphs; self.snow = snow; self.hats = hats
    }

    private static let cache: NSCache<NSString, LetterLayout> = {
        let c = NSCache<NSString, LetterLayout>()
        c.countLimit = 400
        return c
    }()

    /// The same "random" numbers for the same text every time
    private struct Dice {
        var s: UInt64
        init(_ t: String) { s = t.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 } | 1 }
        mutating func roll() -> CGFloat {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            return CGFloat(s % 10000) / 10000
        }
    }

    /// nil when a letter has no outline (emoji in the text): such a line is drawn as usual
    static func make(_ text: String, theme t: LyricsTheme, fontSize: CGFloat, width: CGFloat, centered: Bool) -> LetterLayout? {
        guard width > 20, !text.isEmpty else { return nil }
        let key = "\(text)|\(fontSize)|\(Int(width))|\(centered)|\(t.face)|\(t.textSnow)|\(Int(t.textSnowAmount))|\(t.letterHat.isEmpty)|\(Int(t.letterHatAmount))" as NSString
        if let c = cache.object(forKey: key) { return c }

        let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let design: NSFontDescriptor.SystemDesign
        switch t.face {
        case .rounded: design = .rounded
        case .regular: design = .default
        case .serif: design = .serif
        case .mono: design = .monospaced
        }
        let font = base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base
        let string = NSAttributedString(string: text, attributes: [.font: font])
        let setter = CTTypesetterCreateWithAttributedString(string)
        let hatted = !t.letterHat.isEmpty && t.letterHatAmount > 0
        let snowy = t.textSnow != .none && t.textSnowAmount > 0
        let headroom = hatted ? fontSize * 0.34 : snowy && t.textSnow != .under ? fontSize * 0.14 : 0
        let height = font.ascender - font.descender + font.leading
        let footroom = snowy && t.textSnow != .top ? fontSize * 0.08 : 0

        let glyphs = CGMutablePath(), snow = CGMutablePath()
        var hats: [Hat] = []
        var dice = Dice(text)
        var start = 0, y: CGFloat = 0
        while start < string.length {
            let n = max(CTTypesetterSuggestLineBreak(setter, start, Double(width)), 1)
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: n))
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            let x0 = centered ? max((width - w) / 2, 0) : 0
            let baseline = y + headroom + font.ascender
            let path = CGMutablePath()
            var letters: [CGRect] = []
            for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let f = attrs[kCTFontAttributeName as String] as! CTFont
                var g = [CGGlyph](repeating: 0, count: count), p = [CGPoint](repeating: .zero, count: count), idx = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, all, &g); CTRunGetPositions(run, all, &p); CTRunGetStringIndices(run, all, &idx)
                if CTFontGetSymbolicTraits(f).contains(.traitColorGlyphs) { return nil }
                for i in 0..<count {
                    guard let o = CTFontCreatePathForGlyph(f, g[i], nil), !o.isEmpty else { continue }
                    let m = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x0 + p[i].x, ty: baseline - p[i].y)
                    path.addPath(o, transform: m)
                    let ch = (text as NSString).substring(with: NSRange(location: idx[i], length: 1))
                    if ch.rangeOfCharacter(from: .alphanumerics) != nil { letters.append(o.boundingBoxOfPath.applying(m)) }
                }
            }
            glyphs.addPath(path)
            if snowy, !path.isEmpty { addSnow(to: snow, on: path, theme: t, fontSize: fontSize, baseline: baseline, dice: &dice) }
            if hatted { hats += chooseHats(letters, amount: CGFloat(t.letterHatAmount) / 100, fontSize: fontSize, dice: &dice) }
            y += headroom + height + footroom
            start += n
        }
        let out = LetterLayout(size: CGSize(width: width, height: y), glyphs: glyphs, snow: snow, hats: hats)
        cache.setObject(out, forKey: key)
        return out
    }

    private static func chooseHats(_ letters: [CGRect], amount: CGFloat, fontSize: CGFloat, dice: inout Dice) -> [Hat] {
        guard !letters.isEmpty else { return [] }
        var picked: [Int] = []
        for i in letters.indices where dice.roll() < amount * 0.5 {
            if let last = picked.last, i - last < 3 { continue }       // hats don't touch
            picked.append(i)
        }
        if picked.isEmpty, dice.roll() < 0.3 + amount { picked = [Int(dice.roll() * CGFloat(letters.count))] }
        return picked.map { i in
            let r = letters[i], w = min(max(r.width * 1.05, fontSize * 0.42), fontSize * 0.68)
            return Hat(center: CGPoint(x: r.midX, y: r.minY + w * 0.04), width: w, angle: Double(dice.roll() * 24 - 12))
        }
    }

    // MARK: Snow

    private static func addSnow(to out: CGMutablePath, on path: CGPath, theme t: LyricsTheme, fontSize: CGFloat, baseline: CGFloat, dice: inout Dice) {
        let amount = CGFloat(t.textSnowAmount) / 100
        let seed = dice.roll() * 100
        /// Slow waves, 0...1, so that no two drifts look alike
        func wave(_ x: CGFloat, _ length: CGFloat) -> CGFloat {
            0.5 + 0.3 * sin(x / length * 2 * .pi + seed) + 0.2 * sin(x / length * 4.7 * .pi + seed * 2.3)
        }
        if t.textSnow != .under {
            // Height of the letters column by column, from a small picture of the line
            let box = path.boundingBoxOfPath.insetBy(dx: -1, dy: -1), k: CGFloat = 2
            let cols = Int(box.width * k), rows = Int(box.height * k)
            guard cols > 2, rows > 2, cols < 8000, rows < 2000 else { return }
            var px = [UInt8](repeating: 0, count: cols * rows)
            px.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                ctx.translateBy(x: 0, y: CGFloat(rows)); ctx.scaleBy(x: k, y: -k); ctx.translateBy(x: -box.minX, y: -box.minY)
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.addPath(path); ctx.fillPath()
            }
            var tops = [CGFloat?](repeating: nil, count: cols)
            for c in 0..<cols {
                for r in 0..<rows where px[r * cols + c] > 100 { tops[c] = box.minY + CGFloat(r) / k; break }
            }
            // Snow lies where the top of a letter is not too steep
            var c = 0
            while c < cols {
                guard tops[c] != nil else { c += 1; continue }
                var e = c
                while e + 1 < cols, let a = tops[e], let b = tops[e + 1], abs(a - b) <= 1.05 { e += 1 }
                let w = CGFloat(e - c) / k
                if w >= fontSize * 0.08 {
                    let h = min(fontSize * (0.07 + 0.15 * amount), w * 0.6)
                    let cap = CGMutablePath()
                    let x = { (i: Int) in box.minX + CGFloat(i) / k }
                    cap.move(to: CGPoint(x: x(c) - 0.9, y: tops[c]! + 0.8))
                    for i in c...e {
                        let u = CGFloat(i - c) / CGFloat(max(e - c, 1))
                        let round = pow(max(sin(u * .pi), 0), 0.45)
                        cap.addLine(to: CGPoint(x: x(i), y: tops[i]! + 0.4 - h * round * (0.72 + 0.4 * wave(x(i), fontSize * 0.9))))
                    }
                    cap.addLine(to: CGPoint(x: x(e) + 0.9, y: tops[e]! + 0.8))
                    // The lower edge hangs over the letter a little, unevenly
                    for i in stride(from: e, through: c, by: -1) {
                        cap.addLine(to: CGPoint(x: x(i), y: tops[i]! + fontSize * (0.02 + 0.07 * amount * wave(x(i), fontSize * 0.35))))
                    }
                    cap.closeSubpath()
                    out.addPath(cap)
                }
                c = e + 1
            }
        }
        if t.textSnow != .top {
            // A drift along the foot of the line
            let b = path.boundingBoxOfPath
            let l = b.minX - fontSize * 0.25, r = b.maxX + fontSize * 0.25, h = fontSize * (0.08 + 0.13 * amount)
            let foot = baseline + fontSize * 0.11
            let d = CGMutablePath()
            d.move(to: CGPoint(x: l, y: foot))
            var x = l
            while x < r {
                let edge = min(min(x - l, r - x) / (fontSize * 0.5), 1)
                d.addLine(to: CGPoint(x: x, y: foot - h * sin(edge * .pi / 2) * (0.45 + 0.6 * wave(x, fontSize * 2.6))))
                x += 1
            }
            d.addLine(to: CGPoint(x: r, y: foot))
            d.addQuadCurve(to: CGPoint(x: l, y: foot), control: CGPoint(x: (l + r) / 2, y: foot + fontSize * 0.12))
            d.closeSubpath()
            out.addPath(d)
        }
    }
}

// MARK: Views

private struct FixedPath: Shape {
    let path: CGPath
    func path(in rect: CGRect) -> Path { Path(path) }
}

enum SnowColor {
    static let fill = LinearGradient(colors: [.white, Color(red: 0.84, green: 0.91, blue: 1)], startPoint: .top, endPoint: .bottom)
}

/// One line of the lyrics with the theme's snow and hats
struct DecoratedLine: View {
    let layout: LetterLayout
    let hat: String
    let color: Color
    let dim: Double            // 0...1, snow and hats of the lines that are not being sung
    var body: some View {
        ZStack(alignment: .topLeading) {
            FixedPath(path: layout.glyphs).fill(color)
            FixedPath(path: layout.snow).fill(SnowColor.fill)
                .shadow(color: Color(red: 0.2, green: 0.3, blue: 0.5).opacity(0.35), radius: 0.6, y: 0.6)
                .opacity(dim)
            ForEach(Array(layout.hats.enumerated()), id: \.offset) { _, h in
                HatView(kind: hat, width: h.width)
                    .rotationEffect(.degrees(h.angle), anchor: .bottom)
                    .position(x: h.center.x, y: h.center.y - h.width * 0.45)
                    .opacity(dim)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }
}

/// "santa" is drawn, anything else is an emoji. The frame is square-ish with the brim at the bottom.
struct HatView: View {
    let kind: String
    let width: CGFloat
    var body: some View {
        if kind == LyricsTheme.santa {
            Canvas { ctx, size in
                let w = size.width, h = size.height
                func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
                var cone = Path()
                cone.move(to: p(0.12, 0.80))
                cone.addCurve(to: p(0.60, 0.10), control1: p(0.16, 0.42), control2: p(0.34, 0.08))
                cone.addCurve(to: p(0.94, 0.46), control1: p(0.82, 0.10), control2: p(0.95, 0.26))
                cone.addCurve(to: p(0.74, 0.40), control1: p(0.88, 0.42), control2: p(0.82, 0.38))
                cone.addCurve(to: p(0.88, 0.80), control1: p(0.82, 0.52), control2: p(0.87, 0.66))
                cone.closeSubpath()
                ctx.fill(cone, with: .linearGradient(Gradient(colors: [Color(red: 0.95, green: 0.20, blue: 0.20), Color(red: 0.72, green: 0.05, blue: 0.10)]),
                                                     startPoint: p(0.3, 0.1), endPoint: p(0.7, 0.85)))
                var fold = Path()
                fold.move(to: p(0.74, 0.40)); fold.addQuadCurve(to: p(0.56, 0.30), control: p(0.66, 0.36))
                ctx.stroke(fold, with: .color(Color(red: 0.5, green: 0, blue: 0.05).opacity(0.5)), lineWidth: max(w * 0.03, 0.5))
                let fur = GraphicsContext.Shading.linearGradient(Gradient(colors: [.white, Color(red: 0.84, green: 0.89, blue: 0.97)]),
                                                                 startPoint: p(0.5, 0.35), endPoint: p(0.5, 1))
                ctx.fill(Path(roundedRect: CGRect(x: 0.02 * w, y: 0.74 * h, width: 0.96 * w, height: 0.24 * h), cornerRadius: 0.12 * h), with: fur)
                ctx.fill(Path(ellipseIn: CGRect(x: 0.80 * w, y: 0.40 * h, width: 0.24 * w - 0.04 * w, height: 0.22 * h)), with: fur)
            }
            .frame(width: width * 1.1, height: width * 0.95)
        } else {
            Text(kind).font(.system(size: width * 0.85)).fixedSize().frame(width: width * 1.1, height: width * 0.95, alignment: .bottom)
        }
    }
}

/// Snow piled up along the bottom of the window
struct GroundSnow: Shape {
    let amount: Double
    func path(in r: CGRect) -> Path {
        let h = min(CGFloat(10 + amount * 0.7), r.height * 0.4)
        func hill(_ x: CGFloat) -> CGFloat { 0.55 + 0.25 * sin(x / 95 + 0.6) + 0.12 * sin(x / 41 + 2) + 0.05 * sin(x / 17) }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        var x = r.minX
        while x <= r.maxX + 2 { p.addLine(to: CGPoint(x: min(x, r.maxX), y: r.maxY - h * hill(x))); x += 3 }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
