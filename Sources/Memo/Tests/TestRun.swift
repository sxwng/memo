#if MEMO_TESTS
import AppKit
import SwiftUI
import WebKit

/// One test: its area (a section of Memo's spec), what it shows to be true, and how.
@MainActor struct TestCase {
    let area: String, name: String
    /// For what takes a set time at most: it runs after all the others, with nothing beside it.
    var alone = false
    let run: @MainActor (TestApp) async throws -> Void
}
@MainActor func test(_ area: String, _ name: String, alone: Bool = false, _ run: @escaping @MainActor (TestApp) async throws -> Void) -> TestCase { TestCase(area: area, name: name, alone: alone, run: run) }

struct TestFailure: Error { var message: String }

/// `Memo --tests <folder> [--only text] [--from n] [--part 1/4] [--alone]`, in builds made by test.sh. Parts run at the same
/// time, and leave out the tests to be run alone, which --alone runs. Each test gets its own empty Memos
/// folder and window inside <folder>. The window is off screen and never takes the keyboard.
@MainActor enum TestRun {
    static let all = organizationTests + writingTests + codeTests + imageTests + exportTests + settingsTests + layoutTests + searchTests + safetyTests + terminalTests + graphTests + diagramTests + historyTests + pictureTests + setupTests + claudeTests + colorTests + linkTests + definitionTests + equationTests + panelTests + documentTests + importTests + starTests

    /// What this process calls things that all of them can see: the clipboard for tests and the stored choices.
    private(set) static var shared = "memo-tests"

    static func start(_ app: AppDelegate) {
        func argument(_ name: String) -> String? {
            let a = CommandLine.arguments
            return a.firstIndex(of: name).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil }
        }
        guard let folder = argument("--tests") else { print("usage: Memo --tests <folder>"); exit(2) }
        let out = URL(fileURLWithPath: folder, isDirectory: true).resolvingSymlinksInPath()
        let only = argument("--only")?.lowercased(), from = Int(argument("--from") ?? "") ?? 0
        let part = (argument("--part") ?? "1/1").split(separator: "/").compactMap { Int($0) }
        guard part.count == 2, part[1] > 0, (1...part[1]).contains(part[0]) else { print("--part is written like 1/4"); exit(2) }
        let alone = CommandLine.arguments.contains("--alone")
        shared = "memo-tests-\(part[0])"
        Packages.shared.root = out.appendingPathComponent("packages", isDirectory: true) // never the real ones
        Packages.shared.usualJulia = out.appendingPathComponent("usual-julia").path
        ClaudeLink.shared = ClaudeLink.testing(out.appendingPathComponent("claude", isDirectory: true)) // nor the Claude app's
        NotesFolder.mayLook = { !NotesFolder.inside($0, FileManager.default.homeDirectoryForCurrentUser) || NotesFolder.inside($0, out) }
        Filing.wait = 3600 // most tests put PDFs where they need them; the ones about filing make it short
        OutsideMoves.wait = 3600 // the tests about files moved in Finder make it short
        ImageOffer.wait = 3600 // so it doesn't come between a test and the message it waits for
        DocumentReader.cache = out.appendingPathComponent("read", isDirectory: true)
        Replacements.mac = { [:] }
        NotesFolder.defaults = UserDefaults(suiteName: shared)! // never the choices of a Memo in use
        NotesFolder.defaults.removePersistentDomain(forName: shared)
        setvbuf(stdout, nil, _IOLBF, 0)
        Task { @MainActor in
            for (i, test) in all.enumerated() where i >= from && test.alone == alone && i % part[1] == part[0] - 1 && (only.map { "\(test.area) \(test.name)".lowercased().contains($0) } ?? true) {
                print("start\t\(i)\t\(test.area)\t\(test.name)") // if Memo crashes, test.sh reports the test it was on
                let fixture = TestApp(app, out.appendingPathComponent("\(i)", isDirectory: true), pictures: out), began = Date()
                do { try await test.run(fixture) } catch let failure as TestFailure { fixture.failures.append(failure.message) } catch { fixture.failures.append(error.localizedDescription) }
                await fixture.close()
                let time = String(format: "%.1f", Date().timeIntervalSince(began))
                if fixture.failures.isEmpty { print("pass\t\(i)\t\(test.area)\t\(test.name)\t\(time)") }
                for failure in fixture.failures { print("fail\t\(i)\t\(test.area)\t\(test.name)\t\(failure.replacingOccurrences(of: "\n", with: "⏎"))") }
            }
            print("end")
            exit(0)
        }
    }
}

/// A window that believes it is in front, so pages keep running and keys arrive, while it stays off screen.
final class TestWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

/// Memo running on a folder of its own, with the tools a test needs.
@MainActor final class TestApp {
    let app: AppDelegate, folder: URL, pictures: URL
    var failures: [String] = []
    private(set) var log: [String] = [], opened: [String] = [], shownInFinder: [String] = []
    var root: URL { folder.appendingPathComponent("Memos", isDirectory: true) }
    var w: Workspace { app.workspace }
    var window: NSWindow { app.window }
    var library: Library { w.library }
    private let files = FileManager.default
    private var sessions: [CodeSession] = []

    init(_ app: AppDelegate, _ folder: URL, pictures: URL) {
        self.app = app; self.folder = folder; self.pictures = pictures
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Like ~/Library/Memo/claude, outside the notes and the test's own folder.
        ClaudeLink.shared = ClaudeLink.testing(pictures.appendingPathComponent("claude/\(folder.lastPathComponent)", isDirectory: true))
        // Kept on the Mac, not in this test's folder, so another test may have changed them.
        MacSettings().save()
        launch()
        // Pictures of graphs and diagrams add a line to the note about a second after a change, which tests that compare
        // a note's whole text would race. The tests about pictures turn them on.
        w.settings.value.savePictures = false
    }

    /// Opens Memo on this test's folder, as starting the app does. Calling it again is a relaunch.
    func launch() {
        app.open(root, in: TestWindow.self)
        w.isTesting = true
        w.downloads = folder
        w.library.discard = { try FileManager.default.removeItem(at: $0) }
        w.log = { [weak self] in self?.log.append($0) }
        w.openInBrowser = { [weak self] in self?.opened.append($0.absoluteString) }
        w.fetchImage = { [weak self] url in
            self?.fetched.append(url.absoluteString)
            try await Task.sleep(for: .milliseconds(30))
            guard let picture = self?.sites[url.absoluteString] else { throw MemoError("\(url.host() ?? "") doesn't have this image any more.") }
            return picture
        }
        w.choosePDFPlace = { [weak self] name, folder, _, done in
            guard let self else { return done(nil) }
            offered.append(folder.appendingPathComponent(name))
            done(savesAs(name, folder))
        }
        w.choosePDFs = { [weak self] _, _, done in done(self?.chosen ?? []) }
        w.sharePDFFile = { [weak self] file, _, done in self?.shared.append(file); done(true, nil) }
        w.selectInFinder = { [weak self] in self?.shownInFinder.append($0.lastPathComponent) }
        window.setFrameOrigin(NSPoint(x: -20000, y: 0))
        window.orderFrontRegardless()
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    }
    /// Quits the way the app does: saves everything, then lets go.
    func quit() async {
        await withCheckedContinuation { go in w.flushAll { go.resume() } }
        w.remember()
        w.editors.values.forEach { $0.close() }
        window.orderOut(nil)
        window.contentView = nil
    }
    func close() async {
        app.setupWindow?.window.close()
        sessions.forEach { $0.close() }
        await quit()
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        if failures.isEmpty { try? files.removeItem(at: folder) }
    }

    // MARK: saying what should be true

    func expect(_ ok: Bool, _ message: @autoclosure () -> String, line: Int = #line) { if !ok { failures.append("line \(line): \(message())") } }
    func equal<T: Equatable>(_ got: T, _ want: T, _ what: String = "", line: Int = #line) {
        if got != want { failures.append("line \(line): \(what.isEmpty ? "" : what + ": ")got \(got), expected \(want)") }
    }
    func refuses(_ what: String, line: Int = #line, _ work: () throws -> Void) {
        do { try work(); failures.append("line \(line): \(what) should have been refused") } catch {}
    }
    func wait(_ what: String, _ seconds: Double = 10, line: Int = #line, _ ready: () async -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !(await ready()) {
            if Date() > end { throw TestFailure(message: "line \(line): gave up waiting for \(what)\(log.isEmpty ? "" : " (Memo said: \(log.joined(separator: "; ")))")") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
    func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
    func said(_ part: String) -> Bool { log.contains { $0.contains(part) } }

    // MARK: files

    func file(_ path: String) -> URL { root.appendingPathComponent(path) }
    func has(_ path: String) -> Bool { files.fileExists(atPath: file(path).path) }
    func put(_ path: String, _ text: String) throws {
        try files.createDirectory(at: file(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file(path))
        library.refresh()
    }
    func saved(_ path: String) -> String { (try? String(contentsOf: file(path), encoding: .utf8)) ?? "(no file)" }
    func image(_ name: String, width: CGFloat = 60, type: NSBitmapImageRep.FileType = .png) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Self.imageData(width: width, type: type).write(to: url)
        return url
    }
    static func imageData(width: CGFloat = 60, type: NSBitmapImageRep.FileType = .png) -> Data {
        let image = NSImage(size: NSSize(width: width, height: 40), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
        return NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: type, properties: [:])!
    }
    func board(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let board = NSPasteboard(name: .init(TestRun.shared))
        board.clearContents()
        fill(board)
        return board
    }

    // MARK: the open note's page

    /// Makes a note (or uses the one there) and opens it in a tab of its own.
    @discardableResult func open(_ path: String = "Note", _ text: String? = nil, focus: String? = "text") async throws -> EditorController {
        if let text { try put(path + ".md", text) }
        w.open(path, newTab: true, focus: focus)
        guard let editor = w.active, editor.path == path else { throw TestFailure(message: "“\(path)” didn't open") }
        try await wait("the editor to load") { editor.isReady }
        // The page gets the keyboard a moment later; before that, focusing something in it tells nobody.
        if focus != nil { try await wait("the page to have the keyboard") { await js(editor, "return document.hasFocus()") as? Bool == true } }
        return editor
    }
    @discardableResult func js(_ editor: EditorController, _ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        await withCheckedContinuation { go in
            editor.web.callAsyncJavaScript("const v = memo.test.view;" + script, arguments: arguments, in: nil, in: .page) { result in
                switch result {
                case .success(let value): go.resume(returning: value is NSNull ? nil : value)
                case .failure(let error): self.failures.append("script failed: \((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error)"); go.resume(returning: nil)
                }
            }
        }
    }
    func text(_ editor: EditorController) async -> String { await js(editor, "return v.state.doc.toString()") as? String ?? "" }
    func cursor(_ editor: EditorController, _ position: Int, to end: Int? = nil) async {
        await js(editor, "v.focus(); v.dispatch({selection: {anchor: a, head: b}}); await new Promise((r) => setTimeout(r, 30))", ["a": position, "b": end ?? position])
    }
    /// Moves the cursor away, so everything shows formatted.
    func blur(_ editor: EditorController) async { await js(editor, "v.contentDOM.blur(); await new Promise((r) => setTimeout(r, 40))") }
    func css(_ editor: EditorController, _ selector: String, _ property: String) async -> String {
        await js(editor, "const e = document.querySelector(s); return e ? getComputedStyle(e).getPropertyValue(p) : 'nothing matches ' + s", ["s": selector, "p": property]) as? String ?? ""
    }
    func count(_ editor: EditorController, _ selector: String) async -> Int { await js(editor, "return document.querySelectorAll(s).length", ["s": selector]) as? Int ?? -1 }
    /// The note as it looks: the visible text of the editor.
    func visible(_ editor: EditorController) async -> String { await js(editor, "return v.contentDOM.innerText") as? String ?? "" }

    /// Exports the open note, and returns the PDF.
    func exportPDF() async -> URL? {
        let before = offered.count, notices = log.count
        w.exportPDF()
        do { try await wait("the question where it goes") { w.exporting != nil } } catch { return nil }
        w.savePDF()
        guard offered.count == before + 1, let url = savesAs(offered[before].lastPathComponent, offered[before].deletingLastPathComponent()) else { return nil }
        try? await wait("the PDF", 60) { log.dropFirst(notices).contains { $0.contains("notice: Saved") || $0.hasPrefix("error") } }
        return files.fileExists(atPath: url.path) ? url : nil
    }
    /// What the save dialog proposed, and what the person answers: at first, just Save.
    private(set) var offered: [URL] = [], shared: [URL] = []
    /// What websites have, for the tests, which never go there, and what was asked for.
    var sites: [String: WebImage.Picture] = [:]
    private(set) var fetched: [String] = []
    /// The PDFs the person picks when asked for some.
    var chosen: [URL] = []
    var savesAs: (String, URL) -> URL? = { $1.appendingPathComponent($0) }

    // MARK: keys, clicks and drops, sent as macOS would send them

    func key(_ characters: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) async {
        for down in [true, false] {
            let event: NSEvent
            if flags.isEmpty {
                event = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            } else { // made by the system from the physical key, so it has the same characters as a real press
                let press = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
                press.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
                event = NSEvent(cgEvent: press)!
            }
            if down, !flags.isDisjoint(with: [.command, .control]), NSApp.mainMenu!.performKeyEquivalent(with: event) { continue }
            if flags.isEmpty { window.sendEvent(event) } else if let target = window.firstResponder { if down { target.keyDown(with: event) } else { target.keyUp(with: event) } }
        }
        await pause(25)
    }
    func type(_ text: String) async { for c in text { if c == "\n" { await key("\r", 36) } else { await key(String(c)) } } }
    static let right = ("\u{f703}", UInt16(124)), left = ("\u{f702}", UInt16(123))
    static let tab = ("\t", UInt16(48)), escape = ("\u{1b}", UInt16(53)), delete = ("\u{7f}", UInt16(51)), up = ("\u{f700}", UInt16(126)), down = ("\u{f701}", UInt16(125))
    func press(_ key: (String, UInt16), _ flags: NSEvent.ModifierFlags = []) async { await self.key(key.0, key.1, flags) }

    func click(_ point: NSPoint, count: Int = 1, line: Int = #line) async {
        func event(_ type: NSEvent.EventType, _ n: Int) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: n, clickCount: n, pressure: 1)!
        }
        // A page ignores the first click on an app that isn't in front, so it is handed its clicks directly.
        guard let web = w.active?.web, let hit = window.contentView!.hitTest(point), hit.isDescendant(of: web) else {
            for n in 1...count { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { window.sendEvent(event(type, n)); await pause(20) } }
            await pause(150); return
        }
        // The page may turn a release into a move, as if the button were still held: then everything after it would be a drag.
        // So each press and release waits until the page has seen it, and a release it missed is sent again.
        for n in 1...count {
            let before = await presses(web)
            window.makeFirstResponder(web); hit.mouseDown(with: event(.leftMouseDown, n))
            let pressed = await seen(web, before.down + 1, \.down, for: 1)
            for _ in 0..<10 {
                hit.mouseUp(with: event(.leftMouseUp, n))
                if !pressed { break }
                if await seen(web, before.up + 1, \.up, for: 0.5) { break }
            }
            let after = await presses(web)
            if pressed, after.up <= before.up { failures.append("line \(line): the page never saw the mouse button come up") }
            await pause(20)
        }
        await pause(150)
    }
    /// How many times the page has seen the mouse button go down and come up, counted from the first click on it.
    private func presses(_ web: WKWebView) async -> (down: Int, up: Int) {
        let count = """
        if (!window.testPresses) { window.testPresses = [0, 0]; addEventListener("pointerdown", () => testPresses[0]++, true); addEventListener("pointerup", () => testPresses[1]++, true); }
        return testPresses
        """
        let got = await withCheckedContinuation { go in web.callAsyncJavaScript(count, arguments: [:], in: nil, in: .page) { go.resume(returning: (try? $0.get()) as? [Int] ?? []) } }
        return got.count == 2 ? (got[0], got[1]) : (0, 0)
    }
    private func seen(_ web: WKWebView, _ want: Int, _ which: KeyPath<(down: Int, up: Int), Int>, for seconds: Double) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if (await presses(web))[keyPath: which] >= want { return true }; await pause(10) }
        return false
    }
    /// Clicks what `find` (a JavaScript expression) gives, in the middle.
    func click(_ editor: EditorController, _ find: String, count: Int = 1, line: Int = #line) async {
        guard let p = await js(editor, "const e = \(find); if (!e) return null; const r = e.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]") as? [Double] else {
            failures.append("line \(line): nothing to click: \(find)"); return
        }
        await click(editor.web.convert(NSPoint(x: p[0], y: editor.web.isFlipped ? p[1] : editor.web.bounds.height - p[1]), to: nil), count: count, line: line)
    }
    /// The middle of a sidebar row, counting the rows that show.
    func row(_ ref: Ref) -> NSPoint {
        func shown(_ items: [Item]) -> [Ref] { w.sorting.sort(items).flatMap { [$0.ref] + (w.expanded.contains($0.ref.path) && $0.ref.isFolder ? shown($0.children) : []) } }
        let i = shown(library.items).firstIndex(of: ref) ?? 500
        return NSPoint(x: 120, y: window.contentView!.bounds.height - (38 + 28 + SidebarSection<EmptyView>.height + 8 + 13 + CGFloat(i) * 27))
    }
    var middleOfPage: NSPoint { let f = w.active!.web.convert(w.active!.web.bounds, to: nil); return NSPoint(x: f.midX, y: f.midY) }

    @discardableResult func drop(_ board: NSPasteboard, at point: NSPoint) async -> Bool {
        func targets(_ view: NSView) -> [NSView] {
            guard !view.isHidden, view.bounds.contains(view.convert(point, from: nil)) else { return [] }
            return view.subviews.reversed().flatMap(targets) + (view.registeredDraggedTypes.isEmpty ? [] : [view])
        }
        await pause(150)
        let drag = TestDrag(board, point, window)
        for view in targets(window.contentView!) where !view.draggingEntered(drag).isEmpty {
            _ = view.draggingUpdated(drag)
            await pause(50)
            let done = view.prepareForDragOperation(drag) && view.performDragOperation(drag)
            view.concludeDragOperation(drag)
            await pause(350)
            return done
        }
        return false
    }
    func drag(_ ref: Ref, to point: NSPoint) async { await drop(board { $0.setString(ref.token, forType: .string) }, at: point) }

    // MARK: pictures of the window

    func picture() -> NSBitmapImageRep {
        let view = window.contentView!
        view.layoutSubtreeIfNeeded()
        let canvas = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: canvas)
        return canvas
    }
    /// Pictures go with the test's results, and also to $MEMO_TEST_PICTURES when that is set, to look at after a run that passed.
    func save(_ picture: NSBitmapImageRep, _ name: String) {
        guard let data = picture.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: pictures.appendingPathComponent(name + ".png"))
        if let keep = ProcessInfo.processInfo.environment["MEMO_TEST_PICTURES"] { try? data.write(to: URL(fileURLWithPath: keep).appendingPathComponent(name + ".png")) }
    }
    func pagePicture(_ editor: EditorController) async -> NSBitmapImageRep? {
        let image: NSImage? = await withCheckedContinuation { go in editor.web.takeSnapshot(with: nil) { image, _ in go.resume(returning: image) } }
        return image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
    }
    /// The window as macOS draws it. Unlike the pictures above, it has the marks under misspelled words.
    /// The function is still in macOS but no longer in its SDK; an app may always take its own windows.
    func windowPicture(of other: NSWindow? = nil) -> NSBitmapImageRep? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let function = dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(function, to: Capture.self)(.null, 8, UInt32((other ?? window).windowNumber), 1).map { NSBitmapImageRep(cgImage: $0.takeRetainedValue()) }
    }

    // MARK: code

    /// A code session without a page, for trying many blocks quickly.
    func session(_ folder: String = "") -> TestCode {
        let session = CodeSession(workingFolder: library.url(.folder(folder)), kernelFolder: w.resources.appendingPathComponent("kernels"))
        sessions.append(session)
        return TestCode(session, self)
    }
    /// Runs every block in an open note and returns each one's status and text.
    func runAll(_ editor: EditorController) async throws -> [(status: String, text: String)] {
        await js(editor, "memo.test.runAll()")
        await pause(120)
        try await wait("the code to finish", 60) { !editor.session.isBusy && editor.session.queue.isEmpty }
        await pause(200)
        return await results(editor)
    }
    func results(_ editor: EditorController) async -> [(status: String, text: String)] {
        let found = await js(editor, """
            return v.state.field(memo.test.cellPlaces).slice().sort((a, b) => a.pos - b.pos).map((p) => {
              const c = memo.test.cells.get(p.id); return [c.status, c.items.map((i) => i.text ?? "<" + i.type + ">").join("|").trim()]; });
            """) as? [[String]] ?? []
        return found.map { ($0[0], $0[1]) }
    }
}

/// What one block did.
struct TestResult {
    var ok = false, out = "", err = "", result = "", error = "", images = 0, html = "", prompts: [String] = [], skipped = false, done = false
    var all: String { "ok=\(ok) out=\(out.debugDescription) err=\(err.debugDescription) result=\(result) error=\(error) images=\(images)" }
}

@MainActor final class TestCode {
    let session: CodeSession
    private unowned let app: TestApp
    private(set) var results: [String: TestResult] = [:]
    private var count = 0
    init(_ session: CodeSession, _ app: TestApp) {
        self.session = session; self.app = app
        session.send = { [weak self] in self?.take($0) }
    }
    private func take(_ events: [[String: Any]]) {
        for e in events {
            let id = e["cell"] as! String, text = e["text"] as? String ?? ""
            var r = results[id] ?? TestResult()
            switch e["type"] as! String {
            case "stream": if e["stream"] as? String == "stderr" { r.err += text } else { r.out += text }
            case "result": r.result += text
            case "error": r.error += text
            case "image": r.images += 1
            case "html": r.html += e["html"] as? String ?? ""
            case "input": r.prompts.append(text)
            case "skipped": r.skipped = true; r.done = true
            case "done": r.ok = e["ok"] as? Bool ?? false; r.done = true
            default: break
            }
            results[id] = r
        }
    }
    @discardableResult func start(_ language: String, _ code: String, cell: String? = nil) -> String {
        count += 1
        let id = cell ?? "t\(count)"
        results[id] = nil
        session.run(.init(cell: id, language: language, code: code))
        return id
    }
    func finish(_ id: String, line: Int = #line) async throws -> TestResult {
        try await app.wait("the block to finish", 40, line: line) { self.results[id]?.done == true }
        return results[id]!
    }
    func run(_ language: String, _ code: String, cell: String? = nil, line: Int = #line) async throws -> TestResult { try await finish(start(language, code, cell: cell), line: line) }
}

/// Stands in for macOS during a drag, so a drop can be tested without moving the real mouse.
final class TestDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard, draggingLocation: NSPoint
    weak var draggingDestinationWindow: NSWindow?
    init(_ board: NSPasteboard, _ point: NSPoint, _ window: NSWindow) { draggingPasteboard = board; draggingLocation = point; draggingDestinationWindow = window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        draggingPasteboard.readObjects(forClasses: classes, options: searchOptions)?.enumerated().forEach { i, object in
            guard let writer = object as? NSPasteboardWriting else { return }
            var stop = ObjCBool(false)
            block(NSDraggingItem(pasteboardWriter: writer), i, &stop)
        }
    }
    func resetSpringLoading() {}
}
#endif
