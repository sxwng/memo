import AppKit
import Combine

/// Where one of a note's headings is in a document.
struct DocumentLink: Equatable {
    /// The document's path, and the page it starts on, counted from 0, with how far down.
    var document: String, page: Int, y: Double?
    /// "p. 12–15", with the numbers printed on the pages if the PDF has them.
    var pages: String
    /// The last page it goes on to, and whether a person chose the place.
    var last: Int, pinned = false
}
/// A heading of a note, as NoteSection has it, and the documents it is in, the surest first.
struct LinkedHeading: Equatable {
    var heading: String, nth: Int, links: [DocumentLink]
    var message: [String: Any] {
        ["heading": heading, "nth": nth, "documents": links.map { link in
            ["path": link.document, "name": Ref.document(link.document).name, "page": link.page, "pages": link.pages, "y": link.y as Any? ?? NSNull(), "pinned": link.pinned] as [String: Any]
        }]
    }
}

/// The PDFs in the notes folder: which one is open beside each note, and where each note's headings are in them. Links are
/// never written in the notes. They are found again whenever a note or a PDF changes, and only what a person decided is kept.
///
/// A PDF belongs to the folder it is in: only notes there, or in folders inside it, are linked to it. A subject's docs folder,
/// where Memo puts them, counts as the subject itself.
final class Documents: ObservableObject {
    /// A document beside a note, and where it was left.
    struct Beside: Codable, Equatable { var document: String, page = 0, y = 0.0, open = true }
    struct Pair: Codable, Equatable { var note: String, document: String; var heading: String? }
    private struct Saved: Codable {
        var beside: [String: Beside] = [:], attached: [Pair] = [], unlinked: [Pair] = []
        var alone: Beside?
        var settled: Set<String>? // not in files from before Memo filed PDFs
        var pins: [Pin]? // nor in files from before links could be corrected
    }
    /// The place a person chose for a heading, which counts for more than what Memo finds. `nth` tells headings apart that say the same.
    struct Pin: Codable, Equatable { var note: String, heading: String, nth: Int, document: String, page: Int; var y: Double? }
    /// One heading of a note.
    struct Heading: Hashable { var text: String, nth: Int }
    /// The page being read in the viewer.
    struct Viewed: Equatable { var document: String, page: Int, y: Double?, label: String }
    /// A place to go to in the document that shows. Each has an id, so that going to the same place again works.
    struct Target: Equatable { let id = UUID(); var document: String, page: Int, y: Double? }

    /// What is open, by the note's path; "" is for when no note is open.
    @Published private(set) var open: [String: String] = [:]
    @Published private(set) var target: Target?
    /// The document that is being read, once that takes a while.
    @Published private(set) var reading: String?
    /// The headings of each open note, and those that are in PDFs.
    @Published private(set) var headings: [String: [Heading]] = [:]
    @Published private(set) var linked: [String: [LinkedHeading]] = [:]
    /// Called when more is known about documents, or a person changed what is linked.
    var changed: (() -> Void)?
    var viewed: Viewed? { didSet { if viewed != oldValue { viewedChanged?() } } }
    var viewedChanged: (() -> Void)?

    private let library: Library
    private var saved = Saved()
    private var file: URL { library.dataFolder.appendingPathComponent("documents.json") }
    private var saving: DispatchWorkItem?

    init(library: Library) {
        self.library = library
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))) ?? Saved()
        showSaved()
        readingQueue.async { DocumentReader.cleanUp() }
    }
    deinit { stop.on = true }

    private func save() {
        saving?.cancel()
        saving = nil
        guard library.problem == nil else { return }
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }
    /// Scrolling changes where a document was left all the time, so that is saved a moment later.
    private func saveSoon() {
        guard saving == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saving = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
    func saveNow() { if let saving { saving.cancel(); save() } }

    /// PDFs outside docs folders that stay where they are: see Filing. nil until it has looked for the first time.
    var settled: Set<String>? { get { saved.settled } set { if newValue != saved.settled { saved.settled = newValue; saveSoon() } } }

    // MARK: which documents are a note's

    /// Whether a note may be linked to a document: it is in the document's subject, or in a folder inside that.
    static func covers(_ document: String, _ note: String) -> Bool {
        let folder = Library.subject(of: Ref.document(document).parent)
        return folder.isEmpty || Ref.note(note).parent == folder || note.hasPrefix(folder + "/")
    }
    /// A note's documents: first those that were put on it, then those with the same number (Lecture 24), then the others,
    /// the nearest folder first.
    func of(_ note: String) -> [String] {
        let number = SeriesNumbers(Ref.note(note).name)
        func rank(_ document: String) -> Int {
            if isAttached(document, to: note) { return 0 }
            return switch number.agrees(with: SeriesNumbers(Ref.document(document).name)) { case true: 1; case nil: 2; case false: 3 }
        }
        let own: [(path: String, rank: Int, depth: Int)] = library.documents.filter { Self.covers($0, note) }.map { ($0, rank($0), Library.subject(of: Ref.document($0).parent).split(separator: "/").count) }
        return own.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.depth != b.depth ? a.depth > b.depth : a.path.localizedStandardCompare(b.path) == .orderedAscending
        }.map(\.path)
    }
    /// Whether a note has any.
    func has(_ note: String) -> Bool { library.documents.contains { Self.covers($0, note) } }
    func isAttached(_ document: String, to note: String) -> Bool { saved.attached.contains(Pair(note: note, document: document)) }
    /// Someone put this document on this note, which says more than any number in their names.
    func attach(_ document: String, to note: String) {
        guard !isAttached(document, to: note) else { return }
        saved.attached.append(Pair(note: note, document: document))
        save()
        changed?()
    }

    // MARK: what a person corrected

    /// What was decided about a heading, to be able to go back to it.
    struct Decided { fileprivate var pins: [Pin], unlinked: [Pair] }
    func decided(_ heading: Heading, of note: String) -> Decided {
        Decided(pins: (saved.pins ?? []).filter { $0.note == note && $0.heading == heading.text && $0.nth == heading.nth }, unlinked: saved.unlinked.filter { $0.note == note && $0.heading == heading.text })
    }
    func decide(_ heading: Heading, of note: String, _ decided: Decided) {
        let before = self.decided(heading, of: note)
        saved.pins = (saved.pins ?? []).filter { !before.pins.contains($0) } + decided.pins
        saved.unlinked = saved.unlinked.filter { !before.unlinked.contains($0) } + decided.unlinked
        save()
        changed?()
    }
    /// Links a heading to this place, instead of any other in the same document.
    func pin(_ heading: Heading, of note: String, to document: String, page: Int, y: Double?) {
        var now = decided(heading, of: note)
        now.pins.removeAll { $0.document == document }; now.unlinked.removeAll { $0.document == document }
        now.pins.append(Pin(note: note, heading: heading.text, nth: heading.nth, document: document, page: page, y: y))
        decide(heading, of: note, now)
    }
    /// Has Memo find the heading in this document by itself again.
    func unpin(_ heading: Heading, of note: String, from document: String) {
        var now = decided(heading, of: note)
        now.pins.removeAll { $0.document == document }; now.unlinked.removeAll { $0.document == document }
        decide(heading, of: note, now)
    }
    /// Takes away a wrong link, for good.
    func unlink(_ heading: Heading, of note: String, from document: String) {
        var now = decided(heading, of: note)
        now.pins.removeAll { $0.document == document }
        if !now.unlinked.contains(where: { $0.document == document }) { now.unlinked.append(Pair(note: note, document: document, heading: heading.text)) }
        decide(heading, of: note, now)
    }
    /// Corrections stay with their headings when others are added, taken away or reworded.
    private func follow(_ new: [Heading], of note: String) {
        guard let old = headings[note] else { headings[note] = new; return }
        guard old != new else { return }
        headings[note] = new
        guard let pins = saved.pins, pins.contains(where: { $0.note == note }) || saved.unlinked.contains(where: { $0.note == note }) else { return }
        var gone: [Int] = [], added: [Int] = []
        for change in new.map(\.text).difference(from: old.map(\.text)) { switch change { case .remove(let at, _, _): gone.append(at); case .insert(let at, _, _): added.append(at) } }
        var now = Dictionary(uniqueKeysWithValues: zip(old.indices.filter { !gone.contains($0) }.map { old[$0] }, new.indices.filter { !added.contains($0) }.map { new[$0] }))
        if gone.count == 1, gone == added {
            now[old[gone[0]]] = new[gone[0]]
            for i in saved.unlinked.indices where saved.unlinked[i].note == note && saved.unlinked[i].heading == old[gone[0]].text && !new.contains(where: { $0.text == old[gone[0]].text }) { saved.unlinked[i].heading = new[gone[0]].text }
        }
        let taken = Set(now.values)
        saved.pins = pins.compactMap { pin in
            guard pin.note == note else { return pin }
            let heading = Heading(text: pin.heading, nth: pin.nth)
            guard let to = now[heading] else { return taken.contains(heading) ? nil : pin } // one that was cut may be pasted again
            var pin = pin
            (pin.heading, pin.nth) = (to.text, to.nth)
            return pin
        }
        saveSoon()
    }

    // MARK: what is open

    private func showSaved() {
        var now = saved.beside.filter { $0.value.open }.mapValues(\.document)
        now[""] = saved.alone.flatMap { $0.open ? $0.document : nil }
        now = now.filter { library.documents.contains($0.value) }
        if now != open { open = now }
    }
    /// The document beside a note, or alone when there is no note.
    func shown(for note: String?) -> String? { open[note ?? ""] }
    private subscript(_ note: String?) -> Beside? {
        get { note.map { saved.beside[$0] } ?? saved.alone }
        set { if let note { saved.beside[note] = newValue } else { saved.alone = newValue } }
    }
    /// Where the document beside a note was left, also when it is closed now.
    func left(for note: String?) -> Beside? { self[note].flatMap { library.documents.contains($0.document) ? $0 : nil } }

    /// Opens a document beside a note, or alone, where it was left there, or at a page.
    func show(_ document: String, page: Int? = nil, y: Double? = nil, for note: String?) {
        var beside = self[note].flatMap { $0.document == document ? $0 : nil } ?? Beside(document: document)
        beside.open = true
        if let page { beside.page = page; beside.y = 0 } // the viewer says exactly where, once it is there
        self[note] = beside
        save()
        target = page.map { Target(document: document, page: $0, y: y) }
        showSaved()
    }
    /// The viewer went there. If it closes and opens again, it opens where it was left.
    func went(to target: Target) { if self.target == target { self.target = nil } }
    func hide(for note: String?) {
        self[note]?.open = false
        save()
        showSaved()
    }
    func scrolled(_ document: String, page: Int, y: Double, for note: String?) {
        guard var beside = self[note], beside.document == document, beside.page != page || abs(beside.y - y) > 0.001 else { return }
        (beside.page, beside.y) = (page, y)
        self[note] = beside
        saveSoon()
    }

    /// Memo moved or renamed something, or threw it away.
    func moved(from old: Ref, to new: Ref) {
        let note = { Library.moved(Ref.note($0), from: old, to: new).path }, document = { Library.moved(Ref.document($0), from: old, to: new).path }
        let pair = { (p: Pair) in Pair(note: note(p.note), document: document(p.document), heading: p.heading) }
        saved.beside = Dictionary(saved.beside.map { (note($0.key), Beside(document: document($0.value.document), page: $0.value.page, y: $0.value.y, open: $0.value.open)) }, uniquingKeysWith: { a, _ in a })
        saved.attached = saved.attached.map(pair); saved.unlinked = saved.unlinked.map(pair)
        saved.pins = saved.pins?.map { var pin = $0; (pin.note, pin.document) = (note(pin.note), document(pin.document)); return pin }
        headings = Dictionary(headings.map { (note($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        linked = Dictionary(linked.map { (note($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        if let alone = saved.alone { saved.alone?.document = document(alone.document) }
        saved.settled = saved.settled.map { Set($0.map(document)) }
        if old.kind == .document, !Library.isDocumentFolder(new.parent) { saved.settled?.insert(new.path) } // someone put it there
        // What was read stays read.
        let known = indexes
        indexes = [:]
        for (path, index) in known { indexes[document(path)] = index }
        save()
        showSaved()
    }
    func removed(_ ref: Ref) {
        let gone = { (path: String, kind: Ref.Kind) in ref == Ref(path: path, kind: kind) || ref.isFolder && path.hasPrefix(ref.path + "/") }
        saved.beside = saved.beside.filter { !gone($0.key, .note) && !gone($0.value.document, .document) }
        for list in [\Saved.attached, \Saved.unlinked] { saved[keyPath: list].removeAll { gone($0.note, .note) || gone($0.document, .document) } }
        saved.pins?.removeAll { gone($0.note, .note) || gone($0.document, .document) }
        if let alone = saved.alone, gone(alone.document, .document) { saved.alone = nil }
        save()
        showSaved()
    }
    /// The files changed, by Memo or outside it.
    func filesChanged() {
        showSaved()
        // One that is open and was written again is shown again.
        let now = Dictionary(open.values.map { ($0, Library.stamp(library.url(.document($0)))) }, uniquingKeysWith: { a, _ in a })
        if now != stamps { stamps = now }
    }
    @Published private var stamps: [String: Date?] = [:]

    // MARK: reading

    private final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var on: Bool { get { lock.withLock { value } } set { lock.withLock { value = newValue } } }
    }
    private let stop = Stop()
    private let readingQueue = DispatchQueue(label: "memo.documents.reading", qos: .utility), matchingQueue = DispatchQueue(label: "memo.documents.matching", qos: .userInitiated)
    /// What has been read, by path. An index is only used on the matching queue; nil is a PDF that can't be read.
    private var indexes: [String: (stamp: Date?, index: DocumentIndex?)] = [:]
    /// Those to read, and those with pages that are pictures, which take longer and come after all the others.
    private var waiting: [String] = [], pictures: [String] = [], isReading = false
    /// This many pictures are read at a time, so that a long scan doesn't keep others waiting.
    private static let atOnce = 30

    /// Asks for documents to be read, the ones asked for last first.
    private func read(_ documents: [String]) {
        guard !documents.isEmpty else { return }
        waiting = documents + waiting.filter { !documents.contains($0) }
        readNext()
    }
    private func readNext() {
        guard !isReading, !waiting.isEmpty || !pictures.isEmpty else { return }
        let deep = waiting.isEmpty, path = deep ? pictures.removeFirst() : waiting.removeFirst()
        let url = library.url(.document(path)), stamp = Library.stamp(url), stop = stop
        guard library.documents.contains(path), deep || (indexes[path].map { $0.stamp != stamp } ?? true) else { return readNext() }
        isReading = true
        // Most take no time. One that does says so, and shows that Memo is at work on it.
        let slow = DispatchWorkItem { [weak self] in self?.reading = path }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: slow)
        readingQueue.async { [weak self] in
            var index: DocumentIndex?, failed = false
            do { index = try DocumentReader.read(url, pictures: deep ? Self.atOnce : 0, stopped: { stop.on }).map(DocumentIndex.init) }
            catch { failed = true; NSLog("Memo: the pictures in a PDF couldn't be read: %@", String(describing: error)) } // tried again the next time Memo opens
            DispatchQueue.main.async {
                slow.cancel()
                guard let self, !stop.on else { return }
                if self.reading != nil { self.reading = nil }
                self.isReading = false
                if !failed {
                    self.indexes[path] = (stamp, index)
                    if index?.text.pages.contains(where: \.unread) == true, !self.pictures.contains(path) { self.pictures.append(path) }
                    self.announce()
                }
                self.readNext()
            }
        }
    }
    /// Calls `changed` once for several documents that are read right after each other.
    private func announce() {
        guard !announcing else { return }
        announcing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.announcing = false; self?.changed?() }
    }
    private var announcing = false
    /// What was read from a document. If that isn't known yet, it is read, after which `changed` is called.
    func text(of document: String) -> DocumentText? {
        guard let known = indexes[document], known.stamp == Library.stamp(library.url(.document(document))) else { read([document]); return nil }
        return known.index?.text
    }
    /// Lets go of what was read for notes that aren't open any more.
    func keepOnly(for notes: [String]) {
        headings = headings.filter { notes.contains($0.key) }; linked = linked.filter { notes.contains($0.key) }
        indexes = indexes.filter { document, _ in notes.contains { Self.covers(document, $0) } }
        for list in [\Documents.waiting, \Documents.pictures] { self[keyPath: list].removeAll { document in !notes.contains { Self.covers(document, $0) } } }
    }

    // MARK: linking

    /// The most documents one heading is linked to, and how much less sure than the best the others may be.
    private static let most = 3, behind = 0.2

    /// Finds a note's headings in its documents, and has those not read yet read, after which `changed` is called.
    func links(of note: String, _ text: String, done: @escaping ([LinkedHeading]) -> Void) {
        find(note, text) { [weak self] linked in
            if let self, self.linked[note] ?? [] != linked { self.linked[note] = linked }
            done(linked)
        }
    }
    private func find(_ note: String, _ text: String, done: @escaping ([LinkedHeading]) -> Void) {
        let number = SeriesNumbers(Ref.note(note).name)
        // Documents with another number (Lecture 31, for the notes of Lecture 24) aren't even read.
        let own = of(note).compactMap { path -> (path: String, belongs: Bool)? in
            if isAttached(path, to: note) { return (path, true) }
            if PDFExport.isExport(library.url(.document(path))) { return nil }
            return switch number.agrees(with: SeriesNumbers(Ref.document(path).name)) { case false: nil; case true: (path, true); case nil: (path, false) }
        }
        guard !own.isEmpty || shown(for: note) != nil || saved.pins?.contains(where: { $0.note == note }) == true, text.contains("#") else { if headings[note]?.isEmpty == false { headings[note] = [] }; return done([]) }
        follow(NoteScan(text).headings.reduce(into: ([Heading](), [String: Int]())) { all, heading in
            all.0.append(Heading(text: heading, nth: all.1[heading, default: 0])); all.1[heading, default: 0] += 1
        }.0, of: note)
        let pins = (saved.pins ?? []).filter { $0.note == note && library.documents.contains($0.document) }
        let texts = Dictionary(uniqueKeysWithValues: Set(pins.map(\.document)).compactMap { path in indexes[path]?.index.map { (path, $0.text) } })
        read(Set(own.map(\.path) + pins.map(\.document)).sorted().filter { path in indexes[path].map { $0.stamp != Library.stamp(library.url(.document(path))) } ?? true })
        let known = own.compactMap { document in indexes[document.path]?.index.map { (document.path, document.belongs, $0) } }
        let unlinked = Set(saved.unlinked.filter { $0.note == note }.map { [$0.heading ?? "", $0.document] })
        matchingQueue.async {
            let sections = NoteSection.all(in: text)
            let found = known.map { path, belongs, index in (path, belongs, index, index.places(of: sections, belongs: belongs)) }
            let linked = sections.enumerated().compactMap { i, section -> LinkedHeading? in
                let chosen = pins.filter { $0.heading == section.heading && $0.nth == section.nth }.map { pin in
                    let text = texts[pin.document], page = min(pin.page, max(0, (text?.pages.count ?? .max) - 1))
                    return DocumentLink(document: pin.document, page: page, y: pin.y, pages: text.map { Self.pages(DocumentPlace(first: page, last: page, sure: 1), $0) } ?? "p. \(page + 1)", last: page, pinned: true)
                }
                var here = found.compactMap { path, belongs, index, places in places[i].map { (path: path, belongs: belongs, place: $0, index: index) } }.filter { match in !unlinked.contains([section.heading, match.path]) && !chosen.contains { $0.document == match.path } }
                // A numbered problem is in one document only, unless a document is surely the note's.
                if here.contains(where: \.belongs), DocumentIndex.Numbered(section.words) != nil { here.removeAll { !$0.belongs } }
                here = here.enumerated().sorted { $0.element.belongs != $1.element.belongs ? $0.element.belongs : $0.element.place.sure != $1.element.place.sure ? $0.element.place.sure > $1.element.place.sure : $0.offset < $1.offset }.map(\.element)
                let best = here.map(\.place.sure).max() ?? 0
                let links = chosen + here.filter { $0.belongs || $0.place.sure >= best - Self.behind }.prefix(max(0, Self.most - chosen.count)).map {
                    DocumentLink(document: $0.path, page: $0.place.first, y: $0.place.y, pages: Self.pages($0.place, $0.index.text), last: $0.place.last)
                }
                return links.isEmpty ? nil : LinkedHeading(heading: section.heading, nth: section.nth, links: links)
            }
            DispatchQueue.main.async { done(linked) }
        }
    }
    static func pages(_ place: DocumentPlace, _ text: DocumentText) -> String {
        let label = { (page: Int) in text.pages[page].label.isEmpty ? "\(page + 1)" : text.pages[page].label }
        return "p. " + label(place.first) + (place.last > place.first ? "–" + label(place.last) : "")
    }
}

extension Ref.Kind {
    /// The icon in the sidebar and the search.
    var symbol: String { switch self { case .note: "doc.text"; case .folder: "folder.fill"; case .document: "book.pages" } }
}
