import AppKit
import Combine
import MemoShared
import PDFKit
import SwiftUI

struct Notice: Identifiable {
    let id = UUID()
    var text: String
    var action: (label: String, run: () -> Void)?
    /// Called when the person closes it with the ×.
    var dismissed: (() -> Void)?
}

/// The window's state: open tabs, the sidebar, and every action the menus and buttons carry out.
final class Workspace: ObservableObject {
    struct Tab: Identifiable, Equatable {
        let id = UUID()
        var path: String
        /// The note this tab showed before a click in the sidebar replaced it.
        var replaced: String?
    }
    private struct Saved: Codable { var tabs: [String] = []; var active: Int?; var expanded: [String] = []; var sidebar = true; var width = 250.0
        // Not in files from before there was a choice.
        var order: String?; var reversed: Bool?
        var panel: String?; var panelWidth: Int?; var panelSort: String?, panelSortAll: String?
        var notesOpen: Bool?; var outlineOpen: Bool?; var outlineHeight: Double?
        var pdfFolder: String?, documentShare: Double?
        var imageFolders: [String]?
        var starredOpen: Bool?, starredPart: Bool?, outlinePart: Bool?
    }

    let library: Library
    let settings: SettingsStore
    let links: NoteLinks
    let search: SearchModel
    /// The PDFs beside notes.
    let documents: Documents
    /// Finds words in the PDF that shows.
    let documentSearch = DocumentSearch()
    private var watching: AnyCancellable?, watchingStars: AnyCancellable?
    private var filing: Filing?
    private var imageOffer: ImageOffer?
    private var outsideMoves: OutsideMoves?
    /// The folders whose images stay where they are, because the person said so: see ImageOffer.
    var settledImages: Set<String> = [] { didSet { if settledImages != oldValue { remember() } } }
    let resources: URL
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeID: UUID? { didSet { if activeID != oldValue { history = nil; showsLinkedFrom = false; cancelExport(); documentSearch.bar = false; documentSearch.look(for: .init()); DispatchQueue.main.async { [weak self] in self?.active?.sendViewed(); self?.active?.findAgain() } } } }
    /// The open note's version history, while it shows in place of the editor.
    @Published private(set) var history: HistoryModel?
    /// Asking for the name of a version to save.
    @Published var savingVersion = false
    @Published var expanded: Set<String> = [] { didSet { remember() } }
    @Published var sidebarVisible = true { didSet { if sidebarVisible != oldValue { sidebarChanged() } } }
    /// The sidebar's parts, one above the other, and each can be folded away: what is starred, the notes, and the open
    /// note's outline, which its page sends. When the notes are open too, the outline is this high.
    @Published var starredOpen = true { didSet { if starredOpen != oldValue { remember() } } }
    @Published var notesOpen = true { didSet { if notesOpen != oldValue { remember() } } }
    @Published var outlineOpen = true { didSet { if outlineOpen != oldValue { sidebarChanged() } } }
    @Published var outlineHeight = 240.0
    /// Whether a part is there at all: see SidebarPart. Starred also needs something with a star.
    @Published var showsStarredPart = true { didSet { if showsStarredPart != oldValue { remember() } } }
    @Published var showsOutlinePart = true { didSet { if showsOutlinePart != oldValue { sidebarChanged() } } }
    var showsOutline: Bool { sidebarVisible && showsOutlinePart && outlineOpen }
    private func sidebarChanged() {
        remember()
        editors.values.forEach { $0.sendOutline() }
    }
    @Published var sidebarWidth = 250.0
    /// The panel on the right of the note, which lists what its terms mean. The page draws it: see panel.js.
    @Published var showsDefinitions = false { didSet { if showsDefinitions != oldValue { panelChanged() } } }
    var panelWidth = 280 { didSet { if panelWidth != oldValue { panelChanged() } } }
    /// How it lists a note's terms: from A to Z, or as the note uses them.
    var panelSort = "name" { didSet { if panelSort != oldValue { panelChanged() } } }
    /// And all notes' terms: from A to Z, or by folder.
    var panelSortAll = "name" { didSet { if panelSortAll != oldValue { panelChanged() } } }
    /// Only while definitions are turned on. A PDF takes the panel's place.
    var definitionsShown: Bool { definitionsShown(for: activeTab?.path) }
    func definitionsShown(for note: String?) -> Bool { showsDefinitions && settings.value.definitions && documents.shown(for: note) == nil }
    /// The part of the window beside the sidebar that a PDF takes.
    @Published var documentShare = 0.5
    private func panelChanged() {
        remember()
        editors.values.forEach { $0.sendPanel() }
    }
    @Published var sorting = Sorting() { didSet { remember() } }
    @Published var selection: Ref?
    /// The row whose options are showing.
    @Published var options: Ref?
    /// Whether they show at its row under Starred, not at the one among the notes.
    private var optionsAtStar = false
    func showOptions(_ ref: Ref, starred: Bool = false) { optionsAtStar = starred; options = ref }
    func optionsShown(_ ref: Ref, starred: Bool = false) -> Binding<Bool> {
        Binding(get: { self.options == ref && self.optionsAtStar == starred }, set: { if !$0, self.options == ref, self.optionsAtStar == starred { self.options = nil } })
    }
    /// A row the list of notes should scroll to.
    @Published var scrollTo: Ref?
    @Published var showSettings = false
    /// The list of notes that link to the open one.
    @Published var showsLinkedFrom = false
    /// The PDF being made, while Memo asks where it should go.
    @Published private(set) var exporting: PDFExport?
    /// Where the last PDF was saved, written with ~.
    private var lastPDFFolder: String?
    weak var openTabPlace: NSView?
    /// Which button of the formatting bar has its label showing.
    let tips = Tips()
    @Published var notice: Notice? { didSet { if notice == nil, oldValue != nil { imageOffer?.look() } } }
    /// Raised to put the cursor in the search box.
    @Published var searchFocus = 0
    private(set) var editors: [UUID: EditorController] = [:]
    private var restoring = true
    /// Set while Memo itself moves something, when tabs and filters still have the old paths.
    private var moving = false
    var isTesting = false
    var log: ((String) -> Void)?
    weak var window: NSWindow?
    var downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    /// Leaving Memo: a web page in the browser, a file in Finder. The tests swap these out.
    var openInBrowser: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var fetchImage: (URL) async throws -> WebImage.Picture = WebImage.fetch
    var selectInFinder: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var choosePDFPlace: (String, URL, NSWindow?, @escaping (URL?) -> Void) -> Void = PDFExport.ask
    var choosePDFs: (Bool, NSWindow?, @escaping ([URL]) -> Void) -> Void = Workspace.askForPDFs
    var sharePDFFile: (URL, NSView, @escaping (Bool, Error?) -> Void) -> Void = ShareMenu.show

    init(library: Library, settings: SettingsStore, resources: URL) {
        self.library = library
        self.settings = settings
        self.resources = resources
        links = NoteLinks(library: library)
        search = SearchModel(library: library, links: links)
        documents = Documents(library: library)
        watching = documents.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        // Rows, tabs and their menus show who has a star.
        watchingStars = library.$starred.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
        library.changed = { [weak self] in self?.filesChanged() }
        links.changed = { [weak self] in
            guard let self else { return }
            editors.values.forEach { $0.sendTags(); $0.sendDefinitions() }
            if !search.query.isEmpty { search.refresh() }
            imageOffer?.look()
        }
        documents.viewedChanged = { [weak self] in self?.active?.sendViewed() }
        documents.changed = { [weak self] in self?.editors.values.forEach { $0.findInDocuments() }; self?.documentSearch.readMore() }
        documentSearch.recognized = { [weak self] in self?.documents.text(of: $0) }
        documentSearch.changed = { [weak self] in self?.active?.sendFound() }
        restore()
        links.refresh()
        filing = Filing(self)
        imageOffer = ImageOffer(self)
        outsideMoves = OutsideMoves(self)
    }

    var active: EditorController? { activeID.flatMap { editors[$0] } }
    var activeTab: Tab? { tabs.first { $0.id == activeID } }

    // MARK: remembering the window

    private var stateFile: URL { library.dataFolder.appendingPathComponent("window.json") }
    private func restore() {
        let saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: stateFile))) ?? Saved()
        expanded = Set(saved.expanded)
        sidebarVisible = saved.sidebar
        sidebarWidth = min(480, max(190, saved.width))
        sorting = Sorting(order: saved.order.flatMap(Sorting.Order.init) ?? .name, reversed: saved.reversed ?? false)
        showsDefinitions = saved.panel == "definitions"
        panelSort = saved.panelSort == "note" ? "note" : "name"
        panelSortAll = saved.panelSortAll == "folder" ? "folder" : "name"
        notesOpen = saved.notesOpen ?? true
        outlineOpen = saved.outlineOpen ?? true
        starredOpen = saved.starredOpen ?? true
        showsStarredPart = saved.starredPart ?? true
        showsOutlinePart = saved.outlinePart ?? true
        outlineHeight = max(60, saved.outlineHeight ?? outlineHeight)
        lastPDFFolder = saved.pdfFolder
        settledImages = Set(saved.imageFolders ?? [])
        documentShare = min(0.8, max(0.2, saved.documentShare ?? documentShare))
        panelWidth = min(480, max(200, saved.panelWidth ?? panelWidth))
        for path in saved.tabs where library.exists(.note(path)) { add(path, focus: nil) }
        if let i = saved.active, tabs.indices.contains(i) { activeID = tabs[i].id } else { activeID = tabs.last?.id }
        restoring = false
        if library.problem == nil { library.history.cleanUp() }
    }
    /// After the window moves to another folder: what the tests changed about the old workspace.
    func carryOver(from old: Workspace) {
        isTesting = old.isTesting
        downloads = old.downloads
        log = old.log
        openInBrowser = old.openInBrowser
        fetchImage = old.fetchImage
        selectInFinder = old.selectInFinder
        choosePDFPlace = old.choosePDFPlace
        choosePDFs = old.choosePDFs
        sharePDFFile = old.sharePDFFile
        library.discard = old.library.discard
    }

    /// Opens the Welcome note, putting a fresh copy at the top of Memos if there is none.
    static let welcomeName = "Welcome to Memo"
    func openWelcome() {
        let name = Self.welcomeName
        if !library.exists(.note(name)) {
            do {
                let text = try String(contentsOf: resources.appendingPathComponent("web/welcome.md"), encoding: .utf8)
                _ = try library.createNote(in: "", name: name, text: text)
            } catch { return show(MemoError("The Welcome note couldn't be made: \(error.localizedDescription)")) }
        }
        open(name, newTab: true, focus: nil)
    }

    func remember() {
        guard !restoring, library.problem == nil else { return }
        let saved = Saved(tabs: tabs.map(\.path), active: tabs.firstIndex { $0.id == activeID }, expanded: expanded.sorted(), sidebar: sidebarVisible, width: sidebarWidth, order: sorting.order.rawValue, reversed: sorting.reversed, panel: showsDefinitions ? "definitions" : nil, panelWidth: panelWidth, panelSort: panelSort, panelSortAll: panelSortAll, notesOpen: notesOpen, outlineOpen: outlineOpen, outlineHeight: outlineHeight, pdfFolder: lastPDFFolder, documentShare: documentShare, imageFolders: settledImages.isEmpty ? nil : settledImages.sorted(), starredOpen: starredOpen, starredPart: showsStarredPart, outlinePart: showsOutlinePart)
        try? JSONEncoder().encode(saved).write(to: stateFile, options: .atomic)
    }

    // MARK: telling the person something

    func notify(_ text: String, action: (String, () -> Void)? = nil) {
        let fresh = Notice(text: text, action: action.map { (label: $0.0, run: $0.1) })
        say(fresh)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in if self?.notice?.id == fresh.id { self?.notice = nil } }
    }
    /// Unlike notify, this stays until it is answered or something else is said.
    func say(_ fresh: Notice) {
        log?("notice: " + fresh.text)
        notice = fresh
    }
    func show(_ error: Error) {
        log?("error: " + error.localizedDescription)
        guard !isTesting else { return }
        let alert = NSAlert()
        alert.messageText = error.localizedDescription
        if let window, window.isVisible, window.attachedSheet == nil { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    // MARK: tabs

    @discardableResult
    private func add(_ path: String, focus: String?) -> Tab {
        let tab = Tab(path: path)
        let place = tabs.firstIndex { $0.id == activeID }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: restoring ? tabs.count : place)
        editors[tab.id] = EditorController(path: path, workspace: self, focus: focus)
        return tab
    }

    /// Opens a note. A click in the sidebar reuses the current tab if nothing was edited or run in it;
    /// otherwise the note gets a tab of its own. A note that is already open is shown where it is.
    func open(_ path: String, newTab: Bool, focus: String? = "text", at place: Place? = nil) {
        guard library.exists(.note(path)) else { return show(MemoError("“\(Ref.note(path).name)” no longer exists.")) }
        // A PDF that was open alone comes along beside a note it belongs to.
        if active == nil, let left = documents.left(for: nil), left.open, documents.left(for: path) == nil, Documents.covers(left.document, path) { documents.show(left.document, page: left.page, y: left.y, for: path) }
        selection = .note(path)
        if let tab = tabs.first(where: { $0.path == path }) {
            if newTab, tab.id == activeID, let before = tab.replaced, library.exists(.note(before)), !tabs.contains(where: { $0.path == before }), let i = tabs.firstIndex(of: tab) {
                // "Open in New Tab" after the click already showed it here: give the old note its tab back.
                tabs[i].replaced = nil
                let returned = Tab(path: before)
                tabs.insert(returned, at: i)
                editors[returned.id] = EditorController(path: before, workspace: self, focus: nil)
            }
            activate(tab.id)
        } else if !newTab, let id = activeID, let i = tabs.firstIndex(where: { $0.id == id }), let editor = editors[id], !editor.touched {
            let before = tabs[i].path
            history = nil
            documentSearch.look(for: .init())
            editor.close()
            editors[id] = EditorController(path: path, workspace: self, focus: focus)
            tabs[i].path = path
            tabs[i].replaced = before
        } else {
            activeID = add(path, focus: focus).id
        }
        if let place { active?.show(place) }
        remember()
    }

    func activate(_ id: UUID) {
        activeID = id
        history = nil
        if let tab = activeTab { selection = .note(tab.path) }
        remember()
        focusEditor()
    }

    private func focusEditor() {
        DispatchQueue.main.async { [weak self] in if let web = self?.active?.web { web.window?.makeFirstResponder(web) } }
    }

    func close(_ id: UUID, saving: Bool = true) {
        guard let i = tabs.firstIndex(where: { $0.id == id }), let editor = editors.removeValue(forKey: id) else { return }
        tabs.remove(at: i)
        if activeID == id { activeID = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id }
        documents.keepOnly(for: tabs.map(\.path))
        if saving { editor.flush { editor.close() } } else { editor.close() }
        remember()
    }
    /// Puts a tab in another place in the row. Which one is open stays the same.
    func moveTab(_ id: UUID, to place: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == id }), i != place, tabs.indices.contains(place) else { return }
        var order = tabs
        order.insert(order.remove(at: i), at: place)
        tabs = order
        remember()
    }
    private func step(_ by: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activate(tabs[(i + by + tabs.count) % tabs.count].id)
    }
    func selectTab(_ number: Int) {
        guard !tabs.isEmpty else { return }
        activate((number == 9 ? tabs.last! : tabs[min(number - 1, tabs.count - 1)]).id)
    }

    func flushAll(_ done: @escaping () -> Void) {
        let group = DispatchGroup()
        for editor in editors.values { group.enter(); editor.flush { group.leave() } }
        // What was typed last may have reworded a heading that was linked by hand.
        group.notify(queue: .main) { [documents] in documents.saveNow(); done() }
    }

    private func filesChanged() {
        guard !moving else { return }
        documents.filesChanged()
        filing?.look()
        outsideMoves?.look()
        for editor in editors.values { editor.sendNotes(); editor.reloadIfChanged(); editor.sendPanel(); editor.findInDocuments() }
        links.refresh()
        search.refresh()
        let missing = tabs.filter { !library.exists(.note($0.path)) }
        guard !missing.isEmpty else { return }
        // Some apps replace a file by deleting it first, so look again before closing its tab.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            for tab in missing where tabs.contains(where: { $0.id == tab.id && $0.path == tab.path }) && !library.exists(.note(tab.path)) {
                close(tab.id, saving: false)
                notify("“\(Ref.note(tab.path).name)” was moved or deleted outside Memo, so its tab was closed.")
            }
        }
    }
    func settingsChanged() {
        editors.values.forEach { $0.sendSettings(); $0.sendPanel(); $0.sendInfo(); $0.scheduleVersion() }
        history?.render(jump: false)
    }

    // MARK: notes and folders

    /// New things go in the selected folder, or beside the selected note.
    private var currentFolder: String {
        guard let selection, library.exists(selection) else { return "" }
        let folder = selection.isFolder ? selection.path : selection.parent
        // Nothing new goes in the archive, where it wouldn't show.
        return library.archivedRoot(of: .folder(folder))?.parent ?? folder
    }
    /// Expands the folders something is in, so its row shows.
    func reveal(_ ref: Ref) {
        var parent = ref.parent
        while !parent.isEmpty { expanded.insert(parent); parent = Ref.folder(parent).parent }
    }

    func newNote(in folder: String? = nil) {
        do {
            let ref = try library.createNote(in: folder ?? Library.subject(of: currentFolder)) // docs is for PDFs
            documents.removed(ref) // what was open beside an earlier note of this name
            reveal(ref)
            open(ref.path, newTab: true, focus: "title")
        } catch { show(error) }
    }
    func newFolder(in folder: String? = nil) {
        do {
            let ref = try library.createFolder(in: folder ?? currentFolder)
            reveal(ref)
            selection = ref
            if !sidebarVisible { sidebarVisible = true }
            notesOpen = true
            showOptions(ref)
        } catch { show(error) }
    }

    func rename(_ ref: Ref, to name: String, done: @escaping () -> Void = {}) {
        relocate(ref, done: done) { try self.library.rename(ref, to: name) }
    }
    func move(_ ref: Ref, into folder: String) {
        guard ref.parent != folder, ref.path != folder || !ref.isFolder else { return }
        relocate(ref) { try self.library.move(ref, into: folder) }
    }
    /// Moves what was dragged onto a folder ("" is the top level). false if it was something else.
    func drop(_ things: [Dropped], into folder: String) -> Bool {
        var refs: [Ref] = [], files: [URL] = []
        for thing in things { switch thing { case .row(let token): Ref(token: token).map { refs.append($0) }; case .file(let url): if url.isPDF { files.append(url) } } }
        refs.forEach { move($0, into: folder) }
        if !files.isEmpty { addDocuments(files, to: folder) }
        return !refs.isEmpty || !files.isEmpty
    }
    private func relocate(_ old: Ref, done: @escaping () -> Void = {}, _ work: @escaping () throws -> Ref) {
        flushAll { [self] in
            do {
                moving = true
                defer { moving = false }
                let new = try work()
                documents.moved(from: old, to: new)
                outsideMoves?.moved(from: old, to: new)
                for i in tabs.indices where old.kind != .document && (old.isFolder || tabs[i].path == old.path) {
                    tabs[i].path = Library.moved(tabs[i].path, from: old, to: new)
                    if let before = tabs[i].replaced { tabs[i].replaced = Library.moved(before, from: old, to: new) }
                }
                if old.isFolder {
                    expanded = Set(expanded.map { Library.moved($0, from: old, to: new) })
                    settledImages = Set(settledImages.map { Library.moved($0, from: old, to: new) })
                }
                if selection == old { selection = new }
                if options == old { options = nil }
                search.moved(from: old, to: new)
                for tab in tabs { editors[tab.id]?.relocated(to: tab.path) }
                editors.values.forEach { $0.sendNotes(); $0.findInDocuments() }
                reveal(new)
                remember()
                links.refresh()
                search.refresh()
            } catch { show(error) }
            done()
        }
    }

    /// Moves one PDF. Nothing else changes until `filesMoved`, which comes after the last of several.
    func move(_ ref: Ref, to place: Ref) -> Ref? {
        moving = true
        defer { moving = false }
        do {
            let new = try library.file(ref, to: place)
            documents.moved(from: ref, to: new)
            outsideMoves?.moved(from: ref, to: new)
            if selection == ref { selection = new }
            if options == ref { options = nil }
            return new
        } catch { show(error); return nil }
    }
    func filesMoved() { filesChanged() }

    /// Has links follow images and PDFs that moved, {from: to}. `before` is the library's index from before the move.
    func followFiles(_ before: FileIndex, _ moves: [String: String], done: @escaping (Library.Rewritten) -> Void = { _ in }) {
        // Mostly no note links to them, and then what is being typed isn't disturbed.
        guard !moves.isEmpty, !library.outdatedLinks(before, moves).isEmpty else { return done([:]) }
        flushAll { [self] in
            let changes = library.outdatedLinks(before, moves)
            library.writeLinks(changes)
            showRewritten(changes)
            done(changes)
        }
    }
    func showRewritten(_ changes: Library.Rewritten) {
        for editor in editors.values where changes[editor.path] != nil { editor.reloadIfChanged() }
        links.refresh()
        search.refresh()
    }

    /// Moves the images in a folder, or in all of Memos, to imgs, and has the notes that show them follow. `only` leaves
    /// out the others.
    func fileImages(in folder: String = "", only: Set<String>? = nil) {
        flushAll { [self] in
            let before = library.fileIndex, images = library.looseImages(in: folder).filter { only?.contains($0) ?? true }
            guard !images.isEmpty else { return }
            let filed: Library.FiledImages
            moving = true
            do { filed = try library.fileImages(images) } catch { moving = false; return show(error) }
            let changes = library.outdatedLinks(before, filed.moves)
            library.writeLinks(changes)
            moving = false
            showRewritten(changes)
            filesChanged()
            settledImages.subtract(filed.moves.keys.map(ImageOffer.folder)) // so later ones there are asked about
            notify("\(counted(filed.moves.count, "image")) moved to \(Library.imageStorage).", action: ("Undo", { [weak self] in self?.unfileImages(filed, changes) }))
        }
    }
    private func unfileImages(_ filed: Library.FiledImages, _ changes: Library.Rewritten) {
        flushAll { [self] in
            let before = library.fileIndex
            moving = true
            let back = library.unfileImages(filed)
            settledImages.formUnion(back.values.map(ImageOffer.folder))
            // Only when everything is back where it was does each note say again what it said.
            if back.count == filed.moves.count { restoreLinks(changes) }
            let rest = library.outdatedLinks(before, back)
            library.writeLinks(rest)
            moving = false
            showRewritten(changes.merging(rest) { a, _ in a })
            filesChanged()
            if back.count < filed.moves.count { notify("\(counted(filed.moves.count - back.count, "image")) stayed in \(Library.imageStorage), because there is another file in the old place now.") }
        }
    }
    /// Gives notes back the links they had. One that was edited meanwhile keeps the edits.
    func restoreLinks(_ changes: Library.Rewritten) {
        library.writeLinks(changes.filter { path, text in (try? library.read(path)) == text.after }.mapValues { (before: $0.after, after: $0.before) })
        for editor in editors.values where changes[editor.path] != nil { editor.reloadIfChanged() }
    }

    func trash(_ ref: Ref) {
        options = nil
        flushAll { [self] in
            do {
                try library.trash(ref)
                documents.removed(ref)
                for tab in tabs where ref == .note(tab.path) || ref.isFolder && tab.path.hasPrefix(ref.path + "/") { close(tab.id, saving: false) }
                if selection == ref { selection = activeTab.map { .note($0.path) } }
                notify("“\(ref.name)” was moved to the Trash.")
            } catch { show(error) }
        }
    }
    /// Takes something out of the sidebar, and closes it. Its files stay as they are, and the search still finds it.
    func archive(_ ref: Ref) {
        options = nil
        let closing = tabs.filter { ref == .note($0.path) || ref.isFolder && $0.path.hasPrefix(ref.path + "/") }.map(\.path), open = activeTab?.path
        library.archive(ref)
        for tab in tabs where closing.contains(tab.path) { close(tab.id) }
        if active == nil, let alone = shownDocument, library.archivedRoot(of: .document(alone)) != nil { hideDocument() }
        if let selection, library.archivedRoot(of: selection) != nil { self.selection = activeTab.map { .note($0.path) } }
        search.refresh()
        notify("“\(ref.name)” is archived. Search still finds it.", action: ("Undo", { [weak self] in
            guard let self else { return }
            unarchive(ref, saying: false)
            for path in closing where library.exists(.note(path)) { self.open(path, newTab: true, focus: nil) }
            if let open, let tab = tabs.first(where: { $0.path == open }) { activate(tab.id) }
        }))
    }
    /// Puts something back in the sidebar, where it was.
    func unarchive(_ ref: Ref, saying: Bool = true) {
        library.unarchive(ref)
        reveal(ref)
        if library.archived.isEmpty, search.folder == SearchModel.archive { search.clear() } else { search.refresh() }
        if saying { selection = ref; notify("“\(ref.name)” is back in the sidebar.") }
    }
    /// Lists what was archived, where the search shows what it finds.
    private func showArchive() {
        sidebarVisible = true; notesOpen = true
        search.clear()
        search.folder = SearchModel.archive
    }
    func showInFinder(_ ref: Ref) { selectInFinder(library.url(ref)) }

    /// Lists the notes that have a tag.
    func showTag(_ tag: String) {
        if !sidebarVisible { sidebarVisible = true }
        notesOpen = true
        search.clear()
        search.query = "#" + tag
    }

    // MARK: PDFs beside notes

    /// The PDF that shows: the open note's, or one by itself when no note is open.
    var shownDocument: String? { history == nil ? documents.shown(for: activeTab?.path) : nil }

    /// Opens a PDF beside the open note, or alone.
    func showDocument(_ path: String, page: Int? = nil, y: Double? = nil) {
        guard library.exists(.document(path)) else { return show(MemoError("“\(Ref.document(path).name)” no longer exists.")) }
        history = nil
        documents.show(path, page: page, y: y, for: activeTab?.path)
        active?.sendPanel()
        active?.findInDocuments() // a PDF of another subject can be linked too, by hand
    }
    func hideDocument() {
        documents.hide(for: activeTab?.path)
        active?.sendPanel()
        active?.sendViewed()
    }
    /// Shows the PDF that was beside the note, or the one that fits it best. If there is none, asks for one.
    private func toggleDocument() {
        if shownDocument != nil { return hideDocument() }
        if let left = documents.left(for: activeTab?.path) { return showDocument(left.document) }
        guard let note = activeTab?.path else { return addPDFs() }
        let own = documents.of(note), linked = active?.linked.flatMap(\.links).map(\.document) ?? []
        // One put on it or with the same number comes first; then the one with the most of its headings.
        let best = own.first.flatMap { documents.isAttached($0, to: note) || SeriesNumbers(Ref.note(note).name).agrees(with: SeriesNumbers(Ref.document($0).name)) == true ? $0 : nil }
            ?? own.max { a, b in linked.filter { $0 == a }.count < linked.filter { $0 == b }.count }.flatMap { linked.contains($0) ? $0 : nil } ?? own.first
        if let best { showDocument(best) } else { addPDFs() }
    }

    /// Copies PDFs to where a folder's PDFs are kept. For a note, they also open beside it.
    func addDocuments(_ files: [URL], to folder: String, for note: String? = nil) {
        var added: [Ref] = []
        for file in files {
            do {
                // One that is there already, wherever it is kept, isn't copied again.
                let place = note ?? joinPath(folder, "a note"), own = library.documents.filter { Documents.covers($0, place) }.first { path in
                    let mine = library.url(.document(path))
                    return mine.standardizedFileURL.path == file.standardizedFileURL.path || mine.lastPathComponent.folded == file.lastPathComponent.folded && FileManager.default.contentsEqual(atPath: mine.path, andPath: file.path)
                }
                added.append(try own.map(Ref.document) ?? library.addDocument(file, in: library.documentHome(for: folder)))
            } catch { show(error) }
        }
        guard let first = added.first else { return }
        if let note {
            added.reversed().forEach { documents.attach($0.path, to: note) }
            if activeTab?.path == note { showDocument(first.path) }
        } else {
            reveal(first)
            selection = first
            if active == nil { showDocument(first.path) }
            let home = first.parent, subject = Library.subject(of: home), it = added.count == 1 ? "it" : "them"
            notify("\(added.count == 1 ? "“\(first.name)” is" : "\(added.count) PDFs are") in \(home.isEmpty ? "Memos" : home.replacingOccurrences(of: "/", with: " › ")). Notes in \(subject.isEmpty ? "Memos" : "“\(Ref.folder(subject).name)”") link to \(it) by themselves.")
        }
    }
    /// Asks for PDFs to add: to a folder, or to the open note.
    func addPDFs(to folder: String? = nil) {
        let note = folder == nil ? activeTab?.path : nil, place = folder ?? note.map { Ref.note($0).parent } ?? currentFolder
        choosePDFs(true, window) { [weak self] files in if !files.isEmpty { self?.addDocuments(files, to: place, for: note) } }
    }
    func replaceDocument(_ path: String) {
        choosePDFs(false, window) { [weak self] files in
            guard let self, let file = files.first else { return }
            do { try library.replaceDocument(path, with: file); filesChanged() } catch { show(error) }
        }
    }
    private static func askForPDFs(several: Bool, window: NSWindow?, done: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = several
        panel.prompt = several ? "Add" : "Replace"
        let answer = { (response: NSApplication.ModalResponse) in done(response == .OK ? panel.urls : []) }
        if let window, window.isVisible, window.attachedSheet == nil { panel.beginSheetModal(for: window, completionHandler: answer) } else { panel.begin(completionHandler: answer) }
    }
    /// Takes a wrong link away.
    func unlink(_ heading: Documents.Heading, of note: String, from document: String) {
        correct(heading, of: note, "This heading no longer links to “\(Ref.document(document).name)”.") { documents.unlink(heading, of: note, from: document) }
    }
    /// Links a heading to a place a person chose.
    func pin(_ heading: Documents.Heading, of note: String, to document: String, page: Int, y: Double?) {
        correct(heading, of: note, "“\(NoteSection.plain(heading.text))” now links to page \(page + 1) of “\(Ref.document(document).name)”.") { documents.pin(heading, of: note, to: document, page: page, y: y) }
    }
    func unpin(_ heading: Documents.Heading, of note: String, from document: String) {
        correct(heading, of: note, "Memo finds this heading in “\(Ref.document(document).name)” by itself again.") { documents.unpin(heading, of: note, from: document) }
    }
    private func correct(_ heading: Documents.Heading, of note: String, _ said: String, _ change: () -> Void) {
        let before = documents.decided(heading, of: note)
        change()
        notify(said, action: ("Undo", { [documents] in documents.decide(heading, of: note, before) }))
    }

    /// Opens the find bar: the note's, which searches the PDF beside it too, or that of a PDF that is open alone.
    private func find() {
        guard let active else { documentSearch.bar = true; documentSearch.focus += 1; return }
        // Words that are selected in the PDF are looked for, as words selected in the note are.
        let pages = sequence(first: window?.firstResponder as? NSView, next: { $0?.superview }).first { $0 is PDFView } as? PDFView
        let chosen = pages?.currentSelection?.string.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        active.find(chosen.flatMap { $0.count <= 100 ? $0 : nil } ?? "")
    }

    // MARK: versions

    func showHistory() {
        guard let editor = active, editor.isReady else { return }
        editor.flush { [weak self] in
            guard let self, active === editor, history == nil else { return }
            let model = HistoryModel(editor, self)
            history = model
            DispatchQueue.main.async { model.web.window?.makeFirstResponder(model.web) } // what is typed must not reach the note behind it
        }
    }
    func closeHistory() {
        history = nil
        focusEditor()
    }
    func historyChanged(_ editor: EditorController) { if history?.editor === editor { history?.reload() } }

    /// Changes how many versions are kept, deleting what is over that.
    func keepVersions(_ limit: Int) {
        settings.value.versionLimit = limit
        library.history.thin(limit: limit)
        history?.reload()
    }

    /// Saves the open note as a version that is kept until it is deleted.
    func saveVersion(name: String) {
        guard let editor = active, editor.isReady else { return }
        editor.flush { [self] in
            do {
                try library.history.save(editor.savedText, of: editor.path, name: name.trimmingCharacters(in: .whitespacesAndNewlines), limit: settings.value.versionLimit)
                notify("Saved a version of “\(editor.title)”.")
                historyChanged(editor)
            } catch { show(MemoError("The version couldn't be saved: \(error.localizedDescription)")) }
        }
    }
    /// Makes an earlier version the note's text. What it says now is saved as a version first.
    func restore(_ version: Version, done: @escaping () -> Void = {}) {
        guard let editor = history?.editor else { return done() }
        editor.flush { [self] in
            do {
                let text = try library.history.text(version, of: editor.path)
                try library.history.save(editor.savedText, of: editor.path, limit: settings.value.versionLimit)
                closeHistory()
                editor.call("memo.restore(text)", ["text": text]) { [self] _ in
                    editor.flush {
                        self.notify("This is the version from \(self.settings.value.dayAndTime(version.date)) again. ⌘Z undoes it.")
                        done()
                    }
                }
            } catch { show(MemoError("That version couldn't be restored: \(error.localizedDescription)")); done() }
        }
    }

    // MARK: export

    /// Where the dialog for saving a PDF opens: the folder chosen in Settings, or the last one used, which is Downloads
    /// at first. It is nil if the chosen folder can't be found, for example on another Mac.
    var pdfFolder: URL? {
        guard !settings.value.pdfFolder.isEmpty else { return lastPDFFolder.flatMap(Self.folder) ?? downloads }
        return Self.folder(settings.value.pdfFolder)
    }
    private static func folder(_ path: String) -> URL? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true ? url : nil
    }

    /// Makes a PDF of a note, which is opened first if it isn't, or else of the open one, and asks where it should go.
    func exportPDF(_ path: String? = nil) {
        if let path, active?.path != path {
            if let tab = tabs.first(where: { $0.path == path }) { activate(tab.id) } else { open(path, newTab: false, focus: nil) }
        }
        guard let editor = active, path == nil || editor.path == path else { return }
        // Once its page has loaded.
        var tries = 0
        func wait() {
            guard active === editor else { return }
            if editor.isReady { return prepare(editor) }
            tries += 1
            if tries < 100 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: wait) }
        }
        wait()
    }
    private func prepare(_ editor: EditorController) {
        guard let tab = activeID else { return }
        cancelExport()
        let title = editor.title, export: PDFExport
        do { export = try PDFExport(title: title, tab: tab) } catch { return show(error) }
        exporting = export
        editor.flush { [self] in
            editor.call("memo.exportHTML()") { [self] html in
                guard let html = html as? String else { return export.finish(MemoError("its page didn't answer.")) }
                let dates = !settings.value.pdfDates ? [] : library.dates(editor.path).map { ["Created \(settings.value.dayAndTime($0.created))", "Last modified \(settings.value.dayAndTime($0.modified))"] } ?? []
                PDFExporter(workspace: self).export(title: title, dates: dates, html: html, to: export.file) { export.finish($0) }
            }
        }
    }
    func cancelExport() {
        exporting?.drop()
        exporting = nil
    }
    /// Asks for a folder and a name, and puts the PDF there.
    func savePDF() {
        guard let export = exporting else { return }
        exporting = nil
        choosePDFPlace(export.title + ".pdf", pdfFolder ?? lastPDFFolder.flatMap(Self.folder) ?? downloads, window) { [weak self] url in
            guard let self, let url else { return export.drop() }
            let folder = url.deletingLastPathComponent()
            lastPDFFolder = (folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
            remember()
            deliver(export) { [weak self] file in
                do {
                    try Data(contentsOf: file, options: .mappedIfSafe).write(to: url, options: .atomic) // the dialog has asked before replacing a file
                    PDFExport.showEnding(of: url)
                    PDFExport.mark(url)
                    self?.notify("Saved “\(url.lastPathComponent)” to \(folder.lastPathComponent).", action: ("Show in Finder", { self?.selectInFinder(url) }))
                } catch { self?.show(MemoError("“\(url.lastPathComponent)” couldn't be saved: \(error.localizedDescription)")) }
                export.drop()
            }
        }
    }
    /// Opens the Mac's share menu for the PDF, under the note's tab.
    func sharePDF() {
        guard let export = exporting else { return }
        exporting = nil
        deliver(export) { file in
            // After the question has closed: a menu that opens in the same place meanwhile would close with it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, let place = openTabPlace?.window != nil ? openTabPlace : window?.contentView else { return export.drop() }
                sharePDFFile(file, place) { [weak self] shared, error in
                    if let error { self?.show(MemoError("“\(export.title)” couldn't be shared: \(error.localizedDescription)")) }
                    if !shared { export.drop() }
                }
            }
        }
    }
    private func deliver(_ export: PDFExport, _ use: @escaping (URL) -> Void) {
        var preparing: UUID?
        if export.result == nil { notify("Preparing “\(export.title)”…"); preparing = notice?.id }
        export.whenReady { [self] result in
            if let preparing, notice?.id == preparing { notice = nil }
            switch result {
            case .success(let file): use(file)
            case .failure(let error): export.drop(); show(MemoError("“\(export.title)” couldn't be exported: \(error.localizedDescription)"))
            }
        }
    }

    // MARK: commands

    func canPerform(_ command: Command) -> Bool {
        switch command {
        case .stop: active?.isRunning ?? false
        case .restart: !(active?.languages.isEmpty ?? true)
        case .definition where !settings.value.definitions, .definitions where !settings.value.definitions: false
        case .definitions: active != nil && history == nil
        case .outline, .document, .addPDF: true
        case .archive: !library.archived.isEmpty
        case .find where active == nil: shownDocument != nil
        case .closeTab: active != nil || shownDocument != nil
        case _ where command.isEditing: active != nil && history == nil // the history is only for looking
        default: !command.needsNote || active != nil
        }
    }

    /// Highlights in a color, which the button and the shortcut then use too, or takes highlights away.
    func highlight(_ color: HighlightColor?) {
        guard canPerform(.highlight) else { return }
        if let color { settings.value.highlightColor = color }
        active?.perform("highlight-" + (color?.rawValue ?? "none"))
    }

    func perform(_ command: Command) {
        guard canPerform(command) else { return }
        if command == .find { return find() }
        if command.isEditing { active?.perform(command.rawValue); return }
        switch command {
        case .newNote: newNote()
        case .newFolder: newFolder()
        case .closeTab: if let activeID { close(activeID) } else { hideDocument() }
        case .addPDF: addPDFs()
        case .document: toggleDocument()
        case .nextTab: step(1)
        case .previousTab: step(-1)
        case .exportPDF: exportPDF()
        case .history: if history == nil { showHistory() } else { closeHistory() }
        case .saveVersion: savingVersion = true
        case .archive: showArchive()
        case .star: if let path = activeTab?.path { toggleStar(.note(path)) }
        case .search: sidebarVisible = true; notesOpen = true; searchFocus += 1
        case .toggleSidebar: withAnimation(.easeOut(duration: 0.16)) { sidebarVisible.toggle() }
        case .outline: if showsOutline { outlineOpen = false } else { showsOutlinePart = true; outlineOpen = true; if !sidebarVisible { withAnimation(.easeOut(duration: 0.16)) { sidebarVisible = true } } }
        case .definitions:
            if definitionsShown { showsDefinitions = false } else { if shownDocument != nil { hideDocument() }; showsDefinitions = true }
        case .settings: showSettings.toggle()
        case .stop: active?.session.stop()
        case .restart: active?.session.end(); notify("Code session restarted. Imports and variables were cleared.")
        default: break
        }
    }
}
