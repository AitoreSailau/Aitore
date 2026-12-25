import Cocoa
import SwiftUI
import Combine

// MARK: - Lyrics
//
// Lyrics of the current track from LRCLIB (lrclib.net: free, no key). Synced lyrics highlight the
// line being sung. Nothing is fetched while the lyrics window is closed.

/// Look of the lyrics window, shared by the window's own controls and the settings
final class LyricsPrefs: ObservableObject {
    static let shared = LyricsPrefs()
    private static let d = UserDefaults.standard
    @Published var opacity = d.object(forKey: "lyricsOpacity") as? Double ?? 0.85 { didSet { Self.d.set(opacity, forKey: "lyricsOpacity") } }
    @Published var fontSize = d.object(forKey: "lyricsFontSize") as? Double ?? 20 { didSet { Self.d.set(fontSize, forKey: "lyricsFontSize") } }
    @Published var centered = d.bool(forKey: "lyricsCentered") { didSet { Self.d.set(centered, forKey: "lyricsCentered") } }
    /// The line being sung in the artwork colour instead of white
    @Published var accentLine = d.bool(forKey: "lyricsAccentLine") { didSet { Self.d.set(accentLine, forKey: "lyricsAccentLine") } }
    /// Lines in turn in the colours of a many-coloured cover, like the lettering of In Rainbows
    @Published var rainbow = d.object(forKey: "lyricsRainbow") as? Bool ?? true { didSet { Self.d.set(rainbow, forKey: "lyricsRainbow") } }
    @Published var onTop = d.object(forKey: "lyricsOnTop") as? Bool ?? true { didSet { Self.d.set(onTop, forKey: "lyricsOnTop") } }
    /// Corner radius of the window; 0 is square
    @Published var corner = d.object(forKey: "lyricsCorner") as? Double ?? 10 { didSet { Self.d.set(corner, forKey: "lyricsCorner") } }
    /// 0...1: glow of the line being sung
    @Published var glow = d.object(forKey: "lyricsGlow") as? Double ?? 0.5 { didSet { Self.d.set(glow, forKey: "lyricsGlow") } }
    /// Backgrounds drawn together, as bits; until 2.1 there was one, kept under "lyricsBackdrop"
    @Published var shapes = d.object(forKey: "lyricsShapes") as? Int ?? (LyricsBackdrop.simple.contains(oldBackdrop) ? 0 : oldBackdrop.bit) { didSet { Self.d.set(shapes, forKey: "lyricsShapes") } }
    /// What there is when none of them is chosen
    @Published var simple = LyricsBackdrop(rawValue: d.integer(forKey: "lyricsSimple")) == .plain || oldBackdrop == .plain && d.object(forKey: "lyricsSimple") == nil ? LyricsBackdrop.plain : .flow { didSet { Self.d.set(simple.rawValue, forKey: "lyricsSimple") } }
    private static var oldBackdrop: LyricsBackdrop { LyricsBackdrop(rawValue: d.integer(forKey: "lyricsBackdrop")) ?? .mist }
    /// 0...100: brightness of the dots in the mist, and how fast its colours change
    @Published var dots = d.object(forKey: "lyricsDots") as? Double ?? 50 { didSet { Self.d.set(dots, forKey: "lyricsDots") } }
    @Published var mistPace = d.object(forKey: "lyricsMistPace") as? Double ?? 40 { didSet { Self.d.set(mistPace, forKey: "lyricsMistPace") } }
    /// 0...100: how fast the mist drifts
    @Published var mistMotion = d.object(forKey: "lyricsMistMotion") as? Double ?? 50 { didSet { Self.d.set(mistMotion, forKey: "lyricsMistMotion") } }
    /// 0...100: how fast the dots change places; 0: they stand still
    @Published var mistDance = d.object(forKey: "lyricsMistDance") as? Double ?? 50 { didSet { Self.d.set(mistDance, forKey: "lyricsMistDance") } }
    /// 0...100: height of the waves in the dots, strength of their pulse; each can be switched off
    @Published var mistPulse = d.object(forKey: "lyricsMistPulse") as? Double ?? 60 { didSet { Self.d.set(mistPulse, forKey: "lyricsMistPulse") } }
    @Published var wavesOn = d.object(forKey: "lyricsWavesOn") as? Bool ?? true { didSet { Self.d.set(wavesOn, forKey: "lyricsWavesOn") } }
    @Published var pulseOn = d.object(forKey: "lyricsPulseOn") as? Bool ?? true { didSet { Self.d.set(pulseOn, forKey: "lyricsPulseOn") } }
    @Published var mistWaves = d.object(forKey: "lyricsMistWaves") as? Double ?? 60 { didSet { Self.d.set(mistWaves, forKey: "lyricsMistWaves") } }
    /// Move the lines to where the voice is heard, for songs whose times are off
    @Published var toVoice = d.bool(forKey: "lyricsToVoice") { didSet { Self.d.set(toVoice, forKey: "lyricsToVoice") } }
    /// 0...100: a few wisps or dense mist
    @Published var mistAmount = d.object(forKey: "lyricsMistAmount") as? Double ?? 70 { didSet { Self.d.set(mistAmount, forKey: "lyricsMistAmount") } }
    /// The mist moves to the music; how strongly, altogether and to each part of it
    @Published var listens = d.object(forKey: "lyricsListens") as? Bool ?? true { didSet { Self.d.set(listens, forKey: "lyricsListens") } }
    @Published var hearAll = d.object(forKey: "lyricsHearAll") as? Double ?? 50 { didSet { Self.d.set(hearAll, forKey: "lyricsHearAll") } }
    @Published var hearBass = d.object(forKey: "lyricsHearBass") as? Double ?? 35 { didSet { Self.d.set(hearBass, forKey: "lyricsHearBass") } }
    @Published var hearHits = d.object(forKey: "lyricsHearHits") as? Double ?? 20 { didSet { Self.d.set(hearHits, forKey: "lyricsHearHits") } }
    @Published var hearVoice = d.object(forKey: "lyricsHearVoice") as? Double ?? 70 { didSet { Self.d.set(hearVoice, forKey: "lyricsHearVoice") } }
    @Published var hearHigh = d.object(forKey: "lyricsHearHigh") as? Double ?? 40 { didSet { Self.d.set(hearHigh, forKey: "lyricsHearHigh") } }
    var isListening: Bool { shapes & ~LyricsBackdrop.mist.bit != 0 || (shapes != 0 && listens) }
    var listenStyle: AuraStyle.Listen? { listens ? .init(all: hearAll, voice: hearVoice, bass: hearBass, drums: hearHits, noise: hearHigh) : nil }
    /// No background at all: only the glowing text is on screen
    var textOnly: Bool { opacity < 0.03 }
    /// Milliseconds; positive: lines light up earlier
    @Published var offsetMs = d.integer(forKey: "lyricsOffsetMs") { didSet { Self.d.set(offsetMs, forKey: "lyricsOffsetMs") } }

    func reset() { opacity = 0.85; fontSize = 20; centered = false; accentLine = false; rainbow = true; onTop = true; corner = 10; glow = 0.5; offsetMs = 0; shapes = LyricsBackdrop.mist.bit; simple = .flow; dots = 50; mistPace = 40; mistMotion = 50; mistDance = 50; mistWaves = 60; mistPulse = 60; wavesOn = true; pulseOn = true; mistAmount = 70; toVoice = false
        listens = true; hearAll = 50; hearVoice = 70; hearBass = 35; hearHits = 20; hearHigh = 40 }
}

final class Lyrics: ObservableObject {
    struct Line: Identifiable, Equatable {
        let id: Int
        let time: Double      // seconds; -1 for plain (unsynced) lyrics
        let text: String
    }
    enum State: Equatable { case idle, loading, notFound, failed, ready }

    @Published private(set) var lines: [Line] = []
    @Published private(set) var synced = false
    @Published private(set) var state: State = .idle
    @Published private(set) var current = -1       // index of the line being sung

    private var key = ""
    private var cache: [String: ([Line], Bool)] = [:]
    private var task: URLSessionDataTask?
    private var ticker: Timer?
    /// The exact entry of the song had no times, the search may find one that does
    private var plainOnly = false

    func load(title: String, artist: String, album: String, duration: Double) {
        let k = "\(artist)\u{1}\(title)"
        guard k != key else { return }
        key = k
        task?.cancel()
        current = -1; plainOnly = false
        guard !title.isEmpty else { lines = []; state = .idle; return }
        if let c = cache[k] { lines = c.0; synced = c.1; state = c.0.isEmpty ? .notFound : .ready; listen(title, artist, duration); return }
        lines = []; state = .loading

        var q = URLComponents(string: "https://lrclib.net/api/get")!
        q.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        fetch(q.url!, key: k, title: title, artist: artist, duration: duration) { [weak self] found in
            guard let self = self, !found, self.key == k else { return }
            // No exact match (other album or length): search by title and artist
            var s = URLComponents(string: "https://lrclib.net/api/search")!
            s.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
            self.fetch(s.url!, key: k, title: title, artist: artist, duration: duration) { [weak self] found in
                guard let self = self, !found, self.key == k else { return }
                self.cache[k] = ([], false)
                self.state = .notFound
            }
        }
    }

    /// Without times: they are made while the song plays
    private func listen(_ title: String, _ artist: String, _ duration: Double) {
        guard !lines.isEmpty else { return }
        if made == nil {
            made = NotificationCenter.default.addObserver(forName: Timekeeper.made, object: nil, queue: .main) { [weak self] n in
                guard let self = self, let k = n.object as? String, let own = Timekeeper.saved(k).map(Lyrics.parse), !own.isEmpty else { return }
                self.cache[k] = (own, true)
                guard self.key == k else { return }
                self.lines = own; self.synced = true; self.state = .idle; self.state = .ready
            }
        }
        Timekeeper.shared.song(title: title, artist: artist, duration: duration, lines: lines.map { $0.text }, times: synced ? lines.map { $0.time } : nil)
    }
    private var made: NSObjectProtocol?
    deinit { made.map(NotificationCenter.default.removeObserver) }

    /// The lines, if they are of this song: they are loaded only while the window is open
    func lines(title: String, artist: String) -> [Line] { key == "\(artist)\u{1}\(title)" ? lines : [] }

    /// `done(true)` when lyrics were found and shown
    private func fetch(_ url: URL, key k: String, title: String, artist: String, duration: Double, done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: url, timeoutInterval: 10)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        req.setValue("Aitore/\(v)", forHTTPHeaderField: "User-Agent")
        task = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            DispatchQueue.main.async {
                guard let self = self, self.key == k else { return }
                if (error as? URLError)?.code == .cancelled { return }
                if error != nil || (code != 200 && code != 404) { self.state = .failed; return }
                // /get returns one object, /search a list
                let items = (json as? [[String: Any]]) ?? ((json as? [String: Any]).map { [$0] } ?? [])
                if let lines = Lyrics.best(items, duration: duration) {
                    self.lines = lines; self.synced = true
                } else {
                    if json is [String: Any], !self.plainOnly { self.plainOnly = true; done(false); return }
                    guard let plain = items.lazy.compactMap({ $0["plainLyrics"] as? String }).first(where: { !$0.isEmpty }) else { done(false); return }
                    if let own = Timekeeper.saved(k).map(Lyrics.parse), !own.isEmpty {
                        self.lines = own; self.synced = true
                    } else {
                        self.lines = plain.components(separatedBy: "\n").enumerated().map { Line(id: $0, time: -1, text: $1.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        self.synced = false
                    }
                }
                if self.cache.count > 40 { self.cache.removeAll() }
                self.cache[k] = (self.lines, self.synced)
                self.state = self.lines.isEmpty ? .notFound : .ready
                self.listen(title, artist, duration)
                done(!self.lines.isEmpty)
            }
        }
        task?.resume()
    }

    /// The timed lyrics that belong to this recording. The same song is there as a radio edit, an extended
    /// mix, live: with the times of another version every line would be off. So only those as long as the
    /// song count, and among them the times most of them agree on. nil: rather no times than wrong ones
    static func best(_ items: [[String: Any]], duration: Double) -> [Line]? {
        let all = items.compactMap { i -> (off: Double, lines: [Line])? in
            guard let lrc = i["syncedLyrics"] as? String, !lrc.isEmpty else { return nil }
            let lines = parse(lrc)
            guard let last = lines.last else { return nil }
            let length = (i["duration"] as? NSNumber)?.doubleValue ?? 0
            // Lines after the end of the song give another version away, whatever length it claims
            let over = duration > 0 ? max(last.time - duration - 1, 0) * 3 : 0
            return ((duration > 0 && length > 0 ? abs(length - duration) : 0) + over, lines)
        }
        guard let closest = all.map({ $0.off }).min(), closest <= 6 else { return nil }
        let near = all.filter { $0.off <= max(closest + 1, 2) }.map { $0.lines }
        func start(_ l: [Line]) -> Double { l.first { !$0.text.isEmpty }?.time ?? 0 }
        func votes(_ l: [Line]) -> Int { near.filter { abs(start($0) - start(l)) < 0.7 && abs($0.last!.time - l.last!.time) < 2.5 }.count }
        let most = near.map(votes).max() ?? 0
        return near.first { votes($0) == most }
    }

    /// "[01:23.45] text" lines; a line may carry several time tags
    static func parse(_ lrc: String) -> [Line] {
        var out: [(Double, String)] = []
        for raw in lrc.components(separatedBy: "\n") {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                let parts = tag.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append((t, text)) }
        }
        return out.sorted { $0.0 < $1.0 }.enumerated().map { Line(id: $0, time: $1.0, text: $1.1) }
    }

    /// Fixed lines for the example in the settings
    static func sample() -> Lyrics {
        let l = Lyrics()
        l.lines = [tr("Так выглядят прошлые строки"), tr("Эту строку сейчас поют"), tr("Эта будет следующей"), tr("И ещё одна за ней")]
            .enumerated().map { Line(id: $0, time: Double($0), text: $1) }
        l.synced = true
        l.current = 1
        l.state = .ready
        return l
    }

    /// Follows the playback position 4 times a second, only while the window is open and music plays
    func follow(_ spotify: Player, active: Bool) {
        ticker?.invalidate(); ticker = nil
        guard active, synced else { return }
        let tick = { [weak self, weak spotify] in
            guard let self = self, let sp = spotify else { return }
            let pos = sp.currentPosition + 0.25 + Double(LyricsPrefs.shared.offsetMs) / 1000        // show the line a moment before it is sung
            let moved = LyricsPrefs.shared.toVoice ? SongMap.shared.shift : 0
            var idx = -1
            for (i, l) in self.lines.enumerated() { if l.time + moved <= pos { idx = i } else { break } }
            if idx != self.current { self.current = idx }
        }
        tick()
        if spotify.playing {
            ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in tick() }
        }
    }
}

// MARK: Lyrics view

struct LyricsView: View {
    @ObservedObject var spotify: Player
    @ObservedObject var lyrics: Lyrics
    @ObservedObject var prefs = LyricsPrefs.shared
    @ObservedObject var themes = ThemeStore.shared
    @ObservedObject var colors = IslandPrefs.shared
    let close: () -> Void
    /// Set in the settings: this theme, whatever is playing
    var example: LyricsTheme?
    @State private var hover = false

    private var theme: LyricsTheme? {
        example ?? themes.theme(title: spotify.title, artist: spotify.artist, album: spotify.album, lines: lyrics.lines)
    }
    private static let noTheme = LyricsTheme()
    @ViewBuilder private func particles(_ t: LyricsTheme?, _ layer: LyricsTheme.Layer) -> some View {
        if let t = t, t.layer == layer, !t.particles.isEmpty {
            ParticlesView(theme: t, running: spotify.playing || example != nil).allowsHitTesting(false)
        }
    }

    /// With no background the mouse brings a faint one back, so that the window can be moved and resized
    private var background: Double { prefs.textOnly ? (hover ? 0.35 : 0) : prefs.opacity }

    var body: some View {
        let theme = self.theme, ownColors = theme?.backgroundColor.isEmpty ?? true
        return ZStack(alignment: .top) {
            // Frosted glass tinted with the artwork colour; the opacity slider fades both
            if example == nil { Blur(radius: prefs.corner).opacity(background) }
            RoundedRectangle(cornerRadius: prefs.corner, style: .circular)
                .fill(LinearGradient(colors: [theme.flatMap { LyricsTheme.color($0.backgroundColor) }?.opacity(0.8) ?? spotify.accent.opacity(0.55), Color.black.opacity(0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(background)
                .animation(.easeInOut(duration: 0.5), value: spotify.accent)
            // Instead of the accent, unless the theme has its own background
            if prefs.shapes != 0, ownColors {
                Color.black.opacity(0.28)
                    .clipShape(RoundedRectangle(cornerRadius: prefs.corner, style: .circular))
                    .opacity(background)
                AuraView(style: AuraStyle(palette: spotify.palette, dots: prefs.dots, pace: prefs.mistPace, motion: prefs.mistMotion, dance: prefs.mistDance, waves: prefs.wavesOn ? prefs.mistWaves : 0, pulse: prefs.pulseOn ? prefs.mistPulse : 0, amount: prefs.mistAmount, listen: prefs.listenStyle, playing: spotify.playing && background > 0, shapes: prefs.shapes))
                    .clipShape(RoundedRectangle(cornerRadius: prefs.corner, style: .circular))
                    .opacity(background)
                    .allowsHitTesting(false)
            } else if prefs.simple == .flow, ownColors {
                FlowView(style: colors.flowStyle(spotify), span: 0.7)
                    .opacity(0.5)
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: prefs.corner, style: .circular))
                    .opacity(background)
                    .allowsHitTesting(false)
            }

            particles(theme, .below).clipShape(RoundedRectangle(cornerRadius: prefs.corner))
            if let t = theme { DecorationsView(theme: t) }

            VStack(spacing: 0) {
                header
                    .opacity(prefs.textOnly && !hover ? 0 : 1)
                content(theme)
            }
            if let t = theme, t.groundSnow > 0 {
                GroundSnow(amount: t.groundSnow).fill(SnowColor.fill)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: -1)
                    .clipShape(RoundedRectangle(cornerRadius: prefs.corner))
                    .allowsHitTesting(false)
            }
            particles(theme, .above).clipShape(RoundedRectangle(cornerRadius: prefs.corner))
        }
        .animation(.easeInOut(duration: 0.2), value: background)
        .onHover { hover = $0 }
        .frame(minWidth: 260, minHeight: 200)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Artwork(image: spotify.artwork, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(spotify.title).font(.system(size: 13, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                Text(spotify.artist).font(.system(size: 11)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .trailing) {
            // Controls float over the title while the mouse is over the window
            HStack(spacing: 4) {
                Image(systemName: "circle.lefthalf.filled").font(.system(size: 11)).foregroundColor(spotify.accent)
                Slider(value: $prefs.opacity, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 70)
                IconButton(symbol: "textformat.size.smaller", size: 11, tint: spotify.accent) {
                    prefs.fontSize = max(12, prefs.fontSize - 2)
                }
                IconButton(symbol: "textformat.size.larger", size: 11, tint: spotify.accent) {
                    prefs.fontSize = min(48, prefs.fontSize + 2)
                }
                IconButton(symbol: "xmark", size: 11, tint: spotify.accent, action: close)
                    .help(tr("Закрыть"))
            }
            .padding(.leading, 8)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .opacity(hover ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: hover)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(WindowDragArea())
    }

    @ViewBuilder private func content(_ theme: LyricsTheme?) -> some View {
        switch lyrics.state {
        case .ready:
            lines(theme)
            if !lyrics.synced { TimesNote() }
        case .loading:
            message(tr("Ищу текст…"))
        case .notFound:
            message(tr("Текст этой песни не найден"))
        case .failed:
            message(tr("Нет связи с LRCLIB"))
        case .idle:
            message(tr("Ничего не играет"))
        }
    }

    private func message(_ t: String) -> some View {
        Text(t).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lines(_ theme: LyricsTheme?) -> some View {
        let color = { (hex: String?) in hex.flatMap(LyricsTheme.color).map { Palette.rgb(NSColor($0)) } }
        let white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let textColor = color(theme?.textColor)
        let rainbow = prefs.rainbow && textColor == nil && spotify.palette.count >= 4
        // The mist has the colours of the cover too: lines on it are paler, with a dark edge
        let mist = prefs.shapes != 0 && !prefs.textOnly && theme?.backgroundColor.isEmpty ?? true
        let pale = { (c: NSColor, t: CGFloat) in mist ? Palette.mix(c, white, t) : c }
        let clear = 0.3 * (1 - prefs.opacity) + (rainbow ? 0.15 : 0) + (mist ? 0.15 : 0)       // brighter without a background
        return LinesView(lines: lyrics.lines, current: lyrics.current, style: LineStyle(
            theme: theme ?? Self.noTheme, fontSize: prefs.fontSize, centered: prefs.centered, synced: lyrics.synced,
            colors: rainbow ? spotify.palette.map { pale($0, 0.45) } : [textColor ?? white],
            current: rainbow || textColor != nil || !prefs.accentLine ? nil : spotify.palette.first.map { pale($0, 0.35) },
            past: 0.3 + clear, next: 0.5 + clear,
            glow: prefs.glow, glowColor: rainbow ? nil : color(theme?.glowColor) ?? spotify.palette.first,
            edge: max(1 - prefs.opacity, mist ? 0.75 : 0))) { line in
                if lyrics.synced { spotify.seek(max(line.time + (prefs.toVoice ? SongMap.shared.shift : 0), 0)) }
            }
    }
}

/// Under lyrics without times: how far the listening is
private struct TimesNote: View {
    @ObservedObject var times = Timekeeper.shared
    var body: some View {
        Group {
            switch times.state {
            case .listening(let part): Text(tr("Слушаю песню, чтобы расставить строки · %@ %", "\(part)"))
            case .working: Text(tr("Расставляю строки…"))
            case .failed: Text(tr("Слова в песне не разобрать, строки остались без времени"))
            case .idle: EmptyView()
            }
        }
        .font(.system(size: 11)).foregroundColor(.white.opacity(0.55)).lineLimit(2).padding(.horizontal, 16).padding(.bottom, 10)
    }
}

// MARK: Lyrics window

final class LyricsWindow: NSObject, NSWindowDelegate {
    let lyrics = Lyrics()
    private let spotify: Player
    private var panel: NSPanel?
    private var bag: [AnyCancellable] = []

    var isOpen: Bool { panel?.isVisible == true }
    /// The open island shows the line being sung, from the same text
    var onIsland = false { didSet { if onIsland != oldValue { sync() } } }
    private var needed: Bool { isOpen || onIsland }

    init(spotify: Player) {
        self.spotify = spotify
        super.init()
        // New track, play/pause or seek: reload and re-follow, but only while somebody looks
        spotify.$trackKey.combineLatest(spotify.$playing)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.sync() }
            .store(in: &bag)
        // The window has its own opacity slider too; a shadow around bare text would look like dirt
        LyricsPrefs.shared.$opacity.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.panel?.hasShadow = !LyricsPrefs.shared.textOnly }
        }.store(in: &bag)
        Timekeeper.shared.now = { [weak spotify] in
            spotify.map { Timekeeper.Now(title: $0.title, artist: $0.artist, position: $0.currentPosition, duration: $0.duration, playing: $0.playing) }
        }
        SongMap.shared.position = { [weak spotify] in spotify?.currentPosition ?? 0 }
        lyrics.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.follow()
                SongMap.shared.lyrics(self.lyrics.state == .ready ? self.lyrics.lines : [], synced: self.lyrics.synced, duration: self.spotify.duration)
            }
        }.store(in: &bag)
    }

    func toggle() { isOpen ? close() : open() }

    func open() {
        if panel == nil { make() }
        panel?.orderFrontRegardless()
        sync()
    }

    func close() {
        panel?.orderOut(nil)
        follow()
    }

    private func make() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 440),
                        // Borderless: a titled window has its own corners and a close button
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = !LyricsPrefs.shared.textOnly
        p.isMovableByWindowBackground = true
        p.level = LyricsPrefs.shared.onTop ? .floating : .normal
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.minSize = NSSize(width: 260, height: 200)
        p.delegate = self
        let host = NSHostingView(rootView: LyricsView(spotify: spotify, lyrics: lyrics) { [weak self] in self?.close() })
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 440)), edges = ResizeFrameView(frame: .zero)
        for v in [host, edges] as [NSView] {
            v.frame = box.bounds
            v.autoresizingMask = [.width, .height]
            box.addSubview(v)
        }
        edges.onResize = { [weak self] active in
            LinesNSView.resizing = active
            if !active { self?.panel?.saveFrame(usingName: "SabinaLyrics"); self?.panel?.invalidateShadow() }
        }
        spotify.$accent.receive(on: DispatchQueue.main).sink { [weak edges] c in
            edges?.color = Palette.rgb(NSColor(c)).cgColor
        }.store(in: &bag)
        LyricsPrefs.shared.$corner.sink { [weak edges] r in edges?.radius = CGFloat(r) }.store(in: &bag)
        p.contentView = box
        if !p.setFrameUsingName("SabinaLyrics") {
            if let s = NSScreen.main?.visibleFrame {
                p.setFrameOrigin(NSPoint(x: s.maxX - 360, y: s.maxY - 470))
            }
        }
        p.setFrameAutosaveName("SabinaLyrics")
        panel = p
    }

    /// Called by the settings
    func applyPrefs() {
        panel?.level = LyricsPrefs.shared.onTop ? .floating : .normal
        if needed { follow() }
        DispatchQueue.main.async { self.panel?.invalidateShadow() }      // the shadow follows the corners
    }

    private func sync() {
        guard needed else { follow(); return }
        SongMap.shared.song(title: spotify.title, artist: spotify.artist, duration: spotify.duration)
        lyrics.load(title: spotify.title, artist: spotify.artist, album: spotify.album, duration: spotify.duration)
        follow()
    }

    private func follow() {
        lyrics.follow(spotify, active: needed)
    }

    func windowWillClose(_ notification: Notification) {
        lyrics.follow(spotify, active: onIsland)
    }
}

/// Behind-window blur, like system HUD panels
struct Blur: NSViewRepresentable {
    var radius: Double
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    /// Blur of what is behind the window is cut by a mask image, not by layer clipping
    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        let r = CGFloat(radius)
        guard r > 0 else { v.maskImage = nil; return }
        let side = 2 * r + 1
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        v.maskImage = img
    }
}

/// Dragging this area moves the window
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ v: DragView, context: Context) {}
}
