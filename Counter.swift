import Cocoa

// MARK: - How many people use Aitore
//
// Two numbers at the bottom of the settings: how many use it now, and how many ever have. GitHub's count of
// downloads would not do, every update raises it. Instead the app says "I am running" every ten minutes with
// a number made up once at random on this Mac: no name, no songs, nothing else. The number stays through
// updates, so everybody counts once. It can be switched off. The other end is in counter/worker.js.

final class Counter {
    static let shared = Counter()
    /// The address of counter/worker.js; empty: nothing is sent and nothing is shown
    static let address = "https://counter.aitore.workers.dev/"
    /// Fewer than this are not shown: an empty room looks sad
    static let fewest = 5
    static let every: TimeInterval = 600

    private static let d = UserDefaults.standard
    static var isOn: Bool {
        get { d.object(forKey: "counterOn") as? Bool ?? true }
        set {
            d.set(newValue, forKey: "counterOn")
            if !newValue { shared.now = nil; shared.all = nil }
            shared.start()
        }
    }
    private static var id: String {
        if let i = d.string(forKey: "counterID") { return i }
        let i = UUID().uuidString.lowercased()
        d.set(i, forKey: "counterID")
        return i
    }

    /// Told on the main thread when a number changes
    var onChange: (() -> Void)?
    private(set) var now: Int? { didSet { if now != oldValue { onChange?() } } }
    private(set) var all: Int? { didSet { if all != oldValue { onChange?() } } }
    private var timer: Timer?

    func start() {
        timer?.invalidate(); timer = nil
        guard Self.isOn, !Self.address.isEmpty else { return }
        let t = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in self?.hello() }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
        hello()
    }

    private func hello() {
        guard let u = URL(string: Self.address), u.scheme == "https" else { return }
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["id": Self.id])
        URLSession.shared.dataTask(with: r) { [weak self] data, _, _ in
            // No answer: the last numbers stay
            guard let j = data.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }), let n = j["now"] as? Int, let a = j["all"] as? Int else { return }
            DispatchQueue.main.async { if Self.isOn { self?.now = n; self?.all = a } }
        }.resume()
    }

    var text: String {
        [now.flatMap { $0 >= Self.fewest ? tr("%@ сейчас", "\($0)") : nil }, all.map { tr("%@ всего", "\($0)") }]
            .compactMap { $0 }.joined(separator: " · ")
    }
    var live: Bool { (now ?? 0) >= Self.fewest }
}

/// The line under the sections of the settings
final class CounterLine: NSView {
    private let label = NSTextField(labelWithString: ""), dot = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        let row = NSStackView(views: [dot, label])
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 7), dot.heightAnchor.constraint(equalToConstant: 7),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = tr("Сколько людей пользуются Aitore сейчас и сколько всего. Каждый считается один раз, обновления не прибавляются.")
        show()
        Counter.shared.onChange = { [weak self] in self?.show() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func show() {
        label.stringValue = Counter.shared.text
        dot.isHidden = !Counter.shared.live
        isHidden = label.stringValue.isEmpty
    }
}
