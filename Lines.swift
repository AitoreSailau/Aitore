import Cocoa
import SwiftUI

// MARK: - The moving lines of the lyrics
//
// Every line is a layer with a picture that is drawn once. When the next line is sung the app only
// sets new positions and opacities; Core Animation moves everything in the render server. (The same
// thing in SwiftUI laid out the whole window for every frame of every scroll.)

struct LineStyle: Equatable {
    var theme: LyricsTheme
    var fontSize: CGFloat
    var centered: Bool
    var synced: Bool
    var colors: [NSColor]        // of the lines in turn, usually one
    var current: NSColor?        // of the line being sung, nil: its own
    var past: Double             // opacities
    var next: Double
    var glow: Double             // 0...1
    var glowColor: NSColor?      // nil: the colour of the line
    var edge: Double             // 0...1, dark edge when there is no background
    var fonts = LineFonts.same
    var genre = ""
}

struct LinesView: NSViewRepresentable {
    let lines: [Lyrics.Line]
    let current: Int
    let style: LineStyle
    /// On the lock screen: the window can't be dragged and pinching changes nothing; after scrolling the
    /// lines glide back by themselves once the mouse has rested
    var fixed = false
    let onTap: (Lyrics.Line) -> Void

    func makeNSView(context: Context) -> LinesNSView { LinesNSView(frame: .zero) }
    func updateNSView(_ v: LinesNSView, context: Context) {
        v.onTap = onTap
        v.fixed = fixed
        v.set(lines: lines, current: current, style: style)
    }
}

final class LinesNSView: NSView {
    private final class Item {
        let line: Lyrics.Line
        let layout: LetterLayout
        let holder = CALayer()       // position and scale
        let halo = CALayer()         // the wide part of the glow, behind the text
        let text = CALayer()
        let extras = CALayer()
        var y: CGFloat = 0
        var drawn: NSColor?          // colour of the picture in `text`
        init(_ l: Lyrics.Line, _ layout: LetterLayout) { line = l; self.layout = layout }
    }

    var onTap: ((Lyrics.Line) -> Void)?
    var fixed = false
    private var goBack: Timer?
    static let rest: TimeInterval = 6
    private var lines: [Lyrics.Line] = []
    private var current = -1
    private var style: LineStyle?
    private var items: [Item] = []
    private let content = CALayer()
    /// The lines fade out at the top and bottom instead of being cut
    private let fade = CAGradientLayer()
    private var offset: CGFloat = 0          // how far the lines are scrolled up
    private var height: CGFloat = 0
    private var builtWidth: CGFloat = 0
    private var scrolledAt = Date.distantPast
    private static let margin: CGFloat = 20

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        layer?.addSublayer(content)
        fade.colors = [0, 1, 1, 0].map { CGColor(gray: 0, alpha: $0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func set(lines l: [Lyrics.Line], current c: Int, style s: LineStyle) {
        let relayout = l != lines || s.theme != style?.theme || s.fontSize != style?.fontSize || s.centered != style?.centered
            || s.fonts != style?.fonts || (s.fonts == .song && s.genre != style?.genre)
        let sameSong = l == lines
        let restyle = s != style, moved = c != current
        lines = l; current = c; style = s
        updateFade()
        if relayout { build(keepOffset: sameSong) }
        else if restyle || moved { apply(animated: true, scroll: moved) }
    }

    private func updateFade() {
        let on = bounds.height > 0
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if on {
            let part = min(28 / bounds.height, 0.3)
            fade.frame = bounds
            fade.locations = [0, NSNumber(value: Double(part)), NSNumber(value: Double(1 - part)), 1]
        }
        if (layer?.mask != nil) != on { layer?.mask = on ? fade : nil }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        updateFade()
        if abs(bounds.width - builtWidth) >= 1 { build(keepOffset: true) } else { apply(animated: false, scroll: true) }
    }

    /// While the window is being resized the lines are laid out without snow and hats, which is much
    /// faster; they come back when the mouse is released
    static var resizing = false {
        didSet { if !resizing, oldValue { NotificationCenter.default.post(name: resized, object: nil) } }
    }
    private static let resized = Notification.Name("AitoreLyricsResized")
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        guard window != nil else { goBack?.invalidate(); goBack = nil; return }
        observer = NotificationCenter.default.addObserver(forName: Self.resized, object: nil, queue: .main) { [weak self] _ in
            self?.build(keepOffset: true)
        }
    }
    deinit { goBack?.invalidate(); if let o = observer { NotificationCenter.default.removeObserver(o) } }

    // MARK: Building

    private func build(keepOffset: Bool) {
        guard let s = style, bounds.width > 60, bounds.height > 0 else { return }
        var theme = s.theme
        if Self.resizing { theme.textSnow = .none; theme.letterHatAmount = 0 }
        builtWidth = bounds.width
        CATransaction.begin(); CATransaction.setDisableActions(true)
        items.forEach { $0.holder.removeFromSuperlayer() }
        var y: CGFloat = 20
        let looks = LineLook.cast(lines.map { $0.text }, mode: s.fonts, genre: s.genre)
        items = zip(lines, looks).map { line, look in
            let text = line.text.isEmpty ? "♪" : line.text
            let l = LetterLayout.make(text, theme: theme, fontSize: s.fontSize, width: bounds.width - 2 * Self.margin, centered: s.centered, look: look)
            let i = Item(line, l)
            i.y = y
            y += l.size.height + s.fontSize * 0.55
            i.holder.anchorPoint = CGPoint(x: s.centered ? 0.5 : 0, y: 0.5)
            i.holder.bounds = CGRect(origin: .zero, size: l.size)
            i.holder.position = CGPoint(x: s.centered ? bounds.width / 2 : Self.margin, y: i.y + l.size.height / 2)
            for sub in [i.halo, i.text, i.extras] {
                sub.frame = CGRect(origin: .zero, size: l.size).insetBy(dx: -l.pad, dy: -l.pad)
                sub.contentsScale = 2
                i.holder.addSublayer(sub)
            }
            i.halo.isHidden = true
            content.addSublayer(i.holder)
            return i
        }
        height = y + 60
        if !keepOffset { offset = 0; scrolledAt = .distantPast }
        CATransaction.commit()
        apply(animated: false, scroll: true)
    }

    // MARK: State

    private func apply(animated: Bool, scroll: Bool) {
        guard let s = style, !items.isEmpty else { return }
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.55)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 0.9, 0.3, 1))
        } else {
            CATransaction.setDisableActions(true)
        }
        // The line being sung in the middle; after scrolling by hand it is left alone for a while
        let old = offset
        if scroll, s.synced, items.indices.contains(current), Date().timeIntervalSince(scrolledAt) > (goBack == nil ? 4 : .infinity) {
            let i = items[current]
            offset = i.y + i.layout.size.height / 2 - bounds.height / 2
        }
        content.position = CGPoint(x: 0, y: -offset)
        for (n, i) in items.enumerated() {
            let on = s.synced && n == current
            i.holder.transform = on ? CATransform3DMakeScale(1.04, 1.04, 1) : CATransform3DIdentity
            let color = on ? s.current ?? s.colors[n % s.colors.count] : s.colors[n % s.colors.count]
            let shown = near(i, from: old) || near(i, from: offset)
            if shown { draw(i, color, s) } else { drop(i) }
            i.text.opacity = Float(on ? 1 : s.synced ? (n < current ? s.past : s.next) : 0.85)
            i.extras.opacity = Float(on ? 1 : min((n < current ? s.past : s.next) + 0.25, 1))
            let glow = CGFloat(on ? s.glow : s.synced ? 0 : s.glow * 0.5)
            let light = (s.glowColor ?? color).cgColor
            if glow > 0 {
                i.text.shadowColor = light
                i.text.shadowOffset = .zero
                i.text.shadowRadius = 20 * glow
                i.text.shadowOpacity = Float(min(1, 1.6 * glow))
                i.halo.shadowColor = light
                i.halo.shadowOffset = .zero
                i.halo.shadowRadius = 44 * glow
                i.halo.shadowOpacity = Float(glow)
                i.halo.isHidden = !shown
            } else {
                // The dark edge keeps the text readable over a light desktop
                i.halo.isHidden = true
                i.text.shadowColor = CGColor(gray: 0, alpha: 1)
                i.text.shadowOffset = CGSize(width: 0, height: 1)
                i.text.shadowRadius = 2
                i.text.shadowOpacity = Float(s.edge * 0.9)
            }
            // Shadows that stand still are kept as a picture instead of being blurred again
            for sub in [i.text, i.halo] {
                sub.shouldRasterize = shown && (glow > 0 || s.edge > 0.05)
                sub.rasterizationScale = 2
            }
        }
        CATransaction.commit()
    }

    private func near(_ i: Item, from o: CGFloat) -> Bool {
        i.y + i.layout.size.height > o - bounds.height * 0.5 && i.y < o + bounds.height * 1.5
    }

    private func draw(_ i: Item, _ color: NSColor, _ s: LineStyle) {
        if i.drawn != color {
            CATransaction.begin(); CATransaction.setDisableActions(i.drawn == nil)
            let image = i.layout.picture(color: color.cgColor)
            i.text.contents = image
            i.halo.contents = image
            CATransaction.commit()
            i.drawn = color
        }
        if i.extras.contents == nil, i.layout.hasExtras {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            i.extras.contents = i.layout.extras(hat: s.theme.letterHat)
            CATransaction.commit()
        }
    }

    /// Lines far from the window keep no pictures: a long song would hold a lot of memory
    private func drop(_ i: Item) {
        guard i.drawn != nil else { return }
        i.drawn = nil
        i.text.contents = nil; i.halo.contents = nil; i.extras.contents = nil
    }

    // MARK: Mouse

    override func scrollWheel(with e: NSEvent) {
        let limit = max(height - bounds.height, 0)
        let low = style?.synced == true ? -bounds.height / 2 : 0
        offset = min(max(offset - e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 10), low), max(limit, low))
        scrolledAt = Date()
        apply(animated: false, scroll: false)
        if fixed, goBack == nil {
            goBack = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.returnIfRested() }
        }
    }

    private func returnIfRested() {
        let mouse = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
        guard min(mouse, Date().timeIntervalSince(scrolledAt)) >= Self.rest else { return }
        returnNow()
    }

    private func returnNow() {
        goBack?.invalidate(); goBack = nil
        scrolledAt = .distantPast
        apply(animated: true, scroll: true)
    }

    /// Pinching changes the size of the text
    private var pinch: CGFloat = 0
    override func magnify(with e: NSEvent) {
        if fixed { return }
        if e.phase == .began { pinch = CGFloat(LyricsPrefs.shared.fontSize) }
        pinch = min(max(pinch * (1 + e.magnification), 12), 48)
        let size = Double(pinch.rounded())
        if size != LyricsPrefs.shared.fontSize { LyricsPrefs.shared.fontSize = size }
    }

    /// A click jumps to the line, a drag moves the window
    override func mouseDown(with e: NSEvent) {
        let start = e.locationInWindow
        while let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 { if !fixed { window?.performDrag(with: e) }; return }
        }
        let y = convert(start, from: nil).y + offset
        if let i = items.first(where: { y >= $0.y && y <= $0.y + $0.layout.size.height }) {
            goBack?.invalidate(); goBack = nil
            scrolledAt = .distantPast
            onTap?(i.line)
        }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { lines.map { $0.text }.joined(separator: "\n") }
}
