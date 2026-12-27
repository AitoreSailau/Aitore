import Cocoa
import SwiftUI

// MARK: - The look of the settings, the same as of the welcome: a printed magazine on a dark glow

enum Journal {
    static let cream = NSColor(srgbRed: 0.95, green: 0.91, blue: 0.85, alpha: 1), coral = NSColor(srgbRed: 1, green: 0.60, blue: 0.53, alpha: 1)
    static let muted = NSColor(srgbRed: 0.76, green: 0.74, blue: 0.81, alpha: 1), back = NSColor(srgbRed: 0.105, green: 0.088, blue: 0.150, alpha: 1)

    static func font(_ size: CGFloat, italic: Bool = false) -> NSFont {
        NSFont(name: italic ? "PTSerif-Italic" : "PTSerif-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    /// Gives the labels and fields of a page the face of the magazine; their role shows in the system font they were made with
    static func dress(_ v: NSView) {
        if v is NSHostingViewMark { return }
        if let f = v as? NSTextField {
            if f.isEditable || f.isSelectable {
                f.isBezeled = false; f.drawsBackground = false; f.focusRingType = .none
                f.textColor = cream; f.font = .systemFont(ofSize: 13)
                f.wantsLayer = true
                let line = NSView()
                line.wantsLayer = true
                line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
                line.translatesAutoresizingMaskIntoConstraints = false
                f.addSubview(line)
                NSLayoutConstraint.activate([line.leadingAnchor.constraint(equalTo: f.leadingAnchor), line.trailingAnchor.constraint(equalTo: f.trailingAnchor),
                                             line.bottomAnchor.constraint(equalTo: f.bottomAnchor, constant: 4), line.heightAnchor.constraint(equalToConstant: 1)])
            } else {
                let old = f.font ?? .systemFont(ofSize: 13)
                if old.fontDescriptor.symbolicTraits.contains(.bold) { f.font = font(22); f.textColor = cream }
                else if old.pointSize < 12 { f.font = font(13.5, italic: true); f.textColor = muted }
                else { f.font = font(15); f.textColor = cream }
            }
            return
        }
        for s in v.subviews { dress(s) }
    }
}

/// SwiftUI pages dress themselves
private protocol NSHostingViewMark {}
extension NSHostingView: NSHostingViewMark {}

/// Soft lights that drift slowly behind everything, all over the window: a settings window is read, so it is lighter than the welcome
final class GlowView: NSView {
    private let warm = CAGradientLayer(), cold = CAGradientLayer(), low = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Journal.back.cgColor
        for (l, c, o) in [(warm, NSColor(srgbRed: 1, green: 0.42, blue: 0.48, alpha: 1), 0.30), (cold, NSColor(srgbRed: 0.48, green: 0.33, blue: 0.91, alpha: 1), 0.46),
                          (low, NSColor(srgbRed: 0.80, green: 0.36, blue: 0.62, alpha: 1), 0.20)] {
            l.type = .radial
            l.startPoint = CGPoint(x: 0.5, y: 0.5); l.endPoint = CGPoint(x: 1, y: 1)
            l.colors = (0...10).map { c.withAlphaComponent(o * pow(cos(Double($0) / 10 * .pi / 2), 2)).cgColor }
            layer?.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let w = bounds.width, h = bounds.height
        warm.frame = CGRect(x: -w * 0.15, y: h * 0.25, width: w * 0.95, height: h * 1.1)
        cold.frame = CGRect(x: w * 0.30, y: h * 0.15, width: w * 1.0, height: h * 1.2)
        low.frame = CGRect(x: w * 0.05, y: -h * 0.55, width: w * 1.05, height: h * 1.1)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (l, dx, dy) in [(warm, 46.0, -26.0), (cold, -40, 24), (low, 50, 18)] {
            let a = CABasicAnimation(keyPath: "transform.translation")
            a.fromValue = NSValue(size: NSSize(width: -dx / 2, height: -dy / 2)); a.toValue = NSValue(size: NSSize(width: dx / 2, height: dy / 2))
            a.duration = 8; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(a, forKey: "drift")
        }
    }
}

// MARK: Controls

/// Draws its underline anew under the mouse
class JournalButton: NSButton {
    private let line = CALayer()

    convenience init(title: String) { self.init(frame: .zero); self.title = title; setUp() }
    fileprivate func setUp() {
        isBordered = false
        setButtonType(.momentaryChange)
        wantsLayer = true
        line.backgroundColor = Journal.coral.cgColor
        line.anchorPoint = .zero
        layer?.addSublayer(line)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private var text: NSAttributedString {
        NSAttributedString(string: title, attributes: [.font: Journal.font(15.5), .foregroundColor: Journal.cream.withAlphaComponent(isEnabled ? 1 : 0.4)])
    }
    override var title: String { didSet { invalidateIntrinsicContentSize(); needsDisplay = true; needsLayout = true } }
    override var intrinsicContentSize: NSSize { let s = text.size(); return NSSize(width: ceil(s.width), height: ceil(s.height) + 8) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let y = isFlipped ? bounds.height - 3 : 2
        line.bounds = CGRect(x: 0, y: 0, width: text.size().width, height: 1); line.position = CGPoint(x: 0, y: y)
        CATransaction.commit()
    }
    override func draw(_ r: NSRect) {
        let t = NSMutableAttributedString(attributedString: text)
        if isHighlighted { t.addAttribute(.foregroundColor, value: Journal.coral, range: NSRange(location: 0, length: t.length)) }
        t.draw(at: NSPoint(x: 0, y: isFlipped ? 2 : 5))
    }
    override func mouseEntered(with e: NSEvent) {
        guard isEnabled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CABasicAnimation(keyPath: "transform.scale.x")
        a.fromValue = 0; a.toValue = 1; a.duration = 0.35
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        line.add(a, forKey: "draw")
    }
}

/// A thin square; the tick is drawn with a pen
final class JournalCheck: NSButton {
    private let box = CAShapeLayer(), tick = CAShapeLayer()

    convenience init(title: String) {
        self.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
        wantsLayer = true
        for l in [box, tick] { l.fillColor = nil; layer?.addSublayer(l) }
        box.lineWidth = 1
        tick.lineWidth = 2; tick.lineCap = .round; tick.lineJoin = .round
        tick.strokeColor = Journal.coral.cgColor
        show(animated: false)
    }
    private var text: NSAttributedString { NSAttributedString(string: title, attributes: [.font: Journal.font(15), .foregroundColor: Journal.cream]) }
    override var intrinsicContentSize: NSSize { let s = text.size(); return NSSize(width: ceil(s.width) + 27, height: max(ceil(s.height), 22)) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var state: NSControl.StateValue { didSet { show(animated: false) } }
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool { show(animated: true); return super.sendAction(action, to: target) }

    private func show(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        CATransaction.setAnimationDuration(state == .on ? 0.3 : 0.15)
        tick.strokeEnd = state == .on ? 1 : 0
        box.strokeColor = (state == .on ? Journal.cream : Journal.muted).withAlphaComponent(state == .on ? 0.75 : 0.45).cgColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        let f = isFlipped, m = bounds.midY
        func p(_ x: CGFloat, _ up: CGFloat) -> CGPoint { CGPoint(x: x, y: f ? m - up : m + up) }
        box.path = CGPath(roundedRect: CGRect(x: 0.5, y: m - 7, width: 14, height: 14), cornerWidth: 2, cornerHeight: 2, transform: nil)
        let t = CGMutablePath()
        t.move(to: p(3.5, 1)); t.addLine(to: p(7, -3.5)); t.addLine(to: p(16.5, 8.5))
        tick.path = t
    }
    override func draw(_ r: NSRect) { let s = text.size(); text.draw(at: NSPoint(x: 26, y: (bounds.height - s.height) / 2)) }
    override func drawFocusRingMask() { NSRect(x: 0, y: bounds.midY - 7, width: 15, height: 15).fill() }
}

/// The chosen words with a line below, like a link; the menu itself is the usual one
final class JournalPopUp: NSPopUpButton {
    override init(frame: NSRect, pullsDown: Bool) { super.init(frame: frame, pullsDown: pullsDown); isBordered = false }
    required init?(coder: NSCoder) { fatalError() }
    private func text(_ item: NSMenuItem?) -> NSAttributedString {
        let own = item?.attributedTitle?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        return NSAttributedString(string: item?.title ?? "", attributes: [.font: own ?? Journal.font(15.5), .foregroundColor: Journal.cream.withAlphaComponent(isEnabled ? 1 : 0.4)])
    }
    override var intrinsicContentSize: NSSize { NSSize(width: ceil(itemArray.map { text($0).size().width }.max() ?? 40) + 20, height: 26) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override func draw(_ r: NSRect) {
        let t = text(selectedItem), s = t.size(), up = !isFlipped
        t.draw(at: NSPoint(x: 0, y: up ? (bounds.height - s.height) / 2 + 1 : (bounds.height - s.height) / 2 - 1))
        Journal.coral.setFill()
        NSRect(x: 0, y: up ? 1 : bounds.height - 2, width: s.width, height: 1).fill()
        let a = NSBezierPath(), x = s.width + 8, m = bounds.midY, d: CGFloat = up ? -1 : 1
        a.move(to: NSPoint(x: x, y: m - 2 * d)); a.line(to: NSPoint(x: x + 4, y: m + 2 * d)); a.line(to: NSPoint(x: x + 8, y: m - 2 * d))
        a.lineWidth = 1.3
        Journal.coral.setStroke(); a.stroke()
    }
}

/// A hairline with a round knob
final class JournalSlider: NSSlider {
    override class var cellClass: AnyClass? { get { Cell.self } set {} }
    final class Cell: NSSliderCell {
        override func drawBar(inside r: NSRect, flipped: Bool) {
            let y = r.midY.rounded() - 0.5, k = knobRect(flipped: flipped).midX
            Journal.muted.withAlphaComponent(0.3).setFill()
            NSRect(x: r.minX, y: y, width: r.width, height: 1).fill()
            Journal.coral.setFill()
            NSRect(x: r.minX, y: y - 0.5, width: max(k - r.minX, 0), height: 2).fill()
        }
        override func drawTickMarks() {
            Journal.muted.withAlphaComponent(0.6).setFill()
            let y = barRect(flipped: controlView?.isFlipped ?? false).midY.rounded() - 0.5
            for i in 0..<numberOfTickMarks { NSBezierPath(ovalIn: NSRect(x: rectOfTickMark(at: i).midX - 2, y: y - 1.5, width: 4, height: 4)).fill() }
        }
        override func drawKnob(_ r: NSRect) {
            let y = barRect(flipped: controlView?.isFlipped ?? false).midY.rounded(), d: CGFloat = isHighlighted ? 15 : 13
            let c = NSRect(x: r.midX - d / 2, y: y - d / 2, width: d, height: d)
            NSGraphicsContext.saveGraphicsState()
            let s = NSShadow(); s.shadowColor = Journal.coral.withAlphaComponent(isHighlighted ? 0.9 : 0.35); s.shadowBlurRadius = isHighlighted ? 9 : 4; s.set()
            Journal.cream.setFill(); NSBezierPath(ovalIn: c).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    convenience init(value: Double, in range: ClosedRange<Double>) {
        self.init(frame: .zero)
        minValue = range.lowerBound; maxValue = range.upperBound; doubleValue = value
        isContinuous = true
    }
}

/// Fades out to the right
final class JournalRule: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: 470, height: 23) }
    override func draw(_ r: NSRect) {
        NSGradient(starting: Journal.cream.withAlphaComponent(0.28), ending: Journal.cream.withAlphaComponent(0.03))?
            .draw(in: NSRect(x: 0, y: bounds.midY, width: bounds.width, height: 1), angle: 0)
    }
}

// MARK: The same for SwiftUI pages

/// Same words as SwiftUI's slider
struct JSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    init(value: Binding<Double>, in range: ClosedRange<Double>) { _value = value; self.range = range }
    func makeCoordinator() -> ClosureTarget { ClosureTarget {} }
    func makeNSView(context: Context) -> JournalSlider { JournalSlider(value: value, in: range) }
    func updateNSView(_ s: JournalSlider, context: Context) {
        if abs(s.doubleValue - value) > 0.0001 { s.doubleValue = value }
        let t = ClosureTarget { [weak s] in if let s = s { value = s.doubleValue } }
        s.target = t; s.action = #selector(ClosureTarget.run)
        objc_setAssociatedObject(s, &Self.key, t, .OBJC_ASSOCIATION_RETAIN)
    }
    private static var key = 0
}

/// A menu to choose from, with the look of JournalPopUp
struct JPicker<T: Hashable>: View {
    @Binding var chosen: T
    let items: [(T, String)]
    var body: some View {
        Menu {
            ForEach(items, id: \.0) { i in Button { chosen = i.0 } label: { if i.0 == chosen { Label(i.1, systemImage: "checkmark") } else { Text(i.1) } } }
        } label: { Text(items.first { $0.0 == chosen }?.1 ?? "").font(serif(15.5)).foregroundColor(Glow.cream) }
            .menuStyle(.borderlessButton).fixedSize()
            .overlay(alignment: .bottomLeading) { Rectangle().fill(Glow.coral).frame(height: 1).offset(y: 3) }
            .padding(.vertical, 3)
    }
}

struct JournalToggle: ToggleStyle {
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                RoundedRectangle(cornerRadius: 2).strokeBorder((c.isOn ? Glow.cream : Glow.text).opacity(c.isOn ? 0.75 : 0.45)).frame(width: 15, height: 15)
                    .overlay {
                        Path { p in p.move(to: CGPoint(x: 3.5, y: 7)); p.addLine(to: CGPoint(x: 7, y: 11)); p.addLine(to: CGPoint(x: 16.5, y: -1)) }
                            .trim(from: 0, to: c.isOn ? 1 : 0).stroke(Glow.coral, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                    .animation(.easeOut(duration: c.isOn ? 0.3 : 0.15), value: c.isOn)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                c.label.fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(c.isOn ? .isSelected : [])
    }
}

extension View {
    /// For a whole page
    func journal() -> some View {
        font(serif(15)).foregroundColor(Glow.cream).tint(Glow.coral).toggleStyle(JournalToggle()).buttonStyle(SoftButton()).environment(\.colorScheme, .dark)
    }
    func journalField() -> some View {
        textFieldStyle(.plain).font(.system(size: 13)).padding(.vertical, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.35)).frame(height: 1) }
    }
    func journalNote() -> some View { font(serif(13.5, italic: true)).foregroundColor(Glow.text) }
}
