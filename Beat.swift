import Foundation
import Accelerate

// MARK: - What happens in the music
//
// Listens to the player's sound for the background of the lyrics. In order of weight: the voice, the
// melody of whatever instrument leads, the bass, the drums. The lead is found by its pitch: a note is
// strong where many of its overtones sound together, and it is followed from one moment to the next as an
// ear would. Everything is measured against how the song itself has sounded in the last seconds and rises
// and falls softly. Nothing is recorded; which instrument plays is a guess.

struct Beat {
    static let bands = 64
    /// Strength of the leading voice or melody and its height, 0 low...1 high
    var lead: Float = 0, note: Float = 0.5
    /// 0...1, how clearly there is a melody at all
    var clear: Float = 0
    var bass: Float = 0, drums: Float = 0, noise: Float = 0
    /// Loudness now against the loudest of late
    var energy: Float = 0
    /// Low to high, 0...1
    var spectrum = [Float](repeating: 0, count: Beat.bands)
}

/// Where a kind of music has its lead, and how much its bass matters
struct Taste: Equatable {
    var low: Float = 48, high: Float = 86        // MIDI notes the lead is looked for in
    var bass: Float = 0.6

    init(genre: String = "") {
        let g = genre.lowercased()
        func any(_ w: String...) -> Bool { w.contains { g.contains($0) } }
        if any("metal", "rock", "punk", "alternative", "grunge", "indie") { low = 50; high = 84; bass = 0.35 }     // guitar
        else if any("hip-hop", "hip hop", "rap", "trap") { low = 48; high = 80; bass = 0.9 }
        else if any("electro", "dance", "house", "techno", "edm", "drum") { low = 55; high = 90; bass = 0.8 }
        else if any("ambient", "new age", "classical", "soundtrack", "instrumental", "piano") { low = 45; high = 91; bass = 0.35 }
        else if any("jazz", "blues", "soul", "funk", "r&b") { low = 48; high = 86; bass = 0.6 }
    }
}

final class BeatFinder {
    /// The one the island's analyser feeds; read from any thread
    static let shared = BeatFinder()
    private let lock = NSLock()
    private var beat = Beat(), stamp = 0.0
    private var nextTaste = Taste(), songBegan = false

    /// Whether anybody wants to know; the analyser runs for the background even with the equalizer off
    var wanted: Bool { !askers.isEmpty }
    /// Several windows may show the background, the preview of the themes for one: each speaks for itself
    private var askers = Set<ObjectIdentifier>()
    func want(_ on: Bool, by id: ObjectIdentifier) {
        let before = wanted
        lock.lock(); if on { askers.insert(id) } else { askers.remove(id) }; lock.unlock()
        if wanted != before { onWant?() }
    }
    /// For the audio thread
    var isWanted: Bool { lock.lock(); defer { lock.unlock() }; return !askers.isEmpty }
    var onWant: (() -> Void)?
    var taste: Taste {
        get { lock.lock(); defer { lock.unlock() }; return nextTaste }
        set { lock.lock(); nextTaste = newValue; lock.unlock() }
    }

    /// Another song: what was loud in the last one is no measure for it
    func newSong() { lock.lock(); songBegan = true; lock.unlock() }

    /// nil when there has been no sound for a while
    func current(_ now: Double) -> Beat? {
        lock.lock(); defer { lock.unlock() }
        return now - stamp < 0.5 ? beat : nil
    }

    // Everything below is touched only by the thread that pushes the sound
    private let n = 4096, fft = vDSP_create_fftsetup(12, FFTRadix(kFFTRadix2))!
    private var ring = [Float](repeating: 0, count: 4096), at = 0
    private var window = [Float](repeating: 0, count: 4096), frame = [Float](repeating: 0, count: 4096)
    private var re = [Float](repeating: 0, count: 2048), im = [Float](repeating: 0, count: 2048), mags = [Float](repeating: 0, count: 2048)
    private var last = 0.0
    private var top: [Float] = [0, 0, 0, 0], bandTop: Float = -200, settling: Float = 0
    private var before = [Float](repeating: 0, count: 64), fluxMean: Float = 0
    private var pitch: Float = -1, slowNoise: Float = 0
    /// Three steps to a semitone, MIDI 40...96
    private let steps = 169
    private var salience = [Float](repeating: 0, count: 169), work = Beat()

    init() { vDSP_hann_window(&window, 4096, Int32(vDSP_HANN_NORM)) }
    deinit { vDSP_destroy_fftsetup(fft) }

    @inline(__always) func push(_ s: Float) { ring[at] = s; at = (at + 1) & 4095 }

    /// About 30 times a second
    func analyse(rate: Float, now: Double) {
        guard now - last >= 1.0 / 32 else { return }
        let dt = Float(min(now - last, 0.1))
        last = now
        for i in 0..<n { frame[i] = ring[(at + i) & 4095] * window[i] }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            frame.withUnsafeBufferPointer { f in f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: 2048) { vDSP_ctoz($0, 2, &split, 1, 2048) } }
            vDSP_fft_zrip(fft, &split, 1, 12, FFTDirection(FFT_FORWARD))
            vDSP_zvabs(&split, 1, &mags, 1, 2048)
        } }
        let hz = rate / Float(n), taste = self.taste
        func bin(_ f: Float) -> Int { min(max(Int(f / hz), 1), 2047) }
        func loud(_ a: Float, _ b: Float) -> Float { var s: Float = 0; for i in bin(a)...bin(b) { s += mags[i] * mags[i] }; return sqrtf(s) }
        let all = loud(40, 14000)
        func ease(_ old: Float, _ new: Float, _ up: Float, _ down: Float) -> Float { old + (new - old) * (1 - expf(-dt / (new > old ? up : down))) }
        guard all > 1e-2 else {
            work.lead = ease(work.lead, 0, 0.1, 0.4); work.bass = ease(work.bass, 0, 0.1, 0.4); work.drums = ease(work.drums, 0, 0.1, 0.3)
            work.noise = ease(work.noise, 0, 0.1, 0.6); work.energy = ease(work.energy, 0, 0.1, 0.8); work.clear = ease(work.clear, 0, 0.1, 0.4)
            for b in work.spectrum.indices { work.spectrum[b] = ease(work.spectrum[b], 0, 0.1, 0.35) }
            publish(now); return
        }
        // In the first seconds of a song the measures of loudness fall to its own quickly
        lock.lock(); if songBegan { songBegan = false; settling = 3 }; lock.unlock()
        settling = max(settling - dt, 0)
        let fade = expf(-dt / (settling > 0 ? 0.7 : 12))
        /// Against the loudest of the last seconds
        func share(_ k: Int, _ v: Float) -> Float { top[k] = max(v, top[k] * fade); return top[k] > 0 ? v / top[k] : 0 }

        // Spectrum in even steps for the ear, 55 Hz...9 kHz, tilted: music has much less energy up high
        var bands = [Float](repeating: 0, count: Beat.bands), flux: Float = 0
        for b in 0..<Beat.bands {
            let f0 = 55 * powf(9000 / 55, Float(b) / 64), f1 = 55 * powf(9000 / 55, Float(b + 1) / 64), i0 = bin(f0), i1 = max(i0, bin(f1))
            var s: Float = 0
            for i in i0...i1 { s = max(s, mags[i]) }
            let v = 20 * log10f(s / Float(n) + 1e-7) + 3.2 * log2f(f0 / 200)
            bands[b] = v
            if b > 8 { flux += max(v - before[b] - 1.5, 0) }
            before[b] = v
        }
        bandTop = max(bands.max()!, bandTop - dt * (settling > 0 ? 14 : 2.2))
        for b in 0..<Beat.bands { work.spectrum[b] = ease(work.spectrum[b], powf(min(max((bands[b] - bandTop + 34) / 34, 0), 1), 1.5), 0.05, 0.22) }

        // The lead: overtones of each possible note added up. Root and compression keep one loud tone from
        // drowning the rest, and what sounds in a neighbour of every overtone too is noise and doesn't count
        var best: Float = 0, sum: Float = 0
        for k in 0..<steps {
            let midi = 40 + Float(k) / 3, f = 440 * powf(2, (midi - 69) / 12)
            guard midi >= taste.low - 1, midi <= taste.high + 1 else { salience[k] = 0; continue }
            var s: Float = 0, w: Float = 1
            for h in 1...7 {
                let x = f * Float(h) / hz, i = Int(x)
                guard i + 2 < 2048, i > 1 else { break }
                let peak = max(mags[i], mags[i + 1]), around = (mags[max(i - 3, 0)] + mags[min(i + 4, 2047)]) / 2
                s += w * sqrtf(max(peak - around, 0)); w *= 0.80
            }
            // A melody lies above its accompaniment more often than below it
            s *= 0.8 + 0.4 * (midi - taste.low) / max(taste.high - taste.low, 1)
            salience[k] = s; sum += s; best = max(best, s)
        }
        let mean = sum / max((taste.high - taste.low) * 3, 1)
        var choice = -1, score: Float = 0
        for k in 0..<steps where salience[k] > best * 0.45 {
            // Stay close to the last note unless another one is clearly stronger
            let far = pitch < 0 ? 0 : min(abs(40 + Float(k) / 3 - pitch), 24)
            let v = salience[k] * (1 - 0.018 * far)
            if v > score { score = v; choice = k }
        }
        let sure = best > 0 ? min(max((best / max(mean, 1e-6) - 1.8) / 2.6, 0), 1) : 0
        if choice >= 0, sure > 0.12 {
            let m = 40 + Float(choice) / 3
            pitch = pitch < 0 ? m : pitch + (m - pitch) * (1 - expf(-dt / 0.045))
            work.note = ease(work.note, min(max((pitch - taste.low) / (taste.high - taste.low), 0), 1), 0.06, 0.06)
        }
        work.clear = ease(work.clear, sure, 0.08, 0.35)
        work.lead = ease(work.lead, min(powf(share(0, best), 1.25) * (0.35 + 0.65 * sure), 1), 0.07, 0.30)

        work.bass = ease(work.bass, powf(share(1, loud(40, 160)), 1.4) * taste.bass, 0.07, 0.38)
        work.energy = ease(work.energy, share(2, all), 0.5, 1.1)

        // Drums: many ranges get louder at once
        fluxMean += (flux - fluxMean) * min(dt / 1.2, 1)
        let hit = min(max(flux / max(fluxMean * 3.2, 20) - 0.6, 0), 1)
        work.drums = ease(work.drums, hit, 0.015, 0.20)

        // Noise: between 1.5 and 10 kHz all bins equally strong, nothing stands out
        var logs: Float = 0, plain: Float = 0
        let a = bin(1500), b = bin(10000)
        for i in stride(from: a, to: b, by: 2) { let p = mags[i] * mags[i] + 1e-9; logs += logf(p); plain += p }
        let count = Float((b - a + 1) / 2), flat = expf(logs / count) / (plain / count)
        slowNoise = ease(slowNoise, min(max((flat - 0.16) / 0.34, 0), 1) * min(share(3, loud(1500, 10000)) * 1.4, 1), 0.25, 0.8)
        work.noise = slowNoise
        publish(now)
    }

    private func publish(_ now: Double) { lock.lock(); beat = work; stamp = now; lock.unlock() }
}
