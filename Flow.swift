import Cocoa
import SwiftUI

// MARK: - Several colours of the cover: equalizer palette and flowing gradients
//
// Everything that moves here is a Core Animation animation: the render server plays it, the app does
// nothing per frame. It runs only while music plays.

/// How the equalizer bars are coloured
enum BarColors: Int, CaseIterable {
    case single, own, gradient
    var title: String { [tr("Один цвет"), tr("Свой у каждой полоски"), tr("Градиент")][rawValue] }
}

enum Palette {
    /// The palette as a closed ring of colours for gradients
    static func ring(_ palette: [NSColor]) -> [NSColor] {
        // Only RGB colours in here: asking a grey-scale NSColor for its red component raises an
        // exception, and one of those in the middle of a view update freezes the whole interface
        let p = palette.map { rgb($0) }
        guard let c = p.first else { return [white] }
        if p.count == 1 {
            // One colour on the cover: its own neighbours, so that there is something to see
            if c.saturationComponent < 0.1 { return [c, NSColor(deviceRed: 0.55, green: 0.55, blue: 0.55, alpha: 1)] }
            return [c, shade(c, hue: 0.045, saturation: 0.75), c, shade(c, hue: -0.045, saturation: 1.1)]
        }
        var out: [NSColor] = []
        for (i, a) in p.enumerated() {
            let b = p[(i + 1) % p.count]
            out.append(a)
            // Red to green through a mix would show an orange that is not on the cover: go through a pale tint
            let d = abs(a.hueComponent - b.hueComponent)
            if min(d, 1 - d) > 0.17 { out.append(mix(mix(a, b, 0.5), white, 0.7)) }
        }
        return out
    }

    private static let white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
    static func rgb(_ c: NSColor) -> NSColor { c.usingColorSpace(.deviceRGB) ?? white }

    /// Colour at `t` (0...1, wraps) on a ring
    static func at(_ ring: [NSColor], _ t: CGFloat) -> NSColor {
        let x = (t - t.rounded(.down)) * CGFloat(ring.count), i = Int(x) % ring.count
        return mix(ring[i], ring[(i + 1) % ring.count], x - x.rounded(.down))
    }

    static func mix(_ x: NSColor, _ y: NSColor, _ t: CGFloat) -> NSColor {
        let a = rgb(x), b = rgb(y)
        return NSColor(deviceRed: a.redComponent + (b.redComponent - a.redComponent) * t,
                green: a.greenComponent + (b.greenComponent - a.greenComponent) * t,
                blue: a.blueComponent + (b.blueComponent - a.blueComponent) * t, alpha: 1)
    }

    private static func shade(_ c: NSColor, hue: CGFloat, saturation: CGFloat) -> NSColor {
        let h = c.hueComponent + hue
        return NSColor(deviceHue: h - h.rounded(.down), saturation: min(c.saturationComponent * saturation, 1),
                       brightness: c.brightnessComponent, alpha: 1)
    }
}

/// Colours of the equalizer bars; an equal value means nothing has to be redone
struct BarStyle: Equatable {
    var colors: BarColors = .single
    var palette: [NSColor] = [.systemGreen]
    /// Seconds for one round of the colours, nil: they stand still
    var round: Double?

    private static let steps = 24

    /// Colours a bar goes through in one round; one value when nothing moves
    func colors(bar i: Int, of count: Int) -> [CGColor] {
        let ring = Palette.ring(palette), pos = CGFloat(i) / CGFloat(max(count, 1))
        func around(_ start: CGFloat, _ colors: [NSColor]) -> [CGColor] {
            guard round != nil else { return [Palette.at(colors, start).cgColor] }
            return (0...Self.steps).map { Palette.at(colors, start + CGFloat($0) / CGFloat(Self.steps)).cgColor }
        }
        switch colors {
        case .single:
            let one = [palette.first ?? .white]
            return round == nil ? [one[0].cgColor] : around(0, Palette.ring(one))
        case .own:
            let set = palette.count > 1 ? palette : ring
            guard round != nil else { return [set[i % set.count].cgColor] }
            return (0...set.count).map { set[(i + $0) % set.count].cgColor }
        case .gradient:
            return around(pos, ring)
        }
    }
}

/// The palette for everything else: buttons, progress bar, background of the lyrics
struct FlowStyle: Equatable {
    var palette: [NSColor]
    var round: Double?
}

/// A horizontal gradient of the palette that slowly moves. Use it as a colour: clip or mask it.
struct FlowView: NSViewRepresentable {
    let style: FlowStyle
    var phase: Double = 0       // where on the ring it starts
    var span: Double = 1        // how much of the ring is visible at once

    final class GradientView: NSView {
        private let gradient = CAGradientLayer()
        private var current: (FlowStyle, Double, Double)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            layer?.addSublayer(gradient)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            gradient.frame = bounds
            CATransaction.commit()
        }

        func set(_ s: FlowStyle, _ phase: Double, _ span: Double) {
            if let c = current, c == (s, phase, span) { return }
            current = (s, phase, span)
            let ring = Palette.ring(s.palette), stops = span < 0.3 ? 3 : 12, steps = 24
            func colors(_ shift: Double) -> [CGColor] {
                (0..<stops).map { Palette.at(ring, CGFloat(phase + shift + span * Double($0) / Double(stops - 1))).cgColor }
            }
            gradient.colors = colors(0)
            gradient.removeAnimation(forKey: "flow")
            guard let round = s.round else { return }
            let a = CAKeyframeAnimation(keyPath: "colors")
            a.values = (0...steps).map { colors(Double($0) / Double(steps)) }
            a.duration = round
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            gradient.add(a, forKey: "flow")
        }
    }

    func makeNSView(context: Context) -> GradientView { GradientView(frame: .zero) }
    func updateNSView(_ v: GradientView, context: Context) { v.set(style, phase, span) }
}
