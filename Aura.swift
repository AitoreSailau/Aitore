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
    case mist, flow, plain, mountains, ring, waterfall, mirror
    var title: String {
        [tr("Туман с точками"), tr("Переливы"), tr("Один цвет"), tr("Горы"), tr("Кольцо"), tr("Водопад"), tr("Зеркальная волна")][rawValue]
    }
    /// Drawn by the shader below, any of them together; the others are for when none of these is chosen
    static let drawn: [LyricsBackdrop] = [.mist, .mountains, .ring, .waterfall, .mirror]
    static let simple: [LyricsBackdrop] = [.flow, .plain]
    /// Its place in a set of backgrounds kept as one number
    var bit: Int { 1 << rawValue }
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

    /// Bits of the backgrounds drawn together
    var shapes = LyricsBackdrop.mist.bit
    /// Has a shape only while there is music to draw
    var needsMusic: Bool { shapes & ~LyricsBackdrop.mist.bit != 0 }

    struct Listen: Equatable { var all: Double, voice: Double, bass: Double, drums: Double, noise: Double }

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
    /// u[3] lead, bass, drums, noise; u[4...7] rings on the water: place, age, strength; u[8] what is drawn, as bits,
    /// time since the last row, how big the song is now; then the ring of colours, 12 muted, 12 bright.
    /// rows: the spectrum of the last 4 seconds, newest first; trail: height and strength of the lead in each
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

    static float heard(constant float *rows, float row, float place) {
        float r = clamp(row, 0.0, 62.0), b = clamp(place, 0.0, 1.0) * 62.99;
        int i = int(r), j = int(b);
        float x = smoothstep(0.0, 1.0, fract(b)), y = fract(r);
        return mix(mix(rows[i * 64 + j], rows[i * 64 + j + 1], x), mix(rows[i * 64 + 64 + j], rows[i * 64 + 65 + j], x), y);
    }
    static float2 led(constant float2 *trail, float row) {
        float r = clamp(row, 0.0, 62.0);
        return mix(trail[int(r)], trail[int(r) + 1], fract(r));
    }

    // Brightness and hue of the four shapes made of the spectrum. The middle of the window is where voices are.
    // axis: height of the middle of the ring and of the wave
    static float2 shape(int kind, float2 p, float2 size, float axis, constant float *rows, constant float2 *trail, float slide, float big, float t) {
        float2 mid = size / 2;
        if (kind == 3) {                                     // mountains: a landscape that comes from afar
            for (int i = 0; i < 22; i++) {
                float z = (float(i) + slide) / 22, s = 1 - 0.60 * z;
                float ground = size.y * (0.99 - 0.66 * z), v = (p.x - mid.x) / (size.x * 1.12 * s) + 0.5;
                if (v < 0 || v > 1) continue;
                float edge = smoothstep(0.0, 0.12, v) * smoothstep(1.0, 0.88, v);
                float ridge = ground - heard(rows, float(i) * 2.6, v) * edge * size.y * (0.17 + 0.17 * big) * s;
                if (p.y < ridge - 1.5) continue;
                float d = p.y - ridge, far = 1 - 0.75 * z;
                return float2((exp(-d * d / 9) + 0.42 * exp(-max(d, 0.0) / (20 * s))) * far * (0.55 + 0.45 * edge), 0.65 * z + 0.12);
            }
            return float2(0);
        }
        if (kind == 4) {                                     // ring: the spectrum around a circle, echoes run outwards
            float2 q = p - float2(mid.x, axis);
            float r = length(q), least = min(size.x, size.y), inner = least * (0.15 + 0.05 * big);
            float v = abs(atan2(q.x, -q.y)) / 3.14159265;     // the top and round both sides
            float tall = heard(rows, 0, 0.12 + 0.80 * v) * least * 0.24, d = r - inner;
            float bar = d > 0 ? smoothstep(tall + 2, tall - 5, d) * (0.45 + 0.55 * d / max(tall, 1.0)) : 0.0;
            float line = exp(-d * d / 7);
            float echo = d > 0 ? heard(rows, d / least * 74 - slide, 0.12 + 0.80 * v) * exp(-d / (least * 0.34)) * 0.75 : 0.0;
            return float2(max(max(bar, line * 0.9), echo), 0.55 * v + 0.10 + 0.25 * d / least);
        }
        if (kind == 5) {                                     // waterfall: what has just sounded flows down
            float y = p.y / size.y, row = max(y * 58 - slide, 0.0), v = heard(rows, row, p.x / size.x);
            float2 l = led(trail, row);
            float x = p.x / size.x - mix(0.28, 0.80, l.x), run = l.y * exp(-x * x / 0.0011);
            return float2(clamp(pow(v, 1.25) * 1.05 + 0.75 * run, 0.0, 1.0) * (1 - 0.62 * y), 0.55 * (1 - v) + 0.15);
        }
        float m = abs(p.x - mid.x) / mid.x, off = abs(p.y - axis), sum = 0, hue = 0;      // mirrored wave
        for (int k = 0; k < 3; k++) {
            float v = 0;
            for (int j = -2; j <= 2; j++) {
                float w = float(3 - abs(j)) / 9, o = float(j) * 0.022, back = float(k) * 4.0;
                v += w * (heard(rows, back, 0.46 + 0.50 * m + o) * 0.62 + heard(rows, back, 0.46 - 0.44 * m + o) * 0.38);
            }
            v *= 1.35;
            float tall = 5 + v * size.y * (0.24 + 0.14 * big) * (1 - 0.55 * m * m) * (1 + 0.22 * float(k));
            float in = smoothstep(tall + 4, tall - 6, off) * (0.30 + 0.70 * off / tall);
            if (in * (1 - 0.25 * float(k)) > sum) { sum = in * (1 - 0.25 * float(k)); hue = 0.12 + 0.22 * float(k) + 0.35 * m; }
        }
        return float2(sum, hue);
    }

    // The chosen shapes together. The waterfall is furthest back, then the wave, then the ring; the mountains
    // stand in front and hide what is behind them, the ring rises above them like a sun
    static float2 shapes(int set, float2 p, float2 size, constant float *rows, constant float2 *trail, float slide, float big, float t) {
        bool hills = set & 8, others = set & (16 | 32 | 64);
        float axis = hills && others ? 40 + (size.y - 40) * 0.30 : (size.y + 40) / 2;
        float2 sum = float2(0);
        const int order[4] = {5, 6, 4, 3};
        for (int i = 0; i < 4; i++) {
            int kind = order[i];
            if (!(set & (1 << kind))) continue;
            float2 s = shape(kind, p, size, axis, rows, trail, slide, big, t);
            if (kind == 5 && (set & (8 | 16 | 64))) s.x *= 0.55;
            // What is in front keeps its colour and dims the rest
            float cover = kind == 3 ? smoothstep(0.0, 0.05, s.x) * 0.85 : clamp(s.x * 1.2, 0.0, 0.9);
            sum = float2(max(s.x, sum.x * (1 - cover)), mix(sum.y, s.y, sum.x > 0 ? smoothstep(-0.12, 0.12, s.x - sum.x * (1 - cover)) : 1.0));
        }
        return sum;
    }

    fragment float4 mist(float4 px [[position]], constant float4 *u [[buffer(0)]],
                         constant float *rows [[buffer(1)]], constant float2 *trail [[buffer(2)]]) {
        float2 size = u[0].xy, p = px.xy / u[0].z;
        float fogTime = u[1].x, hueTime = u[1].y, dance = u[1].z, t = u[1].w, high = u[2].x, beat = u[2].y;
        float amount = u[2].z, listens = u[2].w, lead = u[3].x, bass = u[3].y, drums = u[3].z, hiss = u[3].w;
        int set = int(u[8].x);
        bool misty = set & 1;
        float slide = u[8].y, big = u[8].z;
        constant float4 *haze = u + 9, *bright = u + 21;

        // Water: two swells may cross, and it is never quite still
        float3 water = float3(0);
        if (high > 0) {
            float n = floor(t / 9.0);
            water = swell(p, size, t, n) + swell(p, size, t, n - 1) + swell(p, size, t, n - 2);
            water.xy += 0.22 * float2(sin(p.y / 34 + t * 0.7 + 2 * noise(p / 110)), cos(p.x / 39 - t * 0.6 + 2 * noise(p / 95 + 4)));
        }
        float2 g = p - water.xy * high * 6.5;
        // When the chorus begins a wide ring runs through the water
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
        // More mist: it starts at a lower density. With the music it grows and thins out as the song does
        float2 here = fog(p, fogTime, 0.36 + (0.7 - amount) * 0.62 + listens * (0.12 - 0.20 * big - 0.06 * bass));
        here.x *= smoothstep(0.0, 0.08, amount) * mix(1.0, 0.72 + 0.34 * big + 0.12 * bass, listens);
        float2 c = p - (off.x * e + off.y * across);
        float pulse = beat > 0 ? smoothstep(0.42, 1.0, noise(c / 88 + float2(t * 0.09, -t * 0.07)) * (0.85 + 0.35 * sin(t * 1.3 + 7 * noise(c / 200)))) : 0;
        // With music the dots glow with the lead, not by themselves
        pulse *= beat * 1.5 * mix(1.0, 1.5 * lead, listens);
        float crest = water.z * min(high * 1.7, 1.4) + splash * 1.2;
        // The melody: now in the middle, a moment ago further out; as high as its note, as bright as it is strong
        float ribbon = 0;
        if (listens > 0 && misty) {
            float side = abs(p.x - size.x / 2) / (size.x / 2);
            // Drawn as one soft line, not note by note
            float at = max(side * 40 - slide, 0.0);
            float2 l = led(trail, at) * 0.28 + (led(trail, at + 2) + led(trail, max(at - 2, 0.0))) * 0.21 + (led(trail, at + 4.5) + led(trail, max(at - 4.5, 0.0))) * 0.15;
            float d = p.y - mix(size.y * 0.90, 56 + (size.y - 56) * 0.12, l.x), wide = 15 + 30 * l.y;
            ribbon = listens * min(u[3].x * 0.25 + l.y, 1.2) * exp(-d * d / (wide * wide)) * (1 - 0.75 * side * side) * (set > 1 ? 0.45 : 1.0);
        }
        // Noise: specks that sink from top to bottom, more of them the noisier it is
        float rain = 0;
        if (hiss > 0.03) {
            float lane = floor(p.x / 12.12), own = hash(float2(lane, 4.7)), fall = t * (0.10 + 0.09 * own) + own * 7;
            float down = p.y / size.y, head = fract(fall), behind = head - down, few = hash(float2(lane, floor(fall) + 0.5));
            rain = behind > 0 && few < 0.55 * hiss ? exp(-behind * 11) * smoothstep(0.0, 0.03, behind) * min(hiss * 1.3, 1.0) * (1 - down * 0.5) : 0.0;
        }
        float2 form = set <= 1 ? float2(0) : shapes(set, p, size, rows, trail, slide, big, t);
        // Behind a shape the mist steps back, further when it was not asked for
        float calm = set <= 1 ? 1.0 : misty ? 0.85 * (1 - 0.6 * clamp(form.x * 1.5, 0.0, 1.0)) : 0.30;
        float light = calm * (here.x * (0.72 + 0.55 * crest + 0.10 * drums) + 0.30 * max(crest, 0.0) + 0.55 * pulse * (0.35 + here.x))
                    + 0.85 * ribbon + 0.80 * rain + 0.76 * form.x * (1 + 0.12 * drums);
        float radius = 1.4 * (1 + 0.13 * clamp(crest, -1.0, 1.0) + 0.12 * min(pulse + ribbon + form.x, 1.2)), soft = 0.6 / u[0].z + 0.12;
        float dot = (1 - smoothstep(radius - soft, radius + soft, length(off))) * clamp(light, 0.0, 1.0) * u[0].w;

        float a = clamp(calm * (0.50 * here.x * (1 + 0.38 * crest) + 0.10 * max(crest, 0.0)) + 0.20 * ribbon + 0.40 * form.x, 0.0, 0.8);
        float hue = hueTime + mix(here.y, form.y, clamp(form.x * 3, 0.0, 1.0));
        float3 mist = ring(haze, hue);
        float3 shine = ring(bright, hue + float(color) / (set <= 1 ? 3.0 : 9.0));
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
        private var leap = 0.0, opened = -9.0, music = SIMD4<Float>(repeating: 0), listening: Float = 0, big: Float = 0.5
        /// The last seconds, newest first: 64 rows of the spectrum, height and strength of the lead
        private var rows = [Float](repeating: 0, count: 64 * 64), trail = [SIMD2<Float>](repeating: SIMD2(0.5, 0), count: 64)
        private var slide = 0.0
        private static let rowTime = 1.0 / 15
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
        deinit { timer?.cancel(); BeatFinder.shared.want(false, by: ObjectIdentifier(self)); if let o = observer { NotificationCenter.default.removeObserver(o) } }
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
            BeatFinder.shared.want(on && (style?.listen != nil || style?.needsMusic == true), by: ObjectIdentifier(self))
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
            // A big passage and a strong lead stir the mist
            let stir = 1 + Double(listening) * (Double(big) * 0.9 + Double(music.x) * 0.5 - 0.5)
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
            let map = SongMap.shared, time = map.position(), l = s.listen ?? .init(all: 50, voice: 70, bass: 35, drums: 20, noise: 40)
            guard s.listen != nil || s.needsMusic, let b = BeatFinder.shared.current(now) else {
                listening = max(listening - Float(dt), 0)
                music *= Float(exp(-dt / 0.4))
                big += (0.5 - big) * Float(1 - exp(-dt / 1.2))
                flow(dt, nil)
                return
            }
            if s.listen != nil { listening = min(listening + Float(dt), 1) }
            map.hear(b.energy, at: time)
            map.hearVoice(b.lead * (0.3 + 0.7 * b.clear), at: time)
            func force(_ v: Double) -> Float { Float(l.all / 50 * v / 50) }

            // First the voice, then the melody of whatever leads. In a line that is sung the lead is the voice;
            // between the lines, or where nobody knows, it is the melody, a little further back
            let voice = map.singing(time), front: Float = voice == false ? 0.80 : 1
            let lead = min(b.lead * front * force(l.voice), 1.2)
            // The bass steps back behind a strong lead, the drums stay behind everything
            music = SIMD4(lead, min(b.bass * (1 - 0.45 * b.lead) * force(l.bass) * 1.6, 1), min(b.drums * force(l.drums) * 1.4, 1),
                          min(b.noise * (1 - 0.6 * b.clear) * force(l.noise), 1))
            // How big the song is: from the map with a look ahead, corrected by what is heard
            let ahead = map.swell(time).map { Float($0) * 0.65 + b.energy * 0.35 } ?? b.energy
            big += (min(max(0.5 + (ahead - 0.5) * Float(l.all / 50), 0), 1.2) - big) * Float(1 - exp(-dt / 0.9))
            if map.opens(time), now - opened > 8 {
                opened = now
                if l.all > 0 { drop(now, min(1.5 * Float(l.all / 50), 2.2), CGPoint(x: 0.5, y: 0.55)); leap = 0.30 }
            }
            var spectrum = b.spectrum
            for i in spectrum.indices {
                // Bass and hiss are toned down here too, the range of the lead comes forward
                let x = Float(i) / 63, weight = x < 0.22 ? min(0.35 + force(l.bass) * 0.6, 1.1) : x > 0.80 ? 0.75 : 1
                let place = 0.18 + 0.52 * b.note, near = exp(-pow((x - place) / 0.05, 2)) * lead * 0.35
                spectrum[i] = min(spectrum[i] * weight * Float(0.5 + l.all / 100) + near, 1)
            }
            flow(dt, (spectrum, SIMD2(b.note, lead)))
        }

        private func breath() -> [Float] {
            let t = Float(clocks.w)
            var out = [Float](repeating: 0.16, count: 64)
            for i in 0..<64 {
                let x = Float(i)
                let slow: Float = sinf(t * 0.37 + x * 0.09), quick: Float = sinf(t * 0.8 + x * 0.21)
                out[i] += 0.10 * slow * quick
            }
            return out
        }

        /// Moves the picture of the last seconds on by the time that has passed
        private func flow(_ dt: Double, _ new: ([Float], SIMD2<Float>)?) {
            // No sound to be heard, for want of permission for example: the shapes breathe a little
            let spectrum = new?.0 ?? breath()
            slide += dt / Self.rowTime
            while slide >= 1 {
                slide -= 1
                rows.withUnsafeMutableBufferPointer { p in _ = memmove(p.baseAddress! + 64, p.baseAddress!, 63 * 64 * 4) }
                trail.removeLast(); trail.insert(trail[0], at: 0)
            }
            // The newest row is alive until the next one comes
            for i in 0..<64 { rows[i] += (spectrum[i] - rows[i]) * 0.6 }
            trail[0] = new?.1 ?? SIMD2(trail[0].x, trail[0].y * 0.9)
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
            u.append(SIMD4(Float(s.shapes), Float(slide), big, 0))
            for (a, b) in zip(oldRing, ring) { u.append(a + (b - a) * k) }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let e = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            e.setRenderPipelineState(sh.pipeline)
            e.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
            e.setFragmentBuffer(sh.device.makeBuffer(bytes: rows, length: rows.count * 4, options: .storageModeShared), offset: 0, index: 1)
            e.setFragmentBytes(&trail, length: 64 * 8, index: 2)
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
