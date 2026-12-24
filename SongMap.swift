import Foundation

// MARK: - What comes next in the song
//
// The player's sound can't be heard ahead of time, but a lot is known anyway. The lyrics carry the time of
// every line to the end of the song: lines that come back are the chorus, long gaps are interludes. And
// while a song plays, its loudness is noted, one number a second, so the next time the whole course of it
// is known, lyrics or not. The background swells before the chorus begins instead of after it.

final class SongMap {
    static let shared = SongMap()

    private struct Span { let from: Double, to: Double }
    private(set) var key = ""
    private var chorus: [Span] = [], sung: [Span] = []
    private var timed = false
    private var known: [UInt8] = []          // loudness by the second from last time; 255: loudest, 0: not heard
    private var heard: [UInt8] = []
    /// Where the song is, in seconds (main thread)
    var position: () -> Double = { 0 }

    // MARK: The song

    func song(title: String, artist: String, duration: Double) {
        let k = title.isEmpty ? "" : "\(artist)\u{1}\(title)\u{1}\(Int((duration / 3).rounded()))"
        guard k != key else { return }
        keep()
        key = k
        chorus = []; sung = []; timed = false; shift = 0; voice = []; checked = 0
        heard = [UInt8](repeating: 0, count: k.isEmpty ? 0 : min(max(Int(duration) + 2, 0), 1800))
        known = store[k].flatMap { Data(base64Encoded: $0) }.map { [UInt8]($0) } ?? []
        BeatFinder.shared.taste = Taste()
        BeatFinder.shared.newSong()
        if LyricsPrefs.shared.isListening { lookUpGenre(title, artist, k) }
    }

    func lyrics(_ lines: [Lyrics.Line], synced: Bool, duration: Double) {
        timed = synced && lines.count > 3
        guard timed else { chorus = []; sung = []; return }
        (sung, chorus) = Self.parts(lines.map { ($0.time, $0.text) }, duration).reduce(into: ([], [])) { r, p in
            r.0.append(Span(from: p.from, to: p.to))
            if p.chorus { r.1.append(Span(from: p.from, to: p.to)) }
        }
    }

    /// Lines with their times; `chorus` where a passage of the text comes back
    static func parts(_ lines: [(time: Double, text: String)], _ duration: Double) -> [(from: Double, to: Double, chorus: Bool)] {
        func plain(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
        let text = lines.map { plain($0.text) }
        var again = [Bool](repeating: false, count: lines.count)
        // Two neighbouring lines that come back elsewhere: a single one is often only a figure of speech
        var places: [String: [Int]] = [:]
        for i in 0..<max(lines.count - 1, 0) where !text[i].isEmpty && !text[i + 1].isEmpty { places[text[i] + "|" + text[i + 1], default: []].append(i) }
        for p in places.values where p.count > 1 && lines[p.last!].time - lines[p[0]].time > 20 { for i in p { again[i] = true; again[i + 1] = true } }
        // A text that repeats itself all the time has no chorus
        if again.filter({ $0 }).count * 10 > text.filter({ !$0.isEmpty }).count * 8 { again = again.map { _ in false } }
        return lines.indices.compactMap { i in
            guard !text[i].isEmpty else { return nil }
            let next = i + 1 < lines.count ? lines[i + 1].time : (duration > 0 ? duration : lines[i].time + 5)
            // Nobody holds a line for long: what follows is an interlude
            let sings = 1.8 + 0.09 * Double(lines[i].text.count)
            return (lines[i].time, min(next, lines[i].time + max(sings, min(next - lines[i].time, 6))), again[i])
        }
    }

    // MARK: Asking

    /// Is a line being sung; nil: the times of the lines are not known
    func singing(_ t: Double) -> Bool? { timed ? sung.contains { t >= $0.from - 0.15 && t < $0.to } : nil }

    /// How big the song is at a time, 0...1; nil: unknown
    private func size(_ t: Double) -> Double? {
        let i = Int(t)
        if i >= 0, i < known.count, known[i] > 0 { return Double(known[i]) / 255 }
        guard timed else { return nil }
        if chorus.contains(where: { t >= $0.from && t < $0.to + 1 }) { return 0.95 }
        return sung.contains { t >= $0.from && t < $0.to + 1 } ? 0.60 : 0.50
    }

    /// The size of the song around now, already leaning towards what comes in the next seconds
    func swell(_ t: Double) -> Double? {
        var sum = 0.0, weight = 0.0
        for k in 0..<9 {
            guard let v = size(t + Double(k)) else { continue }
            // What is about to grow pulls; what is about to calm down waits for its time
            let w = exp(-Double(k) / 3.2) * (k > 0 && v < (size(t) ?? v) ? 0.25 : 1)
            sum += v * w; weight += w
        }
        return weight > 0.5 ? sum / weight : nil
    }

    /// The first second of a chorus or of a passage that is suddenly much louder
    func opens(_ t: Double) -> Bool {
        if chorus.contains(where: { c in t >= c.from && t < c.from + 0.5 && !chorus.contains { $0.to > c.from - 4 && $0.from < c.from - 0.1 } }) { return true }
        let i = Int(t)
        guard i > 3, i + 2 < known.count, t - Double(i) < 0.5, known[i - 2] > 0, known[i] > 0 else { return false }
        return Int(known[i]) - Int(known[i - 2]) > 70 && Int(known[i + 1]) - Int(known[i - 1]) > 40
    }

    // MARK: Moving the lines to the voice

    /// Seconds the lines have to be moved by, positive: the voice comes later than the text says
    private(set) var shift = 0.0
    private var voice: [Float] = []          // strength of the lead, ten times a second
    private var checked = 0.0

    func hearVoice(_ lead: Float, at t: Double) {
        let i = Int(t * 10)
        guard timed, i >= 0, i < 18000 else { return }
        if voice.count <= i { voice += [Float](repeating: -1, count: i + 100 - voice.count) }
        voice[i] = lead
        guard t - checked > 5 || t < checked else { return }
        checked = t
        if let s = Self.shift(starts: starts, voice: voice) { shift = s }
    }
    /// Lines after a pause: there the voice has to begin anew, between other lines it may just go on
    private var starts: [Double] { sung.indices.filter { $0 == 0 || sung[$0].from - sung[$0 - 1].to > 0.8 }.map { sung[$0].from } }

    /// By how much the voice begins later than the lines, if that is beyond doubt; nil: keep what we have
    static func shift(starts: [Double], voice: [Float]) -> Double? {
        func mean(_ a: Int, _ b: Int) -> Float? {
            guard a >= 0, b < voice.count else { return nil }
            let v = voice[a...b].filter { $0 >= 0 }
            return v.count * 2 > b - a ? v.reduce(0, +) / Float(v.count) : nil
        }
        // How much louder it gets right after the start of the lines, for every shift from -3 to 3 seconds
        var score: [Float] = [], used = 0
        for s in -30...30 {
            var sum: Float = 0, n = 0
            for t in starts {
                let i = Int((t * 10).rounded()) + s
                guard let after = mean(i + 1, i + 6), let ahead = mean(i - 7, i - 1) else { continue }
                sum += after - ahead; n += 1
            }
            if s == 0 { used = n }
            score.append(n > 0 ? sum / Float(n) : 0)
        }
        guard used >= 6, let best = score.max(), let k = score.firstIndex(of: best) else { return nil }
        // The second highest summit has to be clearly lower, or it is only the beat that repeats itself
        let other = score.indices.filter { abs($0 - k) > 5 }.map { score[$0] }.max() ?? 0
        guard best > 0.16, best > other * 1.5, k > 0, k < 60 else { return nil }
        if score[30] > best * 0.8 { return 0 }
        return Double(k - 30) / 10
    }

    // MARK: Remembering

    func hear(_ energy: Float, at t: Double) {
        let i = Int(t)
        guard i >= 0, i < heard.count else { return }
        let v = UInt8(min(max(energy, 0.01), 1) * 255)
        heard[i] = heard[i] == 0 ? v : UInt8((Int(heard[i]) * 3 + Int(v)) / 4)
    }

    private static let limit = 300
    private lazy var file: URL? = {
        guard let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("Aitore") else { return nil }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("songs.json")
    }()
    private lazy var store: [String: String] = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]

    /// Half a song is worth keeping; parts that were skipped keep what was known of them
    func keep() {
        guard !key.isEmpty, heard.filter({ $0 > 0 }).count * 2 > heard.count, heard.count > 30 else { return }
        if known.count == heard.count { for i in heard.indices where heard[i] == 0 { heard[i] = known[i] } }
        store[key] = Data(heard).base64EncodedString()
        while store.count > Self.limit, let k = store.keys.first(where: { $0 != key }) { store[k] = nil }
        if let f = file, let d = try? JSONEncoder().encode(store) { try? d.write(to: f, options: .atomic) }
    }

    // MARK: Genre

    private var genres: [String: String] = [:]
    /// From Apple's open catalogue, by the artist: it tells where the lead of such music lies
    private func lookUpGenre(_ title: String, _ artist: String, _ k: String) {
        guard !artist.isEmpty else { return }
        if let g = genres[artist] { BeatFinder.shared.taste = Taste(genre: g); return }
        var q = URLComponents(string: "https://itunes.apple.com/search")!
        q.queryItems = [URLQueryItem(name: "term", value: artist), URLQueryItem(name: "entity", value: "musicArtist"), URLQueryItem(name: "limit", value: "1")]
        URLSession.shared.dataTask(with: URLRequest(url: q.url!, timeoutInterval: 6)) { [weak self] data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            guard let g = ((j?["results"] as? [[String: Any]])?.first)?["primaryGenreName"] as? String else { return }
            DispatchQueue.main.async {
                self?.genres[artist] = g
                if self?.key == k { BeatFinder.shared.taste = Taste(genre: g) }
            }
        }.resume()
    }
}
