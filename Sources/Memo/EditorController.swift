import AppKit
import WebKit
import UniformTypeIdentifiers

/// Serves the editor page (memo://app/…) and the files in Memos (memo://files/…), so nothing needs a web server.
final class PageFiles: NSObject, WKURLSchemeHandler {
    private let pages: URL, notes: URL, printing: Bool
    private var waiting: Set<ObjectIdentifier> = []
    private let shrinking = OperationQueue()
    /// When printing, pictures come no larger than a page needs.
    init(pages: URL, notes: URL, printing: Bool = false) {
        self.pages = pages.standardizedFileURL; self.notes = notes.standardizedFileURL; self.printing = printing
        shrinking.maxConcurrentOperationCount = 4 // each holds a whole photo in memory
        shrinking.qualityOfService = .userInitiated
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let host = url.host() else { return fail(task) }
        let base = host == "app" ? pages : notes
        let file = base.appendingPathComponent(url.path(percentEncoded: false)).standardizedFileURL.resolvingSymlinksInPath()
        // Only what is inside the two folders, and never Memo's own hidden data.
        guard file.path.hasPrefix(base.resolvingSymlinksInPath().path + "/"), !file.pathComponents.contains(".memo") else { return fail(task) }
        if host == "app" { return answer(task, url, file, try? Data(contentsOf: file)) }
        // Read in the background: shrinking takes a moment for each photo, and in iCloud Drive a file may still have to download.
        let id = ObjectIdentifier(task), shrink = printing && Library.isImage(file)
        waiting.insert(id)
        shrinking.addOperation {
            let data = try? Data(contentsOf: file), small = shrink ? data.flatMap(PrintPicture.smaller) : nil
            DispatchQueue.main.async { [self] in
                guard waiting.remove(id) != nil else { return } // the page no longer wants it
                answer(task, url, file, small?.data ?? data, type: small?.type)
            }
        }
    }
    private func answer(_ task: WKURLSchemeTask, _ url: URL, _ file: URL, _ data: Data?, type: String? = nil) {
        guard let data else { return fail(task) }
        let type = type ?? UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let headers = ["Content-Type": type.hasPrefix("text/") ? type + "; charset=utf-8" : type, "Content-Length": "\(data.count)", "Cache-Control": "no-cache"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { waiting.remove(ObjectIdentifier(task)) }
    private func fail(_ task: WKURLSchemeTask) { task.didFailWithError(URLError(.fileDoesNotExist)) }
}

/// The editor's web view: lets Memo's menu shortcuts through first, and files images that are dropped on it.
final class EditorWebView: WKWebView {
    var dropped: ((NSPasteboard, NSPoint) -> Bool)?
    var accepts: ((NSPasteboard) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts?(sender.draggingPasteboard) == true ? operation(sender) : super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts?(sender.draggingPasteboard) == true ? operation(sender) : super.draggingUpdated(sender)
    }
    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        let allowed = sender.draggingSourceOperationMask
        return allowed.contains(.move) ? .move : allowed.contains(.copy) ? .copy : allowed.contains(.generic) ? .generic : .link
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        accepts?(sender.draggingPasteboard) == true ? true : super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts?(sender.draggingPasteboard) == true else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        return dropped?(sender.draggingPasteboard, isFlipped ? point : NSPoint(x: point.x, y: bounds.height - point.y)) ?? false
    }
}

struct NoteStats: Equatable { var words = 0, characters = 0; var selectedWords: Int?, selectedCharacters: Int? }

/// One open note: its page, its saving, and its code session.
final class EditorController: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var stats = NoteStats()
    @Published private(set) var languages: [String] = []
    @Published private(set) var isRunning = false
    @Published private(set) var isReady = false
    private(set) var path: String
    private(set) var touched = false // edited or run since it was opened
    let web: EditorWebView
    let session: CodeSession
    private unowned let workspace: Workspace
    private var library: Library { workspace.library }
    private var pageReady = false
    private var saved = ""
    /// The note's text as it was last saved.
    var savedText: String { saved }
    /// When the first edit was made that no version has yet.
    private var changedSince: Date?
    private var versionTimer: DispatchWorkItem?
    private var dirty = false
    private var focus: String?
    private var search: String?
    var title: String { Ref.note(path).name }
    private var folder: String { Ref.note(path).parent }

    init(path: String, workspace: Workspace, focus: String?) {
        self.path = path
        self.workspace = workspace
        self.focus = focus
        web = EditorWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: Self.configuration(workspace))
        session = CodeSession(workingFolder: workspace.library.url(.folder(Ref.note(path).parent)), kernelFolder: workspace.resources.appendingPathComponent("kernels"))
        super.init()
        web.configuration.userContentController.add(WeakHandler(self), name: "memo")
        web.navigationDelegate = self
        web.uiDelegate = self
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
        configuration.setURLSchemeHandler(PageFiles(pages: workspace.resources.appendingPathComponent("web"), notes: workspace.library.root, printing: printing), forURLScheme: "memo")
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
                              selectedWords: selected?["words"] as? Int, selectedCharacters: selected?["characters"] as? Int)
        case "run":
            guard let cell = body["cell"] as? String, let language = body["lang"] as? String, let code = body["code"] as? String else { return }
            touched = true
            session.programs = workspace.settings.value.programs
            session.terminalChangesMac = workspace.settings.value.terminalChangesMac
            session.run(.init(cell: cell, language: language, code: code))
        case "stop": session.stop(body["cell"] as? String)
        case "stdin": session.input(text)
        case "copy": NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        case "rename": workspace.rename(.note(path), to: body["title"] as? String ?? "") { [weak self] in self?.sendInfo() }
        case "open": open(kind: body["kind"] as? String ?? "", target: body["target"] as? String ?? "")
        case "pasteImage": paste(fallback: text)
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
        do { saved = try library.read(path) } catch { workspace.show(error); saved = "" }
        sendSettings()
        let info = info()
        call("memo.load(note)", ["note": ["text": saved, "title": title, "path": path, "folder": folder, "notes": library.notes,
                                          "created": info["created"]!, "modified": info["modified"]!, "focus": focus ?? "", "pictures": library.pictures]]) { [weak self] _ in
            guard let self else { return }
            isReady = true
            if let search { show(search) }
            if focus != nil { web.window?.makeFirstResponder(web) }
        }
    }

    private func info() -> [String: String] {
        guard let dates = library.dates(path) else { return ["title": title, "created": "", "modified": ""] }
        let settings = workspace.settings.value
        return ["title": title, "created": "Created \(settings.dayAndTime(dates.created))", "modified": "Last modified \(settings.dayAndTime(dates.modified))"]
    }
    func sendInfo() { call("memo.setInfo(info)", ["info": info()]) }
    func sendNotes() { call("memo.setNotes(notes)", ["notes": library.notes]) }
    func sendSettings() {
        let s = workspace.settings.value, theme = workspace.settings.theme
        web.underPageBackgroundColor = NSColor(theme.page)
        call("memo.setSettings(settings)", ["settings": ["dark": theme.dark, "accent": s.accent, "accentText": NSColor(hex: s.accent).readableText,
                                                         "fontSize": s.fontSize, "guides": s.indentGuides, "tabSize": s.codeTabSize,
                                                         "closePairs": s.closePairs, "checkSpelling": s.checkSpelling, "autoMath": s.autoMath,
                                                         "replacements": Replacements.active(s).map { [$0.key, $0.value] }, "pictures": s.savePictures]])
    }
    func show(_ query: String) {
        guard isReady else { search = query; return }
        search = nil
        call("memo.show(query)", ["query": query])
        web.window?.makeFirstResponder(web)
    }
    func perform(_ command: String) {
        web.window?.makeFirstResponder(web)
        call("memo.command(name)", ["name": command])
    }

    // MARK: saving

    private func save(_ text: String) {
        guard text != saved else { return }
        do {
            // If another app changed the file since it was last read, keep that version beside this one.
            if library.exists(.note(path)), let disk = try? library.read(path), disk != saved, disk != text {
                let copy = try library.createNote(in: folder, name: "\(title) (other version)", text: disk)
                workspace.notify("“\(title)” was also changed outside Memo. That version is saved as “\(copy.name)”.")
            }
            let before = saved, modified = library.dates(path)?.modified ?? Date()
            try library.write(text, to: path)
            saved = text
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
        saveVersion(saved)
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
        guard isReady, !dirty, let disk = try? library.read(path), disk != saved else { return }
        saved = disk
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

    private func open(kind: String, target: String) {
        switch kind {
        case "note": workspace.open(target, newTab: true)
        case "web": if let url = URL(string: target), ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { workspace.openInBrowser(url) }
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
    /// Links inside an HTML block's page open in the browser, only when clicked.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated, let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { workspace.openInBrowser(url) }
        return nil
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false; isReady = false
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
            let images = Self.files(on: board).filter(Library.isImage)
            if !images.isEmpty { insert(try images.map { try library.addImage($0, note: path, move: false) }) }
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

    /// Image files dragged in are moved to Memos/imgs. A note dragged from the sidebar, or another file, becomes a link.
    private func drop(_ board: NSPasteboard, at point: NSPoint) -> Bool {
        if let text = board.string(forType: .string), let ref = Ref(token: text) {
            guard !ref.isFolder else { return false }
            insert(["[\(ref.path)]"], at: point)
            return true
        }
        do {
            let files = Self.files(on: board)
            if !files.isEmpty {
                insert(try files.map { Library.isImage($0) ? try library.addImage($0, note: path, move: true) : "[\($0.path)]" }, at: point)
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
                guard let self, error == nil, Library.isImage(url) else { return }
                do { insert([try library.addImage(url, note: path, move: true)], at: point) } catch { workspace.show(error) }
            }
        }
        return true
    }

    #if MEMO_TESTS
    func testPaste(_ board: NSPasteboard) { paste(fallback: "", from: board) }
    #endif
}
