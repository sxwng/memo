import PDFKit

/// A pencil on a page of the viewer: what is here is in the note, under this heading. The counterpart of the icon that
/// headings in PDFs have in the note.
struct HeadingMark: Equatable {
    var heading: Documents.Heading, page: Int, last: Int, y: Double?, pinned: Bool

    /// Those of a note in one document.
    static func all(_ linked: [LinkedHeading], in document: String) -> [HeadingMark] {
        linked.flatMap { heading in
            heading.links.filter { $0.document == document }.map { HeadingMark(heading: .init(text: heading.heading, nth: heading.nth), page: $0.page, last: $0.last, y: $0.y, pinned: $0.pinned) }
        }
    }
    var name: String { NoteSection.plain(heading.text) }
}

/// The pages, and at their left a strip for the pencils, where they cover nothing.
final class PagesFrame: NSView {
    let pages = PagesView()
    /// How wide the strip is. There is none when no note is open.
    var strip = 0.0 { didSet { if strip != oldValue { place() } } }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(pages)
    }
    required init?(coder: NSCoder) { fatalError("not in a file") }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); place() }
    private func place() { pages.frame = NSRect(x: strip, y: 0, width: max(0, bounds.width - strip), height: bounds.height) }
}

/// The pages themselves, with a menu that links one to a heading.
final class PagesView: PDFView {
    /// The note's headings, to choose from.
    var headings: [Documents.Heading] = []
    var open: (Documents.Heading) -> Void = { _ in }
    /// Links a heading to a place: a page, and how far down.
    var pin: (Documents.Heading, Int, Double?) -> Void = { _, _, _ in }
    var unlink: (Documents.Heading) -> Void = { _ in }
    var unpin: (Documents.Heading) -> Void = { _ in }
    var clicked: (PDFPage) -> Void = { _ in }
    var theme: Theme?
    /// What the find bar looks for in the pages, and what lies over them to mark it: see DocumentSearch.
    weak var search: DocumentSearch?
    let layers = NSHashTable<FoundMarks>.weakObjects()
    var byPage: [Int: [(Int, DocumentSearch.Match)]] = [:]
    /// Where the viewer was before typing in the find bar scrolled it, and where that went.
    var revealed: (from: (Int, Double), to: (Int, Double))?
    private(set) var marks: [HeadingMark] = []
    private var pencils: [(view: Pencil, mark: HeadingMark, page: Int)] = []

    func show(_ marks: [HeadingMark], _ theme: Theme) {
        if marks != self.marks || theme != self.theme {
            self.marks = marks; self.theme = theme
            pencils.forEach { $0.view.removeFromSuperview() }
            // A topic that goes on over several pages has one on each.
            pencils = marks.flatMap { mark in (mark.page...max(mark.page, mark.last)).map { page in (Pencil(mark, self), mark, page) } }
            pencils.forEach { superview?.addSubview($0.view) }
            layers.allObjects.forEach { $0.needsDisplay = true }
        }
        place()
    }
    /// Puts the pencils at the left of their pages, as far down as what they stand for, below each other.
    func place() {
        guard !pencils.isEmpty, let pdf = document, let around = superview else { return }
        for (number, here) in Dictionary(grouping: pencils, by: \.page) {
            guard let page = pdf.page(at: number) else { here.forEach { $0.view.isHidden = true }; continue }
            let box = convert(page.bounds(for: .cropBox), from: page), size = Pencil.size
            var free = 4.0
            for pencil in here.sorted(by: { (number == $0.mark.page ? $0.mark.y ?? 0 : 0) < (number == $1.mark.page ? $1.mark.y ?? 0 : 0) }) {
                let down = max(free, (number == pencil.mark.page ? pencil.mark.y ?? 0 : 0) * box.height)
                free = down + size + 3
                let place = convert(NSRect(x: 0, y: isFlipped ? box.minY + down : box.maxY - down - size, width: size, height: size), to: around)
                pencil.view.frame = NSRect(x: ((Pencil.strip - size) / 2).rounded(), y: place.minY.rounded(), width: size, height: size)
                pencil.view.isHidden = !around.bounds.intersects(pencil.view.frame)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let page = page(for: convert(event.locationInWindow, from: nil), nearest: false) { clicked(page) }
        super.mouseDown(with: event)
    }

    // MARK: menus

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu(), point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true), let number = document?.index(for: page), !headings.isEmpty else { return menu }
        let box = page.bounds(for: .cropBox), y = (box.maxY - convert(point, to: page).y) / max(1, box.height)
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        menu.insertItem(choice(number, page.rotation == 0 ? min(1, max(0, y)) : nil), at: 0)
        return menu
    }
    /// "Link This Page to", with the note's headings.
    fileprivate func choice(_ page: Int, _ y: Double?) -> NSMenuItem {
        let item = NSMenuItem(title: "Link This Page to", action: nil, keyEquivalent: ""), list = NSMenu()
        for heading in headings {
            let row = MenuAction(NoteSection.plain(heading.text)) { [weak self] in self?.pin(heading, page, y) }
            row.state = marks.contains { $0.heading == heading && $0.page...max($0.page, $0.last) ~= page } ? .on : .off
            list.addItem(row)
        }
        item.submenu = list
        return item
    }
    fileprivate func menu(for mark: HeadingMark) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(MenuAction("Go to “\(mark.name)”") { [weak self] in self?.open(mark.heading) })
        menu.addItem(.separator())
        menu.addItem(choice(mark.page, mark.y))
        if mark.pinned { menu.addItem(MenuAction("Let Memo Find This Heading") { [weak self] in self?.unpin(mark.heading) }) }
        menu.addItem(MenuAction("Remove This Link") { [weak self] in self?.unlink(mark.heading) })
        return menu
    }
}

final class MenuAction: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title.isEmpty ? "Heading" : title, action: #selector(go), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not in a file") }
    @objc private func go() { run() }
}

final class Pencil: NSView {
    static let size = 24.0, strip = size + 8
    let mark: HeadingMark
    private weak var pages: PagesView?
    private var inside = false { didSet { needsDisplay = true } }

    init(_ mark: HeadingMark, _ pages: PagesView) {
        self.mark = mark; self.pages = pages
        super.init(frame: .zero)
        toolTip = "In your notes: \(mark.name)"
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(toolTip)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError("not in a file") }

    override func draw(_ dirty: NSRect) {
        guard let theme = pages?.theme else { return }
        if inside { NSColor(theme.hover).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill() }
        let look = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [NSColor(inside ? theme.accent : theme.muted)]))
        guard let image = NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        image.draw(in: NSRect(x: (bounds.width - image.size.width) / 2, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { inside = true }
    override func mouseExited(with event: NSEvent) { inside = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {} // so that the page doesn't start to select words
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { pages?.open(mark.heading) } }
    override func menu(for event: NSEvent) -> NSMenu? { pages?.menu(for: mark) }
    override func accessibilityPerformPress() -> Bool { pages?.open(mark.heading); return true }
}
