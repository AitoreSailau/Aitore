import Foundation

// MARK: - What happens in the music
//
// Turns the spectrum of the player's sound into a few plain values the background of the lyrics moves
// to: bass, hits, voice and melody, high notes and sudden changes. Every value is measured against how
// the song itself has sounded in the last seconds, so quiet and loud songs move it alike. Nothing is
// recorded or kept; which instrument plays is a guess from the range of its notes.

struct Beat: Equatable {
    /// 0...1, rise at once and fall softly
    var bass: Float = 0, hit: Float = 0, mid: Float = 0, high: Float = 0
    /// How loud the song is right now compared to its loudest moments, 0...1
    var energy: Float = 0
    /// Count up with every kick of the bass and with every sudden change, so that a slow reader misses none
    var kicks = 0, drops = 0
}

final class BeatFinder {
    /// The one the island's analyser feeds; read from any thread
    static let shared = BeatFinder()
    private let lock = NSLock()
    private var beat = Beat(), stamp = 0.0

    /// Whether anybody wants to know; the analyser runs for the background even with the equalizer off
    var wanted = false { didSet { if wanted != oldValue { onWant?() } } }
    var onWant: (() -> Void)?

    /// nil when there has been no sound for a while
    func current(_ now: Double) -> Beat? {
        lock.lock(); defer { lock.unlock() }
        return now - stamp < 0.5 ? beat : nil
    }

    // Everything below is touched only by the thread that calls `feed`
    private var before: [Float] = []
    /// Loudest value of late, forgotten slowly: the measure for each range
    private var top = [Float](repeating: 0, count: 5)
    private var fluxMean = [Float](repeating: 0, count: 2), fluxDev = [Float](repeating: 0, count: 2)
    private var lastKick = -9.0, lastHit = -9.0, lastDrop = -9.0, last = 0.0, silence = true
    /// Shape of the sound over a moment and over some seconds, for sudden changes
    private var shortShape = [Float](repeating: 0, count: 6), longShape = [Float](repeating: 0, count: 6)
    private var began = 0.0

    /// `mags`: amplitudes of the bins, each `binHz` wide; about 50 times a second
    func feed(_ mags: UnsafeBufferPointer<Float>, binHz: Float, now: Double) {
        let dt = Float(min(max(now - last, 0.005), 0.1))
        if now - last > 1 { before = []; began = now; silence = true }
        last = now

        func band(_ lo: Float, _ hi: Float) -> (Float, ClosedRange<Int>) {
            let a = max(1, Int((lo / binHz).rounded())), b = min(mags.count - 1, max(a, Int(hi / binHz)))
            var sum: Float = 0
            for i in a...b { sum += mags[i] * mags[i] }
            return (sqrtf(sum), a...b)
        }
        let (bass, bassBins) = band(40, 150), (low, _) = band(150, 350), (mid, _) = band(350, 3400), (upper, _) = band(3400, 6500), (high, highBins) = band(6500, 15000)
        let all = sqrtf(bass * bass + low * low + mid * mid + upper * upper + high * high)
        guard all > 1e-3 else { decay(dt, now); return }

        // How much louder each bin has become, on a scale like the ear's
        if before.count != mags.count { before = mags.map { log1pf($0) } }
        var lowFlux: Float = 0, wideFlux: Float = 0
        for i in 1..<mags.count {
            let v = log1pf(mags[i]), d = v - before[i]
            before[i] = v
            guard d > 0 else { continue }
            if bassBins.contains(i) { lowFlux += d } else if i <= highBins.upperBound { wideFlux += d }
        }
        lowFlux /= Float(bassBins.count); wideFlux /= Float(highBins.upperBound)

        /// Against the loudest of the last seconds; squeezed so that only the upper part counts
        func share(_ k: Int, _ v: Float) -> Float {
            top[k] = max(v, top[k] * expf(-dt / 9))
            return top[k] > 0 ? v / top[k] : 0
        }
        func ease(_ old: Float, _ new: Float, _ fall: Float) -> Float { new > old ? old + (new - old) * min(dt / 0.02, 1) : old + (new - old) * min(dt / fall, 1) }
        func rise(_ k: Int, _ flux: Float, _ sharp: Float) -> Float {
            let over = (flux - fluxMean[k]) / max(fluxDev[k], fluxMean[k] * 0.25 + 1e-4)
            let a = min(dt / 0.7, 1)
            fluxDev[k] += (abs(flux - fluxMean[k]) - fluxDev[k]) * a
            fluxMean[k] += (flux - fluxMean[k]) * a
            return over / sharp
        }
        let b = share(0, bass), m = share(1, mid), h = share(2, high), e = share(3, all)
        let kick = rise(0, lowFlux, 2.4), hit = rise(1, wideFlux, 2.6)

        // The change: the sound of this moment against that of the last seconds, in decibels per range
        let shape = [bass, low, mid, upper, high, all].map { 20 * log10f($0 + 1e-3) }
        for i in shape.indices {
            if silence { shortShape[i] = shape[i]; longShape[i] = shape[i] }
            shortShape[i] += (shape[i] - shortShape[i]) * min(dt / 0.22, 1)
            longShape[i] += (shape[i] - longShape[i]) * min(dt / 3.0, 1)
        }
        silence = false
        let louder = shortShape[5] - longShape[5]
        let other = zip(shortShape, longShape).prefix(5).map { abs($0 - $1) }.reduce(0, +) / 5
        let change = now - began > 3 && now - lastDrop > 3.5 && (louder > 5.5 || (other > 8 && louder > 1.5))

        lock.lock()
        beat.bass = ease(beat.bass, min(powf(b, 1.4) * 1.1, 1), 0.20)
        beat.mid = ease(beat.mid, min(powf(m, 1.3) * 1.15, 1), 0.16)
        beat.high = ease(beat.high, min(powf(h, 1.5) * 1.15, 1), 0.10)
        beat.energy += (e - beat.energy) * min(dt / 0.35, 1)
        beat.hit *= expf(-dt / 0.13)
        if hit > 1, now - lastHit > 0.09 { beat.hit = max(beat.hit, min(0.45 + 0.3 * (hit - 1), 1)); lastHit = now }
        if kick > 1, b > 0.35, now - lastKick > 0.16 { beat.kicks += 1; lastKick = now }
        if change { beat.drops += 1; lastDrop = now; for i in shape.indices { longShape[i] = shortShape[i] } }
        stamp = now
        lock.unlock()
    }

    private func decay(_ dt: Float, _ now: Double) {
        lock.lock()
        let k = expf(-dt / 0.25)
        beat.bass *= k; beat.hit *= k; beat.mid *= k; beat.high *= k; beat.energy *= k
        stamp = now
        lock.unlock()
    }
}
