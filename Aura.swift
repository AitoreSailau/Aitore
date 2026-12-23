import Cocoa
import SwiftUI

// MARK: - "Mist" background of the lyrics
//
// Mist in several colours of the cover drifts behind the text and lights up a grid of small dots where
// it is dense. The dots have three colours and change places in straight rows, past each other. As in
// Flow.swift everything that moves is worked out once and then repeated endlessly by the render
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
    var dance: Double           // 0...100, how fast the dots change places; 0: they stand still
    var playing: Bool

    /// 0.3...2.5
    var speed: Float { Float(0.3 * pow(8.3, min(max(motion, 0), 100) / 100)) }
    /// Seconds for one turn of the dots, whatever the speed of the mist
    var turn: Double { (15 - 0.11 * min(max(dance, 0), 100)) * Double(speed) }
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
            for s in Self.shifts {
                let lit = CALayer(), mask = CALayer()
                for var c in Self.mist {
                    c = Cloud(center: c.center, sway: c.sway, radius: c.radius, angle: c.angle, seconds: c.seconds, phase: c.phase + s.phase, hue: c.hue + s.hue, alpha: 1)
                    add(c, to: lit, bright: true)
                }
                mask.anchorPoint = .zero
                lit.mask = mask
                root.addSublayer(lit)
                grids.append((lit, mask))
            }
            addPulses()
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
            for c in spots { c.frame = bounds }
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

        // MARK: Dots
        //
        // All dots together form one grid of small triangles, slanted like in print, in which the three
        // colours take turns. It falls into straight rows in three directions. The dots change places like
        // dancers: every other row goes one way, the rows between them the other way, each dot past its
        // neighbours by three places, where one of its own colour stood. So the grid is whole again, and
        // the next turn follows in the next direction. Rows never cross, so no two dots can touch.
        // Rows for every direction are laid out once and only shown in turn, all in one endless loop.

        private static let step: CGFloat = 6.06, slant: CGFloat = 0.82, dot: CGFloat = 1.45, rowHeight: CGFloat = 4
        private static let apart = step * sin(.pi / 3)          // between two rows

        /// Size and rows of the grids. A little larger than needed, resizing seldom has to do it again
        private func drawGrids() {
            guard bounds.width > 0, bounds.width > gridSize.width || bounds.height > gridSize.height else { return }
            gridSize = CGSize(width: (bounds.width / 150).rounded(.up) * 150, height: (bounds.height / 150).rounded(.up) * 150)
            let gap = 3 * Self.step, count = Int(hypot(gridSize.width, gridSize.height) / gap) + 5, length = CGFloat(count) * gap
            guard let ctx = CGContext(data: nil, width: Int((length * 2).rounded(.up)), height: Int(Self.rowHeight * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            for a in 0..<count {
                ctx.addEllipse(in: CGRect(x: (CGFloat(a) + 0.5) * gap - Self.dot, y: Self.rowHeight / 2 - Self.dot, width: 2 * Self.dot, height: 2 * Self.dot))
            }
            ctx.fillPath()
            guard let image = ctx.makeImage() else { return }
            let width = CGFloat(image.width) / 2
            let corners = [CGPoint.zero, CGPoint(x: gridSize.width, y: 0), CGPoint(x: 0, y: gridSize.height), CGPoint(x: gridSize.width, y: gridSize.height)]

            for (color, g) in grids.enumerated() {
                g.mask.bounds = CGRect(origin: .zero, size: gridSize)
                g.mask.position = .zero
                g.mask.sublayers = (0..<3).map { direction in
                    let set = CALayer(), angle = Self.slant + CGFloat(direction) * .pi / 3
                    let e = CGPoint(x: cos(angle), y: sin(angle)), n = CGPoint(x: -e.y, y: e.x)
                    let up = corners.map { $0.x * n.x + $0.y * n.y }, left = corners.map { $0.x * e.x + $0.y * e.y }.min()! - 1.2 * gap
                    let first = Int((up.min()! / Self.apart).rounded(.down)) - 1, last = Int((up.max()! / Self.apart).rounded(.up)) + 1
                    // How the colour changes from one dot to the next in the row, and from one row to the next
                    let along = direction % 2 == 0 ? 1 : 2, over = 3 - along
                    set.sublayers = (first...last).map { b in
                        let place = ((along * (color - over * b)) % 3 + 3) % 3           // of the first dot of this colour
                        let offset = CGFloat(place) * Self.step + CGFloat(b) * Self.step / 2
                        let start = ((left - offset) / gap).rounded(.down) * gap + offset
                        let l = CALayer()
                        l.contents = image
                        l.contentsScale = 2
                        l.bounds = CGRect(x: 0, y: 0, width: width, height: Self.rowHeight)
                        l.anchorPoint = CGPoint(x: gap / 2 / width, y: 0.5)              // the first dot
                        l.position = CGPoint(x: start * e.x + CGFloat(b) * Self.apart * n.x, y: start * e.y + CGFloat(b) * Self.apart * n.y)
                        l.setAffineTransform(CGAffineTransform(rotationAngle: angle))
                        l.setValue(b, forKey: "row")
                        return l
                    }
                    return set
                }
            }
            if let s = style { dance(s) }
        }

        /// The endless loop: three turns, in each of them only the rows of its direction are shown
        private func dance(_ s: AuraStyle) {
            let on = s.dance > 0, turn = s.turn, loop = turn * 3, steps = 90
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for g in grids {
                for (direction, set) in (g.mask.sublayers ?? []).enumerated() {
                    set.removeAnimation(forKey: "show")
                    set.opacity = direction == 0 ? 1 : 0
                    if on {
                        let show = CAKeyframeAnimation(keyPath: "opacity")
                        show.calculationMode = .discrete
                        show.values = (0..<3).map { $0 == direction ? 1 : 0 }
                        show.keyTimes = [0, NSNumber(value: 1.0 / 3), NSNumber(value: 2.0 / 3), 1]
                        repeatForever(show, loop, on: set, "show")
                    }
                    let angle = Self.slant + CGFloat(direction) * .pi / 3
                    let e = CGPoint(x: cos(angle), y: sin(angle)), n = CGPoint(x: -e.y, y: e.x)
                    let rows = set.sublayers ?? [], middle = (gridSize.width / 2) * n.x + (gridSize.height / 2) * n.y
                    for (k, l) in rows.enumerated() {
                        l.removeAnimation(forKey: "dance")
                        guard on, let b = l.value(forKey: "row") as? Int else { continue }
                        // One row after another, like a hand passing over them; all are at rest when the turn ends
                        let late = 0.24 * Double(k) / Double(max(rows.count, 1))
                        let way: CGFloat = (b % 2 == 0 ? 1 : -1) * 3 * Self.step, out = (CGFloat(b) * Self.apart - middle) * 0.07
                        let a = CAKeyframeAnimation(keyPath: "position")
                        let at = { (t: Double) -> NSValue in
                            let p = min(max((t - 0.02 - late) / 0.68, 0), 1), glide = CGFloat(p * p * p * (p * (6 * p - 15) + 10)), swell = CGFloat(pow(sin(.pi * p), 2))
                            return NSValue(point: CGPoint(x: way * glide * e.x + out * swell * n.x, y: way * glide * e.y + out * swell * n.y))
                        }
                        // Moves in its own third of the loop. At its end the row has come to a place that looks the same
                        a.values = (0...steps).map { at(Double($0) / Double(steps)) } + [at(1)]
                        a.keyTimes = (0...steps).map { NSNumber(value: (Double(direction) + Double($0) / Double(steps)) / 3) } + [1]
                        if direction > 0 { a.values?.insert(at(0), at: 0); a.keyTimes?.insert(0, at: 0) }
                        a.isAdditive = true
                        repeatForever(a, loop, on: l, "dance")
                    }
                }
            }
            CATransaction.commit()
        }

        private func repeatForever(_ a: CAAnimation, _ seconds: Double, on l: CALayer, _ key: String) {
            a.duration = seconds
            a.beginTime = 0.001          // the same clock for all of them, whenever they were made
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            l.add(a, forKey: key)
        }

        // MARK: Pulse

        private static let pulses = 3, loop = 46.0
        /// Soft spots in which the dots glow up and fade, now here, now there. The places are drawn by lot
        /// once, for a loop long enough that nobody notices the repetition
        private func addPulses() {
            for k in 0..<Self.pulses {
                var times: [NSNumber] = [0], places: [CGPoint] = [], opacity: [Float] = [0], t = Double.random(in: 0...4) + Double(k)
                while t < Self.loop - 6 {
                    let length = Double.random(in: 1.8...3.2)
                    places.append(CGPoint(x: .random(in: 0.08...0.92), y: .random(in: 0.08...0.92)))
                    times += [t, t + length * 0.4, t + length].map { NSNumber(value: $0 / Self.loop) }
                    opacity += [0, .random(in: 0.35...0.75), 0]
                    t += length + .random(in: 0.6...5)
                }
                times.append(1); opacity.append(0)
                // The spot jumps to its next place while it is dark
                let hops = places.indices.map { i in i == 0 ? 0 : (times[3 * i].doubleValue + times[3 * i + 1].doubleValue) / 2 }.map { NSNumber(value: $0) } + [1]
                let radius = CGFloat.random(in: 0.10...0.17)
                for g in grids {
                    let c = CAGradientLayer()
                    c.type = .radial
                    c.colors = [0.8, 0.45, 0].map { CGColor(red: 1, green: 1, blue: 1, alpha: $0) }
                    c.opacity = 0
                    let glow = CAKeyframeAnimation(keyPath: "opacity")
                    glow.values = opacity; glow.keyTimes = times
                    let start = CAKeyframeAnimation(keyPath: "startPoint"), end = CAKeyframeAnimation(keyPath: "endPoint")
                    start.values = places.map { NSValue(point: $0) }
                    end.values = places.map { NSValue(point: CGPoint(x: $0.x + radius, y: $0.y + radius)) }
                    for a in [start, end] { a.calculationMode = .discrete; a.keyTimes = hops }
                    for (key, a) in [("glow", glow), ("start", start), ("end", end)] {
                        a.duration = Self.loop
                        a.repeatCount = .infinity
                        a.isRemovedOnCompletion = false
                        c.add(a, forKey: key)
                    }
                    g.lit.addSublayer(c)
                    spots.append(c)
                }
            }
        }
        private var spots: [CAGradientLayer] = []

        // MARK: Colours

        func set(_ s: AuraStyle) {
            guard s != style else { return }
            let old = style
            style = s
            if old?.palette != s.palette || old?.round != s.round { recolor(s, animated: old != nil) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for g in grids { g.lit.opacity = Float(s.dots / 100); g.lit.isHidden = s.dots <= 0 }
            CATransaction.commit()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for c in spots { c.isHidden = s.dance <= 0 }
            CATransaction.commit()
            if old == nil || old!.turn != s.turn || (old!.dance > 0) != (s.dance > 0) { dance(s) }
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
