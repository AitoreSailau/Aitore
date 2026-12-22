// Draws the picture behind the icons of the disk image. Run: swift dmg/background.swift <folder>
import Cocoa

let size = NSSize(width: 620, height: 400), out = CommandLine.arguments[1]
func rgb(_ h: Int, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func text(_ s: String, _ y: CGFloat, _ font: NSFont, _ color: NSColor) {
    let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color])
    a.draw(at: NSPoint(x: (size.width - a.size().width) / 2, y: y))
}
for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Pale, because Finder writes the names of the icons in black over a picture
    NSGradient(colors: [rgb(0xFFE3D3), rgb(0xFBD3E4), rgb(0xE2D3F8), rgb(0xD5DAFA)])!.draw(in: NSRect(origin: .zero, size: size), angle: -35)
    // The island at the top edge
    let w: CGFloat = 190, h: CGFloat = 46, x = (size.width - w) / 2
    rgb(0x0B0A10).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: size.height - h, width: w, height: h + 30), xRadius: 20, yRadius: 20).fill()
    let bars: [(CGFloat, Int)] = [(10, 0xFFB36B), (18, 0xFF5C8A), (24, 0xE070C0), (16, 0xB56BFF), (9, 0x6BA8FF)]
    for (i, b) in bars.enumerated() {
        rgb(b.1).setFill()
        NSBezierPath(roundedRect: NSRect(x: size.width / 2 - 23 + CGFloat(i) * 10, y: size.height - 23 - b.0 / 2, width: 5, height: b.0), xRadius: 2.5, yRadius: 2.5).fill()
    }
    text("Перетащите Aitore в «Программы»", 300, .systemFont(ofSize: 21, weight: .bold), rgb(0x2B1B4D))
    // Arrow between the icons
    let y: CGFloat = 200, a = NSBezierPath()
    a.move(to: NSPoint(x: 262, y: y)); a.line(to: NSPoint(x: 352, y: y))
    a.move(to: NSPoint(x: 332, y: y + 18)); a.line(to: NSPoint(x: 353, y: y)); a.line(to: NSPoint(x: 332, y: y - 18))
    a.lineWidth = 7; a.lineCapStyle = .round; a.lineJoinStyle = .round
    rgb(0x7A35C9, 0.75).setStroke(); a.stroke()
    text("Если macOS не даёт открыть Aitore: Системные настройки → Конфиденциальность", 48, .systemFont(ofSize: 12, weight: .medium), rgb(0x2B1B4D, 0.75))
    text("и безопасность → «Всё равно открыть»", 31, .systemFont(ofSize: 12, weight: .medium), rgb(0x2B1B4D, 0.75))
    NSGraphicsContext.current?.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + (scale == 2 ? "/bg@2x.png" : "/bg.png")))
}
