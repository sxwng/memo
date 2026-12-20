#if MEMO_TESTS
import AppKit
import PDFKit

/// Spec 2 (Images): pasting copies, dragging moves, and files are named after the note.
@MainActor let imageTests: [TestCase] = [
    test("Images", "a pasted picture becomes a file in imgs") { t in
        let editor = try await t.open("Week 1: Cells & DNA!".replacingOccurrences(of: ":", with: ""), "")
        editor.testPaste(t.board { $0.setData(TestApp.imageData(), forType: .png) })
        editor.testPaste(t.board { $0.setData(NSImage(data: TestApp.imageData())!.tiffRepresentation!, forType: .tiff) })
        try await t.wait("both links") { await t.text(editor) == "![](imgs/week_1_cells_dna_img1.png)![](imgs/week_1_cells_dna_img2.png)" }
        t.expect(NSImage(contentsOf: t.file("imgs/week_1_cells_dna_img2.png")) != nil, "the second, a TIFF, should be a readable PNG")
        await t.blur(editor)
        try await t.wait("the pictures to show") { (await t.js(editor, "return [...document.querySelectorAll('img.md-image')].filter((i) => i.naturalWidth > 0).length") as? Int) == 2 }
    },
    test("Images", "a pasted file is copied, a dragged one is moved") { t in
        let editor = try await t.open("N", "Text\n\nEnd\n")
        let copied = try t.image("copy me.png"), moved = try t.image("Screenshot 1.PNG")
        editor.testPaste(t.board { $0.writeObjects([copied as NSURL]) })
        await t.pause(200)
        await t.drop(t.board { $0.writeObjects([moved as NSURL]) }, at: t.middleOfPage)
        t.expect(FileManager.default.fileExists(atPath: copied.path), "the pasted file stays where it was")
        t.expect(!FileManager.default.fileExists(atPath: moved.path), "the dragged file leaves its place")
        t.expect(t.has("imgs/n_img1.png") && t.has("imgs/n_img2.png"), "both filed")
        let text = await t.text(editor)
        t.expect(text.contains("![](imgs/n_img1.png)") && text.contains("\n![](imgs/n_img2.png)\n"), text)
    },
    test("Images", "several at once, other types, and files that aren't images") { t in
        let editor = try await t.open("N", "\n\n")
        let a = try t.image("a.jpg", type: .jpeg), b = try t.image("b.gif", type: .gif), paper = t.folder.appendingPathComponent("paper.pdf")
        try Data("x".utf8).write(to: paper)
        await t.drop(t.board { $0.writeObjects([a as NSURL, b as NSURL, paper as NSURL]) }, at: t.middleOfPage)
        t.expect(t.has("imgs/n_img1.jpg") && t.has("imgs/n_img2.gif"), "images keep their type")
        t.expect(FileManager.default.fileExists(atPath: paper.path), "other files aren't moved")
        t.expect((await t.text(editor)).contains("[\(paper.path)]"), "they are linked")
    },
    test("Images", "names have the note's folders, and similar names share a count") { t in
        let png = TestApp.imageData()
        @MainActor func add(_ note: String) throws -> String { try t.library.addImage(png, type: "png", note: note) }
        t.equal(try add("A/B/Week 1"), "![](imgs/a_b_week_1_img1.png)")
        t.equal(try add("A/D/Week 1"), "![](imgs/a_d_week_1_img1.png)", "the same title elsewhere")
        t.equal(try add("Week 1"), "![](imgs/week_1_img1.png)", "at the top")
        t.equal(try add("A/B/week-1"), "![](imgs/a_b_week_1_img2.png)", "a title that gives the same name")
        for (note, name) in [("Plan", "plan"), ("  Two  Words ", "two_words"), ("C++ (notes)", "c_notes"), ("Été/漢字", "été_漢字"), ("!!!", "note"), ("a_b-c.d", "a_b_c_d")] { t.equal(Library.imageName(for: note), name, note) }
        let long = Library.imageName(for: String(repeating: "Folder/", count: 40) + "Title")
        t.expect(long.count <= 80 && long.hasSuffix("folder_title"), long)
    },
    test("Images", "a number isn't reused while its file or a link to it exists") { t in
        for name in ["f_n_img1.png", "f_n_img7.jpg", "f_n_imgx.png", "f_n_2_img9.png"] { try Data("keep".utf8).write(to: t.file("imgs/\(name)")) }
        let png = TestApp.imageData()
        t.equal(try t.library.addImage(png, type: "png", note: "F/N"), "![](imgs/f_n_img8.png)")
        try t.put("Other.md", "![](imgs/gone.png) ![wide|200](imgs/F_N_img12.png)")
        t.equal(try t.library.addImage(png, type: "png", note: "F/N"), "![](imgs/f_n_img13.png)", "a deleted image that is still linked")
        t.equal(t.saved("imgs/f_n_img1.png"), "keep")
    },
    test("Images", "reorganizing keeps names, and new images never clash with old ones") { t in
        @MainActor func paste(_ editor: EditorController, width: CGFloat) async { editor.testPaste(t.board { $0.setData(TestApp.imageData(width: width), forType: .png) }); await t.pause(250) }
        @MainActor func move(_ from: String, _ folder: String) async throws { t.w.move(.note(from), into: folder); try await t.wait("the move") { t.has(folder + "/" + Ref.note(from).name + ".md") } }
        for folder in ["Bio", "Math"] { _ = try t.library.createFolder(in: "", name: folder) }
        let first = try await t.open("Bio/Week 1", "")
        await paste(first, width: 50)
        try await move("Bio/Week 1", "Math")
        let before = try Data(contentsOf: t.file("imgs/bio_week_1_img1.png"))
        t.equal(await t.text(first), "![](imgs/bio_week_1_img1.png)", "the name stays")

        let second = try await t.open("Bio/Week 1", "") // a new note where the old one was
        await paste(second, width: 90)
        t.equal(await t.text(second), "![](imgs/bio_week_1_img2.png)", "takes another number")
        await paste(first, width: 70)
        t.equal(await t.text(first), "![](imgs/bio_week_1_img1.png)![](imgs/math_week_1_img1.png)", "new images use the new place")
        t.w.rename(.folder("Bio"), to: "Biology")
        try await t.wait("the folder's rename") { t.has("Biology/Week 1.md") }
        t.equal(t.saved("Biology/Week 1.md"), "![](imgs/bio_week_1_img2.png)")
        t.equal(try Data(contentsOf: t.file("imgs/bio_week_1_img1.png")), before, "the first picture is untouched")
        await t.blur(first)
        try await t.wait("both pictures to show") { (await t.js(first, "return [...document.querySelectorAll('img.md-image')].map((i) => i.naturalWidth > 0).join()") as? String) == "true,true" }
    },
    test("Images", "one that is already in imgs is only linked, whatever its name") { t in
        let name = "my pic (1) 100% #2.png"
        try TestApp.imageData().write(to: t.file("imgs/" + name))
        let link = try t.library.addImage(t.file("imgs/" + name), note: "N", move: true)
        t.expect(t.has("imgs/" + name) && !t.has("imgs/n_img1.png"), "not moved or copied")
        let editor = try await t.open("N", link + "\n\nend")
        await t.blur(editor)
        try await t.wait("the picture to show: \(link)", 3) { (await t.js(editor, "return document.querySelector('img.md-image')?.naturalWidth > 0") as? Bool) == true }
    },
    test("Images", "still show after the note moves; a missing one says so") { t in
        try TestApp.imageData().write(to: t.file("imgs/p q.png"))
        let editor = try await t.open("N", "![](imgs/p%20q.png)\n\n![](imgs/gone.png)\n\nend")
        _ = try t.library.createFolder(in: "", name: "F")
        t.w.move(.note("N"), into: "F")
        try await t.wait("the move") { t.has("F/N.md") }
        await t.blur(editor)
        try await t.wait("the message") { await t.count(editor, ".md-image-wrap.missing") == 1 }
        t.equal(await t.js(editor, "return document.querySelector('img.md-image').naturalWidth > 0") as? Bool, true)
    },
    test("Images", "dragging a corner sets the width, kept in the note") { t in
        try TestApp.imageData(width: 200).write(to: t.file("imgs/a.png"))
        let editor = try await t.open("N", "![cell](imgs/a.png)\n\nend")
        await t.blur(editor)
        await t.pause(300)
        await t.js(editor, """
            const g = document.querySelector('.md-image-grip'), at = (type, x) => new MouseEvent(type, {bubbles: true, cancelable: true, clientX: x, clientY: 0});
            g.dispatchEvent(at('mousedown', 500)); window.dispatchEvent(at('mousemove', 440)); window.dispatchEvent(at('mouseup', 440));
            """)
        let text = await t.text(editor)
        t.expect(text.firstMatch(of: /^!\[cell\|\d{2,3}\]\(imgs\/a\.png\)/) != nil, text)
    },
    test("Images", "copied text is pasted as text, even with a picture beside it") { t in
        let editor = try await t.open("N", "")
        await t.js(editor, """
            const d = new DataTransfer(); d.setData('text/plain', 'just words'); d.setData('text/html', '<b>just words</b>');
            v.focus(); v.contentDOM.dispatchEvent(new ClipboardEvent('paste', {clipboardData: d, bubbles: true, cancelable: true}));
            """)
        await t.pause(100)
        t.equal(await t.text(editor), "just words")
    },
]

/// Spec 2 (Export).
@MainActor let exportTests: [TestCase] = [
    test("Export", "a PDF has the note as it is now, with results, in Downloads") { t in
        t.equal(Workspace(library: t.library, settings: t.w.settings, resources: t.w.resources).downloads.path, NSHomeDirectory() + "/Downloads")
        t.w.settings.value.appearance = .dark
        let editor = try await t.open("My Note", "# Top\nSome **bold** $x^2$\n\n| a | b |\n| --- | --- |\n| one | two |\n\n```python\nprint('computed', 6 * 7)\n```\n")
        _ = try await t.runAll(editor)
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: 'unsaved words'}})")
        let url: URL? = await withCheckedContinuation { go in t.w.exportPDF { go.resume(returning: $0) } }
        t.equal(url?.lastPathComponent, "My Note.pdf")
        guard let pdf = url.flatMap(PDFDocument.init(url:)), let text = pdf.string else { throw TestFailure(message: "no PDF") }
        for part in ["My Note", "Created", "Last modified", "Top", "bold", "one", "computed 42", "unsaved words"] { t.expect(text.contains(part), "the PDF should contain “\(part)”") }
        t.expect(!text.contains("**") && !text.contains("```"), "without symbols")
        t.equal(t.saved("My Note.md"), await t.text(editor), "exporting saves first")
        let corner = NSBitmapImageRep(data: pdf.page(at: 0)!.thumbnail(of: NSSize(width: 200, height: 260), for: .mediaBox).tiffRepresentation!)!.colorAt(x: 4, y: 4)!
        t.expect(corner.brightnessComponent > 0.95, "pages are white in dark mode too")
        t.expect(t.said("Saved “My Note.pdf”"), "\(t.log)")
    },
    test("Export", "never replaces a file, and handles empty and long notes") { t in
        try Data("mine".utf8).write(to: t.folder.appendingPathComponent("N.pdf"))
        @MainActor func export() async -> URL? { await withCheckedContinuation { go in t.w.exportPDF { go.resume(returning: $0) } } }
        try await t.open("N", "")
        var url = await export()
        t.equal(url?.lastPathComponent, "N 2.pdf")
        t.equal(PDFDocument(url: url!)?.pageCount, 1)
        t.equal(try String(contentsOf: t.folder.appendingPathComponent("N.pdf"), encoding: .utf8), "mine")
        try await t.open("Été (1) & 100%", (1...400).map { "Line number \($0)" }.joined(separator: "\n"))
        url = await export()
        let pdf = PDFDocument(url: url!)
        t.expect(pdf!.pageCount > 5, "\(pdf!.pageCount) pages")
        t.expect((1...400).allSatisfy { pdf!.string!.contains("Line number \($0)") }, "no line may be lost between pages")
    },
    test("Export", "pictures are in the PDF") { t in
        try TestApp.imageData(width: 300).write(to: t.file("imgs/a.png"))
        try await t.open("N", "![](imgs/a.png)")
        let url: URL? = await withCheckedContinuation { go in t.w.exportPDF { go.resume(returning: $0) } }
        let page = NSBitmapImageRep(data: PDFDocument(url: url!)!.page(at: 0)!.thumbnail(of: NSSize(width: 300, height: 390), for: .mediaBox).tiffRepresentation!)!
        var red = 0
        for x in 0..<page.pixelsWide { for y in 0..<page.pixelsHigh { if let c = page.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent < 0.5 { red += 1 } } }
        t.expect(red > 500, "\(red) red points")
    },
]
#endif
