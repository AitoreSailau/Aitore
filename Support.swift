import Cocoa
import SwiftUI
import CoreImage

// MARK: - Settings page "Поддержать"

enum Donation {
    static let boosty = "https://boosty.to/aitur/donate"
    /// Receiving address in the TON network, for TON and for USDT on TON
    static let ton = "UQDLMPb3A2GXQJRTVH95os8GgsoE2rp9cAPBl8CEzfjVMimm"
    static let tonLink = "ton://transfer/" + ton
}

/// QR code with round modules and a badge in the middle. Dark on white, the way every scanner reads it;
/// the highest error correction makes up for the badge.
struct QRCode: View {
    let text: String
    let colors: [Color]
    let symbol: String

    /// Rows of dark modules, without the quiet border
    static func modules(_ text: String) -> [[Bool]] {
        guard let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "H"]),
              let out = f.outputImage else { return [] }
        let w = Int(out.extent.width), h = Int(out.extent.height)
        var px = [UInt8](repeating: 255, count: w * h * 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(out, toBitmap: &px, rowBytes: w * 4, bounds: out.extent, format: .RGBA8, colorSpace: nil)
        let rows = (0..<h).map { y in (0..<w).map { x in px[(y * w + x) * 4] < 128 } }
        let ys = rows.indices.filter { rows[$0].contains(true) }, xs = (0..<w).filter { x in rows.contains { $0[x] } }
        guard let y0 = ys.first, let y1 = ys.last, let x0 = xs.first, let x1 = xs.last else { return [] }
        return rows[y0...y1].map { Array($0[x0...x1]) }
    }

    var body: some View {
        let m = Self.modules(text), n = m.count
        GeometryReader { g in
            let side = min(g.size.width, g.size.height), u = side / CGFloat(max(n, 1))
            ZStack {
                Canvas { ctx, _ in
                    guard n > 20 else { return }
                    var dots = Path()
                    let eyes = [(0, 0), (n - 7, 0), (0, n - 7)]
                    let hole = CGFloat(n) * 0.13        // half of the badge
                    for y in 0..<n {
                        for x in 0..<n where m[y][x] {
                            if eyes.contains(where: { x >= $0.0 && x < $0.0 + 7 && y >= $0.1 && y < $0.1 + 7 }) { continue }
                            let c = CGFloat(n) / 2
                            if hypot(CGFloat(x) + 0.5 - c, CGFloat(y) + 0.5 - c) < hole + 0.6 { continue }
                            dots.addRoundedRect(in: CGRect(x: CGFloat(x) * u + u * 0.04, y: CGFloat(y) * u + u * 0.04, width: u * 0.92, height: u * 0.92),
                                                cornerSize: CGSize(width: u * 0.38, height: u * 0.38))
                        }
                    }
                    for (x, y) in eyes {
                        let r = CGRect(x: CGFloat(x) * u, y: CGFloat(y) * u, width: 7 * u, height: 7 * u)
                        dots.addPath(Path(roundedRect: r.insetBy(dx: u / 2, dy: u / 2), cornerRadius: u * 1.8).strokedPath(StrokeStyle(lineWidth: u)))
                        dots.addRoundedRect(in: r.insetBy(dx: 2 * u, dy: 2 * u), cornerSize: CGSize(width: u * 0.9, height: u * 0.9))
                    }
                    ctx.fill(dots, with: .linearGradient(Gradient(colors: colors), startPoint: .zero, endPoint: CGPoint(x: side, y: side)))
                }
                Circle().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: side * 0.22, height: side * 0.22)
                    .overlay(Image(systemName: symbol).font(.system(size: side * 0.1, weight: .bold)).foregroundColor(.white))
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement().accessibilityLabel(Text(tr("QR-код: ") + text))
    }
}

struct SupportPage: View {
    private struct Card: View {
        let title: String, subtitle: String, link: String, copy: String, open: String, symbol: String
        let ground: [Color], ink: [Color]
        @State private var copied = false

        var body: some View {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 15, weight: .bold))
                    Text(title).font(.system(size: 17, weight: .bold))
                }
                QRCode(text: link, colors: ink, symbol: symbol)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white))
                Text(subtitle).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center).opacity(0.9)
                    .frame(height: 42, alignment: .top)
                HStack(spacing: 8) {
                    button(open) { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }
                    button(copied ? tr("Скопировано ✓") : tr("Скопировать")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(copy, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                    }
                }
                Text(copy.replacingOccurrences(of: "https://", with: ""))
                    .font(.system(size: 9.5, design: .monospaced)).multilineTextAlignment(.center).opacity(0.85)
                    .textSelection(.enabled).frame(height: 26, alignment: .top)
            }
            .foregroundColor(.white)
            .padding(16)
            .frame(width: 262)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: ground, startPoint: .topLeading, endPoint: .bottomTrailing)))
        }

        private func button(_ t: String, _ action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Text(t).font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.22))).contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func rgb(_ h: Int) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Aitore бесплатный, и все функции открыты сразу. Если он вам нравится, можно поддержать его развитие. Спасибо!"))
                .font(serif(16)).foregroundColor(Glow.cream).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                Card(title: "Boosty", subtitle: tr("Банковской картой.\nСумма любая."), link: Donation.boosty, copy: Donation.boosty, open: tr("Открыть"), symbol: "heart.fill",
                     ground: [rgb(0xFF8A4C), rgb(0xE0462F)], ink: [rgb(0xC93A1E), rgb(0x7A1D12)])
                Card(title: "Telegram Wallet", subtitle: tr("TON или USDT, только в сети TON.\nПеревод из другой сети потеряется."), link: Donation.tonLink, copy: Donation.ton,
                     open: tr("Открыть"), symbol: "paperplane.fill", ground: [rgb(0x37AEE2), rgb(0x1C6FC4)], ink: [rgb(0x155FA8), rgb(0x0B2E5C)])
            }
        }
        .frame(width: 540, alignment: .leading)
    }
}
