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
        let url = await t.exportPDF()
        t.equal(url?.lastPathComponent, "My Note.pdf")
        guard let pdf = url.flatMap(PDFDocument.init(url:)), let text = pdf.string else { throw TestFailure(message: "no PDF") }
        for part in ["My Note", "Created", "Last modified", "Top", "bold", "one", "computed 42", "unsaved words"] { t.expect(text.contains(part), "the PDF should contain “\(part)”") }
        t.expect(!text.contains("**") && !text.contains("```"), "without symbols")
        t.equal(t.saved("My Note.md"), await t.text(editor), "exporting saves first")
        let corner = NSBitmapImageRep(data: pdf.page(at: 0)!.thumbnail(of: NSSize(width: 200, height: 260), for: .mediaBox).tiffRepresentation!)!.colorAt(x: 4, y: 4)!
        t.expect(corner.brightnessComponent > 0.95, "pages are white in dark mode too")
        t.expect(t.said("Saved “My Note.pdf”"), "\(t.log)")
    },
    test("Export", "the folder, text size, margins, dates, font and spacing can be chosen") { t in
        try await t.open("N", "# Top\nfirst words\n" + (1...30).map { "line \($0)\n" }.joined())
        /// Where some words are on the first page, from its top left corner, in points.
        @MainActor func place(_ words: String) async throws -> CGRect {
            guard let url = await t.exportPDF(), let pdf = PDFDocument(url: url), let page = pdf.page(at: 0), let found = pdf.findString(words, withOptions: []).first else { throw TestFailure(message: "no “\(words)”") }
            let box = found.bounds(for: page), paper = page.bounds(for: .mediaBox)
            return CGRect(x: box.minX, y: paper.height - box.maxY, width: box.width, height: box.height)
        }
        @MainActor func gap() async throws -> CGFloat { try await place("line 20").minY - place("line 10").minY }
        let normal = try await place("first words"), lines = try await gap()
        t.expect(abs(normal.minX - 54) < 2, "three quarters of an inch: \(normal)")
        for (margins, edge) in [(PDFMargins.narrow, 36.0), (.wide, 72)] {
            t.w.settings.value.pdfMargins = margins
            let words = try await place("first words"), title = try await place("N")
            t.expect(abs(words.minX - edge) < 2, "\(margins): \(words)")
            t.expect(abs(title.minY - edge) < 14, "\(margins) at the top: \(title)")
            t.expect(abs(words.width - normal.width) < 1, "the text itself stays the same size")
        }
        t.w.settings.value.pdfMargins = .normal
        for size in [9, 12, 14] {
            t.w.settings.value.pdfTextSize = size
            guard let url = await t.exportPDF(), let found = PDFDocument(url: url)?.findString("first words", withOptions: []).first?.attributedString,
                  let font = found.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { throw TestFailure(message: "no text") }
            t.expect(abs(font.pointSize - CGFloat(size)) < 0.05, "\(size) is printed as \(font.pointSize)")
        }
        t.w.settings.value.pdfTextSize = 12; t.w.settings.value.lineSpacing = .relaxed; t.w.settings.value.fontSize = 30; t.w.settings.value.pageWidth = .narrow
        t.expect(abs(try await gap() / lines - 1.8 / 1.5) < 0.04, "spacing follows Appearance")
        t.expect(abs(try await place("first words").width - normal.width) < 1, "the size on screen doesn't matter")
        t.w.settings.value.font = .serif
        t.expect(abs(try await place("first words").width - normal.width) > 1, "nor does the font stay")
        t.w.settings.value.pdfDates = false
        let folder = t.folder.appendingPathComponent("School papers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        t.w.settings.value.pdfFolder = folder.path
        let url = await t.exportPDF()
        t.equal(url?.resolvingSymlinksInPath(), folder.appendingPathComponent("N.pdf").resolvingSymlinksInPath())
        let text = url.flatMap(PDFDocument.init(url:))?.string ?? ""
        t.expect(text.contains("first words") && !text.contains("Created") && !text.contains("modified"), "no dates")
        t.expect(t.said("Saved “N.pdf” to School papers."), "\(t.log)")
        try FileManager.default.removeItem(at: folder)
        let fallback = await t.exportPDF()
        t.equal(fallback?.deletingLastPathComponent().lastPathComponent, t.folder.lastPathComponent, "Downloads, when the folder is gone")
        t.expect(t.said("can't be found"), "\(t.log)")
        t.w.settings.value.pdfFolder = "~/Documents"
        t.equal(t.w.pdfFolder?.path, NSHomeDirectory() + "/Documents", "~ is the home folder of whichever Mac this is")
    },
    test("Export", "a tall picture fits on one page, with any margins") { t in
        try TestApp.photo(width: 600, height: 3000).write(to: t.file("imgs/tall.jpg"))
        try await t.open("N", "![](imgs/tall.jpg)\n\nafter")
        for margins in PDFMargins.allCases {
            t.w.settings.value.pdfMargins = margins
            let pdf = (await t.exportPDF()).flatMap(PDFDocument.init(url:))
            t.expect((1...3).contains(pdf?.pageCount ?? 0), "\(margins): \(pdf?.pageCount ?? 0) pages")
            let drawn = (0..<(pdf?.pageCount ?? 0)).filter { page in
                let p = NSBitmapImageRep(data: pdf!.page(at: page)!.thumbnail(of: NSSize(width: 150, height: 195), for: .mediaBox).tiffRepresentation!)!
                // More rows than the title and dates take up.
                return (0..<p.pixelsHigh).filter { y in (0..<p.pixelsWide).filter { p.colorAt(x: $0, y: y)!.brightnessComponent < 0.8 }.count > p.pixelsWide / 8 }.count > p.pixelsHigh / 20
            }
            t.equal(drawn.count, 1, "\(margins): pages with a part of the picture")
        }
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
        let url = await t.exportPDF()
        let page = NSBitmapImageRep(data: PDFDocument(url: url!)!.page(at: 0)!.thumbnail(of: NSSize(width: 300, height: 390), for: .mediaBox).tiffRepresentation!)!
        var red = 0
        for x in 0..<page.pixelsWide { for y in 0..<page.pixelsHigh { if let c = page.colorAt(x: x, y: y), c.redComponent > 0.8, c.greenComponent < 0.5 { red += 1 } } }
        t.expect(red > 500, "\(red) red points")
    },
    test("Export", "large photos are shrunk to what a page can show; the originals stay as they are") { t in
        let photos = try (1...12).map { i in
            let file = t.file("imgs/p\(i).jpg")
            try TestApp.photo(width: 4000, height: 3000, seed: i).write(to: file)
            return (file, try Data(contentsOf: file))
        }
        try await t.open("N", (1...12).map { "![](imgs/p\($0).jpg)\n" }.joined(separator: "\n") + "\n![|150](imgs/p1.jpg)\n\n![](imgs/gone.png)\n\nlast words")
        let url = await t.exportPDF()
        let pdf = PDFDocument(url: url!)!, size = try Data(contentsOf: url!).count, original = photos.map(\.1.count).reduce(0, +)
        t.expect(size < original, "the PDF has \(size) bytes, the photos \(original)")
        t.expect(pdf.string!.contains("last words"), "what follows the photos")
        let shown = (0..<pdf.pageCount).map { page in
            let p = NSBitmapImageRep(data: pdf.page(at: page)!.thumbnail(of: NSSize(width: 150, height: 195), for: .mediaBox).tiffRepresentation!)!
            return (0..<p.pixelsHigh).filter { y in (0..<p.pixelsWide).filter { p.colorAt(x: $0, y: y)!.brightnessComponent < 0.9 }.count > p.pixelsWide / 2 }.count * 195 / p.pixelsHigh
        }.reduce(0, +)
        t.expect(shown > 12 * 80, "every photo is drawn, not blank: \(shown) rows") // each is 378 of 792 points high: 93 rows
        t.expect(photos.allSatisfy { (try? Data(contentsOf: $0.0)) == $0.1 }, "the photos in imgs may not change")
    },
    test("Export", "which pictures are shrunk, and how") { t in
        func size(_ data: Data?) -> [Int] { data.flatMap(NSBitmapImageRep.init(data:)).map { [$0.pixelsWide, $0.pixelsHigh] } ?? [] }
        let wide = PrintPicture.smaller(try TestApp.photo(width: 4000, height: 3000))
        t.equal(size(wide?.data), [2000, 1500]); t.equal(wide?.type, "image/jpeg")
        t.equal(size(PrintPicture.smaller(try TestApp.photo(width: 3000, height: 9000))?.data), [2000, 6000], "a long picture is measured by its width")
        t.equal(size(PrintPicture.smaller(try TestApp.photo(width: 4000, height: 3000, orientation: 6))?.data), [2000, 2667], "a photo lying on its side is turned")
        t.expect(PrintPicture.smaller(try TestApp.photo(width: 3000, height: 1500, orientation: 6)) == nil, "this one is 1500 wide once turned")
        t.expect(PrintPicture.smaller(try TestApp.photo(width: 2000, height: 1500)) == nil, "small enough already")
        let heic = PrintPicture.smaller(try TestApp.photo(width: 800, height: 600, type: "public.heic"))
        t.equal(size(heic?.data), [800, 600], "an iPhone photo only changes its format"); t.equal(heic?.type, "image/jpeg")
        let screenshot = PrintPicture.smaller(try TestApp.photo(width: 3000, height: 1500, type: "public.png"))
        t.equal(size(screenshot?.data), [2000, 1000]); t.equal(screenshot?.type, "image/png", "stays exact")
        let clear = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let small = PrintPicture.smaller(clear.representation(using: .png, properties: [:])!).flatMap { NSBitmapImageRep(data: $0.data) }
        t.equal(small?.pixelsWide, 2000); t.equal(small?.colorAt(x: 5, y: 5)?.alphaComponent, 0, "see-through stays see-through")
        let moving = NSMutableData(), gif = CGImageDestinationCreateWithData(moving, "com.compuserve.gif" as CFString, 2, nil)!
        for _ in 1...2 { CGImageDestinationAddImage(gif, clear.cgImage!, nil) }
        CGImageDestinationFinalize(gif)
        for (what, data) in [("a moving picture", moving as Data), ("SVG", Data("<svg xmlns='http://www.w3.org/2000/svg' width='9000' height='9'/>".utf8)), ("a broken file", Data("not a picture".utf8)), ("an empty file", Data())] {
            t.expect(PrintPicture.smaller(data) == nil, "\(what) is used as it is")
        }
    },
]

extension TestApp {
    /// A picture with fine detail all over, as a photo has.
    static func photo(width: Int, height: Int, seed: Int = 1, orientation: Int = 1, type: String = "public.jpeg") throws -> Data {
        var n = UInt32(truncatingIfNeeded: seed) &* 2_654_435_761 | 1
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            n ^= n << 13; n ^= n >> 17; n ^= n << 5
            pixels[i] = UInt8(60 + n % 40); pixels[i + 1] = UInt8(90 + (n >> 8) % 40); pixels[i + 2] = UInt8(130 + (n >> 16) % 40)
        }
        let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { throw TestFailure(message: "can't make \(type)") }
        CGImageDestinationAddImage(file, image, [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(file)
        return data as Data
    }
}
#endif
