// Draws the app icon. Run: swift tools/icon.swift <folder for the .iconset>, then iconutil -c icns
import Cocoa

let out = CommandLine.arguments[1]
func rgb(_ h: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func gradient(_ ctx: CGContext, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// 1024 x 1024, y upwards: the notch as a player with an equalizer, and a line of karaoke below it
func draw(_ ctx: CGContext) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
    ctx.addPath(shape); ctx.setFillColor(rgb(0x5B2A86)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    gradient(ctx, [rgb(0xFF8A5B), rgb(0xF0447A), rgb(0x7A35C9), rgb(0x2B2A8C)], CGPoint(x: 180, y: 924), CGPoint(x: 860, y: 100))
    // Light from above
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)] as CFArray, locations: nil)!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 300, y: 900), startRadius: 0, endCenter: CGPoint(x: 300, y: 900), endRadius: 560, options: [])

    // The island hangs from the top edge
    let l: CGFloat = 256, r: CGFloat = 768, top: CGFloat = 924, bottom: CGFloat = 470, c: CGFloat = 132, f: CGFloat = 46
    let island = CGMutablePath()
    island.move(to: CGPoint(x: l - f, y: top + 2))
    island.addQuadCurve(to: CGPoint(x: l, y: top - f), control: CGPoint(x: l, y: top))
    island.addLine(to: CGPoint(x: l, y: bottom + c))
    island.addArc(tangent1End: CGPoint(x: l, y: bottom), tangent2End: CGPoint(x: l + c, y: bottom), radius: c)
    island.addLine(to: CGPoint(x: r - c, y: bottom))
    island.addArc(tangent1End: CGPoint(x: r, y: bottom), tangent2End: CGPoint(x: r, y: bottom + c), radius: c)
    island.addLine(to: CGPoint(x: r, y: top - f))
    island.addQuadCurve(to: CGPoint(x: r + f, y: top + 2), control: CGPoint(x: r, y: top))
    island.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 46, color: rgb(0x14052E, 0.6))
    ctx.addPath(island); ctx.setFillColor(rgb(0x08070C)); ctx.fillPath()
    ctx.restoreGState()

    // Equalizer
    let heights: [CGFloat] = [120, 214, 286, 190, 104], w: CGFloat = 50, gap: CGFloat = 30, mid: CGFloat = 690
    var x = 512 - (5 * w + 4 * gap) / 2
    let bars = CGMutablePath()
    for h in heights { bars.addRoundedRect(in: CGRect(x: x, y: mid - h / 2, width: w, height: h), cornerWidth: w / 2, cornerHeight: w / 2); x += w + gap }
    ctx.saveGState(); ctx.addPath(bars); ctx.clip()
    gradient(ctx, [rgb(0xFFB36B), rgb(0xFF5C8A), rgb(0xB56BFF), rgb(0x6BA8FF)], CGPoint(x: 300, y: 0), CGPoint(x: 724, y: 0))
    ctx.restoreGState()

    // Karaoke: the line being sung and the next one
    func line(_ y: CGFloat, _ width: CGFloat, _ a: CGFloat, _ blur: CGFloat) {
        ctx.saveGState()
        if blur > 0 { ctx.setShadow(offset: .zero, blur: blur, color: rgb(0xFFFFFF, 0.75)) }
        ctx.addPath(CGPath(roundedRect: CGRect(x: 512 - width / 2, y: y, width: width, height: 54), cornerWidth: 27, cornerHeight: 27, transform: nil))
        ctx.setFillColor(rgb(0xFFFFFF, a)); ctx.fillPath()
        ctx.restoreGState()
    }
    line(336, 460, 1, 40)
    line(230, 300, 0.45, 0)
    ctx.restoreGState()
}

try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = points * scale
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(ctx)
    let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/" + name))
}
