import Cocoa
import SwiftUI
import Combine
import CoreImage
import IOKit.pwr_mgt

// MARK: - Player on the lock screen
//
// While the Mac is locked: the cover on the left, the lyrics on the right, the blurred cover behind.
// The window takes no keys, and clicks only on its own controls: the cover, the buttons, the bar and the
// lines. The place of the password field stays open, so unlocking works exactly as without it.

final class LockPrefs: ObservableObject {
    enum Background: Int, CaseIterable {
        case blur, solid, gradient
        var title: String { [tr("Размытая обложка"), tr("Сплошной цвет"), tr("Градиент из цветов обложки")][rawValue] }
    }
    static let shared = LockPrefs()
    private static let d = UserDefaults.standard
    @Published var enabled = d.object(forKey: "lockEnabled") as? Bool ?? true { didSet { Self.d.set(enabled, forKey: "lockEnabled") } }
    @Published var onlyPlaying = d.object(forKey: "lockOnlyPlaying") as? Bool ?? true { didSet { Self.d.set(onlyPlaying, forKey: "lockOnlyPlaying") } }
    @Published var background = Background(rawValue: d.integer(forKey: "lockBackground")) ?? .blur { didSet { Self.d.set(background.rawValue, forKey: "lockBackground") } }
    @Published var dim = d.object(forKey: "lockDim") as? Double ?? 0.35 { didSet { Self.d.set(dim, forKey: "lockDim") } }
    @Published var lyrics = d.object(forKey: "lockLyrics") as? Bool ?? true { didSet { Self.d.set(lyrics, forKey: "lockLyrics") } }
    @Published var fontSize = d.object(forKey: "lockFontSize") as? Double ?? 34 { didSet { Self.d.set(fontSize, forKey: "lockFontSize") } }
    @Published var clock = d.object(forKey: "lockClock") as? Bool ?? true { didSet { Self.d.set(clock, forKey: "lockClock") } }
    /// Cover the place of the password too, until the mouse or a key is touched
    @Published var coverPassword = d.object(forKey: "lockCoverPassword") as? Bool ?? true { didSet { Self.d.set(coverPassword, forKey: "lockCoverPassword") } }
    /// The covers of the songs before and after beside the current one
    @Published var carousel = d.object(forKey: "lockCarousel") as? Bool ?? true { didSet { Self.d.set(carousel, forKey: "lockCarousel") } }
    /// Buttons, the bar and the lines answer to the mouse
    @Published var controls = d.object(forKey: "lockControls") as? Bool ?? true { didSet { Self.d.set(controls, forKey: "lockControls") } }
    @Published var keepAwake = d.bool(forKey: "lockKeepAwake") { didSet { Self.d.set(keepAwake, forKey: "lockKeepAwake") } }

    func reset() {
        onlyPlaying = true; background = .blur; dim = 0.35; lyrics = true; fontSize = 34
        clock = true; coverPassword = true; keepAwake = false; carousel = true; controls = true
    }
}

// MARK: View

struct LockView: View {
    @ObservedObject var spotify: Player
    @ObservedObject var lyrics: Lyrics
    @ObservedObject var prefs = LockPrefs.shared
    @ObservedObject var themes = ThemeStore.shared
    // The look chosen for the lyrics window holds here too: glow, line colours, alignment, flowing colours
    @ObservedObject var look = LyricsPrefs.shared
    @ObservedObject var colors = IslandPrefs.shared
    @ObservedObject var state: LockState
    var example = false

    private static let noTheme = LyricsTheme()

    var body: some View {
        let theme = themes.theme(title: spotify.title, artist: spotify.artist, album: spotify.album, lines: lyrics.lines)
        return GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let hasText = prefs.lyrics && lyrics.state == .ready && !lyrics.lines.isEmpty
            let withText = hasText && !(prefs.controls && state.textHidden)
            ZStack {
                background
                    .overlay(Color.black.opacity(prefs.dim))
                    .mask(PasswordGap(open: state.passwordOpen))
                    .animation(.easeInOut(duration: 0.4), value: state.passwordOpen)
                if let t = theme, t.layer == .below, !t.particles.isEmpty { particles(t) }
                if let t = theme {
                    Group {
                        if t.groundSnow > 0 { GroundSnow(amount: t.groundSnow * 1.6).fill(SnowColor.fill) }
                        DecorationsView(theme: t, scale: 2.2)
                    }
                    .mask(PasswordGap(open: state.passwordOpen))
                }
                PasswordRim(open: state.passwordOpen)
                    .animation(.easeInOut(duration: 0.4), value: state.passwordOpen)
                HStack(spacing: w * 0.05) {
                    // Alone it stands right above the password: a little smaller
                    player(cover: min(w * 0.29, h * 0.46) * (withText ? 1 : 0.9), hasText: hasText, withText: withText)
                    if withText {
                        LinesView(lines: lyrics.lines, current: lyrics.current, style: style(theme), fixed: true) { line in
                            if lyrics.synced { spotify.seek(max(line.time + (look.toVoice ? SongMap.shared.shift : 0), 0)) }
                        }
                            .frame(width: w * 0.46, height: h * 0.64)
                            .lockZone("lines")
                            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                                         .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                                                 startPoint: .top, endPoint: .bottom))
                            .transition(.opacity)
                    }
                }
                .frame(width: w * 0.9, height: h * 0.66)
                .position(x: w / 2, y: h * (prefs.clock ? (withText ? 0.49 : 0.48) : 0.44))
                .animation(.easeInOut(duration: 0.5), value: withText)
                if prefs.clock { clock.position(x: w / 2, y: h * 0.10) }
                if let t = theme, t.layer == .above, !t.particles.isEmpty { particles(t).allowsHitTesting(false) }
            }
        }
        .coordinateSpace(name: "lock")
        .onPreferenceChange(LockZones.self) { state.zones = $0 }
    }

    /// Larger and calmer than in the small window
    private func particles(_ t: LyricsTheme) -> some View {
        var big = t
        big.size = min(t.size * 1.6, 60)
        return ParticlesView(theme: big, running: spotify.playing || example)
    }

    private func style(_ theme: LyricsTheme?) -> LineStyle {
        let color = { (hex: String?) in hex.flatMap(LyricsTheme.color).map { Palette.rgb(NSColor($0)) } }
        let own = color(theme?.textColor)
        let rainbow = look.rainbow && own == nil && spotify.palette.count >= 4
        // The background has the colours of the cover too: a red line on red could not be read, so the
        // colours are only a tint of white here
        let white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let tint = { (c: NSColor, k: CGFloat) in Palette.mix(c, white, k) }
        return LineStyle(theme: theme ?? Self.noTheme, fontSize: prefs.fontSize, centered: look.centered, synced: lyrics.synced,
                         colors: rainbow ? spotify.palette.map { tint($0, 0.45) } : [own ?? white],
                         current: rainbow || own != nil || !look.accentLine ? nil : tint(spotify.palette[0], 0.72),
                         past: 0.32, next: 0.5, glow: look.glow,
                         glowColor: rainbow ? nil : color(theme?.glowColor) ?? tint(spotify.palette[0], 0.45), edge: 0.5,
                         face: SongFont.resolve(look.font, genre: lyrics.genre))
    }

    @ViewBuilder private var background: some View {
        let deep = { (c: NSColor) -> Color in
            let c = Palette.rgb(c)
            return Color(NSColor(deviceHue: c.hueComponent, saturation: min(c.saturationComponent * 1.05, 1), brightness: c.brightnessComponent * 0.6, alpha: 1))
        }
        switch prefs.background {
        case .blur:
            if let b = state.blurred { Image(nsImage: b).resizable().aspectRatio(contentMode: .fill).clippedToBounds() }
            else { deep(spotify.palette[0]) }
        case .solid:
            deep(spotify.palette[0])
        case .gradient:
            let c = spotify.palette.count > 1 ? spotify.palette : [spotify.palette[0], Palette.ring(spotify.palette)[1]]
            if let f = colors.flow(spotify) { FlowView(style: f, span: 0.7).overlay(Color.black.opacity(0.35)) }
            else { LinearGradient(colors: c.map(deep), startPoint: .topLeading, endPoint: .bottomTrailing) }
        }
    }

    private func player(cover: CGFloat, hasText: Bool, withText: Bool) -> some View {
        VStack(spacing: cover * 0.055) {
            CoverRow(spotify: spotify, size: cover, row: prefs.carousel, tight: withText) {
                if hasText { state.textHidden.toggle() }
            }
            .lockZone("cover")
            VStack(spacing: 4) {
                Text(spotify.title.isEmpty ? tr("Название песни") : spotify.title)
                    .font(.system(size: 24, weight: .bold)).foregroundColor(.white).lineLimit(1)
                Text(spotify.artist.isEmpty ? tr("Исполнитель") : spotify.artist)
                    .font(.system(size: 17, weight: .medium)).foregroundColor(.white.opacity(0.7)).lineLimit(1)
            }
            .shadow(color: .black.opacity(0.4), radius: 4)
            ProgressBar(spotify: spotify, flow: IslandPrefs.shared.flow(spotify)).lockZone("bar")
            if prefs.controls { buttons.lockZone("buttons") }
        }
        .frame(width: cover)
    }

    private var buttons: some View {
        HStack(spacing: 14) {
            IconButton(symbol: "backward.fill", size: 22) { spotify.previous() }
            IconButton(symbol: spotify.playing ? "pause.fill" : "play.fill", size: 30) {
                state.held = true           // paused here: the player stays, to go on with it
                spotify.playPause()
            }
            .frame(width: 56)
            IconButton(symbol: "forward.fill", size: 22) { spotify.next() }
        }
        .frame(height: 44)
        .shadow(color: .black.opacity(0.4), radius: 4)
    }

    private var clock: some View {
        TimelineView(.everyMinute) { t in
            VStack(spacing: 0) {
                Text(Self.date(t.date)).font(.system(size: 20, weight: .semibold))
                Text(Self.time.string(from: t.date)).font(.system(size: 76, weight: .bold, design: .rounded))
            }
            .foregroundColor(.white.opacity(0.9))
            .shadow(color: .black.opacity(0.3), radius: 6)
        }
    }
    private static let day = DateFormatter()
    private static func date(_ d: Date) -> String {
        day.locale = Language.locale
        day.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return day.string(from: d)
    }
    private static let time: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
}

/// The current cover with the ones before and after it, tilted, at its sides. A new song turns the row by one.
struct CoverRow: View {
    @ObservedObject var spotify: Player
    let size: CGFloat
    let row: Bool
    let tight: Bool             // the lyrics stand beside it: the neighbours only peek out
    var tap: () -> Void = {}

    var body: some View {
        let now = spotify.slot
        let around = row ? spotify.covers.filter { $0.key != now && $0.value.image != nil && abs($0.key - now) <= 2 } : [:]
        ZStack {
            ForEach((Array(around.keys) + [now]).sorted(), id: \.self) { k in
                let o = CGFloat(k - now), side: CGFloat = o < 0 ? -1 : 1, far = abs(o)
                card(k == now ? spotify.artwork : around[k]?.image)
                    .scaleEffect(far == 0 ? 1 : far == 1 ? 0.72 : 0.5)
                    .rotation3DEffect(.degrees(far == 0 ? 0 : -32 * Double(side)), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .offset(x: far == 0 ? 0 : side * size * (tight ? 0.27 : 0.72) * (far == 1 ? 1 : 1.25))
                    .opacity(far == 0 ? 1 : far == 1 ? 0.65 : 0)
                    .zIndex(3 - Double(far))
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: now)
        .allowsHitTesting(false)
        .overlay(Button(action: tap) { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(spotify.title))
    }

    private func card(_ image: NSImage?) -> some View {
        Group {
            if let img = image { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) }
            else { ZStack { Color(white: 0.2); Image(systemName: "music.note").font(.system(size: size * 0.3)).foregroundColor(.gray) } }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.045, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
    }
}

/// Where the controls are, in the coordinates of the window: only there does it take the mouse
struct LockZones: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private extension View {
    func lockZone(_ name: String) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: LockZones.self, value: [name: g.frame(in: .named("lock"))]) })
    }

    /// Fills whatever it is offered without asking for more
    func clippedToBounds() -> some View { Color.clear.overlay(self).clipped() }
}

/// Where macOS shows the user's picture and the password field, as a card at the bottom centre
private enum PasswordCard {
    static let radius: CGFloat = 34
    static func size(_ g: CGSize) -> CGSize { CGSize(width: 268, height: g.height * 0.185) }
    static func center(_ g: CGSize) -> CGPoint { CGPoint(x: g.width / 2, y: g.height * 0.895) }
}

/// Everything but the card. The card keeps a part of the background, so it looks like dark glass over
/// the lock screen and not like a hole; what macOS draws there shines through.
struct PasswordGap: View {
    let open: Bool
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                RoundedRectangle(cornerRadius: PasswordCard.radius, style: .continuous)
                    .frame(width: PasswordCard.size(g.size).width, height: PasswordCard.size(g.size).height)
                    .position(PasswordCard.center(g.size))
                    .opacity(open ? 0.58 : 0)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }
}

/// A fine bright rim around the card
struct PasswordRim: View {
    let open: Bool
    var body: some View {
        GeometryReader { g in
            RoundedRectangle(cornerRadius: PasswordCard.radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .frame(width: PasswordCard.size(g.size).width, height: PasswordCard.size(g.size).height)
                .position(PasswordCard.center(g.size))
        }
        .opacity(open ? 1 : 0)
    }
}

// MARK: Controller

final class LockState: ObservableObject {
    @Published var passwordOpen = true
    @Published var blurred: NSImage?
    /// A click on the cover puts the lyrics away and the cover in the middle, another one brings them back
    @Published var textHidden = false
    /// Paused with the button on the lock screen
    var held = false
    var zones: [String: CGRect] = [:]

    func controls(at p: CGPoint) -> Bool { zones.values.contains { $0.insetBy(dx: -6, dy: -6).contains(p) } }
    private var source: NSImage?

    /// A small blurred copy of the cover, made once per track; the system only stretches it
    func update(_ artwork: NSImage?) {
        guard artwork !== source else { return }
        source = artwork
        guard let a = artwork else { blurred = nil; return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let b = Self.blur(a)
            DispatchQueue.main.async { if self?.source === a { withAnimation(.easeInOut(duration: 0.6)) { self?.blurred = b } } }
        }
    }

    static func blur(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side: CGFloat = 160, k = side / CGFloat(max(cg.width, 1))
        let small = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: k, y: k))
        let rect = small.extent.insetBy(dx: 4, dy: 4)
        let out = small.clampedToExtent().applyingGaussianBlur(sigma: 14)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25]).cropped(to: rect)
        return CIContext().createCGImage(out, from: rect).map { NSImage(cgImage: $0, size: rect.size) }
    }
}

/// Puts a window above the lock screen. macOS keeps ordinary windows under it; there is no public way,
/// so this uses the window server's own spaces. Missing functions only mean that nothing is shown.
private final class LockSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Int32
    private typealias Add = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

    private let connection: Int32, space: Int32, add: Add

    init?() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let c = dlsym(lib, "SLSMainConnectionID"), let n = dlsym(lib, "SLSSpaceCreate"),
              let l = dlsym(lib, "SLSSpaceSetAbsoluteLevel"), let s = dlsym(lib, "SLSShowSpaces"),
              let a = dlsym(lib, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(c, to: Connection.self)()
        space = unsafeBitCast(n, to: Create.self)(connection, 1, 0)
        add = unsafeBitCast(a, to: Add.self)
        guard connection != 0, space != 0 else { return nil }
        _ = unsafeBitCast(l, to: SetLevel.self)(connection, space, 400)       // the lock screen is at 300
        _ = unsafeBitCast(s, to: Show.self)(connection, [NSNumber(value: space)] as CFArray)
    }

    func insert(_ w: NSWindow) { _ = add(connection, space, [NSNumber(value: w.windowNumber)] as CFArray, 7) }
}

final class LockScreen {
    let state = LockState()
    let lyrics = Lyrics()
    private let spotify: Player
    private let prefs = LockPrefs.shared
    private var panel: NSPanel?
    private lazy var space = LockSpace()
    private var bag: [AnyCancellable] = []
    private var locked = false
    private var timer: Timer?
    private var assertion: IOPMAssertionID = 0
    private(set) var shown = false
    /// The card for the password stays until then whatever the mouse does: after locking and after waking up
    private var cardUntil = Date.distantPast
    /// The user looks at the example from the settings; ends by itself
    private var trialEnds: Date?

    init(spotify: Player) {
        self.spotify = spotify
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(didLock), name: .init("com.apple.screenIsLocked"), object: nil, suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(didUnlock), name: .init("com.apple.screenIsUnlocked"), object: nil, suspensionBehavior: .deliverImmediately)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.cardUntil = Date().addingTimeInterval(8)
        }
        // Both tell of a change before it is made: look at the values afterwards
        spotify.objectWillChange.merge(with: prefs.objectWillChange).receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.sync() }
        }.store(in: &bag)
        lyrics.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in
            DispatchQueue.main.async { if let s = self, s.shown { s.lyrics.follow(s.spotify, active: true) } }
        }.store(in: &bag)
    }
    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    @objc private func didLock() { locked = true; trialEnds = nil; sync() }
    @objc private func didUnlock() { locked = false; sync() }

    /// Shows the player over the unlocked screen for a few seconds
    func tryOut() {
        trialEnds = Date().addingTimeInterval(6)
        sync()
    }

    private var followed: (Int, Bool)?
    private var ahead: Int?             // the track whose next one was asked for

    private func sync() {
        let trial = trialEnds.map { $0 > Date() } ?? false
        let want = trial || (locked && prefs.enabled && spotify.hasTrack && (spotify.playing || !prefs.onlyPlaying || state.held))
        if want {
            state.update(spotify.artwork)
            if !shown { show() }
            if prefs.lyrics { lyrics.load(title: spotify.title, artist: spotify.artist, album: spotify.album, duration: spotify.duration) }
            if followed == nil || followed! != (spotify.trackKey, spotify.playing) {
                followed = (spotify.trackKey, spotify.playing)
                lyrics.follow(spotify, active: true)
            }
            if prefs.carousel, ahead != spotify.trackKey { ahead = spotify.trackKey; spotify.lookAhead() }
            keepAwake(prefs.keepAwake && spotify.playing && !trial)
        } else if shown { hide() }
    }

    private func show() {
        // The built-in screen, or the main one: that is where the password is asked for
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        shown = true
        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true             // everything goes to the lock screen below; see followMouse
        p.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.contentView = IslandHostingView(rootView: LockView(spotify: spotify, lyrics: lyrics, state: state))
        p.setFrame(screen.frame, display: true)
        p.alphaValue = 0
        p.orderFrontRegardless()
        if locked { space?.insert(p) }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.5; p.animator().alphaValue = 1 }
        panel = p
        state.passwordOpen = true
        cardUntil = Date().addingTimeInterval(4)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
    }

    private func hide() {
        shown = false
        trialEnds = nil
        followed = nil; ahead = nil
        state.held = false; state.zones = [:]
        timer?.invalidate(); timer = nil
        lyrics.follow(spotify, active: false)
        keepAwake(false)
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func tick() {
        if let end = trialEnds {
            if end <= Date() { trialEnds = nil; sync() }
        } else if !Self.isLocked {
            // The unlock message got lost: never stay over a screen in use
            locked = false
            sync()
        }
        guard shown else { return }
        followMouse()
        // How long ago the mouse or a key was touched; which key is neither known nor asked
        let idle = [CGEventType.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
        let open = !prefs.coverPassword || idle < 6 || Date() < cardUntil
        if state.passwordOpen != open { state.passwordOpen = open }
    }

    /// The window takes the mouse only while it is over a control; everywhere else clicks reach macOS
    private func followMouse() {
        guard let p = panel, NSEvent.pressedMouseButtons == 0 else { return }       // not in the middle of a drag
        let m = NSEvent.mouseLocation
        let over = prefs.controls && state.controls(at: CGPoint(x: m.x - p.frame.minX, y: p.frame.maxY - m.y))
        if p.ignoresMouseEvents == over { p.ignoresMouseEvents = !over }
    }

    private func keepAwake(_ on: Bool) {
        if on, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        tr("Караоке на экране блокировки") as CFString, &assertion)
        } else if !on, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}

// MARK: Settings page

struct LockPage: View {
    @ObservedObject var prefs = LockPrefs.shared
    let spotify: Player
    let tryOut: () -> Void
    @StateObject private var sample = Lyrics.sample()
    @StateObject private var state = LockState()
    private static let size = CGSize(width: 1470, height: 956), scale: CGFloat = 540 / 1470

    private func row<V: View>(_ title: String, @ViewBuilder _ v: () -> V) -> some View {
        HStack { Text(title).frame(width: 170, alignment: .leading); v() }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            LockView(spotify: spotify, lyrics: sample, state: state, example: true)
                .frame(width: Self.size.width, height: Self.size.height)
                .background(alignment: .bottom) { password.padding(.bottom, 46) }
                .background(LinearGradient(colors: [Color(red: 0.25, green: 0.32, blue: 0.55), Color(red: 0.13, green: 0.14, blue: 0.3)], startPoint: .top, endPoint: .bottom))
                .scaleEffect(Self.scale)
                .frame(width: Self.size.width * Self.scale, height: Self.size.height * Self.scale)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .allowsHitTesting(false)
            Text(tr("Появляется сам, когда Mac заблокирован (⌃⌘Q) и играет музыка. Пароль вводится как обычно."))
                .font(.system(size: 11)).foregroundColor(.secondary)
            Toggle(tr("Показывать на экране блокировки"), isOn: $prefs.enabled)
            Button(tr("Показать на весь экран на 6 секунд"), action: tryOut)
            Divider()
            row(tr("Фон")) {
                Picker("", selection: $prefs.background) { ForEach(LockPrefs.Background.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().frame(width: 240)
            }
            row(tr("Затемнение фона")) { Slider(value: $prefs.dim, in: 0...0.8).frame(width: 200) }
            Toggle(tr("Текст песни справа"), isOn: $prefs.lyrics)
            if prefs.lyrics {
                row(tr("Размер текста")) { Slider(value: $prefs.fontSize, in: 20...60).frame(width: 200); Text("\(Int(prefs.fontSize)) pt") }
            }
            Toggle(tr("Управлять музыкой мышью"), isOn: $prefs.controls)
            if prefs.controls {
                Text(tr("Кнопки под обложкой, перемотка, нажатие на строку. Нажатие на обложку убирает и возвращает текст. Нажимать сможет любой, кто подойдёт к Mac."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(tr("Соседние обложки каруселью"), isOn: $prefs.carousel)
            if prefs.carousel, !SpotifyAPI.queueAllowed {
                Text(tr("Видны уже сыгравшие песни. Чтобы видеть и следующую, выйдите из Spotify в разделе «Голос» и войдите снова."))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(tr("Часы и дата"), isOn: $prefs.clock)
            Divider()
            Toggle(tr("Скрывать, когда музыка на паузе"), isOn: $prefs.onlyPlaying)
            Toggle(tr("Показывать место пароля, только когда тронешь мышь или клавиатуру"), isOn: $prefs.coverPassword)
            Toggle(tr("Не гасить экран, пока играет музыка (сильнее расходует батарею)"), isOn: $prefs.keepAwake)
            Button(tr("Вернуть как было")) { prefs.reset() }
        }
        .frame(width: 540, alignment: .leading)
        .onAppear { state.update(spotify.artwork) }
        .onReceive(spotify.$artwork) { state.update($0) }
    }

    private var password: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 58)).foregroundColor(.white.opacity(0.85))
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 190, height: 32)
                .overlay(Text(tr("Введите пароль")).font(.system(size: 13)).foregroundColor(.white.opacity(0.8)))
        }
    }
}
