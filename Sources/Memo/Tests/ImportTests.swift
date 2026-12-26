#if MEMO_TESTS
import AppKit

/// Notes that come from another app, mostly Obsidian: they show as they should, and files move without breaking links.
@MainActor private func putImage(_ t: TestApp, _ path: String, width: CGFloat = 60) throws {
    let file = t.file(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try TestApp.imageData(width: width).write(to: file)
    t.library.refresh()
}
/// Moves something behind Memo's back.
@MainActor private func inFinder(_ t: TestApp, _ from: String, _ to: String, refresh: Bool = true) throws {
    try FileManager.default.createDirectory(at: t.file(to).deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: t.file(from), to: t.file(to))
    if refresh { t.library.refresh() }
}
/// The widths of the images that show in a note, and how many are missing.
@MainActor private func shownImages(_ t: TestApp, _ editor: EditorController) async -> [Int] {
    await t.pause(400)
    return await t.js(editor, "return [...document.querySelectorAll('.md-image-wrap')].map((e) => e.classList.contains('missing') ? -1 : e.querySelector('img').naturalWidth)") as? [Int] ?? []
}
@MainActor private func idle(_ t: TestApp) async { await withCheckedContinuation { go in t.w.flushAll { go.resume() } }; await t.pause(250) }

@MainActor let importTests: [TestCase] = [
    test("Import", "images are found however another app wrote them, and Memo's own as before") { t in
        try putImage(t, "imgs/bio_cells_img1.png", width: 40); try putImage(t, "attachments/photo.png", width: 50)
        try putImage(t, "Bio/near.png", width: 60); try putImage(t, "Bio/files/deep one.png", width: 70)
        let editor = try await t.open("Bio/Cells", "![](imgs/bio_cells_img1.png)\n\n![[photo.png]]\n\n![](near.png)\n\n![](./files/deep%20one.png)\n\n![](../attachments/photo.png)\n\n![[deep one.png|100]]\n\n![[nowhere.png]]\n\nend")
        await t.blur(editor)
        t.equal(await shownImages(t, editor).map { $0 > 0 }, [true, true, true, true, true, true, false])
        let widths = await shownImages(t, editor)
        t.expect(Set([widths[0], widths[1], widths[2], widths[3]]).count == 4 && widths[1] == widths[4] && widths[3] == widths[5], "each is the right one: \(widths)")
        t.equal(await t.js(editor, "return [...document.querySelectorAll('.md-image')].at(-1).style.width") as? String, "100px")
        if let page = await t.pagePicture(editor) { t.save(page, "import-images") }
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        t.equal(html.components(separatedBy: "<img ").count, 8, "all are in the PDF too")
        t.equal(t.saved("Bio/Cells.md").contains("![[photo.png]]"), true, "opening it changes nothing")
        t.equal(t.library.items.map(\.name), ["attachments", "Bio"], "the sidebar lists folders and notes, not images")
    },
    test("Import", "which file a link means") { t in
        let index = FileIndex(["imgs/a.png", "photo.png", "Bio/photo.png", "Bio/x/one.png", "Chem/two.png", "Art/two.png", "Bio/docs/s.pdf"])
        t.equal(index.find("photo.png", from: "Bio"), "photo.png", "from the top first, as Memo writes them")
        t.equal(index.find("./photo.png", from: "Bio"), "Bio/photo.png"); t.equal(index.find("../photo.png", from: "Bio"), "photo.png")
        t.equal(index.find("ONE.png", from: ""), "Bio/x/one.png"); t.equal(index.find("x/one.png", from: ""), "Bio/x/one.png")
        t.equal(index.find("two.png", from: "Bio"), nil, "two have this name"); t.equal(index.find("two.png", from: "Art"), "Art/two.png")
        t.equal(index.find("../../secret.png", from: "Bio"), nil); t.equal(index.find("s.pdf", from: ""), "Bio/docs/s.pdf")
    },
    test("Import", "[[Note|words]] shows its words, opens the note, and follows a rename") { t in
        try t.put("Bio/Cells.md", "# Cells\n## Wall\nx")
        let text = "See [[Cells|the cell]], [[Cells#Wall|its wall]] and [[Cells]].\n\n| a |\n| --- |\n| [[Cells\\|in a table]] |\n\n`[[Cells|code]]` [[Gone|nothing]]\n\nend"
        let editor = try await t.open("Bio/Plan", text)
        await t.blur(editor)
        let shown = await t.visible(editor)
        t.expect(shown.contains("See the cell, its wall and Cells."), shown); t.expect(shown.contains("in a table") && !shown.contains("|in a table"), shown); t.expect(shown.contains("[[Gone|nothing]]"), shown)
        await t.click(editor, "document.querySelectorAll('.cm-content .md-link')[1]")
        try await t.wait("the note") { t.w.active?.path == "Bio/Cells" }
        t.w.links.refresh()
        try await t.wait("the note to know what links to it") { t.w.links.sources(of: "Bio/Cells").first?.links.count == 4 }
        t.equal(t.w.links.sources(of: "Bio/Cells").first?.links.map { [$0.before, $0.text, $0.after] }.first, ["See ", "the cell", ", its wall and Cells."])
        t.w.rename(.note("Bio/Cells"), to: "Cell biology")
        try await t.wait("the links") { t.saved("Bio/Plan.md").contains("[[Bio/Cell biology|the cell]]") }
        t.equal(t.saved("Bio/Plan.md"), "See [[Bio/Cell biology|the cell]], [[Bio/Cell biology#Wall|its wall]] and [[Bio/Cell biology]].\n\n| a |\n| --- |\n| [[Bio/Cell biology\\|in a table]] |\n\n`[[Cells|code]]` [[Gone|nothing]]\n\nend")
    },
    test("Import", "images move to imgs, notes still show them, and Undo puts everything back") { t in
        try putImage(t, "imgs/photo.png", width: 40); try putImage(t, "attachments/photo.png", width: 50); try putImage(t, "attachments/cell.png", width: 60)
        try putImage(t, "Bio/near (1).png", width: 70); try putImage(t, "loose.png", width: 80)
        let texts = ["Bio/Cells.md": "![[cell.png|90]] ![[attachments/photo.png|big]]\n\n![a](../attachments/photo.png) ![](<near (1).png>) ![](near%20%281%29.png \"title\")\n\n`![[attachments/photo.png]]`\n```\n![](loose.png)\n```\nend",
                     "Top.md": "![](imgs/photo.png) ![](loose.png) [open](attachments/cell.png)", "Plain.md": "nothing here"]
        for (path, text) in texts { try t.put(path, text) }
        let past = Date(timeIntervalSinceNow: -86400 * 30)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: t.file("Top.md").path)
        let editor = try await t.open("Bio/Cells")
        await t.blur(editor)
        let before = await shownImages(t, editor)
        t.expect(before.count == 5 && !before.contains(-1), "\(before)")
        t.equal(t.library.looseImages(), ["Bio/near (1).png", "attachments/cell.png", "attachments/photo.png", "loose.png"]); t.equal(t.library.looseImages(in: "attachments").count, 2)
        t.w.fileImages()
        try await t.wait("the images to move") { t.library.looseImages().isEmpty && t.said("4 images moved to Memo's image storage.") }
        t.equal(t.library.images, ["imgs/cell.png", "imgs/loose.png", "imgs/near (1).png", "imgs/photo 2.png", "imgs/photo.png"])
        t.equal(t.saved("Bio/Cells.md"), "![[cell.png|90]] ![[imgs/photo 2.png|big]]\n\n![a](imgs/photo%202.png) ![](imgs/near%20%281%29.png) ![](imgs/near%20%281%29.png \"title\")\n\n`![[attachments/photo.png]]`\n```\n![](loose.png)\n```\nend")
        t.equal(t.saved("Top.md"), "![](imgs/photo.png) ![](imgs/loose.png) [open](imgs/cell.png)")
        t.expect(abs(t.library.dates("Top")!.modified.timeIntervalSince(past)) < 2, "it isn't an edit by the person")
        t.expect(!t.has("attachments") && t.has("Bio"), "the folder that had only images is gone")
        t.equal(await shownImages(t, editor), before, "the open note shows the same images"); t.equal(await t.text(editor), t.saved("Bio/Cells.md"))
        t.w.notice?.action?.run()
        try await t.wait("Undo") { t.library.looseImages().count == 4 && t.saved("Bio/Cells.md") == texts["Bio/Cells.md"] }
        for (path, text) in texts { t.equal(t.saved(path), text, path) }
        t.equal(t.library.images.filter { $0.hasPrefix("imgs") }, ["imgs/photo.png"]); await idle(t)
        t.equal(await shownImages(t, editor), before)
        t.expect(t.library.notes.count == 3, "no copies of notes were made: \(t.library.notes)")
    },
    test("Import", "Memo offers to store images that notes use, once for each folder of them") { t in
        ImageOffer.wait = 0.1; defer { ImageOffer.wait = 3600 }
        @MainActor func asks(_ count: String) -> Bool { t.w.notice?.text.hasPrefix("\(count) in your notes ") == true && t.w.notice?.action != nil }
        try putImage(t, "attachments/a.png"); try putImage(t, "attachments/b.png"); try putImage(t, "plot.png")
        try t.put("Bio/N.md", "![[a.png|80]] ![](../attachments/b.png)\n\n`![[plot.png]]`"); t.library.refresh()
        try await t.wait("the question") { asks("2 images") }
        t.equal(t.w.notice?.text, "2 images in your notes are outside Memo's image storage. Moving them there won't change how your notes look.")
        t.w.open("Bio/N", newTab: true); await t.pause(500)
        let view = t.window.contentView!
        view.layoutSubtreeIfNeeded()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); t.save(rep, "image-offer") }
        // Something else said takes its place for a while, and it comes back.
        t.w.notify("Something else"); await t.pause(400); t.equal(t.w.notice?.text, "Something else")
        t.w.notice = nil; try await t.wait("the question again") { asks("2 images") }
        t.w.notice?.action?.run()
        try await t.wait("the move") { t.said("2 images moved to Memo's image storage.") }
        t.equal(t.library.images, ["imgs/a.png", "imgs/b.png", "plot.png"], "what no note shows stays")
        t.equal(t.saved("Bio/N.md"), "![[a.png|80]] ![](imgs/b.png)\n\n`![[plot.png]]`")
        // Undo is a no.
        t.w.notice?.action?.run(); try await t.wait("Undo") { t.has("attachments/b.png") }
        await idle(t); t.w.notice = nil; await t.pause(600)
        t.expect(t.w.notice == nil, "not asked again after Undo: \(t.w.notice?.text ?? "")")
    },
    test("Import", "a no to storing images is kept, also after a relaunch, and another folder is asked about") { t in
        ImageOffer.wait = 0.1; defer { ImageOffer.wait = 3600 }
        @MainActor func asks(_ start: String) -> Bool { t.w.notice?.text.hasPrefix(start) == true }
        try t.put("N.md", "![[a.png]] ![[b.png]] ![[c.png]]"); try putImage(t, "files/a.png")
        try await t.wait("the question") { asks("1 image in your notes is outside") }
        t.w.notice?.dismissed?(); t.w.notice = nil
        try putImage(t, "files/b.png"); await t.pause(600)
        t.expect(t.w.notice == nil, "another one in that folder isn't asked about")
        t.w.rename(.folder("files"), to: "media"); try await t.wait("the rename") { t.has("media/b.png") }
        await t.quit(); t.launch(); await t.pause(800)
        t.expect(t.w.notice == nil && t.library.looseImages().count == 2, "nor after a relaunch, by its new name")
        try putImage(t, "more/c.png"); try await t.wait("the question about the other folder") { asks("1 image in your notes") }
        // Moved by hand meanwhile: there is nothing left to ask.
        try FileManager.default.removeItem(at: t.file("more/c.png")); t.library.refresh()
        try await t.wait("the question to go") { t.w.notice == nil }
        t.expect(t.has("media/a.png") && t.has("media/b.png"), "nothing moved")
    },
    test("Import", "Undo keeps what was typed after the images moved") { t in
        try putImage(t, "Bio/a.png")
        let editor = try await t.open("Bio/N", "![](./a.png)\n\nend")
        t.w.fileImages(in: "Bio")
        try await t.wait("the move") { t.saved("Bio/N.md").hasPrefix("![](imgs/a.png)") }
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: ' more'}})")
        t.w.notice?.action?.run()
        try await t.wait("Undo") { t.has("Bio/a.png") && t.saved("Bio/N.md").hasSuffix("end more") && !t.saved("Bio/N.md").contains("imgs") }
        t.equal(FileIndex(t.library.images).find(String(t.saved("Bio/N.md").dropFirst(4).prefix(9)), from: "Bio"), "Bio/a.png", t.saved("Bio/N.md"))
        await t.blur(editor); t.expect(await shownImages(t, editor).allSatisfy { $0 > 0 }, "it still shows")
    },
    test("Import", "an image is never taken for one of Memo's own pictures, which it deletes") { t in
        t.w.settings.value.savePictures = true
        try putImage(t, "attachments/my_graph1.png")
        let editor = try await t.open("N", "![Graph](attachments/my_graph1.png)\n\ntext")
        t.w.fileImages()
        try await t.wait("the move") { t.library.looseImages().isEmpty }
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: ' more'}})"); await t.pause(1800)
        t.expect(t.has("imgs/my_graph1 2.png"), "\(t.library.images)"); t.equal(t.saved("N.md"), "![Graph](imgs/my_graph1%202.png)\n\ntext more")
    },
    test("Import", "folders with something else in them stay, and so does what is archived") { t in
        try putImage(t, "Mixed/a.png"); try putImage(t, "Old/b.png"); try putImage(t, "Quiet/c.png"); try t.put("Mixed/data.csv", "1"); try t.put("Old/N.md", "![[b.png]]")
        t.library.setSecret("Quiet", true); t.w.archive(.folder("Old")); t.library.refresh()
        t.w.fileImages(); try await t.wait("the move") { t.library.looseImages().isEmpty }
        t.expect(t.has("Mixed/data.csv") && t.has("Old/b.png") && t.has("Quiet/.memo-secret"), "\(t.library.images)")
        t.equal(t.library.secrets, ["Quiet"])
    },
    test("Import", "links to PDFs follow them to docs, and Undo brings them back") { t in
        let pdf = { (path: String) in
            let page = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100 + path.count)), file = t.file(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try page.dataWithPDF(inside: page.bounds).write(to: file); t.library.refresh()
        }
        try pdf("Bio/slides.pdf"); try pdf("Bio/docs/reading.pdf"); try pdf("Bio/reading.pdf")
        let text = "![[slides.pdf#page=3]] [s](slides.pdf#page=2) [s](Bio/slides.pdf) [[Bio/slides.pdf|the slides]] [[Bio/reading.pdf]]"
        try t.put("Bio/N.md", text)
        let editor = try await t.open("Bio/N")
        t.w.fileDocuments([.document("Bio/slides"), .document("Bio/reading")])
        try await t.wait("the links") { t.saved("Bio/N.md") != text }
        t.equal(t.saved("Bio/N.md"), "![[slides.pdf#page=3]] [s](Bio/docs/slides.pdf#page=2) [s](Bio/docs/slides.pdf) [[Bio/docs/slides.pdf|the slides]] [[Bio/docs/reading 2.pdf]]")
        t.equal(await t.text(editor), t.saved("Bio/N.md"))
        t.w.notice?.action?.run()
        try await t.wait("Undo") { t.saved("Bio/N.md") == text && t.has("Bio/slides.pdf") }
        await idle(t); t.equal(t.saved("Bio/N.md"), text); t.equal(t.library.notes, ["Bio/N"])
        // Undo right away, before the links were even written.
        t.w.fileDocuments([.document("Bio/slides")]); t.w.notice?.action?.run()
        await idle(t); await idle(t); t.equal(t.saved("Bio/N.md"), text)
        // Renaming one, and its folder.
        t.w.rename(.document("Bio/slides"), to: "Lecture 1"); try await t.wait("the rename") { t.saved("Bio/N.md").contains("Lecture 1") }
        t.equal(t.saved("Bio/N.md"), "![[Bio/Lecture 1.pdf#page=3]] [s](Bio/Lecture%201.pdf#page=2) [s](Bio/Lecture%201.pdf) [[Bio/Lecture 1.pdf|the slides]] [[Bio/reading.pdf]]")
    },
    test("Import", "moving a note or folder keeps its images, and Memo's own links are never touched") { t in
        try putImage(t, "imgs/a_n_img1.png"); try putImage(t, "A/near.png"); try putImage(t, "A/pics/p.png"); try putImage(t, "B/near.png")
        try t.put("A/N.md", "![](imgs/a_n_img1.png) ![x|200](near.png) ![[p.png]] ![](pics/p.png) ![](https://a.com/near.png) ![](gone.png)")
        t.w.move(.note("A/N"), into: "B"); try await t.wait("the move") { t.has("B/N.md") }
        t.equal(t.saved("B/N.md"), "![](imgs/a_n_img1.png) ![x|200](A/near.png) ![[p.png]] ![](A/pics/p.png) ![](https://a.com/near.png) ![](gone.png)")
        t.w.rename(.folder("A"), to: "A (old)"); try await t.wait("the rename") { t.has("A (old)") }
        t.equal(t.saved("B/N.md"), "![](imgs/a_n_img1.png) ![x|200](A%20%28old%29/near.png) ![[p.png]] ![](A%20%28old%29/pics/p.png) ![](https://a.com/near.png) ![](gone.png)")
    },
    test("Import", "an image dragged in from another folder of Memos keeps showing in other notes") { t in
        try putImage(t, "attachments/cell.png"); try t.put("Other.md", "![[cell.png]] ![](attachments/cell.png)")
        let editor = try await t.open("Bio/N", "text")
        await t.drop(t.board { $0.writeObjects([t.file("attachments/cell.png") as NSURL]) }, at: editor.web.convert(NSPoint(x: 100, y: 200), to: nil))
        try await t.wait("the links") { t.saved("Other.md").contains("imgs") }
        t.equal(t.saved("Other.md"), "![[imgs/bio_n_img1.png]] ![](imgs/bio_n_img1.png)"); t.expect(t.has("imgs/bio_n_img1.png"), "\(t.library.images)")
    },
    test("Import", "images moved or renamed in Finder keep showing, however the notes write them") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        try putImage(t, "imgs/a.png", width: 40); try putImage(t, "imgs/b.png", width: 50); try putImage(t, "Bio/near.png", width: 60); try putImage(t, "imgs/still.png", width: 70)
        let text = "![x|200](imgs/a.png) ![[a.png|90]] ![[b.png]] ![](near.png \"t\") ![](imgs/still.png)\n\n`![[b.png]]`\n\nend"
        try t.put("Bio/N.md", text); try t.put("Other.md", "nothing here")
        await t.quit(); t.launch(); try await t.wait("the first look") { t.has(".memo/places.json") }
        let past = Date(timeIntervalSinceNow: -86400 * 30)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: t.file("Bio/N.md").path)
        let editor = try await t.open("Bio/N"); await t.blur(editor)
        let before = await shownImages(t, editor)
        try inFinder(t, "imgs/a.png", "Pictures/2026/a.png"); try inFinder(t, "imgs/b.png", "imgs/cell wall.png"); try inFinder(t, "Bio/near.png", "Pictures/near.png")
        try await t.wait("the links") { t.said("The links to them in 1 note were updated.") }
        t.equal(t.saved("Bio/N.md"), "![x|200](Pictures/2026/a.png) ![[a.png|90]] ![[imgs/cell wall.png]] ![](Pictures/near.png \"t\") ![](imgs/still.png)\n\n`![[b.png]]`\n\nend")
        t.expect(abs(t.library.dates("Bio/N")!.modified.timeIntervalSince(past)) < 2, "it isn't an edit by the person")
        t.equal(await t.text(editor), t.saved("Bio/N.md")); t.equal(await shownImages(t, editor), before)
        // And back again.
        try inFinder(t, "Pictures/2026/a.png", "imgs/a.png")
        try await t.wait("the link back") { t.saved("Bio/N.md").hasPrefix("![x|200](imgs/a.png)") }
        t.equal(t.saved("Other.md"), "nothing here"); t.equal(t.library.notes.count, 2)
    },
    test("Import", "images and notes moved in Finder while Memo is closed are found again") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        try putImage(t, "Bio/pics/a.png", width: 40); try putImage(t, "imgs/b.png", width: 50)
        try t.put("Bio/N.md", "![](pics/a.png) ![](../imgs/b.png)"); try t.put("Bio/M.md", "![](./pics/a.png)")
        await t.quit(); t.launch(); try await t.wait("the first look") { t.saved(".memo/places.json").contains("M.md") }
        // Edited since, which doesn't make it another note.
        try t.library.write(t.saved("Bio/N.md") + " more", to: "Bio/N"); await t.pause(300)
        await t.quit()
        try inFinder(t, "Bio/N.md", "Old/Deep/N 1.md", refresh: false); try inFinder(t, "imgs/b.png", "imgs/c.png", refresh: false)
        t.launch()
        try await t.wait("the links") { t.saved("Old/Deep/N 1.md") == "![](Bio/pics/a.png) ![](imgs/c.png) more" }
        // A whole folder: what is written from inside it still leads there and stays as it is.
        try inFinder(t, "Bio", "Biology"); try await t.wait("the folder") { t.saved("Old/Deep/N 1.md").hasPrefix("![](Biology/pics/a.png)") }
        t.equal(t.saved("Biology/M.md"), "![](./pics/a.png)")
    },
    test("Import", "an image that comes back later is found, and a copy or another image is not taken for it") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        try putImage(t, "imgs/a.png", width: 40); try putImage(t, "imgs/b.png", width: 50)
        let text = "![](imgs/a.png) ![](imgs/b.png)"
        try t.put("N.md", text)
        await t.quit(); t.launch(); try await t.wait("the first look") { t.has(".memo/places.json") }
        try FileManager.default.copyItem(at: t.file("imgs/a.png"), to: t.file("copy.png")); t.library.refresh(); await t.pause(500)
        t.equal(t.saved("N.md"), text, "a copy")
        try FileManager.default.moveItem(at: t.file("imgs/b.png"), to: t.folder.appendingPathComponent("b.png")); t.library.refresh(); await t.pause(500)
        try putImage(t, "imgs/new.png", width: 90); await t.pause(500)
        t.equal(t.saved("N.md"), text, "another image")
        await t.quit(); t.launch(); await t.pause(500)
        try FileManager.default.moveItem(at: t.folder.appendingPathComponent("b.png"), to: t.file("b.png")); t.library.refresh()
        try await t.wait("the link") { t.saved("N.md") == "![](imgs/a.png) ![](b.png)" }
        // Files with the same mark are told apart by name, or left alone.
        t.equal(OutsideMoves.pairs(["x/a.png": "1", "x/b.png": "1"], ["y/a.png": "1", "y/b.png": "1"]), ["x/a.png": "y/a.png", "x/b.png": "y/b.png"])
        t.equal(OutsideMoves.pairs(["x/a.png": "1", "x/b.png": "1"], ["y/c.png": "1"]), [:]); t.equal(OutsideMoves.pairs(["a.png": "1"], ["b.png": "2"]), [:])
    },
    test("Import", "links to PDFs and between notes follow moves in Finder") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        for (i, name) in ["Bio/docs/slides.pdf", "Bio/docs/reading.pdf"].enumerated() {
            let page = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100 + 50 * i))
            try FileManager.default.createDirectory(at: t.file(name).deletingLastPathComponent(), withIntermediateDirectories: true)
            try page.dataWithPDF(inside: page.bounds).write(to: t.file(name))
        }
        try t.put("Bio/Cells.md", "# Walls\n\n[Water] [[slides.pdf#page=3]]"); try t.put("Bio/Water.md", "[Cells#Walls]"); await t.pause(20)
        try t.put("Top.md", "[Bio/Cells#Walls] [[Bio/Cells|the cells]] [c](Bio/Cells) [Water] [s](Bio/docs/slides.pdf#page=2) [[Bio/docs/reading.pdf]]\n\n`[Bio/Cells]`")
        await t.quit(); t.launch(); try await t.wait("the first look") { t.saved(".memo/places.json").contains("slides.pdf") }
        let editor = try await t.open("Top")
        t.w.documents.attach("Bio/docs/slides", to: "Top"); t.w.showDocument("Bio/docs/slides"); await t.pause(200)
        try inFinder(t, "Bio/Cells.md", "Chem/Cell parts.md"); try inFinder(t, "Bio/docs/slides.pdf", "Bio/docs/Lecture 1.pdf")
        try await t.wait("the links") { t.saved("Top.md").contains("Cell parts") && t.saved("Top.md").contains("Lecture%201") }
        await idle(t)
        t.equal(t.saved("Top.md"), "[Chem/Cell parts#Walls] [[Chem/Cell parts|the cells]] [c](Chem/Cell%20parts) [Water] [s](Bio/docs/Lecture%201.pdf#page=2) [[Bio/docs/reading.pdf]]\n\n`[Bio/Cells]`")
        t.equal(t.saved("Bio/Water.md"), "[Chem/Cell parts#Walls]"); t.equal(t.saved("Chem/Cell parts.md"), "# Walls\n\n[Water] [[Bio/docs/Lecture 1.pdf#page=3]]")
        t.equal(await t.text(editor), t.saved("Top.md")); t.equal(t.w.shownDocument, "Bio/docs/Lecture 1", "the open PDF stays open")
        // A whole folder, while Memo is closed.
        await t.quit(); try inFinder(t, "Bio", "Biology", refresh: false); t.launch()
        try await t.wait("the folder") { t.saved("Top.md").contains("[[Biology/docs/reading.pdf]]") }
        t.expect(t.saved("Top.md").contains("[Water] [s](Biology/docs/Lecture%201.pdf#page=2)"), t.saved("Top.md")); t.equal(t.library.notes.count, 3)
    },
    test("Import", "what Memo moves itself isn't taken for a move in Finder") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        try putImage(t, "A/near.png", width: 40); try putImage(t, "B/near.png", width: 50); try t.put("A/N.md", "![](near.png)")
        await t.quit(); t.launch(); try await t.wait("the first look") { t.has(".memo/places.json") }
        t.w.move(.note("A/N"), into: "B"); try await t.wait("the move") { t.has("B/N.md") }; await t.pause(500)
        t.equal(t.saved("B/N.md"), "![](A/near.png)")
        t.w.rename(.folder("A"), to: "C"); try await t.wait("the rename") { t.has("C/near.png") }; await t.pause(500)
        t.equal(t.saved("B/N.md"), "![](C/near.png)")
        t.w.fileImages(); try await t.wait("the images") { t.library.looseImages().isEmpty }; await t.pause(500)
        t.expect(t.saved("B/N.md").hasPrefix("![](imgs/near"), t.saved("B/N.md")); t.expect(!t.said("outside Memo."), "\(t.log)")
    },
    test("Import", "dragging a corner sets the width of an ![[image]] too") { t in
        try putImage(t, "cell.png", width: 200)
        let editor = try await t.open("N", "a\n![[cell.png|A cell|150]]\n\nend"); await t.blur(editor); _ = await shownImages(t, editor)
        await t.js(editor, "const g = document.querySelector('.md-image-grip'), x = g.getBoundingClientRect().left; g.dispatchEvent(new MouseEvent('mousedown', {bubbles: true, clientX: x})); window.dispatchEvent(new MouseEvent('mousemove', {clientX: x - 30})); window.dispatchEvent(new MouseEvent('mouseup', {}))")
        try await t.wait("the width") { await t.text(editor) == "a\n![[cell.png|A cell|120]]\n\nend" }
    },
]
#endif
