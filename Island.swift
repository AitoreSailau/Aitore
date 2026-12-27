import Cocoa
import SwiftUI
import Combine
import CoreAudio
import Accelerate

// MARK: - Music island
//
// A black "island" around the camera notch that shows what is playing, with a spectrum
// analyser of the real audio. Hovering expands it into a player: seek, previous/next, play/pause,
// repeat, shuffle and like.
//
// Battery: nothing polls. Track changes come from the players' own notifications, the
// position is interpolated locally, and the audio tap + FFT run only while music is playing.

var islandEnabled: Bool = UserDefaults.standard.object(forKey: "islandEnabled") as? Bool ?? true {
    didSet { UserDefaults.standard.set(islandEnabled, forKey: "islandEnabled") }
}

/// What the equalizer bars show
enum EqMode: Int, CaseIterable {
    case audio, animation, off
    var title: String {
        switch self {
        case .audio: return tr("По звуку (захват звука, ~1–2 % CPU)")
        case .animation: return tr("Анимация (экономно, без захвата звука)")
        case .off: return tr("Выключен")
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
    case like, lyrics, voice, shuffle, loop, volume
    enum Side: Int, CaseIterable {
        case left, right, hidden
        var title: String { [tr("Слева"), tr("Справа"), tr("Скрыта")][rawValue] }
    }
    var title: String {
        switch self {
        case .like: return tr("Лайк")
        case .lyrics: return tr("Текст песни (TT)")
        case .voice: return tr("Микрофон")
        case .shuffle: return tr("Перемешать")
        case .loop: return tr("Повтор")
        case .volume: return tr("Громкость")
        }
    }
    var defaultSide: Side { self == .shuffle || self == .loop || self == .volume ? .right : .left }
}

/// Colour of the line of the song under the buttons
enum IslandLineColor: Int, CaseIterable {
    case white, cover, flow
    var title: String {
        switch self {
        case .white: return tr("Белый")
        case .cover: return tr("Цвет обложки")
        case .flow: return tr("Перелив из обложки")
        }
    }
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

    /// The line being sung, under the buttons
    static let lineSizeRange = 10...20
    @Published var line = d.object(forKey: "islandLine") as? Bool ?? true { didSet { Self.d.set(line, forKey: "islandLine") } }
    @Published var lineSize = int("islandLineSize", 13, lineSizeRange) { didSet { Self.d.set(lineSize, forKey: "islandLineSize") } }
    @Published var lineColor = IslandLineColor(rawValue: d.integer(forKey: "islandLineColor")) ?? .white { didSet { Self.d.set(lineColor.rawValue, forKey: "islandLineColor") } }
    var lineHeight: CGFloat { (CGFloat(lineSize) * 1.35).rounded() }

    /// Colours from the cover
    @Published var barColors = BarColors(rawValue: d.object(forKey: "barColors") as? Int ?? BarColors.gradient.rawValue) ?? .gradient {
        didSet { Self.d.set(barColors.rawValue, forKey: "barColors") }
    }
    @Published var barsFlow = d.object(forKey: "barsFlow") as? Bool ?? true { didSet { Self.d.set(barsFlow, forKey: "barsFlow") } }
    @Published var flowAll = d.bool(forKey: "flowAll") { didSet { Self.d.set(flowAll, forKey: "flowAll") } }
    @Published var flowSpeed = int("flowSpeed", 40, 0...100) { didSet { Self.d.set(flowSpeed, forKey: "flowSpeed") } }
    private var round: Double { 16 - 0.13 * Double(flowSpeed) }

    func barStyle(_ s: Player) -> BarStyle {
        BarStyle(colors: barColors, palette: s.palette, round: barsFlow && s.playing ? round : nil)
    }
    /// nil: buttons, progress bar and lock screen keep the one accent colour
    func flow(_ s: Player) -> FlowStyle? { flowAll ? flowStyle(s) : nil }
    func flowStyle(_ s: Player) -> FlowStyle { FlowStyle(palette: s.palette, round: s.playing ? round : nil) }

    func side(_ b: IslandButton) -> IslandButton.Side { sides[b] ?? b.defaultSide }
    func setSide(_ b: IslandButton, _ s: IslandButton.Side) {
        sides[b] = s
        Self.d.set(s.rawValue, forKey: "islandButton.\(b.rawValue)")
    }
    func buttons(_ s: IslandButton.Side) -> [IslandButton] { IslandButton.allCases.filter { side($0) == s } }

    func reset() {
        ear = 40; extra = 0; width = 420; height = 178; buttonScale = 100
        line = true; lineSize = 13; lineColor = .white
        barColors = .gradient; barsFlow = true; flowAll = false; flowSpeed = 40
        IslandButton.allCases.forEach { setSide($0, $0.defaultSide) }
    }

    var scale: CGFloat { CGFloat(buttonScale) / 100 }

    func collapsedSize(notch: CGSize) -> CGSize {
        CGSize(width: notch.width + 2 * CGFloat(ear), height: notch.height + CGFloat(extra))
    }
    /// Everything in the expanded player except the artwork row
    private func chrome(_ notch: CGSize) -> CGFloat { max(notch.height - 10, 0) + 68 + 36 * scale }
    /// `line`: with room for the line of the song below the buttons
    func expandedSize(notch: CGSize, line: Bool = false, choices: Bool = false) -> CGSize {
        let side = CGFloat(max(buttons(.left).count, buttons(.right).count))
        let needed = 40 + 20 + 114 * scale + 2 * side * (32 * scale + 2) + 12
        return CGSize(width: max(CGFloat(width), needed, collapsedSize(notch: notch).width),
                      height: max(CGFloat(height), chrome(notch) + 44) + (line ? lineHeight + 6 : 0) + (choices ? ChoiceRow.height + 8 : 0))
    }
    /// The cover grows with the height of the island
    func artworkSize(notch: CGSize) -> CGFloat {
        let s = expandedSize(notch: notch)
        return min(s.height - chrome(notch), s.width * 0.32)
    }
}

// MARK: Spectrum of the player's audio (Core Audio process tap, macOS 14.2+)

func audioProp<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    var value = initial
    return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : nil
}

func audioString(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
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
    /// The tap could not be made, for example because the player has no audio output yet (main thread)
    var onFail: (() -> Void)?

    private let queue = DispatchQueue(label: "aitore.spectrum", qos: .userInitiated)
    /// Every call that opens or closes the tap waits for the system's audio service, which itself may be
    /// waiting for the user's permission. On the main thread that froze the whole app.
    private let control = DispatchQueue(label: "aitore.spectrum.control", qos: .userInitiated)
    private var generation = 0
    /// When the tap last gave anything but zeros
    private let soundLock = NSLock()
    private var soundAt: CFTimeInterval = 0, loudest: Float = 0
    var silentFor: CFTimeInterval { soundLock.lock(); defer { soundLock.unlock() }; return CACurrentMediaTime() - soundAt }
    private func heardSound() { soundLock.lock(); soundAt = CACurrentMediaTime(); soundLock.unlock() }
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
    /// The background of the lyrics listens too, with an analysis of its own
    private var forBeat = false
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

    /// Whose sound is analysed, by prefix of the bundle identifier. Only the player is ever listened to,
    /// never the rest of the system's sound
    private(set) var bundles: [String] = []

    /// Audio process objects of the player (they appear once it has opened its audio output)
    private func processes(_ bundles: [String]) -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let sys = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sys, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(sys, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { p in
            let id = audioString(p, kAudioProcessPropertyBundleID) ?? ""
            return bundles.contains { id.hasPrefix($0) }
        }
    }

    func start(_ bundles: [String]) {
        guard !running else { return }
        running = true
        heardSound()
        self.bundles = bundles
        generation += 1
        let mine = generation
        control.async { [weak self] in
            guard let self = self else { return }
            let ok = self.open(bundles)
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

    /// False when the player has no audio process yet or the tap could not be made (on `control`)
    private func open(_ bundles: [String]) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        let procs = processes(bundles)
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
        forBeat = BeatFinder.shared.isWanted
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
        if loudest > 0 { heardSound(); loudest = 0 }
        if forBeat { BeatFinder.shared.analyse(rate: sampleRate, now: now) }
        guard now - lastFFT >= 1.0 / 24 else { return }
        let dt = Float(min(now - lastFFT, 0.1))
        lastFFT = now
        transform()
        bars(dt)
    }

    @inline(__always) private func push(_ s: Float) {
        ring[ringPos] = s
        loudest = max(loudest, abs(s))
        if forBeat { BeatFinder.shared.push(s) }
        ringPos = (ringPos + 1) & (n - 1)
    }

    private func transform() {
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
    }

    /// The loudest band of late in dB. A player turned down reaches us quieter too, so the bars are measured
    /// against this; big drops are followed within seconds, small ones slowly, or quiet passages would not show
    private var top: Float = -12

    private func bars(_ dt: Float) {
        let half = n / 2
        // Log-spaced bands from 45 Hz to 15 kHz
        let smooth = Float(min(max(smoothness, 0), 100)) / 100
        let attack = 0.75 - 0.55 * smooth          // share of the gap closed per frame going up
        let release = 0.45 - 0.37 * smooth         // ... and coming down
        let binHz = sampleRate / Float(n)
        let lo: Float = 45, hi: Float = 15000
        let count = Spectrum.bands
        var dbs = [Float](repeating: 0, count: count)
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
            dbs[b] = db
        }
        let peak = dbs.max() ?? -180
        top = max(peak, top - dt * (1 + 0.25 * max(top - peak, 0)))
        top = min(max(top, -78), -12)               // from -12 up all as it was; far below it is silence
        let height = 1 - 0.2 * min((-12 - top) / 40, 1)
        for b in 0..<count {
            let v = min(max((dbs[b] - top + 48) / 48, 0), 1) * height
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
    let spotify = Player()       // whatever app plays; Spotify was the first
    lazy var lyricsWindow = LyricsWindow(spotify: spotify)
    lazy var voice = VoiceAssistant(spotify: spotify)
    lazy var lockScreen = LockScreen(spotify: spotify)
    @Published var expanded = false
    /// What the theme of the song puts on the cover and along the bottom
    @Published private(set) var dress = IslandDress(nil)
    /// The song has lines with times, and the island is to show them
    @Published private(set) var hasLine = false
    private var bag: [AnyCancellable] = []
    /// Not @Published: 24 updates a second go straight to the bar layers, never through SwiftUI
    private(set) var levels = [Float](repeating: 0, count: Spectrum.bands)
    let hub = LevelsHub()
    private func send(_ l: [Float]) { levels = l; hub.send(l) }
    /// The bars move with the real audio (false: no access to audio, a gentle stand-in animation)
    @Published var realSpectrum = false

    private let spectrum = Spectrum()
    private var fakeTimer: Timer?
    private var retryTimer: Timer?
    private var watchTimer: Timer?, patience = 4.0
    private var lastNonSilent = Date()
    private var startedAt = Date()
    var active = false { didSet { update() } }

    init() {
        // The theme follows the song, its lyrics and the user's changes in the settings
        Publishers.Merge3(spotify.objectWillChange.map { _ in }, lyricsWindow.lyrics.$lines.map { _ in }, ThemeStore.shared.$themes.map { _ in })
            .receive(on: DispatchQueue.main)          // these fire before the value changes
            .sink { [weak self] in self?.updateDress() }
            .store(in: &bag)
        // The text is loaded only when somebody looks: with the island open, or in the karaoke window
        $expanded.combineLatest(IslandPrefs.shared.$line)
            .map { $0 && $1 }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in self?.lyricsWindow.onIsland = on }
            .store(in: &bag)
        Publishers.Merge3(spotify.$trackKey.map { _ in }, lyricsWindow.lyrics.$state.map { _ in }, IslandPrefs.shared.$line.map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateLine() }
            .store(in: &bag)
        spectrum.onLevels = { [weak self] l in self?.receive(l) }
        BeatFinder.shared.onWant = { [weak self] in self?.update() }
        // Players open their audio output a moment after they start playing
        spectrum.onFail = { [weak self] in
            self?.retryTimer?.invalidate()
            self?.retryTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in self?.update() }
        }
    }

    /// A player that opens a new output for a song leaves the tap on the old one, and it gives only zeros
    /// from then on, as it does after the headphones changed. Then it is made anew; ever more rarely, since
    /// without the permission to listen there are only zeros too
    private func watch() {
        guard spectrum.running, spotify.playing else { watchTimer?.invalidate(); watchTimer = nil; patience = 4; return }
        guard watchTimer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, self.spectrum.running else { return }
            let silent = self.spectrum.silentFor
            if silent < 2 { self.patience = 4 }
            guard self.spotify.playing, silent > self.patience else { return }
            self.patience = min(self.patience * 2, 120)
            self.spectrum.stop()
            self.update()
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        watchTimer = t
    }

    private func updateDress() {
        let s = spotify
        let d = IslandDress(ThemeStore.shared.theme(title: s.title, artist: s.artist, album: s.album,
                                                    lines: lyricsWindow.lyrics.lines(title: s.title, artist: s.artist)))
        if d != dress { dress = d }
    }

    /// The open island as it is now: with the line of the song or with songs to choose from
    func openSize(notch: CGSize) -> CGSize {
        IslandPrefs.shared.expandedSize(notch: notch, line: hasLine && voice.choices.isEmpty, choices: !voice.choices.isEmpty)
    }

    private func updateLine() {
        let l = lyricsWindow.lyrics
        let has = IslandPrefs.shared.line && l.synced && !l.lines(title: spotify.title, artist: spotify.artist).isEmpty
        if has != hasLine { hasLine = has }
    }

    private func receive(_ l: [Float]) {
        guard spectrum.running, active, eqMode == .audio else { return }        // only the background listens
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
    /// on pause, with the player closed or with the island hidden nothing runs at all
    func update() {
        spectrum.smoothness = eqSmoothness
        let forMist = spotify.playing && BeatFinder.shared.wanted
        let want = active && spotify.playing && eqMode != .off || forMist
        let bundles = spotify.source.audioBundles
        if spectrum.running, spectrum.bundles != bundles { spectrum.stop() }       // another app took over
        if want {
            if eqMode != .audio || Welcome.quiet, !forMist {
                retryTimer?.invalidate(); retryTimer = nil
                if spectrum.running { spectrum.stop() }
                realSpectrum = false
            } else if !spectrum.running {
                startedAt = Date(); lastNonSilent = .distantPast
                spectrum.start(bundles)
            }
            if eqMode == .off || !active {
                fakeTimer?.invalidate(); fakeTimer = nil
            } else if fakeTimer == nil {
                fakeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12, repeats: true) { [weak self] _ in self?.fakeStep() }
            }
        } else {
            retryTimer?.invalidate(); retryTimer = nil
            if spectrum.running { spectrum.stop() }
            fakeTimer?.invalidate(); fakeTimer = nil
            send([Float](repeating: 0, count: Spectrum.bands))
        }
        watch()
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
    var body: some View {
        HStack(spacing: 8) {
            if voice.listening {
                Bars(hub: voice.hub, style: BarStyle(colors: .single, palette: [Palette.rgb(NSColor(color))]), count: 7, width: 2.5, height: 19)
                    .frame(width: Bars.size(count: 7, width: 2.5, height: 0).width, height: 19)
            } else {
                Image(systemName: voice.choices.isEmpty ? "checkmark.circle.fill" : "questionmark.circle.fill").font(.system(size: 13, weight: .semibold)).foregroundColor(color)
            }
            Text(voice.listening ? (voice.transcript.isEmpty ? (voice.choices.isEmpty ? tr("Слушаю…") : tr("Какую включить? Скажите или нажмите")) : voice.transcript) : voice.status)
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

/// "Which one?": the songs that fit the request, numbered, so that "вторую" can be said
struct ChoiceRow: View {
    let choices: [SpotifyAPI.Option]
    let color: Color
    let choose: (Int) -> Void
    static let height: CGFloat = 38
    @State private var hover = -1

    var body: some View {
        HStack(spacing: 6) {
            ForEach(choices.indices, id: \.self) { i in
                Button { choose(i) } label: {
                    HStack(spacing: 7) {
                        Text("\(i + 1)").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(color)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(choices[i].artist).font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white)
                            Text(choices[i].title).font(.system(size: 9.5)).foregroundColor(.gray)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color.opacity(hover == i ? 0.34 : 0.16)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 ? i : hover == i ? -1 : hover }
                .help("\(choices[i].title) — \(choices[i].artist)")
            }
        }
        .frame(height: Self.height)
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
        .help(tr("Текст песни"))
    }
}

struct ProgressBar: View {
    @ObservedObject var spotify: Player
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

/// Slides out next to its button, over the other buttons of that side
struct VolumeSlider: View {
    @ObservedObject var spotify: Player
    @Binding var value: Double          // 0...1
    var flow: FlowStyle?
    let used: () -> Void
    @State private var sentAt = Date.distantPast

    var body: some View {
        GeometryReader { g in
            let room = max(g.size.width - 12, 1), x = room * CGFloat(value)
            ZStack(alignment: .leading) {
                Capsule().fill(spotify.accent.opacity(0.22)).frame(height: 5)
                Group { if let f = flow { FlowView(style: f).clipShape(Capsule()) } else { Capsule().fill(spotify.accent) } }
                    .frame(width: x + 6, height: 5)
                Circle().fill(Color.white).frame(width: 12, height: 12).offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { d in
                    value = Double(min(max((d.location.x - 6) / room, 0), 1))
                    used()
                    // The player is told a few times a second, not for every pixel
                    if Date().timeIntervalSince(sentAt) > 0.1 { sentAt = Date(); send() }
                }
                .onEnded { _ in send(); used() })
        }
        .help("\(Int((value * 100).rounded())) %")
    }

    private func send() { spotify.setVolume(Int((value * 100).rounded())) }
}

/// The line being sung. A view of its own, so that a new line redraws only itself
struct IslandLine: View {
    @ObservedObject var lyrics: Lyrics
    @ObservedObject var spotify: Player
    @ObservedObject var prefs = IslandPrefs.shared
    @ObservedObject var look = LyricsPrefs.shared
    /// In the settings, when there is no real line to show
    var sample: String?

    private var text: String {
        if let s = sample { return s }
        guard lyrics.lines.indices.contains(lyrics.current), !lyrics.lines[lyrics.current].text.isEmpty else { return "♪" }     // music without words
        return lyrics.lines[lyrics.current].text
    }
    private var face: Font {
        let size = CGFloat(prefs.lineSize)
        return SongFont.font(SongFont.resolve(look.font, genre: lyrics.genre), size: size, for: text).map { Font($0 as CTFont) } ?? .system(size: size, weight: .semibold)
    }
    private var label: some View {
        Text(text).font(face)
            .lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        ZStack {
            Group {
                switch prefs.lineColor {
                case .white: label.foregroundColor(.white.opacity(0.92))
                case .cover: label.foregroundColor(spotify.accent)
                case .flow: FlowView(style: prefs.flowStyle(spotify), phase: 0, span: 0.5).mask(label)
                }
            }
            .id(sample == nil ? lyrics.current : -2)
            .transition(.asymmetric(insertion: .offset(y: prefs.lineHeight * 0.7).combined(with: .opacity),
                                    removal: .offset(y: -prefs.lineHeight * 0.7).combined(with: .opacity)))
        }
        .animation(.easeOut(duration: 0.25), value: lyrics.current)
        .frame(height: prefs.lineHeight)
        .clipped()
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var spotify: Player
    @ObservedObject var voice: VoiceAssistant
    @ObservedObject var prefs = IslandPrefs.shared
    let notch: CGSize
    /// Set in the settings: always shows this state, with sample text when nothing is playing
    var example: Bool?
    /// The volume slider is out; it goes back in by itself
    @State var volumeOpen = false
    @State var volume = 0.5
    @State private var volumeUsed = 0

    private func toggleVolume() {
        if !volumeOpen {
            guard let v = spotify.volume else { return }
            volume = Double(v) / 100
        }
        volumeOpen.toggle()
        volumeUsed += 1
    }

    /// As much as fits between the transport and the button
    private var volumeWidth: CGFloat {
        let s = prefs.scale, side = (prefs.expandedSize(notch: notch).width - 40 - 114 * s - 20) / 2
        return min(max(side - 34 * s - 12, 36), 96)
    }

    @ViewBuilder private func buttons(_ side: IslandButton.Side) -> some View {
        if volumeOpen, shown(side).contains(.volume) {
            let slider = VolumeSlider(spotify: spotify, value: $volume, flow: prefs.flow(spotify)) { volumeUsed += 1 }
                .frame(width: volumeWidth, height: 28 * prefs.scale)
                .transition(.scale(scale: 0.4, anchor: side == .right ? .trailing : .leading).combined(with: .opacity))
            if side == .right { slider; button(.volume) } else { button(.volume); slider }
        } else {
            ForEach(shown(side), id: \.self) { button($0) }
        }
    }

    private var isExpanded: Bool { example ?? model.expanded }
    private var title: String { example != nil && spotify.title.isEmpty ? tr("Название песни") : spotify.title }
    private var artist: String { example != nil && spotify.artist.isEmpty ? tr("Исполнитель") : spotify.artist }

    private var collapsedSize: CGSize { prefs.collapsedSize(notch: notch) }
    private var size: CGSize { isExpanded ? (example == nil ? model.openSize(notch: notch) : prefs.expandedSize(notch: notch, line: showsLine)) : collapsedSize }
    private var showsLine: Bool { example == nil ? model.hasLine && voice.choices.isEmpty : prefs.line }
    private var radius: CGFloat { isExpanded ? 28 : collapsedSize.height * 0.4 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                IslandShape(radius: radius).fill(Color.black)
                if model.dress.snow {
                    IslandSnow().fill(SnowColor.fill)
                        .frame(height: isExpanded ? 16 : 5)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if isExpanded { expanded.transition(.opacity) } else { collapsed.transition(.opacity) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(IslandShape(radius: radius))
            .shadow(color: .black.opacity(isExpanded ? 0.45 : 0), radius: 14, y: 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: isExpanded)
        .animation(.spring(response: 0.38, dampingFraction: 0.85), value: showsLine)
        .animation(.spring(response: 0.38, dampingFraction: 0.85), value: voice.choices)
        .animation(.easeOut(duration: 0.7), value: model.dress.snow)
        .onChange(of: isExpanded) { _ in volumeOpen = false }
        .task(id: volumeUsed) {
            guard volumeOpen else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { volumeOpen = false }
        }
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

    /// Drops onto the cover when a song with a theme starts
    private func hat(_ size: CGFloat, low: Bool = false) -> some View {
        ZStack {
            if !model.dress.hat.isEmpty {
                CoverHat(kind: model.dress.hat, size: size, low: low)
                    .transition(.offset(y: -size * 0.5).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.6).delay(0.25), value: model.dress.hat)
    }

    private var collapsed: some View {
        let h = collapsedSize.height
        return HStack {
            ZStack {
                Artwork(image: spotify.artwork, size: min(h - 12, CGFloat(prefs.ear) - 14))
                    .id(spotify.trackKey)
                    .transition(change)
            }
            .overlay { hat(min(h - 12, CGFloat(prefs.ear) - 14), low: true) }
            Spacer()
            Bars(hub: model.hub, style: prefs.barStyle(spotify), count: 5, width: 2.5, height: h - 14)
                .frame(width: Bars.size(count: 5, width: 2.5, height: 0).width, height: h - 14)
                .padding(.trailing, 2)
        }
        .padding(.horizontal, 10)
        .frame(height: h)
    }

    /// Like, shuffle and repeat only where the player has them
    private func shown(_ side: IslandButton.Side) -> [IslandButton] {
        prefs.buttons(side).filter { spotify.source.hasExtras || $0 == .lyrics || $0 == .voice }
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
                .help(tr("Голосовая команда: «включи альбом …»"))
        case .shuffle:
            IconButton(symbol: "shuffle", size: 13, tint: spotify.shuffling ? on : off, scale: s, flow: f, phase: phase, dim: spotify.shuffling ? 1 : 0.4) { spotify.toggleShuffle() }
        case .loop:
            IconButton(symbol: "repeat", size: 13, tint: spotify.repeating ? on : off, scale: s, flow: f, phase: phase, dim: spotify.repeating ? 1 : 0.4) { spotify.toggleRepeat() }
        case .volume:
            IconButton(symbol: !volumeOpen ? "speaker.wave.2.fill" : volume < 0.005 ? "speaker.slash.fill" : volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill",
                       size: 13, tint: volumeOpen ? on : off, scale: s, flow: f, phase: phase, dim: volumeOpen ? 1 : 0.4) { toggleVolume() }
                .help(tr("Громкость"))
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
                .overlay { hat(art) }
                .contentShape(Rectangle())
                .onTapGesture { spotify.reveal() }
                .help(tr("Открыть в %@", "\(spotify.source.name)"))
                ZStack(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14 * text, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                        Text(artist).font(.system(size: 12 * text)).foregroundColor(.gray).lineLimit(1)
                    }
                    .id(spotify.trackKey)
                    .transition(textChange)
                    .contentShape(Rectangle())
                    .onTapGesture { spotify.reveal() }
                    .help(tr("Открыть в %@", "\(spotify.source.name)"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                Bars(hub: model.hub, style: prefs.barStyle(spotify), count: 6, width: 3.5, height: 26)
                    .frame(width: Bars.size(count: 6, width: 3.5, height: 0).width, height: 26)
            }
            if voice.listening || !voice.status.isEmpty {
                VoiceRow(voice: voice, color: spotify.accent)
                if example == nil, !voice.choices.isEmpty {
                    ChoiceRow(choices: voice.choices, color: spotify.accent) { voice.choose($0) }.transition(.opacity)
                }
            } else {
                ProgressBar(spotify: spotify, flow: prefs.flow(spotify))
            }
            // The transport sits exactly in the middle, whatever is on the sides
            ZStack {
                HStack(spacing: 2) {
                    buttons(.left)
                    Spacer()
                    buttons(.right)
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: volumeOpen)
                HStack(spacing: 10) {
                    IconButton(symbol: "backward.fill", size: 17, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.35) { spotify.previous() }
                    IconButton(symbol: spotify.playing ? "pause.fill" : "play.fill", size: 22, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.45) {
                        spotify.playPause(); model.update()
                    }
                    .frame(width: 44 * s)
                    IconButton(symbol: "forward.fill", size: 17, tint: spotify.accent, scale: s, flow: prefs.flow(spotify), phase: 0.55) { spotify.next() }
                }
            }
            if showsLine {
                IslandLine(lyrics: model.lyricsWindow.lyrics, spotify: spotify, sample: model.hasLine ? nil : tr("Эту строку сейчас поют"))
                    .padding(.top, -2)
                    .transition(.opacity)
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
        let s = IslandPrefs.shared.expandedSize(notch: notch, line: IslandPrefs.shared.line, choices: true)
        return CGSize(width: s.width + 60, height: s.height + 40)
    }

    init() {
        _ = model.lockScreen        // waits for the Mac to be locked
        // Show/hide with the player and restart the analyser when playback starts or stops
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
        let s = model.expanded ? model.openSize(notch: notch) : p.collapsedSize(notch: notch)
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
            if inside { model.spotify.refresh() }    // repeat/shuffle may have changed in the player itself
            model.expanded = inside
        }
        panel?.ignoresMouseEvents = !inside
    }
}
