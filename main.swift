import SwiftUI
import Cocoa
import ApplicationServices

// MARK: - Settings model

enum Effect: Int, CaseIterable {
    case off, single, series, fade
    var title: String {
        switch self {
        case .off: return tr("Нет")
        case .single: return tr("Одиночный клик")
        case .series: return tr("Серия быстрых")
        case .fade: return tr("Длинная затухающая")
        }
    }
}

final class Profile {
    let key: String
    var effect: Effect { didSet { save() } }
    var level: Int { didSet { save() } }      // 1...4
    var count: Int { didSet { save() } }      // pulses in a series
    var gapMs: Int { didSet { save() } }      // pause between pulses of a series
    var fadeMs: Int { didSet { save() } }     // length of the fading effect
    var light: Bool { didSet { save() } }     // keyboard backlight effect

    init(key: String, effect: Effect, level: Int, count: Int, gapMs: Int, fadeMs: Int, light: Bool) {
        let d = UserDefaults.standard
        self.key = key
        self.effect = Effect(rawValue: d.object(forKey: key + ".effect") as? Int ?? effect.rawValue) ?? effect
        self.level = d.object(forKey: key + ".level") as? Int ?? level
        self.count = d.object(forKey: key + ".count") as? Int ?? count
        self.gapMs = d.object(forKey: key + ".gapMs") as? Int ?? gapMs
        self.fadeMs = d.object(forKey: key + ".fadeMs") as? Int ?? fadeMs
        self.light = d.object(forKey: key + ".light") as? Bool ?? light
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(effect.rawValue, forKey: key + ".effect")
        d.set(level, forKey: key + ".level")
        d.set(count, forKey: key + ".count")
        d.set(gapMs, forKey: key + ".gapMs")
        d.set(fadeMs, forKey: key + ".fadeMs")
        d.set(light, forKey: key + ".light")
    }
}

let enterP = Profile(key: "enter", effect: .fade,   level: 4, count: 3, gapMs: 55, fadeMs: 800, light: true)
let spaceP = Profile(key: "space", effect: .series, level: 3, count: 3, gapMs: 55, fadeMs: 500, light: true)
let otherP = Profile(key: "other", effect: .single, level: 1, count: 1, gapMs: 55, fadeMs: 300, light: false)

// Trackpad / system feedback
let touchP = Profile(key: "touch", effect: .single, level: 1, count: 1, gapMs: 55, fadeMs: 300, light: false)  // finger touches the trackpad
let zoomP  = Profile(key: "zoom",  effect: .single, level: 1, count: 1, gapMs: 55, fadeMs: 300, light: false)  // pinch-to-zoom ticks
let swipeP = Profile(key: "swipe", effect: .single, level: 3, count: 2, gapMs: 55, fadeMs: 400, light: false)  // multi-finger swipe

/// A zoom tick is played every time the pinch changes the scale by this many percent
var zoomStepPct: Int = UserDefaults.standard.object(forKey: "zoomStepPct") as? Int ?? 5 {
    didSet { UserDefaults.standard.set(zoomStepPct, forKey: "zoomStepPct") }
}
/// Ignore touches right after a key press – they are almost always palms resting on the trackpad
var touchIgnoreTyping: Bool = UserDefaults.standard.object(forKey: "touchIgnoreTyping") as? Bool ?? true {
    didSet { UserDefaults.standard.set(touchIgnoreTyping, forKey: "touchIgnoreTyping") }
}
/// A swipe is recognised once the fingers have moved this far, in percent of the trackpad size
var swipeThresholdPct: Int = UserDefaults.standard.object(forKey: "swipeThresholdPct") as? Int ?? 8 {
    didSet { UserDefaults.standard.set(swipeThresholdPct, forKey: "swipeThresholdPct") }
}
/// Which swipes count: 0 = three fingers, 1 = four fingers, 2 = three or four (a thumb often makes it four)
var swipeFingerMode: Int = UserDefaults.standard.object(forKey: "swipeFingerMode") as? Int ?? 2 {
    didSet { UserDefaults.standard.set(swipeFingerMode, forKey: "swipeFingerMode") }
}
/// Install new releases from GitHub by itself (otherwise only offer them in the menu)
var autoUpdate: Bool = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true {
    didSet { UserDefaults.standard.set(autoUpdate, forKey: "autoUpdate") }
}
var lastKeyTime: TimeInterval = 0        // system uptime of the last key press
var touchLastCount = 0                   // fingers on the trackpad in the previous frame
var swipeFingers = 0                     // finger count of the swipe being tracked (0 = none)
var swipeStartX: Float = 0, swipeStartY: Float = 0
var swipeFired = false                   // this swipe has already been announced
var swipeLostAt: TimeInterval = 0        // since when the swipe's finger count has been wrong (0 = it is right)
var zoomAccum: CGFloat = 0               // accumulated pinch scale since the last zoom tick
var lastTouchHaptic: TimeInterval = 0

var lightFadeMs: Int = UserDefaults.standard.object(forKey: "lightFadeMs") as? Int ?? 700 {
    didSet { UserDefaults.standard.set(lightFadeMs, forKey: "lightFadeMs") }
}
var appEnabled: Bool = UserDefaults.standard.object(forKey: "enabled") as? Bool ?? true {
    didSet { UserDefaults.standard.set(appEnabled, forKey: "enabled") }
}

// MARK: - Finger touch detection (private MultitouchSupport contact frames)

typealias MTContactCallback = @convention(c) (UnsafeRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

/// Called by MultitouchSupport on its own thread for every frame of finger data.
/// `data` is an array of MTTouch structs (96 bytes each). Per finger: the touch state is a 32-bit int at
/// offset 20 (0 not tracking, 1 start in range, 2 hover, 3 make touch, 4 touching, 5 break touch,
/// 6 linger, 7 out of range) and the normalised position (0...1 across the pad) are two floats at offset 32.
let touchCallback: MTContactCallback = { _, data, count, _, _ in
    var touching = Int(max(count, 0))
    var centerX: Float = 0, centerY: Float = 0
    var hasCenter = false
    if let data = data, count > 0 {
        var contact = 0
        var sumX: Float = 0, sumY: Float = 0
        var layoutOK = true
        for i in 0..<Int(count) {
            let base = i * 96
            let state = data.load(fromByteOffset: base + 20, as: Int32.self)
            if state < 0 || state > 7 { layoutOK = false; break }
            if state == 3 || state == 4 {
                contact += 1
                sumX += data.load(fromByteOffset: base + 32, as: Float.self)
                sumY += data.load(fromByteOffset: base + 36, as: Float.self)
            }
        }
        // If the struct layout ever changes, fall back to the plain finger count (and no swipes)
        if layoutOK {
            touching = contact
            if contact > 0 {
                centerX = sumX / Float(contact)
                centerY = sumY / Float(contact)
                hasCenter = centerX > -0.5 && centerX < 1.5 && centerY > -0.5 && centerY < 1.5   // false for NaN too
            }
        }
    }
    if touching > 0 && touchLastCount == 0 {
        DispatchQueue.main.async { handleTouchDown() }
    }
    touchLastCount = touching
    trackSwipe(fingers: touching, x: centerX, y: centerY, valid: hasCenter)
    return 0
}

/// Watches the centre of the fingers while 3 (or 4) are down and announces the swipe once it has
/// travelled far enough. Real fingers flicker (one lifts for a frame, a thumb joins), so the gesture is
/// only dropped after a short pause. Runs on the MultitouchSupport thread.
func trackSwipe(fingers: Int, x: Float, y: Float, valid: Bool) {
    let wanted: Bool
    switch swipeFingerMode {
    case 1:  wanted = fingers == 4
    case 2:  wanted = fingers == 3 || fingers == 4
    default: wanted = fingers == 3
    }
    let now = ProcessInfo.processInfo.systemUptime
    guard wanted, valid else {
        guard swipeFingers != 0 else { return }
        if fingers <= 1 || fingers >= 5 {            // the hand has left: the next swipe is a new one
            swipeFingers = 0; swipeFired = false; swipeLostAt = 0
        } else if swipeLostAt == 0 {
            swipeLostAt = now
        } else if now - swipeLostAt > 0.15 {
            swipeFingers = 0; swipeFired = false; swipeLostAt = 0
        }
        return
    }
    swipeLostAt = 0
    if swipeFingers == 0 {                           // a new gesture: start measuring here
        swipeFingers = fingers
        swipeStartX = x; swipeStartY = y
        swipeFired = false
        return
    }
    if swipeFingers != fingers {                     // a finger joined or left: the centre jumps, measure from here
        swipeFingers = fingers
        swipeStartX = x; swipeStartY = y
        return
    }
    if swipeFired { return }
    let dx = x - swipeStartX, dy = y - swipeStartY
    if (dx * dx + dy * dy).squareRoot() >= Float(max(swipeThresholdPct, 1)) / 100 {
        swipeFired = true
        DispatchQueue.main.async { handleSwipe() }
    }
}

// MARK: - Trackpad haptics (private MultitouchSupport + public fallback)

final class Haptics {
    private typealias ListFn    = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias GetIDFn   = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias CreateFn  = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias OpenFn    = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias ActuateFn = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32
    private typealias RegisterFn = @convention(c) (UnsafeRawPointer, MTContactCallback) -> Void
    private typealias StartFn   = @convention(c) (UnsafeRawPointer, Int32) -> Void

    private var actuator: UnsafeMutableRawPointer?
    private var actuateFn: ActuateFn?
    private var devices: CFArray?                    // keeps the device refs alive for the touch callback
    private let queue = DispatchQueue(label: "aitore.haptics")
    private var gen = 0
    private static let ids: [Int32] = [3, 4, 5, 6]   // light ... strong
    var hasPrivateActuator: Bool { actuator != nil }
    private(set) var hasTouchDetection = false

    init() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_NOW),
              let l = dlsym(h, "MTDeviceCreateList"),
              let g = dlsym(h, "MTDeviceGetDeviceID"),
              let c = dlsym(h, "MTActuatorCreateFromDeviceID"),
              let o = dlsym(h, "MTActuatorOpen"),
              let a = dlsym(h, "MTActuatorActuate") else { return }

        let list   = unsafeBitCast(l, to: ListFn.self)
        let getID  = unsafeBitCast(g, to: GetIDFn.self)
        let create = unsafeBitCast(c, to: CreateFn.self)
        let open   = unsafeBitCast(o, to: OpenFn.self)

        guard let rawArr = list() else { return }
        let arr = Unmanaged<CFArray>.fromOpaque(rawArr).takeRetainedValue()
        devices = arr

        for i in 0..<CFArrayGetCount(arr) {
            guard let dev = CFArrayGetValueAtIndex(arr, i) else { continue }
            var id: UInt64 = 0
            guard getID(dev, &id) == 0, let act = create(id) else { continue }
            if open(act) == 0 {
                actuator = act
                actuateFn = unsafeBitCast(a, to: ActuateFn.self)
                startTouchDetection(handle: h, device: dev)
                break
            }
        }
    }

    /// Subscribes to finger frames of the same trackpad that owns the actuator
    private func startTouchDetection(handle: UnsafeMutableRawPointer, device: UnsafeRawPointer) {
        guard let r = dlsym(handle, "MTRegisterContactFrameCallback"),
              let s = dlsym(handle, "MTDeviceStart") else { return }
        unsafeBitCast(r, to: RegisterFn.self)(device, touchCallback)
        unsafeBitCast(s, to: StartFn.self)(device, 0)
        hasTouchDetection = true
    }

    func id(_ level: Int) -> Int32 { Haptics.ids[min(max(level, 1), 4) - 1] }

    func fireNow(_ id: Int32) {
        if let act = actuator, let fn = actuateFn {
            _ = fn(act, id, 0, 0, 0)
        } else {
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            }
        }
    }

    /// List of (delay in seconds, strength) for the chosen effect
    private func steps(_ p: Profile) -> [(Double, Int32)] {
        var out: [(Double, Int32)] = []
        switch p.effect {
        case .off:
            break
        case .single:
            out.append((0, id(p.level)))
        case .series:
            for i in 0..<max(p.count, 1) {
                out.append((Double(i * p.gapMs) / 1000.0, id(p.level)))
            }
        case .fade:
            let total = Double(max(p.fadeMs, 100)) / 1000.0
            var t = 0.0
            while t < total {
                let prog = t / total
                let idx = Int((Double(p.level - 1) * (1.0 - prog)).rounded())
                out.append((t, Haptics.ids[max(0, min(3, idx))]))
                t += 0.018 + 0.07 * prog      // pulses get weaker and sparser
            }
        }
        return out
    }

    func play(_ p: Profile) {
        let s = steps(p)
        queue.async {
            self.gen += 1
            let g = self.gen
            for step in s {
                self.queue.asyncAfter(deadline: .now() + step.0) {
                    if g == self.gen { self.fireNow(step.1) }
                }
            }
        }
    }
}

// MARK: - Keyboard backlight (private CoreBrightness)

final class Backlight {
    private typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
    private typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float

    private typealias FastFn = @convention(c) (AnyObject, Selector, Float, Int32, Bool, UInt64) -> Bool

    private var client: NSObject?
    private var fastFn: FastFn?
    private var setFn: SetFn?
    private var getFn: GetFn?
    private let setSel = NSSelectorFromString("setBrightness:forKeyboard:")
    private let getSel = NSSelectorFromString("brightnessForKeyboard:")
    private let fastSel = NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")
    private var kbID: UInt64 = 1
    /// How long the light stays off before it comes back: the lamp needs a moment to go dark
    private let hold = 0.15
    private let queue = DispatchQueue(label: "aitore.backlight")
    private var gen = 0
    private var base: Float?
    var isAvailable: Bool { client != nil && setFn != nil && getFn != nil }

    init() {
        _ = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load()
        guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return }
        let c = cls.init()
        guard c.responds(to: setSel), c.responds(to: getSel) else { return }
        setFn = unsafeBitCast(class_getMethodImplementation(cls, setSel), to: SetFn.self)
        getFn = unsafeBitCast(class_getMethodImplementation(cls, getSel), to: GetFn.self)
        let idsSel = NSSelectorFromString("copyKeyboardBacklightIDs")
        if c.responds(to: idsSel),
           let ids = c.perform(idsSel)?.takeUnretainedValue() as? [NSNumber],
           let first = ids.first {
            kbID = first.uint64Value
        }
        // Private, so only with exactly the arguments we know
        if let m = class_getInstanceMethod(cls, fastSel), let t = method_getTypeEncoding(m),
           ["B@:fiBQ", "c@:ficQ"].contains(String(cString: t).filter { !$0.isNumber }) {
            fastFn = unsafeBitCast(method_getImplementation(m), to: FastFn.self)
        }
        client = c
    }

    /// Without macOS's own slow fade, which kept the light from ever going dark. `commit`: the level to stay at
    private func set(_ level: Float, commit: Bool = false) {
        guard let client = client else { return }
        if let f = fastFn { _ = f(client, fastSel, level, 0, commit, kbID) } else { _ = setFn?(client, setSel, level, kbID) }
    }

    /// Turns the backlight off at once, holds it there and fades it back in over fadeMs milliseconds
    func flash(fadeMs: Int) {
        guard isAvailable, let client = client, let getFn = getFn else { return }
        queue.async {
            self.gen += 1
            let g = self.gen
            if self.base == nil { self.base = getFn(client, self.getSel, self.kbID) }
            guard let base = self.base, base > 0.01 else { self.base = nil; return }
            self.set(0)
            let total = Double(max(fadeMs, 50)) / 1000.0
            let steps = max(Int(total / 0.016), 3)
            for i in 1...steps {
                self.queue.asyncAfter(deadline: .now() + self.hold + Double(i) * 0.016) {
                    guard g == self.gen else { return }
                    let p = Float(i) / Float(steps)
                    self.set(base * p, commit: i == steps)
                    if i == steps { self.base = nil }
                }
            }
        }
    }

    /// True when the backlight is at zero (turned off by the user or by ambient light), so there is nothing to dim
    var isOff: Bool {
        guard isAvailable, let client = client, let getFn = getFn else { return false }
        return queue.sync {
            let level = self.base ?? getFn(client, self.getSel, self.kbID)   // mid-fade: the level we return to
            return level <= 0.01
        }
    }

    /// On quit, restore the original brightness if we are in the middle of a fade
    func restore() {
        guard isAvailable else { return }
        queue.sync {
            self.gen += 1
            if let b = self.base {
                self.set(b, commit: true)
                self.base = nil
            }
        }
    }
}

// MARK: - Globals and key event tap

let haptics = Haptics()
let backlight = Backlight()
var tapRef: CFMachPort?

func trigger(_ p: Profile) {
    if p.effect != .off { haptics.play(p) }
    if p.light { backlight.flash(fadeMs: lightFadeMs) }
}

/// A finger has just touched the trackpad (main thread)
func handleTouchDown() {
    guard appEnabled, touchP.effect == .single else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if touchIgnoreTyping, now - lastKeyTime < 0.5 { return }   // palm resting while typing
    if now - lastTouchHaptic < 0.06 { return }                 // debounce flickering contacts
    lastTouchHaptic = now
    haptics.fireNow(haptics.id(touchP.level))
}

/// Pinch-to-zoom / smart zoom (main thread). Plays a click every `zoomStepPct` percent of scale change.
func handleZoom(_ e: NSEvent) {
    guard appEnabled, zoomP.effect == .single else { return }
    if e.type == .smartMagnify {                               // two-finger double tap
        haptics.fireNow(haptics.id(zoomP.level))
        return
    }
    if e.phase.contains(.began) { zoomAccum = 0 }
    zoomAccum += e.magnification
    let step = CGFloat(max(zoomStepPct, 1)) / 100
    if abs(zoomAccum) >= step {
        zoomAccum = zoomAccum.truncatingRemainder(dividingBy: step)
        haptics.fireNow(haptics.id(zoomP.level))
    }
}

/// A multi-finger swipe has just been recognised (main thread)
func handleSwipe() {
    guard appEnabled else { return }
    trigger(swipeP)
}

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
    case .keyDown:
        lastKeyTime = ProcessInfo.processInfo.systemUptime
        guard appEnabled, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { break }
        switch event.getIntegerValueField(.keyboardEventKeycode) {
        case 36, 76: trigger(enterP)           // Return and keypad Enter
        case 49: trigger(spaceP)               // Space
        default:
            if otherP.effect == .single { haptics.fireNow(haptics.id(otherP.level)) }
        }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}

// MARK: - Settings window

final class ClosureTarget: NSObject {
    let fn: () -> Void
    init(_ fn: @escaping () -> Void) { self.fn = fn }
    @objc func run() { fn() }
}

final class SettingsWindow {
    let window: NSWindow
    static let languageChanged = Notification.Name("AitoreLanguageChanged")
    private var targets: [ClosureTarget] = []
    private var selected = 1
    private let example = IslandExampleState()
    private let themeEditor = ThemeEditor()

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 700),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = tr("Aitore — Настройки")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)     // the glow is dark in the light theme too
        window.backgroundColor = GlowView.back
        build()
        window.center()
    }

    func show() {
        // Values may have changed elsewhere (the lyrics window has its own controls)
        if !window.isVisible { rebuild() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    private func bind<T: NSControl>(_ c: T, _ fn: @escaping () -> Void) -> T {
        let t = ClosureTarget(fn)
        targets.append(t)
        c.target = t
        c.action = #selector(ClosureTarget.run)
        return c
    }

    private func labelRow(_ title: String, _ control: NSView) -> NSStackView {
        let l = NSTextField(labelWithString: title)
        l.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let s = NSStackView(views: [l, control])
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = 8
        return s
    }

    private func slider(_ lo: Int, _ hi: Int, _ value: Int, unit: String, ticks: Bool = false,
                        _ set: @escaping (Int) -> Void) -> NSView {
        let s = NSSlider(value: Double(value), minValue: Double(lo), maxValue: Double(hi), target: nil, action: nil)
        if ticks {
            s.numberOfTickMarks = hi - lo + 1
            s.allowsTickMarkValuesOnly = true
        }
        s.widthAnchor.constraint(equalToConstant: 170).isActive = true
        let v = NSTextField(labelWithString: "\(value)\(unit)")
        v.widthAnchor.constraint(equalToConstant: 70).isActive = true
        bind(s) {
            let x = Int(s.doubleValue.rounded())
            v.stringValue = "\(x)\(unit)"
            set(x)
        }
        let row = NSStackView(views: [s, v])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func separator() -> NSView {
        let b = NSBox()
        b.boxType = .separator
        b.widthAnchor.constraint(equalToConstant: 424).isActive = true
        return b
    }

    private func vstack(_ views: [NSView]) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = 8
        return s
    }

    private func note(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = NSFont.systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        return l
    }

    /// Compact block: effect (off / single click), strength, test button + optional extra rows
    private func simpleSection(_ title: String, _ p: Profile, note hint: String? = nil, extra: [NSView] = []) -> NSView {
        let header = NSTextField(labelWithString: title)
        header.font = NSFont.boldSystemFont(ofSize: 14)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: [tr("Нет"), tr("Одиночный клик")])
        popup.selectItem(at: p.effect == .single ? 1 : 0)
        bind(popup) { p.effect = popup.indexOfSelectedItem == 1 ? .single : .off }

        let test = NSButton(title: tr("Проверить"), target: nil, action: nil)
        bind(test) { haptics.fireNow(haptics.id(p.level)) }

        var rows: [NSView] = [header]
        if let hint = hint { rows.append(note(hint)) }
        rows.append(labelRow(tr("Эффект"), popup))
        rows.append(labelRow(tr("Сила"), slider(1, 4, p.level, unit: " / 4", ticks: true) { p.level = $0 }))
        rows.append(contentsOf: extra)
        rows.append(test)
        return vstack(rows)
    }

    private func section(_ title: String, _ p: Profile, note hint: String? = nil) -> NSView {
        let header = NSTextField(labelWithString: title)
        header.font = NSFont.boldSystemFont(ofSize: 14)

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: Effect.allCases.map { $0.title })
        popup.selectItem(at: p.effect.rawValue)
        bind(popup) { p.effect = Effect(rawValue: popup.indexOfSelectedItem) ?? .off }

        let cb = NSButton(checkboxWithTitle: tr("Подсветка: гаснет и плавно загорается"), target: nil, action: nil)
        cb.state = p.light ? .on : .off
        bind(cb) { p.light = (cb.state == .on) }

        let test = NSButton(title: tr("Проверить"), target: nil, action: nil)
        bind(test) { trigger(p) }

        var rows: [NSView] = [header]
        if let hint = hint { rows.append(note(hint)) }
        rows.append(contentsOf: [
            labelRow(tr("Эффект"), popup),
            labelRow(tr("Сила"), slider(1, 4, p.level, unit: " / 4", ticks: true) { p.level = $0 }),
            labelRow(tr("Серия: число вибраций"), slider(1, 8, p.count, unit: "", ticks: true) { p.count = $0 }),
            labelRow(tr("Серия: пауза"), slider(20, 200, p.gapMs, unit: tr(" мс")) { p.gapMs = $0 }),
            labelRow(tr("Затухающая: длительность"), slider(200, 2000, p.fadeMs, unit: tr(" мс")) { p.fadeMs = $0 }),
            cb,
            test
        ])
        return vstack(rows)
    }

    /// One page of the tab view: the stack is pinned to the top-left corner of the page
    private func page(_ views: [NSView]) -> (view: NSView, size: NSSize) {
        let content = vstack(views)
        content.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        content.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView()
        holder.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: holder.topAnchor),
            content.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: holder.bottomAnchor)
        ])
        return (holder, content.fittingSize)
    }

    private func rebuild() {
        window.title = tr("Aitore — Настройки")
        targets.removeAll()
        build()
    }

    private func header(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = NSFont.boldSystemFont(ofSize: 13)
        return l
    }

    private func checkbox(_ title: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        return bind(b) { [unowned b] in set(b.state == .on) }
    }

    private func build() {
        // Tab 1: Enter and Space
        let keys = page([
            section("Enter", enterP), separator(),
            section(tr("Пробел"), spaceP)
        ])

        // Tab 2: all other keys + backlight timing
        let gh = NSTextField(labelWithString: tr("Подсветка"))
        gh.font = NSFont.boldSystemFont(ofSize: 14)
        let others = page([
            simpleSection(tr("Остальные клавиши"), otherP), separator(),
            vstack([
                gh,
                labelRow(tr("Время плавного возврата"), slider(100, 2000, lightFadeMs, unit: tr(" мс")) { lightFadeMs = $0 })
            ])
        ])

        // Tab 3: trackpad – touch and zoom
        let ignoreTyping = NSButton(checkboxWithTitle: tr("Не вибрировать во время печати (ладони)"), target: nil, action: nil)
        ignoreTyping.state = touchIgnoreTyping ? .on : .off
        bind(ignoreTyping) { touchIgnoreTyping = (ignoreTyping.state == .on) }

        let pad = page([
            simpleSection(tr("Касание трекпада"), touchP,
                          note: tr("Вибрация в момент, когда палец касается трекпада"),
                          extra: [ignoreTyping]),
            separator(),
            simpleSection(tr("Зум"), zoomP,
                          note: tr("Щелчки при увеличении щипком (и двойном касании двумя пальцами)"),
                          extra: [labelRow(tr("Щелчок каждые"), slider(2, 20, zoomStepPct, unit: " %") { zoomStepPct = $0 })])
        ])

        // Tab 4: multi-finger swipe – full set of effects
        let fingers = NSPopUpButton(frame: .zero, pullsDown: false)
        fingers.addItems(withTitles: [tr("3 пальца"), tr("4 пальца"), tr("3 или 4 пальца")])
        fingers.selectItem(at: min(max(swipeFingerMode, 0), 2))
        bind(fingers) { swipeFingerMode = fingers.indexOfSelectedItem }

        let swipe = page([
            section(tr("Свайп несколькими пальцами"), swipeP,
                    note: tr("Вибрация, когда вы проводите пальцами по трекпаду")),
            separator(),
            labelRow(tr("Сколько пальцев"), fingers),
            labelRow(tr("Порог движения"), slider(3, 30, swipeThresholdPct, unit: " %") { swipeThresholdPct = $0 })
        ])

        // Tab 5: music island
        let islandOn = NSButton(checkboxWithTitle: tr("Показывать островок у выреза экрана"), target: nil, action: nil)
        islandOn.state = islandEnabled ? .on : .off
        bind(islandOn) { island?.setEnabled(islandOn.state == .on) }
        let eq = NSPopUpButton(frame: .zero, pullsDown: false)
        eq.addItems(withTitles: EqMode.allCases.map { $0.title })
        eq.selectItem(at: eqMode.rawValue)
        bind(eq) {
            eqMode = EqMode(rawValue: eq.indexOfSelectedItem) ?? .audio
            island?.model.update()
        }
        let ip = IslandPrefs.shared
        // The example switches to the state that is being changed
        let showIsland = { [example] (expanded: Bool) in
            if example.expanded != expanded { example.expanded = expanded }
            island?.applySize()
        }
        var exampleViews: [NSView] = []
        if let isl = island {
            let v = NSHostingView(rootView: IslandExample(state: example, model: isl.model, notch: isl.notch))
            v.widthAnchor.constraint(equalToConstant: IslandExample.size.width).isActive = true
            exampleViews = [v]
        }
        let src = SourcePrefs.shared
        let barColors = NSPopUpButton(frame: .zero, pullsDown: false)
        barColors.addItems(withTitles: BarColors.allCases.map { $0.title })
        barColors.selectItem(at: ip.barColors.rawValue)
        bind(barColors) { [unowned barColors] in ip.barColors = BarColors(rawValue: barColors.indexOfSelectedItem) ?? .gradient }
        let lineColor = NSPopUpButton(frame: .zero, pullsDown: false)
        lineColor.addItems(withTitles: IslandLineColor.allCases.map { $0.title })
        lineColor.selectItem(at: ip.lineColor.rawValue)
        bind(lineColor) { [unowned lineColor] in ip.lineColor = IslandLineColor(rawValue: lineColor.indexOfSelectedItem) ?? .white; showIsland(true) }
        let resetIsland = NSButton(title: tr("Вернуть как было"), target: nil, action: nil)
        bind(resetIsland) { [weak self] in
            ip.reset()
            showIsland(true)
            DispatchQueue.main.async { self?.rebuild() }     // not while this button's action is running
        }
        let music = page(exampleViews + [
            vstack([
                note(tr("Показывает, что сейчас играет. Наведите мышь — откроется плеер.")),
                islandOn,
                labelRow(tr("Эквалайзер"), eq),
                labelRow(tr("Плавность"), slider(0, 100, eqSmoothness, unit: " %") {
                    eqSmoothness = $0
                    island?.model.update()
                }),
                note(tr("Слушает только плеер, а не все звуки Mac. На паузе захват полностью выключен.\n«По звуку» попросит доступ «Запись звука системы».")),
            ]),
            separator(),
            vstack([
                header(tr("Откуда брать музыку")),
                checkbox("Spotify", src.spotify) { src.spotify = $0 },
                checkbox("Apple Music", src.music) { src.music = $0 },
                checkbox(tr("Другие плееры: Яндекс Музыка, Tidal, Deezer…"), src.others) { src.others = $0 },
                checkbox(tr("Музыка в браузере"), src.browsers) { src.browsers = $0 },
                note(tr("Если играет несколько, показывается тот, что включили последним. Видео, звонки\nи подкасты не показываются. В браузере музыка узнаётся по артисту и альбому.")),
            ]),
            separator(),
            vstack([
                header(tr("Цвета из обложки")),
                labelRow(tr("Полоски эквалайзера"), barColors),
                checkbox(tr("Цвета полосок переливаются"), ip.barsFlow) { ip.barsFlow = $0 },
                checkbox(tr("Градиент на кнопках и ползунке"), ip.flowAll) { ip.flowAll = $0 },
                labelRow(tr("Скорость перелива"), slider(0, 100, ip.flowSpeed, unit: " %") { ip.flowSpeed = $0 }),
                note(tr("Если на обложке один цвет, берутся его оттенки. На паузе ничего не движется.")),
            ]),
            separator(),
            vstack([
                header(tr("Строка песни")),
                checkbox(tr("Показывать строку под кнопками"), ip.line) { ip.line = $0; showIsland(true) },
                labelRow(tr("Размер строки"), slider(IslandPrefs.lineSizeRange.lowerBound, IslandPrefs.lineSizeRange.upperBound, ip.lineSize, unit: " pt") {
                    ip.lineSize = $0; showIsland(true)
                }),
                labelRow(tr("Цвет строки"), lineColor),
                note(tr("Видна на раскрытом островке, если у текста песни есть тайм-коды.")),
            ]),
            separator(),
            vstack([
                header(tr("Свёрнутый")),
                labelRow(tr("Ширина по бокам выреза"), slider(IslandPrefs.earRange.lowerBound, IslandPrefs.earRange.upperBound, ip.ear, unit: " pt") {
                    ip.ear = $0; showIsland(false)
                }),
                labelRow(tr("Высота ниже выреза"), slider(IslandPrefs.extraRange.lowerBound, IslandPrefs.extraRange.upperBound, ip.extra, unit: " pt") {
                    ip.extra = $0; showIsland(false)
                }),
                header(tr("Раскрытый")),
                labelRow(tr("Ширина"), slider(IslandPrefs.widthRange.lowerBound, IslandPrefs.widthRange.upperBound, ip.width, unit: " pt") {
                    ip.width = $0; showIsland(true)
                }),
                labelRow(tr("Высота"), slider(IslandPrefs.heightRange.lowerBound, IslandPrefs.heightRange.upperBound, ip.height, unit: " pt") {
                    ip.height = $0; showIsland(true)
                }),
                note(tr("Пример наверху меняется сразу. Если кнопки не помещаются, островок сам станет шире.")),
            ]),
            separator(),
            vstack([header(tr("Кнопки"))] + IslandButton.allCases.map { b in
                let side = NSPopUpButton(frame: .zero, pullsDown: false)
                side.addItems(withTitles: IslandButton.Side.allCases.map { $0.title })
                side.selectItem(at: ip.side(b).rawValue)
                bind(side) { [unowned side] in
                    ip.setSide(b, IslandButton.Side(rawValue: side.indexOfSelectedItem) ?? b.defaultSide)
                    showIsland(true)
                }
                return labelRow(b.title, side)
            } + [
                labelRow(tr("Размер кнопок"), slider(IslandPrefs.scaleRange.lowerBound, IslandPrefs.scaleRange.upperBound, ip.buttonScale, unit: " %") {
                    ip.buttonScale = $0; showIsland(true)
                }),
                resetIsland,
            ])
        ])

        // Tab: lyrics window
        let lp = LyricsPrefs.shared
        let applyLyrics = { island?.model.lyricsWindow.applyPrefs() }
        let align = NSPopUpButton(frame: .zero, pullsDown: false)
        align.addItems(withTitles: [tr("По левому краю"), tr("По центру")])
        align.selectItem(at: lp.centered ? 1 : 0)
        bind(align) { [unowned align] in lp.centered = align.indexOfSelectedItem == 1 }
        let fonts = NSPopUpButton()
        fonts.addItems(withTitles: [tr("Обычный"), tr("Под жанр песни")])
        fonts.menu?.addItem(.separator())
        let choices = [SongFont.usual, SongFont.byGenre, "-"] + SongFont.all.filter { NSFont(name: $0.name, size: 14) != nil }.map { f in
            // Every name is written in its own font
            fonts.addItem(withTitle: f.title)
            fonts.lastItem?.attributedTitle = NSAttributedString(string: f.title, attributes: [.font: NSFont(name: f.name, size: 16)!])
            return f.name
        }
        fonts.selectItem(at: choices.firstIndex(of: lp.font) ?? 0)
        bind(fonts) { [unowned fonts] in lp.font = choices[max(fonts.indexOfSelectedItem, 0)] }
        let simple = NSPopUpButton()
        simple.addItems(withTitles: LyricsBackdrop.simple.map { $0.title })
        simple.selectItem(at: LyricsBackdrop.simple.firstIndex(of: lp.simple) ?? 0)
        bind(simple) { [unowned simple] in lp.simple = LyricsBackdrop.simple[max(simple.indexOfSelectedItem, 0)] }
        let picks: [NSView] = LyricsBackdrop.drawn.map { b -> NSView in
            checkbox(b.title, lp.shapes & b.bit != 0) { on in lp.shapes = on ? lp.shapes | b.bit : lp.shapes & ~b.bit }
        }
        let openLyrics = NSButton(title: tr("Показать / скрыть окно"), target: nil, action: nil)
        bind(openLyrics) { island?.model.lyricsWindow.toggle() }
        let resetLyrics = NSButton(title: tr("Вернуть как было"), target: nil, action: nil)
        bind(resetLyrics) { [weak self] in
            lp.reset(); applyLyrics()
            DispatchQueue.main.async { self?.rebuild() }
        }
        let lyricsPage = page([
            vstack([
                header(tr("Окно с текстом песни")),
                note(tr("Открывается кнопкой TT в островке. Тяните за край или угол, чтобы изменить\nразмер окна, и за текст, чтобы его передвинуть. Щипок на трекпаде меняет размер букв.")),
                openLyrics,
                labelRow(tr("Размер текста"), slider(12, 48, Int(lp.fontSize), unit: " pt") { lp.fontSize = Double($0) }),
                labelRow(tr("Непрозрачность фона"), slider(0, 100, Int((lp.opacity * 100).rounded()), unit: " %") { lp.opacity = Double($0) / 100 }),
                note(tr("0 % — фона нет, виден только светящийся текст. Наведите мышь на текст,\nчтобы появились рамка и кнопки.")),
                labelRow(tr("Свечение строки"), slider(0, 100, Int((lp.glow * 100).rounded()), unit: " %") { lp.glow = Double($0) / 100 }),
                labelRow(tr("Скругление углов"), slider(0, 40, Int(lp.corner), unit: " pt") { lp.corner = Double($0); applyLyrics() }),
                labelRow(tr("Выравнивание"), align),
                labelRow(tr("Шрифт текста"), fonts),
                note(tr("Один для караоке, экрана блокировки и строки в островке. «Под жанр песни» сам\nвыбирает шрифт по жанру артиста. Если в шрифте нет нужной буквы, строка пишется обычным.")),
                checkbox(tr("Текущая строка в цвет обложки"), lp.accentLine) { lp.accentLine = $0 },
                checkbox(tr("Разноцветные строки, если обложка разноцветная"), lp.rainbow) { lp.rainbow = $0 },
                checkbox(tr("Держать поверх всех окон"), lp.onTop) { lp.onTop = $0; applyLyrics() },
            ]),
            separator(),
            vstack([
                header(tr("Фон под музыку")),
                note(tr("Отметьте один фон или несколько: они рисуются вместе.")),
                vstack(picks),
                labelRow(tr("Если ничего не отмечено"), simple),
                labelRow(tr("Точки"), slider(0, 100, Int(lp.dots), unit: " %") { lp.dots = Double($0) }),
                labelRow(tr("Количество тумана"), slider(0, 100, Int(lp.mistAmount), unit: " %") { lp.mistAmount = Double($0) }),
                labelRow(tr("Скорость тумана"), slider(0, 100, Int(lp.mistMotion), unit: " %") { lp.mistMotion = Double($0) }),
                labelRow(tr("Движение точек"), slider(0, 100, Int(lp.mistDance), unit: " %") { lp.mistDance = Double($0) }),
                checkbox(tr("Волны по точкам"), lp.wavesOn) { lp.wavesOn = $0 },
                labelRow(tr("Сила волн"), slider(5, 100, Int(lp.mistWaves), unit: " %") { lp.mistWaves = Double($0) }),
                checkbox(tr("Пульсация точек"), lp.pulseOn) { lp.pulseOn = $0 },
                labelRow(tr("Сила пульсации"), slider(5, 100, Int(lp.mistPulse), unit: " %") { lp.mistPulse = Double($0) }),
                labelRow(tr("Смена цвета"), slider(0, 100, Int(lp.mistPace), unit: " %") { lp.mistPace = Double($0) }),
                note(tr("Всё это — для фонов из точек. Цвета берутся с обложки и меняются\nне спеша, 0 % — не меняются. На паузе всё замирает.")),
            ]),
            separator(),
            vstack([
                header(tr("Как фон слушает музыку")),
                checkbox(tr("Туман слушает музыку"), lp.listens) { lp.listens = $0 },
                labelRow(tr("Общая сила"), slider(0, 100, Int(lp.hearAll), unit: " %") { lp.hearAll = Double($0) }),
                labelRow(tr("Голос и мелодия"), slider(0, 100, Int(lp.hearVoice), unit: " %") { lp.hearVoice = Double($0) }),
                labelRow(tr("Басы"), slider(0, 100, Int(lp.hearBass), unit: " %") { lp.hearBass = Double($0) }),
                labelRow(tr("Барабаны"), slider(0, 100, Int(lp.hearHits), unit: " %") { lp.hearHits = Double($0) }),
                labelRow(tr("Шум"), slider(0, 100, Int(lp.hearHigh), unit: " %") { lp.hearHigh = Double($0) }),
                note(tr("Главное — голос, без него мелодия: светлая лента идёт вверх и вниз за нотами.\nНа шуме частицы опускаются сверху. Нужен доступ «Запись звука системы».")),
            ]),
            separator(),
            vstack([
                header(tr("Караоке")),
                labelRow(tr("Сдвиг строк"), slider(-3000, 3000, lp.offsetMs, unit: tr(" мс")) { lp.offsetMs = $0; applyLyrics() }),
                checkbox(tr("Подстраивать строки под голос (пробно)"), lp.toVoice) { lp.toVoice = $0 },
                note(tr("Если строки загораются поздно, двигайте вправо, если рано — влево.\nНажмите на строку, чтобы перемотать песню к ней.")),
            ]),
            resetLyrics,
        ])

        // Tab 6: voice assistant (Spotify Web API login)
        let api = SpotifyAPI.shared
        let idField = NSTextField(string: api.clientID)
        idField.placeholderString = tr("Client ID из Spotify Developer")
        idField.widthAnchor.constraint(equalToConstant: 250).isActive = true
        idField.cell?.sendsActionOnEndEditing = true
        bind(idField) { api.clientID = idField.stringValue }
        let redirect = NSTextField(string: SpotifyAPI.redirectURI)
        redirect.isEditable = false
        redirect.isSelectable = true
        redirect.widthAnchor.constraint(equalToConstant: 250).isActive = true
        let status = NSTextField(labelWithString: "")
        let loginBtn = NSButton(title: "", target: nil, action: nil)
        let refresh = {
            if api.isLoggedIn {
                status.stringValue = tr("Spotify: вход выполнен ✓")
                loginBtn.title = tr("Выйти из Spotify")
            } else {
                status.stringValue = tr("Spotify: не подключён") + (api.lastError.map { " (\($0))" } ?? "")
                loginBtn.title = tr("Войти в Spotify…")
            }
        }
        bind(loginBtn) {
            api.clientID = idField.stringValue
            if api.isLoggedIn { api.logout() } else { api.login() }
        }
        api.onChange = { DispatchQueue.main.async { refresh() } }
        refresh()
        // Optional: Claude for free-form requests
        let brain = ClaudeBrain.shared
        let ch = NSTextField(labelWithString: tr("Умный помощник (по желанию)"))
        ch.font = NSFont.boldSystemFont(ofSize: 13)
        let keyField = NSSecureTextField(string: "")
        keyField.placeholderString = brain.isOn ? tr("ключ сохранён — вставьте новый, чтобы заменить") : tr("sk-or-… или sk-ant-…")
        keyField.widthAnchor.constraint(equalToConstant: 250).isActive = true
        keyField.cell?.sendsActionOnEndEditing = true
        let brainStatus = NSTextField(labelWithString: brain.isOn ? tr("%@: включён ✓", "\(brain.providerName)") : tr("Выключен (работает простой разбор фраз)"))
        let saveKey = { (text: String) in
            guard ClaudeBrain.cleanKey(text) != nil else {
                keyField.stringValue = ""
                brainStatus.stringValue = tr("Это не ключ: он начинается с sk-or- или sk-ant-. Скопируйте его целиком")
                return
            }
            brain.apiKey = text
            keyField.stringValue = ""
            keyField.placeholderString = tr("ключ сохранён — вставьте новый, чтобы заменить")
            brainStatus.stringValue = tr("%@: включён ✓", "\(brain.providerName)")
        }
        bind(keyField) { if !keyField.stringValue.isEmpty { saveKey(keyField.stringValue) } }
        let pasteKey = NSButton(title: tr("Вставить"), target: nil, action: nil)
        bind(pasteKey) { saveKey(NSPasteboard.general.string(forType: .string) ?? "") }
        let keyRow = NSStackView(views: [keyField, pasteKey])
        keyRow.spacing = 8
        let removeKey = NSButton(title: tr("Удалить ключ"), target: nil, action: nil)
        bind(removeKey) {
            brain.apiKey = nil
            keyField.placeholderString = tr("sk-or-… или sk-ant-…")
            brainStatus.stringValue = tr("Выключен (работает простой разбор фраз)")
        }

        let voicePage = page([
            vstack([
                note(tr("Кнопка с микрофоном в островке. Скажите: «включи альбом Master of Puppets»,\n«поставь плейлист для учёбы», «включи артиста Metric», «пауза», «дальше».")),
                note(tr("Речь распознаёт macOS. Spotify нужен только для поиска — один раз:")),
                note(tr("1. Откройте developer.spotify.com → Dashboard → Create app.\n2. В Redirect URIs добавьте адрес ниже, отметьте Web API, сохраните.\n3. Скопируйте Client ID сюда и нажмите «Войти в Spotify».")),
                labelRow("Redirect URI", redirect),
                labelRow("Client ID", idField),
                loginBtn,
                status,
            ]),
            separator(),
            vstack([
                checkbox(tr("Переспрашивать, если не ясно, какой трек нужен"), SpotifyAPI.asks) { SpotifyAPI.asks = $0 },
                note(tr("На островке появятся варианты, и сразу включится микрофон: скажите «вторую»,\nназовите исполнителя или нажмите. Без ответа включится первый.")),
            ]),
            separator(),
            vstack([
                ch,
                note(tr("С ключом Anthropic понимает свободные просьбы («поставь что-нибудь бодрое»,\n«что сейчас играет?»), помнит последние команды и отвечает текстом.\nБесплатно: ключ OpenRouter (openrouter.ai → Keys), бесплатные модели с лимитами.\nПлатно: ключ Anthropic (platform.claude.com) — Claude Haiku 5.5.\nКлюч хранится в связке ключей macOS.")),
                labelRow(tr("API-ключ"), keyRow),
                removeKey,
                brainStatus,
            ])
        ])

        // Lyrics themes
        var themeViews: [NSView] = []
        if let isl = island {
            themeViews = [NSHostingView(rootView: ThemesPage(editor: themeEditor, spotify: isl.model.spotify))]
        }
        let themesPage = page(themeViews)

        var lockViews: [NSView] = []
        if let isl = island {
            lockViews = [NSHostingView(rootView: LockPage(spotify: isl.model.spotify) { isl.model.lockScreen.tryOut() })]
        }
        let lockPage = page(lockViews)

        let supportPage = page([NSHostingView(rootView: SupportPage())])

        let lang = NSPopUpButton(frame: .zero, pullsDown: false)
        lang.addItems(withTitles: Language.allCases.map { $0.title })
        lang.selectItem(at: Language.chosen.rawValue)
        bind(lang) { [weak self, unowned lang] in
            Language.chosen = Language(rawValue: lang.indexOfSelectedItem) ?? .system
            NotificationCenter.default.post(name: SettingsWindow.languageChanged, object: nil)
            DispatchQueue.main.async { self?.rebuild() }       // not while this popup's action is running
        }
        // Read from the system: it can be changed in its own settings too
        let startup: [NSView] = Startup.supported ? [checkbox(tr("Открывать при входе в систему"), Startup.isOn) { Startup.set($0) }] : []
        let counted: [NSView] = Counter.address.isEmpty ? [] : [
            checkbox(tr("Считать меня среди тех, кто пользуется Aitore"), Counter.isOn) { Counter.isOn = $0 },
            note(tr("Раз в 10 минут отправляется случайный номер, придуманный на этом Mac.\nНи имени, ни музыки, ни чего-либо ещё.")),
        ]
        let welcome = NSButton(title: tr("Показать знакомство"), target: nil, action: nil)
        bind(welcome) { Welcome.show() }
        let languagePage = page([
            labelRow(tr("Язык приложения"), lang),
            note(tr("Голосовые команды тоже распознаются на выбранном языке.")),
        ] + startup + counted + [
            welcome,
            note(tr("Версия %@", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")),
        ])

        let split = SettingsSplitView(sections: [
            .group(tr("Вибрация")),
            .init(title: tr("Enter и пробел"), symbol: "return", page: keys.view),
            .init(title: tr("Клавиши"), symbol: "keyboard", page: others.view),
            .init(title: tr("Трекпад"), symbol: "hand.tap", page: pad.view),
            .init(title: tr("Свайп"), symbol: "hand.draw", page: swipe.view),
            .group(tr("Музыка")),
            .init(title: tr("Островок"), symbol: "music.note", page: music.view),
            .init(title: tr("Текст песни"), symbol: "text.quote", page: lyricsPage.view),
            .init(title: tr("Темы караоке"), symbol: "sparkles", page: themesPage.view),
            .init(title: tr("Экран блокировки"), symbol: "lock.fill", page: lockPage.view),
            .init(title: tr("Голос"), symbol: "mic", page: voicePage.view),
            .group("Aitore"),
            .init(title: Language.isEnglish ? "Language · Язык" : "Язык · Language", symbol: "globe", page: languagePage.view),
            .init(title: tr("Поддержать"), symbol: "heart.fill", page: supportPage.view),
        ], selected: selected)
        split.onSelect = { [weak self] in self?.selected = $0 }

        // Keep the size the user chose when the pages are rebuilt
        let size = window.contentView is SettingsSplitView ? window.contentRect(forFrameRect: window.frame).size : nil
        let w = SettingsSplitView.sidebarWidth + 24
            + ([keys, others, pad, swipe, music, lyricsPage, themesPage, lockPage, voicePage, languagePage, supportPage].map { $0.size.width }.max() ?? 540)
        window.contentView = split
        window.contentMinSize = NSSize(width: w, height: 420)
        window.setContentSize(size ?? NSSize(width: w, height: 680))
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var retryTimer: Timer?
    private var settings: SettingsWindow?
    private var enabledItem: NSMenuItem!
    private var keysItem: NSMenuItem!
    private var inputMonitoringItem: NSMenuItem!
    private var backlightItem: NSMenuItem!
    private var updateItem: NSMenuItem!
    private var installItem: NSMenuItem!
    private var autoUpdateItem: NSMenuItem!
    private var zoomMonitor: Any?
    private var updateTimer: Timer?
    private var updater: Updater!

    /// The island with equalizer bars cut out of it; a template, so macOS colours it for light and dark
    static func menuIcon() -> NSImage {
        let i = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            let p = NSBezierPath(roundedRect: NSRect(x: 1, y: 1.5, width: 18, height: 13), xRadius: 4.5, yRadius: 4.5)
            p.append(NSBezierPath(rect: NSRect(x: 1, y: 9, width: 18, height: 5.5)))       // flat top, like the notch
            p.windingRule = .nonZero
            NSColor.black.setFill()
            p.fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            for (k, h) in [4.0, 8, 5.5, 3].enumerated() {
                NSBezierPath(roundedRect: NSRect(x: 4.1 + Double(k) * 3.4, y: 8 - h / 2, width: 1.7, height: h), xRadius: 0.85, yRadius: 0.85).fill()
            }
            return true
        }
        i.isTemplate = true
        return i
    }

    /// A menu bar app has no visible main menu, but ⌘V, ⌘C, ⌘A… in text fields and ⌘W come from it
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let edit = NSMenu(title: tr("Правка"))
        edit.addItem(withTitle: tr("Отменить"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: tr("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Скопировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let win = NSMenu(title: tr("Окно"))
        win.addItem(withTitle: tr("Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for m in [NSMenu(title: "Aitore"), edit, win] {
            let item = NSMenuItem(title: m.title, action: nil, keyEquivalent: "")
            item.submenu = m
            main.addItem(item)
        }
        return main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = AppDelegate.makeMainMenu()
        statusItem.button?.image = AppDelegate.menuIcon()
        statusItem.button?.setAccessibilityLabel("Aitore")

        updater = Updater(autoInstall: { autoUpdate }, quit: { NSApp.terminate(nil) })
        updater.onChange = { [weak self] in self?.refreshUpdateItem() }
        updater.onInstallFailed = { UpdateNotices.shared.failed($0, $1) }
        UpdateNotices.shared.start()
        if let v = updater.justInstalled { UpdateNotices.shared.installed(v) }

        buildMenu()
        NotificationCenter.default.addObserver(forName: SettingsWindow.languageChanged, object: nil, queue: .main) { [weak self] _ in
            NSApp.mainMenu = AppDelegate.makeMainMenu()
            self?.buildMenu()
        }

        // Look for a new release shortly after launch and then every 6 hours
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.updater.check() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.updater.check()
        }

        // Pinch-to-zoom events from every app (gesture events don't need Input Monitoring)
        zoomMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.magnify, .smartMagnify]) { handleZoom($0) }

        Welcome.afterHello { island = IslandController() }
        Counter.shared.start()

        startTap()
        refreshKeysItem()
        // Not on top of macOS asking for access to the keyboard: the app starts anew after that
        if tapRef != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if !Welcome.isOn { Startup.askOnce() } } }
        Startup.onChange = { [weak self] in self?.startupItem?.state = Startup.isOn ? .on : .off }
        if tapRef == nil {
            if !Welcome.isOn { CGRequestListenEventAccess() }
            retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
                self?.startTap()
                guard tapRef != nil else { return }
                t.invalidate()
                self?.refreshKeysItem()
                // Input Monitoring granted while the app was running: key events only reach a fresh process
                self?.relaunch()
            }
        }
        Welcome.showIfNew()
    }

    private var startupItem: NSMenuItem?

    /// Again when the language changes
    private func buildMenu() {
        func add(_ to: NSMenu, _ title: String, _ symbol: String?, _ action: Selector? = nil, key: String = "", on: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.target = self
            i.isEnabled = action != nil
            i.state = on ? .on : .off
            // macOS draws symbols of its own next to some items: with one for each the titles stay in line
            i.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            to.addItem(i)
            return i
        }
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let sub = NSMenu(), i = add(menu, title, symbol)
            sub.autoenablesItems = false
            i.isEnabled = true
            i.submenu = sub
            return sub
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        // What the user has to do something about comes first and only while it is so
        if Bundle.main.bundlePath.contains("/AppTranslocation/") {
            _ = add(menu, tr("Запущено из «Загрузок» — перенесите в «Программы»"), "exclamationmark.triangle")
        }
        inputMonitoringItem = add(menu, tr("Дать доступ к клавишам…"), "exclamationmark.triangle", #selector(openInputMonitoring))
        installItem = add(menu, "", "arrow.down.circle", #selector(updateAction))
        enabledItem = add(menu, tr("Вибрация"), "hand.tap", #selector(toggleEnabled), on: appEnabled)
        startupItem = Startup.supported ? add(menu, tr("Открывать при входе"), "power", #selector(toggleStartup), on: Startup.isOn) : nil
        _ = add(menu, tr("Настройки…"), "gearshape", #selector(openSettings), key: ",")

        menu.addItem(.separator())
        let updates = submenu(tr("Обновления"), "arrow.triangle.2.circlepath")
        updateItem = add(updates, "", nil, #selector(updateAction))
        updates.addItem(.separator())
        autoUpdateItem = add(updates, tr("Обновлять автоматически"), nil, #selector(toggleAutoUpdate), on: autoUpdate)
        _ = add(updates, tr("Уведомлять об обновлениях"), nil, #selector(toggleNotices), on: UpdateNotices.shared.enabled)
        refreshUpdateItem()

        let state = submenu(tr("Состояние"), "info.circle")
        keysItem = add(state, "", nil)
        _ = add(state, haptics.hasPrivateActuator ? tr("Вибрация: прямой доступ к трекпаду") : tr("Вибрация: fallback (только при касании трекпада)"), nil)
        _ = add(state, haptics.hasTouchDetection ? tr("Касание трекпада: определяется") : tr("Касание трекпада: недоступно"), nil)
        backlightItem = add(state, "", nil)
        refreshBacklightItem()
        refreshKeysItem()

        menu.addItem(.separator())
        add(menu, tr("Выйти"), "xmark.rectangle", #selector(NSApplication.terminate(_:)), key: "q").target = NSApp
        menu.delegate = self
        statusItem.menu = menu
    }

    private func refreshKeysItem() {
        let ok = tapRef != nil
        keysItem.title = ok ? tr("Клавиши: слежение работает") : tr("Клавиши: нет доступа Input Monitoring")
        inputMonitoringItem.isHidden = ok
    }

    /// The backlight level changes with ambient light and the brightness keys, so read it each time the menu opens
    private func refreshBacklightItem() {
        if !backlight.isAvailable {
            backlightItem.title = tr("Подсветка: недоступна")
        } else if backlight.isOff {
            backlightItem.title = tr("Подсветка: выключена — включите её, чтобы был эффект")
        } else {
            backlightItem.title = tr("Подсветка: работает")
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshBacklightItem()
        startupItem?.state = Startup.isOn ? .on : .off
    }

    @objc private func openInputMonitoring() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Starts a fresh copy of this app and quits (not possible from a translocated or unbundled copy)
    private func relaunch() {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app"), !path.contains("/AppTranslocation/") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; open \"$0\"", path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return }
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        backlight.restore()
    }

    @objc private func toggleEnabled() {
        appEnabled.toggle()
        enabledItem.state = appEnabled ? .on : .off
    }

    @objc private func updateAction() {
        if case .available = updater.state { updater.install() } else { updater.check() }
    }

    @objc private func toggleAutoUpdate() {
        autoUpdate.toggle()
        autoUpdateItem.state = autoUpdate ? .on : .off
    }

    @objc private func toggleStartup() { Startup.set(!Startup.isOn) }

    @objc private func toggleNotices(_ item: NSMenuItem) {
        UpdateNotices.shared.enabled.toggle()
        item.state = UpdateNotices.shared.enabled ? .on : .off
    }

    private func refreshUpdateItem() {
        let v = updater.currentVersion
        var title = tr("Проверить обновления…")
        var enabled = true
        switch updater.state {
        case .idle:               title = tr("Версия %@ — проверить обновления…", "\(v)")
        case .checking:           title = tr("Проверяю обновления…"); enabled = false
        case .upToDate:           title = tr("Версия %@ — обновлений нет", "\(v)")
        case .available(let n):   title = tr("Установить обновление %@…", "\(n)")
        case .working(let n):     title = tr("Устанавливаю обновление %@…", "\(n)"); enabled = false
        case .failed(let m):      title = tr("Обновление: %@ — повторить", "\(m)")
        case .disabled(let m):    title = tr("Обновления отключены: %@", "\(m)"); enabled = false
        }
        updateItem.title = title
        updateItem.isEnabled = enabled
        // An update that waits, or is on its way, is not hidden in the submenu
        installItem.title = title
        installItem.isEnabled = enabled
        switch updater.state {
        case .available, .working: installItem.isHidden = false
        default: installItem.isHidden = true
        }
    }

    @objc private func openSettings() {
        if settings == nil { settings = SettingsWindow() }
        settings?.show()
    }

    private func startTap() {
        guard tapRef == nil, CGPreflightListenEventAccess() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .listenOnly,
                                          eventsOfInterest: mask,
                                          callback: tapCallback,
                                          userInfo: nil) else { return }
        tapRef = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }
}

Keychain.serve(CommandLine.arguments)
Welcome.decide()            // before anything writes a setting
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
