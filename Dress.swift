import Cocoa
import SwiftUI
import Combine

// MARK: - The island dressed by the lyrics theme
//
// While a song with a theme plays, the island wears what the theme puts on the letters: its hat hangs
// on the corner of the cover and its snow lies on the progress bar. Nothing here moves by itself.

struct IslandDress: Equatable {
    var hat = ""            // like LyricsTheme.letterHat
    var snow = false

    init(_ t: LyricsTheme?) {
        guard let t = t, t.onIsland else { return }
        if t.letterHatAmount > 0 { hat = t.letterHat }
        snow = (t.textSnow != .none && t.textSnowAmount > 0) || t.groundSnow > 0
    }
}

/// A hat on the top left corner of the cover
struct CoverHat: View {
    let kind: String
    let size: CGFloat           // of the cover
    var low = false             // little room above the cover: the hat is smaller and pulled down
    private static var cache: [String: NSImage] = [:]

    private static func image(_ kind: String, _ width: CGFloat) -> NSImage? {
        let key = "\(kind)\u{1}\(Int(width * 4))"
        if let i = cache[key] { return i }
        guard let cg = HatArt.picture(kind, width: width) else { return nil }
        let i = NSImage(cgImage: cg, size: NSSize(width: width * 2, height: width * 2))
        if cache.count > 20 { cache.removeAll() }
        cache[key] = i
        return i
    }

    var body: some View {
        let w = size * (low ? 0.55 : 0.6)
        if let i = Self.image(kind, w) {
            Image(nsImage: i)
                .rotationEffect(.degrees(-24))
                .shadow(color: .black.opacity(0.45), radius: size * 0.03, y: size * 0.02)
                // The brim, in the middle of the picture, sits across the corner
                .position(x: size * (low ? 0.27 : 0.23), y: size * (low ? 0.36 : 0.13))
                .frame(width: size, height: size)
                .allowsHitTesting(false)
        }
    }
}

/// Snow lying on a horizontal bar whose top edge is the top of the rectangle. It grows upwards out of it.
struct BarSnow: Shape {
    var height: CGFloat = 6
    func path(in r: CGRect) -> Path {
        // Slow waves of different lengths: drifts of different heights with a few thin places between them
        func wave(_ x: CGFloat) -> CGFloat {
            0.5 + 0.27 * sin(x / 17 + 0.8) + 0.16 * sin(x / 7.3 + 2.1) + 0.12 * sin(x / 41)
        }
        func drip(_ x: CGFloat) -> CGFloat { pow(max(sin(x / 5.2 + 1.5 * sin(x / 23)), 0), 3) }
        func edge(_ x: CGFloat) -> CGFloat {          // rounded ends
            let d = min(x - r.minX, r.maxX - x) / 7
            return d >= 1 ? 1 : sqrt(max(1 - (1 - d) * (1 - d), 0))
        }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + 0.6))
        var x = r.minX
        while x < r.maxX { p.addLine(to: CGPoint(x: x, y: r.minY + 0.4 - height * edge(x) * max(wave(x), 0.15))); x += 1 }
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + 0.6))
        while x > r.minX { p.addLine(to: CGPoint(x: min(x, r.maxX), y: r.minY + 0.6 + 1.6 * edge(min(x, r.maxX)) * drip(x))); x -= 1 }
        p.closeSubpath()
        return p
    }
}
