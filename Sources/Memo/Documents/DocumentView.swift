import CoreTransferable
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The document viewer: a PDF beside the open note, or in its place when there is none.
struct DocumentPane: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var documents: Documents
    @ObservedObject var search: DocumentSearch
    var path: String, note: String?, theme: Theme
    @StateObject private var state = DocumentState()

    var body: some View {
        let name = Ref.document(path).name
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Menu {
                    if let note {
                        let others = documents.of(note)
                        if others.contains(where: { $0 != path }) {
                            Section("This note’s PDFs") {
                                ForEach(others, id: \.self) { other in
                                    Toggle(Ref.document(other).name, isOn: Binding(get: { other == path }, set: { _ in workspace.showDocument(other) }))
                                }
                            }
                        }
                    }
                    Button("Fit Width") { state.fit() }
                    Button("Show in Finder") { workspace.showInFinder(.document(path)) }
                    Button("Replace with Another PDF…") { workspace.replaceDocument(path) }
                    Divider()
                    Button(Command.addPDF.title) { workspace.perform(.addPDF) }
                } label: {
                    HStack(spacing: 5) {
                        Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.text)
                        Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold)).foregroundStyle(theme.muted)
                    }.contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(path.replacingOccurrences(of: "/", with: " › ")).accessibilityLabel(name)
                Spacer(minLength: 8)
                if documents.reading == path {
                    ProgressView().controlSize(.mini).padding(.trailing, 4).help("Reading its pages, to find your headings in them")
                }
                if state.count > 0 {
                    Text(state.place).font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.muted).lineLimit(1).fixedSize().padding(.trailing, 4)
                }
                IconButton(symbol: "minus.magnifyingglass", help: "Smaller", theme: theme, size: 12) { state.zoom(by: 1 / 1.2) }
                IconButton(symbol: "plus.magnifyingglass", help: "Larger", theme: theme, size: 12) { state.zoom(by: 1.2) }
                IconButton(symbol: "xmark", help: "Close PDF", theme: theme, size: 11) { workspace.hideDocument() }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 32).ruled(.bottom, theme)
            if search.bar, note == nil { DocumentFindBar(search: search, theme: theme) }
            ZStack {
                DocumentPages(state: state, documents: documents, url: workspace.library.url(.document(path)), path: path, note: note, stamp: Library.stamp(workspace.library.url(.document(path))), target: documents.target, theme: theme,
                              marks: note.map { HeadingMark.all(documents.linked[$0] ?? [], in: path) } ?? [], headings: note.flatMap { documents.headings[$0] } ?? [], workspace: workspace)
                if state.isBroken { Text("This PDF can’t be opened.").note(theme).frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.side) }
            }
        }
        .background(theme.side)
        .accessibilityElement(children: .contain).accessibilityLabel("PDF: \(name)")
    }
}

/// The find bar of a PDF that is open alone. Beside a note, the bar in the note searches both.
private struct DocumentFindBar: View {
    @ObservedObject var search: DocumentSearch
    var theme: Theme
    @State private var query = DocumentSearch.Query()
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 2) {
            TextField("Find", text: $query.text, prompt: Text("")).textFieldStyle(.plain).font(.system(size: 13)).focused($typing)
                .overlay(alignment: .leading) { if query.text.isEmpty { Text("Find").font(.system(size: 13)).foregroundStyle(theme.muted).allowsHitTesting(false).accessibilityHidden(true) } }
                .onKeyPress(keys: [.return]) { press in search.step(press.modifiers.contains(.shift) ? -1 : 1); return .handled }
                .onExitCommand { search.bar = false }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(theme.page, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(typing ? theme.accent : theme.line))
                .padding(.trailing, 6)
            if !query.text.isEmpty {
                Text(search.matches.isEmpty ? "None" : search.at.map { "\($0 + 1) of \(search.matches.count)" } ?? "\(search.matches.count) found")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.muted).fixedSize().padding(.trailing, 4)
            }
            IconButton(symbol: "arrow.up", help: "Previous", theme: theme, size: 11) { search.step(-1) }.disabled(search.matches.isEmpty)
            IconButton(symbol: "arrow.down", help: "Next", theme: theme, size: 11) { search.step(1) }.disabled(search.matches.isEmpty)
            IconButton(symbol: "textformat", help: "Match capitals", theme: theme, size: 12, on: query.matchCase) { query.matchCase.toggle() }
            IconButton(symbol: "textformat.abc.dottedunderline", help: "Whole words", theme: theme, size: 12, on: query.wholeWord) { query.wholeWord.toggle() }
            IconButton(symbol: "asterisk", help: "Pattern (regular expression)", theme: theme, size: 11, on: query.pattern) { query.pattern.toggle() }
            IconButton(symbol: "xmark", help: "Close", theme: theme, size: 11) { search.bar = false }
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 38).ruled(.bottom, theme)
        .onAppear { typing = true }
        .onChange(of: search.focus) { typing = true }
        .onChange(of: query) { search.look(for: query, reveal: true) }
    }
}

/// What the viewer's bar shows about the pages, and does to them.
final class DocumentState: ObservableObject {
    @Published var place = ""
    @Published var count = 0
    @Published var isBroken = false
    weak var view: PDFView?

    func zoom(by factor: CGFloat) {
        guard let view else { return }
        fits = false
        view.scaleFactor = min(view.maxScaleFactor, max(view.minScaleFactor, view.scaleFactor * factor))
    }
    /// Whether pages are as wide as the viewer, whatever its width, until the person zooms.
    private var fits = true
    func fit() { fits = true; keepFitting() }
    /// PDFKit's own way of fitting forgets the scroll bar, which then covers the edge of the page.
    func keepFitting() {
        guard fits, let view, view.document != nil, view.bounds.width > 0, let room = view.documentView?.enclosingScrollView?.contentView.frame.width else { return }
        let scale = view.scaleFactorForSizeToFit * (room - 2) / view.bounds.width // any wider and it would scroll sideways too
        if scale > 0, abs(scale - view.scaleFactor) > 0.0005 { view.scaleFactor = scale }
    }
    /// The page being read: the one a third of the way down, or the last one when there is no more to scroll.
    static func page(_ view: PDFView) -> PDFPage? {
        if let pdf = view.document, let last = pdf.page(at: pdf.pageCount - 1), let area = view.documentView, area.visibleRect.height < area.bounds.height,
           view.bounds.insetBy(dx: -5000, dy: -3).contains(view.convert(last.bounds(for: .cropBox), from: last)) { return last }
        return view.page(for: NSPoint(x: view.bounds.midX, y: view.isFlipped ? view.bounds.height / 3 : view.bounds.height * 2 / 3), nearest: true)
    }
    /// The page that was clicked or gone to, and what was at the top then. It is the one being read until the pages scroll,
    /// also when several fit in the viewer.
    private var picked: (page: PDFPage, top: (Int, Double))?
    func pick(_ page: PDFPage?, _ view: PDFView) {
        picked = page.flatMap { page in DocumentPages.place(view).map { (page, $0) } }
        note(view)
    }
    func current(_ view: PDFView) -> PDFPage? {
        if let picked, picked.page.document === view.document, let top = DocumentPages.place(view), top.0 == picked.top.0, abs(top.1 - picked.top.1) < 0.01 { return picked.page }
        picked = nil
        return Self.page(view)
    }
    func note(_ view: PDFView) {
        guard let pdf = view.document, let page = current(view) else { if count != 0 { count = 0 }; return }
        let at = pdf.index(for: page), label = page.label ?? "", number = "\(at + 1)"
        // A book's page 12 may be the PDF's 30th.
        let text = label.isEmpty || label == number ? "\(number) of \(pdf.pageCount)" : "p. \(label) (\(number) of \(pdf.pageCount))"
        if text != place { place = text }
        if count != pdf.pageCount { count = pdf.pageCount }
    }
}

/// The pages themselves.
struct DocumentPages: NSViewRepresentable {
    var state: DocumentState, documents: Documents
    var url: URL, path: String, note: String?, stamp: Date?
    var target: Documents.Target?
    var theme: Theme
    var marks: [HeadingMark], headings: [Documents.Heading]
    var workspace: Workspace

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> PagesFrame {
        let frame = PagesFrame(), view = frame.pages
        view.displayMode = .singlePageContinuous
        view.minScaleFactor = 0.1; view.maxScaleFactor = 8
        view.delegate = context.coordinator
        view.clipsToBounds = true
        view.pageOverlayViewProvider = view
        view.unregisterDraggedTypes() // files dropped here belong to the note
        context.coordinator.watch(view)
        return frame
    }
    static func dismantleNSView(_ frame: PagesFrame, coordinator: Coordinator) {
        let view = frame.pages, search = view.search
        DispatchQueue.main.async { search?.closed(view) } // not while the window is being drawn
    }
    func updateNSView(_ frame: PagesFrame, context: Context) {
        let view = frame.pages
        view.search = workspace.documentSearch
        view.backgroundColor = NSColor(theme.side)
        view.headings = headings
        frame.strip = note == nil ? 0 : Pencil.strip
        view.clicked = { [weak view, weak coordinator = context.coordinator] in if let view { coordinator?.clicked(view, $0) } }
        view.open = { [weak workspace] in workspace?.active?.goToHeading($0) }
        if let note {
            view.pin = { [weak workspace, path] in workspace?.pin($0, of: note, to: path, page: $1, y: $2) }
            view.unpin = { [weak workspace, path] in workspace?.unpin($0, of: note, from: path) }
            view.unlink = { [weak workspace, path] in workspace?.unlink($0, of: note, from: path) }
        }
        context.coordinator.update(view, self)
        view.show(marks, theme)
    }

    final class Coordinator: NSObject, PDFViewDelegate {
        private var shown: (path: String, note: String?, stamp: Date?)?
        private var gone: UUID?
        private var pages: DocumentPages?
        /// Where the viewer is going, until it is there. Scrolling isn't the person's meanwhile.
        private var going: (page: Int, y: Double)?
        /// The page to count as the one being read once it is there.
        private var picking: Int?

        func watch(_ view: PDFView) {
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(moved(_:)), name: .PDFViewPageChanged, object: view)
            center.addObserver(self, selector: #selector(zoomed(_:)), name: .PDFViewScaleChanged, object: view)
            center.addObserver(self, selector: #selector(resized(_:)), name: NSView.frameDidChangeNotification, object: view)
            view.postsFrameChangedNotifications = true
        }
        deinit { NotificationCenter.default.removeObserver(self) }

        func update(_ view: PDFView, _ pages: DocumentPages) {
            self.pages = pages
            pages.state.view = view
            if shown?.path != pages.path || shown?.note != pages.note || shown?.stamp != pages.stamp {
                going = (0, 0)
                let sameFile = shown?.path == pages.path && shown?.stamp == pages.stamp
                shown = (pages.path, pages.note, pages.stamp)
                if !sameFile {
                    let pdf = PDFDocument(url: pages.url)
                    view.document = pdf
                    let state = pages.state
                    state.fit()
                    let search = pages.workspace.documentSearch, path = pages.path, url = pages.url, stamp = pages.stamp
                    DispatchQueue.main.async { // not while the window is being drawn
                        state.isBroken = pdf == nil; state.note(view)
                        if let view = view as? PagesView, view.document === pdf { search.opened(path, url, stamp, in: view) }
                    }
                    if let scroll = view.documentView?.enclosingScrollView {
                        let clip = scroll.contentView
                        scroll.autohidesScrollers = true // no empty track along the bottom
                        clip.postsBoundsChangedNotifications = true
                        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
                        NotificationCenter.default.addObserver(self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: clip)
                    }
                }
                if let target = pages.target, target.document == pages.path { go(view, to: target) }
                else { let left = pages.documents.left(for: pages.note); go(view, left?.page ?? 0, left?.y ?? 0) }
            } else if let target = pages.target, target.id != gone, target.document == pages.path { go(view, to: target) }
        }
        private func go(_ view: PDFView, to target: Documents.Target) {
            gone = target.id
            let documents = pages?.documents
            DispatchQueue.main.async { documents?.went(to: target) } // not while the window is being drawn
            let y = DocumentPages.start(target.y, view.document?.page(at: target.page))
            picking = target.page
            go(view, target.page, y)
            point(view, to: target.page, y > 0 ? target.y : nil)
        }
        /// Goes to a page, `y` of the way down.
        private func go(_ view: PDFView, _ page: Int, _ y: Double) {
            going = (page, y)
            arrive(view)
            // The pages may only now get their size.
            DispatchQueue.main.async { [weak self, weak view] in if let view { self?.arrive(view, finally: true) } }
        }
        /// Until the viewer has its size there is nowhere to go: then `resized` comes back here.
        private func arrive(_ view: PDFView, finally: Bool = false) {
            guard let going, let pages, view.bounds.width > 0, view.window != nil else { return }
            pages.state.keepFitting()
            if let pdf = view.document, let page = pdf.page(at: min(max(0, going.page), pdf.pageCount - 1)) {
                view.layoutDocumentView()
                view.go(to: DocumentPages.destination(page, going.y))
            }
            guard finally else { return }
            self.going = nil
            if let picking { pages.state.pick(view.document?.page(at: picking), view) }
            picking = nil
            arrived(view)
        }
        private func arrived(_ view: PDFView) {
            (view as? PagesView)?.place()
            guard let pages, going == nil, view.window != nil, view.bounds.width > 0 else { return }
            pages.state.note(view)
            tell(view)
            if let (page, y) = DocumentPages.place(view) { pages.documents.scrolled(pages.path, page: page, y: y, for: pages.note) }
        }
        /// Which page is being read, for headings to be linked to it: the one the bar names.
        private func tell(_ view: PDFView) {
            guard let pages, let pdf = view.document, let page = pages.state.current(view) else { return }
            let number = pdf.index(for: page), top = DocumentPages.place(view), box = page.bounds(for: .cropBox)
            // A page of text is linked to from where it was scrolled to; a slide as a whole.
            let y = top.flatMap { $0.0 == number && $0.1 > 0.05 && box.height > box.width ? min(1, $0.1 + 0.02) : nil }
            let label = page.label ?? ""
            pages.documents.viewed = .init(document: pages.path, page: number, y: y, label: "p. " + (label.isEmpty ? "\(number + 1)" : label))
        }
        func clicked(_ view: PDFView, _ page: PDFPage) { pages?.state.pick(page, view); tell(view) }
        @objc private func zoomed(_ note: Notification) { (note.object as? PagesView)?.place() }
        /// Draws a line around a page for a moment: several slides may be in view, and the last ones can't come to the top.
        /// With `y`, around what is there on the page.
        private func point(_ view: PDFView, to number: Int, _ y: Double?) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, let pages, let page = view.document?.page(at: number) else { return }
                var place = page.bounds(for: .cropBox)
                if let y, page.rotation == 0 { place = CGRect(x: place.minX + 8, y: place.maxY - (y + 0.03) * place.height, width: place.width - 16, height: 0.04 * place.height) }
                let frame = view.convert(place, from: page), mark = PageMark(frame: frame.insetBy(dx: -1, dy: -1))
                view.subviews.filter { $0 is PageMark }.forEach { $0.removeFromSuperview() }
                mark.wantsLayer = true
                mark.layer?.borderWidth = 3; mark.layer?.cornerRadius = 3
                mark.layer?.borderColor = NSColor(pages.theme.accent).cgColor
                view.addSubview(mark)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; mark.animator().alphaValue = 0 }, completionHandler: { mark.removeFromSuperview() })
                }
            }
        }
        private final class PageMark: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
        /// What was at the top stays there when the viewer gets wider or narrower.
        @objc private func resized(_ note: Notification) {
            guard let view = note.object as? PDFView, let pages else { return }
            if going == nil, let left = pages.documents.left(for: pages.note), left.document == pages.path { going = (left.page, left.y) }
            if let going { go(view, going.page, going.y) }
        }
        @objc private func moved(_ note: Notification) { if let view = note.object as? PDFView { pages?.state.note(view) } }
        @objc private func scrolled(_ note: Notification) { if let view = pages?.state.view { arrived(view) } }

        /// Links in a PDF may lead to web pages, never to files or other apps.
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) { if url.isWebLink { pages?.workspace.openInBrowser(url) } }
    }

    static func destination(_ page: PDFPage, _ y: Double) -> PDFDestination {
        let box = page.bounds(for: .cropBox)
        return PDFDestination(page: page, at: NSPoint(x: box.minX, y: box.maxY - y * box.height))
    }
    /// Where to start for something that is `y` of the way down a page: a little above it, so that it isn't cut off, or at the
    /// top of the page if it is near that, or if the page is a slide.
    static func start(_ y: Double?, _ page: PDFPage?) -> Double {
        guard let y, y > 0.15, let page else { return 0 }
        let box = page.bounds(for: .cropBox)
        return (page.rotation % 180 == 0 ? box.height > box.width : box.width > box.height) ? y - 0.02 : 0
    }
    /// The page at the top of the view, and how far down it the view starts.
    static func place(_ view: PDFView) -> (Int, Double)? {
        guard let pdf = view.document, view.bounds.height > 0, let page = view.page(for: NSPoint(x: view.bounds.midX, y: view.isFlipped ? 4 : view.bounds.height - 4), nearest: true) else { return nil }
        let box = page.bounds(for: .cropBox), top = view.convert(NSPoint(x: view.bounds.midX, y: view.isFlipped ? 0 : view.bounds.height), to: page)
        return (pdf.index(for: page), min(1, max(0, (box.maxY - top.y) / max(1, box.height))))
    }
}

/// The line between the note and the viewer, to drag it.
struct DocumentGrip: View {
    @EnvironmentObject var workspace: Workspace
    var total: CGFloat
    @State private var start: Double?

    var body: some View {
        Color.clear.frame(width: 9).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? Self.width(workspace.documentShare, of: total)
                    start = from
                    workspace.documentShare = Self.width((from - drag.translation.width) / total, of: total) / total
                }
                .onEnded { _ in start = nil; workspace.remember() })
            .accessibilityHidden(true)
    }
    /// How wide the viewer is: its share of the room, with enough left for the note.
    static func width(_ share: Double, of total: CGFloat) -> CGFloat {
        total < 600 ? (total / 2).rounded() : min(total - 320, max(280, total * share)).rounded()
    }
}

/// What can be dropped in the sidebar: rows of the sidebar itself, and files.
enum Dropped: Transferable {
    case row(String), file(URL)
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (url: URL) in Dropped.file(url) }
        ProxyRepresentation { (text: String) in Dropped.row(text) }
    }
}

/// Small pictures of pages, for the card that shows when the pointer rests on a heading's icon.
final class PagePictures {
    static let shared = PagePictures()
    private let lock = NSLock()
    private var last: (key: String, pdf: PDFDocument)?

    /// A page `width` pixels wide. Of an upright page, the part from `y` on, which can be read at that size.
    func picture(of file: URL, page number: Int, y: Double, width: CGFloat) -> Data? {
        lock.withLock {
            let key = file.path + "\(Library.stamp(file)?.timeIntervalSince1970 ?? 0)"
            if last?.key != key { last = PDFDocument(url: file).map { (key, $0) } }
            guard last?.key == key, let page = last?.pdf.page(at: number) else { return nil }
            let box = page.bounds(for: .cropBox), across = page.rotation % 180 == 0 ? box.width : box.height
            guard across > 1, var picture = DocumentReader.picture(of: page, scale: width / across) else { return nil }
            if picture.height > picture.width {
                let high = Int(Double(picture.width) * 0.75), top = min(picture.height - high, max(0, Int((y - 0.02) * Double(picture.height))))
                picture = picture.cropping(to: CGRect(x: 0, y: top, width: picture.width, height: high)) ?? picture
            }
            return NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])
        }
    }
}
