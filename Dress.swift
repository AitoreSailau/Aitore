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

/// A few small drifts on a horizontal bar whose top edge is the top of the rectangle. They only grow
/// upwards and leave most of the edge bare: the bar itself has to stay readable
struct BarSnow: Shape {
    var height: CGFloat = 3.6
    func path(in r: CGRect) -> Path {
        var p = Path()
        // Uneven steps and sizes, the same every time
        let gaps: [CGFloat] = [26, 40, 18, 52, 30, 44], widths: [CGFloat] = [34, 18, 46, 24, 38, 16]
        var x = r.minX + 5, n = 0
        while x + 12 < r.maxX - 5 {
            let w = min(widths[n % widths.count], r.maxX - 5 - x), h = height * (0.6 + 0.4 * w / 46)
            // One side steeper than the other, turned around every time
            let top = x + w * (n % 2 == 0 ? 0.36 : 0.64)
            p.move(to: CGPoint(x: x, y: r.minY + 0.3))
            p.addCurve(to: CGPoint(x: top, y: r.minY - h), control1: CGPoint(x: x + w * 0.10, y: r.minY - h * 0.35), control2: CGPoint(x: top - w * 0.18, y: r.minY - h))
            p.addCurve(to: CGPoint(x: x + w, y: r.minY + 0.3), control1: CGPoint(x: top + w * 0.18, y: r.minY - h), control2: CGPoint(x: x + w * 0.90, y: r.minY - h * 0.35))
            p.closeSubpath()
            x += w + gaps[n % gaps.count]; n += 1
        }
        return p
    }
}
