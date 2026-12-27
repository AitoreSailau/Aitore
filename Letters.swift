import Cocoa
import SwiftUI
import CoreText

// MARK: - Lyrics lines with snow lying on the letters and hats on some of them
//
// The line is laid out here with Core Text, so the exact outline of every letter is known. Layouts are
// cached: a line is measured once per size, and only colours change while a song plays.

/// Lines of one family, each with a weight and a width of its own
enum LineFonts: Int, CaseIterable {
    case same = 0, family, song
    var title: String { [tr("Одинаковый"), tr("Одна семья"), tr("Под песню")][rawValue] }
}

struct LineLook: Equatable {
    enum Width: Int { case compressed = -2, condensed, standard, expanded }
    var weight: NSFont.Weight
    var width: Width

    static let family: [LineLook] = [.init(weight: .light, width: .standard), .init(weight: .heavy, width: .condensed), .init(weight: .black, width: .expanded),
                                     .init(weight: .medium, width: .standard), .init(weight: .black, width: .compressed)]

    /// From calm to strong; the strong half is for the lines that come again, the chorus
    static func fitting(genre: String) -> [LineLook] {
        let g = genre.lowercased()
        func any(_ w: String...) -> Bool { w.contains { g.contains($0) } }
        if any("hip-hop", "hip hop", "rap", "trap") {
            return [.init(weight: .bold, width: .condensed), .init(weight: .heavy, width: .compressed), .init(weight: .black, width: .condensed), .init(weight: .black, width: .expanded)] }
        if any("metal", "rock", "punk", "alternative", "grunge", "indie") {
            return [.init(weight: .semibold, width: .condensed), .init(weight: .heavy, width: .condensed), .init(weight: .black, width: .compressed), .init(weight: .black, width: .standard)] }
        if any("electro", "dance", "house", "techno", "edm", "drum") {
            return [.init(weight: .light, width: .expanded), .init(weight: .medium, width: .standard), .init(weight: .black, width: .expanded), .init(weight: .heavy, width: .compressed)] }
        if any("ambient", "new age", "classical", "soundtrack", "instrumental", "piano", "singer", "jazz", "blues", "soul", "r&b", "vocal", "easy", "chanson") {
            return [.init(weight: .light, width: .standard), .init(weight: .regular, width: .expanded), .init(weight: .medium, width: .condensed), .init(weight: .semibold, width: .standard)] }
        return [.init(weight: .light, width: .standard), .init(weight: .medium, width: .standard), .init(weight: .heavy, width: .condensed), .init(weight: .black, width: .expanded)]
    }

    /// A look for every line: always the same for the same song, never the same twice in a row
    static func cast(_ texts: [String], mode: LineFonts, genre: String) -> [LineLook?] {
        guard mode != .same else { return texts.map { _ in nil } }
        let looks = mode == .family ? family : fitting(genre: genre)
        var count: [String: Int] = [:]
        for t in texts where !t.isEmpty { count[t, default: 0] += 1 }
        var last = -1
        return texts.map { t in
            var hash = t.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
            hash ^= hash >> 32
            // Wide letters break a long line in two
            var some = Array(looks.indices).filter { t.count <= 24 || looks[$0].width != .expanded }
            if mode == .song { some = some.filter { (count[t] ?? 0) > 1 ? $0 >= looks.count / 2 : $0 <= looks.count / 2 } }
            if some.count > 1 { some.removeAll { $0 == last } }
            last = some.isEmpty ? 0 : some[Int(hash % UInt64(some.count))]
            return looks[last]
        }
    }

    /// Before macOS 13 only the weight changes
    func font(_ size: CGFloat) -> NSFont {
        if #available(macOS 13, *) {
            let w: NSFont.Width = width == .compressed ? .compressed : width == .condensed ? .condensed : width == .expanded ? .expanded : .standard
            return .systemFont(ofSize: size, weight: weight, width: w)
        }
        return .systemFont(ofSize: size, weight: weight)
    }
}

final class LetterLayout {
    struct Hat { let center: CGPoint; let width: CGFloat; let angle: Double }      // center of the brim

    let size: CGSize
    let pad: CGFloat            // room around the line for hats, snow and glyphs that stick out
    let rows: [(CTLine, CGPoint)]       // y grows downwards
    let snow: CGPath
    let hats: [Hat]

    private init(size: CGSize, pad: CGFloat, rows: [(CTLine, CGPoint)], snow: CGPath, hats: [Hat]) {
        self.size = size; self.pad = pad; self.rows = rows; self.snow = snow; self.hats = hats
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

    static func make(_ text: String, theme t: LyricsTheme, fontSize: CGFloat, width: CGFloat, centered: Bool, look: LineLook? = nil) -> LetterLayout {
        let width = max(width, 20)
        let key = "\(text)|\(fontSize)|\(Int(width))|\(centered)|\(t.face)|\(t.textSnow)|\(Int(t.textSnowAmount))|\(t.letterHat.isEmpty)|\(Int(t.letterHatAmount))|\(look.map { "\($0.weight.rawValue),\($0.width.rawValue)" } ?? "")" as NSString
        if let c = cache.object(forKey: key) { return c }

        let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
        let design: NSFontDescriptor.SystemDesign
        switch t.face {
        case .rounded: design = .rounded
        case .regular: design = .default
        case .serif: design = .serif
        case .mono: design = .monospaced
        }
        // A theme with a serif or typewriter face keeps it
        var look = look
        if t.textSnow != .none, let w = look?.weight { look?.weight = NSFont.Weight(max(w.rawValue, NSFont.Weight.semibold.rawValue)) }     // thin letters vanish under snow
        let own = t.face == .rounded || t.face == .regular ? look?.font(fontSize) : nil
        let font = own ?? base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? base
        let string = NSAttributedString(string: text, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true])
        let setter = CTTypesetterCreateWithAttributedString(string)
        let hatted = !t.letterHat.isEmpty && t.letterHatAmount > 0
        let snowy = t.textSnow != .none && t.textSnowAmount > 0
        let headroom = hatted ? fontSize * 0.34 : snowy && t.textSnow != .under ? fontSize * 0.14 : 0
        let height = font.ascender - font.descender + font.leading
        let footroom = snowy && t.textSnow != .top ? fontSize * 0.08 : 0

        let snow = CGMutablePath()
        var rows: [(CTLine, CGPoint)] = []
        var hats: [Hat] = []
        var dice = Dice(text)
        var start = 0, y: CGFloat = 0
        while start < string.length {
            let n = max(CTTypesetterSuggestLineBreak(setter, start, Double(width)), 1)
            let line = CTTypesetterCreateLine(setter, CFRange(location: start, length: n))
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
            let x0 = centered ? max((width - w) / 2, 0) : 0
            let baseline = y + headroom + font.ascender
            rows.append((line, CGPoint(x: x0, y: baseline)))
            let path = CGMutablePath()
            var letters: [CGRect] = []
            if snowy || hatted { for run in CTLineGetGlyphRuns(line) as! [CTRun] {
                let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: 0)
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let f = attrs[kCTFontAttributeName as String] as! CTFont
                var g = [CGGlyph](repeating: 0, count: count), p = [CGPoint](repeating: .zero, count: count), idx = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(run, all, &g); CTRunGetPositions(run, all, &p); CTRunGetStringIndices(run, all, &idx)
                if CTFontGetSymbolicTraits(f).contains(.traitColorGlyphs) { continue }        // emoji have no outline
                for i in 0..<count {
                    guard let o = CTFontCreatePathForGlyph(f, g[i], nil), !o.isEmpty else { continue }
                    let m = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x0 + p[i].x, ty: baseline - p[i].y)
                    path.addPath(o, transform: m)
                    let ch = (text as NSString).substring(with: NSRange(location: idx[i], length: 1))
                    if ch.rangeOfCharacter(from: .alphanumerics) != nil { letters.append(o.boundingBoxOfPath.applying(m)) }
                }
            } }
            if snowy, !path.isEmpty { addSnow(to: snow, on: path, theme: t, fontSize: fontSize, baseline: baseline, dice: &dice) }
            if hatted { hats += chooseHats(letters, amount: CGFloat(t.letterHatAmount) / 100, fontSize: fontSize, dice: &dice) }
            y += headroom + height + footroom
            start += n
        }
        let out = LetterLayout(size: CGSize(width: width, height: y.rounded(.up)), pad: (fontSize * 0.5).rounded(.up), rows: rows, snow: snow, hats: hats)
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

// MARK: Pictures

extension LetterLayout {
    var hasExtras: Bool { !snow.isEmpty || !hats.isEmpty }

    /// The text at twice the size, with `pad` on every side
    func picture(color: CGColor) -> CGImage? {
        draw { ctx in
            ctx.setFillColor(color)
            ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for (line, origin) in rows {
                ctx.textPosition = origin
                CTLineDraw(line, ctx)
            }
        }
    }

    /// Snow and hats
    func extras(hat: String) -> CGImage? {
        draw { ctx in
            if !snow.isEmpty {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: -1.2), blur: 1.5, color: CGColor(red: 0.2, green: 0.3, blue: 0.5, alpha: 0.4))
                ctx.setFillColor(CGColor(red: 0.95, green: 0.97, blue: 1, alpha: 1))
                ctx.addPath(snow); ctx.fillPath()
                ctx.restoreGState()
            }
            for h in hats { HatArt.draw(hat, h, in: ctx) }
        }
    }

    /// y grows downwards, the line's origin is at (pad, pad)
    private func draw(_ body: (CGContext) -> Void) -> CGImage? {
        let w = Int(((size.width + 2 * pad) * 2).rounded(.up)), h = Int(((size.height + 2 * pad) * 2).rounded(.up))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 2, y: -2); ctx.translateBy(x: pad, y: pad)
        body(ctx)
        return ctx.makeImage()
    }
}

/// "santa" is drawn, anything else is an emoji
enum HatArt {
    /// One hat on a square picture twice its width, the middle of the brim in the centre
    static func picture(_ kind: String, width: CGFloat) -> CGImage? {
        let side = width * 2, k: CGFloat = 3, px = Int((side * k).rounded(.up))
        guard px > 0, let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(px)); ctx.scaleBy(x: k, y: -k)
        draw(kind, .init(center: CGPoint(x: side / 2, y: side / 2), width: width, angle: 0), in: ctx)
        return ctx.makeImage()
    }

    static func draw(_ kind: String, _ h: LetterLayout.Hat, in ctx: CGContext) {
        let w = h.width * 1.1, t = h.width * 0.95
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: h.center.x, y: h.center.y + h.width * 0.025)
        ctx.rotate(by: CGFloat(h.angle) * .pi / 180)
        ctx.translateBy(x: -w / 2, y: -t)
        guard kind == LyricsTheme.santa else {
            let font = CTFontCreateWithName("Apple Color Emoji" as CFString, h.width * 0.85, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: kind, attributes: [.font: font]))
            let lw = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            ctx.translateBy(x: (w - lw) / 2, y: t - CTFontGetDescent(font) * 0.6); ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = .identity
            ctx.textPosition = .zero
            CTLineDraw(line, ctx)
            return
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * t) }
        func gradient(_ a: [CGFloat], _ b: [CGFloat], _ from: CGPoint, _ to: CGPoint, _ path: CGPath) {
            let space = CGColorSpaceCreateDeviceRGB()
            let g = CGGradient(colorSpace: space, colorComponents: a + [1] + b + [1], locations: [0, 1], count: 2)!
            ctx.saveGState(); ctx.addPath(path); ctx.clip()
            ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            ctx.restoreGState()
        }
        let cone = CGMutablePath()
        cone.move(to: p(0.12, 0.80))
        cone.addCurve(to: p(0.60, 0.10), control1: p(0.16, 0.42), control2: p(0.34, 0.08))
        cone.addCurve(to: p(0.94, 0.46), control1: p(0.82, 0.10), control2: p(0.95, 0.26))
        cone.addCurve(to: p(0.74, 0.40), control1: p(0.88, 0.42), control2: p(0.82, 0.38))
        cone.addCurve(to: p(0.88, 0.80), control1: p(0.82, 0.52), control2: p(0.87, 0.66))
        cone.closeSubpath()
        gradient([0.95, 0.20, 0.20], [0.72, 0.05, 0.10], p(0.3, 0.1), p(0.7, 0.85), cone)
        ctx.setStrokeColor(CGColor(red: 0.5, green: 0, blue: 0.05, alpha: 0.5)); ctx.setLineWidth(max(w * 0.03, 0.5))
        ctx.move(to: p(0.74, 0.40)); ctx.addQuadCurve(to: p(0.56, 0.30), control: p(0.66, 0.36)); ctx.strokePath()
        let brim = CGPath(roundedRect: CGRect(x: 0.02 * w, y: 0.74 * t, width: 0.96 * w, height: 0.24 * t), cornerWidth: 0.12 * t, cornerHeight: 0.12 * t, transform: nil)
        let ball = CGPath(ellipseIn: CGRect(x: 0.80 * w, y: 0.40 * t, width: 0.20 * w, height: 0.22 * t), transform: nil)
        for f in [brim, ball] { gradient([1, 1, 1], [0.84, 0.89, 0.97], p(0.5, 0.35), p(0.5, 1), f) }
    }
}

// MARK: Views

enum SnowColor {
    static let fill = LinearGradient(colors: [.white, Color(red: 0.84, green: 0.91, blue: 1)], startPoint: .top, endPoint: .bottom)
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
