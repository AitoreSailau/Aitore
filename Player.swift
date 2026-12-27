import Cocoa
import SwiftUI
import CoreAudio

// MARK: - What is playing, in whatever app
//
// Spotify and Apple Music are read and driven with AppleScript and tell of changes themselves.
// Everything else (Yandex Music, Tidal, a browser …) comes from the system's Now Playing, but only
// when it is music. One app is shown at a time: the one that started playing last.

enum PlayerSource: Hashable {
    case spotify, music
    case other(id: String, name: String)

    var bundleID: String {
        switch self {
        case .spotify: return "com.spotify.client"
        case .music: return "com.apple.Music"
        case .other(let id, _): return id
        }
    }
    var name: String {
        switch self {
        case .spotify: return "Spotify"
        case .music: return "Apple Music"
        case .other(_, let n): return n
        }
    }
    /// Bundle identifiers whose sound belongs to this player, by prefix (helper processes play it in many apps)
    var audioBundles: [String] {
        bundleID == "com.apple.Safari" ? ["com.apple.Safari", "com.apple.WebKit"] : [bundleID]
    }
    /// Like, shuffle and repeat are known only for the apps with AppleScript
    var hasExtras: Bool { if case .other = self { return false } else { return true } }
    var app: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first }
}

/// Which apps may show up in the island
final class SourcePrefs: ObservableObject {
    static let shared = SourcePrefs()
    private static let d = UserDefaults.standard
    @Published var spotify = d.object(forKey: "sourceSpotify") as? Bool ?? true { didSet { Self.d.set(spotify, forKey: "sourceSpotify") } }
    @Published var music = d.object(forKey: "sourceMusic") as? Bool ?? true { didSet { Self.d.set(music, forKey: "sourceMusic") } }
    @Published var others = d.object(forKey: "sourceOthers") as? Bool ?? true { didSet { Self.d.set(others, forKey: "sourceOthers") } }
    @Published var browsers = d.object(forKey: "sourceBrowsers") as? Bool ?? true { didSet { Self.d.set(browsers, forKey: "sourceBrowsers") } }

    func allows(_ s: PlayerSource) -> Bool {
        switch s {
        case .spotify: return spotify
        case .music: return music
        case .other(let id, _): return others && (browsers || !MusicFilter.isBrowser(id))
        }
    }
}

/// Tells music from videos, calls, podcasts and voice messages in the system's Now Playing
enum MusicFilter {
    static let players = ["ru.yandex.desktop.music", "com.yandex.music", "ru.yandex.music", "com.tidal.desktop", "com.deezer", "com.amazon.music",
                          "com.qobuz", "com.soundcloud", "sh.cider", "com.ciderapp", "com.coppertino.vox", "com.swinsian", "co.brushedtype.doppler",
                          "com.foobar2000", "com.github.th-ch.youtube-music", "com.vk.music", "com.plexamp", "tv.plex.plexamp", "org.clementine", "com.roon"]
    static let browsers = ["com.apple.safari", "com.google.chrome", "org.mozilla", "com.microsoft.edgemac", "company.thebrowser", "com.brave.browser",
                           "ru.yandex.desktop.yandex-browser", "com.operasoftware", "com.vivaldi", "org.chromium", "com.duckduckgo", "app.zen-browser"]
    /// Never music, whatever they report
    static let never = ["com.apple.podcasts", "com.apple.ibooksx", "com.apple.tv", "com.apple.quicktimeplayerx", "com.apple.facetime"]

    private static func has(_ list: [String], _ id: String) -> Bool { let l = id.lowercased(); return list.contains { l.hasPrefix($0) } }
    static func isBrowser(_ id: String) -> Bool { has(browsers, id) }

    static func isMusic(id: String, name: String, title: String, artist: String, album: String, type: String, duration: Double) -> Bool {
        if title.isEmpty || has(never, id) { return false }
        if ["video", "podcast", "audiobook", "tvshow", "movie", "itunesu"].contains(where: { type.lowercased().contains($0) }) { return false }
        let n = name.lowercased()
        // A site installed as an app ("Яндекс Музыка", "YouTube Music") counts as a player
        if has(players, id) || n.hasSuffix("music") || n.hasSuffix("музыка") { return true }
        // Elsewhere: a song has an artist and an album; a video, a call or a voice message doesn't
        return !artist.isEmpty && !album.isEmpty && duration > 20 && duration < 1500
    }
}

/// One reading of a player
struct Reading {
    enum Art { case url(String), image(NSImage), lookUp, none }
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var playing: Bool
    var repeating = false
    var shuffling = false
    var liked: Bool?            // nil: the player doesn't tell
    var art = Art.none
}

/// The songs in the order they were played, each with its place. Songs get their place as soon as they are
/// seen, also those skipped before their cover came; `at` is the place of the last one seen.
struct CoverHistory {
    struct Cover { var id: String; var image: NSImage?; var colors: [NSColor]? }
    private(set) var covers: [Int: Cover] = [:]
    var at = 0
    private var presses: [(back: Bool, time: Double)] = []

    mutating func pressed(back: Bool, now: Double) { presses.append((back, now)) }

    /// Finds the place of a song that is now playing, or makes one: behind after "back", else ahead
    mutating func see(_ id: String, now: Double) {
        presses.removeAll { now - $0.time > 3 }
        // Answered by this song; one pressed just now may still have its own to come
        defer { presses.removeAll { now - $0.time > 0.4 } }
        // The press this song answers: one just now cannot have been answered yet
        let press = presses.last { now - $0.time > 0.08 } ?? presses.last
        let side = press.map { $0.back ? -1 : 1 }
        let near = [1, -1, 2, -2, 3, -3], onSide = side.map { s in (1...12).map { $0 * s } } ?? []
        if covers.isEmpty { covers[at] = Cover(id: id); return }
        if covers[at]?.id == id { return }
        if let d = (onSide + near).first(where: { covers[at + $0]?.id == id }) { at += d } else {
            let step = side ?? 1
            // Whatever was known on that side does not follow this song
            covers = covers.filter { ($0.key - at) * step <= 0 }
            at += step
            covers[at] = Cover(id: id)
        }
        covers = covers.filter { abs($0.key - at) <= 50 }
        for k in covers.keys where abs(k - at) > 8 { covers[k]?.image = nil }
    }

    mutating func picture(_ id: String, at place: Int, _ image: NSImage?, _ colors: [NSColor]?) {
        guard let i = image, covers[place]?.id == id, abs(place - at) <= 8 else { return }
        covers[place]?.image = i
        if let c = colors { covers[place]?.colors = c }
    }

    /// The song the player says comes next
    mutating func ahead(_ id: String, _ image: NSImage, _ colors: [NSColor]?) {
        if covers[at + 1]?.id != id { covers = covers.filter { $0.key <= at } }
        covers[at + 1] = Cover(id: id, image: image, colors: colors)
    }
}

final class Player: ObservableObject {
    @Published private(set) var source = PlayerSource.spotify
    @Published private(set) var running = false
    @Published private(set) var playing = false
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var duration: Double = 0      // seconds
    @Published private(set) var artwork: NSImage?
    @Published private(set) var repeating = false
    @Published private(set) var shuffling = false
    @Published private(set) var likedPressed = false      // Spotify does not report likes: only what we pressed for this track
    @Published private(set) var accent = Color(red: 0.11, green: 0.73, blue: 0.33)   // taken from the artwork
    @Published private(set) var palette: [NSColor] = [NSColor(deviceRed: 0.11, green: 0.73, blue: 0.33, alpha: 1)]   // up to 6, accent first
    @Published private(set) var trackKey = 0              // changes with every track: drives the change animation
    @Published private(set) var forward = true            // direction of the change animation
    @Published private(set) var album = ""

    /// The covers around the current one for the row on the lock screen: `slot` is the current place,
    /// the one before it holds the song played before, the one after it the next song when it is known
    @Published private(set) var covers: [Int: CoverHistory.Cover] = [:]
    @Published private(set) var slot = 0

    private var row = CoverHistory()
    private var pendingID = ""
    private var pendingAlbum = ""
    private var commitTimer: Timer?
    private var trackID = ""
    private var position: Double = 0
    private var positionStamp = Date()
    private var scripts: [String: NSAppleScript] = [:]
    private var playingNow: [PlayerSource: Bool] = [:]
    private let prefs = SourcePrefs.shared
    private lazy var feed = NowPlayingFeed { [weak self] in self?.received($0) }
    private let sound = SoundWatch()
    private var bag: [Any] = []

    var hasTrack: Bool { running && !title.isEmpty }

    /// Playback position now, interpolated since the player last told us
    var currentPosition: Double {
        guard playing else { return position }
        return min(position + Date().timeIntervalSince(positionStamp), max(duration, 0))
    }

    init() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] n in
            self?.spotifyChanged(n.userInfo ?? [:])
        }
        center.addObserver(forName: .init("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] n in
            self?.musicChanged(n.userInfo ?? [:])
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier { self?.closed(id) }
        }
        sound.onChange = { [weak self] in self?.updateFeed() }
        sound.start()
        bag.append(prefs.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.prefsChanged() }
        })
        // A player that already plays wins over one that is only open
        let open = [PlayerSource.spotify, .music].filter { prefs.allows($0) && $0.app != nil }
        for s in open { refresh(s) }
    }

    // MARK: Choosing the source

    /// Whether a reading of `s` may be shown now
    private func accept(_ s: PlayerSource, playing p: Bool) -> Bool {
        let was = playingNow[s] ?? false
        playingNow[s] = p
        guard prefs.allows(s) else { return false }
        if s == source || !hasTrack { return true }
        return p && (!playing || !was)        // it has just started, or nothing else plays
    }

    /// The shown player paused or closed: another one that still plays takes over
    private func handOver() {
        guard !playing else { return }
        if let s = playingNow.first(where: { $0.value && $0.key != source && prefs.allows($0.key) })?.key { refresh(s) }
        updateFeed()
    }

    private func closed(_ id: String) {
        playingNow = playingNow.filter { $0.key.bundleID != id }
        if source.bundleID == id { clear(); handOver() }
    }

    private func prefsChanged() {
        if hasTrack, !prefs.allows(source) { clear() }
        if !hasTrack { for s in [PlayerSource.spotify, .music] where prefs.allows(s) && s.app != nil { refresh(s) } }
        updateFeed()
    }

    private func clear() {
        running = false; playing = false; title = ""; artist = ""; album = ""; duration = 0
        artwork = nil; trackID = ""; pendingID = ""; position = 0; covers = [:]
        row = CoverHistory(); row.at = slot; commitTimer?.invalidate()
    }

    // MARK: Reading

    func refresh() { refresh(source) }

    private func refresh(_ s: PlayerSource) {
        guard s.app != nil else { if s == source { clear() }; return }
        switch s {
        case .spotify: if let r = readSpotify() { apply(r, from: s) } else if s == source { stopped() }
        case .music: if let r = readMusic() { apply(r, from: s) } else if s == source { stopped() }
        case .other: updateFeed()
        }
    }

    private func stopped() { playing = false; playingNow[source] = false; title = ""; handOver() }

    private func apply(_ r: Reading, from s: PlayerSource) {
        guard accept(s, playing: r.playing) else { return }
        let changed = s != source
        if changed { source = s }
        running = true
        let wasPlaying = playing
        playing = r.playing
        duration = r.duration
        position = r.position; positionStamp = Date()
        repeating = r.repeating
        shuffling = r.shuffling
        func finish() { if wasPlaying != playing || changed { if playing { updateFeed() } else { handOver() } } }
        let id = s.bundleID + "|" + r.id
        if id == trackID {
            cancelPending()
            if title != r.title { title = r.title }
            if artist != r.artist { artist = r.artist }
            album = r.album
            if let l = r.liked { likedPressed = l }
        } else if id == pendingID {
            pendingAlbum = r.album
        } else {
            pendingAlbum = r.album
            // New track: wait for its artwork (at most 0.8 s) so cover, text and colour change together
            pendingID = id
            row.see(id, now: ProcessInfo.processInfo.systemUptime)
            let place = row.at
            forward = place >= slot         // before the change: what leaves goes the same way
            commitTimer?.invalidate()
            if let c = row.covers[place], let i = c.image, let colors = c.colors {      // been here before
                DispatchQueue.main.async { [weak self] in self?.commit(id: id, reading: r, image: i, colors: colors) }
                return finish()
            }
            commitTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                self?.commit(id: id, reading: r, image: nil, colors: nil)
            }
            art(r, from: s) { [weak self] img, colors in
                guard let self = self else { return }
                self.row.picture(id, at: place, img, colors)
                if self.pendingID == id { self.commit(id: id, reading: r, image: img, colors: colors) }
                else if self.trackID == id, self.artwork == nil, let i = img, let c = colors { self.show(i, c) }      // late, still replaces the placeholder
                else if self.pendingID.isEmpty { withAnimation(.easeInOut(duration: 0.35)) { self.showRow() } }        // skipped meanwhile
            }
        }
        finish()
    }

    /// Back at the song on show before the other one appeared
    private func cancelPending() {
        guard !pendingID.isEmpty else { return }
        pendingID = ""; commitTimer?.invalidate(); commitTimer = nil
        row.see(trackID, now: ProcessInfo.processInfo.systemUptime)
        slot = row.at; showRow()
    }

    private func commit(id: String, reading r: Reading, image: NSImage?, colors: [NSColor]?) {
        guard pendingID == id else { return }
        commitTimer?.invalidate(); commitTimer = nil
        pendingID = ""
        let first = trackID.isEmpty
        withAnimation(first ? nil : .spring(response: 0.5, dampingFraction: 0.82)) {
            trackID = id
            title = r.title; artist = r.artist
            album = pendingAlbum
            likedPressed = r.liked ?? false
            artwork = image
            slot = row.at; showRow()
            if let c = colors { setColors(c) }
            trackKey += 1
        }
    }

    private func show(_ i: NSImage, _ c: [NSColor]) {
        withAnimation(.easeInOut(duration: 0.35)) { artwork = i; showRow(); setColors(c) }
    }

    /// The row on the lock screen, from what is known
    private func showRow() { covers = row.covers.filter { abs($0.key - slot) <= 2 } }

    /// Asks Spotify for the next song, to show its cover beside the current one
    func lookAhead(retry: Bool = true) {
        guard source == .spotify, SpotifyAPI.queueAllowed, !currentURI.isEmpty else { return }
        let id = trackID, uri = currentURI
        SpotifyAPI.shared.next(after: uri) { [weak self] next, url in
            guard let self = self, self.trackID == id, self.pendingID.isEmpty else { return }
            guard let next = next, let url = url else {
                // Spotify's server learns of a new song a little later than we do
                if retry { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if self?.trackID == id { self?.lookAhead(retry: false) } } }
                return
            }
            let nextID = PlayerSource.spotify.bundleID + "|" + next
            if self.covers[self.slot + 1]?.id == nextID, self.covers[self.slot + 1]?.image != nil { return }
            self.loadArtwork(url) { [weak self] img, colors in
                guard let self = self, self.trackID == id, self.pendingID.isEmpty, let img = img else { return }
                self.row.ahead(nextID, img, colors)
                withAnimation(.easeInOut(duration: 0.35)) { self.showRow() }
            }
        }
    }

    // MARK: Artwork

    private func art(_ r: Reading, from s: PlayerSource, done: @escaping (NSImage?, [NSColor]?) -> Void) {
        switch r.art {
        case .url(let u): loadArtwork(u, done: done)
        case .none: done(nil, nil)
        case .image(let i):
            DispatchQueue.global(qos: .userInitiated).async {
                let c = Player.palette(of: i)
                DispatchQueue.main.async { done(i, c) }
            }
        case .lookUp:
            // Streamed Apple Music songs often have no artwork in AppleScript, and Now Playing never hands it
            // over: look in Apple's public catalogue, first of the user's country (local songs), then of the US
            var stores = ["US"]
            if let c = (Locale.current as NSLocale).countryCode, c != "US" { stores.insert(c, at: 0) }
            lookUp(r, stores) { [weak self] u in
                if let u = u { self?.loadArtwork(u, done: done) } else { done(nil, nil) }
            }
        }
    }

    private func lookUp(_ r: Reading, _ stores: [String], done: @escaping (String?) -> Void) {
        guard let store = stores.first else { done(nil); return }
        var q = URLComponents(string: "https://itunes.apple.com/search")!
        q.queryItems = [URLQueryItem(name: "term", value: r.artist + " " + r.title), URLQueryItem(name: "entity", value: "song"),
                        URLQueryItem(name: "limit", value: "5"), URLQueryItem(name: "country", value: store)]
        URLSession.shared.dataTask(with: URLRequest(url: q.url!, timeoutInterval: 6)) { [weak self] data, _, _ in
            let j = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let u = Player.cover(in: j?["results"] as? [[String: Any]] ?? [], title: r.title, artist: r.artist)
            DispatchQueue.main.async { if let u = u { done(u) } else { self?.lookUp(r, Array(stores.dropFirst()), done: done) } }
        }.resume()
    }

    /// The cover of the same song; no cover is better than one of another song
    static func cover(in results: [[String: Any]], title: String, artist: String) -> String? {
        let same = results.first { x in
            guard let t = x["trackName"] as? String, let a = x["artistName"] as? String else { return false }
            let name = SpotifyAPI.sound(title), other = SpotifyAPI.sound(t)
            let titles = SpotifyAPI.sameName(t, title) || (min(name.count, other.count) > 3 && (other.hasPrefix(name) || name.hasPrefix(other)))
            let mine = SpotifyAPI.sound(artist), theirs = SpotifyAPI.sound(a)
            return titles && !mine.isEmpty && (SpotifyAPI.sameName(a, artist) || theirs.contains(mine) || mine.contains(theirs))
        }
        return (same?["artworkUrl100"] as? String)?.replacingOccurrences(of: "100x100", with: "600x600")
    }

    private func setColors(_ c: [NSColor]) {
        palette = c
        accent = Color(c[0])
    }

    private var artworkCache: [String: (NSImage, [NSColor])] = [:]

    private func loadArtwork(_ url: String, done: @escaping (NSImage?, [NSColor]?) -> Void) {
        if let c = artworkCache[url] { done(c.0, c.1); return }
        guard let u = URL(string: url), u.scheme == "https" else { done(nil, nil); return }
        URLSession.shared.dataTask(with: u) { [weak self] data, _, _ in
            let img = data.flatMap { NSImage(data: $0) }
            let colors = img.map { Player.palette(of: $0) }
            DispatchQueue.main.async {
                if let i = img, let c = colors {
                    if (self?.artworkCache.count ?? 0) > 20 { self?.artworkCache.removeAll() }
                    self?.artworkCache[url] = (i, c)
                }
                done(img, colors)
            }
        }.resume()
    }

    /// The most vivid colours of the artwork, strongest first, made bright enough to glow on black.
    /// The others must differ clearly in hue and cover a fair part of what the first does.
    static func palette(of image: NSImage) -> [NSColor] {
        let side = 64, bins = 24        // fine enough for thin coloured lettering (In Rainbows)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let _ = Optional(ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))),
              let data = ctx.data else { return [NSColor(deviceRed: 0.11, green: 0.73, blue: 0.33, alpha: 1)] }
        let px = data.assumingMemoryBound(to: UInt8.self)
        // Sorted by hue and never averaged across hues: red and green stripes must not give orange
        var sums = [(r: CGFloat, g: CGFloat, b: CGFloat, w: CGFloat)](repeating: (0, 0, 0, 0), count: bins)
        var clear = [Int](repeating: 0, count: bins)        // points that are plainly of this hue
        for i in 0..<(side * side) {
            let r = CGFloat(px[i * 4]) / 255, g = CGFloat(px[i * 4 + 1]) / 255, b = CGFloat(px[i * 4 + 2]) / 255
            let mx = max(r, g, b), d = mx - min(r, g, b)
            guard d > 0.02 else { continue }
            let sat = d / mx
            let w = sat * sat * mx                  // vivid, bright pixels win
            var h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d
            if h < 0 { h += 6 }
            let k = min(bins - 1, Int(h / 6 * CGFloat(bins)))
            if sat > 0.35, mx > 0.4 { clear[k] += 1 }
            sums[k].r += r * w; sums[k].g += g * w; sums[k].b += b * w; sums[k].w += w
        }
        // A hue together with its neighbours (a colour may lie on a border), without bins already used
        func near(_ i: Int) -> [Int] { [(i + bins - 1) % bins, i, (i + 1) % bins] }
        func distance(_ a: Int, _ b: Int) -> Int { min(abs(a - b), bins - abs(a - b)) }
        var used = Set<Int>(), taken: [Int] = [], out: [NSColor] = []
        func weight(_ i: Int) -> CGFloat { near(i).reduce(0) { $0 + (used.contains($1) ? 0 : sums[$1].w) } }
        func count(_ i: Int) -> Int { near(i).reduce(0) { $0 + (used.contains($1) ? 0 : clear[$1]) } }
        func take(_ i: Int) {
            let group = near(i).filter { !used.contains($0) }, total = weight(i)
            let c = group.reduce((r: CGFloat(0), g: CGFloat(0), b: CGFloat(0))) { ($0.r + sums[$1].r, $0.g + sums[$1].g, $0.b + sums[$1].b) }
            taken.append(i); used.formUnion(group)
            var h: CGFloat = 0, sat: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
            NSColor(deviceRed: c.r / total, green: c.g / total, blue: c.b / total, alpha: 1).getHue(&h, saturation: &sat, brightness: &br, alpha: &a)
            guard sat >= 0.15 else { return }
            out.append(NSColor(deviceHue: h, saturation: min(max(sat, 0.55), 0.9), brightness: max(br, 0.9), alpha: 1))
        }
        let least = 0.003 * CGFloat(side * side)
        let best = (0..<bins).max { weight($0) < weight($1) }!
        let strongest = weight(best)
        if strongest >= least { take(best) }
        if !out.isEmpty {
            func free() -> [Int] { (0..<bins).filter { i in !taken.contains { distance($0, i) < 2 } } }
            // Every hue with at least one in 25 of the clearly coloured points: thin lettering counts, stray points don't
            let all = clear.reduce(0, +)
            while out.count < 6, let i = free().max(by: { count($0) < count($1) }), count(i) >= max(all / 25, 8) { take(i) }
            // A dark or pale cover has no such points: its second colour by weight, if it is another colour
            if out.count == 1, let i = free().filter({ distance($0, best) > 2 }).max(by: { weight($0) < weight($1) }),
               weight(i) >= max(least, strongest * 0.05) { take(i) }
        }
        // The strongest first, the others around the colour wheel from it: gradients run like a rainbow
        if let first = out.first {
            let turn = { (c: NSColor) -> CGFloat in let d = c.hueComponent - first.hueComponent; return d < 0 ? d + 1 : d }
            out = [first] + out.dropFirst().sorted { turn($0) < turn($1) }
        }
        return out.isEmpty ? [NSColor(deviceRed: 0.9, green: 0.9, blue: 0.9, alpha: 1)] : out       // black-and-white cover
    }

    // MARK: Spotify

    private func spotifyChanged(_ info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        let id = "com.spotify.client|" + (info["Track ID"] as? String ?? "")
        if source == .spotify, hasTrack, state != "Stopped", id == trackID {
            cancelPending()
            // The same track: everything needed is in the message
            let was = playing
            playing = state == "Playing"
            playingNow[.spotify] = playing
            if let p = info["Playback Position"] as? Double { position = p; positionStamp = Date() }
            if was != playing { if playing { updateFeed() } else { handOver() } }
            return
        }
        // New track: the message has no artwork URL, repeat or shuffle, so ask once
        if state == "Stopped" { playingNow[.spotify] = false; if source == .spotify { stopped() }; return }
        if prefs.spotify { refresh(.spotify) }
    }

    /// One AppleScript round trip for the whole state. Never called while the app is closed:
    /// `tell application` would launch it.
    private func readSpotify() -> Reading? {
        let f = (run("""
        tell application "Spotify"
          set s to player state as string
          if s is "stopped" then return s
          set t to current track
          return s & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (id of t) & linefeed & ¬
            ((duration of t) as string) & linefeed & ((player position) as string) & linefeed & ¬
            (repeating as string) & linefeed & (shuffling as string) & linefeed & (artwork url of t) & linefeed & (album of t)
        end tell
        """, in: .spotify) ?? "").components(separatedBy: "\n")
        guard f.count >= 10 else { return nil }
        return Reading(id: f[3], title: f[1], artist: f[2], album: f[9], duration: Self.number(f[4]) / 1000, position: Self.number(f[5]),
                       playing: f[0] == "playing", repeating: f[6] == "true", shuffling: f[7] == "true", liked: nil, art: .url(f[8]))
    }

    // MARK: Apple Music

    private func musicChanged(_ info: [AnyHashable: Any]) {
        guard prefs.music else { return }
        if info["Player State"] as? String == "Stopped" { playingNow[.music] = false; if source == .music { stopped() }; return }
        refresh(.music)
    }

    private func readMusic() -> Reading? {
        // «property pLov» is "favorited", by an older name before macOS 14: the code works on all
        let f = (run("""
        tell application "Music"
          if player state is stopped then return "stopped"
          set p to "false"
          if player state is playing then set p to "true"
          set t to current track
          set l to "false"
          try
            set l to («property pLov» of t) as string
          end try
          set r to "true"
          if song repeat is off then set r to "false"
          return p & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (persistent ID of t) & linefeed & ¬
            ((duration of t) as string) & linefeed & ((player position) as string) & linefeed & ¬
            r & linefeed & (shuffle enabled as string) & linefeed & l & linefeed & (album of t)
        end tell
        """, in: .music) ?? "").components(separatedBy: "\n")
        guard f.count >= 10 else { return nil }
        var r = Reading(id: f[3] + f[1], title: f[1], artist: f[2], album: f[9], duration: Self.number(f[4]), position: Self.number(f[5]),
                        playing: f[0] == "true", repeating: f[6] == "true", shuffling: f[7] == "true", liked: f[8] == "true", art: .lookUp)
        let id = "com.apple.Music|" + r.id
        if id != trackID, id != pendingID,
           let d = execute("tell application \"Music\" to get raw data of artwork 1 of current track", in: .music)?.data, let i = NSImage(data: d) { r.art = .image(i) }
        return r
    }

    // MARK: Any other player

    private func received(_ n: NowPlayingFeed.Item) {
        // Spotify and Apple Music are read directly, with more detail
        guard n.id != PlayerSource.spotify.bundleID, n.id != PlayerSource.music.bundleID else { return }
        let s = PlayerSource.other(id: n.id, name: n.name)
        guard MusicFilter.isMusic(id: n.id, name: n.name, title: n.title, artist: n.artist, album: n.album, type: n.type, duration: n.duration) else {
            // The same app went from a song to something else, say a video in the browser
            if source == s { playingNow[s] = false; stopped() }
            return
        }
        apply(Reading(id: n.title + "|" + n.artist, title: n.title, artist: n.artist, album: n.album, duration: n.duration, position: n.position,
                      playing: n.playing, art: .lookUp), from: s)
    }

    /// The feed asks once a second, so it runs only while there is sound that no known player makes
    private func updateFeed() {
        let direct = playing && source.hasExtras
        feed.wanted = prefs.others && sound.audible && !direct
    }

    // MARK: Control

    private static func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    private func execute(_ body: String, in s: PlayerSource) -> NSAppleEventDescriptor? {
        guard s.app != nil else { return nil }
        // Without a limit a player that hangs would hang this app for two minutes
        let script = scripts[body] ?? NSAppleScript(source: "with timeout of 3 seconds\n\(body)\nend timeout")
        scripts[body] = script
        var err: NSDictionary?
        let r = script?.executeAndReturnError(&err)
        return err == nil ? r : nil
    }

    @discardableResult
    private func run(_ body: String, in s: PlayerSource) -> String? { execute(body, in: s).map { $0.stringValue ?? "" } }

    private func command(_ spotify: String, _ music: String, _ other: NowPlayingFeed.Command?) {
        switch source {
        case .spotify: run("tell application \"Spotify\" to \(spotify)", in: .spotify)
        case .music: run("tell application \"Music\" to \(music)", in: .music)
        case .other: if let c = other { NowPlayingFeed.send(c) }
        }
    }

    func playPause() {
        command("playpause", "playpause", .toggle)
        position = currentPosition; positionStamp = Date()
        playing.toggle()
        playingNow[source] = playing
        updateFeed()
    }

    func next() { press(back: false); command("next track", "next track", .next) }
    private func press(back: Bool) { row.pressed(back: back, now: ProcessInfo.processInfo.systemUptime) }
    func previous() { press(back: true); command("previous track", "back track", .previous) }

    func seek(_ seconds: Double) {
        let s = max(0, min(seconds, duration)), set = String(format: "set player position to %.2f", locale: Locale(identifier: "en_US_POSIX"), s)
        command(set, set, .seek(s))
        position = s; positionStamp = Date()
    }

    func toggleRepeat() {
        command("set repeating to \(!repeating)", "set song repeat to \(repeating ? "off" : "all")", nil)
        repeating.toggle()
    }

    func toggleShuffle() {
        command("set shuffling to \(!shuffling)", "set shuffle enabled to \(!shuffling)", nil)
        shuffling.toggle()
    }

    func like() {
        switch source {
        case .spotify:
            // Spotify's AppleScript has no "like", so send its own shortcut (⌥⇧B) to the app
            guard let pid = source.app?.processIdentifier else { return }
            let src = CGEventSource(stateID: .privateState)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 11, keyDown: down) else { continue }  // B
                e.flags = [.maskAlternate, .maskShift]
                e.postToPid(pid)
            }
        case .music:
            run("tell application \"Music\" to set «property pLov» of current track to \(!likedPressed)", in: .music)
        case .other: return
        }
        likedPressed.toggle()
    }

    /// spotify:track:… of what is playing in Spotify; empty for another player
    var currentURI: String { source == .spotify ? String(trackID.dropFirst("com.spotify.client|".count)) : "" }

    /// Brings the player forward, on the page of the track where that is possible (does not restart it)
    func reveal() {
        if currentURI.hasPrefix("spotify:"), let u = URL(string: currentURI) { NSWorkspace.shared.open(u) }
        if source == .music { run("tell application \"Music\" to reveal current track", in: .music) }
        source.app?.activate()
    }

    /// Plays a track, album, playlist or artist in Spotify by its URI
    func play(uri: String) {
        // Only well-formed URIs reach the script
        guard uri.range(of: "^spotify:((track|album|playlist|artist):[A-Za-z0-9]+|user:[A-Za-z0-9._-]+:collection)$", options: .regularExpression) != nil else { return }
        if source != .spotify, playing { playPause() }        // not two songs at once
        press(back: false)
        run("tell application \"Spotify\" to play track \"\(uri)\"", in: .spotify)
    }

    /// The volume of the player itself, 0...100; nil: this player has none we can reach
    var volume: Int? {
        if let (_, v) = ducked { return v }
        guard source.hasExtras else { return nil }
        return run("tell application \"\(source == .music ? "Music" : "Spotify")\" to (sound volume as text)", in: source).flatMap { Int($0) }
    }

    func setVolume(_ v: Int) {
        guard source.hasExtras else { return }
        let v = min(max(v, 0), 100)
        if let (s, _) = ducked { ducked = (s, v); return }        // takes effect when the assistant has heard enough
        run("tell application \"\(source == .music ? "Music" : "Spotify")\" to set sound volume to \(v)", in: source)
    }

    /// Music is turned down while the voice assistant listens, so the microphone hears the voice, not the song
    private var ducked: (PlayerSource, Int)?
    func duck(_ on: Bool) {
        if on {
            guard ducked == nil, playing, source.hasExtras else { return }
            let name = source == .music ? "Music" : "Spotify"
            guard let v = run("tell application \"\(name)\" to (sound volume as text)", in: source).flatMap({ Int($0) }), v > 15 else { return }
            ducked = (source, v)
            run("tell application \"\(name)\" to set sound volume to \(max(8, v / 5))", in: source)
        } else if let (s, v) = ducked {
            ducked = nil
            run("tell application \"\(s == .music ? "Music" : "Spotify")\" to set sound volume to \(v)", in: s)
        }
    }
}

// MARK: - The system's Now Playing

/// macOS lets only its own programs read Now Playing, so a small script in the system's `osascript`
/// reads it and prints a line of JSON for every change. It ends together with this app.
final class NowPlayingFeed {
    struct Item {
        var id = "", name = "", title = "", artist = "", album = "", type = ""
        var duration = 0.0, position = 0.0, playing = false
    }
    enum Command { case toggle, next, previous, seek(Double) }

    private let receive: (Item) -> Void
    private var process: Process?
    private var buffer = Data()
    private var stopTimer: Timer?
    private var failures = 0

    init(_ receive: @escaping (Item) -> Void) { self.receive = receive }

    var wanted = false {
        didSet {
            guard wanted != oldValue else { return }
            stopTimer?.invalidate(); stopTimer = nil
            if wanted { start() } else {
                // A few seconds more, to hear that the music was paused
                stopTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.stop() }
            }
        }
    }

    private static let common = """
    ObjC.import('Foundation');
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load;
    """

    private static let reader = common + """

    ObjC.bindFunction('getppid', ['int', []]);
    const R = $.NSClassFromString('MRNowPlayingRequest'), K = 'kMRMediaRemoteNowPlayingInfo';
    const say = o => $.NSFileHandle.fileHandleWithStandardOutput.writeData($(JSON.stringify(o) + '\\n').dataUsingEncoding($.NSUTF8StringEncoding));
    const str = v => { const u = ObjC.unwrap(v); return u === undefined || u === null ? '' : String(u) };
    let last = '';
    // Ends after half an hour (the app starts it again), or when the app is gone
    for (let n = 0; n < 1800 && $.getppid() > 1; n++) {
      try {
        const c = R.localNowPlayingPlayerPath.client, i = R.localNowPlayingItem.nowPlayingInfo;
        const g = k => i.objectForKey(K + k);
        const playing = !!R.localIsPlaying, stamp = g('Timestamp');
        const parent = str(c.parentApplicationBundleIdentifier);
        const o = { id: parent || str(c.bundleIdentifier), name: str(c.displayName), title: str(g('Title')), artist: str(g('Artist')), album: str(g('Album')),
                    type: str(g('MediaType')), duration: Number(str(g('Duration'))) || 0, playing: playing };
        const elapsed = Number(str(g('ElapsedTime'))) || 0;
        const sig = JSON.stringify(o) + elapsed + str(stamp.description);
        if (sig !== last) {
          last = sig;
          o.position = elapsed + (playing && str(stamp.description) ? Math.max(0, -stamp.timeIntervalSinceNow) : 0);
          say(o);
        }
      } catch (e) { if (last !== 'none') { last = 'none'; say({ id: '' }) } }
      $.NSThread.sleepForTimeInterval(1);
    }
    """

    private func start() {
        guard process == nil, failures < 3 else { return }
        let p = Process(), out = Pipe(), began = Date()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", Self.reader]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.read(d) }
        }
        p.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                guard let self = self, self.process === ended else { return }
                self.process = nil
                // Ended by itself at once: this macOS doesn't allow it. Three times is enough
                self.failures = Date().timeIntervalSince(began) < 5 ? self.failures + 1 : 0
                if self.wanted { self.start() }
            }
        }
        buffer.removeAll()
        do { try p.run(); process = p } catch { failures = 3 }
    }

    private func stop() {
        let p = process
        process = nil
        p?.terminate()
    }
    deinit { process?.terminate() }

    private func read(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<nl]
            if let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let i = item(j) { receive(i) }
            buffer = Data(buffer[buffer.index(after: nl)...])
        }
    }

    private func item(_ j: [String: Any]) -> Item? {
        let s = { (k: String) in j[k] as? String ?? "" }
        guard !s("id").isEmpty else { return nil }
        var i = Item(id: s("id"), name: s("name"), title: s("title"), artist: s("artist"), album: s("album"), type: s("type"))
        i.duration = (j["duration"] as? NSNumber)?.doubleValue ?? 0
        i.position = (j["position"] as? NSNumber)?.doubleValue ?? 0
        i.playing = j["playing"] as? Bool ?? false
        return i
    }

    static func send(_ c: Command) {
        let call: String
        switch c {
        case .toggle: call = "$.MRMediaRemoteSendCommand(2, $())"
        case .next: call = "$.MRMediaRemoteSendCommand(4, $())"
        case .previous: call = "$.MRMediaRemoteSendCommand(5, $())"
        case .seek(let s): call = "$.MRMediaRemoteSetElapsedTime(\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), s)))"
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", common + """

        ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);
        ObjC.bindFunction('MRMediaRemoteSetElapsedTime', ['void', ['double']]);
        \(call);
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.2));
        """]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

/// Knows whether any program plays sound on the current output device, without polling
final class SoundWatch {
    private(set) var audible = false
    var onChange: (() -> Void)?
    /// Core Audio can make its callers wait, so never on the main thread
    private let queue = DispatchQueue(label: "aitore.soundwatch")
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var listener: AudioObjectPropertyListenerBlock?

    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    func start() {
        queue.async { [weak self] in
            guard let self = self else { return }
            var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, self.queue) { [weak self] _, _ in self?.follow() }
            self.follow()
        }
    }

    private func follow() {
        var running = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        if let l = listener, device != kAudioObjectUnknown { AudioObjectRemovePropertyListenerBlock(device, &running, queue, l) }
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr else { return }
        device = id
        let l: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.read() }
        listener = l
        AudioObjectAddPropertyListenerBlock(id, &running, queue, l)
        read()
    }

    private func read() {
        var a = Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere), v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.audible != (v != 0) else { return }
            self.audible = v != 0
            self.onChange?()
        }
    }
}
