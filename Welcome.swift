import Cocoa
import SwiftUI
import Combine
import Speech
import AVFoundation

// MARK: - The first launch
//
// Eight short steps, each can be skipped: hello, what the app does, the island, the lyrics and their themes, permissions, Spotify, the smart assistant, done.
// Shown once to everybody, new or updated, later from the settings. Always dark. Nothing is asked of macOS without a
// click. Access to the keyboard makes the app start anew, so the step is stored and the welcome goes on there.

final class Welcome: NSObject, ObservableObject, NSWindowDelegate {
    enum Step: Int, CaseIterable { case hello, features, island, karaoke, access, spotify, brain, done }
    enum Access: CaseIterable { case keys, voice, sound, music }

    // MARK: Whether to show it

    static var store = UserDefaults.standard
    private static let key = "welcome"           // the step it is on; -1: over
    private static var current: Welcome?
    private static var waiting: (() -> Void)?

    /// The step to begin with, or -1 when it has been seen
    static func firstStep(saved: Int?) -> Int {
        guard let s = saved else { return 0 }
        return Step(rawValue: s) == nil ? -1 : s
    }

    /// A new user has no settings at all and has not let the app see the keyboard;
    /// after an update there is at least the mark that the updater left
    static func isNew(settings: [String], keys: Bool) -> Bool { !keys && !settings.contains { !$0.hasPrefix("Apple") } }
    private static var new = false

    /// Before anything writes a setting
    static func decide() {
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) } ?? [:]
        // Begun by a new user and going on after the restart: still new
        new = isNew(settings: domain.keys.filter { $0 != key }, keys: CGPreflightListenEventAccess()) || store.bool(forKey: "welcomeNew") && saved != -1
        if new { store.set(true, forKey: "welcomeNew") }
        saved = firstStep(saved: saved)
    }

    private static var saved: Int? {
        get { store.object(forKey: key) as? Int }
        set { store.set(newValue, forKey: key) }
    }

    /// On screen, or about to be. Meanwhile the app asks for nothing by itself
    static var isOn: Bool { (saved ?? -1) >= 0 }

    /// The island may not listen to the player yet: macOS would ask, and nobody has clicked
    static var quiet: Bool { new && isOn && !soundAsked && soundAccess != 0 }
    private static var soundAsked = false

    /// The island looks for the players at once and macOS asks about them: not over the first page
    static func afterHello(_ start: @escaping () -> Void) {
        if new, saved == Step.hello.rawValue { waiting = start } else { start() }
    }

    static func showIfNew() {
        // After an update somebody may be typing elsewhere: the window comes, the keyboard stays where it is
        if isOn { open(Step(rawValue: saved ?? 0) ?? .hello, quietly: !new) }
    }

    /// From the settings, at any time
    static func show() {
        if let w = current { w.front() } else { open(.hello) }
    }

    private static func open(_ step: Step, quietly: Bool = false) {
        let w = Welcome()
        current = w
        w.makeWindow()
        w.go(step)
        if quietly { w.window?.orderFrontRegardless() } else { w.front() }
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

    func back() {
        if step == .spotify, guide { go(.spotify) } else if let s = Step(rawValue: step.rawValue - 1) { go(s) }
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
        Self.store.removeObject(forKey: "welcomeNew")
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
    static let text = Color(red: 0.76, green: 0.74, blue: 0.81)
    static let back = Color(red: 0.027, green: 0.024, blue: 0.043)
    static let cream = Color(red: 0.95, green: 0.91, blue: 0.85), coral = Color(red: 1, green: 0.60, blue: 0.53)
    static let green = Color(red: 0.36, green: 0.85, blue: 0.55), player = Color(red: 0.96, green: 0.52, blue: 0.33)
    /// Across the whole window
    static let line = LinearGradient(stops: [.init(color: orange, location: 0.1), .init(color: pink, location: 0.35),
                                             .init(color: violet, location: 0.62), .init(color: blue, location: 0.9)], startPoint: .leading, endPoint: .trailing)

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

/// The face of a printed magazine; comes with macOS
private func serif(_ size: CGFloat, italic: Bool = false) -> Font { .custom(italic ? "PTSerif-Italic" : "PTSerif-Regular", fixedSize: size) }

private struct MainButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Face(c: c) }
    private struct Face: View {
        let c: ButtonStyleConfiguration
        @State private var over = false
        var body: some View {
            c.label.font(serif(16)).foregroundColor(Glow.back).lineLimit(1).fixedSize()
                .padding(.horizontal, 21).frame(height: 38).background(Capsule().fill(Glow.cream))
                .shadow(color: Glow.coral.opacity(over ? 0.55 : 0), radius: 14)
                .scaleEffect(c.isPressed ? 0.96 : over && !Welcome.still ? 1.04 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: over).animation(.easeOut(duration: 0.12), value: c.isPressed)
                .onHover { over = $0 }
        }
    }
}

/// Underlined words; under the mouse the line is drawn anew
private struct SoftButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View { Face(c: c) }
    private struct Face: View {
        let c: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var on
        @State private var line: CGFloat = 1
        var body: some View {
            c.label.font(serif(15)).foregroundColor(Glow.cream.opacity(!on ? 0.4 : c.isPressed ? 0.6 : 1)).lineLimit(1).fixedSize()
                .padding(.bottom, 3)
                .overlay(alignment: .bottom) { Rectangle().fill(Glow.coral.opacity(on ? 1 : 0.35)).frame(height: 1).scaleEffect(x: line, anchor: .leading) }
                .padding(.vertical, 5).contentShape(Rectangle())
                .onHover { over in
                    guard over, on, !Welcome.still else { return }
                    line = 0
                    withAnimation(.easeOut(duration: 0.35)) { line = 1 }
                }
        }
    }
}

private struct QuietButton: ButtonStyle {
    var size: CGFloat
    func makeBody(configuration c: Configuration) -> some View { Face(c: c, size: size) }
    private struct Face: View {
        let c: ButtonStyleConfiguration, size: CGFloat
        @State private var over = false
        var body: some View {
            c.label.font(serif(size, italic: true)).foregroundColor(over ? Glow.cream : Glow.text).opacity(c.isPressed ? 0.6 : 1).lineLimit(1).fixedSize()
                .padding(6).contentShape(Rectangle())
                .animation(.easeOut(duration: 0.15), value: over).onHover { over = $0 }
        }
    }
}

/// Comes up into its place, one after another
private struct Rise: ViewModifier {
    let turn: Double
    @State private var here = Welcome.still
    func body(content: Content) -> some View {
        content.opacity(here ? 1 : 0).offset(y: here ? 0 : 16)
            .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.82).delay(0.06 + turn * 0.07)) { here = true } }
    }
}

/// A title whose words appear out of a blur; *these words* are in italics
private struct Headline: View {
    let text: String
    var size: CGFloat = 44
    @State private var here = Welcome.still

    private var words: [(text: String, italic: Bool)] {
        text.components(separatedBy: "*").enumerated().flatMap { n, part in
            part.split(separator: " ").map { (String($0), n % 2 == 1) }
        }
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.23) {
            ForEach(Array(words.enumerated()), id: \.offset) { n, w in
                Text(w.text).font(serif(size, italic: w.italic)).tracking(-size * 0.022).foregroundColor(Glow.cream).fixedSize()
                    .blur(radius: here ? 0 : 9).opacity(here ? 1 : 0).offset(y: here ? 0 : size * 0.35)
                    .animation(Welcome.still ? nil : .easeOut(duration: 0.65).delay(Double(n) * 0.1), value: here)
            }
        }
        .onAppear { here = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.replacingOccurrences(of: "*", with: "")).accessibilityAddTraits(.isHeader)
    }
}

/// Words that write themselves with a pen: every pixel of a letter gets wet when the ink has run to it from the
/// left end of the stroke. Fresh ink glows and dries. A Mac without this face shows the usual title
private struct Handwriting: View {
    let text: String, size: CGFloat
    var delay = 0.45
    @State private var ink: Ink?
    @State private var none = false
    @State private var start = Date()
    @State private var dry = Welcome.still

    private var plain: String { text.replacingOccurrences(of: "*", with: "") }
    var body: some View {
        ZStack {
            if none { Headline(text: text, size: size * 0.8) }
            if let i = ink {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: dry)) { t in
                    let e = dry ? 2 : (t.date.timeIntervalSince(start) - delay) / i.seconds
                    ZStack {
                        if e < 1, let g = i.picture(e, tip: true) { Image(decorative: g, scale: 2).shadow(color: Glow.coral, radius: 9).shadow(color: Glow.coral, radius: 4) }
                        if let g = i.picture(e, tip: false) { Image(decorative: g, scale: 2) }
                    }
                }
                .frame(width: i.size.width, height: i.size.height)
            }
        }
        .frame(height: size * 1.7)
        .onAppear {
            ink = Ink(plain, size: size); none = ink == nil; start = Date()
            if let i = ink { DispatchQueue.main.asyncAfter(deadline: .now() + delay + i.seconds + 0.4) { dry = true } }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(plain).accessibilityAddTraits(.isHeader)
    }

    final class Ink {
        private struct Dot { let at: Int, alpha: Float, time: Float }
        private var dots: [Dot] = []
        private let w: Int, h: Int
        let seconds: Double
        var size: CGSize { CGSize(width: CGFloat(w) / 2, height: CGFloat(h) / 2) }

        init?(_ text: String, size: CGFloat) {
            guard let font = NSFont(name: "SnellRoundhand", size: size * 2) else { return nil }
            let letters = Array(text.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: letters.count)
            guard CTFontGetGlyphsForCharacters(font, letters, &glyphs, letters.count) else { return nil }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white]))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).insetBy(dx: -4, dy: -4).integral
            w = Int(box.width); h = Int(box.height)
            guard w > 8, h > 8, w < 3000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
            c.textPosition = CGPoint(x: -box.minX, y: -box.minY)
            CTLineDraw(line, c)
            let p = data.assumingMemoryBound(to: UInt8.self), n = w * h
            let a = (0..<n).map { p[$0 * 4 + 3] }
            var t = [Float](repeating: -1, count: n), base: Float = 0
            let around = [(1, Float(1)), (-1, 1), (w, 1), (-w, 1), (w + 1, 1.414), (w - 1, 1.414), (-w + 1, 1.414), (-w - 1, 1.414)]     // the edge stays empty
            // Part by part from left to right; inside a part the nearest pixels first
            for x in 1..<w - 1 { for y in 1..<h - 1 where a[y * w + x] > 40 && t[y * w + x] < 0 {
                var far = base, rings = [[y * w + x]], k = 0
                t[y * w + x] = base
                while k < rings.count {
                    var j = 0
                    while j < rings[k].count {
                        let i = rings[k][j]; j += 1
                        if Int((t[i] - base) * 2) < k { continue }
                        far = max(far, t[i])
                        for (d, l) in around where a[i + d] > 40 && (t[i + d] < 0 || t[i] + l < t[i + d] - 0.01) {
                            t[i + d] = t[i] + l
                            let ring = Int((t[i] + l - base) * 2)
                            while rings.count <= ring { rings.append([]) }
                            rings[ring].append(i + d)
                        }
                    }
                    k += 1
                }
                base = far + 4
            } }
            guard base > 0 else { return nil }
            seconds = min(max(Double(base) / 1000, 0.9), 2.7)
            for i in w + 1..<n - w - 1 where a[i] > 0 {
                let time = t[i] >= 0 ? t[i] : around.map { t[i + $0.0] }.filter { $0 >= 0 }.min() ?? 0      // soft edges of the letters
                dots.append(Dot(at: i, alpha: Float(a[i]) / 255, time: time / base))
            }
        }

        /// `e` 0...1 while writing; the tip is only the wettest end
        func picture(_ e: Double, tip: Bool) -> CGImage? {
            guard e > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
            let p = data.assumingMemoryBound(to: UInt8.self)
            let u = min(e, 1), now = Float(e > 1.2 ? 9 : (u * u * (3 - 2 * u)) * 0.35 + u * 0.65 + max(e - 1, 0))
            for d in dots {
                let age = now - d.time
                guard age > 0, !tip || age < 0.014 else { continue }
                let v = min(1, age / 0.004) * d.alpha * (tip ? 1 - age / 0.014 : 1) * 255, wet = max(0, 1 - age / 0.08)
                p[d.at * 4] = UInt8(v * (0.95 + 0.05 * wet)); p[d.at * 4 + 1] = UInt8(v * (0.91 - 0.24 * wet))
                p[d.at * 4 + 2] = UInt8(v * (0.85 - 0.27 * wet)); p[d.at * 4 + 3] = UInt8(v)
            }
            return c.makeImage()
        }
    }
}

/// Words to choose from; the line slides to the chosen one
private struct Choice: View {
    let titles: [String], chosen: Int
    let pick: (Int) -> Void
    @Namespace private var place

    var body: some View {
        HStack(spacing: 20) {
            ForEach(Array(titles.enumerated()), id: \.offset) { n, t in
                Button { pick(n) } label: {
                    Text(t).font(serif(15)).foregroundColor(n == chosen ? Glow.cream : Glow.text).lineLimit(1).fixedSize().padding(.bottom, 3)
                        .overlay(alignment: .bottom) {
                            if n == chosen { Rectangle().fill(Glow.coral).frame(height: 1).matchedGeometryEffect(id: "line", in: place) }
                        }
                        .padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(n == chosen ? .isSelected : [])
            }
        }
        .animation(Welcome.still ? nil : .spring(response: 0.38, dampingFraction: 0.8), value: chosen)
    }
}

/// A numbered line of the list: what, why and maybe a button
private struct Item<V: View>: View {
    let n: Int, name: String
    var why: String?
    var size: CGFloat = 18
    @ViewBuilder let control: () -> V

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("\(n)").font(serif(28, italic: true)).foregroundColor(Glow.coral).frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(serif(size)).foregroundColor(Glow.cream).lineLimit(1)
                if let w = why { Text(w).sub(size - 4).lineLimit(1).minimumScaleFactor(0.85) }
            }
            Spacer(minLength: 8)
            control()
        }
        .modifier(Rise(turn: Double(n) + 1.5))
    }
}

/// Draws itself
private struct Tick: View {
    @State private var drawn = Welcome.still
    var body: some View {
        Path { p in p.move(to: CGPoint(x: 1, y: 8)); p.addLine(to: CGPoint(x: 6, y: 13)); p.addLine(to: CGPoint(x: 16, y: 1)) }
            .trim(from: 0, to: drawn ? 1 : 0).stroke(Glow.green, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .frame(width: 17, height: 14)
            .onAppear { withAnimation(.easeOut(duration: 0.45).delay(0.15)) { drawn = true } }
    }
}

private extension View {
    func field(_ width: CGFloat) -> some View {
        textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 2).frame(width: width, height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.35)).frame(height: 1) }
    }
    func sub(_ size: CGFloat) -> some View { font(serif(size)).foregroundColor(Glow.text) }
}

// MARK: - The window

struct WelcomeView: View {
    static let size = CGSize(width: 760, height: 520)
    @ObservedObject var w: Welcome
    @State private var breath = false

    var body: some View {
        ZStack(alignment: .top) {
            Glow.back
            light.onAppear { if !Welcome.still { withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) { breath = true } } }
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
        return .asymmetric(insertion: .offset(x: 24 * d).combined(with: .opacity), removal: .offset(x: -70 * d).combined(with: .opacity))
    }

    @ViewBuilder private var page: some View {
        switch w.step {
        case .hello: HelloPage(w: w)
        case .features: FeaturesPage()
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
                .offset(x: breath ? 34 : -22, y: breath ? 20 : -10)
            Glow.spot(Color(red: 0.48, green: 0.33, blue: 0.91), big ? 0.58 : 0.40, big ? 640 : 500, big ? 560 : 380, x: 380 + far, y: y)
                .offset(x: breath ? -30 : 24, y: breath ? -12 : 22)
        }
    }

    private var frameButtons: some View {
        ZStack {
            if w.step != .done {
                Button(tr("Пропустить всё")) { w.finish() }.buttonStyle(QuietButton(size: 14.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 12).padding(.trailing, 16)
            }
            HStack(spacing: 2) {
                if w.step != .hello {
                    Button { w.back() } label: { Text("‹") }.buttonStyle(QuietButton(size: 21)).accessibilityLabel(tr("Назад")).offset(y: -1.5)
                }
                Text(tr("%@ из %@", "\(w.step.rawValue + 1)", "\(Welcome.Step.allCases.count)")).sub(15)
                    .id(w.step).transition(.opacity)
            }
            .frame(height: 38).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 22)
            HStack {
                if w.step != .hello, w.step != .done { Button(tr("Пропустить")) { w.skip() }.buttonStyle(QuietButton(size: 15)) }
                Spacer()
                Button(mainTitle) { w.next() }.buttonStyle(MainButton())
            }
            .frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 42).padding(.trailing, 40).padding(.bottom, 22)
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
    @State private var here = Welcome.still
    @State private var born = Date()

    var body: some View {
        ZStack(alignment: .top) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: Welcome.still)) { t in
                Canvas { c, size in Self.bars(&c, size, Welcome.still ? 0 : t.date.timeIntervalSinceReferenceDate, age: Welcome.still ? 9 : t.date.timeIntervalSince(born)) }
            }
            .frame(height: 340)
            .accessibilityHidden(true)
            AppIcon(size: 156).scaleEffect(here ? 1 : 0.6).opacity(here ? 1 : 0).padding(.top, 92)
                .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.62).delay(0.1)) { here = true } }
            Handwriting(text: tr("Здравствуйте, *это Aitore*"), size: 63).id(Language.isEnglish).padding(.top, 247)
            Text(tr("Музыка у выреза вашего Mac")).sub(18).modifier(Rise(turn: 34)).padding(.top, 341)
            Choice(titles: [Language.russian, .english].map { $0.title }, chosen: Language.isEnglish ? 1 : 0) { w.choose($0 == 0 ? .russian : .english) }
                .modifier(Rise(turn: 37)).padding(.top, 384)
        }
    }

    private static func bars(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double, age: Double) {
        let g = Gradient(stops: [.init(color: Glow.orange, location: 0.1), .init(color: Glow.pink, location: 0.35),
                                 .init(color: Glow.violet, location: 0.62), .init(color: Glow.blue, location: 0.9)])
        let fill = GraphicsContext.Shading.linearGradient(g, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
        for i in 0..<39 {
            let k = Double(i), d = abs(k - 19) / 19
            let beat = 1 + 0.13 * sin(time * 2.3 + k * 0.9) + 0.09 * sin(time * 3.7 - k * 0.5)
            let h = 24 + 190 * pow(1 - d, 1.4) * (0.55 + 0.45 * abs(sin(k * 1.7))) * beat
            // Runs out from the middle to the edges at first
            let t = min(max((age - 0.25 - d * 0.7) / 0.6, 0), 1), grown = 1 - pow(1 - t, 3)
            let tall = min(h, 208) * grown       // not into the title
            guard tall > 1 else { continue }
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

// MARK: 2. What the app does

/// Like the contents of a magazine
private struct FeaturesPage: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Headline(text: tr("Что умеет *Aitore*"), size: 48).padding(.top, 52)
            HStack(alignment: .top, spacing: 34) {
                VStack(spacing: 0) {
                    row(1, tr("Островок"), tr("Плеер у выреза: пауза, перемотка, лайк"))
                    row(2, tr("Караоке"), tr("Текст песни строка за строкой, с темами"))
                    row(3, tr("Экран блокировки"), tr("Обложка и караоке на закрытом Mac"))
                    row(4, tr("Эквалайзер"), tr("Двигается под настоящий звук песни"))
                }
                VStack(spacing: 0) {
                    row(5, tr("Голос"), tr("Скажите «Включи…», найдёт в Spotify"))
                    row(6, tr("Умный помощник"), tr("Понимает просьбы своими словами"))
                    row(7, tr("Вибрация"), tr("Трекпад отвечает на Enter и пробел"))
                    row(8, tr("Подсветка"), tr("Клавиши гаснут и плавно загораются"))
                }
            }
            .padding(.top, 134)
            Text(tr("Работает со Spotify, Apple Music, Яндекс Музыкой и музыкой в браузере")).font(serif(15, italic: true)).foregroundColor(Glow.text)
                .modifier(Rise(turn: 11)).padding(.top, 416)
        }
        .padding(.horizontal, 48)
    }

    private func row(_ n: Int, _ name: String, _ what: String) -> some View {
        Item(n: n, name: name, why: what, size: 18) { EmptyView() }.frame(width: 315, height: 66)
    }
}

// MARK: 3. The island

private struct IslandPage: View {
    @ObservedObject var w: Welcome
    @State private var drawn = Welcome.still
    @State private var arrows = Welcome.still

    /// Where the arrows begin and end
    struct Spots: PreferenceKey {
        static var defaultValue: [String: Anchor<CGRect>] = [:]
        static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
    }
    private static let names = ["like", "lyrics", "voice", "mode"]

    var body: some View {
        ZStack(alignment: .top) {
            player.offset(y: drawn ? 0 : -210).animation(Welcome.still ? nil : .spring(response: 0.6, dampingFraction: 0.8), value: drawn)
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
            Headline(text: tr("Наведите мышь на вырез, *и откроется плеер*"), size: 23).padding(.top, 408)
        }
        .frame(width: WelcomeView.size.width, height: WelcomeView.size.height, alignment: .top)
        .overlayPreferenceValue(Spots.self) { spots in
            GeometryReader { g in
                ForEach(Self.names, id: \.self) { n in
                    if let a = spots[n], let b = spots[n + ".card"] {
                        Pointer(from: g[a], to: g[b]).trim(from: 0, to: arrows ? 1 : 0)
                            .stroke(Glow.line, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .shadow(color: Glow.pink.opacity(0.75), radius: 5)
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onAppear { drawn = true; withAnimation(.easeInOut(duration: 0.8).delay(0.4)) { arrows = true } }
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
            Text(title).font(serif(15, italic: true)).foregroundColor(Glow.cream).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 6).frame(height: 45)
        }
        .background(Color.black.opacity(0.35)).clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Glow.cream.opacity(0.22)))
        .modifier(Rise(turn: 2 + Double(Self.names.firstIndex(of: name) ?? 0)))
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
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: Welcome.still)) { t in
            bars(Welcome.still ? 0 : t.date.timeIntervalSinceReferenceDate)
        }
        .frame(height: height)
    }

    private func bars(_ time: Double) -> some View {
        HStack(spacing: width * 0.8) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().fill([Glow.orange, Glow.pink, Color(red: 0.91, green: 0.49, blue: 0.75), Glow.violet, Glow.blue][i])
                    .frame(width: width, height: height * [0.45, 0.8, 1, 0.7, 0.4][i] * (0.75 + 0.25 * sin(time * (5 + Double(i % 3)) + Double(i) * 1.9)))
            }
        }
        .frame(height: height)
    }
}

// MARK: 4. The lyrics and their themes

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
    @State private var line = 1
    @StateObject private var sample = Lyrics.sample()
    private let beat = Timer.publish(every: 2.2, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Headline(text: tr("Караоке *в вашем стиле*")).padding(.top, 54)
            preview.modifier(Rise(turn: 2)).padding(.top, 130)
            Choice(titles: Look.allCases.map { $0.title }, chosen: Look.allCases.firstIndex(of: look) ?? 0) { n in
                withAnimation(.easeInOut(duration: 0.45)) { look = Look.allCases[n] }
            }
            .modifier(Rise(turn: 4)).padding(.top, 380)
            VStack(spacing: 0) {
                row(1, tr("Откройте текст"), tr("Кнопка TT на островке"))
                row(2, tr("Тема включится сама"), tr("Новогодняя ждёт песен про Новый год"))
                row(3, tr("Придумайте свою"), tr("Опишите её словами, нужен ключ ИИ"))
                row(4, tr("Меняйте вручную"), tr("Снег, шапки, цвета и количество"))
            }
            .frame(width: 302).padding(.top, 126).padding(.leading, 372)
            Text(tr("Всё это в настройках: «Темы караоке» и «Текст песни»")).font(serif(13.5, italic: true)).foregroundColor(Glow.text)
                .modifier(Rise(turn: 7)).padding(.top, 424)
        }
        .padding(.leading, 48)
        .onReceive(beat) { _ in if !Welcome.still { line = (line + 1) % max(sample.lines.count, 1) } }
    }

    private var preview: some View {
        let t = look.theme, white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let rgb = { (hex: String) in LyricsTheme.color(hex).map { Palette.rgb(NSColor($0)) } }
        return ZStack {
            LinearGradient(colors: look.back, startPoint: .topLeading, endPoint: .bottomTrailing)
            if !t.particles.isEmpty, t.layer == .below { ParticlesView(theme: t, running: true) }
            DecorationsView(theme: t)
            LinesView(lines: sample.lines, current: line, style: LineStyle(
                theme: t, fontSize: 19, centered: false, synced: true, colors: [rgb(t.textColor) ?? white], current: nil,
                past: 0.4, next: 0.55, glow: 0.5, glowColor: rgb(t.glowColor), edge: 0)) { _ in }
            if t.groundSnow > 0 { GroundSnow(amount: t.groundSnow).fill(SnowColor.fill) }
            if !t.particles.isEmpty, t.layer == .above { ParticlesView(theme: t, running: true) }
        }
        .id(look).transition(.opacity)
        .frame(width: 340, height: 240).clipShape(RoundedRectangle(cornerRadius: 3))
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func row(_ n: Int, _ name: String, _ what: String) -> some View {
        Item(n: n, name: name, why: what, size: 17) { EmptyView() }.frame(height: 64)
    }
}

// MARK: 5. Permissions

private struct AccessPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Headline(text: tr("Что *разрешить*"), size: 48).padding(.top, 52)
            Text(tr("Решать вам. Это можно сделать и позже")).font(serif(16, italic: true)).foregroundColor(Glow.text).modifier(Rise(turn: 1.5)).padding(.top, 118)
            VStack(spacing: 0) {
                row(1, .keys, tr("Клавиатура"), w.granted.contains(.keys) ? tr("Вибрация при нажатии клавиш") : tr("Вибрация при нажатии клавиш. Aitore перезапустится"))
                row(2, .voice, tr("Микрофон и речь"), tr("Голосовые команды, только по кнопке"))
                if Spectrum.supported {
                    row(3, .sound, tr("Звук плеера"), w.soundHint ? tr("Откройте Spotify или Музыку и нажмите ещё раз") : tr("Эквалайзер в такт музыке"))
                }
                row(Spectrum.supported ? 4 : 3, .music, tr("Spotify и Музыка"), tr("Управление песнями с островка"))
            }
            .padding(.top, 160)
        }
        .padding(.horizontal, 48)
    }

    private func row(_ n: Int, _ a: Welcome.Access, _ name: String, _ why: String) -> some View {
        Item(n: n, name: name, why: why) {
            if w.granted.contains(a) {
                HStack(spacing: 9) { Tick(); Text(tr("Разрешено")).font(serif(15, italic: true)).foregroundColor(Glow.text) }.transition(.opacity)
            } else if a == .music {
                Text(tr("macOS спросит сама")).font(serif(15, italic: true)).foregroundColor(Glow.text)
            } else {
                Button(tr("Разрешить")) { w.allow(a) }.buttonStyle(SoftButton())
            }
        }
        .frame(height: 64)
    }
}

// MARK: 6. Spotify

private struct PassPage: View {
    @ObservedObject var w: Welcome
    @State private var here = Welcome.still
    @State private var float = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            // Turns over into its place, then sways a little
            pass.scaleEffect(x: here ? 1 : 0.02, y: here ? 1 : 0.85).opacity(here ? 1 : 0)
                .rotationEffect(.degrees(float ? 6 : 3)).offset(y: float ? -6 : 4)
                .padding(.top, 176).padding(.leading, 432)
                .onAppear {
                    withAnimation(.spring(response: 0.9, dampingFraction: 0.7).delay(0.15)) { here = true }
                    if !Welcome.still { withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { float = true } }
                }
            Headline(text: tr("Ваш пропуск *в Spotify*"), size: 48).padding(.top, 62)
            Text(tr("Spotify просит об этом небольшие приложения.\nС Client ID Aitore найдёт музыку по вашему голосу."))
                .sub(16).lineSpacing(6).fixedSize().modifier(Rise(turn: 3)).padding(.top, 150)
            Group {
                if w.loggedIn { Done(text: tr("Вход выполнен")) } else {
                    VStack(alignment: .leading, spacing: 9) {
                        fact(5, tr("Один раз")); fact(6, tr("Пара минут")); fact(7, tr("Видите только вы"))
                    }
                }
            }
            .padding(.top, 232)
            Text(tr("Островок и караоке работают и без него")).font(serif(15, italic: true)).foregroundColor(Glow.text).modifier(Rise(turn: 9)).padding(.top, 372)
        }
        .padding(.leading, 48)
    }

    private func fact(_ turn: Double, _ text: String) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(Glow.coral).frame(width: 18, height: 1)
            Text(text).font(serif(18)).foregroundColor(Glow.cream)
        }
        .modifier(Rise(turn: turn))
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
        HStack(spacing: 7) { Tick(); Text(text) }
            .font(serif(15, italic: true)).foregroundColor(Glow.cream)
    }
}

private struct GuidePage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Headline(text: tr("Как получить *Client ID*"), size: 40).padding(.top, 54)
            VStack(spacing: 0) {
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
            .padding(.top, 14)
            Group {
                if w.loggedIn { Done(text: tr("Вход выполнен")) }
                else if let e = w.loginError { Text(tr("Не получилось: %@", e)).font(serif(14)).foregroundColor(Glow.pink) }
                else if w.loginAsked { Text(tr("Подтвердите вход в браузере")).font(serif(14)).foregroundColor(Glow.cream) }
                else { Text(" ") }
            }
            .lineLimit(1).frame(height: 20).padding(.top, 8)
            Text(tr("Spotify требует, чтобы у владельца приложения был Premium")).font(serif(13, italic: true)).foregroundColor(Glow.text).padding(.top, 5)
        }
        .frame(width: 664, alignment: .leading)
    }

    private func row<V: View>(_ n: Int, _ text: String, @ViewBuilder _ control: () -> V) -> some View {
        let buttons = control()
        return Item(n: n, name: text, size: 16.5) { HStack(alignment: .firstTextBaseline, spacing: 16) { buttons } }.frame(height: 50)
    }
}

// MARK: 7. The smart assistant

private struct BrainPage: View {
    @ObservedObject var w: Welcome

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Headline(text: tr("Умный *помощник*"), size: 48).padding(.top, 62)
            Text(tr("С ключом Aitore понимает просьбы своими словами.\nКлюч OpenRouter бесплатный, и он не обязателен."))
                .sub(16).lineSpacing(6).fixedSize().modifier(Rise(turn: 3)).padding(.top, 140)
            // A question and, after a moment, the answer
            VStack(spacing: 10) {
                bubble(tr("Поставь что-нибудь бодрое"), Glow.cream, Color.white.opacity(0.13)).modifier(Rise(turn: 6)).frame(maxWidth: .infinity, alignment: .trailing)
                bubble(tr("Включаю!"), Glow.back, Glow.cream).modifier(Rise(turn: 14)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 340).padding(.top, 220).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 22) {
                SecureField(w.brainOn ? tr("Ключ сохранён") : tr("sk-or-… или sk-ant-…"), text: $w.secret).field(270)
                Button(w.secret.isEmpty ? tr("Вставить") : tr("Сохранить")) { w.secret.isEmpty ? w.pasteSecret() : w.saveSecret(w.secret) }.buttonStyle(SoftButton())
                Button(tr("Получить ключ")) { w.openPage("https://openrouter.ai/keys") }.buttonStyle(SoftButton())
            }
            .modifier(Rise(turn: 5)).padding(.top, 338)
            Group {
                if !w.brainStatus.isEmpty { Text(w.brainStatus).font(serif(14)).foregroundColor(Glow.pink) }
                else if w.brainOn { Done(text: tr("Помощник включён")) }
                else { Text(tr("Ключ хранится в связке ключей macOS")).font(serif(14, italic: true)).foregroundColor(Glow.text) }
            }
            .padding(.top, 388)
        }
        .padding(.leading, 48)
    }

    private func bubble(_ text: String, _ color: Color, _ back: Color) -> some View {
        Text(text).font(serif(16)).foregroundColor(color).padding(.horizontal, 17).padding(.vertical, 9).background(Capsule().fill(back))
    }
}

// MARK: 8. Done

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
            Handwriting(text: tr("*Готово*"), size: 84, delay: 0.25).padding(.top, 148)
            Text(tr("Попробуйте сами: наведите мышь на вырез")).font(serif(19)).foregroundColor(Glow.cream).modifier(Rise(turn: 3)).padding(.top, 262)
            Text(tr("Островок появляется, когда играет музыка")).font(serif(15, italic: true)).foregroundColor(Glow.text).modifier(Rise(turn: 4)).padding(.top, 294)
            if Startup.supported {
                HStack {
                    Text(tr("Открывать при входе в систему")).font(serif(16)).foregroundColor(Glow.cream)
                    Spacer()
                    Toggle("", isOn: Binding(get: { w.startup }, set: { w.setStartup($0) })).toggleStyle(.switch).labelsHidden().tint(Glow.coral)
                        .accessibilityLabel(tr("Открывать при входе в систему"))
                }
                .frame(width: 330, height: 52).modifier(Rise(turn: 6)).padding(.top, 346)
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
