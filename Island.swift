import Cocoa
import SwiftUI
import CoreAudio
import Accelerate

// MARK: - Music island
//
// A black "island" around the camera notch that shows what Spotify is playing, with a spectrum
// analyser of the real audio. Hovering expands it into a player: seek, previous/next, play/pause,
// repeat, shuffle and like.
//
// Battery: nothing polls. Track changes come from Spotify's own distributed notification, the
// position is interpolated locally, and the audio tap + FFT run only while Spotify is playing.

var islandEnabled: Bool = UserDefaults.standard.object(forKey: "islandEnabled") as? Bool ?? true {
    didSet { UserDefaults.standard.set(islandEnabled, forKey: "islandEnabled") }
}

/// What the equalizer bars show
enum EqMode: Int, CaseIterable {
    case audio, animation, off
    var title: String {
        switch self {
        case .audio: return "По звуку (захват звука, ~1–2 % CPU)"
        case .animation: return "Анимация (экономно, без захвата звука)"
        case .off: return "Выключен"
        }
    }
}
var eqMode: EqMode = EqMode(rawValue: UserDefaults.standard.object(forKey: "eqMode") as? Int ?? 0) ?? .audio {
    didSet { UserDefaults.standard.set(eqMode.rawValue, forKey: "eqMode") }
}

/// 0...100: how softly the equalizer bars rise and fall
var eqSmoothness: Int = UserDefaults.standard.object(forKey: "eqSmoothness") as? Int ?? 65 {
    didSet { UserDefaults.standard.set(eqSmoothness, forKey: "eqSmoothness") }
}

/// The island, once the app has started
var island: IslandController?

/// Buttons around the transport controls; the user chooses the side of each one
enum IslandButton: String, CaseIterable {
    case like, lyrics, voice, shuffle, loop
    enum Side: Int, CaseIterable {
        case left, right, hidden
        var title: String { ["Слева", "Справа", "Скрыта"][rawValue] }
    }
    var title: String {
        switch self {
        case .like: return "Лайк"
        case .lyrics: return "Текст песни (TT)"
        case .voice: return "Микрофон"
        case .shuffle: return "Перемешать"
        case .loop: return "Повтор"
        }
    }
    var defaultSide: Side { self == .shuffle || self == .loop ? .right : .left }
}

/// Size and layout of the island. Sizes too small for the content are widened to fit it.
final class IslandPrefs: ObservableObject {
    static let shared = IslandPrefs()
    private static let d = UserDefaults.standard
    private static func int(_ key: String, _ def: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(d.object(forKey: key) as? Int ?? def, range.lowerBound), range.upperBound)
    }

    static let earRange = 34...120, extraRange = 0...24
    static let widthRange = 340...640, heightRange = 170...280, scaleRange = 80...130

    /// Collapsed: width on each side of the notch, height below it
    @Published var ear = int("islandEar", 40, earRange) { didSet { Self.d.set(ear, forKey: "islandEar") } }
    @Published var extra = int("islandExtra", 0, extraRange) { didSet { Self.d.set(extra, forKey: "islandExtra") } }
    /// Expanded
    @Published var width = int("islandWidth", 420, widthRange) { didSet { Self.d.set(width, forKey: "islandWidth") } }
    @Published var height = int("islandHeight", 178, heightRange) { didSet { Self.d.set(height, forKey: "islandHeight") } }
    /// Buttons
    @Published var buttonScale = int("islandButtonScale", 100, scaleRange) { didSet { Self.d.set(buttonScale, forKey: "islandButtonScale") } }
    @Published private var sides: [IslandButton: IslandButton.Side] = Dictionary(uniqueKeysWithValues: IslandButton.allCases.map {
        ($0, (d.object(forKey: "islandButton.\($0.rawValue)") as? Int).flatMap(IslandButton.Side.init) ?? $0.defaultSide)
    })

    /// Colours from the cover
    @Published var barColors = BarColors(rawValue: d.object(forKey: "barColors") as? Int ?? BarColors.gradient.rawValue) ?? .gradient {
        didSet { Self.d.set(barColors.rawValue, forKey: "barColors") }
    }
    @Published var barsFlow = d.object(forKey: "barsFlow") as? Bool ?? true { didSet { Self.d.set(barsFlow, forKey: "barsFlow") } }
    @Published var flowAll = d.bool(forKey: "flowAll") { didSet { Self.d.set(flowAll, forKey: "flowAll") } }
    @Published var flowSpeed = int("flowSpeed", 40, 0...100) { didSet { Self.d.set(flowSpeed, forKey: "flowSpeed") } }
    private var round: Double { 16 - 0.13 * Double(flowSpeed) }

    func barStyle(_ s: Spotify) -> BarStyle {
        BarStyle(colors: barColors, palette: s.palette, round: barsFlow && s.playing ? round : nil)
    }
    /// nil: buttons, progress bar and lyrics background keep the one accent colour
    func flow(_ s: Spotify) -> FlowStyle? {
        flowAll ? FlowStyle(palette: s.palette, round: s.playing ? round : nil) : nil
    }

    func side(_ b: IslandButton) -> IslandButton.Side { sides[b] ?? b.defaultSide }
    func setSide(_ b: IslandButton, _ s: IslandButton.Side) {
        sides[b] = s
        Self.d.set(s.rawValue, forKey: "islandButton.\(b.rawValue)")
    }
    func buttons(_ s: IslandButton.Side) -> [IslandButton] { IslandButton.allCases.filter { side($0) == s } }

    func reset() {
        ear = 40; extra = 0; width = 420; height = 178; buttonScale = 100
        barColors = .gradient; barsFlow = true; flowAll = false; flowSpeed = 40
        IslandButton.allCases.forEach { setSide($0, $0.defaultSide) }
    }

    var scale: CGFloat { CGFloat(buttonScale) / 100 }

    func collapsedSize(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 2 * CGFloat(ear), height: notch.height + CGFloat(extra))
    }
    /// Everything in the expanded player except the artwork row
    private func chrome(_ notch: CGSize) -> CGFloat { max(notch.height - 10, 0) + 68 + 36 * scale }
    func expandedSize(notch: CGSize) -> CGSize {
        let side = CGFloat(max(buttons(.left).count, buttons(.right).count))
        let needed = 40 + 20 + 114 * scale + 2 * side * (32 * scale + 2) + 12
        return CGSize(width: max(CGFloat(width), needed, collapsedSize(notch: notch).width),
                      height: max(CGFloat(height), chrome(notch) + 44))
    }
    /// The cover grows with the height of the island
    func artworkSize(notch: CGSize) -> CGFloat {
        let s = expandedSize(notch: notch)
        return min(s.height - chrome(notch), s.width * 0.32)
    }
}

// MARK: Spotify (AppleScript + distributed notifications)

final class Spotify: ObservableObject {
    static let bundleID = "com.spotify.client"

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
    private var pendingID = ""
    private var pendingAlbum = ""
    @Published private(set) var album = ""
    private var commitTimer: Timer?

    private var trackID = ""
    private var artworkURL = ""
    private var position: Double = 0
    private var positionStamp = Date()
    private var scripts: [String: NSAppleScript] = [:]

    var hasTrack: Bool { running && !title.isEmpty }

    /// Playback position now, interpolated since Spotify last told us
    var currentPosition: Double {
        guard playing else { return position }
        return min(position + Date().timeIntervalSince(positionStamp), max(duration, 0))
    }

    init() {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] n in self?.handle(n.userInfo ?? [:]) }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard Spotify.isSpotify(n) else { return }
            self?.running = true
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard Spotify.isSpotify(n) else { return }
            self?.clear()
        }
        running = Spotify.app != nil
        if running { refresh() }
    }

    private static var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    private static func isSpotify(_ n: Notification) -> Bool {
        (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == bundleID
    }

    private func clear() {
        running = false; playing = false; title = ""; artist = ""; duration = 0
        artwork = nil; trackID = ""; artworkURL = ""; position = 0
    }

    private func handle(_ info: [AnyHashable: Any]) {
        running = true
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" { playing = false; title = ""; return }
        playing = state == "Playing"
        if let p = info["Playback Position"] as? Double { position = p; positionStamp = Date() }
        let id = info["Track ID"] as? String ?? ""
        if id != trackID {
            // New track: the notification has no artwork URL, repeat or shuffle, so ask once
            refresh()
        } else {
            if let n = info["Name"] as? String { title = n }
            if let a = info["Artist"] as? String { artist = a }
        }
    }

    /// One AppleScript round trip for the whole state. Never called while Spotify is closed:
    /// `tell application "Spotify"` would launch it.
    func refresh() {
        guard Spotify.app != nil else { clear(); return }
        let src = """
        tell application "Spotify"
          set s to player state as string
          if s is "stopped" then return s
          set t to current track
          return s & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (id of t) & linefeed & ¬
            ((duration of t) as string) & linefeed & ((player position) as string) & linefeed & ¬
            (repeating as string) & linefeed & (shuffling as string) & linefeed & (artwork url of t) & linefeed & (album of t)
        end tell
        """
        guard let out = run(src) else { return }
        let f = out.components(separatedBy: "\n")
        running = true
        guard f.count >= 10 else { playing = false; title = ""; return }
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        playing = f[0] == "playing"
        duration = num(f[4]) / 1000
        position = num(f[5]); positionStamp = Date()
        repeating = f[6] == "true"
        shuffling = f[7] == "true"
        if f[3] == trackID || f[3] == pendingID {
            title = f[1]; artist = f[2]
            if f[3] == trackID { album = f[9] } else { pendingAlbum = f[9] }
            return
        }
        pendingAlbum = f[9]
        // New track: wait for its artwork (at most 0.8 s) so cover, text and colour change together
        pendingID = f[3]
        let id = f[3], name = f[1], by = f[2], url = f[8]
        commitTimer?.invalidate()
        commitTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.commit(id: id, title: name, artist: by, url: url, image: nil, colors: nil)
        }
        loadArtwork(url) { [weak self] img, colors in
            self?.commit(id: id, title: name, artist: by, url: url, image: img, colors: colors)
        }
    }

    private func commit(id: String, title name: String, artist by: String, url: String, image: NSImage?, colors: [NSColor]?) {
        guard pendingID == id else { return }
        commitTimer?.invalidate(); commitTimer = nil
        pendingID = ""
        let first = trackID.isEmpty
        withAnimation(first ? nil : .spring(response: 0.5, dampingFraction: 0.82)) {
            trackID = id
            title = name; artist = by
            album = pendingAlbum
            likedPressed = false
            if image != nil || url != artworkURL { artwork = image }
            artworkURL = url
            if let c = colors { setColors(c) }
            trackKey += 1
        }
        // A late artwork still replaces the placeholder
        if image == nil {
            loadArtwork(url) { [weak self] img, colors in
                guard let self = self, self.trackID == id, self.artwork == nil, let img = img else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    self.artwork = img
                    if let c = colors { self.setColors(c) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.forward = true }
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
            let colors = img.map { Spotify.palette(of: $0) }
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

    @discardableResult
    private func run(_ source: String) -> String? {
        guard Spotify.app != nil else { return nil }
        // Without a limit a Spotify that hangs would hang this app for two minutes
        let script = scripts[source] ?? NSAppleScript(source: "with timeout of 3 seconds\n\(source)\nend timeout")
        scripts[source] = script
        var err: NSDictionary?
        let r = script?.executeAndReturnError(&err)
        if err != nil { return nil }
        return r?.stringValue ?? ""
    }

    private func command(_ cmd: String) { run("tell application \"Spotify\" to \(cmd)") }

    func playPause() {
        command("playpause")
        playing.toggle()
        position = currentPosition; positionStamp = Date()
    }
    /// Brings Spotify forward on the page of the track that is playing (does not restart it)
    /// spotify:track:… of what is playing (empty or spotify:local:… for nothing / a local file)
    var currentURI: String { trackID }

    func reveal() {
        if trackID.hasPrefix("spotify:"), let u = URL(string: trackID) {
            NSWorkspace.shared.open(u)
        }
        Spotify.app?.activate()
    }

    /// Plays a track, album, playlist or artist by its Spotify URI
    func play(uri: String) {
        // Only well-formed URIs reach the script
        guard uri.range(of: "^spotify:((track|album|playlist|artist):[A-Za-z0-9]+|user:[A-Za-z0-9._-]+:collection)$", options: .regularExpression) != nil else { return }
        forward = true
        command("play track \"\(uri)\"")
    }

    func next() { forward = true; command("next track") }
    func previous() { forward = false; command("previous track") }

    func seek(_ seconds: Double) {
        let s = max(0, min(seconds, duration))
        command(String(format: "set player position to %.2f", locale: Locale(identifier: "en_US_POSIX"), s))
        position = s; positionStamp = Date()
    }

    func toggleRepeat() {
        command("set repeating to \(!repeating)")
        repeating.toggle()
    }

    /// Music is turned down while the voice assistant listens, so the microphone hears the voice, not the song
    private var duckedFrom: Int?
    func duck(_ on: Bool) {
        if on {
            guard duckedFrom == nil, playing,
                  let v = run("tell application \"Spotify\" to (sound volume as text)").flatMap({ Int($0) }), v > 15 else { return }
            duckedFrom = v
            command("set sound volume to \(max(8, v / 5))")
        } else if let v = duckedFrom {
            duckedFrom = nil
            command("set sound volume to \(v)")
        }
    }

    func toggleShuffle() {
        command("set shuffling to \(!shuffling)")
        shuffling.toggle()
    }

    /// Spotify's AppleScript has no "like", so send its own shortcut (⌥⇧B) to the app
    func like() {
        guard let pid = Spotify.app?.processIdentifier else { return }
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: 11, keyDown: down) else { continue }  // B
            e.flags = [.maskAlternate, .maskShift]
            e.postToPid(pid)
        }
        likedPressed.toggle()
    }
}

// MARK: Spectrum of Spotify's audio (Core Audio process tap, macOS 14.2+)

private func audioProp<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    var value = initial
    return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : nil
}

private func audioString(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var ref: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &ref) == noErr, let r = ref else { return nil }
    return r.takeRetainedValue() as String
}

final class Spectrum {
    static let bands = 12
    /// Called on the main thread, at most 30 times a second, with `bands` values in 0...1
    var onLevels: (([Float]) -> Void)?
    /// Started, or being started (main thread)
    private(set) var running = false
    /// The tap could not be made, for example because Spotify has no audio output yet (main thread)
    var onFail: (() -> Void)?

    private let queue = DispatchQueue(label: "aitore.spectrum", qos: .userInitiated)
    /// Every call that opens or closes the tap waits for the system's audio service, which itself may be
    /// waiting for the user's permission. On the main thread that froze the whole app.
    private let control = DispatchQueue(label: "aitore.spectrum.control", qos: .userInitiated)
    private var generation = 0
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var sampleRate: Float = 48000

    // FFT state (touched only on `queue`)
    private let n = 1024
    private let log2n = vDSP_Length(10)
    private var fft: FFTSetup?
    private var window: [Float]
    private var ring: [Float]
    private var ordered: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var mags: [Float]
    private var ringPos = 0
    private var levels = [Float](repeating: 0, count: Spectrum.bands)
    private var lastFFT: CFTimeInterval = 0
    /// Copied from the setting on the main thread; read on `queue`
    var smoothness = eqSmoothness

    init() {
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        ring = [Float](repeating: 0, count: n)
        ordered = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        mags = [Float](repeating: 0, count: n / 2)
        fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    }

    static var supported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    /// Audio process objects of Spotify (they appear once it has opened its audio output)
    private func spotifyProcesses() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { (audioString($0, kAudioProcessPropertyBundleID) ?? "").hasPrefix(Spotify.bundleID) }
    }

    func start() {
        guard !running else { return }
        running = true
        generation += 1
        let mine = generation
        control.async { [weak self] in
            guard let self = self else { return }
            let ok = self.open()
            DispatchQueue.main.async {
                guard !ok, self.running, self.generation == mine else { return }
                self.running = false
                self.onFail?()
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        generation += 1
        control.async { [weak self] in self?.close() }
    }

    /// False when Spotify has no audio process yet or the tap could not be made (on `control`)
    private func open() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        let procs = spotifyProcesses()
        guard !procs.isEmpty else { return false }

        let desc = CATapDescription(stereoMixdownOfProcesses: procs)
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(desc, &tap) == noErr else { return false }
        tapID = tap

        guard let outDev = audioProp(AudioObjectID(kAudioObjectSystemObject),
                                     kAudioHardwarePropertyDefaultSystemOutputDevice, AudioObjectID(0)),
              let outUID = audioString(outDev, kAudioDevicePropertyDeviceUID) else { close(); return false }
        if let fmt = audioProp(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()), fmt.mSampleRate > 0 {
            sampleRate = Float(fmt.mSampleRate)
        }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aitore Spectrum",
            kAudioAggregateDeviceUIDKey: "aitore.spectrum." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        var aggDev = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggDev) == noErr else { close(); return false }
        aggID = aggDev

        var proc: AudioDeviceIOProcID?
        let st = AudioDeviceCreateIOProcIDWithBlock(&proc, aggDev, queue) { [weak self] _, input, _, _, _ in
            self?.process(input)
        }
        guard st == noErr, let p = proc else { close(); return false }
        procID = p
        guard AudioDeviceStart(aggDev, p) == noErr else { close(); return false }
        return true
    }

    private func close() {
        if aggID != kAudioObjectUnknown {
            if let p = procID {
                AudioDeviceStop(aggID, p)
                AudioDeviceDestroyIOProcID(aggID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        queue.async { [weak self] in
            guard let self = self else { return }
            for i in 0..<self.levels.count { self.levels[i] = 0 }
        }
    }

    private func process(_ input: UnsafePointer<AudioBufferList>) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = list.first, let data0 = first.mData else { return }
        if list.count == 1 {
            // Interleaved: all channels in one buffer
            let ch = max(Int(first.mNumberChannels), 1)
            let frames = Int(first.mDataByteSize) / (4 * ch)
            let p = data0.assumingMemoryBound(to: Float.self)
            for f in 0..<frames {
                var s: Float = 0
                for c in 0..<ch { s += p[f * ch + c] }
                push(s / Float(ch))
            }
        } else {
            // One buffer per channel
            let frames = Int(first.mDataByteSize) / 4
            for f in 0..<frames {
                var s: Float = 0
                for b in list { if let d = b.mData { s += d.assumingMemoryBound(to: Float.self)[f] } }
                push(s / Float(list.count))
            }
        }
        let now = CACurrentMediaTime()
        guard now - lastFFT >= 1.0 / 24 else { return }
        lastFFT = now
        analyse()
    }

    @inline(__always) private func push(_ s: Float) {
        ring[ringPos] = s
        ringPos = (ringPos + 1) & (n - 1)
    }

    private func analyse() {
        guard let fft = fft else { return }
        let half = n / 2
        for i in 0..<n { ordered[i] = ring[(ringPos + i) & (n - 1)] * window[i] }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                ordered.withUnsafeBufferPointer { op in
                    op.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        // Log-spaced bands from 45 Hz to 15 kHz
        let smooth = Float(min(max(smoothness, 0), 100)) / 100
        let attack = 0.75 - 0.55 * smooth          // share of the gap closed per frame going up
        let release = 0.45 - 0.37 * smooth         // ... and coming down
        let binHz = sampleRate / Float(n)
        let lo: Float = 45, hi: Float = 15000
        let count = Spectrum.bands
        for b in 0..<count {
            let f0 = lo * powf(hi / lo, Float(b) / Float(count))
            let f1 = lo * powf(hi / lo, Float(b + 1) / Float(count))
            let i0 = max(1, Int(f0 / binHz)), i1 = min(half - 1, max(i0, Int(f1 / binHz)))
            // RMS of the band's bins: steadier than the single loudest bin
            var sum: Float = 0
            for i in i0...i1 { sum += mags[i] * mags[i] }
            let rms = sqrtf(sum / Float(i1 - i0 + 1))
            // Amplitude in dBFS, tilted up ~3 dB per octave: music has much less energy up high
            var db = 20 * log10f(rms / Float(n) + 1e-9)
            db += 3 * log2f(sqrtf(f0 * f1) / 200)
            let v = min(max((db + 60) / 48, 0), 1)
            // Rise and fall eased toward the new value; the smoother, the slower
            let old = levels[b]
            let k = v > old ? attack : release
            levels[b] = old + (v - old) * k
        }
        let out = levels
        DispatchQueue.main.async { [weak self] in self?.onLevels?(out) }
    }

    deinit {
        close()
        if let f = fft { vDSP_destroy_fftsetup(f) }
    }
}

// MARK: Island model

final class IslandModel: ObservableObject {
    let spotify = Spotify()
    lazy var lyricsWindow = LyricsWindow(spotify: spotify)
    lazy var voice = VoiceAssistant(spotify: spotify)
    lazy var lockScreen = LockScreen(spotify: spotify)
    @Published var expanded = false
    /// Not @Published: 24 updates a second go straight to the bar layers, never through SwiftUI
    private(set) var levels = [Float](repeating: 0, count: Spectrum.bands)
    let hub = LevelsHub()
    private func send(_ l: [Float]) { levels = l; hub.send(l) }
    /// The bars move with the real audio (false: no access to audio, a gentle stand-in animation)
    @Published var realSpectrum = false

    private let spectrum = Spectrum()
    private var fakeTimer: Timer?
    private var retryTimer: Timer?
    private var lastNonSilent = Date()
    private var startedAt = Date()
    var active = false { didSet { update() } }

    init() {
        spectrum.onLevels = { [weak self] l in self?.receive(l) }
        // Spotify opens its audio output a moment after it starts playing
        spectrum.onFail = { [weak self] in
            self?.retryTimer?.invalidate()
            self?.retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in self?.update() }
        }
    }

    private func receive(_ l: [Float]) {
        guard spectrum.running else { return }
        if l.contains(where: { $0 > 0.02 }) { 
            lastNonSilent = Date()
            if !realSpectrum { realSpectrum = true }     // published: setting it 24 times a second redrew the island each time
        }
        // Tap delivers only silence for a while (no "System Audio Recording" access, or a quiet track)
        if Date().timeIntervalSince(lastNonSilent) > 4, Date().timeIntervalSince(startedAt) > 4 {
            if realSpectrum { realSpectrum = false }
        }
        if realSpectrum { send(l) }
    }

    /// Starts or stops the audio work so that it runs only while the island shows a playing track:
    /// on pause, with Spotify closed or with the island hidden nothing runs at all
    func update() {
        spectrum.smoothness = eqSmoothness
        let want = active && spotify.playing && eqMode != .off
        if want {
            if eqMode == .animation {
                retryTimer?.invalidate(); retryTimer = nil
                if spectrum.running { spectrum.stop() }
                realSpectrum = false
            } else if !spectrum.running {
                startedAt = Date(); lastNonSilent = .distantPast
                spectrum.start()
            }
            if fakeTimer == nil {
                fakeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in self?.fakeStep() }
            }
        } else {
            retryTimer?.invalidate(); retryTimer = nil
            if spectrum.running { spectrum.stop() }
            fakeTimer?.invalidate(); fakeTimer = nil
            send([Float](repeating: 0, count: Spectrum.bands))
        }
    }

    private func fakeStep() {
        guard !realSpectrum else { return }
        send(levels.enumerated().map { i, v in
            let target = Float.random(in: 0.15...0.85) * (1 - Float(i) / Float(Spectrum.bands) * 0.5)
            let k = 0.6 - 0.45 * Float(eqSmoothness) / 100
            return v + (target - v) * k
        })
    }
}

// MARK: Island views

/// Square top (flush with the screen edge), rounded bottom corners
struct IslandShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let rad = min(radius, r.height / 2, r.width / 2)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rad))
        p.addQuadCurve(to: CGPoint(x: r.maxX - rad, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - rad), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Fans the analyser frames out to every bar view on screen
final class LevelsHub {
    private var views = NSHashTable<BarsNSView>.weakObjects()
    private(set) var last = [Float](repeating: 0, count: Spectrum.bands)
    func add(_ v: BarsNSView) { views.add(v); v.apply(last, animated: false) }
    func send(_ l: [Float]) {
        last = l
        for v in views.allObjects where v.window != nil { v.apply(l, animated: true) }
    }
}

/// iPhone-style bars: solid colour, growing from the middle up and down, neighbours blended so the
/// row moves as one wave. Plain CALayers: Core Animation interpolates between analyser frames in
/// the render server, so the app itself only sets a target height 24 times a second.
final class BarsNSView: NSView {
    private var bars: [CALayer] = []
    var count = 5 { didSet { if count != oldValue { rebuild() } } }
    var barWidth: CGFloat = 3 { didSet { layoutBars() } }
    var style = BarStyle() { didSet { if style != oldValue { colorBars() } } }
    private func colorBars() {
        for (i, l) in bars.enumerated() {
            let c = style.colors(bar: i, of: bars.count)
            l.backgroundColor = c[0]
            l.removeAnimation(forKey: "flow")
            guard c.count > 1, let round = style.round else { continue }
            let a = CAKeyframeAnimation(keyPath: "backgroundColor")
            a.values = c
            a.duration = round
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            l.add(a, forKey: "flow")
        }
    }
    private var heights: [Float] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func rebuild() {
        bars.forEach { $0.removeFromSuperlayer() }
        bars = (0..<count).map { _ in
            let l = CALayer()
            layer?.addSublayer(l)
            return l
        }
        heights = [Float](repeating: 0, count: count)
        colorBars()
        layoutBars()
    }

    override func layout() {
        super.layout()
        layoutBars()
    }

    private func layoutBars(animated: Bool = false) {
        guard !bars.isEmpty else { return }
        let gap = barWidth * 0.7
        let total = CGFloat(count) * barWidth + CGFloat(count - 1) * gap
        let x0 = (bounds.width - total) / 2
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        for (i, l) in bars.enumerated() {
            let h = max(barWidth, bounds.height * CGFloat(i < heights.count ? heights[i] : 0))
            l.cornerRadius = barWidth / 2
            l.bounds = CGRect(x: 0, y: 0, width: barWidth, height: h)
            l.position = CGPoint(x: x0 + CGFloat(i) * (barWidth + gap) + barWidth / 2, y: bounds.midY)
        }
        CATransaction.commit()
    }

    func apply(_ levels: [Float], animated: Bool) {
        heights = BarsNSView.shape(levels, count: count)
        layoutBars(animated: animated)
    }

    static func shape(_ levels: [Float], count: Int) -> [Float] {
        guard !levels.isEmpty, count > 0 else { return [Float](repeating: 0, count: max(count, 0)) }
        // Sample the bands from bass to upper mids (the top bands barely move in most music)
        let span = Float(max(levels.count - 3, 1))
        var v = (0..<count).map { i -> Float in
            let x = count == 1 ? 0 : Float(i) / Float(count - 1) * span
            let a = Int(x), b = min(a + 1, levels.count - 1), t = x - Float(a)
            return levels[a] * (1 - t) + levels[b] * t
        }
        // Blend each bar with its neighbours: a wave instead of independent sticks
        if count > 2 {
            let src = v
            for i in 0..<count {
                let l = src[max(i - 1, 0)], r = src[min(i + 1, count - 1)]
                v[i] = 0.25 * l + 0.5 * src[i] + 0.25 * r
            }
        }
        // Middle bars a little taller; quiet music shrinks the bars to dots
        return v.enumerated().map { i, x in
            let mid = count > 1 ? 1 - abs(Float(i) / Float(count - 1) * 2 - 1) : 1
            return min(x * (0.8 + 0.35 * mid), 1)
        }
    }
}

struct Bars: NSViewRepresentable {
    let hub: LevelsHub
    var style: BarStyle
    let count: Int
    let width: CGFloat
    let height: CGFloat

    func makeNSView(context: Context) -> BarsNSView {
        let v = BarsNSView(frame: .zero)
        v.count = count
        v.barWidth = width
        v.style = style
        hub.add(v)
        return v
    }

    func updateNSView(_ v: BarsNSView, context: Context) {
        v.count = count
        v.barWidth = width
        if v.style != style {
            CATransaction.begin(); CATransaction.setAnimationDuration(0.4)
            v.style = style
            CATransaction.commit()
        }
    }

    /// Fixed size of the row (use with .frame)
    static func size(count: Int, width: CGFloat, height: CGFloat) -> CGSize {
        CGSize(width: CGFloat(count) * width + CGFloat(count - 1) * width * 0.7, height: height)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let img = image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(white: 0.18)
                    Image(systemName: "music.note").foregroundColor(.gray).font(.system(size: size * 0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 15
    var tint: Color = .white
    var scale: CGFloat = 1
    var flow: FlowStyle?          // instead of the tint
    var phase = 0.0
    var dim = 1.0
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            // The tint is masked by the symbol: inside a button macOS draws "repeat" white, whatever its colour
            Group { if let f = flow { FlowView(style: f, phase: phase, span: 0.12).opacity(dim) } else { tint } }
                .frame(width: (size + 18) * scale, height: (size + 14) * scale)
                .mask(Image(systemName: symbol).font(.system(size: size * scale, weight: .semibold)))
                .background(Circle().fill(tint.opacity(hover ? 0.16 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// What the voice assistant hears, then what it did
struct VoiceRow: View {
    @ObservedObject var voice: VoiceAssistant
    let color: Color
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: voice.listening ? "waveform" : "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(color)
                .scaleEffect(voice.listening && pulse ? 1.15 : 1)
                .animation(voice.listening ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true) : .default, value: pulse)
                .onAppear { pulse = true }
            Text(voice.listening ? (voice.transcript.isEmpty ? "Слушаю…" : voice.transcript) : voice.status)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .frame(height: 27)
        .padding(.horizontal, 10)
        .background(Capsule().fill(color.opacity(0.15)))
    }
}

/// "TT" button that opens the lyrics window
struct LyricsButton: View {
    let color: Color
    var scale: CGFloat = 1
    var flow: FlowStyle?
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text("TT")
                .font(.system(size: 12 * scale, weight: .heavy, design: .rounded))
                .tracking(-0.5)
                .foregroundColor(flow == nil ? color : .clear)
                .frame(width: 32 * scale, height: 28 * scale)
                .overlay {
                    if let f = flow {
                        FlowView(style: f, phase: 0.08, span: 0.12)
                            .mask(Text("TT").font(.system(size: 12 * scale, weight: .heavy, design: .rounded)).tracking(-0.5))
                    }
                }
                .background(Circle().fill(color.opacity(hover ? 0.16 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Текст песни")
    }
}

struct ProgressBar: View {
    @ObservedObject var spotify: Spotify
    var flow: FlowStyle?
    @State private var dragValue: Double?

    var body: some View {
        // Ticks twice a second, and only while the expanded player is on screen
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let dur = max(spotify.duration, 1)
            let pos = dragValue ?? spotify.currentPosition
            VStack(spacing: 3) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(spotify.accent.opacity(0.22))
                        Group { if let f = flow { FlowView(style: f).clipShape(Capsule()) } else { Capsule().fill(spotify.accent) } }
                            .frame(width: g.size.width * CGFloat(min(pos / dur, 1)))
                    }
                    .frame(height: dragValue == nil ? 4 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in dragValue = Double(min(max(v.location.x / g.size.width, 0), 1)) * dur }
                        .onEnded { v in
                            spotify.seek(Double(min(max(v.location.x / g.size.width, 0), 1)) * dur)
                            dragValue = nil
                        })
                }
                .frame(height: 12)
                HStack {
                    Text(Self.time(pos)); Spacer(); Text("-" + Self.time(max(dur - pos, 0)))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(.gray)
            }
        }
    }

    static func time(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var spotify: Spotify
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var prefs = IslandPrefs.shared
    let notch: CGSize
    /// Set in the settings: always shows this state, with sample text when nothing is playing
    var example: Bool?

    private var isExpanded: Bool { example ?? model.expanded }
    private var title: String { example != nil && spotify.title.isEmpty ? "Название песни" : spotify.title }
    private var artist: String { example != nil && spotify.artist.isEmpty ? "Исполнитель" : spotify.artist }

    private var collapsedSize: CGSize { prefs.collapsedSize(notch: notch) }
    private var size: CGSize { isExpanded ? prefs.expandedSize(notch: notch) : collapsedSize }
    private var radius: CGFloat { isExpanded ? 28 : collapsedSize.height * 0.4 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                IslandShape(radius: radius).fill(Color.black)
                if isExpanded { expanded.transition(.opacity) } else { collapsed.transition(.opacity) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(IslandShape(radius: radius))
            .shadow(color: .black.opacity(isExpanded ? 0.45 : 0), radius: 14, y: 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: isExpanded)
    }

    /// New cover and text slide in from the side the music moved to, the old ones slide out the other way
    private var change: AnyTransition {
        let d: CGFloat = spotify.forward ? 1 : -1
        return .asymmetric(
            insertion: .offset(x: 36 * d).combined(with: .scale(scale: 0.6)).combined(with: .opacity),
            removal: .offset(x: -36 * d).combined(with: .scale(scale: 0.6)).combined(with: .opacity))
    }

    private var textChange: AnyTransition {
        let d: CGFloat = spotify.forward ? 1 : -1
        return .asymmetric(
            insertion: .offset(x: 28 * d).combined(with: .opacity)
                .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(0.06)),
            removal: .offset(x: -28 * d).combined(with: .opacity))
    }

    private var collapsed: some View {
        let h = collapsedSize.height
        return HStack {
            ZStack {
                Artwork(image: spotify.artwork, size: min(h - 12, CGFloat(prefs.ear) - 14))
                    .id(spotify.trackKey)
                    .transition(change)
            }
            Spacer()
            Bars(hub: model.hub, style: prefs.barStyle(spotify), count: 5, width: 2.5, height: h - 14)
                .frame(width: Bars.size(count: 5, width: 2.5, height: 0).width, height: h - 14)
                .padding(.trailing, 2)
        }
        .padding(.horizontal, 10)
        .frame(height: h)
    }

    @ViewBuilder private func button(_ b: IslandButton) -> some View {
        let on = spotify.accent, off = spotify.accent.opacity(0.4), s = prefs.scale, f = prefs.flow(spotify)
        let phase = Double(IslandButton.allCases.firstIndex(of: b) ?? 0) * 0.08 + (prefs.side(b) == .right ? 0.5 : 0)
        switch b {
        case .like:
            IconButton(symbol: spotify.likedPressed ? "heart.fill" : "heart", size: 14,
                       tint: spotify.likedPressed ? on : off, scale: s, flow: f, phase: phase, dim: spotify.likedPressed ? 1 : 0.4) { spotify.like() }
        case .lyrics:
            LyricsButton(color: on, scale: s, flow: f) { model.lyricsWindow.toggle() }
        case .voice:
            IconButton(symbol: voice.listening ? "mic.fill" : "mic", size: 13,
                       tint: voice.listening ? on : off, scale: s, flow: f, phase: phase, dim: voice.listening ? 1 : 0.4) { voice.toggle() }
                .help("Голосовая команда: «включи альбом …»")
        case .shuffle:
            IconButton(symbol: "shuffle", size: 13, tint: spotify.shuffling ? on : off, scale: s, flow: f, phase: phase, dim: spotify.shuffling ? 1 : 0.4) { spotify.toggleShuffle() }
        case .loop:
            IconButton(symbol: "repeat", size: 13, tint: spotify.repeating ? on : off, scale: s, flow: f, phase: phase, dim: spotify.repeating ? 1 : 0.4) { spotify.toggleRepeat() }
        }
    }

    private var expanded: some View {
        let art = prefs.artworkSize(notch: notch), s = prefs.scale
        let text = 1 + (art - 52) / 200          // text grows a little with the cover
        return VStack(spacing: 8) {
            Color.clear.frame(height: max(notch.height - 10, 0))      // the camera notch lives here
            HStack(spacing: 12) {
                ZStack {
                    Artwork(image: spotify.artwork, size: art)
                        .shadow(color: spotify.accent.opacity(0.35), radius: 8)
                        .id(spotify.trackKey)
                        .transition(change)
                }
                .frame(width: art, height: art)
                .contentShape(Rectangle())
                .onTapGesture { spotify.reveal() }
                .help("Открыть в Spotify")
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14 * text, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                        Text(artist).font(.system(size: 12 * text)).foregroundColor(.gray).lineLimit(1)
                    }
                    .id(spotify.trackKey)
                    .transition(textChange)
                    .contentShape(Rectangle())
                    .onTapGesture { spotify.reveal() }
                    .help("Открыть в Spotify")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                Bars(hub: model.hub, style: prefs.barStyle(spotify), count: 6, width: 3.5, height: 26)
                    .frame(width: Bars.size(count: 6, width: 3.5, height: 0).width, height: 26)
            }
            if voice.listening || !voice.status.isEmpty {
                VoiceRow(voice: voice, color: spotify.accent)
            } else {
                ProgressBar(spotify: spotify, flow: prefs.flow(spotify))
            }
            // The transport sits exactly in the middle, whatever is on the sides
            ZStack {
                HStack(spacing: 2) {
                    ForEach(prefs.buttons(.left), id: \.self) { button($0) }
                    Spacer()
                    ForEach(prefs.buttons(.right), id: \.self) { button($0) }
                }
                HStack(spacing: 10) {
                    IconButton(symbol: "backward.fill", size: 17, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.35) { spotify.previous() }
                    IconButton(symbol: spotify.playing ? "pause.fill" : "play.fill", size: 22, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.45) {
                        spotify.playPause(); model.update()
                    }
                    .frame(width: 44 * s)
                    IconButton(symbol: "forward.fill", size: 17, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.55) { spotify.next() }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }
}

// MARK: Island window

final class IslandHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class IslandController {
    let model = IslandModel()
    private var panel: NSPanel?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var bag: [Any] = []
    private(set) var notch = CGSize(width: 200, height: 32)
    private var screenFrame = NSRect.zero
    /// Window size: the expanded island (the wider state) plus room for its shadow and spring
    private var canvas: CGSize {
        let s = IslandPrefs.shared.expandedSize(notch: notch)
        return CGSize(width: s.width + 60, height: s.height + 40)
    }

    init() {
        _ = model.lockScreen        // waits for the Mac to be locked
        // Show/hide with Spotify and restart the analyser when playback starts or stops
        bag.append(model.spotify.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.syncVisibility() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.layout() })
        syncVisibility()
    }

    func setEnabled(_ on: Bool) {
        islandEnabled = on
        syncVisibility()
    }

    private var shouldShow: Bool { islandEnabled && model.spotify.hasTrack }

    private func syncVisibility() {
        if shouldShow {
            if panel == nil { makePanel() }
            if panel?.isVisible == false { layout(); panel?.orderFrontRegardless(); startMonitors() }
        } else if let p = panel, p.isVisible {
            p.orderOut(nil)
            stopMonitors()
            model.expanded = false
        }
        let active = shouldShow
        if model.active != active { model.active = active } else { model.update() }
    }

    private func makePanel() {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: canvas),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovable = false
        p.ignoresMouseEvents = true
        p.becomesKeyOnlyIfNeeded = true
        panel = p
        layout()
    }

    /// Notch size of the built-in screen (or a notch-sized island on a screen without one)
    private func layout() {
        guard let p = panel else { return }
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        screenFrame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            notch = CGSize(width: screen.frame.width - l.width - r.width, height: screen.safeAreaInsets.top)
        } else {
            notch = CGSize(width: 180, height: NSStatusBar.system.thickness)
        }
        p.contentView = IslandHostingView(rootView: IslandView(model: model, spotify: model.spotify, voice: model.voice, notch: notch))
        placePanel()
    }

    private func placePanel() {
        let c = canvas
        panel?.setFrame(NSRect(x: screenFrame.midX - c.width / 2, y: screenFrame.maxY - c.height,
                               width: c.width, height: c.height), display: true)
    }

    /// Called by the settings after a size change
    func applySize() {
        if panel?.isVisible == true { placePanel() }
    }

    /// The black area on screen right now, in screen coordinates
    private func visibleRect() -> NSRect {
        let p = IslandPrefs.shared
        let s = model.expanded ? p.expandedSize(notch: notch) : p.collapsedSize(notch: notch)
        // 2 pt past the top edge: a mouse pushed against it is exactly at maxY, which a rect doesn't contain
        return NSRect(x: screenFrame.midX - s.width / 2, y: screenFrame.maxY - s.height, width: s.width, height: s.height + 2)
    }

    /// Mouse-move events, not a timer: costs nothing while the mouse is still
    private func startMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.mouseMoved() }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.mouseMoved(); return e }) {
            monitors.append(l)
        }
    }

    private func stopMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func mouseMoved() {
        let pt = NSEvent.mouseLocation
        let inside = visibleRect().insetBy(dx: model.expanded ? -8 : 0, dy: model.expanded ? -8 : 0).contains(pt)
        // Stay open while a voice command is heard or answered
        if !inside && model.expanded && (model.voice.listening || !model.voice.status.isEmpty) { return }
        if inside != model.expanded {
            if inside { model.spotify.refresh() }    // repeat/shuffle may have changed in Spotify itself
            model.expanded = inside
        }
        panel?.ignoresMouseEvents = !inside
    }
}
