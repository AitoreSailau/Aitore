import Cocoa

/// Soft lights that drift slowly behind everything, all over the window: a settings window is read, so it is lighter than the welcome
final class GlowView: NSView {
    static let back = NSColor(srgbRed: 0.105, green: 0.088, blue: 0.150, alpha: 1)
    private let warm = CAGradientLayer(), cold = CAGradientLayer(), low = CAGradientLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Self.back.cgColor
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
