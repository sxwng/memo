#if MEMO_TESTS
import AppKit
import SwiftUI

private func picture(_ url: URL) -> NSBitmapImageRep? { (try? Data(contentsOf: url)).flatMap { NSBitmapImageRep(data: $0) } }
/// Whether a picture has something drawn on it besides white.
private func drawn(_ image: NSBitmapImageRep) -> Bool {
    for x in stride(from: 0, to: image.pixelsWide, by: 7) {
        for y in stride(from: 0, to: image.pixelsHigh, by: 7) {
            if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.brightnessComponent < 0.8 { return true }
        }
    }
    return false
}

@MainActor let pictureTests: [TestCase] = [
    test("Pictures", "a graph gets a picture under it for other apps, which Memo itself doesn't show") { t in
        t.w.settings.value.savePictures = true
        let editor = try await t.open("Note", "Before\n\n```graph\ny = x^2\n```\n\nAfter")
        try await t.wait("the picture's line in the file") { t.saved("Note.md") == "Before\n\n```graph\ny = x^2\n```\n![Graph](imgs/note_graph1.png)\n\nAfter" }
        guard let image = picture(t.file("imgs/note_graph1.png")) else { throw TestFailure(message: "no picture in imgs") }
        t.save(image, "graph-picture")
        t.expect(image.pixelsWide >= 1000 && drawn(image), "a sharp picture with the graph on it: \(image.pixelsWide) wide")
        t.equal(await t.count(editor, "img[src*='note_graph1']"), 0, "pictures shown in the note")
        let shown = await t.visible(editor)
        t.expect(!shown.contains("imgs/"), "the line is hidden: \(shown)")
        t.equal(t.library.pictures["note_graph1.png"]?.count, 8, "Memo knows which version of the graph the picture shows")
        // Undo doesn't take the line away; the PDF shows the graph once.
        await t.js(editor, "memo.command('undo')")
        await t.pause(300)
        t.expect(await t.text(editor) == t.saved("Note.md"), "undo leaves it")
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        t.expect(!html.contains("note_graph1") && html.components(separatedBy: "memo-graph").count == 2, "the PDF shows the graph once")
    },
    test("Pictures", "changing a graph draws its picture again; deleting it deletes the picture") { t in
        t.w.settings.value.savePictures = true
        let editor = try await t.open("Note", "```graph\ny = x^2\n```")
        try await t.wait("the picture") { t.saved("Note.md").hasSuffix("```\n![Graph](imgs/note_graph1.png)\n") && t.has("imgs/note_graph1.png") }
        let first = try Data(contentsOf: t.file("imgs/note_graph1.png"))
        // Typing after the block goes on a line of its own, never onto the hidden one.
        await t.js(editor, "v.dispatch({ selection: { anchor: v.state.doc.length } }); v.focus()")
        await t.type("hi")
        try await t.wait("the typing to be saved") { t.saved("Note.md").hasSuffix("png)\nhi") }
        await t.js(editor, "const d = v.state.doc.toString(), at = d.indexOf('x^2'); v.dispatch({ changes: { from: at, to: at + 3, insert: 'x^3' } })")
        try await t.wait("the picture to be drawn again") { (try? Data(contentsOf: t.file("imgs/note_graph1.png"))) != first }
        t.expect(t.saved("Note.md").contains("x^3\n```\n![Graph](imgs/note_graph1.png)"), "same name: \(t.saved("Note.md"))")
        t.expect(!t.has("imgs/note_graph2.png"), "no second picture")
        // As the block's Delete button does.
        await t.js(editor, "const d = v.state.doc; v.dispatch({ changes: { from: 0, to: d.line(3).to + 1 }, userEvent: 'delete.block' })")
        try await t.wait("the line and the picture to go") { t.saved("Note.md") == "hi" && !t.has("imgs/note_graph1.png") }
        t.equal(t.library.pictures["note_graph1.png"], nil, "forgotten")
    },
    test("Pictures", "diagrams get pictures too, in their colors") { t in
        t.w.settings.value.savePictures = true
        _ = try await t.open("Plans/Week 1", "```diagram\nidea: An idea {round, purple}\nnote: A note {blue}\nidea -> note: write it down\n```\n")
        try await t.wait("the diagram's picture") { t.saved("Plans/Week 1.md").contains("```\n![Diagram](imgs/plans_week_1_diagram1.png)\n") && t.has("imgs/plans_week_1_diagram1.png") }
        guard let image = picture(t.file("imgs/plans_week_1_diagram1.png")) else { throw TestFailure(message: "no picture in imgs") }
        t.save(image, "diagram-picture")
        t.expect(drawn(image), "something is drawn")
        var purple = false
        for x in stride(from: 0, to: image.pixelsWide, by: 3) where !purple {
            for y in stride(from: 0, to: image.pixelsHigh, by: 3) {
                if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.blueComponent > c.greenComponent + 0.15, c.redComponent > c.greenComponent + 0.1 { purple = true; break }
            }
        }
        t.expect(purple, "the purple box is purple")
    },
    test("Pictures", "with the setting off, notes stay as they are") { t in
        t.w.settings.value.savePictures = false
        let editor = try await t.open("Note", "```graph\ny = 1\n```\n")
        await t.pause(1800)
        t.equal(await t.text(editor), "```graph\ny = 1\n```\n")
        t.expect(!t.has("imgs/note_graph1.png"), "no picture")
        // Turned on, the open note gets its picture.
        t.w.settings.value.savePictures = true
        try await t.wait("the picture") { t.has("imgs/note_graph1.png") && t.saved("Note.md").contains("![Graph]") }
    },
]

/// Moves the window to another folder and waits for it.
@MainActor private func use(_ t: TestApp, _ url: URL) async -> Error? {
    await withCheckedContinuation { go in t.app.useFolder(url) { go.resume(returning: $0) } }
}
private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

@MainActor let setupTests: [TestCase] = [
    test("Setup", "moving to another folder takes the notes, images, settings and versions along") { t in
        try t.put("Bio/Cells.md", "Mitochondria")
        try t.put("imgs/bio_cells_img1.png", "")
        try await t.open("Bio/Cells")
        t.w.settings.value.accent = "#2AA5A0"
        t.w.saveVersion(name: "first")
        try await t.wait("a version") { !t.library.history.versions(of: "Bio/Cells").isEmpty }
        let target = t.folder.appendingPathComponent("Cloud/Memos", isDirectory: true)
        t.equal(NotesFolder.plan(from: t.root, to: target), .move)
        t.expect(NotesFolder.explain(.move, from: t.root, to: target).contains("Your 1 note"), NotesFolder.explain(.move, from: t.root, to: target))
        if let error = await use(t, target) { throw error }
        t.equal(t.library.root.path, target.standardizedFileURL.path, "the window shows the new folder")
        t.equal(NotesFolder.current.path, target.standardizedFileURL.path, "and Memo remembers it")
        t.expect(exists(target.appendingPathComponent("Bio/Cells.md")) && exists(target.appendingPathComponent("imgs/bio_cells_img1.png")), "notes and images moved")
        t.expect(!exists(t.root), "the old folder is gone, being empty")
        t.equal(t.w.settings.value.accent, "#2AA5A0", "settings came along")
        t.equal(t.w.tabs.map(\.path), ["Bio/Cells"], "the open note is open again")
        t.expect(!t.library.history.versions(of: "Bio/Cells").isEmpty, "versions came along")
        t.expect(t.library.notes == ["Bio/Cells"], "\(t.library.notes)")
    },
    test("Setup", "a folder that already has notes is used as it is, and the old notes stay") { t in
        try t.put("Mine.md", "here")
        let target = t.folder.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: target.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try Data("there".utf8).write(to: target.appendingPathComponent("Sub/Theirs.md"))
        t.equal(NotesFolder.plan(from: t.root, to: target), .use(notes: 1))
        t.w.settings.value.fontSize = 20
        if let error = await use(t, target) { throw error }
        t.equal(t.library.notes, ["Sub/Theirs"])
        t.expect(exists(t.root.appendingPathComponent("Mine.md")), "the other notes stayed")
        t.equal(t.w.settings.value.fontSize, 20, "a folder without settings gets these")
        // And back: Memo's own folder now has settings, so it is used, not moved into.
        t.equal(NotesFolder.plan(from: target, to: t.root), .use(notes: 1))
        if let error = await use(t, t.root) { throw error }
        t.equal(t.library.notes, ["Mine"])
    },
    test("Setup", "a move that can't be done changes nothing") { t in
        try t.put("Mine.md", "here")
        t.refuses("moving into a folder inside itself") { try NotesFolder.move(from: t.root, to: t.root.appendingPathComponent("Inside")) }
        let target = t.folder.appendingPathComponent("Taken", isDirectory: true)
        try FileManager.default.createDirectory(at: target.appendingPathComponent("imgs"), withIntermediateDirectories: true)
        t.equal(NotesFolder.plan(from: t.root, to: target), .move, "a folder without notes is moved into")
        let error = await use(t, target)
        t.expect(error?.localizedDescription.contains("“imgs”") == true, "says which name is taken: \(error?.localizedDescription ?? "no error")")
        t.equal(t.library.root.path, t.root.standardizedFileURL.path, "still the old folder")
        t.expect(exists(t.root.appendingPathComponent("Mine.md")) && exists(t.root.appendingPathComponent(".memo")), "nothing moved")
        t.equal(t.library.notes, ["Mine"])
    },
    test("Setup", "the setup window goes through its pages and opens the Welcome note") { t in
        t.app.showSetup(firstTime: true)
        guard let setup = t.app.setupWindow else { throw TestFailure(message: "no setup window") }
        let model = setup.model
        @MainActor func snap(_ name: String) {
            let view = setup.window.contentView!
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); t.save(rep, name) }
        }
        t.equal(model.plan, .same, "the test's folder is where the notes already are")
        snap("setup-1-folder")
        model.place = .mac
        let mac = NotesFolder.explain(model.plan, from: model.root, to: model.target)
        t.expect(mac.contains("Documents › Memos"), mac)
        snap("setup-1-folder-mac")
        model.place = .other(t.root)
        model.next()
        t.equal(model.page, 1)
        t.w.settings.value.appearance = .dark
        await t.pause(100)
        snap("setup-2-look-dark")
        t.w.settings.value.appearance = .light
        model.next()
        snap("setup-3-writing")
        model.next()
        try await t.wait("the languages to be checked", 15) { await t.pause(200); return true }
        snap("setup-4-code")
        var asked: [String] = []
        model.install = { asked.append($0.id) }
        model.install(Toolchain.language("cpp")!)
        t.equal(asked, ["cpp"])
        model.next()
        t.equal(model.page, 4, "then Claude")
        await t.pause(200)
        snap("setup-5-claude")
        model.next()
        t.expect(t.app.setupWindow == nil && !setup.window.isVisible, "the window closed")
        t.expect(NotesFolder.setUp, "and won't come back by itself")
        t.equal(t.w.active?.path, "Welcome to Memo", "the Welcome note is open")
        t.expect(t.saved("Welcome to Memo.md").hasPrefix("This is a note like any other."), "and saved in Memos")
        // Opening it again doesn't make a second one.
        t.w.openWelcome()
        t.equal(t.library.notes.filter { $0.hasPrefix("Welcome") }, ["Welcome to Memo"])
        t.equal(NSApp.mainMenu?.items.last?.submenu?.items.map(\.title), ["Welcome Note", "Set Up Memo…"], "the Help menu")
    },
    test("Setup", "Back and Continue are the same size on every page") { t in
        let theme = t.w.settings.theme
        let back = NSHostingView(rootView: Button {} label: { SetupButtonLabel("Back") }.buttonStyle(OutlineButton(theme: theme))).fittingSize
        for title in ["Continue", "Start Writing"] {
            t.equal(NSHostingView(rootView: Button {} label: { SetupButtonLabel(title) }.buttonStyle(AccentButton(theme: theme))).fittingSize, back, title)
        }
    },
    test("Setup", "the Claude page lists folders only when there are some") { t in
        @MainActor func page(compact: Bool) -> ClaudeSettings { ClaudeSettings(library: t.library, theme: t.w.settings.theme, compact: compact) }
        @MainActor func snap(_ name: String) async {
            t.app.showSetup(firstTime: true)
            guard let setup = t.app.setupWindow else { return t.expect(false, "no setup window") }
            setup.model.page = 4
            await t.pause(200)
            let view = setup.window.contentView!
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); t.save(rep, name) }
            setup.window.close()
        }
        t.expect(!page(compact: true).showsFolders, "a new user gets one line instead of an empty box")
        t.expect(page(compact: false).showsFolders, "Settings always has the list")
        await snap("setup-5-claude-new")
        // Someone who chose a folder with notes in it can make folders Secret before Claude reads them.
        try t.put("Journal/Monday.md", "Dear diary")
        t.library.refresh()
        t.expect(page(compact: true).showsFolders, "the list is there once there are folders")
        await snap("setup-5-claude-folders")
    },
    test("Setup", "everything in the Welcome note works") { t in
        t.w.settings.value.savePictures = true
        t.w.openWelcome()
        guard let editor = t.w.active else { throw TestFailure(message: "the Welcome note didn't open") }
        try await t.wait("the note to load") { editor.isReady }
        let results = try await t.runAll(editor)
        t.equal(results.map(\.status), ["done", "done"])
        t.equal(results.map(\.text), ["Hello from Memo!", "MEMO 1024"])
        try await t.wait("pictures of its graph and diagram") { t.has("imgs/welcome_to_memo_graph1.png") && t.has("imgs/welcome_to_memo_diagram1.png") }
        // The whole note, as for its PDF: what is lower down isn't on the page until it is scrolled to.
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        for part in ["memo-graph", "memo-diagram", "md-table", "katex", "md-box"] { t.expect(html.contains(part), "the note shows \(part)") }
        t.expect(!html.contains("katex-error"), "its equations are right")
        if let page = await t.pagePicture(editor) { t.save(page, "welcome-note") }
    },
]
#endif
