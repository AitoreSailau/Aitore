import Cocoa
import SwiftUI

// MARK: - Settings window layout: sections on the left, the chosen section on the right

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsSplitView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    struct Section {
        let title: String
        let symbol: String       // empty: a group heading
        let page: NSView?
        static func group(_ t: String) -> Section { Section(title: t, symbol: "", page: nil) }
    }

    static let sidebarWidth: CGFloat = 190
    private let sections: [Section]
    private let table = NSTableView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private(set) var selected: Int
    var onSelect: ((Int) -> Void)?

    init(sections: [Section], selected: Int) {
        self.sections = sections
        self.selected = sections.indices.contains(selected) && sections[selected].page != nil
            ? selected : (sections.firstIndex { $0.page != nil } ?? 0)
        super.init(frame: NSRect(x: 0, y: 0, width: 780, height: 640))

        let glow = GlowView(), side = NSView()
        side.wantsLayer = true
        side.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.16).cgColor

        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("section")))
        table.headerView = nil
        table.style = .sourceList
        table.rowSizeStyle = .medium
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = false
        let sideScroll = NSScrollView()
        sideScroll.documentView = table
        sideScroll.drawsBackground = false
        sideScroll.hasVerticalScroller = false

        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .bold)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let line = NSBox()
        line.boxType = .separator

        for v in [glow, side, line, titleLabel, scroll] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        sideScroll.translatesAutoresizingMaskIntoConstraints = false
        side.addSubview(sideScroll)
        let counter = CounterLine()
        counter.translatesAutoresizingMaskIntoConstraints = false
        side.addSubview(counter)
        NSLayoutConstraint.activate([
            glow.leadingAnchor.constraint(equalTo: leadingAnchor), glow.trailingAnchor.constraint(equalTo: trailingAnchor),
            glow.topAnchor.constraint(equalTo: topAnchor), glow.bottomAnchor.constraint(equalTo: bottomAnchor),
            side.leadingAnchor.constraint(equalTo: leadingAnchor),
            side.topAnchor.constraint(equalTo: topAnchor),
            side.bottomAnchor.constraint(equalTo: bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: Self.sidebarWidth),
            sideScroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            sideScroll.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            sideScroll.topAnchor.constraint(equalTo: side.topAnchor, constant: 38),     // below the window buttons
            sideScroll.bottomAnchor.constraint(equalTo: counter.topAnchor),
            counter.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            counter.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            counter.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            counter.heightAnchor.constraint(equalToConstant: 34),
            line.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            titleLabel.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 22),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            scroll.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        let start = self.selected
        table.reloadData()               // selects the first section by itself
        self.selected = start
        select(start)
        showSelected()
    }
    required init?(coder: NSCoder) { fatalError() }

    func select(_ i: Int) { table.selectRowIndexes([i], byExtendingSelection: false) }

    private func showSelected() {
        guard let page = sections[selected].page else { return }
        titleLabel.stringValue = sections[selected].title
        let doc = FlippedView()
        page.translatesAutoresizingMaskIntoConstraints = false
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(page)
        scroll.documentView = doc
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: doc.topAnchor),
            page.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            page.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.widthAnchor.constraint(greaterThanOrEqualTo: page.widthAnchor),
            doc.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
        ])
    }

    /// The chosen section stays bright when the window isn't active: grey on the glow is hard to read
    private final class Row: NSTableRowView {
        override var isEmphasized: Bool { get { true } set {} }
    }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { Row() }

    func numberOfRows(in tableView: NSTableView) -> Int { sections.count }
    func tableView(_ t: NSTableView, isGroupRow row: Int) -> Bool { sections[row].page == nil }
    func tableView(_ t: NSTableView, shouldSelectRow row: Int) -> Bool { sections[row].page != nil }

    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let s = sections[row]
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: s.title)
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        text.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        if s.symbol.isEmpty {
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
            return cell
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: s.symbol, accessibilityDescription: nil) ?? NSImage())
        icon.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(icon)
        cell.imageView = icon
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ n: Notification) {
        let row = table.selectedRow
        guard row >= 0, row != selected, sections[row].page != nil else { return }
        selected = row
        showSelected()
        onSelect?(row)
    }
}

// MARK: Island example

/// Which state the example shows; the sliders switch it to the state they change
final class IslandExampleState: ObservableObject {
    @Published var expanded = true
}

/// The real island view on a pretend desktop, at a fixed scale so that size changes are visible
struct IslandExample: View {
    @ObservedObject var state: IslandExampleState
    let model: IslandModel
    let notch: CGSize
    static let scale: CGFloat = 0.78
    static let size = CGSize(width: 540, height: 244)

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.75), Color(red: 0.75, green: 0.47, blue: 0.62)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Color.black.opacity(0.18).frame(height: notch.height * Self.scale)      // menu bar
                IslandView(model: model, spotify: model.spotify, voice: model.voice, notch: notch, example: state.expanded)
                    .frame(width: Self.size.width / Self.scale, height: Self.size.height / Self.scale)
                    .scaleEffect(Self.scale, anchor: .top)
                    .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
                    .allowsHitTesting(false)
                Circle().fill(Color(white: 0.13)).frame(width: 7, height: 7)            // camera
                    .padding(.top, notch.height * Self.scale / 2 - 3.5)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Picker("", selection: $state.expanded) {
                Text(tr("Свёрнутый")).tag(false)
                Text(tr("Раскрытый")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }
    }
}
