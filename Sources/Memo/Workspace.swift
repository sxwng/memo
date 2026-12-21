import AppKit
import SwiftUI

struct Notice: Identifiable {
    let id = UUID()
    var text: String
    var action: (label: String, run: () -> Void)?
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
        var panel: String?; var panelWidth: Int?; var panelSort: String?
        var notesOpen: Bool?; var outlineOpen: Bool?; var outlineHeight: Double?
        var pdfFolder: String?
    }

    let library: Library
    let settings: SettingsStore
    let links: NoteLinks
    let search: SearchModel
    let resources: URL
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeID: UUID? { didSet { if activeID != oldValue { history = nil; showsLinkedFrom = false; cancelExport() } } }
    /// The open note's version history, while it shows in place of the editor.
    @Published private(set) var history: HistoryModel?
    /// Asking for the name of a version to save.
    @Published var savingVersion = false
    @Published var expanded: Set<String> = [] { didSet { remember() } }
    @Published var sidebarVisible = true { didSet { if sidebarVisible != oldValue { sidebarChanged() } } }
    /// The sidebar's two parts, one above the other, and each can be folded away: the notes, and the open note's outline,
    /// which its page sends. When both are open, the outline is this high.
    @Published var notesOpen = true { didSet { if notesOpen != oldValue { remember() } } }
    @Published var outlineOpen = true { didSet { if outlineOpen != oldValue { sidebarChanged() } } }
    @Published var outlineHeight = 240.0
    var showsOutline: Bool { sidebarVisible && outlineOpen }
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
    /// Only while definitions are turned on.
    var definitionsShown: Bool { showsDefinitions && settings.value.definitions }
    private func panelChanged() {
        remember()
        editors.values.forEach { $0.sendPanel() }
    }
    @Published var sorting = Sorting() { didSet { remember() } }
    @Published var selection: Ref?
    /// The row whose options are showing.
    @Published var options: Ref?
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
    @Published var notice: Notice?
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
    var selectInFinder: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var choosePDFPlace: (String, URL, NSWindow?, @escaping (URL?) -> Void) -> Void = PDFExport.ask
    var sharePDFFile: (URL, NSView, @escaping (Bool, Error?) -> Void) -> Void = ShareMenu.show

    init(library: Library, settings: SettingsStore, resources: URL) {
        self.library = library
        self.settings = settings
        self.resources = resources
        links = NoteLinks(library: library)
        search = SearchModel(library: library, links: links)
        library.changed = { [weak self] in self?.filesChanged() }
        links.changed = { [weak self] in
            guard let self else { return }
            editors.values.forEach { $0.sendTags(); $0.sendDefinitions() }
            if !search.query.isEmpty { search.refresh() }
        }
        restore()
        links.refresh()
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
        notesOpen = saved.notesOpen ?? true
        outlineOpen = saved.outlineOpen ?? true
        outlineHeight = max(60, saved.outlineHeight ?? outlineHeight)
        lastPDFFolder = saved.pdfFolder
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
        selectInFinder = old.selectInFinder
        choosePDFPlace = old.choosePDFPlace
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
        let saved = Saved(tabs: tabs.map(\.path), active: tabs.firstIndex { $0.id == activeID }, expanded: expanded.sorted(), sidebar: sidebarVisible, width: sidebarWidth, order: sorting.order.rawValue, reversed: sorting.reversed, panel: showsDefinitions ? "definitions" : nil, panelWidth: panelWidth, panelSort: panelSort, notesOpen: notesOpen, outlineOpen: outlineOpen, outlineHeight: outlineHeight, pdfFolder: lastPDFFolder)
        try? JSONEncoder().encode(saved).write(to: stateFile, options: .atomic)
    }

    // MARK: telling the person something

    func notify(_ text: String, action: (String, () -> Void)? = nil) {
        log?("notice: " + text)
        let fresh = Notice(text: text, action: action.map { (label: $0.0, run: $0.1) })
        notice = fresh
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in if self?.notice?.id == fresh.id { self?.notice = nil } }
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
        if saving { editor.flush { editor.close() } } else { editor.close() }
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
        group.notify(queue: .main, execute: done)
    }

    private func filesChanged() {
        guard !moving else { return }
        for editor in editors.values { editor.sendNotes(); editor.reloadIfChanged() }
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
        return selection.isFolder ? selection.path : selection.parent
    }
    /// Expands the folders something is in, so its row shows.
    func reveal(_ ref: Ref) {
        var parent = ref.parent
        while !parent.isEmpty { expanded.insert(parent); parent = Ref.folder(parent).parent }
    }

    func newNote(in folder: String? = nil) {
        do {
            let ref = try library.createNote(in: folder ?? currentFolder)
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
            options = ref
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
    func drop(_ tokens: [String], into folder: String) -> Bool {
        let refs = tokens.compactMap(Ref.init(token:))
        refs.forEach { move($0, into: folder) }
        return !refs.isEmpty
    }
    private func relocate(_ old: Ref, done: @escaping () -> Void = {}, _ work: @escaping () throws -> Ref) {
        flushAll { [self] in
            do {
                moving = true
                defer { moving = false }
                let new = try work()
                for i in tabs.indices where old.isFolder || tabs[i].path == old.path {
                    tabs[i].path = Library.moved(tabs[i].path, from: old, to: new)
                    if let before = tabs[i].replaced { tabs[i].replaced = Library.moved(before, from: old, to: new) }
                }
                if old.isFolder { expanded = Set(expanded.map { Library.moved($0, from: old, to: new) }) }
                if selection == old { selection = new }
                if options == old { options = nil }
                search.moved(from: old, to: new)
                for tab in tabs { editors[tab.id]?.relocated(to: tab.path) }
                editors.values.forEach { $0.sendNotes() }
                reveal(new)
                remember()
                links.refresh()
                search.refresh()
            } catch { show(error) }
            done()
        }
    }

    func trash(_ ref: Ref) {
        options = nil
        flushAll { [self] in
            do {
                try library.trash(ref)
                for tab in tabs where tab.path == ref.path && !ref.isFolder || ref.isFolder && tab.path.hasPrefix(ref.path + "/") { close(tab.id, saving: false) }
                if selection == ref { selection = activeTab.map { .note($0.path) } }
                notify("“\(ref.name)” was moved to the Trash.")
            } catch { show(error) }
        }
    }
    func showInFinder(_ ref: Ref) { selectInFinder(library.url(ref)) }

    /// Lists the notes that have a tag.
    func showTag(_ tag: String) {
        if !sidebarVisible { sidebarVisible = true }
        notesOpen = true
        search.clear()
        search.query = "#" + tag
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
        case .outline: true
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
        if command.isEditing { active?.perform(command.rawValue); return }
        switch command {
        case .newNote: newNote()
        case .newFolder: newFolder()
        case .closeTab: if let activeID { close(activeID) }
        case .nextTab: step(1)
        case .previousTab: step(-1)
        case .exportPDF: exportPDF()
        case .history: if history == nil { showHistory() } else { closeHistory() }
        case .saveVersion: savingVersion = true
        case .search: sidebarVisible = true; notesOpen = true; searchFocus += 1
        case .toggleSidebar: withAnimation(.easeOut(duration: 0.16)) { sidebarVisible.toggle() }
        case .outline: if showsOutline { outlineOpen = false } else { outlineOpen = true; if !sidebarVisible { withAnimation(.easeOut(duration: 0.16)) { sidebarVisible = true } } }
        case .definitions: showsDefinitions = !definitionsShown
        case .settings: showSettings.toggle()
        case .stop: active?.session.stop()
        case .restart: active?.session.end(); notify("Code session restarted. Imports and variables were cleared.")
        default: break
        }
    }
}
