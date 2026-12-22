import PDFKit

/// Finds words in the PDF that shows, for the find bar. With a note open that is the bar in its page, which searches the
/// note at the same time and counts both together; a PDF that is open alone has a bar of its own.
final class DocumentSearch: ObservableObject {
    struct Query: Equatable { var text = "", matchCase = false, wholeWord = false, pattern = false }
    /// A place in what a page says, counted as PageWords counts.
    struct Match: Equatable { var page: Int, range: NSRange }

    @Published private(set) var query = Query()
    @Published private(set) var matches: [Match] = []
    /// The one that was gone to.
    @Published private(set) var at: Int?
    /// Whether the bar of a PDF that is open alone shows. Raising `focus` puts the cursor in it.
    @Published var bar = false { didSet { if !bar, oldValue { look(for: Query()) } } }
    @Published var focus = 0
    /// Which search of the note's find bar this answers.
    private(set) var asked = 0
    /// Called when there is something new to tell the find bar.
    var changed: (() -> Void)?
    /// What was recognized in pages that are pictures, or nil if that isn't known yet; it is then read, and `readMore` called.
    var recognized: (String) -> DocumentText? = { _ in nil }

    private weak var view: PagesView?
    private var file: (path: String, url: URL, stamp: Date?)?
    private var words: [PageWords] = []
    private let queue = DispatchQueue(label: "memo.documents.finding", qos: .userInitiated)
    private var round = Round()
    /// Only used on the queue: the pages of the last PDF, so that they are read once and not at every key.
    private var kept: (path: String, stamp: Date?, pages: [PageWords])?

    /// Tells a search that is still going on that another has taken its place.
    private final class Round: @unchecked Sendable {
        private let lock = NSLock()
        private var over = false
        var isOver: Bool { lock.withLock { over } }
        func end() { lock.withLock { over = true } }
    }

    var isOpen: Bool { file != nil }

    /// The viewer shows this PDF now.
    func opened(_ path: String, _ url: URL, _ stamp: Date?, in view: PagesView) {
        self.view = view
        file = (path, url, stamp)
        run(reveal: false)
    }
    func closed(_ view: PagesView) {
        guard self.view === view else { return }
        self.view = nil; file = nil
        bar = false
        run(reveal: false)
    }
    /// `reveal` scrolls to the nearest place, unless one is in view already.
    func look(for query: Query, asked: Int = 0, reveal: Bool = false) {
        self.asked = asked
        if query != self.query { self.query = query }
        run(reveal: reveal)
    }
    /// More of a PDF was read.
    func readMore() { if !query.text.isEmpty, file != nil { run(reveal: false) } }

    private func run(reveal: Bool) {
        round.end()
        guard let file, !query.text.isEmpty else { return finish([], [], reveal: false) }
        let now = Round(), query = query, known = recognized(file.path)
        round = now
        queue.async { [weak self] in
            guard let self, !now.isOver else { return }
            if kept?.path != file.path || kept?.stamp != file.stamp { kept = nil }
            if kept == nil {
                guard let pdf = PDFDocument(url: file.url) else { return DispatchQueue.main.async { if !now.isOver { self.finish([], [], reveal: false) } } }
                var pages: [PageWords] = []
                for i in 0..<pdf.pageCount {
                    if now.isOver { return }
                    pages.append(autoreleasepool { PageWords(pdf.page(at: i)?.string ?? "") })
                }
                kept = (file.path, file.stamp, pages)
            }
            var pages = kept!.pages
            if let known, known.pages.count == pages.count { for (i, page) in known.pages.enumerated() where page.recognized { pages[i] = PageWords(page.lines) } }
            var found: [Match] = []
            if let pattern = Self.pattern(query, loose: PageWords.loseSpaces(pages)) {
                for (i, page) in pages.enumerated() {
                    for range in page.places(of: pattern, stopped: { now.isOver }) { found.append(Match(page: i, range: range)) }
                    if now.isOver { return }
                }
            }
            DispatchQueue.main.async { if !now.isOver { self.finish(pages, found, reveal: reveal) } }
        }
    }
    private func finish(_ pages: [PageWords], _ found: [Match], reveal: Bool) {
        let here = at.flatMap { matches.indices.contains($0) ? matches[$0] : nil }
        words = pages
        if found != matches { matches = found }
        let now = reveal ? nil : here.flatMap(found.firstIndex)
        if now != at { at = now }
        view?.showFound()
        if reveal { view?.reveal() }
        changed?()
    }

    /// Goes to a match, or with nil to none.
    func go(to i: Int?) {
        at = i.flatMap { matches.indices.contains($0) ? $0 : nil }
        view?.showFound()
        if let at { view?.go(to: matches[at]) }
        changed?()
    }
    func goToNearest() { go(to: view?.nearest()) }
    /// For the bar of a PDF that is open alone.
    func step(_ by: Int) {
        guard !matches.isEmpty else { return }
        guard let at else { return goToNearest() }
        go(to: (at + by + matches.count) % matches.count)
    }

    /// Where a match is on its page, a box for each line or word, in the page's own measure.
    func boxes(_ match: Match, on page: PDFPage) -> [CGRect] { words.indices.contains(match.page) ? words[match.page].boxes(match.range, on: page) : [] }

    /// What to look for, as a regular expression over `PageWords.text`. With `loose`, spaces may be missing there.
    static func pattern(_ query: Query, loose: Bool = false) -> NSRegularExpression? {
        var source = PageWords.plain(query.text)
        if !query.pattern {
            var out = "", before: Character?
            for letter in source {
                if letter.isWhitespace { if before?.isWhitespace != true { out += loose ? "\\s*" : "\\s+" } }
                else {
                    // A word may be divided at the end of a line.
                    if let before, before.isLetter, letter.isLetter { out += "(?:-\\n)?" }
                    out += letter == "-" ? "-\\n?" : NSRegularExpression.escapedPattern(for: String(letter))
                }
                before = letter
            }
            source = out
        }
        if query.wholeWord { source = "(?<![\\p{L}\\p{N}_])(?:\(source))(?![\\p{L}\\p{N}_])" }
        return try? NSRegularExpression(pattern: source, options: query.matchCase ? [.anchorsMatchLines] : [.anchorsMatchLines, .caseInsensitive])
    }
}

/// What a page says, written plainly so that it can be searched: without accents, joined letters such as ﬁ, or curly
/// quotes, and with one space or line end between words. It knows where each letter came from.
struct PageWords {
    private(set) var text = ""
    /// For each UTF-16 unit of `text`, where it starts in what the page says, and where it ends.
    private var starts: [Int32] = [], ends: [Int32] = []
    /// The lines that were recognized in a picture of the page, and where each starts. Empty if the page has text of its own.
    private var lines: [(from: Int, line: DocumentLine)] = []

    init(_ string: String) { read(string) }
    init(_ lines: [DocumentLine]) {
        var all = ""
        for line in lines { self.lines.append((all.utf16.count, line)); all += line.text + "\n" }
        read(all)
    }
    private mutating func read(_ string: String) {
        var at = 0, out = String.UnicodeScalarView(), space: (from: Int, to: Int, line: Bool)?
        func put(_ scalar: Unicode.Scalar, _ from: Int, _ to: Int) {
            out.append(scalar)
            for _ in 0..<UTF16.width(scalar) { starts.append(Int32(from)); ends.append(Int32(to)) }
        }
        for scalar in string.unicodeScalars {
            let from = at
            at += UTF16.width(scalar)
            if scalar.properties.isWhitespace || scalar.value == 0 {
                space = (space?.from ?? from, at, space?.line == true || CharacterSet.newlines.contains(scalar))
                continue
            }
            if let gap = space { put(gap.line ? "\n" : " ", gap.from, gap.to); space = nil }
            for plain in Self.plain(scalar) { put(plain, from, at) }
        }
        text = String(out)
    }
    private static func plain(_ scalar: Unicode.Scalar) -> [Unicode.Scalar] {
        if scalar.isASCII { return [scalar] }
        switch scalar {
        case "‘", "’", "′": return ["'"]
        case "“", "”": return ["\""]
        case "‐", "‑", "–", "—", "−": return ["-"]
        case "\u{ad}", "\u{200b}", "\u{feff}": return [] // seen by nobody
        default: return String(scalar).decomposedStringWithCompatibilityMapping.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark && !$0.properties.isWhitespace }
        }
    }
    /// What is searched for, written the same way.
    static func plain(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars { if scalar.properties.isWhitespace { out.append(scalar) } else { out.append(contentsOf: plain(scalar)) } }
        return String(out)
    }

    func places(of pattern: NSRegularExpression, stopped: () -> Bool) -> [NSRange] {
        var found: [NSRange] = []
        pattern.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: starts.count)) { match, _, stop in
            if stopped() { stop.pointee = true; return }
            guard let range = match?.range, range.length > 0 else { return }
            let from = Int(starts[range.location]), to = Int(ends[NSMaxRange(range) - 1])
            found.append(NSRange(location: from, length: to - from))
        }
        return found
    }

    func boxes(_ range: NSRange, on page: PDFPage) -> [CGRect] {
        guard !lines.isEmpty else {
            guard let selection = page.selection(for: range) else { return [] }
            return selection.selectionsByLine().map { $0.bounds(for: page) }.filter { $0.width > 0 && $0.height > 0 }
        }
        // Recognized words have their place on the page as it shows, which may be turned.
        let turn = page.transform(for: .cropBox), shown = page.bounds(for: .cropBox).applying(turn)
        return lines.filter { $0.from < NSMaxRange(range) && $0.from + $0.line.text.utf16.count > range.location }.compactMap { from, line in
            guard let (left, right) = Self.across(line, NSRange(location: range.location - from, length: range.length)) else { return nil }
            return CGRect(x: shown.minX + left * shown.width, y: shown.minY + (1 - line.y - line.height) * shown.height, width: (right - left) * shown.width, height: line.height * shown.height).applying(turn.inverted())
        }
    }
    /// From where to where the words are that this part of a line is in.
    private static func across(_ line: DocumentLine, _ range: NSRange) -> (Double, Double)? {
        guard let edges = line.edges else { return (0, 1) }
        var at = 0, left: Double?, right = 0.0
        for (i, word) in line.text.split(separator: " ", omittingEmptySubsequences: false).enumerated() where 2 * i + 1 < edges.count {
            let end = at + word.utf16.count
            if !word.isEmpty, at < NSMaxRange(range), end > range.location { left = left ?? edges[2 * i]; right = edges[2 * i + 1] }
            at = end + 1
        }
        return left.map { ($0, right) }
    }

    /// Some PDFs have no spaces between many of their words: see LostSpaces.
    static func loseSpaces(_ pages: [PageWords]) -> Bool {
        var words = 0, long = 0
        for page in pages { for word in page.text.split(whereSeparator: { !$0.isLetter }) { words += 1; if word.count > 14 { long += 1 } } }
        return long >= 3 && Double(long) >= 0.015 * Double(words)
    }
}

// MARK: on the pages

/// Lies over a page and marks what was found there.
final class FoundMarks: NSView {
    private weak var pages: PagesView?
    let page: PDFPage
    init(_ pages: PagesView, _ page: PDFPage) {
        self.pages = pages; self.page = page
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("not in a file") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        guard let pages, let theme = pages.theme, let number = pages.document?.index(for: page) else { return }
        // PDFKit turns this view along with a turned page, so it always has the page's own measure.
        let whole = page.bounds(for: .cropBox)
        guard whole.width > 0, whole.height > 0 else { return }
        let across = bounds.width / whole.width, down = bounds.height / whole.height
        for (match, isCurrent) in pages.found(on: number) {
            NSColor(theme.accent).withAlphaComponent(isCurrent ? 0.55 : 0.25).setFill() // as in the note
            for box in pages.search?.boxes(match, on: page) ?? [] {
                let y = isFlipped ? whole.maxY - box.maxY : box.minY - whole.minY
                NSBezierPath(roundedRect: NSRect(x: (box.minX - whole.minX) * across, y: y * down, width: box.width * across, height: box.height * down).insetBy(dx: -1, dy: 0), xRadius: 2, yRadius: 2).fill()
            }
        }
    }
}

extension PagesView: PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let marks = FoundMarks(self, page)
        layers.add(marks)
        return marks
    }
    func showFound() {
        byPage = Dictionary(grouping: (search?.matches ?? []).enumerated().map { ($0.offset, $0.element) }, by: \.1.page)
        layers.allObjects.forEach { $0.needsDisplay = true }
    }
    func found(on page: Int) -> [(DocumentSearch.Match, Bool)] { (byPage[page] ?? []).map { ($0.1, $0.0 == search?.at) } }

    /// Where a match is in the viewer.
    private func place(_ match: DocumentSearch.Match) -> NSRect? {
        guard let page = document?.page(at: match.page), let boxes = search?.boxes(match, on: page), let first = boxes.first else { return nil }
        return convert(boxes.dropFirst().reduce(first) { $0.union($1) }, from: page)
    }
    private func isInView(_ match: DocumentSearch.Match) -> Bool { place(match).map { bounds.contains(NSPoint(x: min(max($0.midX, 1), bounds.width - 1), y: $0.midY)) } ?? false }

    /// The first match from the top of what shows, or else from the start.
    func nearest() -> Int? {
        guard let search, !search.matches.isEmpty else { return nil }
        guard let (page, _) = DocumentPages.place(self) else { return 0 }
        return search.matches.firstIndex { $0.page > page || $0.page == page && (place($0).map { isFlipped ? $0.maxY > 0 : $0.minY < bounds.height } ?? false) } ?? 0
    }
    /// Shows a match while something is typed. More typing looks again from where the person was, not from there.
    func reveal() {
        guard let search, !search.matches.isEmpty else { return }
        if let revealed, let now = DocumentPages.place(self), now.0 == revealed.to.0, abs(now.1 - revealed.to.1) < 0.005, let page = document?.page(at: revealed.from.0) {
            go(to: DocumentPages.destination(page, revealed.from.1))
        }
        let from = DocumentPages.place(self)
        revealed = nil
        let shown = Set(visiblePages.compactMap { document?.index(for: $0) })
        guard !search.matches.contains(where: { shown.contains($0.page) && isInView($0) }), let i = nearest() else { return }
        go(to: search.matches[i])
        if let from, let to = DocumentPages.place(self) { revealed = (from, to) }
    }
    /// Scrolls as little as needed: so that all of its page shows, if that fits, or else not so that it is at the very edge.
    func go(to match: DocumentSearch.Match) {
        guard let page = document?.page(at: match.page) else { return }
        revealed = nil
        layoutDocumentView()
        if let place = place(match), let area = documentView {
            let whole = convert(page.bounds(for: .cropBox), from: page)
            if whole.height <= bounds.height, whole.minX <= place.minX, whole.width <= bounds.width + 1 {
                area.scrollToVisible(convert(whole, to: area))
            } else if !bounds.insetBy(dx: 0, dy: min(24, bounds.height / 4)).contains(NSRect(x: bounds.midX, y: place.minY, width: 1, height: place.height)) || place.minX < 0 || place.maxX > bounds.width {
                area.scrollToVisible(convert(place, to: area).insetBy(dx: -12, dy: -bounds.height / 3))
            }
        } else { go(to: page) }
        clicked(page)
    }
}
