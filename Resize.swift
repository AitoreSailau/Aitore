import Cocoa

// MARK: - Resizing a borderless window with the mouse
//
// Lies over the content and takes only the mouse near the edges. While the mouse is over the window
// a thin frame with a corner grip shows that it can be resized.

final class ResizeFrameView: NSView {
    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
    }

    static let edge: CGFloat = 9, corner: CGFloat = 22
    var onResize: ((_ active: Bool) -> Void)?
    var color: CGColor = NSColor.white.cgColor { didSet { recolor() } }
    var radius: CGFloat = 10 { didSet { if radius != oldValue { needsLayout = true } } }
    private let catcher = CAShapeLayer()     // all but invisible: a fully transparent edge would let clicks through.
                                             // Only there under the mouse, it shows as a grey rim on white
    private let frameLine = CAShapeLayer()
    private let grip = CAShapeLayer()
    private var dragging = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        catcher.fillColor = nil
        catcher.strokeColor = CGColor(gray: 0, alpha: 0.02)
        catcher.lineWidth = Self.edge * 2
        frameLine.fillColor = nil; frameLine.lineWidth = 1.5
        grip.fillColor = nil; grip.lineWidth = 2; grip.lineCap = .round
        for l in [catcher, frameLine, grip] { layer?.addSublayer(l) }
        for l in [catcher, frameLine, grip] { l.opacity = 0 }
        layer?.masksToBounds = true
        recolor()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func recolor() {
        frameLine.strokeColor = color.copy(alpha: 0.45)
        grip.strokeColor = color.copy(alpha: 0.9)
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let r = min(radius, min(bounds.width, bounds.height) / 2)
        catcher.path = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        let b = bounds.insetBy(dx: 0.75, dy: 0.75)
        frameLine.path = CGPath(roundedRect: b, cornerWidth: max(r - 0.75, 0), cornerHeight: max(r - 0.75, 0), transform: nil)
        // Two short diagonal strokes in the bottom right corner, moved in for very round corners
        let p = CGMutablePath(), inset = 6 + r * 0.3
        for d in [CGFloat(5), 10] {
            p.move(to: CGPoint(x: bounds.maxX - inset - d, y: inset)); p.addLine(to: CGPoint(x: bounds.maxX - inset, y: inset + d))
        }
        grip.path = p
        CATransaction.commit()
    }

    /// The edges at a point of this view; empty in the middle
    func edges(at p: NSPoint) -> Edges {
        guard bounds.contains(p) else { return [] }
        var e: Edges = []
        if p.x < Self.edge { e.insert(.left) } else if p.x > bounds.width - Self.edge { e.insert(.right) }
        if p.y < Self.edge { e.insert(.bottom) } else if p.y > bounds.height - Self.edge { e.insert(.top) }
        // Corners reach further in than the sides
        let c = Self.corner
        let x: Edges = p.x < c ? .left : p.x > bounds.width - c ? .right : []
        let y: Edges = p.y < c ? .bottom : p.y > bounds.height - c ? .top : []
        if !x.isEmpty, !y.isEmpty, !e.isEmpty || y == .bottom { return x.union(y) }
        return e
    }

    /// The frame after dragging the given edges by `d`; the opposite edges stay where they are
    static func resized(_ f: NSRect, edges e: Edges, by d: NSSize, min m: NSSize) -> NSRect {
        var r = f
        if e.contains(.right) { r.size.width = max(f.width + d.width, m.width) }
        if e.contains(.left) { r.size.width = max(f.width - d.width, m.width); r.origin.x = f.maxX - r.width }
        if e.contains(.top) { r.size.height = max(f.height + d.height, m.height) }
        if e.contains(.bottom) { r.size.height = max(f.height - d.height, m.height); r.origin.y = f.maxY - r.height }
        return r
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        return edges(at: p).isEmpty ? nil : self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        let e = edges(at: convert(event.locationInWindow, from: nil))
        guard !e.isEmpty else { return }
        let start = w.convertPoint(toScreen: event.locationInWindow), frame = w.frame
        dragging = true
        onResize?(true)
        while let next = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let now = NSEvent.mouseLocation
            w.setFrame(Self.resized(frame, edges: e, by: NSSize(width: now.x - start.x, height: now.y - start.y), min: w.minSize), display: true)
        }
        dragging = false
        onResize?(false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { show(true) }
    override func mouseExited(with event: NSEvent) {
        if !dragging { show(false); NSCursor.arrow.set() }
    }
    private var onEdge = false
    override func mouseMoved(with event: NSEvent) {
        let e = edges(at: convert(event.locationInWindow, from: nil))
        if !e.isEmpty { Self.cursor(e).set(); onEdge = true } else if onEdge { NSCursor.arrow.set(); onEdge = false }
    }

    private func show(_ on: Bool) {
        for l in [catcher, frameLine, grip] { l.opacity = on ? 1 : 0 }        // layers animate this by themselves
    }

    private static func cursor(_ e: Edges) -> NSCursor {
        if #available(macOS 15.0, *) {
            let p: NSCursor.FrameResizePosition
            switch e {
            case [.left, .top]: p = .topLeft
            case [.right, .top]: p = .topRight
            case [.left, .bottom]: p = .bottomLeft
            case [.right, .bottom]: p = .bottomRight
            case .left: p = .left
            case .right: p = .right
            case .top: p = .top
            default: p = .bottom
            }
            return .frameResize(position: p, directions: .all)
        }
        return e.isSubset(of: [.top, .bottom]) ? .resizeUpDown : .resizeLeftRight
    }
}
