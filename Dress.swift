import Cocoa
import SwiftUI
import Combine

// MARK: - The island dressed by the lyrics theme
//
// While a song with a theme plays, the island wears what the theme puts on the letters: its hat hangs
// on the corner of the cover and its snow lies along the bottom. Nothing here moves by itself.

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

/// A snowdrift along the bottom of the island, under the buttons. It fills its frame
struct IslandSnow: Shape {
    func path(in r: CGRect) -> Path {
        func hill(_ x: CGFloat) -> CGFloat { 0.62 + 0.24 * sin(x / 58 + 0.9) + 0.10 * sin(x / 23 + 2.2) + 0.04 * sin(x / 9) }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        var x = r.minX
        while x <= r.maxX + 2 {
            // Blown up a little towards both sides
            let side = abs((x - r.midX) / max(r.width / 2, 1))
            p.addLine(to: CGPoint(x: min(x, r.maxX), y: r.maxY - r.height * min(hill(x) * (0.85 + 0.3 * side * side), 1)))
            x += 2
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
