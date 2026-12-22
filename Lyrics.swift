import Cocoa
import SwiftUI
import Combine

// MARK: - Lyrics
//
// Lyrics of the Spotify track from LRCLIB (lrclib.net: free, no key). Synced lyrics highlight the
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
    /// No background at all: only the glowing text is on screen
    var textOnly: Bool { opacity < 0.03 }
    /// Milliseconds; positive: lines light up earlier
    @Published var offsetMs = d.integer(forKey: "lyricsOffsetMs") { didSet { Self.d.set(offsetMs, forKey: "lyricsOffsetMs") } }

    func reset() { opacity = 0.85; fontSize = 20; centered = false; accentLine = false; rainbow = true; onTop = true; corner = 10; glow = 0.5; offsetMs = 0 }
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

    func load(title: String, artist: String, album: String, duration: Double) {
        let k = "\(artist)\u{1}\(title)"
        guard k != key else { return }
        key = k
        task?.cancel()
        current = -1
        guard !title.isEmpty else { lines = []; state = .idle; return }
        if let c = cache[k] { lines = c.0; synced = c.1; state = c.0.isEmpty ? .notFound : .ready; return }
        lines = []; state = .loading

        var q = URLComponents(string: "https://lrclib.net/api/get")!
        q.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        fetch(q.url!, key: k) { [weak self] found in
            guard let self = self, !found, self.key == k else { return }
            // No exact match (other album or length): search by title and artist
            var s = URLComponents(string: "https://lrclib.net/api/search")!
            s.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
            self.fetch(s.url!, key: k) { [weak self] found in
                guard let self = self, !found, self.key == k else { return }
                self.cache[k] = ([], false)
                self.state = .notFound
            }
        }
    }

    /// `done(true)` when lyrics were found and shown
    private func fetch(_ url: URL, key k: String, done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: url, timeoutInterval: 10)
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        req.setValue("Sabina/\(v)", forHTTPHeaderField: "User-Agent")
        task = URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            DispatchQueue.main.async {
                guard let self = self, self.key == k else { return }
                if (error as? URLError)?.code == .cancelled { return }
                if error != nil || (code != 200 && code != 404) { self.state = .failed; return }
                // /get returns one object, /search a list: prefer an entry with synced lyrics
                let items = (json as? [[String: Any]]) ?? ((json as? [String: Any]).map { [$0] } ?? [])
                let pick = items.first { ($0["syncedLyrics"] as? String)?.isEmpty == false }
                    ?? items.first { ($0["plainLyrics"] as? String)?.isEmpty == false }
                guard let item = pick else { done(false); return }
                if let lrc = item["syncedLyrics"] as? String, !lrc.isEmpty {
                    self.lines = Lyrics.parse(lrc); self.synced = true
                } else {
                    let plain = item["plainLyrics"] as? String ?? ""
                    self.lines = plain.components(separatedBy: "\n").enumerated().map { Line(id: $0, time: -1, text: $1) }
                    self.synced = false
                }
                if self.cache.count > 40 { self.cache.removeAll() }
                self.cache[k] = (self.lines, self.synced)
                self.state = self.lines.isEmpty ? .notFound : .ready
                done(!self.lines.isEmpty)
            }
        }
        task?.resume()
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
        l.lines = ["Так выглядят прошлые строки", "Эту строку сейчас поют", "Эта будет следующей", "И ещё одна за ней"]
            .enumerated().map { Line(id: $0, time: Double($0), text: $1) }
        l.synced = true
        l.current = 1
        l.state = .ready
        return l
    }

    /// Follows the playback position 4 times a second, only while the window is open and music plays
    func follow(_ spotify: Spotify, active: Bool) {
        ticker?.invalidate(); ticker = nil
        guard active, synced else { return }
        let tick = { [weak self, weak spotify] in
            guard let self = self, let sp = spotify else { return }
            let pos = sp.currentPosition + 0.25 + Double(LyricsPrefs.shared.offsetMs) / 1000        // show the line a moment before it is sung
            var idx = -1
            for (i, l) in self.lines.enumerated() { if l.time <= pos { idx = i } else { break } }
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
    @ObservedObject var spotify: Spotify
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
    @ViewBuilder private func particles(_ t: LyricsTheme?, _ layer: LyricsTheme.Layer) -> some View {
        if let t = t, t.layer == layer, !t.particles.isEmpty {
            ParticlesView(theme: t, running: spotify.playing || example != nil).allowsHitTesting(false)
        }
    }

    /// With no background the mouse brings a faint one back, so that the window can be moved and resized
    private var background: Double { prefs.textOnly ? (hover ? 0.35 : 0) : prefs.opacity }

    var body: some View {
        let theme = self.theme
        return ZStack(alignment: .top) {
            // Frosted glass tinted with the artwork colour; the opacity slider fades both
            if example == nil { Blur(radius: prefs.corner).opacity(background) }
            RoundedRectangle(cornerRadius: prefs.corner, style: .circular)
                .fill(LinearGradient(colors: [theme.flatMap { LyricsTheme.color($0.backgroundColor) }?.opacity(0.8) ?? spotify.accent.opacity(0.55), Color.black.opacity(0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(background)
                .animation(.easeInOut(duration: 0.5), value: spotify.accent)
            // Flowing colours instead of the accent, unless the theme has its own background
            if let f = colors.flow(spotify), theme.map({ $0.backgroundColor.isEmpty }) ?? true {
                FlowView(style: f, span: 0.7)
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
                    .help("Закрыть")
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
        case .loading:
            message("Ищу текст…")
        case .notFound:
            message("Текст этой песни не найден")
        case .failed:
            message("Нет связи с LRCLIB")
        case .idle:
            message("Ничего не играет")
        }
    }

    private func message(_ t: String) -> some View {
        Text(t).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lines(_ theme: LyricsTheme?) -> some View {
        let textColor = theme.flatMap { LyricsTheme.color($0.textColor) }
        let glowColor = theme.flatMap { LyricsTheme.color($0.glowColor) } ?? spotify.accent
        let design = theme?.face.design ?? .rounded
        let rainbow = prefs.rainbow && textColor == nil && spotify.palette.count >= 4 ? spotify.palette.map { Color($0) } : []
        return GeometryReader { geo in ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: prefs.fontSize * 0.55) {
                    Color.clear.frame(height: 20)
                    ForEach(lyrics.lines) { line in
                        let isCurrent = line.id == lyrics.current
                        let past = lyrics.synced && line.id < lyrics.current
                        // Without timing there is no current line: the whole text glows softly
                        let glow = isCurrent ? prefs.glow : lyrics.synced ? 0 : prefs.glow * 0.5
                        let shade = lyrics.synced ? (past ? 0.3 : 0.5) + 0.3 * (1 - prefs.opacity) : 0.85
                        let own = rainbow.isEmpty ? nil : rainbow[line.id % rainbow.count]
                        let color = own.map { isCurrent ? $0 : $0.opacity(min(shade + 0.15, 1)) } ?? (isCurrent ? (textColor ?? (prefs.accentLine ? spotify.accent : .white)) : (textColor ?? .white).opacity(shade))
                        Group {
                            if let t = theme, t.dressesLetters, !line.text.isEmpty,
                               let l = LetterLayout.make(line.text, theme: t, fontSize: prefs.fontSize, width: geo.size.width - 40, centered: prefs.centered) {
                                DecoratedLine(layout: l, hat: t.letterHat, color: color, dim: isCurrent ? 1 : min(shade + 0.25, 1))
                                    .contentShape(Rectangle())
                            } else {
                                Text(line.text.isEmpty ? "♪" : line.text)
                                    .font(.system(size: prefs.fontSize, weight: .bold, design: design))
                                    .foregroundColor(color)
                            }
                        }
                            .shadow(color: (own ?? glowColor).opacity(min(1, 1.6 * glow)), radius: 20 * glow)
                            .shadow(color: (own ?? glowColor).opacity(glow), radius: 44 * glow)
                            // Keeps the text readable over a light desktop when the background fades
                            .shadow(color: .black.opacity(0.75 * (1 - prefs.opacity)), radius: 2)
                            .scaleEffect(isCurrent ? 1.04 : 1, anchor: prefs.centered ? .center : .leading)
                            .multilineTextAlignment(prefs.centered ? .center : .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: prefs.centered ? .center : .leading)
                            .id(line.id)
                            .onTapGesture { if lyrics.synced { spotify.seek(line.time) } }
                    }
                    Color.clear.frame(height: 80)
                }
                .padding(.horizontal, 20)
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: lyrics.current)
            }
            .onChange(of: lyrics.current) { idx in
                guard idx >= 0 else { return }
                withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) { proxy.scrollTo(idx, anchor: .center) }
            }
            .onAppear {
                if lyrics.current >= 0 { proxy.scrollTo(lyrics.current, anchor: .center) }
            }
        } }
    }
}

// MARK: Lyrics window

final class LyricsWindow: NSObject, NSWindowDelegate {
    let lyrics = Lyrics()
    private let spotify: Spotify
    private var panel: NSPanel?
    private var bag: [AnyCancellable] = []

    var isOpen: Bool { panel?.isVisible == true }

    init(spotify: Spotify) {
        self.spotify = spotify
        super.init()
        // New track, play/pause or seek: reload and re-follow, but only while the window is open
        spotify.$trackKey.combineLatest(spotify.$playing)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.sync() }
            .store(in: &bag)
        // The window has its own opacity slider too; a shadow around bare text would look like dirt
        LyricsPrefs.shared.$opacity.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.panel?.hasShadow = !LyricsPrefs.shared.textOnly }
        }.store(in: &bag)
        lyrics.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.follow() }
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
        lyrics.follow(spotify, active: false)
    }

    private func make() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 440),
                        // Borderless: a titled window has its own corners and a close button
                        styleMask: [.borderless, .resizable, .nonactivatingPanel],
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
        p.contentView = NSHostingView(rootView: LyricsView(spotify: spotify, lyrics: lyrics) { [weak self] in self?.close() })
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
        if isOpen { follow() }
        DispatchQueue.main.async { self.panel?.invalidateShadow() }      // the shadow follows the corners
    }

    private func sync() {
        guard isOpen else { return }
        lyrics.load(title: spotify.title, artist: spotify.artist, album: spotify.album, duration: spotify.duration)
        follow()
    }

    private func follow() {
        lyrics.follow(spotify, active: isOpen)
    }

    func windowWillClose(_ notification: Notification) {
        lyrics.follow(spotify, active: false)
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
