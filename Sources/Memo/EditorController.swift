import AppKit
import WebKit
import UniformTypeIdentifiers

struct NoteStats: Equatable { var words = 0, characters = 0; var selectedWords: Int?, selectedCharacters: Int?; var hasCode = false }
/// A heading in the note's outline, as plain text, and its level: 1 for #, 2 for ## and so on.
struct OutlineItem: Equatable { var title: String, depth: Int }

/// Somewhere in a note to go to: the first time some words appear, a heading, or a line, counted from 1.
enum Place { case words(String), heading(String), line(Int) }

/// One open note: its page, its saving, and its code session.
final class EditorController: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var stats = NoteStats()
    /// The note's headings, and which one the cursor or page is at (-1 for above the first), while the sidebar shows them.
    @Published private(set) var outline: [OutlineItem] = []
    @Published private(set) var outlineAt = -1
    @Published private(set) var languages: [String] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isReady = false
    private(set) var path: String
    private(set) var touched = false // edited or run since it was opened
    let web: EditorWebView
    let session: CodeSession
    unowned let workspace: Workspace
    private var library: Library { workspace.library }
    private var pageReady = false
    /// The note's text as it was last saved.
    private(set) var savedText = "" { didSet { if savedText != oldValue { findInDocuments() } } }
    /// When the first edit was made that no version has yet.
    private var changedSince: Date?
    private var versionTimer: DispatchWorkItem?
    private var dirty = false
    private var focus: String?
    private var place: Place?
    var title: String { Ref.note(path).name }
    private var folder: String { Ref.note(path).parent }

    init(path: String, workspace: Workspace, focus: String?) {
        self.path = path
        self.workspace = workspace
        self.focus = focus
        web = EditorWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: Self.configuration(workspace))
        session = CodeSession(workingFolder: workspace.library.url(.folder(Ref.note(path).parent)), kernelFolder: workspace.resources.appendingPathComponent("kernels"))
        session.idleMinutes = workspace.settings.value.codeIdleMinutes
        super.init()
        web.configuration.userContentController.add(WeakHandler(self), name: "memo")
        web.navigationDelegate = self
        web.uiDelegate = self
        web.setValue(false, forKey: "drawsBackground") // until the page has loaded, the window's own color shows, not another grey
        web.isInspectable = ProcessInfo.processInfo.environment["MEMO_INSPECT"] != nil
        web.accepts = { [weak self] in self?.accepts($0) ?? false }
        web.dropped = { [weak self] in self?.drop($0, at: $1) ?? false }
        session.send = { [weak self] events in self?.call("memo.kernel(events)", ["events": events]) }
        session.statusChanged = { [weak self] in
            guard let self else { return }
            languages = session.active
            isRunning = session.isBusy
        }
        session.ended = { [weak self] in self?.workspace.notify($0) }
        web.load(URLRequest(url: URL(string: "memo://app/editor.html")!))
    }

    static func configuration(_ workspace: Workspace, printing: Bool = false) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent() // nothing is kept outside Memos
        configuration.setURLSchemeHandler(PageFiles(pages: workspace.resources.appendingPathComponent("web"), notes: workspace.library.root, printing: printing) { [weak library = workspace.library] link, folder in library?.fileIndex.find(link, from: folder) }, forURLScheme: "memo")
        return configuration
    }

    private final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: WKScriptMessageHandler?
        init(_ target: WKScriptMessageHandler) { self.target = target }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { target?.userContentController(c, didReceive: message) }
    }

    // MARK: talking to the page

    func call(_ script: String, _ arguments: [String: Any] = [:], done: ((Any?) -> Void)? = nil) {
        guard pageReady else { done?(nil); return }
        web.callAsyncJavaScript("return " + script, arguments: arguments, in: nil, in: .page) { result in
            switch result {
            case .success(let value): done?(value is NSNull ? nil : value)
            case .failure(let error): NSLog("Memo editor: %@ — %@", script, String(describing: error)); done?(nil)
            }
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Web pages shown by HTML blocks live in frames; only the editor itself may speak to the app.
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.protocol == "memo",
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let text = body["text"] as? String ?? ""
        switch type {
        case "ready": pageReady = true; load()
        case "dirty":
            dirty = true; touched = true; session.touch()
            // The page sends its text when typing pauses. This covers typing that doesn't.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in if let self, dirty { flush(finish: false) } }
        case "change": dirty = false; save(text)
        case "activity": session.touch()
        case "stats":
            let selected = body["selected"] as? [String: Any]
            stats = NoteStats(words: body["words"] as? Int ?? 0, characters: body["characters"] as? Int ?? 0,
                              selectedWords: selected?["words"] as? Int, selectedCharacters: selected?["characters"] as? Int, hasCode: body["code"] as? Bool ?? false)
        case "outline":
            outline = (body["items"] as? [[String: Any]] ?? []).map { OutlineItem(title: $0["title"] as? String ?? "", depth: $0["depth"] as? Int ?? 1) }
        case "outlineAt": outlineAt = body["at"] as? Int ?? -1
        case "run":
            guard let cell = body["cell"] as? String, let language = body["lang"] as? String, let code = body["code"] as? String else { return }
            touched = true
            session.programs = workspace.settings.mac.programs
            session.terminalChangesMac = workspace.settings.mac.terminalChangesMac
            session.run(.init(cell: cell, language: language, code: code, amongAll: body["all"] as? Bool ?? false))
        case "language": if Settings.isCodeLanguage(text) { workspace.settings.value.lastCodeLanguage = text }
        case "stop": session.stop(body["cell"] as? String)
        case "stdin": session.input(text)
        case "copy": NSPasteboard.put(text)
        case "rename": workspace.rename(.note(path), to: body["title"] as? String ?? "") { [weak self] in self?.sendInfo() }
        case "open": open(kind: body["kind"] as? String ?? "", target: body["target"] as? String ?? "", place: (body["heading"] as? String).map(Place.heading) ?? (body["line"] as? Int).map(Place.line))
        case "tag": if let tag = body["tag"] as? String { workspace.showTag(tag) }
        case "headings":
            guard let path = body["path"] as? String else { break }
            let scan = NoteScan(library.notes.contains(path) ? (try? library.read(path)) ?? "" : "")
            call("memo.headings(path, found)", ["path": path, "found": ["headings": scan.headings, "labels": scan.labels]])
        case "document": if let path = body["path"] as? String { workspace.showDocument(path, page: body["page"] as? Int, y: body["y"] as? Double) }
        case "unlink", "pin", "unpin":
            guard let document = body["path"] as? String, let text = body["heading"] as? String else { break }
            let heading = Documents.Heading(text: text, nth: body["nth"] as? Int ?? 0)
            if body["type"] as? String == "unlink" { workspace.unlink(heading, of: path, from: document) }
            else if body["type"] as? String == "unpin" { workspace.unpin(heading, of: path, from: document) }
            else if let page = body["page"] as? Int { workspace.pin(heading, of: path, to: document, page: page, y: body["y"] as? Double) }
        case "find":
            guard workspace.active === self else { break }
            workspace.documentSearch.look(for: .init(text: text, matchCase: body["matchCase"] as? Bool ?? false, wholeWord: body["wholeWord"] as? Bool ?? false, pattern: body["pattern"] as? Bool ?? false),
                                          asked: body["id"] as? Int ?? 0, reveal: body["reveal"] as? Bool ?? false)
        case "findGo":
            guard workspace.active === self, body["id"] as? Int == workspace.documentSearch.asked else { break }
            if body["nearest"] as? Bool == true { workspace.documentSearch.goToNearest() } else { workspace.documentSearch.go(to: body["at"] as? Int) }
        case "panel":
            if let kind = body["kind"] as? String { workspace.showsDefinitions = kind == "definitions" }
            if let width = body["width"] as? Int { workspace.panelWidth = width }
            if let sort = body["sort"] as? String { workspace.panelSort = sort }
            if let sort = body["sortAll"] as? String { workspace.panelSortAll = sort }
        case "pasteImage": paste(fallback: text)
        case "saveImage": if let url = body["url"] as? String { saveImage(from: url) }
        case "refreshImage": if let src = body["src"] as? String, let url = body["url"] as? String { refreshImage(src, from: url) }
        case "picture":
            guard let hash = body["hash"] as? String, let kind = body["kind"] as? String, let encoded = body["data"] as? String, let data = Data(base64Encoded: encoded) else { break }
            do {
                let name = try library.savePicture(data, kind: kind, name: body["name"] as? String, hash: hash, note: path)
                if body["name"] as? String == nil { call("memo.pictureSaved(hash, name)", ["hash": hash, "name": name]) }
            } catch { NSLog("Memo picture: %@", String(describing: error)) }
        case "dropPicture": if let name = body["name"] as? String { library.dropPicture(name, from: path) }
        case "problem": NSLog("Memo editor problem: %@", text)
        default: break
        }
    }

    private func load() {
        do { savedText = try library.read(path) } catch { workspace.show(error); savedText = "" }
        sendSettings()
        sendPanel()
        sendOutline()
        let info = info()
        sentDefinitions = workspace.links.definitions
        call("memo.load(note)", ["note": ["text": savedText, "title": title, "path": path, "folder": folder, "notes": library.notes, "tags": tagNames, "definitions": sentDefinitions.map(\.message),
                                          "created": info["created"]!, "modified": info["modified"]!, "focus": focus ?? "", "pictures": library.pictures]]) { [weak self] _ in
            guard let self else { return }
            isReady = true
            findInDocuments()
            sentViewed = nil
            sendViewed()
            findAgain()
            if let place { show(place) }
            if focus != nil { web.window?.makeFirstResponder(web) }
        }
    }

    private func info() -> [String: String] {
        guard let dates = library.dates(path) else { return ["title": title, "created": "", "modified": ""] }
        let settings = workspace.settings.value
        return ["title": title, "created": "Created \(settings.dayAndTime(dates.created))", "modified": "Last modified \(settings.dayAndTime(dates.modified))"]
    }
    func sendInfo() { call("memo.setInfo(info)", ["info": info()]) }
    private var tagNames: [String] { workspace.links.tags.map(\.name) }
    /// The definitions the page has, so that they are only sent when they changed.
    private var sentDefinitions: [NoteLinks.Definition] = []
    func sendDefinitions() {
        let fresh = workspace.links.definitions
        guard pageReady, fresh != sentDefinitions else { return }
        sentDefinitions = fresh
        call("memo.setDefinitions(list)", ["list": fresh.map(\.message)])
    }
    func sendTags() { call("memo.setTags(tags)", ["tags": tagNames]) }
    func sendNotes() { call("memo.setNotes(notes)", ["notes": library.notes]) }
    func sendPanel() { call("memo.setPanel(look)", ["look": ["kind": workspace.definitionsShown(for: path) ? "definitions" : "", "width": workspace.panelWidth, "sort": workspace.panelSort, "sortAll": workspace.panelSortAll]]) }
    /// The headings that are in PDFs, as the page has them.
    private(set) var linked: [LinkedHeading] = []
    private var finding = 0
    /// Finds the note's headings in its PDFs, and has the page mark them.
    func findInDocuments() {
        guard isReady else { return }
        finding += 1
        let round = finding
        workspace.documents.links(of: path, savedText) { [weak self] found in
            guard let self, round == finding, found != linked else { return }
            linked = found
            sendLinked()
        }
    }
    private func sendLinked() { call("memo.setLinked(list)", ["list": linked.map(\.message)]) }
    /// The page that is open in the viewer, which headings can be linked to by hand.
    func sendViewed() {
        guard isReady else { return }
        let viewed = workspace.documents.viewed.flatMap { workspace.activeTab?.path == path && workspace.shownDocument == $0.document ? $0 : nil }
        guard viewed != sentViewed else { return }
        sentViewed = viewed
        call("memo.setViewed(place)", ["place": viewed.map { ["path": $0.document, "name": Ref.document($0.document).name, "page": $0.page, "pages": $0.label, "y": $0.y as Any? ?? NSNull()] as [String: Any] } ?? NSNull()])
    }
    /// Opens the find bar, to look for `words` if there are any.
    func find(_ words: String) {
        web.window?.makeFirstResponder(web)
        call("memo.find(words)", ["words": words])
    }
    /// Has the page say what its find bar looks for, if that is open, once the PDF beside it may be another one.
    func findAgain() { if isReady, workspace.active === self { call("memo.findAgain()") } }
    /// How many places the find bar's words are in the PDF beside the note, and which of them shows, or null without a PDF.
    func sendFound() {
        let search = workspace.documentSearch
        call("memo.found(state)", ["state": search.isOpen ? ["id": search.asked, "count": search.matches.count, "at": search.at ?? -1] as [String: Any] : NSNull()])
    }
    private var sentViewed: Documents.Viewed?
    /// Goes to a heading a PDF's pencil stands for.
    func goToHeading(_ heading: Documents.Heading) {
        call("memo.goToLinked(heading, nth)", ["heading": heading.text, "nth": heading.nth])
        web.window?.makeFirstResponder(web)
    }
    func sendOutline() { call("memo.setOutline(on)", ["on": workspace.showsOutline]) }
    /// Goes to the heading that is number `i` in the outline.
    func goToHeading(_ i: Int) {
        call("memo.goToHeading(i)", ["i": i])
        web.window?.makeFirstResponder(web)
    }
    func sendSettings() {
        let s = workspace.settings.value, theme = workspace.settings.theme
        session.idleMinutes = s.codeIdleMinutes
        web.underPageBackgroundColor = NSColor(theme.page)
        call("memo.setSettings(settings)", ["settings": ["dark": theme.dark, "style": s.style(theme), "guides": s.indentGuides, "tabSize": s.codeTabSize,
                                                         "codeLanguage": s.codeLanguage, "missingLanguages": workspace.settings.missing, "highlight": s.highlightColor.rawValue, "dates": s.showDates,
                                                         "lineNumbers": s.codeLineNumbers, "wrapCode": s.codeWraps, "definitions": s.definitions,
                                                         "closePairs": s.closePairs, "checkSpelling": s.checkSpelling, "autoMath": s.autoMath,
                                                         "replacements": Replacements.active(s).map { [$0.key, $0.value] }, "pictures": s.savePictures]])
    }
    func show(_ target: Place) {
        guard isReady else { place = target; return }
        place = nil
        let request: [String: Any] = switch target {
        case .words(let words): ["words": words]
        case .heading(let heading): ["heading": heading]
        case .line(let line): ["line": line]
        }
        call("memo.show(place)", ["place": request]) { [weak self] found in
            guard let self, case .heading(let heading) = target, found as? Bool == false else { return }
            workspace.notify("“\(title)” has no heading or equation called “\(heading.removingPercentEncoding ?? heading)”.")
        }
        web.window?.makeFirstResponder(web)
    }
    func perform(_ command: String) {
        web.window?.makeFirstResponder(web)
        call("memo.command(name)", ["name": command])
    }

    // MARK: saving

    private func save(_ text: String) {
        guard text != savedText else { return }
        do {
            // If another app changed the file since it was last read, keep that version beside this one.
            if library.exists(.note(path)), let disk = try? library.read(path), disk != savedText, disk != text {
                let copy = try library.createNote(in: folder, name: "\(title) (other version)", text: disk)
                workspace.notify("“\(title)” was also changed outside Memo. That version is saved as “\(copy.name)”.")
            }
            let before = savedText, modified = library.dates(path)?.modified ?? Date()
            try library.write(text, to: path)
            savedText = text
            sendInfo()
            if changedSince == nil {
                // The text from before the first edit is worth keeping too, such as what another app wrote.
                saveVersion(before, at: modified)
                changedSince = Date()
                scheduleVersion()
            }
        } catch { workspace.show(MemoError("“\(title)” couldn't be saved: \(error.localizedDescription)")) }
    }

    /// How long a minute is in Settings' "Save a version every … minutes". The tests make it shorter.
    static var minute: TimeInterval = 60

    private func saveVersion(_ text: String, at date: Date = Date()) {
        do { try library.history.save(text, of: path, at: date, limit: workspace.settings.value.versionLimit) } catch { NSLog("Memo history: %@", String(describing: error)) }
    }
    /// A version is due some minutes after the first edit since the last one, or when the note closes.
    func scheduleVersion() {
        versionTimer?.cancel()
        let minutes = workspace.settings.value.versionMinutes
        guard let changedSince, minutes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveDueVersion() }
        versionTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, changedSince.timeIntervalSinceNow + Double(minutes) * Self.minute), execute: work)
    }
    private func saveDueVersion() {
        versionTimer?.cancel()
        guard changedSince != nil, library.exists(.note(path)) else { return }
        changedSince = nil
        saveVersion(savedText)
        workspace.historyChanged(self)
    }

    /// Saves anything typed but not yet written, then continues.
    func flush(finish: Bool = true, _ done: @escaping () -> Void = {}) {
        guard isReady else { return done() }
        call("memo.flush(finish)", ["finish": finish]) { [weak self] value in
            if let self, let text = value as? String { dirty = false; save(text) }
            done()
        }
    }

    /// Called when files changed on disk: shows another app's edits, unless there is unsaved typing here.
    func reloadIfChanged() {
        guard isReady, !dirty, let disk = try? library.read(path), disk != savedText else { return }
        savedText = disk
        call("memo.setText(text)", ["text": disk])
        sendInfo()
    }
    /// The file was moved or rewritten by Memo itself.
    func relocated(to newPath: String) {
        path = newPath
        session.workingFolder = library.url(.folder(folder))
        call("memo.setPath(place)", ["place": ["path": path, "folder": folder]])
        sendInfo()
        reloadIfChanged()
    }

    func close() {
        saveDueVersion()
        session.close()
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.removeFromSuperview()
    }

    // MARK: links

    private func open(kind: String, target: String, place: Place?) {
        switch kind {
        case "note": workspace.open(target, newTab: true, at: place)
        case "web": if let url = URL(string: target), url.isWebLink { workspace.openInBrowser(url) }
        case "file":
            let url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) { workspace.selectInFinder(url) }
            else { workspace.notify("There is nothing at \(target).") }
        default: break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.targetFrame?.isMainFrame == true { return decisionHandler(url?.absoluteString == "memo://app/editor.html" ? .allow : .cancel) }
        decisionHandler(.allow)
    }
    /// Links inside an HTML block's page open in the browser, only when clicked, and only after asking: the page may have put one
    /// under something else. A click made by a script looks the same but for having no button; one with the keyboard has one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated, action.buttonNumber != 0, let url = action.request.url, url.isWebLink {
            workspace.notify("A page in this note wants to \(url.whatOpeningDoes).", action: ("Open", { [weak self] in self?.workspace.openInBrowser(url) }))
        }
        return nil
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false; isReady = false; linked = []
        workspace.notify("“\(title)” had to be reloaded.")
        web.load(URLRequest(url: URL(string: "memo://app/editor.html")!))
    }

    // MARK: images

    private static func files(on board: NSPasteboard) -> [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    private static func imageData(on board: NSPasteboard) -> (Data, String)? {
        if let png = board.data(forType: .png) { return (png, "png") }
        if let jpeg = board.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) { return (jpeg, "jpg") }
        if let tiff = board.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { return (png, "png") }
        return nil
    }

    /// Pasted images become new files in Memos/imgs; the original stays where it is.
    private func paste(fallback: String, from board: NSPasteboard = .general) {
        do {
            let images = Self.files(on: board).filter(Library.isImage), documents = Self.files(on: board).filter(\.isPDF)
            if !documents.isEmpty { workspace.addDocuments(documents, to: folder, for: path) }
            if !images.isEmpty { insert(try images.map { try library.addImage($0, note: path, move: false) }) }
            else if !documents.isEmpty { return }
            else if let (data, type) = Self.imageData(on: board) { insert([try library.addImage(data, type: type, note: path)]) }
            else if !fallback.isEmpty { insert([fallback]) }
        } catch { workspace.show(error) }
    }
    private func insert(_ links: [String], at point: NSPoint? = nil) {
        var arguments: [String: Any] = ["text": links.joined(separator: "\n")]
        if let point { arguments["x"] = point.x; arguments["y"] = point.y }
        call(point == nil ? "memo.insert(text)" : "memo.insert(text, x, y)", arguments)
        web.window?.makeFirstResponder(web)
    }

    private func accepts(_ board: NSPasteboard) -> Bool {
        if let text = board.string(forType: .string), Ref(token: text) != nil { return true }
        if !Self.files(on: board).isEmpty { return true }
        if board.canReadObject(forClasses: [NSFilePromiseReceiver.self]) { return true }
        return board.string(forType: .string) == nil && board.availableType(from: [.png, .tiff]) != nil
    }

    /// Image files dragged in are moved to Memos/imgs. PDFs are copied to the note's folder and open beside it. A note dragged
    /// from the sidebar, or another file, becomes a link.
    private func drop(_ board: NSPasteboard, at point: NSPoint) -> Bool {
        if let text = board.string(forType: .string), let ref = Ref(token: text) {
            guard !ref.isFolder else { return false }
            if ref.kind == .document {
                if Documents.covers(ref.path, path) { workspace.documents.attach(ref.path, to: path) }
                workspace.showDocument(ref.path)
                return true
            }
            insert(["[\(ref.path)]"], at: point)
            return true
        }
        do {
            let dropped = Self.files(on: board), documents = dropped.filter(\.isPDF), files = dropped.filter { !$0.isPDF }
            if !documents.isEmpty { workspace.addDocuments(documents, to: folder, for: path) }
            if !dropped.isEmpty, files.isEmpty { return true }
            if !files.isEmpty {
                let before = library.fileIndex
                var moves: [String: String] = [:]
                insert(try files.map { file in
                    guard Library.isImage(file) else { return "[\(file.path)]" }
                    let old = library.path(of: file), image = try library.fileImage(file, note: path, move: true)
                    if let old, let new = library.path(of: image), old != new { moves[old] = new }
                    return library.link(image)
                }, at: point)
                // It was in another folder of Memos, where notes may show it already.
                if !moves.isEmpty { library.refresh(); workspace.followFiles(before, moves) }
                return true
            }
            if let (data, type) = Self.imageData(on: board) {
                insert([try library.addImage(data, type: type, note: path)], at: point)
                return true
            }
        } catch { workspace.show(MemoError("That image couldn't be added: \(error.localizedDescription)")); return false }
        guard let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Memo-drop-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, operationQueue: .main) { [weak self] url, error in
                guard let self, error == nil else { return }
                if url.isPDF { return workspace.addDocuments([url], to: self.folder, for: path) }
                guard Library.isImage(url) else { return }
                do { insert([try library.addImage(url, note: path, move: true)], at: point) } catch { workspace.show(error) }
            }
        }
        return true
    }

    #if MEMO_TESTS
    func testPaste(_ board: NSPasteboard) { paste(fallback: "", from: board) }
    #endif
}
