import Foundation
import AVFoundation
import Speech
import NaturalLanguage
import CryptoKit

// MARK: - Times for lyrics that have none
//
// LRCLIB often has the words of a song without the time of each line. Then Aitore listens to the song once,
// the way the equalizer does, macOS turns the singing into words with their times (on the Mac, nothing is
// sent), and those are laid against the known text. The sound is kept in memory only until that is done;
// the times are kept in a file, so the next time the song has karaoke at once.
//
// Needs macOS 26: earlier recognizers lose the times in long recordings.

final class Timekeeper: ObservableObject {
    static let shared = Timekeeper()
    enum State: Equatable { case idle, listening(Int), working, failed }
    struct Now { let title: String, artist: String, position: Double, duration: Double, playing: Bool }
    struct Word: Equatable { let time: Double, text: String }

    @Published private(set) var state: State = .idle
    /// What plays, set by the lyrics window
    var now: () -> Now? = { nil }
    /// The equalizer's capture must start or stop
    var onChange: (() -> Void)?
    static let made = Notification.Name("aitore.times")

    static let rate = 16000.0
    static var supported: Bool { if #available(macOS 26.0, *) { return Spectrum.supported }; return false }
    static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "lyricsMakeTimes") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "lyricsMakeTimes"); if !newValue { shared.drop() } }
    }
    /// For measuring: songs with known times are listened to as well, and the difference is written to a file
    private static var testing: Bool { UserDefaults.standard.bool(forKey: "timingTest") }

    static func key(_ title: String, _ artist: String) -> String { "\(artist)\u{1}\(title)" }

    // MARK: The song being listened to (main thread)

    private var key = "", title = "", lines: [String] = [], known: [Double]?, duration = 0.0
    private var timer: Timer?
    private var tried = Set<String>()        // not again until the app restarts

    /// Lyrics were loaded: `times` when they have any
    func song(title: String, artist: String, duration: Double, lines: [String], times: [Double]?) {
        let k = Self.key(title, artist)
        guard k != key else { return }
        finish()
        guard Self.supported, Self.isOn, times == nil || Self.testing, !tried.contains(k), duration > 40, duration < 900,
              lines.filter({ !$0.isEmpty }).count >= 6 else { return }
        key = k; self.title = title; self.lines = lines; known = times; self.duration = duration
        lock.lock()
        sound = [Int16](repeating: 0, count: Int((duration + 2) * Self.rate)); covered = [Bool](repeating: false, count: Int(duration) + 3)
        next = -1; anchor = nil; wanted = true
        lock.unlock()
        state = .listening(0)
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        onChange?()
    }

    private func tick() {
        guard let n = now(), Self.key(n.title, n.artist) == key else { finish(); return }
        lock.lock()
        anchor = n.playing ? (n.position, CACurrentMediaTime()) : nil
        let part = share
        lock.unlock()
        if state != .listening(part) { state = .listening(part) }
        if n.position > duration - 1.5, part >= 90 { finish() }
    }

    private func drop() {
        timer?.invalidate(); timer = nil; key = ""
        lock.lock(); wanted = false; sound = []; covered = []; lock.unlock()
        state = .idle
        onChange?()
    }

    private func finish() {
        guard !key.isEmpty else { return }
        lock.lock(); let heard = sound, part = share; lock.unlock()
        let k = key, text = lines, times = known, name = title, length = duration
        drop()
        guard part >= 85 else { return }                      // skipped through: the next time, then
        tried.insert(k)
        guard #available(macOS 26.0, *) else { return }
        state = .working
        Task.detached(priority: .utility) {
            var words = await Self.recognise(heard, text: text)
            words = await Self.again(heard, words, text, length)
            let made = Self.align(text, words, duration: length)
            if Self.testing { Self.note(name, words, made) }
            if let real = times { Self.report(name, text, words.count, made, real) }
            else if let m = made { Self.save(k, text, m) }
            await MainActor.run {
                if self.state == .working { self.state = made == nil && times == nil ? .failed : .idle }
                if made != nil, times == nil { NotificationCenter.default.post(name: Self.made, object: k) }
            }
        }
    }

    // MARK: Sound (audio thread)

    private let lock = NSLock()
    private var wanted = false
    private var sound: [Int16] = [], covered: [Bool] = []
    private var anchor: (position: Double, at: CFTimeInterval)?
    /// Where the next sample goes. Counted on, not worked out anew for each portion: a sample lost at every
    /// seam is a buzz that spoils the recognizer's times
    private var next = -1
    private var sum: Float = 0, count: Float = 0, phase = 0.0
    var isWanted: Bool { lock.lock(); defer { lock.unlock() }; return wanted }
    private var share: Int { covered.isEmpty ? 0 : min(covered.filter { $0 }.count * 100 / max(Int(duration), 1), 100) }

    /// One portion of the player's sound, just played
    func hear(_ block: [Float], rate: Double, at time: CFTimeInterval = CACurrentMediaTime()) {
        lock.lock(); defer { lock.unlock() }
        guard wanted, let a = anchor, rate > 0, !sound.isEmpty else { return }
        let place = a.position + time - a.at - Double(block.count) / rate
        if next < 0 || abs(place - Double(next) / Self.rate) > 0.4 { next = max(Int(place * Self.rate), 0); sum = 0; count = 0; phase = 0 }     // the start, or the song was wound
        let first = next
        for s in block {
            sum += s; count += 1; phase += Self.rate
            if phase >= rate {
                phase -= rate
                if next < sound.count { sound[next] = Int16(max(min(sum / count, 1), -1) * 32000) }
                next += 1; sum = 0; count = 0
            }
        }
        for s in Int(Double(first) / Self.rate)...Int(Double(next) / Self.rate) where s < covered.count { covered[s] = true }
    }

    // MARK: Words

    @available(macOS 26.0, *)
    static func recognise(_ sound: [Int16], text: [String]) async -> [Word] {
        let installed = await DictationTranscriber.installedLocales
        var all: [Word] = []
        for language in languages(text) {
            guard let locale = installed.first(where: { $0.language.languageCode?.identifier == language }) else { continue }
            all += await recognise(sound, locale: locale, text: text)
        }
        return all.sorted { $0.time < $1.time }
    }

    /// Places where lines went unheard, listened to once more on their own: after a long stretch of music the
    /// recognizer often misses the first words, and in a short piece it does not
    @available(macOS 26.0, *)
    static func again(_ sound: [Int16], _ words: [Word], _ text: [String], _ duration: Double) async -> [Word] {
        guard let first = lay(text, words, duration: duration) else { return words }
        var all = words
        for h in first.holes.prefix(12) where h.to - h.from > 1.5 {
            let from = max(h.from - 0.3, h.to - 45, 0), a = Int(from * rate), b = min(Int((h.to + 1) * rate), sound.count)
            guard a < b else { continue }
            let more = await recognise(Array(sound[a..<b]), text: text).map { Word(time: $0.time + from, text: $0.text) }.filter { $0.time < h.to }
            guard !more.isEmpty else { continue }
            all = all.filter { $0.time < from || $0.time >= h.to } + more
        }
        all.sort { $0.time < $1.time }
        guard let second = lay(text, all, duration: duration), second.sure > first.sure else { return words }
        return all
    }

    /// The language of the song, and the second one when there is a lot of it (Russian rap with English lines)
    static func languages(_ text: [String]) -> [String] {
        var share: [String: Int] = [:]
        for l in text where !l.isEmpty {
            let r = NLLanguageRecognizer()
            if l.range(of: "\\p{Cyrillic}", options: .regularExpression) != nil { share["ru", default: 0] += l.count; continue }
            r.processString(text.joined(separator: "\n").components(separatedBy: "\n").filter { $0.range(of: "\\p{Cyrillic}", options: .regularExpression) == nil }.joined(separator: "\n"))
            share[r.dominantLanguage?.rawValue ?? "en", default: 0] += l.count
        }
        let total = max(share.values.reduce(0, +), 1)
        return share.sorted { $0.value > $1.value }.filter { $0.value * 100 / total >= 15 }.prefix(2).map { $0.key }
    }

    @available(macOS 26.0, *)
    private static func recognise(_ sound: [Int16], locale: Locale, text: [String]) async -> [Word] {
        let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let mine = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: 1, interleaved: false) else { return [] }
        let analyzer = SpeechAnalyzer(modules: [module])
        let context = AnalysisContext()                        // the words it should expect
        // One by one: a whole line given as a hint comes back as one piece, without the time of each word
        let words = Set(text.filter { !isHeading($0) }.flatMap { $0.components(separatedBy: CharacterSet.alphanumerics.inverted) }.filter { $0.count > 3 })
        context.contextualStrings[.general] = Array(words.sorted { $0.count > $1.count }.prefix(100))
        try? await analyzer.setContext(context)
        let results = Task { () -> [Word] in
            var out: [Word] = []
            do {
                for try await r in module.results {
                    for run in r.text.runs {
                        guard let t = run.audioTimeRange else { continue }
                        out += spread(String(r.text[run.range].characters), from: t.start.seconds, to: t.end.seconds)
                    }
                }
            } catch {}
            return out
        }
        let step = Int(rate) * 2
        let input = AsyncStream<AnalyzerInput> { c in
            let converter = format == mine ? nil : AVAudioConverter(from: mine, to: format)
            for from in stride(from: 0, to: sound.count, by: step) {
                let n = min(step, sound.count - from)
                guard let b = AVAudioPCMBuffer(pcmFormat: mine, frameCapacity: AVAudioFrameCount(n)), let p = b.int16ChannelData?[0] else { break }
                for i in 0..<n { p[i] = sound[from + i] }
                b.frameLength = AVAudioFrameCount(n)
                guard let conv = converter else { c.yield(AnalyzerInput(buffer: b)); continue }
                guard let o = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(n) * format.sampleRate / rate) + 64) else { break }
                var given = false
                conv.convert(to: o, error: nil) { _, status in
                    status.pointee = given ? .noDataNow : .haveData
                    defer { given = true }
                    return given ? nil : b
                }
                c.yield(AnalyzerInput(buffer: o))
            }
            c.finish()
        }
        do {
            if let last = try await analyzer.analyzeSequence(input) { try await analyzer.finalizeAndFinish(through: last) }
            else { await analyzer.cancelAndFinishNow() }
        } catch { await analyzer.cancelAndFinishNow() }
        return await results.value
    }

    /// Several words with one time: each gets its share of it by length
    static func spread(_ text: String, from: Double, to: Double) -> [Word] {
        let words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let all = Double(words.reduce(0) { $0 + $1.count + 1 })
        var before = 0.0
        return words.map { w in
            defer { before += Double(w.count + 1) }
            return Word(time: from + (to - from) * before / max(all, 1), text: w)
        }
    }

    // MARK: Words against the text

    /// "[Припев]" and the like are not sung
    static func isHeading(_ l: String) -> Bool { l.hasPrefix("[") && l.hasSuffix("]") }

    /// The time of every line (nil for empty lines and headings); nil when too little of the song was understood
    static func align(_ text: [String], _ heard: [Word], duration: Double) -> [Double?]? { lay(text, heard, duration: duration)?.times }

    /// The same with the number of lines that were understood, and the places of the others
    static func lay(_ text: [String], _ heard: [Word], duration: Double) -> (times: [Double?], sure: Int, holes: [(from: Double, to: Double)])? {
        func plain(_ s: String) -> [Character] { Array(SpotifyAPI.sound(s)) }
        var words: [(line: Int, before: Int, at: [Character])] = []       // `before`: letters of the line before the word
        var size = [Int](repeating: 0, count: text.count)
        for (i, l) in text.enumerated() where !isHeading(l) {
            for w in l.components(separatedBy: CharacterSet.alphanumerics.inverted) {
                let p = plain(w)
                if !p.isEmpty { words.append((i, size[i], p)); size[i] += p.count + 1 }
            }
        }
        let said = heard.map { (time: $0.time, at: plain($0.text)) }.filter { !$0.at.isEmpty }
        let n = words.count, m = said.count
        guard n > 0, m > 0, n * m < 8_000_000 else { return nil }

        // The best pairing of the two in order. Words that follow each other in both count for more
        var alike: [String: Float] = [:]
        func gain(_ a: [Character], _ b: [Character]) -> Float {
            if a == b { return 0.3 + 0.7 * Float(min(a.count, 6)) / 6 }
            guard min(a.count, b.count) >= 3, abs(a.count - b.count) <= max(a.count, b.count) / 2 else { return 0 }
            let k = String(a) + " " + String(b)
            if let v = alike[k] { return v }
            let s = 1 - Float(SpotifyAPI.distance(a, b)) / Float(max(a.count, b.count))
            let v = s < 0.6 ? 0 : (s - 0.4) * Float(min(a.count, 6)) / 6
            alike[k] = v
            return v
        }
        var best = [Float](repeating: 0, count: m + 1), run = [Bool](repeating: false, count: m + 1)
        var from = [UInt8](repeating: 0, count: (n + 1) * (m + 1))        // 1: pair, 2: skip a word of the text, 3: skip a heard one
        for i in 1...n {
            var corner = best[0], cornerRun = run[0]
            for j in 1...m {
                let up = best[j], upRun = run[j]
                let g = gain(words[i - 1].at, said[j - 1].at)
                let pair = g > 0 ? corner + g + (cornerRun ? 0.25 : 0) : -1
                var v = up, d: UInt8 = 2, r = false
                if best[j - 1] > v { v = best[j - 1]; d = 3 }
                if pair > v { v = pair; d = 1; r = true }
                best[j] = v; run[j] = r; from[i * (m + 1) + j] = d
                corner = up; cornerRun = upRun
            }
        }
        var found = [[(before: Int, count: Int, time: Double)]](repeating: [], count: text.count)
        var i = n, j = m
        while i > 0, j > 0 {
            switch from[i * (m + 1) + j] {
            case 1: found[words[i - 1].line].insert((words[i - 1].before, words[i - 1].at.count, said[j - 1].time), at: 0); i -= 1; j -= 1
            case 2: i -= 1
            default: j -= 1
            }
        }

        // Lines that were understood
        // Seconds a letter: as fast as this song is sung, measured on the lines heard from end to end
        let paces = found.compactMap { h -> Double? in
            guard let a = h.first, let z = h.last, z.before - a.before >= 8, z.time > a.time, z.time - a.time < 12 else { return nil }
            return (z.time - a.time) / Double(z.before - a.before)
        }.sorted()
        let pace = paces.count < 3 ? 0.1 : min(max(paces[paces.count / 2], 0.05), 0.3)
        var start = [Double?](repeating: nil, count: text.count), end = start
        let sung = text.indices.filter { size[$0] > 0 }
        var floor = 0.0
        for l in sung {
            var hits = found[l]
            guard !hits.isEmpty else { continue }
            let middle = hits.map { $0.time }.sorted()[hits.count / 2]
            hits = hits.filter { abs($0.time - middle) < 6 }
            guard let f = hits.first, let z = hits.last, Double(hits.reduce(0) { $0 + $1.count + 1 }) >= 0.35 * Double(size[l]) else { continue }
            start[l] = max(f.time - Double(f.before) * pace, min(floor, f.time))
            end[l] = z.time + Double(size[l] - z.before) * pace
            floor = z.time
        }
        let sure = sung.filter { start[$0] != nil }
        guard sure.count * 2 >= sung.count, sure.count >= 4 else { return nil }

        // The others share the time between their neighbours
        var at = 0, holes: [(from: Double, to: Double)] = []
        while at < sung.count {
            guard start[sung[at]] == nil else { at += 1; continue }
            var to = at
            while to < sung.count, start[sung[to]] == nil { to += 1 }
            let group = sung[at..<to], need = group.map { Double(size[$0]) * pace + 0.3 }, all = need.reduce(0, +)
            let left = at > 0 ? end[sung[at - 1]] : nil, right = to < sung.count ? start[sung[to]] : nil
            holes.append((left ?? 0, right ?? duration))
            var t = left ?? max((right ?? all) - all, 0)
            var scale = 1.0
            if let a = left, let b = right { scale = min(max(b - a, 0) / all, 1.6) }
            else if let a = left { scale = min(max(duration - a, 0) / all, 1) }
            // Much more time than they need: an interlude, most likely where the text has an empty line
            var wait = [Int: Double]()
            if let a = left, let b = right, b - a - all > 3 {
                let breaks = (at...to).filter { k in k > 0 && k < sung.count && sung[k] - sung[k - 1] > 1 }
                if let k = breaks.first { scale = 1; wait[k - at] = b - a - all }
            }
            for (k, l) in group.enumerated() { t += wait[k] ?? 0; start[l] = t; t += need[k] * scale }
            at = to
        }
        var last = 0.0
        for l in sung { last = max(last, start[l] ?? last); start[l] = last }
        return (start, sure.count, holes)
    }

    // MARK: Files

    private static var folder: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Aitore/Times", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func file(_ key: String) -> URL {
        folder.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".lrc")
    }

    static func lrc(_ text: [String], _ times: [Double?]) -> String {
        zip(text, times).compactMap { l, t in t.map { String(format: "[%02d:%05.2f] ", Int($0 / 60), $0.truncatingRemainder(dividingBy: 60)) + l } }.joined(separator: "\n")
    }
    private static func save(_ key: String, _ text: [String], _ times: [Double?]) {
        try? (version + "\n" + lrc(text, times)).write(to: file(key), atomically: true, encoding: .utf8)
    }
    /// The times made earlier for this song
    static func saved(_ key: String) -> String? {
        (try? String(contentsOf: file(key), encoding: .utf8)).flatMap { $0.hasPrefix(version + "\n") ? $0 : nil }
    }
    /// Times made in an older, worse way are made anew
    private static let version = "[ve:2]"

    /// For measuring: what was heard
    private static func note(_ name: String, _ words: [Word], _ made: [Double?]?) {
        let line = name + "\n" + words.map { String(format: "%.1f:", $0.time) + $0.text }.joined(separator: " ") + "\n" + (made ?? []).map { $0.map { String(format: "%.1f", $0) } ?? "-" }.joined(separator: " ")
        try? line.write(to: folder.appendingPathComponent("heard.txt"), atomically: true, encoding: .utf8)
    }

    private static func report(_ name: String, _ text: [String], _ words: Int, _ made: [Double?]?, _ real: [Double]) {
        var line = "\(name): heard \(words) words of \(text.joined(separator: " ").split(separator: " ").count)"
        if let m = made {
            let off = zip(m, real).compactMap { a, b in a.map { $0 - b } }, far = off.map(abs).sorted()
            if !far.isEmpty {
                line += String(format: ", lines %d, off by %+.2f s in the middle, half within %.2f, nine of ten within %.2f, under 0.6 s: %d %%",
                               far.count, off.sorted()[off.count / 2], far[far.count / 2], far[far.count * 9 / 10], far.filter { $0 < 0.6 }.count * 100 / far.count)
            }
        } else { line += ", too little understood" }
        let u = folder.appendingPathComponent("test.txt")
        let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: u, atomically: true, encoding: .utf8)
    }
}
