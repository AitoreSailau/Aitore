import Cocoa
import SwiftUI
import Metal
import QuartzCore

// MARK: - "Mist" background of the lyrics
//
// Mist in several colours of the cover drifts behind the text and lights up a grid of small dots where
// it is dense. The dots change places in straight rows, past each other, and now and then waves like on
// water run through them. A wave moves every dot a little differently, which layers can't do, so a small
// Metal shader draws all of this: the graphics chip works out every point from the time alone. It draws
// 30 pictures a second, and on request everything moves to the music (Beat.swift). It runs only while music plays and the window can be seen; on pause it stands still.

/// What lies behind the lyrics
enum LyricsBackdrop: Int, CaseIterable {
    case mist, flow, plain
    var title: String { [tr("Туман с точками"), tr("Переливы"), tr("Один цвет")][rawValue] }
}

/// Everything from 0 to 100
struct AuraStyle: Equatable {
    var palette: [NSColor]
    var dots: Double            // brightness of the dots
    var pace: Double            // how fast the colours change; 0: they stay
    var motion: Double          // how fast the mist drifts
    var dance: Double           // how fast the dots change places; 0: they don't
    var waves: Double           // height of the waves; 0: none
    var pulse: Double           // how strongly dots swell and glow here and there; 0: not at all
    var amount: Double          // of mist
    /// Strengths of what moves the background to the music; nil: it doesn't listen
    var listen: Listen?
    var playing: Bool

    struct Listen: Equatable { var all: Double, bass: Double, hits: Double, voice: Double, high: Double }

    /// Steps a second for the clocks of the shader
    var fogRate: Double { 0.3 * pow(8.3, min(max(motion, 0), 100) / 100) }
    var colorRate: Double { pace <= 0 ? 0 : 1 / (150 - 1.25 * min(pace, 100)) }
    var danceRate: Double { dance <= 0 ? 0 : 1 / (15 - 0.11 * min(dance, 100)) }
}

/// Pipeline and shader, made once for all windows
private final class MistShader {
    static let shared = MistShader()
    let device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState
    static let stops = 12

    private init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(),
              let lib = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "corner")
        p.fragmentFunction = lib.makeFunction(name: "mist")
        p.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let s = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        device = d; queue = q; pipeline = s
    }

    /// u[0] width, height, pixels per point, dots; u[1] the clocks: fog, colour, dance, waves;
    /// u[2] height of the waves, strength of the pulse, amount of mist, 1 when it listens to the music;
    /// u[3] bass, hits, voice, high notes; u[4...7] rings on the water: place, age, strength; then the ring
    /// of colours, 12 muted ones and 12 bright ones
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 corner(uint i [[vertex_id]]) {
        return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);
    }

    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * f * (f * (f * 6 - 15) + 10);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }
    static float fbm(float2 p) {
        return noise(p) * 0.55 + noise(p * 2.03 + 17.1) * 0.29 + noise(p * 4.1 + 5.3) * 0.16;
    }
    static float3 ring(constant float4 *c, float t) {
        float x = fract(t) * 12;
        int i = int(x) % 12;
        return mix(c[i].rgb, c[(i + 1) % 12].rgb, smoothstep(0.0, 1.0, fract(x)));
    }

    // Density and hue of the mist
    static float2 fog(float2 p, float t, float edge) {
        float2 q = p / 250;
        float2 w = float2(fbm(q * 0.9 + float2(0.045, 0.02) * t), fbm(q * 0.9 + float2(9.2, 3.7) - float2(0.03, 0.04) * t));
        float d = fbm(q * 1.15 + 1.9 * w + float2(0.02, -0.035) * t);
        return float2(smoothstep(edge, edge + 0.36, d), w.x * 1.1 + w.y * 0.6);
    }

    // A swell: a few bent crests that come from one side, uneven along their length, and run out on the
    // other. xy: how far it moves a dot, z: how high the water stands
    static float3 swell(float2 p, float2 size, float t, float n) {
        float2 mid = size / 2;
        float turn = hash(float2(n, 3.1)) * 6.2832, reach = length(mid);
        float2 dir = float2(cos(turn), sin(turn)), side = float2(-dir.y, dir.x);
        float along = dot(p - mid, dir), across = dot(p - mid, side);
        // The front is a wide arc with dents in it, and these change while it travels
        float bow = (hash(float2(n, 8.7)) - 0.5) * 0.0022;
        float age = t - n * 9.0 - hash(float2(n, 1.7)) * 3.5, wide = 105 + 50 * hash(float2(n, 5.5));
        float at = -reach - 2 * wide + 78 * age, rough = along + bow * across * across - at;
        if (abs(rough) > 2.2 * wide + 50) return float3(0);
        float s = along + bow * across * across + 75 * (noise(p / 150 + n * 7.3 + t * 0.10) - 0.5) + 26 * (noise(p / 58 - n * 3.1 - t * 0.16) - 0.5);
        float far = (s - at) / wide, swell = exp(-far * far);
        // Here higher, there lower, in places it dies away
        swell *= smoothstep(0.18, 0.75, noise(p / 120 + float2(n * 5.1, t * 0.12)));
        float wave = 100 + 35 * hash(float2(n, 2.2)), phase = 6.2832 * (s - 60 * age) / wave;
        float chop = 6.2832 * (dot(p - mid, normalize(dir + 0.55 * side)) + 40 * noise(p / 90 + n) - 52 * age) / (wave * 0.62);
        float2 move = dir * (cos(phase) + 0.22 * cos(chop)) + side * 0.35 * sin(phase * 0.5 + chop * 0.3);
        return float3(move, sin(phase) + 0.25 * sin(chop)) * swell * (0.75 + 0.4 * hash(float2(n, 6.4)));
    }

    fragment float4 mist(float4 px [[position]], constant float4 *u [[buffer(0)]]) {
        float2 size = u[0].xy, p = px.xy / u[0].z;
        float fogTime = u[1].x, hueTime = u[1].y, dance = u[1].z, t = u[1].w, high = u[2].x, beat = u[2].y;
        float amount = u[2].z, listens = u[2].w, bass = u[3].x, hit = u[3].y, voice = u[3].z, treble = u[3].w;
        constant float4 *haze = u + 8, *bright = u + 20;

        // Water: two swells may cross, and it is never quite still
        float3 water = float3(0);
        if (high > 0) {
            float n = floor(t / 9.0);
            water = swell(p, size, t, n) + swell(p, size, t, n - 1) + swell(p, size, t, n - 2);
            water.xy += 0.22 * float2(sin(p.y / 34 + t * 0.7 + 2 * noise(p / 110)), cos(p.x / 39 - t * 0.6 + 2 * noise(p / 95 + 4)));
        }
        float2 g = p - water.xy * high * 6.5;
        // A kick of the bass drops a stone into the water
        float splash = 0;
        for (int i = 4; i < 8; i++) {
            if (u[i].w <= 0) continue;
            float2 v = p - u[i].xy;
            float d = length(v) + 14 * (noise(p / 60 + float(i)) - 0.5), age = u[i].z, front = (d - 190 * age) / (26 + 30 * age);
            float ring = exp(-front * front) * exp(-1.9 * age) * u[i].w * smoothstep(0.0, 0.12, age);
            splash += ring;
            g -= normalize(v + 0.001) * ring * 5.5 * cos(front * 1.6);
        }

        // Rows of dots, see AuraNSView: every other row glides three places one way, the rest the other way
        const float step = 6.06, apart = step * 0.866025;
        float turn = floor(dance), now = dance - turn;
        int direction = int(turn) % 3;
        float angle = 0.82 + float(direction) * 1.0471976;
        float2 e = float2(cos(angle), sin(angle)), across = float2(-e.y, e.x);
        float middle = dot(size / 2, across), span = length(size), y = dot(g, across);
        float late = 0.24 * clamp((y - middle) / span + 0.5, 0.0, 1.0);
        float open = sin(3.14159265 * clamp((now - 0.02 - late) / 0.68, 0.0, 1.0));
        y = middle + (y - middle) / (1 + 0.07 * open * open);
        float row = round(y / apart);
        late = 0.24 * clamp((row * apart - middle) / span + 0.5, 0.0, 1.0);
        float k = clamp((now - 0.02 - late) / 0.68, 0.0, 1.0);
        k = k * k * k * (k * (6 * k - 15) + 10);
        float way = (int(row) & 1) == 0 ? 1.0 : -1.0;
        float x = dot(g, e) - way * k * 3 * step - row * step / 2, place = round(x / step);
        float2 off = float2(x - place * step, y - row * apart);
        int along = direction % 2 == 0 ? 1 : 2, over = 3 - along;
        int color = ((along * int(place) + over * int(row)) % 3 + 3) % 3;

        // The mist itself, then the dots in its light
        // More mist: it starts at a lower density. The bass makes it swell
        float2 here = fog(p, fogTime, 0.36 + (0.7 - amount) * 0.62 + 0.09 * listens - 0.24 * bass);
        here.x *= smoothstep(0.0, 0.08, amount) * mix(1.0, 0.70 + 0.55 * bass, listens);
        float2 c = p - (off.x * e + off.y * across);
        float pulse = beat > 0 ? smoothstep(0.42, 1.0, noise(c / 88 + float2(t * 0.09, -t * 0.07)) * (0.85 + 0.35 * sin(t * 1.3 + 7 * noise(c / 200)))) : 0;
        pulse *= beat * 1.5;
        float crest = water.z * min(high * 1.7, 1.4) + splash * 1.2;
        // The voice lights up the dots around the line that is sung, high notes single dots like sparks
        float2 line = (p - float2(size.x / 2, (size.y + 56) / 2)) / float2(size.x * 0.46, 46);
        float sung = voice * exp(-dot(line, line));
        float spark = treble > 0.02 && hash(float2(place * 1.7 + 311, row * 2.3 + 97) + floor(t * 9.0) * float2(3.7, 5.1)) > 1 - 0.075 * treble ? treble : 0.0;
        float light = here.x * (0.72 + 0.55 * crest) + 0.30 * max(crest, 0.0) + 0.55 * pulse * (0.35 + here.x) + hit * (0.10 + 0.50 * here.x) + 0.55 * sung + 0.9 * spark;
        float radius = 1.4 * (1 + 0.13 * clamp(crest, -1.0, 1.0) + 0.16 * pulse + 0.10 * hit + 0.12 * sung + 0.18 * spark), soft = 0.6 / u[0].z + 0.12;
        float dot = (1 - smoothstep(radius - soft, radius + soft, length(off))) * clamp(light, 0.0, 1.0) * u[0].w;

        float a = clamp(0.50 * here.x * (1 + 0.38 * crest) + 0.10 * max(crest, 0.0), 0.0, 0.8);
        float3 mist = ring(haze, hueTime + here.y);
        float3 shine = ring(bright, hueTime + here.y + float(color) / 3);
        float whole = dot + a * (1 - dot);
        return float4(shine * dot + mist * a * (1 - dot), whole);
    }
    """
}

struct AuraView: NSViewRepresentable {
    let style: AuraStyle

    final class AuraNSView: NSView {
        private let metal = CAMetalLayer()
        private let shader = MistShader.shared
        private var style: AuraStyle?
        private var timer: DispatchSourceTimer?
        private var observer: NSObjectProtocol?
        private var last: CFTimeInterval = 0
        private var clocks = SIMD4<Double>(Double.random(in: 0...200), Double.random(in: 0...1), 0, Double.random(in: 0...50) * 9)
        /// Rings on the water: place, when they began, strength
        private var stones: [(at: CGPoint, since: CFTimeInterval, power: Float)] = []
        private var kicks = 0, drops = 0, leap = 0.0, music = SIMD4<Float>(repeating: 0), listening: Float = 0
        /// Set by the window: a line with words is being sung right now
        static var singing = false
        private var ring: [SIMD4<Float>] = [], oldRing: [SIMD4<Float>] = [], changed: CFTimeInterval = 0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            metal.device = shader?.device
            metal.pixelFormat = .bgra8Unorm
            metal.isOpaque = false
            metal.framebufferOnly = true
            metal.maximumDrawableCount = 2
            metal.allowsNextDrawableTimeout = true
            layer?.addSublayer(metal)
        }
        required init?(coder: NSCoder) { fatalError() }
        deinit { timer?.cancel(); if let o = observer { NotificationCenter.default.removeObserver(o) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
            if let w = window {
                observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in self?.run() }
            }
            run()
        }

        override func layout() {
            super.layout()
            let scale = window?.backingScaleFactor ?? 2
            CATransaction.begin(); CATransaction.setDisableActions(true)
            metal.frame = bounds
            metal.contentsScale = scale
            metal.drawableSize = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
            CATransaction.commit()
            draw()
        }

        func set(_ s: AuraStyle) {
            guard s != style else { return }
            if s.palette != style?.palette {
                oldRing = ring; changed = CACurrentMediaTime()
                ring = Self.colors(s.palette)
                if oldRing.isEmpty { oldRing = ring }
            }
            style = s
            run()
            if timer == nil { draw() }
        }

        /// Draws only while there is something to see
        private func run() {
            let on = style?.playing == true && window?.occlusionState.contains(.visible) == true && shader != nil
            BeatFinder.shared.wanted = on && style?.listen != nil
            guard on != (timer != nil) else { return }
            guard on else { timer?.cancel(); timer = nil; return }
            last = CACurrentMediaTime()
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(4))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }

        private func tick() {
            guard let s = style else { return }
            let now = CACurrentMediaTime(), dt = min(now - last, 0.1)
            last = now
            hear(s, now, dt)
            // Melody and loudness stir the mist
            let stir = 1 + Double(listening) * (Double(music.z) * 1.6 + Double(music.x) * 0.8 - 0.35)
            let jump = min(leap, dt * 0.4)
            leap -= jump
            clocks += SIMD4(s.fogRate * stir, s.colorRate, s.danceRate, 1) * dt
            clocks.y += jump
            // Back to a whole number of turns: the shader counts in single precision
            if clocks.y > 1 { clocks.y -= 1 }
            if clocks.z >= 6 { clocks.z -= 6 }
            // With the movement switched off the dots finish their turn first
            if s.dance <= 0, clocks.z != clocks.z.rounded(.down) { clocks.z = min(clocks.z + dt / 6, clocks.z.rounded(.up)) }
            draw()
        }

        /// The music of this moment in the strengths the user has set
        private func hear(_ s: AuraStyle, _ now: CFTimeInterval, _ dt: Double) {
            stones.removeAll { now - $0.since > 2.6 }
            guard let l = s.listen, let b = BeatFinder.shared.current(now) else {
                listening = max(listening - Float(dt) * 2, 0)
                music *= Float(exp(-dt / 0.2))
                return
            }
            listening = min(listening + Float(dt) * 2, 1)
            // 50 % is the measure, 100 % twice as much
            func force(_ v: Double) -> Float { Float(l.all / 50 * v / 50) }
            // In quiet passages less happens than in loud ones
            let loud = 0.35 + 0.65 * b.energy
            // Voice and guitar sound in the same range: it counts as voice while a line is being sung
            music = SIMD4(min(b.bass * loud * force(l.bass), 1.3), min(b.hit * loud * force(l.hits), 1.2),
                          min(b.mid * force(l.voice) * (Self.singing ? 1 : 0.25), 1.2), min(b.high * loud * force(l.high), 1.2))
            if b.kicks != kicks {
                kicks = b.kicks
                if l.bass > 0, l.all > 0, stones.last.map({ now - $0.since > 0.42 }) ?? true {
                    drop(now, min(0.8 * loud * force(l.bass), 1.3), CGPoint(x: .random(in: 0.12...0.88), y: .random(in: 0.2...0.95)))
                }
            }
            if b.drops != drops {
                drops = b.drops
                // A sudden change: one big ring through everything, and other colours of the cover
                if l.all > 0 { drop(now, min(2.2 * Float(l.all / 50), 3), CGPoint(x: 0.5, y: 0.55)); leap = 0.36 }
            }
        }

        private func drop(_ now: CFTimeInterval, _ power: Float, _ at: CGPoint) {
            stones.append((CGPoint(x: at.x * bounds.width, y: at.y * bounds.height), now, power))
            if stones.count > 4 { stones.removeFirst() }
        }

        private func draw() {
            guard let sh = shader, let s = style, !ring.isEmpty, bounds.width > 1, bounds.height > 1, let target = metal.nextDrawable(),
                  let buffer = sh.queue.makeCommandBuffer() else { return }
            let k = Float(min(max((CACurrentMediaTime() - changed) / 1.2, 0), 1))
            var u: [SIMD4<Float>] = [
                SIMD4(Float(bounds.width), Float(bounds.height), Float(metal.contentsScale), Float(min(s.dots * 1.5, 100) / 100)),
                SIMD4(Float(clocks.x), Float(clocks.y), Float(clocks.z), Float(clocks.w)),
                SIMD4(Float(s.waves / 100), Float(s.pulse / 100), Float(s.amount / 100), listening),
                music,
            ]
            let now = CACurrentMediaTime()
            for i in 0..<4 {
                u.append(i < stones.count ? SIMD4(Float(stones[i].at.x), Float(stones[i].at.y), Float(now - stones[i].since), stones[i].power) : SIMD4(repeating: 0))
            }
            for (a, b) in zip(oldRing, ring) { u.append(a + (b - a) * k) }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            e.setRenderPipelineState(sh.pipeline)
            e.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
            buffer.present(target)
            buffer.commit()
        }

        // MARK: Colours

        /// The haze stays dark enough for the text on it, the dots shine; a grey cover stays grey
        private static func tone(_ c: NSColor, bright: Bool) -> SIMD4<Float> {
            let c = Palette.rgb(c), b = c.brightnessComponent, s = c.saturationComponent
            let t = bright ? NSColor(deviceHue: c.hueComponent, saturation: min(s * 1.1, 0.8), brightness: max(b, 0.88), alpha: 1)
                           : NSColor(deviceHue: c.hueComponent, saturation: min(s, 0.7), brightness: min(max(b, 0.5), 0.7), alpha: 1)
            return SIMD4(Float(t.redComponent), Float(t.greenComponent), Float(t.blueComponent), 1)
        }

        private static func colors(_ palette: [NSColor]) -> [SIMD4<Float>] {
            let ring = Palette.ring(palette), all = (0..<MistShader.stops).map { Palette.at(ring, CGFloat($0) / CGFloat(MistShader.stops)) }
            return all.map { tone($0, bright: false) } + all.map { tone($0, bright: true) }
        }
    }

    func makeNSView(context: Context) -> AuraNSView { AuraNSView(frame: .zero) }
    func updateNSView(_ v: AuraNSView, context: Context) { v.set(style) }
}
