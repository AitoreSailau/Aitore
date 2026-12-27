import Cocoa
import SwiftUI
import Speech
import AVFoundation

// MARK: - The first launch
//
// Seven short steps, each can be skipped: hello, the island, the lyrics and their themes, permissions, Spotify, the smart assistant, done.
// Shown once and only to new users, later from the settings. Always dark. Nothing is asked of macOS without a
// click. Access to the keyboard makes the app start anew, so the step is stored and the welcome goes on there.

final class Welcome: NSObject, ObservableObject, NSWindowDelegate {
    enum Step: Int, CaseIterable { case hello, island, karaoke, access, spotify, brain, done }
    enum Access: CaseIterable { case keys, voice, sound, music }

    // MARK: Whether to show it

    static var store = UserDefaults.standard
    private static let key = "welcome"           // the step it is on; -1: over
    private static var current: Welcome?
    private static var waiting: (() -> Void)?

    /// The step to begin with, or -1. A new user has no settings at all and has not let the app see the keyboard;
    /// after an update there is at least the mark that the updater left
    static func firstStep(saved: Int?, settings: [String], keys: Bool) -> Int {
        if let s = saved { return Step(rawValue: s) == nil ? -1 : s }
        return keys || settings.contains { !$0.hasPrefix("Apple") } ? -1 : 0
    }

    /// Before anything writes a setting
    static func decide() {
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
        saved = firstStep(saved: saved, settings: Array(domain.keys), keys: CGPreflightListenEventAccess())
    }

    private static var saved: Int? {
        get { store.object(forKey: key) as? Int }
        set { store.set(newValue, forKey: key) }
    }

    /// On screen, or about to be. Meanwhile the app asks for nothing by itself
    static var isOn: Bool { (saved ?? -1) >= 0 }

    /// The island may not listen to the player yet: macOS would ask, and nobody has clicked
    static var quiet: Bool { isOn && !soundAsked && soundAccess != 0 }
    private static var soundAsked = false

    /// The island looks for the players at once and macOS asks about them: not over the first page
    static func afterHello(_ start: @escaping () -> Void) {
        if saved == Step.hello.rawValue { waiting = start } else { start() }
    }

    static func showIfNew() {
        if isOn { open(Step(rawValue: saved ?? 0) ?? .hello) }
    }

    /// From the settings, at any time
    static func show() {
        if let w = current { w.front() } else { open(.hello) }
    }

    private static func open(_ step: Step) {
        let w = Welcome()
        current = w
        w.makeWindow()
        w.go(step)
        w.front()
    }

    // MARK: State

    @Published var step = Step.hello
    @Published var guide = false                 // the second page of the Spotify step
    @Published var forward = true
    @Published var granted: Set<Access> = []
    @Published var soundHint = false
    @Published var clientID = ""
    @Published var loggedIn = false
    @Published var loginAsked = false
    @Published var loginError: String?
    @Published var copied = false
    @Published var secret = ""
    @Published var brainStatus = ""
    @Published var brainOn = false
    @Published var startup = false
    @Published private var language = 0          // redraws every page

    private(set) var window: NSWindow?
    private var timer: Timer?
    private var asked: Set<Access> = []
    private var probe: Spectrum?

    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func makeWindow() {
        let w = WelcomeWindow(contentRect: NSRect(origin: .zero, size: WelcomeView.size),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Aitore"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(red: 0.027, green: 0.024, blue: 0.043, alpha: 1)
        w.toolbar = NSToolbar()                  // empty: moves the window's buttons away from the corner
        w.toolbarStyle = .unified
        w.titlebarSeparatorStyle = .none
        w.contentView = WholeWindow(rootView: WelcomeView(w: self))
        w.setContentSize(WelcomeView.size)
        w.delegate = self
        w.onReturn = { [weak self] in self?.enter() }
        w.onEscape = { [weak self] in self?.skip() }
        w.center()
        window = w
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: SettingsWindow.languageChanged, object: nil)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Without a Dock icon nothing else would bring the window up
    private func front() {
        NSApp.activate(ignoringOtherApps: true)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    @objc private func languageChanged() { language += 1; brainStatus = "" }

    // MARK: Moving on

    func go(_ s: Step, guide g: Bool = false) {
        forward = (s.rawValue, g ? 1 : 0) >= (step.rawValue, guide ? 1 : 0)
        Self.saved = s.rawValue
        prepare(s)
        withAnimation(Self.still ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.88)) { step = s; guide = g }
        if s != .hello { Self.release() }
        check()
    }

    private static func release() { let start = waiting; waiting = nil; start?() }

    func next() {
        if step == .spotify, !guide, !loggedIn { go(.spotify, guide: true) } else { skip() }
    }

    func skip() {
        if let s = Step(rawValue: step.rawValue + 1) { go(s) } else { finish() }
    }

    /// The Return key: first what is typed in, then the next step
    func enter() {
        if step == .spotify, guide, !loggedIn, !clientID.isEmpty { login() }
        else if step == .brain, !secret.isEmpty { saveSecret(secret) }
        else { next() }
    }

    func finish() {
        // The switch on the last page was the question
        if step == .done { Self.store.set(true, forKey: "askedStartup") }
        Self.saved = -1
        timer?.invalidate(); timer = nil
        probe?.stop(); probe = nil
        NotificationCenter.default.removeObserver(self)
        window?.orderOut(nil)
        Self.current = nil
        Self.release()
        island?.model.update()           // may listen to the player now
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { finish(); return false }

    /// Read only when the page is opened: the Keychain may ask for a password
    private func prepare(_ s: Step) {
        switch s {
        case .spotify:
            if clientID.isEmpty { clientID = SpotifyAPI.shared.clientID }
            loggedIn = SpotifyAPI.shared.isLoggedIn
        case .brain:
            brainOn = ClaudeBrain.shared.isOn
            brainStatus = ""
        case .done: startup = Startup.isOn
        default: break
        }
    }

    // MARK: Permissions

    /// 0 allowed, 1 refused, 2 not asked yet. There is no public way to know this about the system's sound
    private static let soundPreflight: (@convention(c) (CFString, CFDictionary?) -> Int32)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY),
              let f = dlsym(lib, "TCCAccessPreflight") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) (CFString, CFDictionary?) -> Int32).self)
    }()
    private static var soundAccess: Int32 { soundPreflight?("kTCCServiceAudioCapture" as CFString, nil) ?? 2 }

    /// Once a second: access is given in dialogs and in the system's settings
    private func check() {
        switch step {
        case .access:
            var g = granted.intersection([.music])
            if tapRef != nil || CGPreflightListenEventAccess() { g.insert(.keys) }
            if SFSpeechRecognizer.authorizationStatus() == .authorized, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { g.insert(.voice) }
            if Self.soundAccess == 0 || island?.model.realSpectrum == true { g.insert(.sound); soundHint = false; probe?.stop(); probe = nil }
            let heard = g.contains(.sound) && !granted.contains(.sound)
            if g != granted { withAnimation(.easeOut(duration: 0.2)) { granted = g } }
            if heard { island?.model.update() }
            if !g.contains(.music) { checkMusic() }
        case .spotify where guide:
            let api = SpotifyAPI.shared
            if loginAsked, loginError != api.lastError { loginError = api.lastError }
            if api.isLoggedIn != loggedIn {
                withAnimation(.easeOut(duration: 0.2)) { loggedIn = api.isLoggedIn }
                if loggedIn, loginAsked { front() }         // back from the browser
            }
        default: break
        }
    }

    /// Whether macOS already lets us control an open player; never asks, but may take a moment
    private func checkMusic() {
        let open = [PlayerSource.spotify, .music].filter { $0.app != nil }.map { $0.bundleID }
        guard !open.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ok = open.contains { id in
                let d = NSAppleEventDescriptor(bundleIdentifier: id)
                return AEDeterminePermissionToAutomateTarget(d.aeDesc, typeWildCard, typeWildCard, false) == noErr
            }
            if ok { DispatchQueue.main.async { self?.granted.insert(.music) } }
        }
    }

    func allow(_ a: Access) {
        let again = !asked.insert(a).inserted
        switch a {
        case .keys:
            // macOS shows its question once; the app starts anew when the access is there (AppDelegate)
            if !CGRequestListenEventAccess(), again { Self.openPrivacy("ListenEvent") }
        case .voice:
            let speech = SFSpeechRecognizer.authorizationStatus(), mic = AVCaptureDevice.authorizationStatus(for: .audio)
            if speech == .denied || speech == .restricted { Self.openPrivacy("SpeechRecognition"); return }
            if mic == .denied || mic == .restricted { Self.openPrivacy("Microphone"); return }
            SFSpeechRecognizer.requestAuthorization { auth in
                if auth == .authorized { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
            }
        case .sound:
            Self.soundAsked = true
            if Self.soundAccess == 1 { Self.openPrivacy("AudioCapture"); return }
            // macOS asks when the listening begins, and there has to be a player to listen to
            soundHint = false
            probe?.stop()
            let p = Spectrum()
            p.onFail = { [weak self] in self?.soundHint = true }
            p.start(PlayerSource.spotify.audioBundles + PlayerSource.music.audioBundles + (island?.model.spotify.source.audioBundles ?? []))
            probe = p
        case .music: break
        }
    }

    private static func openPrivacy(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(u) }
    }

    // MARK: Spotify, the assistant, the login item

    func openPage(_ address: String) { if let u = URL(string: address) { NSWorkspace.shared.open(u) } }

    func copyRedirect() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(SpotifyAPI.redirectURI, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.copied = false }
    }

    func login() {
        let api = SpotifyAPI.shared
        api.clientID = clientID
        clientID = api.clientID
        loginAsked = true
        api.login()
        loginError = api.lastError
    }

    func pasteSecret() { saveSecret(NSPasteboard.general.string(forType: .string) ?? "") }

    func saveSecret(_ text: String) {
        secret = ""
        guard ClaudeBrain.cleanKey(text) != nil else {
            brainStatus = tr("Это не ключ: он начинается с sk-or- или sk-ant-. Скопируйте его целиком")
            return
        }
        ClaudeBrain.shared.apiKey = text
        brainStatus = ""
        brainOn = ClaudeBrain.shared.isOn
    }

    func setStartup(_ on: Bool) {
        Startup.set(on)
        startup = Startup.isOn
    }

    func choose(_ l: Language) {
        Language.chosen = l
        NotificationCenter.default.post(name: SettingsWindow.languageChanged, object: nil)
    }
}

/// The pages go under the title bar; without this the window would grow by its height
private final class WholeWindow: NSHostingView<WelcomeView> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }
}

/// Return and Escape work wherever the focus is
private final class WelcomeWindow: NSWindow {
    var onReturn: (() -> Void)?, onEscape: (() -> Void)?

    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
           let act = [36: onReturn, 76: onReturn, 53: onEscape][Int(e.keyCode)] {
            if !e.isARepeat { act?() }           // a key held down must not run through all steps
            return
        }
        super.sendEvent(e)
    }
}

// MARK: - Look

private enum Glow {
    static let orange = Color(red: 1, green: 0.70, blue: 0.49), pink = Color(red: 1, green: 0.49, blue: 0.58)
    static let violet = Color(red: 0.78, green: 0.48, blue: 0.94), blue = Color(red: 0.50, green: 0.64, blue: 1)
    static let text = Color(red: 0.76, green: 0.74, blue: 0.81), ink = Color(red: 0.09, green: 0.04, blue: 0.09)
    static let back = Color(red: 0.027, green: 0.024, blue: 0.043), card = Color(red: 0.09, green: 0.078, blue: 0.122)
    static let green = Color(red: 0.36, green: 0.85, blue: 0.55), player = Color(red: 0.96, green: 0.52, blue: 0.33)
    /// Across the whole window
    static let line = LinearGradient(stops: [.init(color: orange, location: 0.1), .init(color: pink, location: 0.35),
                                             .init(color: violet, location: 0.62), .init(color: blue, location: 0.9)], startPoint: .leading, endPoint: .trailing)
    static let button = LinearGradient(stops: [.init(color: orange, location: 0), .init(color: pink, location: 0.55), .init(color: violet, location: 1)],
                                       startPoint: .leading, endPoint: .trailing)

    /// A soft spot of light, cheaper than a blur
    static func spot(_ c: Color, _ o: Double, _ w: CGFloat, _ h: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        let stops = (0...10).map { i -> Gradient.Stop in
            let t = Double(i) / 10
            return .init(color: c.opacity(o * pow(cos(t * .pi / 2), 2)), location: CGFloat(t))
        }
        return Circle().fill(RadialGradient(stops: stops, center: .center, startRadius: 0, endRadius: 100))
            .frame(width: 200, height: 200).scaleEffect(x: w / 200, y: h / 200).position(x: x, y: y)
    }
}

private struct MainButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 14, weight: .semibold)).foregroundColor(Glow.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 20).frame(height: 34)
            .background(Glow.button).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .brightness(c.isPressed ? -0.1 : 0)
    }
}

private struct SoftButton: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).foregroundColor(.white.opacity(on ? 1 : 0.4)).lineLimit(1).fixedSize()
            .padding(.horizontal, 14).frame(height: 28)
            .background(Color.white.opacity(c.isPressed ? 0.24 : 0.14)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct QuietButton: ButtonStyle {
    var size: CGFloat
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: size)).foregroundColor(Glow.text.opacity(c.isPressed ? 0.6 : 1)).lineLimit(1).fixedSize()
            .padding(6).contentShape(Rectangle())
    }
}

private extension View {
    func field(_ width: CGFloat) -> some View {
        textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 10).frame(width: width, height: 28)
            .background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
    }
    func panel(_ r: CGFloat = 14) -> some View {
        background(Glow.card).clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(Color.white.opacity(0.11)))
    }
    func sub(_ size: CGFloat) -> some View { font(.system(size: size)).foregroundColor(Glow.text) }
}

private extension Text {
    func title(_ size: CGFloat, _ tracking: CGFloat = 0) -> some View {
        font(.system(size: size, weight: .bold)).tracking(tracking).foregroundColor(.white).lineLimit(1)
    }
}

// MARK: - The window

struct WelcomeView: View {
    static let size = CGSize(width: 760, height: 520)
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .top) {
            Glow.back
            light
            ZStack(alignment: .top) { page }
                .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
                .id(w.step.rawValue * 2 + (w.guide ? 1 : 0))
                .transition(change)
            frameButtons
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    private var change: AnyTransition {
        if Welcome.still { return .opacity }
        let d: CGFloat = w.forward ? 1 : -1
        return .asymmetric(insertion: .offset(x: 60 * d).combined(with: .opacity), removal: .offset(x: -60 * d).combined(with: .opacity))
    }

    @ViewBuilder private var page: some View {
        switch w.step {
        case .hello: HelloPage(w: w)
        case .island: IslandPage(w: w)
        case .karaoke: KaraokePage()
        case .access: AccessPage(w: w)
        case .spotify: if w.guide { GuidePage(w: w) } else { PassPage(w: w) }
        case .brain: BrainPage(w: w)
        case .done: DonePage(w: w)
        }
    }

    /// The light moves with the pages
    private var light: some View {
        let big = w.step == .hello, y: CGFloat = big ? 170 : w.step == .island ? 155 : 140, far: CGFloat = big ? 175 : 100
        return ZStack {
            Glow.spot(Color(red: 1, green: 0.42, blue: 0.48), big ? 0.44 : 0.26, big ? 640 : 480, big ? 560 : 380, x: 380 - far - (big ? 0 : 20), y: y)
            Glow.spot(Color(red: 0.48, green: 0.33, blue: 0.91), big ? 0.58 : 0.40, big ? 640 : 500, big ? 560 : 380, x: 380 + far, y: y)
        }
    }

    private var frameButtons: some View {
        ZStack {
            if w.step != .done {
                Button(tr("Пропустить всё")) { w.finish() }.buttonStyle(QuietButton(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 12).padding(.trailing, 16)
            }
            HStack(spacing: 7) {
                ForEach(Welcome.Step.allCases, id: \.rawValue) { s in
                    Button { w.go(s) } label: {
                        Capsule().fill(Color.white.opacity(s == w.step ? 1 : 0.27)).frame(width: s == w.step ? 20 : 6, height: 6)
                            .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Шаг %@", "\(s.rawValue + 1)"))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 28)
            HStack {
                if w.step != .hello, w.step != .done { Button(tr("Пропустить")) { w.skip() }.buttonStyle(QuietButton(size: 14)) }
                Spacer()
                Button(mainTitle) { w.next() }.buttonStyle(MainButton())
            }
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 22).padding(.trailing, 26).padding(.bottom, 22)
        }
    }

    private var mainTitle: String {
        if w.step == .done { return tr("Начать") }
        return w.step == .spotify && !w.guide && !w.loggedIn ? tr("Продолжить") : tr("Дальше")
    }
}

// MARK: 1. Hello

private struct HelloPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .top) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: Welcome.still)) { t in
                Canvas { c, size in Self.bars(&c, size, Welcome.still ? 0 : t.date.timeIntervalSinceReferenceDate) }
            }
            .frame(height: 340)
            .accessibilityHidden(true)
            AppIcon(size: 156).padding(.top, 92)
            Text(tr("Здравствуйте, это Aitore")).title(40, -0.8).padding(.top, 270)
            Text(tr("Музыка у выреза вашего Mac")).sub(17).padding(.top, 327)
            HStack(spacing: 0) {
                language(.russian, on: !Language.isEnglish)
                language(.english, on: Language.isEnglish)
            }
            .padding(3).background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.top, 376)
        }
    }

    private func language(_ l: Language, on: Bool) -> some View {
        Button { w.choose(l) } label: {
            Text(l.title).font(.system(size: 13, weight: .medium)).foregroundColor(.white).frame(width: 90, height: 27)
                .background(Color.white.opacity(on ? 0.17 : 0)).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static func bars(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let g = Gradient(stops: [.init(color: Glow.orange, location: 0.1), .init(color: Glow.pink, location: 0.35),
                                 .init(color: Glow.violet, location: 0.62), .init(color: Glow.blue, location: 0.9)])
        let fill = GraphicsContext.Shading.linearGradient(g, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
        for i in 0..<39 {
            let k = Double(i), d = abs(k - 19) / 19
            let beat = 1 + 0.13 * sin(time * 2.3 + k * 0.9) + 0.09 * sin(time * 3.7 - k * 0.5)
            let h = 24 + 190 * pow(1 - d, 1.4) * (0.55 + 0.45 * abs(sin(k * 1.7))) * beat
            let tall = min(h, 208)               // not into the title
            c.opacity = 0.28 + 1.2 * d * (1 - d)
            c.fill(Path(roundedRect: CGRect(x: k * 20 - 5, y: 170 - tall / 2, width: 9, height: tall), cornerRadius: 4.5), with: fill)
        }
    }
}

private struct AppIcon: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage).resizable().interpolation(.high)
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// MARK: 2. The island

private struct IslandPage: View {
    @ObservedObject var w: Welcome
    @State private var drawn = Welcome.still

    /// Where the arrows begin and end
    struct Spots: PreferenceKey {
        static var defaultValue: [String: Anchor<CGRect>] = [:]
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
    }
    private static let names = ["like", "lyrics", "voice", "mode"]

    var body: some View {
        ZStack(alignment: .top) {
            player
            HStack(spacing: 14) {
                card("like", tr("Лайк"), Glow.pink) { Image(systemName: "heart.fill").font(.system(size: 34)).foregroundColor(Glow.pink) }
                card("lyrics", tr("Текст песни"), nil) { lyrics }
                card("voice", tr("Микрофон"), Glow.violet) {
                    Text(tr("«Включи\nдругой трек»")).font(.system(size: 13)).lineSpacing(2).foregroundColor(.white)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(Color.white.opacity(0.13)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                card("mode", tr("Перемешать, повтор"), Glow.blue) {
                    HStack(spacing: 18) {
                        Image(systemName: "shuffle").foregroundColor(Color(red: 0.73, green: 0.64, blue: 1))
                        Image(systemName: "repeat").foregroundColor(Color(red: 0.56, green: 0.69, blue: 1))
                    }
                    .font(.system(size: 24, weight: .medium))
                }
            }
            .padding(.top, 262)
            Text(tr("Наведите мышь на вырез, и откроется плеер")).font(.system(size: 19, weight: .semibold)).foregroundColor(.white).padding(.top, 411)
        }
        .frame(width: WelcomeView.size.width, height: WelcomeView.size.height, alignment: .top)
        .overlayPreferenceValue(Spots.self) { spots in
            GeometryReader { g in
                ForEach(Self.names, id: \.self) { n in
                    if let a = spots[n], let b = spots[n + ".card"] {
                        Pointer(from: g[a], to: g[b]).trim(from: 0, to: drawn ? 1 : 0)
                            .stroke(Glow.line, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .shadow(color: Glow.pink.opacity(0.75), radius: 5)
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.8).delay(0.2)) { drawn = true } }
    }

    /// A ring around the button, a line to the card and the tip
    private struct Pointer: Shape {
        let from: CGRect, to: CGRect
        func path(in r: CGRect) -> Path {
            let top = CGPoint(x: from.midX, y: from.maxY + 1), end = CGPoint(x: to.midX, y: to.minY - 3)
            var p = Path(roundedRect: from, cornerRadius: from.height / 2)
            p.move(to: top)
            p.addCurve(to: end, control1: CGPoint(x: top.x, y: top.y + 52), control2: CGPoint(x: end.x, y: end.y - 49))
            p.move(to: CGPoint(x: end.x - 5, y: end.y - 6))
            p.addLine(to: CGPoint(x: end.x, y: end.y + 1))
            p.addLine(to: CGPoint(x: end.x + 5, y: end.y - 6))
            return p
        }
    }

    private func card<V: View>(_ name: String, _ title: String, _ light: Color?, @ViewBuilder _ picture: () -> V) -> some View {
        VStack(spacing: 0) {
            ZStack {
                if let l = light { RadialGradient(colors: [l.opacity(0.33), l.opacity(0)], center: .center, startRadius: 0, endRadius: 62) }
                picture()
            }
            .frame(width: 160, height: 83).clipped()
            Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).frame(height: 45)
        }
        .panel()
        .anchorPreference(key: Spots.self, value: .bounds) { [name + ".card": $0] }
    }

    private var lyrics: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tr("Эту строку сейчас поют")).foregroundColor(.white).shadow(color: Glow.orange.opacity(0.9), radius: 5)
            Text(tr("Эта будет следующей")).foregroundColor(.white.opacity(0.5))
            Text(tr("И ещё одна за ней")).foregroundColor(.white.opacity(0.5))
        }
        .font(.system(size: 11.5, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
        .padding(.horizontal, 8).frame(width: 160, height: 83, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.42, green: 0.27, blue: 0.27), Color(red: 0.13, green: 0.10, blue: 0.15)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    // The island as it looks open, with a song that does not exist
    private var player: some View {
        let c = Glow.player, dim = Color(red: 0.45, green: 0.24, blue: 0.15)
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                SampleCover(size: 58).shadow(color: c.opacity(0.45), radius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Название песни")).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    Text("Aitore").font(.system(size: 13.5)).foregroundColor(.gray)
                }
                Spacer()
                SampleBars(height: 18, width: 3.5)
            }
            .padding(.top, 34)
            ZStack(alignment: .leading) {
                Capsule().fill(c.opacity(0.22))
                Capsule().fill(c).frame(width: 185)
            }
            .frame(height: 4).padding(.top, 14)
            HStack { Text("1:05"); Spacer(); Text("-1:25") }
                .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundColor(.gray).padding(.top, 7)
            ZStack {
                HStack(spacing: 6) {
                    Image(systemName: "heart").foregroundColor(dim).spot("like")
                    Text("TT").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundColor(c).spot("lyrics")
                    Image(systemName: "mic").foregroundColor(dim).spot("voice")
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "shuffle").foregroundColor(dim).frame(width: 32)
                        dim.mask(Image(systemName: "repeat")).frame(width: 32)      // tinted as a symbol it came out white
                    }
                    .frame(height: 32)
                    .anchorPreference(key: Spots.self, value: .bounds) { ["mode": $0] }
                }
                .font(.system(size: 15))
                HStack(spacing: 30) {
                    Image(systemName: "backward.fill").font(.system(size: 18))
                    Image(systemName: "play.fill").font(.system(size: 22))
                    Image(systemName: "forward.fill").font(.system(size: 18))
                }
                .foregroundColor(c)
            }
            .padding(.top, 13)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 23).frame(width: 470, height: 199)
        .background(Color.black)
        .overlay(alignment: .top) { Circle().fill(Color(white: 0.13)).frame(width: 9, height: 9).padding(.top, 14) }
        .clipShape(IslandShape(radius: 32))
        .overlay(IslandShape(radius: 32).stroke(Color.white.opacity(0.18), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

private extension View {
    func spot(_ name: String) -> some View {
        frame(width: 32, height: 32).anchorPreference(key: IslandPage.Spots.self, value: .bounds) { [name: $0] }
    }
}

private struct SampleCover: View {
    let size: CGFloat
    var body: some View {
        Canvas { c, s in
            let k = s.width / 58
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.65, blue: 0.29), Color(red: 0.95, green: 0.38, blue: 0.45)]),
                                                                              startPoint: CGPoint(x: s.width, y: 0), endPoint: CGPoint(x: 0, y: s.height)))
            c.fill(Path(ellipseIn: CGRect(x: 31 * k, y: 9 * k, width: 17 * k, height: 17 * k)), with: .color(Color(red: 1, green: 0.89, blue: 0.55)))
            for (y, phase, color) in [(39.0, 0.0, Color(red: 0.58, green: 0.27, blue: 0.47)), (46, 2.4, Color(red: 0.28, green: 0.19, blue: 0.51))] {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: s.height))
                for x in stride(from: 0.0, through: 58, by: 2) { p.addLine(to: CGPoint(x: x * k, y: (y - 3.5 * sin(x / 7 + phase)) * k)) }
                p.addLine(to: CGPoint(x: s.width, y: s.height))
                c.fill(p, with: .color(color))
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

private struct SampleBars: View {
    let height: CGFloat, width: CGFloat
    var body: some View {
        HStack(spacing: width * 0.8) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill([Glow.orange, Glow.pink, Color(red: 0.91, green: 0.49, blue: 0.75), Glow.violet, Glow.blue][i])
                    .frame(width: width, height: height * [0.45, 0.8, 1, 0.7, 0.4][i])
            }
        }
        .frame(height: height)
    }
}

// MARK: 3. Permissions

private struct KaraokePage: View {
    private enum Look: CaseIterable {
        case plain, newYear, rain
        var title: String { self == .plain ? tr("Без темы") : self == .newYear ? tr("Новый год") : tr("Дождь") }
        var theme: LyricsTheme {
            var t = self == .newYear ? LyricsTheme.newYear : LyricsTheme()
            t.decorations.removeAll { $0.emoji == "🎁" }        // would lie on the last line
            if self == .rain {
                t.particles = ["💧"]; t.layer = .below; t.amount = 55; t.speed = 75; t.size = 11
                t.textColor = "#CFE0FF"; t.glowColor = "#4F86FF"
            }
            return t
        }
        var back: [Color] {
            switch self {
            case .plain: return [Color(red: 0.45, green: 0.26, blue: 0.27), Color(red: 0.12, green: 0.09, blue: 0.15)]
            case .newYear: return [Color(red: 0.16, green: 0.26, blue: 0.45), Color(red: 0.07, green: 0.08, blue: 0.17)]
            case .rain: return [Color(red: 0.14, green: 0.21, blue: 0.33), Color(red: 0.05, green: 0.06, blue: 0.11)]
            }
        }
    }
    @State private var look = Look.newYear
    @StateObject private var sample = Lyrics.sample()

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("Караоке в вашем стиле")).title(30).padding(.top, 50)
            Text(tr("Темы украшают текст песен")).sub(15).padding(.top, 6)
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 12) {
                    preview
                    HStack(spacing: 0) { ForEach(Look.allCases, id: \.self) { choice($0) } }
                        .padding(3).background(Color.white.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(spacing: 9) {
                    row("textformat", tr("Откройте текст"), tr("Кнопка TT на островке"), Glow.orange)
                    row("sparkles", tr("Тема включится сама"), tr("Новогодняя ждёт песен про Новый год"), Glow.pink)
                    row("wand.and.stars", tr("Придумайте свою"), tr("Опишите её словами, нужен ключ ИИ"), Glow.violet)
                    row("slider.horizontal.3", tr("Меняйте вручную"), tr("Снег, шапки, цвета и количество"), Glow.blue)
                }
            }
            .padding(.top, 22)
            Text(tr("Всё это в настройках: «Темы караоке» и «Текст песни»")).sub(13).padding(.top, 14)
        }
    }

    private var preview: some View {
        let t = look.theme, white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let rgb = { (hex: String) in LyricsTheme.color(hex).map { Palette.rgb(NSColor($0)) } }
        return ZStack {
            LinearGradient(colors: look.back, startPoint: .topLeading, endPoint: .bottomTrailing)
            if !t.particles.isEmpty, t.layer == .below { ParticlesView(theme: t, running: true) }
            DecorationsView(theme: t)
            LinesView(lines: sample.lines, current: sample.current, style: LineStyle(
                theme: t, fontSize: 19, centered: false, synced: true, colors: [rgb(t.textColor) ?? white], current: nil,
                past: 0.4, next: 0.55, glow: 0.5, glowColor: rgb(t.glowColor), edge: 0)) { _ in }
            if t.groundSnow > 0 { GroundSnow(amount: t.groundSnow).fill(SnowColor.fill) }
            if !t.particles.isEmpty, t.layer == .above { ParticlesView(theme: t, running: true) }
        }
        .id(look)
        .frame(width: 330, height: 226)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func choice(_ l: Look) -> some View {
        Button { withAnimation(.easeOut(duration: 0.25)) { look = l } } label: {
            Text(l.title).font(.system(size: 13, weight: .medium)).foregroundColor(.white).lineLimit(1).frame(width: 108, height: 27)
                .background(Color.white.opacity(l == look ? 0.17 : 0)).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(l == look ? .isSelected : [])
    }

    private func row(_ symbol: String, _ name: String, _ what: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundColor(color)
                .frame(width: 36, height: 36).background(color.opacity(0.17)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                Text(what).sub(12).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).frame(width: 312, height: 60).panel()
    }
}

private struct AccessPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("Что разрешить")).title(30).padding(.top, 50)
            Text(tr("Решать вам. Это можно сделать и позже")).sub(15).padding(.top, 6)
            VStack(spacing: 9) {
                row(.keys, "keyboard.fill", tr("Клавиатура"), w.granted.contains(.keys) ? tr("Вибрация при нажатии клавиш") : tr("Вибрация при нажатии клавиш. Aitore перезапустится"), Glow.orange)
                row(.voice, "mic.fill", tr("Микрофон и речь"), tr("Голосовые команды, только по кнопке"), Glow.pink)
                if Spectrum.supported {
                    row(.sound, "waveform", tr("Звук плеера"), w.soundHint ? tr("Откройте Spotify или Музыку и нажмите ещё раз") : tr("Эквалайзер в такт музыке"), Glow.violet)
                }
                row(.music, "play.fill", tr("Spotify и Музыка"), tr("Управление песнями с островка"), Glow.blue)
            }
            .padding(.top, 24)
        }
    }

    private func row(_ a: Welcome.Access, _ symbol: String, _ name: String, _ why: String, _ color: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundColor(color)
                .frame(width: 38, height: 38).background(color.opacity(0.17)).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14.5, weight: .semibold)).foregroundColor(.white)
                Text(why).sub(12.5).lineLimit(1)
            }
            Spacer()
            if w.granted.contains(a) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 21)).foregroundColor(Glow.green)
                    .accessibilityLabel(tr("Разрешено")).transition(.scale(scale: 0.5).combined(with: .opacity))
            } else if a == .music {
                Text(tr("macOS спросит сама")).sub(12.5)
            } else {
                Button(tr("Разрешить")) { w.allow(a) }.buttonStyle(SoftButton())
            }
        }
        .padding(.horizontal, 14).frame(width: 580, height: 62).panel()
    }
}

// MARK: 4. Spotify

private struct PassPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .top) {
            pass.rotationEffect(.degrees(-4)).padding(.top, 76)
            Text(tr("Ваш пропуск в Spotify")).title(32, -0.5).padding(.top, 243)
            Text(tr("Spotify просит об этом небольшие приложения.\nС Client ID Aitore найдёт музыку по вашему голосу."))
                .sub(16).lineSpacing(5).multilineTextAlignment(.center).padding(.top, 294)
            HStack(spacing: 34) {
                if w.loggedIn {
                    Done(text: tr("Вход выполнен"))
                } else {
                    fact("checkmark", tr("Один раз")); fact("clock", tr("Пара минут")); fact("lock.fill", tr("Видите только вы"))
                }
            }
            .padding(.top, 364)
            Text(tr("Островок и караоке работают и без него")).sub(14).padding(.top, 407)
        }
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundColor(Color(red: 1, green: 0.62, blue: 0.56))
            Text(text).foregroundColor(.white)
        }
        .font(.system(size: 15, weight: .medium))
    }

    private var pass: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "key.fill").font(.system(size: 25))
            Spacer()
            Text("Client ID").font(.system(size: 12, weight: .semibold))
            HStack(spacing: 6) { ForEach(0..<12, id: \.self) { _ in Circle().frame(width: 5.5, height: 5.5) } }.padding(.top, 9)
        }
        .foregroundColor(.white).padding(.leading, 20).padding(.top, 17).padding(.bottom, 22)
        .frame(width: 230, height: 134, alignment: .leading)
        .background(LinearGradient(stops: [.init(color: Glow.orange, location: 0), .init(color: Glow.pink, location: 0.4),
                                           .init(color: Color(red: 0.65, green: 0.40, blue: 0.90), location: 0.75),
                                           .init(color: Color(red: 0.37, green: 0.39, blue: 0.85), location: 1)],
                                   startPoint: UnitPoint(x: 0.05, y: 0), endPoint: UnitPoint(x: 0.95, y: 1)))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.33)))
        .shadow(color: .black.opacity(0.5), radius: 22, y: 14)
        .accessibilityHidden(true)
    }
}

private struct Done: View {
    let text: String
    var body: some View {
        HStack(spacing: 7) { Image(systemName: "checkmark.circle.fill"); Text(text) }
            .font(.system(size: 14, weight: .semibold)).foregroundColor(Glow.green)
    }
}

private struct GuidePage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("Как получить Client ID")).title(28).padding(.top, 46)
            VStack(spacing: 7) {
                row(1, tr("Войдите на сайт Spotify")) {
                    Button(tr("Открыть сайт")) { w.openPage("https://developer.spotify.com/dashboard") }.buttonStyle(SoftButton())
                }
                row(2, tr("Нажмите Create app. Имя и описание любые")) { EmptyView() }
                row(3, tr("Добавьте в Redirect URIs")) {
                    Text(SpotifyAPI.redirectURI).font(.system(size: 12, design: .monospaced)).foregroundColor(.white).textSelection(.enabled).fixedSize()
                    Button(w.copied ? tr("Скопировано ✓") : tr("Скопировать")) { w.copyRedirect() }.buttonStyle(SoftButton())
                }
                row(4, tr("Отметьте Web API и нажмите Save")) { EmptyView() }
                row(5, tr("Вставьте Client ID")) {
                    TextField("Client ID", text: $w.clientID).field(290)
                    Button(tr("Войти")) { w.login() }.buttonStyle(SoftButton()).disabled(w.clientID.isEmpty || w.loggedIn)
                }
            }
            .padding(.top, 20)
            Group {
                if w.loggedIn { Done(text: tr("Вход выполнен")) }
                else if let e = w.loginError { Text(tr("Не получилось: %@", e)).font(.system(size: 13, weight: .medium)).foregroundColor(Glow.pink) }
                else if w.loginAsked { Text(tr("Подтвердите вход в браузере")).font(.system(size: 13, weight: .medium)).foregroundColor(.white) }
                else { Text(" ") }
            }
            .lineLimit(1).frame(width: 640, height: 20).padding(.top, 13)
            Text(tr("Spotify требует, чтобы у владельца приложения был Premium")).sub(12).padding(.top, 5)
        }
    }

    private func row<V: View>(_ n: Int, _ text: String, @ViewBuilder _ control: () -> V) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundColor(Glow.ink)
                .frame(width: 24, height: 24).background(Glow.button).clipShape(Circle()).padding(.trailing, 4)
            Text(text).font(.system(size: 14, weight: .medium)).foregroundColor(.white).lineLimit(1)
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 14).frame(width: 640, height: 48).panel(12)
    }
}

// MARK: 5. The smart assistant

private struct BrainPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 12) {
                bubble(tr("Поставь что-нибудь бодрое"), .white, AnyView(Color.white.opacity(0.13))).frame(width: 330, alignment: .trailing)
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").font(.system(size: 22, weight: .medium)).foregroundColor(Glow.orange)
                    bubble(tr("Включаю!"), Glow.ink, AnyView(Glow.button))
                }
                .frame(width: 330, alignment: .leading)
            }
            .padding(.top, 104).accessibilityHidden(true)
            Text(tr("Умный помощник")).title(32, -0.5).padding(.top, 229)
            Text(tr("С ключом Aitore понимает просьбы своими словами.\nКлюч OpenRouter бесплатный, и он не обязателен."))
                .sub(16).lineSpacing(5).multilineTextAlignment(.center).padding(.top, 280)
            HStack(spacing: 8) {
                SecureField(w.brainOn ? tr("Ключ сохранён") : tr("sk-or-… или sk-ant-…"), text: $w.secret).field(270)
                Button(w.secret.isEmpty ? tr("Вставить") : tr("Сохранить")) { w.secret.isEmpty ? w.pasteSecret() : w.saveSecret(w.secret) }.buttonStyle(SoftButton())
                Button(tr("Получить ключ")) { w.openPage("https://openrouter.ai/keys") }.buttonStyle(SoftButton())
            }
            .padding(.top, 352)
            Group {
                if !w.brainStatus.isEmpty { Text(w.brainStatus).font(.system(size: 13, weight: .medium)).foregroundColor(Glow.pink) }
                else if w.brainOn { Done(text: tr("Помощник включён")) }
                else { Text(tr("Ключ хранится в связке ключей macOS")).sub(13) }
            }
            .padding(.top, 397)
        }
    }

    private func bubble(_ text: String, _ color: Color, _ back: AnyView) -> some View {
        Text(text).font(.system(size: 15, weight: .medium)).foregroundColor(color).padding(.horizontal, 16).padding(.vertical, 10)
            .background(back).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

// MARK: 6. Done

private struct DonePage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .top) {
            HStack {
                SampleCover(size: 24)
                Spacer()
                SampleBars(height: 18, width: 3)
            }
            .padding(.horizontal, 12).frame(width: 270, height: 38).background(Color.black)
            .clipShape(IslandShape(radius: 13))
            .overlay(IslandShape(radius: 13).stroke(Glow.line, lineWidth: 1.5)).shadow(color: Glow.pink.opacity(0.7), radius: 9)
            .accessibilityHidden(true)
            Pointing().padding(.top, 54)
            Text(tr("Готово")).title(40, -0.8).padding(.top, 196)
            Text(tr("Попробуйте сами: наведите мышь на вырез")).font(.system(size: 18, weight: .medium)).foregroundColor(.white).padding(.top, 254)
            Text(tr("Островок появляется, когда играет музыка")).sub(14).padding(.top, 284)
            if Startup.supported {
                HStack {
                    Text(tr("Открывать при входе в систему")).font(.system(size: 14.5, weight: .medium)).foregroundColor(.white)
                    Spacer()
                    Toggle("", isOn: Binding(get: { w.startup }, set: { w.setStartup($0) })).toggleStyle(.switch).labelsHidden().tint(Glow.pink)
                        .accessibilityLabel(tr("Открывать при входе в систему"))
                }
                .padding(.horizontal, 18).frame(width: 360, height: 52).panel().padding(.top, 344)
            }
        }
    }

    /// The mouse on its way to the island
    private struct Pointing: View {
        @State private var up = false
        var body: some View {
            VStack(spacing: 10) {
                Path { p in
                    p.move(to: CGPoint(x: 10, y: 56)); p.addLine(to: CGPoint(x: 10, y: 3))
                    p.move(to: CGPoint(x: 3, y: 11)); p.addLine(to: CGPoint(x: 10, y: 3)); p.addLine(to: CGPoint(x: 17, y: 11))
                }
                .stroke(LinearGradient(colors: [Glow.pink, Glow.violet], startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                .frame(width: 20, height: 58).shadow(color: Glow.pink.opacity(0.75), radius: 5)
                Image(systemName: "cursorarrow").font(.system(size: 34, weight: .medium)).foregroundColor(.white).shadow(color: Glow.violet, radius: 10)
            }
            .offset(y: up ? -5 : 3)
            .onAppear { if !Welcome.still { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { up = true } } }
            .accessibilityHidden(true)
        }
    }
}
