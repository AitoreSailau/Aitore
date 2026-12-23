import Cocoa
import SwiftUI

// MARK: - "Mist" background of the lyrics
//
// Mist in several colours of the cover drifts behind the text and lights up a grid of small dots where
// it is dense. The dots are three grids, one in the gaps of the other and each in its own colour, which makes them
// shimmer; now and then the water is cut and waves run away from the line. As in Flow.swift everything that moves is a Core Animation animation, played by the render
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
    var wave: Double            // 0...100, how high the waves in the dots go; 0: no waves and no pulse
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

        /// Size and picture of the rows. A little larger than needed, resizing seldom has to do it again
        private func drawGrids() {
            let need = CGSize(width: bounds.width + 6 * Self.step, height: bounds.height + 6 * Self.step)
            guard bounds.width > 0, need.width > gridSize.width || need.height > gridSize.height else { return }
            let size = CGSize(width: (need.width / 200).rounded(.up) * 200, height: (need.height / 200).rounded(.up) * 200)
            let r: CGFloat = 1.45, count = Int(hypot(size.width, size.height) / Self.step) + 4, length = CGFloat(count) * Self.step
            guard let ctx = CGContext(data: nil, width: Int(length * 2), height: Int(Self.rowHeight * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.scaleBy(x: 2, y: 2)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            for a in 0..<count { ctx.addEllipse(in: CGRect(x: (CGFloat(a) + 0.5) * Self.step - r, y: Self.rowHeight / 2 - r, width: 2 * r, height: 2 * r)) }
            ctx.fillPath()
            guard let image = ctx.makeImage() else { return }
            gridSize = size
            row = (image, count)
            wavesEnd = 0
            layRows(0)
        }

        private static let rowHeight: CGFloat = 4
        private var row: (image: CGImage, dots: Int)?

        /// Every row of dots is a layer of its own, all with the same picture: so a wave can run through
        /// them. The dots form triangles, which makes rows in three directions: the same grid can be cut
        /// into rows along any of them, and nobody sees the change while it is at rest
        private func layRows(_ direction: Int) {
            guard let row = row else { return }
            let angle = Self.slant + CGFloat(direction) * .pi / 3
            let e = CGPoint(x: cos(angle), y: sin(angle)), n = CGPoint(x: -e.y, y: e.x), apart = Self.step * sin(.pi / 3)
            let corners = [CGPoint.zero, CGPoint(x: gridSize.width, y: 0), CGPoint(x: 0, y: gridSize.height), CGPoint(x: gridSize.width, y: gridSize.height)]
            let up = corners.map { $0.x * n.x + $0.y * n.y }, left = corners.map { $0.x * e.x + $0.y * e.y }.min()!
            let first = Int((up.min()! / apart).rounded(.down)), last = Int((up.max()! / apart).rounded(.up))
            rowAngle = angle
            for g in grids {
                g.mask.bounds = CGRect(origin: .zero, size: gridSize)
                g.mask.sublayers = (first...last).map { b in
                    // Each row starts half a step after the one below
                    let l = CALayer(), shift = CGFloat(b) * Self.step / 2, along = ((left - shift) / Self.step).rounded(.down) * Self.step + shift
                    l.contents = row.image
                    l.contentsScale = 2
                    l.bounds = CGRect(x: 0, y: 0, width: CGFloat(row.dots) * Self.step, height: Self.rowHeight)
                    l.anchorPoint = CGPoint(x: 0.5 / CGFloat(row.dots), y: 0.5)        // the first dot
                    l.position = CGPoint(x: along * e.x + CGFloat(b) * apart * n.x, y: along * e.y + CGFloat(b) * apart * n.y)
                    l.setAffineTransform(CGAffineTransform(rotationAngle: angle))
                    return l
                }
            }
        }

        // MARK: Waves

        private var rowAngle: CGFloat = 0
        private var timer: Timer?
        private var wavesEnd: CFTimeInterval = 0         // in the time of `root`
        private static let spread = 105.0, lasting = 5.5       // points a second; seconds one row takes to calm down

        /// Now and then, never twice after the same time. Nothing is computed between two waves
        private func schedule(first: Bool = false) {
            timer?.invalidate(); timer = nil
            guard let s = style, s.playing, s.wave > 0 else { return }
            let wait = first ? 2.5 : Double.random(in: 9...17) / Double(max(s.speed, 0.3))
            timer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                if self.window?.occlusionState.contains(.visible) == true { self.cut() }
                self.schedule()
            }
            timer?.tolerance = 0.5
        }
        deinit { timer?.invalidate() }

        /// The water is cut along one long line: the rows part from it, and waves run away on both sides,
        /// lower and lower
        private func cut() {
            let now = root.convertTime(CACurrentMediaTime(), from: nil)
            guard let s = style, row != nil, now >= wavesEnd, bounds.width > 0 else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            layRows(Int.random(in: 0..<3))
            let n = CGPoint(x: -sin(rowAngle), y: cos(rowAngle))
            let from = CGPoint(x: bounds.width * .random(in: 0.25...0.75), y: bounds.height * .random(in: 0.25...0.75))
            let high = CGFloat(s.wave) / 100 * 13 * .random(in: 0.75...1.1), steps = 44
            var end = now
            for g in grids {
                for l in g.mask.sublayers ?? [] {
                    let d = (l.position.x + g.mask.position.x - from.x) * n.x + (l.position.y + g.mask.position.y - from.y) * n.y
                    let a = CAKeyframeAnimation(keyPath: "position"), far = high / (1 + abs(d) / 300) * (d < 0 ? -1 : 1)
                    a.values = (0...steps).map { k -> NSValue in
                        // Always away from the line, never across it: so the dots can't run into each other
                        let t = Double(k) / Double(steps) * Self.lasting
                        let rest = 1 - pow(t / Self.lasting, 3)
                        let h = far * CGFloat(exp(-t / 1.9) * (1 - cos(2 * .pi * t / 1.8)) / 2 * rest)
                        return NSValue(point: CGPoint(x: h * n.x, y: h * n.y))
                    }
                    a.isAdditive = true
                    a.duration = Self.lasting
                    a.beginTime = now + Double(abs(d)) / Self.spread
                    end = max(end, a.beginTime + Self.lasting)
                    l.add(a, forKey: "wave")
                }
            }
            wavesEnd = end
            shine(from, now)
            CATransaction.commit()
        }

        /// Light on the crests: a line that shoots out along the cut, then two fronts that move apart
        private func shine(_ from: CGPoint, _ now: CFTimeInterval) {
            let side = 2 * hypot(bounds.width, bounds.height), seconds = Double(side / 2) / Self.spread, width = 0.05
            let flip = Bool.random()
            for g in grids {
                let c = CAGradientLayer()
                c.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                c.position = from
                c.setAffineTransform(CGAffineTransform(rotationAngle: rowAngle + (flip ? .pi : 0)))
                c.startPoint = CGPoint(x: 0.5, y: 0); c.endPoint = CGPoint(x: 0.5, y: 1)
                let clear = CGColor(red: 1, green: 1, blue: 1, alpha: 0), white = CGColor(red: 1, green: 1, blue: 1, alpha: 0.45)
                c.colors = [clear, white, clear, clear, white, clear]
                c.opacity = 0
                let at = { (p: Double) -> [NSNumber] in
                    [0.5 - p - width, 0.5 - p, min(0.5 - p + width, 0.5), max(0.5 + p - width, 0.5), 0.5 + p, 0.5 + p + width].map { NSNumber(value: $0) }
                }
                c.locations = at(0)
                let move = CABasicAnimation(keyPath: "locations")
                move.fromValue = at(0); move.toValue = at(0.5)
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 0.55, 0]; fade.keyTimes = [0, 0.07, 0.4, 1]
                let grow = CABasicAnimation(keyPath: "bounds.size.width")
                grow.fromValue = 0; grow.toValue = side
                grow.duration = 1.1; grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
                let all = CAAnimationGroup()
                all.animations = [move, fade, grow]
                all.duration = seconds
                all.beginTime = now
                c.add(all, forKey: "shine")
                g.lit.sublayers?.filter { $0.name == "shine" }.forEach { $0.removeFromSuperlayer() }
                c.name = "shine"
                g.lit.addSublayer(c)
            }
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
            for c in spots { c.isHidden = s.wave <= 0 }
            CATransaction.commit()
            run(s.playing ? s.speed : 0)
            if old?.playing != s.playing || (old?.wave ?? 0 > 0) != (s.wave > 0) { schedule(first: true) }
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
