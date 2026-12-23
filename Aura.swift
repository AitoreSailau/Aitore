import Cocoa
import SwiftUI

// MARK: - "Mist" background of the lyrics
//
// Mist in several colours of the cover drifts behind the text and lights up a grid of small dots where
// it is dense. The dots are three grids, one in the gaps of the other and each in its own colour, which makes them
// shimmer; now and then a wave runs through them. As in Flow.swift everything that moves is a Core Animation animation, played by the render
// server while music plays; on pause it stands still.

/// What lies behind the lyrics
enum LyricsBackdrop: Int, CaseIterable {
    case mist, flow, plain
    var title: String { [tr("Туман с точками"), tr("Переливы"), tr("Один цвет")][rawValue] }
}

struct AuraStyle: Equatable {
    var palette: [NSColor]
    var dots: Double            // 0...100, how bright they are
    var pace: Double            // 0...100, how fast the colours change; 0: they stay
    var motion: Double          // 0...100, how fast the mist drifts
    var wave: Double            // 0...100, how high the waves in the dots go
    var playing: Bool

    /// 0.3...2.5
    var speed: Float { Float(0.3 * pow(8.3, min(max(motion, 0), 100) / 100)) }
    /// Seconds for one round through the colours of the cover, whatever the speed of the mist
    var round: Double? { pace <= 0 ? nil : (150 - 1.25 * min(pace, 100)) * Double(speed) }
}

struct AuraView: NSViewRepresentable {
    let style: AuraStyle

    /// A soft elongated cloud. Unit coordinates of its layer, y upwards
    private struct Cloud {
        let center: CGPoint, sway: CGSize, radius: CGSize, angle: CGFloat
        let seconds: Double, phase: Double, hue: Double
        var alpha: CGFloat = 1
    }

    final class AuraNSView: NSView {
        private static let mist = [
            Cloud(center: CGPoint(x: 0.42, y: 0.40), sway: CGSize(width: 0.16, height: 0.10), radius: CGSize(width: 0.42, height: 0.17), angle: -0.65, seconds: 19, phase: 0, hue: 0),
            Cloud(center: CGPoint(x: 0.64, y: 0.60), sway: CGSize(width: 0.13, height: 0.13), radius: CGSize(width: 0.36, height: 0.20), angle: -0.35, seconds: 25, phase: 0.4, hue: 0.33),
            Cloud(center: CGPoint(x: 0.36, y: 0.68), sway: CGSize(width: 0.15, height: 0.09), radius: CGSize(width: 0.30, height: 0.16), angle: 0.5, seconds: 31, phase: 0.7, hue: 0.66),
        ]
        /// Each grid of dots is lit by the same clouds, a moment earlier or later and in the next colour
        private static let shifts = [(phase: 0.0, hue: 0.0), (phase: 0.035, hue: 0.34), (phase: 0.07, hue: 0.67)]

        private let root = CALayer()
        private var clouds: [(layer: CAGradientLayer, cloud: Cloud, bright: Bool)] = []
        private let haze = CALayer()
        private var grids: [(lit: CALayer, mask: CALayer)] = []
        private var gridSize = CGSize.zero
        private var style: AuraStyle?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(root)
            root.addSublayer(haze)
            for c in Self.mist { add(c, to: haze, bright: false) }
            for (i, s) in Self.shifts.enumerated() {
                let lit = CALayer(), mask = CALayer()
                for var c in Self.mist {
                    c = Cloud(center: c.center, sway: c.sway, radius: c.radius, angle: c.angle, seconds: c.seconds, phase: c.phase + s.phase, hue: c.hue + s.hue, alpha: 1)
                    add(c, to: lit, bright: true)
                }
                mask.anchorPoint = .zero
                lit.mask = mask
                root.addSublayer(lit)
                grids.append((lit, mask))
                creep(mask, i)
            }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func add(_ c: Cloud, to parent: CALayer, bright: Bool) {
            let g = CAGradientLayer()
            g.type = .radial
            g.locations = [0, 0.35, 0.7, 1]
            g.setAffineTransform(CGAffineTransform(rotationAngle: c.angle))
            wander(g, c)
            parent.addSublayer(g)
            clouds.append((g, c, bright))
        }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.frame = bounds
            haze.frame = bounds
            // Turned layers have to be larger than the window to cover its corners
            let side = hypot(bounds.width, bounds.height)
            for c in clouds {
                c.layer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                c.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            }
            for g in grids { g.lit.frame = bounds }
            drawGrids()
            CATransaction.commit()
        }

        // MARK: Movement

        /// Closed paths in unit coordinates, so resizing the window doesn't disturb them
        private func wander(_ g: CAGradientLayer, _ c: Cloud) {
            let n = 28
            var starts: [CGPoint] = [], ends: [CGPoint] = []
            for i in 0...n {
                let t = (Double(i) / Double(n) + c.phase) * 2 * .pi
                let p = CGPoint(x: c.center.x + c.sway.width * CGFloat(sin(t)), y: c.center.y + c.sway.height * CGFloat(sin(2 * t + 1)))
                let k = 1 + 0.18 * CGFloat(sin(t + 2))
                starts.append(p); ends.append(CGPoint(x: p.x + c.radius.width * k, y: p.y + c.radius.height * (2 - k)))
            }
            g.startPoint = starts[0]; g.endPoint = ends[0]
            for (key, v) in [("startPoint", starts), ("endPoint", ends)] {
                let a = CAKeyframeAnimation(keyPath: key)
                a.values = v.map { NSValue(point: $0) }
                a.calculationMode = .cubic
                a.duration = c.seconds
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                g.add(a, forKey: key)
            }
        }

        // The grid is slanted like in print. One step along either of these brings it onto itself
        private static let step: CGFloat = 10.5, slant: CGFloat = 0.30
        private static let along = CGPoint(x: step * cos(slant), y: step * sin(slant))
        private static let across = CGPoint(x: step * cos(slant + .pi / 3), y: step * sin(slant + .pi / 3))

        /// The grids stand in each other's gaps, so that no dots touch, and creep together by one step,
        /// over and over: the seam can't be seen
        private func creep(_ m: CALayer, _ i: Int) {
            let u = Self.along, v = Self.across, s = Self.step, third = CGFloat(i) / 3
            let start = CGPoint(x: -3 * s + (u.x + v.x) * third, y: -3 * s + (u.y + v.y) * third)
            m.position = start
            let a = CABasicAnimation(keyPath: "position")
            a.fromValue = NSValue(point: start)
            a.toValue = NSValue(point: CGPoint(x: start.x + u.x, y: start.y + u.y))
            a.duration = 12
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            m.add(a, forKey: "creep")

            // On top of that every colour goes round a tiny circle, a third of a turn after the one before:
            // neighbours come closer and part again, by at most half of the 3 points between them
            let turn = CAKeyframeAnimation(keyPath: "position"), n = 24, r: CGFloat = 0.95
            turn.values = (0...n).map { k -> NSValue in
                let t = 2 * CGFloat.pi * (CGFloat(k) / CGFloat(n) + third)
                return NSValue(point: CGPoint(x: r * cos(t), y: r * sin(t)))
            }
            turn.isAdditive = true
            turn.duration = 5
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            m.add(turn, forKey: "turn")
        }

        /// Every row of dots is a layer of its own, all with the same picture: so a wave can run through
        /// them. A little larger than needed, resizing seldom has to do it again
        private func drawGrids() {
            let need = CGSize(width: bounds.width + 6 * Self.step, height: bounds.height + 6 * Self.step)
            guard bounds.width > 0, need.width > gridSize.width || need.height > gridSize.height else { return }
            let size = CGSize(width: (need.width / 200).rounded(.up) * 200, height: (need.height / 200).rounded(.up) * 200)
            let u = Self.along, v = Self.across, r: CGFloat = 1.45, high: CGFloat = 4
            let dots = Int(size.width / u.x) + 3, length = CGFloat(dots) * Self.step
            guard let ctx = CGContext(data: nil, width: Int(length * 2), height: Int(high * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            for a in 0..<dots { ctx.addEllipse(in: CGRect(x: (CGFloat(a) + 0.5) * Self.step - r, y: high / 2 - r, width: 2 * r, height: 2 * r)) }
            ctx.fillPath()
            guard let image = ctx.makeImage() else { return }
            gridSize = size
            // Distance between two rows along a vertical line; the rows rise to the right
            let gap = v.y - v.x * u.y / u.x
            let first = -Int(size.width * u.y / u.x / gap) - 2, last = Int(size.height / gap) + 2
            for g in grids {
                g.mask.bounds = CGRect(origin: .zero, size: size)
                g.mask.sublayers = (first...last).map { b in
                    let l = CALayer(), start = ((-CGFloat(b) * v.x) / u.x).rounded(.down) - 1
                    l.contents = image
                    l.contentsScale = 2
                    l.bounds = CGRect(x: 0, y: 0, width: length, height: high)
                    l.anchorPoint = CGPoint(x: 0.5 / CGFloat(dots), y: 0.5)        // the first dot
                    l.position = CGPoint(x: start * u.x + CGFloat(b) * v.x, y: start * u.y + CGFloat(b) * v.y)
                    l.setAffineTransform(CGAffineTransform(rotationAngle: Self.slant))
                    l.allowsEdgeAntialiasing = false
                    return l
                }
            }
            makeWaves(style?.wave ?? 0)
        }

        // MARK: Waves

        private static let calm = 14.0, passing = 5.2       // seconds from one wave to the next; that one row is moving
        /// Now and then a wave runs up through the rows. Like water each dot moves on a flat ellipse, first
        /// more and then less, and comes to rest where it was. The path is worked out once and repeated
        private func makeWaves(_ amount: Double) {
            let high = CGFloat(amount) / 100 * 9, n = 96, speed = 115.0         // points, steps, points a second
            let path: [NSValue] = (0...n).map { k in
                let t = Double(k) / Double(n) * Self.calm
                guard t < Self.passing else { return NSValue(point: .zero) }
                let swell = CGFloat(pow(sin(.pi * t / Self.passing), 2)), turn = CGFloat(2 * .pi * t / 2.6)
                let up = high * swell * sin(turn), side = high * 0.6 * swell * cos(turn)
                return NSValue(point: CGPoint(x: side * cos(Self.slant) - up * sin(Self.slant), y: side * sin(Self.slant) + up * cos(Self.slant)))
            }
            let rows = Self.step * sin(.pi / 3)          // distance between two rows
            for (i, g) in grids.enumerated() {
                for (b, l) in (g.mask.sublayers ?? []).enumerated() {
                    l.removeAnimation(forKey: "wave")
                    guard amount > 0 else { continue }
                    let late = Double((CGFloat(b) + CGFloat(i) / 3) * rows) / speed
                    let a = CAKeyframeAnimation(keyPath: "position")
                    a.values = path
                    a.isAdditive = true
                    a.duration = Self.calm
                    a.timeOffset = Self.calm - late.truncatingRemainder(dividingBy: Self.calm)
                    a.beginTime = 0.001        // the same clock for all rows, whenever they were made
                    a.repeatCount = .infinity
                    a.isRemovedOnCompletion = false
                    l.add(a, forKey: "wave")
                }
            }
        }

        // MARK: Colours

        func set(_ s: AuraStyle) {
            guard s != style else { return }
            let old = style
            style = s
            if old?.palette != s.palette || old?.round != s.round { recolor(s, animated: old != nil) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for g in grids { g.lit.opacity = Float(s.dots / 100); g.lit.isHidden = s.dots <= 0 }
            CATransaction.commit()
            if old?.wave != s.wave { makeWaves(s.wave) }
            run(s.playing ? s.speed : 0)
        }

        /// The haze stays dark enough for the text on it, the dots shine; a grey cover stays grey
        private static func tone(_ c: NSColor, bright: Bool) -> NSColor {
            let c = Palette.rgb(c), b = c.brightnessComponent, s = c.saturationComponent
            return bright ? NSColor(deviceHue: c.hueComponent, saturation: min(s * 1.1, 0.8), brightness: max(b, 0.85), alpha: 1)
                          : NSColor(deviceHue: c.hueComponent, saturation: min(s, 0.7), brightness: min(max(b, 0.5), 0.7), alpha: 1)
        }

        private static let steps = 24
        private func recolor(_ s: AuraStyle, animated: Bool) {
            let ring = Palette.ring(s.palette)
            CATransaction.begin()
            if animated { CATransaction.setAnimationDuration(1.2) } else { CATransaction.setDisableActions(true) }
            for (g, c, bright) in clouds {
                let at = { (t: Double) -> [CGColor] in
                    let color = Self.tone(Palette.at(ring, CGFloat(c.hue + t)), bright: bright)
                    // Falls off like real mist, without a visible rim
                    return [1, 0.66, 0.24, 0].map { color.withAlphaComponent((bright ? 0.75 : 0.5) * $0).cgColor }
                }
                g.colors = at(0)
                g.removeAnimation(forKey: "colour")
                guard let round = s.round else { continue }
                let a = CAKeyframeAnimation(keyPath: "colors")
                a.values = (0...Self.steps).map { at(Double($0) / Double(Self.steps)) }
                a.duration = round
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                g.add(a, forKey: "colour")
            }
            CATransaction.commit()
        }

        /// Changes how fast time runs in here, 0 on pause. Everything goes on from where it is
        private func run(_ speed: Float) {
            guard root.speed != speed, let parent = layer else { return }
            let now = CACurrentMediaTime(), local = root.convertTime(now, from: nil)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.speed = speed
            root.beginTime = parent.convertTime(now, from: nil)
            root.timeOffset = local
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> AuraNSView { AuraNSView(frame: .zero) }
    func updateNSView(_ v: AuraNSView, context: Context) { v.set(style) }
}
