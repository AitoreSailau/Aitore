import Cocoa
import SwiftUI

// MARK: - Lyrics themes
//
// A theme decorates the lyrics window for some songs: falling snow, a Christmas tree in the corner,
// other colours. It is plain data, never code: the AI turns the user's description into the fields
// below, everything it returns is checked and clamped, and the user can change any of it by hand.

struct LyricsTheme: Codable, Identifiable, Equatable {
    enum Motion: String, Codable, CaseIterable {
        case down, up, drift
        var title: String { [tr("Падают"), tr("Поднимаются"), tr("Парят")][Self.allCases.firstIndex(of: self)!] }
    }
    enum Layer: String, Codable, CaseIterable {
        case above, below
        var title: String { self == .above ? tr("Над текстом") : tr("Под текстом") }
    }
    enum Corner: String, Codable, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var alignment: Alignment {
            switch self {
            case .topLeft: return .topLeading
            case .topRight: return .topTrailing
            case .bottomLeft: return .bottomLeading
            case .bottomRight: return .bottomTrailing
            }
        }
    }
    enum Face: String, Codable, CaseIterable {
        case rounded, regular, serif, mono
        var design: Font.Design {
            switch self {
            case .rounded: return .rounded
            case .regular: return .default
            case .serif: return .serif
            case .mono: return .monospaced
            }
        }
    }
    /// Snow lying on the letters, along the foot of the line, or both
    enum TextSnow: String, Codable, CaseIterable {
        case none, top, under, both
        var title: String { [tr("Нет"), tr("На буквах"), tr("Под строкой"), tr("И там и там")][Self.allCases.firstIndex(of: self)!] }
    }
    struct Decoration: Codable, Equatable {
        var emoji: String
        var corner: Corner
        var size: Double        // points
    }

    var id = UUID().uuidString
    var name = tr("Новая тема")
    var enabled = true
    /// Songs: any of these words in the title, the album or the artist, or often enough in the lyrics
    var keywords: [String] = []
    var allSongs = false
    /// Emoji that fly over the window; "*" is a soft white snowflake dot. Empty: nothing flies
    var particles: [String] = []
    var motion = Motion.down
    var layer = Layer.above
    var amount = 40.0           // 0...100
    var speed = 35.0            // 0...100
    var size = 16.0             // points
    var decorations: [Decoration] = []
    var textSnow = TextSnow.none
    var textSnowAmount = 60.0   // 0...100
    var groundSnow = 0.0        // 0...100, a drift along the bottom of the window
    /// On some letters: "santa" is a drawn Santa hat, anything else an emoji, empty nothing
    var letterHat = ""
    var letterHatAmount = 35.0  // 0...100
    static let santa = "santa"
    /// The hat and the snow also dress the island: the cover and the bottom edge
    var onIsland = true
    /// The built-in theme follows the language of the app until it is renamed
    var displayName: String { id == Self.newYearID && name == "Новый год" ? tr("Новый год") : name }
    var dressesLetters: Bool { (textSnow != .none && textSnowAmount > 0) || (!letterHat.isEmpty && letterHatAmount > 0) }
    /// "#RRGGBB", empty: the usual colour
    var textColor = ""
    var glowColor = ""
    var backgroundColor = ""
    var face = Face.rounded

    /// Which words of the built-in theme it has been given: words the user has removed don't come back
    var wordsVersion = 0

    init() {}

    init(id: String, name: String, keywords: [String], particles: [String], amount: Double, speed: Double, size: Double, decorations: [Decoration]) {
        self.id = id; self.name = name; self.keywords = keywords; self.particles = particles
        self.amount = amount; self.speed = speed; self.size = size; self.decorations = decorations
    }

    /// Themes saved by an older version lack the newer fields: those get their defaults
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ into: WritableKeyPath<LyricsTheme, T>) {
            if let v = try? c.decode(T.self, forKey: k) { self[keyPath: into] = v }
        }
        id = try c.decode(String.self, forKey: .id)
        if id == Self.newYearID { self = .newYear }
        get(.name, \.name); get(.enabled, \.enabled); get(.keywords, \.keywords); get(.allSongs, \.allSongs)
        get(.particles, \.particles); get(.motion, \.motion); get(.layer, \.layer); get(.amount, \.amount)
        get(.speed, \.speed); get(.size, \.size); get(.decorations, \.decorations)
        get(.textColor, \.textColor); get(.glowColor, \.glowColor); get(.backgroundColor, \.backgroundColor); get(.face, \.face)
        get(.textSnow, \.textSnow); get(.textSnowAmount, \.textSnowAmount); get(.groundSnow, \.groundSnow)
        get(.letterHat, \.letterHat); get(.letterHatAmount, \.letterHatAmount); get(.onIsland, \.onIsland)
        get(.wordsVersion, \.wordsVersion)
        if id == Self.newYearID, !c.contains(.wordsVersion) {
            keywords += Self.laterWords.filter { !keywords.contains($0) }
            wordsVersion = 2
        }
        // The first New Year theme had only flakes, and many of them
        if id == Self.newYearID, !c.contains(.textSnow), amount == 70 { amount = Self.newYear.amount }
    }

    static let newYearID = "newyear"
    static let newYear: LyricsTheme = {
        var t = LyricsTheme(
        id: newYearID, name: "Новый год",
        keywords: ["новый год", "нового года", "новым годом", "новогодн", "рождеств", "дед мороз", "елочк", "снегуроч",
                   "три белых коня", "если снежинка", "christmas", "xmas", "new year", "santa", "jingle bell", "let it snow",
                   "feliz navidad", "silent night", "carol of the bells", "winter wonderland", "mistletoe", "rudolph"] + laterWords,
        particles: ["*", "*", "❄️"], amount: 25, speed: 25, size: 12,
        decorations: [Decoration(emoji: "🎄", corner: .bottomRight, size: 64), Decoration(emoji: "🎁", corner: .bottomLeft, size: 34)])
        t.textSnow = .top
        t.groundSnow = 30
        t.letterHat = santa
        t.wordsVersion = 2
        return t
    }()
    /// Songs of the season that name neither the feast nor Santa. Whole phrases where a single word is also
    /// a band or a singer: Sleigh Bells, Noel Gallagher
    private static let laterWords = ["sleigh ride", "christmastime", "reindeer", "snowman", "frosty the", "auld lang syne", "o holy night", "oh holy night",
        "drummer boy", "deck the halls", "first noel", "joyeux noel", "petit papa noel", "holly jolly", "happy holiday", "baby, it's cold outside", "baby it's cold outside",
        "chestnuts roasting", "come all ye faithful", "herald angels", "god rest ye merry", "nutcracker", "stille nacht", "weihnachten",
        "новом году", "новому году", "щелкунчик", "снеговик", "кабы не было зимы"]

    // MARK: Matching

    static func normal(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "’", with: "'")
    }

    /// How many times the word starts in the text (so "ель" is not found in "метель"). Russian words are
    /// stems with any ending; Latin ones are whole, up to a plural: "santa" is not Santana
    static func count(_ word: String, in text: String) -> Int {
        let w = normal(word).trimmingCharacters(in: .whitespacesAndNewlines)
        guard w.count >= 2,
              let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w)
                  + (w.range(of: "[a-z]$", options: .regularExpression) != nil ? "(?:'?s)?(?![\\p{L}\\p{N}])" : "")) else { return 0 }
        return re.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    func matches(title: String, artist: String, album: String, lyrics: String) -> Bool {
        let head = Self.normal([title, album, artist].joined(separator: "\n"))
        if keywords.contains(where: { Self.count($0, in: head) > 0 }) { return true }
        // One mention in the lyrics is a coincidence; a song about it says it again
        let words = Self.normal(lyrics)
        return keywords.reduce(0) { $0 + Self.count($1, in: words) } >= 3
    }

    // MARK: From the AI

    static func color(_ hex: String) -> Color? {
        guard let c = cleanHex(hex), let v = Int(c.dropFirst(), radix: 16) else { return nil }
        return Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }

    static func cleanHex(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        return t.range(of: "^#[0-9A-F]{6}$", options: .regularExpression) != nil ? t : nil
    }

    static func cleanParticles(_ list: [String]) -> [String] {
        Array(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.map { String($0.prefix(2)) }.prefix(6))
    }

    static func cleanHat(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.lowercased() == santa ? santa : String(t.prefix(1))
    }

    static func cleanKeywords(_ list: [String]) -> [String] {
        var seen = Set<String>()
        return Array(list.map { normal($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 && $0.count <= 60 && seen.insert($0).inserted }.prefix(80))
    }

    /// Takes over the fields the AI answered with; anything missing or malformed keeps its value
    mutating func apply(_ j: [String: Any]) {
        func num(_ k: String, _ r: ClosedRange<Double>) -> Double? {
            (j[k] as? NSNumber).map { min(max($0.doubleValue, r.lowerBound), r.upperBound) }
        }
        if let s = j["name"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty { name = String(s.prefix(40)) }
        if let k = j["keywords"] as? [String] { keywords = Self.cleanKeywords(k) }
        if let a = j["allSongs"] as? Bool { allSongs = a }
        if let p = j["particles"] as? [String] { particles = Self.cleanParticles(p) }
        if let m = (j["motion"] as? String).flatMap(Motion.init) { motion = m }
        if let l = (j["layer"] as? String).flatMap(Layer.init) { layer = l }
        if let f = (j["face"] as? String).flatMap(Face.init) { face = f }
        if let v = (j["textSnow"] as? String).flatMap(TextSnow.init) { textSnow = v }
        if let v = num("textSnowAmount", 0...100) { textSnowAmount = v }
        if let v = num("groundSnow", 0...100) { groundSnow = v }
        if let h = j["letterHat"] as? String { letterHat = Self.cleanHat(h) }
        if let v = num("letterHatAmount", 0...100) { letterHatAmount = v }
        if let v = num("amount", 0...100) { amount = v }
        if let v = num("speed", 0...100) { speed = v }
        if let v = num("size", 6...60) { size = v }
        if let d = j["decorations"] as? [[String: Any]] {
            decorations = Array(d.compactMap { x -> Decoration? in
                guard let e = (x["emoji"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !e.isEmpty,
                      let c = (x["corner"] as? String).flatMap(Corner.init) else { return nil }
                let s = (x["size"] as? NSNumber)?.doubleValue ?? 48
                return Decoration(emoji: String(e.prefix(3)), corner: c, size: min(max(s, 16), 140))
            }.prefix(8))
        }
        for (k, path) in [("textColor", \LyricsTheme.textColor), ("glowColor", \.glowColor), ("backgroundColor", \.backgroundColor)] {
            if let s = j[k] as? String { self[keyPath: path] = Self.cleanHex(s) ?? "" }
        }
    }

    var json: String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    static let schema: [String: Any] = {
        func one(_ v: [String]) -> [String: Any] { ["type": "string", "enum": v] }
        let str: [String: Any] = ["type": "string"], num: [String: Any] = ["type": "number"]
        let props: [String: Any] = [
            "name": str, "keywords": ["type": "array", "items": str], "allSongs": ["type": "boolean"],
            "particles": ["type": "array", "items": str],
            "motion": one(Motion.allCases.map { $0.rawValue }), "layer": one(Layer.allCases.map { $0.rawValue }),
            "amount": num, "speed": num, "size": num,
            "decorations": ["type": "array", "items": [
                "type": "object",
                "properties": ["emoji": str, "corner": one(Corner.allCases.map { $0.rawValue }), "size": num],
                "required": ["emoji", "corner", "size"], "additionalProperties": false,
            ] as [String: Any]],
            "textSnow": one(TextSnow.allCases.map { $0.rawValue }), "textSnowAmount": num, "groundSnow": num,
            "letterHat": str, "letterHatAmount": num,
            "textColor": str, "glowColor": str, "backgroundColor": str,
            "face": one(Face.allCases.map { $0.rawValue }),
        ]
        return ["type": "object", "properties": props, "required": props.keys.sorted(), "additionalProperties": false]
    }()

    static let system = """
    You design themes for the karaoke lyrics window of Aitore, a Mac music app. The user describes, \
    usually in Russian, how the window should look and for which songs. Answer with the complete theme.

    name: short, in the user's language.
    keywords: words that tell the right songs from others. They are looked for at the start of words in \
    the title, album and artist, and in the lyrics when repeated. Give 10 to 40, in lowercase, in Russian \
    and English (and other fitting languages): Russian ones as stems where endings change ("новогодн"), \
    those in Latin letters as whole words, including \
    titles of well-known songs of that kind. Leave out words that are common in other songs: for New Year \
    songs "дед мороз" is good, "зима" or "love" is not. For an artist or a song, give its name in the \
    spellings Spotify may use.
    allSongs: true only when the user wants the theme for every song; keywords is then empty.
    particles: 0 to 6 single emoji that fly across the window; "*" is a soft white dot, best for snow. \
    Repeat one to make it more frequent. Empty when nothing should fly.
    motion: down (snow, rain, leaves), up (bubbles, sparks, hearts), drift (stars, fireflies).
    layer: above or below the text.
    amount and speed: 0 to 100; calm is 30. size: 6 to 60 points, snow about 12, emoji about 20.
    decorations: 0 to 8 emoji standing in the corners, size 16 to 140 points, big ones about 64.
    textSnow: snow lying in caps on top of the letters (top), as a drift along the foot of each line \
    (under), both, or none. textSnowAmount: 0 to 100, usual 60. "Сугробы" on or under the text mean this.
    groundSnow: 0 to 100, a snowdrift along the bottom of the window; 0 without snow, usual 30.
    letterHat: something worn by some letters: "santa" for a Santa hat, or one emoji such as 👑 or 🎩, \
    or "" for nothing. letterHatAmount: 0 to 100, how many letters; usual 35.
    textColor, glowColor, backgroundColor: "#RRGGBB", or "" for the usual colour from the album cover. \
    Set them only when the user or the mood asks for it. The text must stay readable on the background.
    face: rounded (usual), regular, serif, mono.

    When a current theme is given, change only what the user asks and repeat everything else unchanged. \
    "Удали" or "убери" something means take it out of its list.
    """
}

// MARK: Store

final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()
    private static let key = "lyricsThemes"

    @Published var themes: [LyricsTheme] {
        didSet {
            memo = nil
            if let d = try? JSONEncoder().encode(themes) { UserDefaults.standard.set(d, forKey: Self.key) }
        }
    }
    private var memo: (key: String, id: String?)?

    private init() {
        themes = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([LyricsTheme].self, from: $0) } ?? [.newYear]
    }

    /// The theme of a song: the first one made for it, else one for all songs
    func theme(title: String, artist: String, album: String, lines: [Lyrics.Line]) -> LyricsTheme? {
        guard !title.isEmpty else { return nil }
        let k = "\(title)\u{1}\(artist)\u{1}\(album)\u{1}\(lines.count)\u{1}\(lines.first?.text ?? "")"
        if memo?.key != k {
            let text = lines.map { $0.text }.joined(separator: "\n")
            let on = themes.filter { $0.enabled }
            let t = on.first { !$0.allSongs && $0.matches(title: title, artist: artist, album: album, lyrics: text) }
                ?? on.first { $0.allSongs }
            memo = (k, t?.id)
        }
        return memo?.id.flatMap { id in themes.first { $0.id == id } }
    }
}

// MARK: Drawing

/// Flying particles. Core Animation moves them in the render server; nothing is computed per frame here.
struct ParticlesView: NSViewRepresentable {
    let theme: LyricsTheme
    let running: Bool

    final class EmitterView: NSView {
        private let emitter = CAEmitterLayer()
        private let filler = CAEmitterLayer()        // fills the window once, so that it doesn't start empty
        private var theme: LyricsTheme?
        private var builtSize = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(emitter)
            filler.birthRate = 0
            layer?.addSublayer(filler)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }      // clicks go to the text

        override func layout() {
            super.layout()
            if bounds.size != builtSize { build(refill: builtSize == .zero) }      // resizing must not pour out more
        }

        func set(_ t: LyricsTheme, running: Bool) {
            if t != theme { theme = t; build() }
            // On pause what is in the air lands, and nothing new appears
            let rate: Float = running ? 1 : 0
            if emitter.birthRate != rate {
                emitter.birthRate = rate
                if running { fill() }
            }
        }

        private func build(refill: Bool = true) {
            guard let t = theme, bounds.width > 0, bounds.height > 0 else { return }
            builtSize = bounds.size
            let w = bounds.width, h = bounds.height, margin = CGFloat(t.size)
            CATransaction.begin(); CATransaction.setDisableActions(true)
            emitter.frame = bounds
            // A flat rectangle, not .line: that one sends particles along itself
            emitter.emitterShape = .rectangle
            emitter.emitterMode = .surface
            let velocity: CGFloat, direction: CGFloat
            switch t.motion {
            case .down:
                emitter.emitterPosition = CGPoint(x: w / 2, y: h + margin)
                emitter.emitterSize = CGSize(width: w, height: 1)
                velocity = 18 + CGFloat(t.speed) * 2.2; direction = -.pi / 2
            case .up:
                emitter.emitterPosition = CGPoint(x: w / 2, y: -margin)
                emitter.emitterSize = CGSize(width: w, height: 1)
                velocity = 18 + CGFloat(t.speed) * 2.2; direction = .pi / 2
            case .drift:
                emitter.emitterPosition = CGPoint(x: w / 2, y: h / 2)
                emitter.emitterSize = bounds.size
                velocity = 3 + CGFloat(t.speed) * 0.4; direction = 0
            }
            let life = t.motion == .drift ? 7 : min((h + 2 * margin) / (velocity * 0.7), 40)
            // About one particle per 40 pt square of the window at the full amount
            let onScreen = CGFloat(t.amount) / 100 * min(w * h / 1600, 400)
            emitter.emitterCells = t.particles.isEmpty || t.amount <= 0 ? [] : t.particles.map { p in
                let c = CAEmitterCell()
                c.contents = Self.image(p, size: CGFloat(t.size))
                c.contentsScale = 2
                c.birthRate = Float(onScreen / life / CGFloat(t.particles.count))
                c.lifetime = Float(life)
                c.velocity = velocity
                c.velocityRange = velocity * 0.3
                c.emissionLongitude = direction
                c.emissionRange = t.motion == .drift ? 2 * .pi : 0.5
                c.scale = 0.75
                c.scaleRange = 0.35
                c.spinRange = p == "*" ? 0 : 0.8
                if t.motion == .drift {       // fades in and out where it is
                    c.color = NSColor(white: 1, alpha: 0).cgColor
                    c.alphaSpeed = 0.35
                    c.alphaRange = 0.2
                } else {
                    c.color = NSColor(white: 1, alpha: 0.9).cgColor
                    c.alphaRange = 0.3
                }
                return c
            }
            // As many particles at once as there are on screen later, spread over the whole window
            filler.frame = bounds
            filler.emitterShape = .rectangle
            filler.emitterMode = .surface
            filler.emitterPosition = CGPoint(x: w / 2, y: h / 2)
            filler.emitterSize = bounds.size
            filler.emitterCells = t.motion == .drift ? [] : emitter.emitterCells?.map { c in
                let f = c.copy() as! CAEmitterCell
                f.birthRate = c.birthRate * Float(life / Self.fillTime) * 0.5
                return f
            }
            CATransaction.commit()
            if refill, emitter.birthRate > 0 { fill() }
        }

        private static let fillTime: CGFloat = 0.2
        private func fill() {
            filler.birthRate = 1
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(Self.fillTime)) { [weak self] in self?.filler.birthRate = 0 }
        }

        /// Particle picture at 2x: a soft dot for "*", otherwise the emoji
        static func image(_ p: String, size: CGFloat) -> CGImage? {
            let side = max(Int((size * 1.3).rounded(.up)), 4) * 2
            guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            let c = CGFloat(side) / 2
            if p == "*" {
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 1, green: 1, blue: 1, alpha: 0.85),
                                            CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray, locations: [0, 0.45, 1])!
                ctx.drawRadialGradient(g, startCenter: CGPoint(x: c, y: c), startRadius: 0,
                                       endCenter: CGPoint(x: c, y: c), endRadius: size * 0.5, options: [])
            } else {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                let s = NSAttributedString(string: p, attributes: [.font: NSFont.systemFont(ofSize: size * 2), .foregroundColor: NSColor.white])
                let b = s.size()
                s.draw(at: NSPoint(x: c - b.width / 2, y: c - b.height / 2))
                NSGraphicsContext.restoreGraphicsState()
            }
            return ctx.makeImage()
        }
    }

    func makeNSView(context: Context) -> EmitterView { EmitterView(frame: .zero) }
    func updateNSView(_ v: EmitterView, context: Context) { v.set(theme, running: running) }
}

/// The emoji standing in the corners; several in one corner stand side by side
struct DecorationsView: View {
    let theme: LyricsTheme
    var scale: CGFloat = 1
    var body: some View {
        ZStack {
            ForEach(LyricsTheme.Corner.allCases, id: \.self) { corner in
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(theme.decorations.filter { $0.corner == corner }.enumerated()), id: \.offset) { _, d in
                        Text(d.emoji).font(.system(size: d.size * scale))
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: corner.alignment)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Settings page

final class ThemeEditor: ObservableObject {
    @Published var selected: String?
    @Published var request = ""
    @Published var busy = false
    @Published var message = ""
    @Published var undo: (theme: LyricsTheme, id: String)?

    /// Sends the description to the AI. With `theme` changes it, without it makes a new one
    func generate(changing theme: LyricsTheme?) {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        guard ClaudeBrain.shared.isOn else {
            message = tr("Нужен API-ключ: раздел «Голос» → «Умный помощник».")
            return
        }
        busy = true
        message = theme == nil ? tr("Придумываю тему…") : tr("Меняю тему…")
        let user = (theme.map { "Current theme:\n\($0.json)\n\n" } ?? "") + "User: " + text
        ClaudeBrain.shared.ask(system: LyricsTheme.system, user: user, schema: LyricsTheme.schema, maxTokens: 6000, timeout: 60) { [weak self] out, error in
            guard let self = self else { return }
            self.busy = false
            guard let out = out else { self.message = tr("Не получилось: %@", error ?? tr("нет ответа")); return }
            let store = ThemeStore.shared
            if let old = theme {
                guard let i = store.themes.firstIndex(where: { $0.id == old.id }) else { self.message = ""; return }
                self.undo = (store.themes[i], old.id)
                store.themes[i].apply(out)
                self.message = tr("Готово, тема изменена.")
            } else {
                var t = LyricsTheme()
                t.apply(out)
                store.themes.insert(t, at: 0)       // newer themes win when several fit a song
                self.selected = t.id
                self.undo = nil
                self.message = t.keywords.isEmpty && !t.allSongs ? tr("Готово. Допишите слова, по которым узнавать песни.") : tr("Готово.")
            }
            self.request = ""
        }
    }
}

struct ThemesPage: View {
    @ObservedObject var store = ThemeStore.shared
    @ObservedObject var editor: ThemeEditor
    let spotify: Player
    @StateObject private var sample = Lyrics.sample()

    private var index: Int? { store.themes.firstIndex { $0.id == editor.selected } ?? store.themes.indices.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Темы украшают окно с текстом для подходящих песен. Опишите тему словами, ИИ её соберёт."))
                .font(.system(size: 11)).foregroundColor(.secondary)
            create
            list
            if let i = index { ThemeDetails(theme: binding(store.themes[i]), spotify: spotify, sample: sample) }
        }
        .frame(width: 540, alignment: .leading)
    }

    /// By id, not by index: a field may still write after its theme was deleted
    private func binding(_ t: LyricsTheme) -> Binding<LyricsTheme> {
        Binding(get: { store.themes.first { $0.id == t.id } ?? t },
                set: { new in if let i = store.themes.firstIndex(where: { $0.id == t.id }) { store.themes[i] = new } })
    }

    private var create: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(tr("Например: для грустных песен дождь под текстом и синее свечение"), text: $editor.request)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button(tr("Создать тему")) { editor.generate(changing: nil) }
                if let i = index {
                    Button(tr("Изменить «%@»", store.themes[i].displayName)) { editor.generate(changing: store.themes[i]) }
                }
                if let u = editor.undo, let i = store.themes.firstIndex(where: { $0.id == u.id }) {
                    Button(tr("Отменить")) { store.themes[i] = u.theme; editor.undo = nil; editor.message = "" }
                }
                if editor.busy { ProgressView().controlSize(.small) }
            }
            .disabled(editor.busy)
            if !editor.message.isEmpty {
                Text(editor.message).font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.themes) { t in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(
                        get: { t.enabled },
                        set: { on in if let i = store.themes.firstIndex(where: { $0.id == t.id }) { store.themes[i].enabled = on } }))
                        .labelsHidden()
                    Text((t.decorations.first?.emoji ?? t.particles.first { $0 != "*" } ?? "🎵") + "  " + t.displayName)
                    Spacer()
                    Text(t.allSongs ? tr("для всех песен") : tr("слов: %@", String(t.keywords.count))).font(.system(size: 11)).foregroundColor(.secondary)
                    Button { store.themes.removeAll { $0.id == t.id } } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundColor(.secondary).help(tr("Удалить тему"))
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(index.map { store.themes[$0].id } == t.id ? 0.25 : 0)))
                .contentShape(Rectangle())
                .onTapGesture { editor.selected = t.id }
            }
            if !store.themes.contains(where: { $0.id == LyricsTheme.newYearID }) {
                Button(tr("Вернуть новогоднюю тему")) { store.themes.append(.newYear); editor.selected = LyricsTheme.newYearID }
            }
        }
    }
}

struct ThemeDetails: View {
    @Binding var theme: LyricsTheme
    let spotify: Player
    let sample: Lyrics
    @State private var saved = false

    private func row<V: View>(_ title: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack { Text(title).frame(width: 150, alignment: .leading); v() }
    }

    private func words(_ path: WritableKeyPath<LyricsTheme, [String]>, separator: String,
                       _ clean: @escaping ([String]) -> [String]) -> some View {
        CommitField(value: theme[keyPath: path].joined(separator: separator == "," ? ", " : separator)) { text in
            theme[keyPath: path] = clean(text.components(separatedBy: separator))
        }
        .id(theme.id + "\(path.hashValue)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.20, green: 0.24, blue: 0.42), Color(red: 0.42, green: 0.27, blue: 0.36)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                LyricsView(spotify: spotify, lyrics: sample, close: {}, example: theme)
                    .frame(width: 380, height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: LyricsPrefs.shared.corner))
                    .allowsHitTesting(false)
            }
            .frame(width: 540, height: 284)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            // Every change is stored at once; the button also takes over a field that is still being typed in
            HStack(spacing: 10) {
                Button(tr("Сохранить")) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    saved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { saved = false }
                }
                Text(saved ? tr("Сохранено ✓") : tr("Изменения сохраняются и сами"))
                    .font(.system(size: 11)).foregroundColor(saved ? .green : .secondary)
            }
            row(tr("Название")) { CommitField(value: theme.displayName) { theme.name = String($0.prefix(40)) }.id(theme.id + "name") }
            row(tr("Что летает")) { words(\.particles, separator: " ", LyricsTheme.cleanParticles).frame(width: 150) }
            Text(tr("Эмодзи через пробел, * — мягкая снежинка. Пусто — ничего не летает.")).font(.system(size: 11)).foregroundColor(.secondary)
            row(tr("Движение")) {
                Picker("", selection: $theme.motion) { ForEach(LyricsTheme.Motion.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 150)
                Picker("", selection: $theme.layer) { ForEach(LyricsTheme.Layer.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 150)
            }
            row(tr("Количество")) { Slider(value: $theme.amount, in: 0...100).frame(width: 200) }
            row(tr("Скорость")) { Slider(value: $theme.speed, in: 0...100).frame(width: 200) }
            row(tr("Размер")) { Slider(value: $theme.size, in: 6...60).frame(width: 200) }
            row(tr("Снег на тексте")) {
                Picker("", selection: $theme.textSnow) { ForEach(LyricsTheme.TextSnow.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 150)
                if theme.textSnow != .none { Slider(value: $theme.textSnowAmount, in: 5...100).frame(width: 150) }
            }
            row(tr("Сугроб внизу")) { Slider(value: $theme.groundSnow, in: 0...100).frame(width: 200) }
            row(tr("Шапки на буквах")) {
                Picker("", selection: Binding(
                    get: { theme.letterHat.isEmpty ? 0 : theme.letterHat == LyricsTheme.santa ? 1 : 2 },
                    set: { theme.letterHat = ["", LyricsTheme.santa, "👑"][$0] })) {
                        Text(tr("Нет")).tag(0); Text(tr("Новогодние")).tag(1); Text(tr("Свой эмодзи")).tag(2)
                    }
                    .labelsHidden().frame(width: 150)
                if !theme.letterHat.isEmpty {
                    if theme.letterHat != LyricsTheme.santa {
                        CommitField(value: theme.letterHat) { theme.letterHat = LyricsTheme.cleanHat($0) }.id(theme.id + "hat").frame(width: 50)
                    }
                    Slider(value: $theme.letterHatAmount, in: 5...100).frame(width: 150).help(tr("Сколько букв"))
                }
            }
            Toggle(tr("Шапка и снег в островке"), isOn: $theme.onIsland)
            row(tr("По углам")) {
                Text(theme.decorations.isEmpty ? tr("ничего") : theme.decorations.map { $0.emoji }.joined(separator: " "))
                if !theme.decorations.isEmpty { Button(tr("Убрать")) { theme.decorations = [] } }
            }
            Toggle(tr("Для всех песен"), isOn: $theme.allSongs)
            if !theme.allSongs {
                row(tr("Слова песен")) { words(\.keywords, separator: ",", LyricsTheme.cleanKeywords) }
                Text(tr("Тема включится, если слово есть в названии, альбоме или имени артиста либо часто встречается в тексте."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Text field that hands over its text on Return or when it loses focus, not on every key
struct CommitField: View {
    let value: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { text = $0 }
            .onChange(of: focused) { if !$0, text != value { commit(text) } }
            .onSubmit { if text != value { commit(text) } }
            .onDisappear { if text != value { commit(text) } }
    }
}
