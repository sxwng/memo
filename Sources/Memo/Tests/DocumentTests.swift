#if MEMO_TESTS
import AppKit
import PDFKit

/// A made-up PDF: a title and some lines for each page. As a picture, its pages have no text in them, like a scan.
@MainActor private func pdf(_ pages: [(title: String, lines: [String])], picture: Bool = false, size: CGSize = CGSize(width: 720, height: 405)) -> Data {
    let data = NSMutableData()
    var box = CGRect(origin: .zero, size: size)
    let canvas = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    func draw(_ page: (title: String, lines: [String])) {
        func write(_ text: String, _ size: CGFloat, _ y: CGFloat) { NSAttributedString(string: text, attributes: [.font: NSFont(name: "Helvetica", size: size)!, .foregroundColor: NSColor.black]).draw(at: NSPoint(x: 40, y: box.height - y)) }
        write(page.title, 26, 60)
        for (i, line) in page.lines.enumerated() { write(line, 14, 110 + CGFloat(i) * 24) }
    }
    for page in pages {
        canvas.beginPDFPage(nil)
        if picture {
            let image = NSImage(size: NSSize(width: size.width * 2, height: size.height * 2), flipped: false) { _ in
                NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 5000, height: 5000).fill()
                NSGraphicsContext.current!.cgContext.scaleBy(x: 2, y: 2); draw(page); return true
            }
            canvas.draw(image.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: box)
        } else {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
            draw(page)
            NSGraphicsContext.restoreGraphicsState()
        }
        canvas.endPDFPage()
    }
    canvas.closePDF()
    return data as Data
}
/// Like many PDFs made with LaTeX: each word is put in its place, with a narrow gap and no space between them.
@MainActor private func tightPDF(_ pages: [(title: String, lines: [String])], gap: CGFloat) -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let canvas = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
    for page in pages {
        canvas.beginPDFPage(nil)
        for (i, line) in ([page.title] + page.lines).enumerated() {
            let size: CGFloat = i == 0 ? 20 : 14
            var x: CGFloat = 50
            for word in line.split(separator: " ") {
                let drawn = CTLineCreateWithAttributedString(NSAttributedString(string: String(word), attributes: [.font: NSFont(name: "Times New Roman", size: size)!]))
                canvas.textPosition = CGPoint(x: x, y: 720 - CGFloat(i) * 26)
                CTLineDraw(drawn, canvas)
                x += CTLineGetTypographicBounds(drawn, nil, nil, nil) + gap * size
            }
        }
        canvas.endPDFPage()
    }
    canvas.closePDF()
    return data as Data
}
private let cells: [(title: String, lines: [String])] = [
    ("Cell Biology", ["Week one", "Bring a pencil"]),
    ("Cell Membranes", ["A membrane is a double layer of lipids", "Proteins let some molecules through"]),
    ("Osmosis and Diffusion", ["Water moves through a membrane", "Particles spread from high to low concentration"]),
    ("Osmosis and Diffusion", ["A cell swells in pure water"]),
    ("Mitochondria", ["They make ATP from sugar and oxygen", "Folded inner membrane"]),
    ("Photosynthesis", ["Chloroplasts turn light into sugar", "Light reactions and the Calvin cycle"]),
]
private let cellNote = "Intro words\n\n# Membranes of the cell\nlipids in a double layer\n\n## Osmosis\nwater moves\n\n## Lunch plans\npizza\n\n# Photosynthesis\nlight and sugar\n"

extension TestApp {
    fileprivate func putPDF(_ path: String, _ pages: [(title: String, lines: [String])], picture: Bool = false, size: CGSize = CGSize(width: 720, height: 405)) throws {
        try FileManager.default.createDirectory(at: file(path).deletingLastPathComponent(), withIntermediateDirectories: true)
        try pdf(pages, picture: picture, size: size).write(to: file(path))
        library.refresh()
    }
    /// The headings that have an icon, with what a screen reader says about it.
    fileprivate func icons(_ editor: EditorController) async -> [String] {
        await js(editor, "return [...document.querySelectorAll('.md-pages')].map((e) => e.closest('.cm-line').textContent.replace('…', '').trim() + ' → ' + e.getAttribute('aria-label').slice(3))") as? [String] ?? []
    }
    fileprivate var viewer: PDFView? {
        func find(_ view: NSView) -> PDFView? { view as? PDFView ?? view.subviews.lazy.compactMap(find).first }
        return find(window.contentView!)
    }
    /// The number of the page at the top of the viewer, counted from 1.
    fileprivate var pageShown: Int { viewer.flatMap { view in view.page(for: NSPoint(x: view.bounds.midX, y: view.isFlipped ? 30 : view.bounds.height - 30), nearest: true).flatMap { view.document?.index(for: $0) } }.map { $0 + 1 } ?? 0 }
    /// Whether all of a page is in view.
    fileprivate func shows(_ page: Int) -> Bool {
        guard let view = viewer, let page = view.document?.page(at: page - 1) else { return false }
        return view.bounds.insetBy(dx: -2, dy: -2).contains(view.convert(page.bounds(for: .cropBox), from: page))
    }
    fileprivate func linked(_ editor: EditorController, _ count: Int, line: Int = #line) async throws { try await wait("\(count) linked headings", line: line) { await self.count(editor, ".md-pages") == count } }
}

@MainActor private func places(_ pages: [(title: String, lines: [String])], _ note: String, belongs: Bool = false) -> [Int] {
    let text = DocumentText(pages: pages.enumerated().map { i, page in
        DocumentPage(label: "\(i + 1)", lines: [DocumentLine(text: page.title, y: 0.1, height: 0.05, size: 26)] + page.lines.enumerated().map { DocumentLine(text: $1, y: 0.2 + 0.05 * Double($0), height: 0.03, size: 14) })
    })
    return DocumentIndex(text).places(of: NoteSection.all(in: note), belongs: belongs).map { $0.map { $0.first + 1 } ?? 0 }
}

@MainActor let documentTests: [TestCase] = [
    // MARK: finding headings
    test("Documents", "words set close together are read as words") { t in
        let extremes: [(title: String, lines: [String])] = [
            ("Global extrema", ["The function attains a global maximum on the domain", "Theorem (existence of global extrema)", "Every continuous function on a closed and bounded domain attains both", "The set is closed if it contains all its boundary points"]),
            ("Exercise", ["Sketch the subsets of the plane below and select the correct attributes", "Closed and bounded or neither closed nor bounded"]),
            ("Extreme values", ["If the domain is closed and bounded then the global extrema occur either at", "critical points or on the boundary of the domain", "Find the maximum and minimum values"]),
            ("Lagrange multipliers", ["The gradients are parallel at a local extremum on the constraint curve"]),
        ]
        let note = "# Global Extrema\n## Existence of Global Extrema\nclosed and bounded\n## Finding Global Extrema\ncritical points inside, or the boundary\n# Lagrange Multipliers\nparallel gradients\n"
        var glued = 0
        for gap in [0.12, 0.16, 0.2, 0.25, 0.3] {
            let file = t.folder.appendingPathComponent("tight \(gap).pdf")
            try tightPDF(extremes, gap: gap).write(to: file)
            if PDFDocument(url: file)!.page(at: 0)!.string!.contains("Globalextrema") { glued += 1 }
            guard let text = try DocumentReader.read(file) else { t.expect(false, "it can be read"); continue }
            let found = DocumentIndex(text).places(of: NoteSection.all(in: note), belongs: true).map { $0.map { $0.first + 1 } ?? 0 }
            // LaTeX goes down to about 0.22. Much closer than that, headings may be missed but not put on a wrong page.
            if gap < 0.15 { t.expect(zip(found, [1, 1, 3, 4]).allSatisfy { $0 == 0 || $0 == $1 }, "with gaps of \(gap): \(found)") } else { t.equal(found, [1, 1, 3, 4], "with gaps of \(gap)") }
            if gap >= 0.2 { t.equal(text.pages.map { $0.lines.map(\.text) }, extremes.map { [$0.title] + $0.lines }, "every space, with gaps of \(gap)") }
        }
        t.expect(glued > 0, "macOS does lose spaces in one of these, or this tests nothing")
        // One that is set as usual is read as macOS reads it, long words and all.
        let long = ["Donaudampfschifffahrtsgesellschaft und Kraftfahrzeughaftpflichtversicherung", "Rindfleischetikettierung mit Geschwindigkeitsbegrenzung"]
        let file = t.folder.appendingPathComponent("long.pdf")
        try pdf([("Bundesverfassungsgericht", long)]).write(to: file)
        t.equal(try DocumentReader.read(file)?.pages.first?.lines.map(\.text), ["Bundesverfassungsgericht"] + long)
    },
    test("Documents", "a title goes to the heading that says the same, and drawings aren't words") { t in
        let pages: [(title: String, lines: [String])] = [("Limits (2.1)", ["A limit is a value"]), ("Exercise", ["Some limits don't exist, such as at a jump", "Compute the one-sided limits first"])]
        t.equal(places(pages, "# Limits\n## Computing One-Sided Limits\n", belongs: true), [1, 2])
        t.equal(NoteSection.all(in: "# A\nred\n```graph\ny=x #purple\n```\n~~~ diagram\nn1: i {blue}\n~~~\n```python\nloop\n```\n$$\\begin{vmatrix} a \\end{vmatrix}$$").map(\.body), ["red loop a"])
    },
    test("Documents", "typing errors, and lost or extra spaces, are seen through on both sides") { t in
        for (note, title) in [("Osmosis and Diffusoin", "Osmosis and Diffusion"), ("Photosynthesis", "Photosynthsis"), ("Mitochondira", "Mitochondria"), // a slip on one side
                              ("Photosynthesis", "P H O T O S Y N T H E S I S"), ("Market Equilibrium", "M A R K E T   E Q U I L I B R I U M"),
                              ("Market Equilibrium", "MarketEquilibrium"), ("MarketEquilibrium", "Market Equilibrium"), ("Market Equilibrium", "Mar ket Equili brium"), ("Photo synthesis", "Photosynthesis"),
                              ("Normal Distr.", "Normal Distribution"), ("Normal Distribution", "Normal distr.")] {
            t.equal(places([("Welcome", ["Bring a pencil"]), (title, ["Something else"]), ("Homework", ["Due on Friday"])], "# \(note)", belongs: true), [2], "\(note) in \(title)")
        }
        // Words that differ by as little, but are words of their own.
        for (note, title) in [("Absorption", "Adsorption"), ("Mitosis", "Meiosis"), ("Endothermic Reactions", "Exothermic Processes"), ("Macroeconomics", "Microeconomics"), ("Alkanes", "Alkenes"), ("Action", "Reaction")] {
            t.equal(places([("Welcome", ["Bring a pencil"]), (title, ["Something else"])], "# \(note)", belongs: true), [0], "\(note) isn't \(title)")
        }
        t.equal(Tidy.words("the domain of theglobal extrema, in hibitors and x y z"), ["the", "domain", "of", "the", "global", "extrema", "inhibitors", "and"])
        t.equal(Tidy.words("Let us go to the red barn at 5.7 am"), ["let", "us", "go", "to", "the", "red", "barn", "at", "5.7", "am"], "nothing is joined that is right")
        // A word that goes on in the next line.
        t.equal(places([("Welcome", ["Bring a pencil"]), ("Exercise", ["All about photosyn-", "thesis in plants"])], "# Photosynthesis in Plants", belongs: true), [2])
        // Slides without larger type have their title in the first line.
        let plain = DocumentText(pages: ["Welcome", "Mitochondria", "Osmosis"].map { DocumentPage(label: "", lines: [DocumentLine(text: $0, y: 0.1, height: 0.03, size: 12), DocumentLine(text: "Some words about it that go on for a while.", y: 0.2, height: 0.03, size: 12)]) })
        t.equal(DocumentIndex(plain).places(of: NoteSection.all(in: "# Osmosis\n# Mitochondria"), belongs: true).map { $0?.first }, [2, 1])
    },
    test("Documents", "covers are passed over, and headings in one's own words go by their text") { t in
        let slides: [(title: String, lines: [String])] = [
            ("Plate Boundaries, Earthquakes, Volcanoes", ["Geology: Lecture 5", "October 8, 2025", "Next: Rivers"]),
            ("Divergent boundaries", ["Plates move apart and magma fills the gap", "Ridges in the middle of oceans"]),
            ("Where earthquakes begin", ["The focus is the point of rupture", "The epicenter is directly above on the surface"]),
            ("Shield and composite volcanoes", ["Runny basalt builds gentle slopes", "Sticky lava traps gas and explodes"]),
            ("Living nearby", ["Building codes and warning sirens", "Evacuation routes for ash and mudflows"]),
        ]
        let note = "# Plate Boundaries\ndivergent\n# Earthquakes\nthe focus, and the epicenter above\n# Types of volcanoes\nshield and composite\n# Safety\nbuilding codes, sirens, evacuation routes for ash\n# Shopping\nmilk, eggs, bread and apples\n"
        t.equal(places(slides, note, belongs: true), [2, 3, 4, 5, 0])
        t.equal(places(slides, note)[3...], [0, 0], "by the text alone only in the note's own document")
        t.equal(places([("Partition", ["x"]), ("Decomposition of signals", ["x"])], "# Decomposing signals", belongs: true), [2])
    },
    test("Documents", "headings are found by their words, not by words that only look alike") { t in
        t.equal(places(cells, cellNote), [2, 3, 0, 6])
        t.equal(places([("Meiosis", ["Four cells"]), ("Mitosis", ["Two cells"])], "# Mitosis\n# Meiosis"), [2, 1])
        t.equal(places([("Meiosis", ["Four cells"]), ("Anode", ["Oxidation"])], "# Mitosis\n# Cathode"), [0, 0])
        t.equal(places([("Electric fields", ["Charge"]), ("Conclusion", ["The end"])], "# Electron shells\n# Conclusion"), [0, 0], "general headings only count in the note's own document")
        t.equal(places([("Electric fields", ["Charge"]), ("Conclusion", ["The end"])], "# Conclusion", belongs: true), [2])
        t.equal(places([("Integrals in spherical coordinates", ["rho"]), ("Cylindrical shells", ["r"])], "# Spherical integration\n# Cylinders"), [1, 2], "words with one root")
        t.equal(places([("Été à Paris", ["ville"]), ("Hiver", ["neige"])], "# L'ete a paris"), [1], "accents don't matter")
    },
    test("Documents", "one heading out of many is taken for chance, unless the document is the note's") { t in
        let note = "# Osmosis\n# Tax law\n# Contracts\n# Courts"
        t.equal(places(cells, note), [0, 0, 0, 0])
        t.equal(places(cells, note, belongs: true), [3, 0, 0, 0])
        t.equal(places(cells, "# Osmosis\n# Tax law"), [3, 0])
        t.equal(places([], "# Osmosis"), [0]); t.equal(places(cells, ""), []); t.equal(places([("", [])], "# Osmosis\n# $x$"), [0, 0])
    },
    test("Documents", "numbered problems and figures are found by their number") { t in
        let set = [("Homework 3", ["1. Find the slope of the line", "2) Is it steep?", "See Figure 2.1"]), ("More", ["Problem 3. Draw it", "Figure 2.1: a line", "12. Prove it", "Read 22-7, 22-11 and 122-70"])]
        t.equal(places(set, "# Problem 1\n# Problem 2\n# Problem 3\n# Q12\n# Problem 4\n# Figure 2.1\n# Problem 31", belongs: true), [1, 1, 2, 2, 0, 2, 0])
        t.equal(places(set, "# Problem 1\n# Problem 2"), [0, 0], "every homework has a problem 1")
        t.equal(places(set, "# 22-7\n# 22-11 decay\n# 22-70"), [2, 2, 0]); t.equal(places(set, "# 22-7"), [0], "alone it may be a date")
    },
    test("Documents", "a note's headings are read as the page reads them") { t in
        let note = "```python\n# not one\n```\n# **Cell** ==🟢walls== #\n~~~\n# nor this\n~~~\n#tag\n# \n## See [Other](https://x.com/a) $\\alpha$\nbody `x`\n# Same\n# Same"
        let sections = NoteSection.all(in: note)
        t.equal(sections.map(\.heading), ["**Cell** ==🟢walls==", "See [Other](https://x.com/a) $\\alpha$", "Same", "Same"])
        t.equal(sections.map(\.heading), NoteScan(note).headings)
        t.equal(sections.map(\.nth), [0, 0, 0, 1]); t.equal(sections[0].words, "Cell walls"); t.equal(sections[1].words, "See Other"); t.equal(sections[1].body, "body x")
        let editor = try await t.open("N", note)
        t.equal(await t.js(editor, "memo.setLinked(list); return document.querySelectorAll('.md-pages').length", ["list": sections.map { ["heading": $0.heading, "nth": $0.nth, "documents": [["path": "A", "name": "A", "page": 0, "pages": "p. 1"]]] }]) as? Int, 4, "the page finds each of them")
    },
    test("Documents", "names say which lecture a document is for") { t in
        func agree(_ a: String, _ b: String) -> Bool? { SeriesNumbers(a).agrees(with: SeriesNumbers(b)) }
        t.equal(agree("Lecture 24", "MATH 1010 Lec24 slides"), true); t.equal(agree("Lecture 24", "lec_31"), false); t.equal(agree("Lecture 3", "Lectures 2-4"), true)
        t.equal(agree("HW 12", "Problem Set 12"), true); t.equal(agree("hw 1", "Homework 01"), true); t.equal(agree("Week 2", "Lecture 5"), nil); t.equal(agree("MATH 1010", "MATH 2020"), nil); t.equal(agree("Limits", "Lecture 1"), nil)
        t.equal(agree("Lecture 5 Class 2024", "Lecture 5"), true)
    },

    // MARK: which documents
    test("Documents", "a PDF links to the notes in its folder and the folders inside, and to no others") { t in
        try t.putPDF("Bio/Slides.pdf", cells)
        try t.put("Bio/Deep/Inside.md", cellNote); try t.put("Bio/Beside.md", cellNote); try t.put("Art/Outside.md", cellNote); try t.put("Top.md", cellNote); try t.put("Bio 2/Alike.md", cellNote)
        for path in ["Bio/Beside", "Bio/Deep/Inside"] {
            let editor = try await t.open(path)
            try await t.linked(editor, 3)
            t.equal(await t.icons(editor), ["Membranes of the cell → Slides, p. 2", "Osmosis → Slides, p. 3–4", "Photosynthesis → Slides, p. 6"], path)
        }
        for path in ["Art/Outside", "Top", "Bio 2/Alike"] {
            let editor = try await t.open(path)
            await t.pause(500)
            t.equal(await t.icons(editor), [], path); t.expect(!t.w.documents.has(path), path)
        }
        t.equal(t.saved("Bio/Beside.md"), cellNote, "nothing is written in the note")
        // Moving either changes what belongs together.
        t.w.move(.note("Art/Outside"), into: "Bio")
        try await t.wait("the move") { t.has("Bio/Outside.md") }
        let moved = try await t.open("Bio/Outside")
        try await t.linked(moved, 3)
        t.w.move(.document("Bio/Slides"), into: "Art")
        try await t.linked(moved, 0)
        t.expect(t.has("Art/Slides.pdf") && !t.has("Bio/Slides.pdf"), "the PDF moved")
    },
    test("Documents", "a subject's docs folder counts as the subject") { t in
        try t.putPDF("Bio/docs/Slides.pdf", cells); try t.put("Bio/N.md", cellNote); try t.put("Bio/Week 1/Deep.md", cellNote); try t.put("Art/N.md", cellNote)
        for path in ["Bio/N", "Bio/Week 1/Deep"] { let editor = try await t.open(path); try await t.linked(editor, 3) }
        let other = try await t.open("Art/N"); await t.pause(400)
        t.equal(await t.icons(other), []); t.expect(!t.w.documents.has("Art/N"), "another subject")
        t.w.selection = .document("Bio/docs/Slides"); t.w.perform(.newNote)
        t.equal(t.w.active?.path, "Bio/Untitled", "notes go beside docs, not in it")
        t.w.newNote(in: "Bio/docs"); t.equal(t.w.active?.path, "Bio/docs/Untitled", "unless that is asked for")
    },
    test("Documents", "PDFs are kept in the docs folder of their subject") { t in
        for path in ["Math/Week 3/A", "Math/Notes/Week 4/B", "Fall 2026/Bio/C", "Fall 2026/Bio/Lectures/D", "Chem/Labs/E", "Top"] { try t.put(path + ".md", "x") }
        let home = { t.library.documentHome(for: $0) }
        t.equal(["Math", "Math/Week 3", "Math/Notes/Week 4", "Fall 2026/Bio", "Fall 2026/Bio/Lectures", "Chem/Labs", "", "Math/docs"].map(home), ["Math/docs", "Math/docs", "Math/docs", "Fall 2026/Bio/docs", "Fall 2026/Bio/docs", "Chem/docs", "docs", "Math/docs"])
        // Someone's own choice comes first, however it is written.
        try t.put("Math/Week 3/Docs/x.md", "x"); try t.put("Chem/docs/x.md", "x"); try t.put("Chem/Kinetics/F.md", "x")
        t.equal(home("Math/Week 3"), "Math/Week 3/Docs"); t.equal(home("Chem/Kinetics"), "Chem/docs"); t.equal(home("Fall 2026/Bio"), "Fall 2026/Bio/docs")
        // One that is kept elsewhere in the subject stays there, and isn't copied.
        try t.putPDF("Chem/Slides.pdf", cells)
        try FileManager.default.copyItem(at: t.file("Chem/Slides.pdf"), to: t.folder.appendingPathComponent("Slides.pdf"))
        try await t.open("Chem/Kinetics/F")
        t.w.addDocuments([t.folder.appendingPathComponent("Slides.pdf")], to: "Chem/Kinetics", for: "Chem/Kinetics/F")
        t.equal(t.library.documents, ["Chem/Slides"]); t.equal(t.w.shownDocument, "Chem/Slides")
    },
    test("Documents", "PDFs put beside notes in Finder are filed in docs, and Undo takes that back") { t in
        let wait = Filing.wait; Filing.wait = 0.25; defer { Filing.wait = wait }
        try t.put("Math/N.md", cellNote)
        let editor = try await t.open("Math/N")
        for name in ["lec1", "lec2"] { try pdf(cells + [(name, ["x"])]).write(to: t.file("Math/\(name).pdf")) } // nobody tells Memo
        try await t.wait("both to be filed") { t.library.documents == ["Math/docs/lec1", "Math/docs/lec2"] }
        t.expect(t.has("Math/docs/lec1.pdf") && !t.has("Math/lec1.pdf"), "they are moved"); t.expect(t.said("2 PDFs were filed in Math › docs."), "it says so")
        try await t.linked(editor, 3)
        t.w.showDocument("Math/docs/lec1", page: 2); await t.pause(200)
        t.w.notice?.action?.run()
        t.equal(t.library.documents, ["Math/lec1", "Math/lec2"]); t.equal(t.w.shownDocument, "Math/lec1", "the open one is still open"); t.expect(!t.has("Math/docs"), "and no empty folder is left")
        await t.pause(900); t.equal(t.library.documents, ["Math/lec1", "Math/lec2"], "they stay")
        // By hand, for those that were left.
        let folder = t.library.item(.folder("Math"))!
        t.equal(Workspace.unfiled(in: folder), [.document("Math/lec1"), .document("Math/lec2")])
        t.w.fileDocuments([.document("Math/lec1")]); t.equal(t.library.documents, ["Math/docs/lec1", "Math/lec2"]); t.equal(t.w.shownDocument, "Math/docs/lec1")
        // Another PDF of the same name doesn't replace the one there.
        try pdf([("Another", ["one"])]).write(to: t.file("Math/lec1.pdf"))
        try await t.wait("the other one") { t.library.documents == ["Math/docs/lec1", "Math/docs/lec1 2", "Math/lec2"] }
        t.equal(PDFDocument(url: t.file("Math/docs/lec1.pdf"))?.pageCount, 7)
        await t.quit(); t.launch(); await t.pause(900)
        t.expect(t.has("Math/lec2.pdf"), "after a relaunch it stays too")
        try pdf(cells).write(to: t.file("Math/late.pdf")); await t.quit(); t.launch()
        try await t.wait("one that came while Memo was closed") { t.has("Math/docs/late.pdf") }
    },
    test("Documents", "PDFs are only filed when that is surely wanted") { t in
        let wait = Filing.wait; Filing.wait = 0.25; defer { Filing.wait = wait }
        // There before Memo filed any.
        await t.quit()
        try? FileManager.default.removeItem(at: t.root.appendingPathComponent(".memo/documents.json"))
        try FileManager.default.createDirectory(at: t.file("Old"), withIntermediateDirectories: true)
        try pdf(cells).write(to: t.file("Old/before.pdf")); try Data("x".utf8).write(to: t.file("Old/N.md"))
        t.launch()
        // A folder without notes may be for PDFs, until it has one.
        try pdf(cells).write(to: { try FileManager.default.createDirectory(at: t.file("Papers"), withIntermediateDirectories: true); return t.file("Papers/a.pdf") }())
        // Still being copied: it grows for a while.
        try t.put("Math/N.md", "x")
        let whole = pdf(cells), growing = t.file("Math/big.pdf")
        try whole.prefix(500).write(to: growing)
        let handle = try FileHandle(forWritingTo: growing); try handle.seekToEnd()
        for part in 0..<8 { await t.pause(120); try handle.write(contentsOf: whole.dropFirst(500 + part * 200).prefix(200)); if part < 7 { t.expect(t.has("Math/big.pdf"), "not moved while it grows (\(part))") } }
        try handle.write(contentsOf: whole.dropFirst(500 + 8 * 200)); try handle.close()
        try await t.wait("the copy to be done and filed") { t.has("Math/docs/big.pdf") }
        t.equal(try Data(contentsOf: t.file("Math/docs/big.pdf")), whole, "all of it")
        t.expect(t.has("Papers/a.pdf"), "left in its folder"); t.expect(t.has("Old/before.pdf"), "left as it was")
        try t.put("Papers/Thoughts.md", "x")
        try await t.wait("it to be filed once there are notes") { t.has("Papers/docs/a.pdf") }
        // Moved out of docs, in Memo or in Finder: that is someone's wish.
        t.w.move(.document("Papers/docs/a"), into: "Papers"); try FileManager.default.moveItem(at: t.file("Math/docs/big.pdf"), to: t.file("Math/big.pdf"))
        await t.pause(1500)
        t.expect(t.has("Papers/a.pdf") && t.has("Math/big.pdf"), "they stay: \(t.library.documents)")
        // Made by a note's code, which may read it again.
        let editor = try await t.open("Math/N", "```python\nopen('plot.pdf', 'wb').write(b'%PDF')\n```")
        _ = try await t.runAll(editor); await t.pause(1000)
        t.expect(t.has("Math/plot.pdf"), "left for the code")
    },
    test("Documents", "in one folder, a lecture's notes go with that lecture's slides") { t in
        try t.putPDF("Bio/Lecture 1 slides.pdf", cells); try t.putPDF("Bio/lec2.pdf", cells); try t.putPDF("Bio/Textbook.pdf", [("Preface", ["Hello"])] + cells)
        let editor = try await t.open("Bio/Lecture 2", cellNote)
        try await t.wait("both documents") { editor.linked.first?.links.count == 2 }
        t.equal(editor.linked.map { $0.links.map(\.document) }, Array(repeating: ["Bio/lec2", "Bio/Textbook"], count: 3), "its own first, never the other lecture's")
        // Putting the other one on the note says it belongs there after all.
        t.w.addDocuments([t.file("Bio/Lecture 1 slides.pdf")], to: "Bio", for: "Bio/Lecture 2")
        try await t.wait("the one put there") { editor.linked.first?.links.count == 3 }
        t.equal(t.w.shownDocument, "Bio/Lecture 1 slides", "and opens beside it"); t.equal(t.library.documents.count, 3, "it is not copied again")
    },
    test("Documents", "a scan is read on this Mac, and only once", alone: true) { t in // the Mac may first need half a minute to get ready for a new app
        try t.putPDF("Scan.pdf", cells, picture: true)
        let editor = try await t.open("N", cellNote)
        try await t.wait("the pages to be read", 120) { await t.count(editor, ".md-pages") == 3 }
        t.equal(await t.icons(editor), ["Membranes of the cell → Scan, p. 2", "Osmosis → Scan, p. 3–4", "Photosynthesis → Scan, p. 6"])
        let began = Date(), again = try DocumentReader.read(t.file("Scan.pdf"))
        t.expect(again?.pages.allSatisfy(\.recognized) == true && Date().timeIntervalSince(began) < 0.5, "what was read is kept")
    },

    // MARK: the icon
    test("Documents", "the icon opens its page beside the note, and its card shows it") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", cellNote)
        try await t.linked(editor, 3)
        await t.js(editor, """
            const e = document.querySelectorAll('.md-pages')[2], r = e.getBoundingClientRect();
            for (const n of [0, 1]) document.dispatchEvent(new MouseEvent("mousemove", {screenX: 5 + n, screenY: 5, bubbles: true}));
            e.dispatchEvent(new MouseEvent("mouseover", {clientX: r.left + 4, clientY: r.top + 4, bubbles: true}));
            """)
        try await t.wait("the picture of the page") { await t.js(editor, "return document.querySelector('.page-picture')?.naturalWidth ?? 0") as? Int == 600 }
        t.equal(await t.js(editor, "return [...document.querySelectorAll('.page-name')].map((e) => [...e.children].map((c) => c.textContent).join(' '))") as? [String], ["Slides p. 6"])
        await t.pause(400)
        if let page = await t.pagePicture(editor) { t.save(page, "documents-card") }
        await t.click(editor, "document.querySelectorAll('.md-pages')[2]")
        try await t.wait("the page") { t.w.shownDocument == "Slides" && t.shows(6) }
        t.equal(await t.count(editor, "#card"), 0)
        await t.click(editor, "document.querySelectorAll('.md-pages')[0]")
        try await t.wait("another page") { t.pageShown == 2 }
        t.viewer?.go(to: t.viewer!.document!.page(at: 4)!); await t.pause(100)
        await t.click(editor, "document.querySelectorAll('.md-pages')[0]")
        try await t.wait("the same page again") { t.pageShown == 2 }
        await t.pause(400)
        if let picture = t.windowPicture() { t.save(picture, "documents-beside") }
        t.w.showDocument("Slides", page: 5); await t.pause(300)
        t.expect(t.viewer.flatMap(DocumentState.page) === t.viewer?.document?.page(at: 5), "at the end, the last page is the one the bar names")
        t.equal(await t.text(editor), cellNote)
    },
    test("Documents", "the icon stays with its heading while typing, and when it is collapsed") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", cellNote)
        try await t.linked(editor, 3)
        let all = ["Membranes of the cell → Slides, p. 2", "Osmosis → Slides, p. 3–4", "Photosynthesis → Slides, p. 6"]
        t.equal(await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'More\\n\\n'}}); return [...document.querySelectorAll('.md-pages')].map((e) => e.closest('.cm-line').textContent.trim())") as? [String], ["Membranes of the cell", "Osmosis", "Photosynthesis"], "at once")
        await t.js(editor, "memo.command('foldAll')"); await t.pause(100)
        t.equal((await t.icons(editor)).first, all[0], "collapsed")
        t.equal(await t.js(editor, "const i = document.querySelector('.md-pages').getBoundingClientRect(), f = document.querySelector('.md-folded').getBoundingClientRect(); return i.width > 0 && i.right <= f.left + 1") as? Bool, true, "before the dots")
        await t.js(editor, "memo.command('foldAll')")
        // A heading that becomes another one is looked for again.
        await t.js(editor, "const at = v.state.doc.toString().indexOf('Photosynthesis'); v.dispatch({changes: {from: at, to: at + 14, insert: 'Mitochondria'}})")
        try await t.wait("the new heading") { await t.icons(editor).last == "Mitochondria → Slides, p. 5" }
        await t.js(editor, "const at = v.state.doc.toString().indexOf('# Mito'); v.dispatch({changes: {from: at, to: at + 2}})")
        try await t.linked(editor, 2)
        // Typing at the end of a heading goes on in the heading.
        await t.js(editor, "const at = v.state.doc.toString().indexOf('Osmosis') + 7; v.focus(); v.dispatch({selection: {anchor: at}})")
        await t.type(" x")
        let typed = await t.text(editor)
        t.expect(typed.contains("## Osmosis x\n"), "typed before the icon: \(typed)")
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        t.expect(html.contains("Osmosis") && !html.contains("md-pages"), "PDFs of the note don't have it")
    },
    test("Documents", "a wrong link can be taken away, for good, and undone") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", cellNote)
        try await t.linked(editor, 3)
        await t.js(editor, "webkit.messageHandlers.memo.postMessage({type: 'unlink', path: 'Slides', heading: 'Osmosis'})")
        try await t.linked(editor, 2)
        t.expect(t.said("no longer links to “Slides”"), "it says so")
        t.w.notice?.action?.run()
        try await t.linked(editor, 3)
        t.w.unlink(.init(text: "Osmosis", nth: 0), of: "N", from: "Slides")
        try await t.linked(editor, 2)
        t.w.rename(.document("Slides"), to: "Better name")
        try await t.wait("the new name") { await t.icons(editor).first == "Membranes of the cell → Better name, p. 2" }
        await t.quit(); t.launch()
        let later = try await t.open("N")
        try await t.linked(later, 2)
    },

    // MARK: the viewer
    test("Documents", "a heading can be linked to the right page by hand, and that stays") { t in
        try t.putPDF("Slides.pdf", cells); try t.putPDF("Other.pdf", [("One", ["x"]), ("Two", ["x"])])
        let editor = try await t.open("N", cellNote)
        try await t.linked(editor, 3)
        t.equal(await t.count(editor, ".md-pages-add"), 0, "nothing to link to while no PDF is open")
        // A heading without a link gets one to the page that is open.
        t.w.showDocument("Slides", page: 4)
        try await t.wait("the open page to be offered") { await t.js(editor, "return document.querySelector('.md-pages-add')?.title") as? String == "Link to Slides, p. 5" }
        t.equal(await t.count(editor, ".md-pages-add"), 1, "for the one heading without a link")
        await t.click(editor, "document.querySelector('.md-pages-add')")
        try await t.linked(editor, 4)
        t.expect(t.said("“Lunch plans” now links to page 5 of “Slides”."), "it says so")
        let icons = await t.icons(editor)
        t.expect(icons.contains("Lunch plans → Slides, p. 5"), "the link: \(icons)")
        t.w.notice?.action?.run(); try await t.linked(editor, 3)
        // A wrong one is corrected from its card.
        @MainActor func card(_ i: Int) async -> [String] {
            // What moves under the pointer of the last click makes the page think that it moved, so this may take another try.
            for _ in 0..<4 {
            await t.js(editor, """
                const e = document.querySelectorAll('.md-pages')[\(i)], r = e.getBoundingClientRect();
                document.dispatchEvent(new MouseEvent("mousemove", {screenX: Math.random() * 500, screenY: 5, bubbles: true})); document.dispatchEvent(new MouseEvent("mousemove", {screenX: 900 + Math.random() * 500, screenY: 5, bubbles: true}));
                e.dispatchEvent(new MouseEvent("mouseover", {clientX: r.left + 4, clientY: r.top + 4, bubbles: true}));
                """)
            await t.pause(600)
            if await t.count(editor, "#card") == 1 { break }
            }
            return await t.js(editor, "return [...document.querySelectorAll('.page-fix')].map((e) => e.textContent)") as? [String] ?? []
        }
        t.equal(await card(1), ["Link to p. 5 instead"])
        if let picture = await t.pagePicture(editor) { t.save(picture, "documents-correct") }
        await t.js(editor, "document.querySelector('.page-fix').click()")
        try await t.wait("the new page") { await t.icons(editor).contains("Osmosis → Slides, p. 5") }
        t.equal(await card(1), ["Let Memo find the page"], "the page that is open is the one it has")
        // It stays with its heading, whatever else changes.
        await t.js(editor, "const at = v.state.doc.toString().indexOf('# Membranes'); v.dispatch({changes: {from: at, insert: '## Osmosis\\nanother one\\n\\n'}})")
        try await t.wait("the other heading of that name to be told apart") { editor.linked.contains { $0.heading == "Osmosis" && $0.nth == 1 && $0.links[0].pinned && $0.links[0].page == 4 } }
        t.expect(!editor.linked.contains { $0.nth == 0 && $0.links.contains(where: \.pinned) }, "the new one isn't it")
        await t.js(editor, "const at = v.state.doc.toString().lastIndexOf('## Osmosis'); v.dispatch({changes: {from: at + 3, to: at + 10, insert: 'Water on the move'}})")
        try await t.wait("the reworded heading") { await t.icons(editor).contains("Water on the move → Slides, p. 5") }
        await t.quit(); t.launch()
        let later = try await t.open("N")
        try await t.wait("it after a relaunch") { await t.icons(later).contains("Water on the move → Slides, p. 5") }
        t.w.rename(.document("Slides"), to: "Cells")
        try await t.wait("it after the PDF got another name") { await t.icons(later).contains("Water on the move → Cells, p. 5") }
        // Back to what Memo finds by itself, a link to a second PDF, and taking that away.
        let heading = Documents.Heading(text: "Water on the move", nth: 0)
        @MainActor func says(_ link: String) async throws { try await t.wait(link) { await t.icons(later).contains("Water on the move → " + link) } }
        t.w.unpin(heading, of: "N", from: "Cells"); try await says("Cells, p. 3–4")
        t.w.pin(heading, of: "N", to: "Other", page: 1, y: nil); try await says("Other, p. 2; Cells, p. 3–4")
        t.w.unlink(heading, of: "N", from: "Other"); try await says("Cells, p. 3–4")
        t.equal(try t.library.read("N").contains("p. "), false, "nothing is written in the note")
    },
    test("Documents", "pencils on the pages go to the heading in the note") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", "# Start\n" + String(repeating: "words\n\n", count: 60) + cellNote)
        try await t.wait("the links") { editor.linked.count == 3 }
        t.w.showDocument("Slides", page: 1); await t.pause(400)
        let view = t.viewer as! PagesView
        @MainActor func pencils() -> [Pencil] { (t.viewer?.superview?.subviews ?? []).compactMap { $0 as? Pencil } }
        @MainActor func on(_ pencil: Pencil) -> Int? { view.page(for: NSPoint(x: view.bounds.midX, y: view.convert(NSPoint(x: pencil.frame.midX, y: pencil.frame.midY), from: view.superview).y), nearest: false).flatMap { view.document?.index(for: $0) } }
        t.equal(pencils().map(\.mark.name), ["Membranes of the cell", "Osmosis", "Osmosis", "Photosynthesis"], "one on each page a topic goes on over")
        let first = pencils()[0]
        t.expect(!first.isHidden && on(first) == 1, "it is at its page")
        let slide = view.convert(view.document!.page(at: 1)!.bounds(for: .cropBox), from: view.document!.page(at: 1)!)
        t.expect(first.frame.minX >= 0 && first.frame.maxX <= view.frame.minX && slide.minX >= 0, "beside it, over nothing: \(first.frame) and \(slide)")
        t.expect(slide.minX < 12, "and close to it")
        t.equal(first.toolTip, "In your notes: Membranes of the cell")
        if let picture = t.windowPicture() { t.save(picture, "documents-pencils") }
        await t.click(view.superview!.convert(NSPoint(x: first.frame.midX, y: first.frame.midY), to: nil))
        try await t.wait("the heading") { await t.js(editor, "const l = v.state.doc.lineAt(v.state.selection.main.head); return l.text") as? String == "# Membranes of the cell" }
        t.expect(await t.js(editor, "const r = v.coordsAtPos(v.state.selection.main.head); return r.top >= 0 && r.top < innerHeight") as? Bool == true, "it is in view")
        // They keep their place on the page.
        for scale in [0.5, 1.3] {
            let page = view.document!.page(at: 1)!
            view.scaleFactor = scale; view.go(to: page); await t.pause(200)
            let box = view.convert(page.bounds(for: .cropBox), from: page)
            t.expect(first.frame.minX >= 0 && first.frame.maxX <= view.frame.minX, "at the left at \(scale)")
            let down = (view.convert(box, to: view.superview).maxY - first.frame.maxY) / box.height
            t.expect(abs(down - (first.mark.y ?? 0)) < 0.03, "as far down as its title at \(scale): \(down)")
        }
        // Of several that show, the one that was clicked is the one being read, until the pages scroll.
        view.scaleFactor = 0.4; view.go(to: view.document!.page(at: 0)!); await t.pause(200)
        let third = view.document!.page(at: 2)!, inThird = view.convert(NSPoint(x: 600, y: 60), from: third)
        view.clicked(view.page(for: inThird, nearest: false)!); t.equal(t.w.documents.viewed?.page, 2)
        view.go(to: view.document!.page(at: 3)!); await t.pause(200); t.expect(t.w.documents.viewed?.page != 2, "not after scrolling")
        // A right click links a page, or takes a link away.
        t.w.showDocument("Slides", page: 4); await t.pause(300)
        let page = view.document!.page(at: 4)!, middle = view.convert(NSPoint(x: page.bounds(for: .cropBox).midX, y: page.bounds(for: .cropBox).midY), from: page)
        let click = NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(middle, to: nil), modifierFlags: [], timestamp: 0, windowNumber: t.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let choice = view.menu(for: click)?.items.first
        t.equal(choice?.title, "Link This Page to"); t.equal(choice?.submenu?.items.map(\.title), ["Start", "Membranes of the cell", "Osmosis", "Lunch plans", "Photosynthesis"])
        if let menu = choice?.submenu { menu.performActionForItem(at: 3) }
        try await t.wait("a pencil there") { pencils().contains { $0.mark.name == "Lunch plans" && $0.mark.page == 4 && $0.mark.pinned && abs(($0.mark.y ?? 0) - 0.5) < 0.02 } }
        await t.pause(200)
        let new = pencils().first { $0.mark.name == "Lunch plans" }!, menu = new.menu(for: click)!
        t.equal(menu.items.map(\.title), ["Go to “Lunch plans”", "", "Link This Page to", "Let Memo Find This Heading", "Remove This Link"])
        t.expect(on(new) == 4, "on that page")
        menu.performActionForItem(at: 4)
        try await t.wait("it to go") { !pencils().contains { $0.mark.name == "Lunch plans" } }
        // Another note has other headings.
        try await t.open("M", "# Photosynthesis\n"); t.w.showDocument("Slides", page: 5)
        try await t.wait("its own pencil") { pencils().map(\.mark.name) == ["Photosynthesis"] }
        t.w.hideDocument(); try await t.wait("it to close") { t.viewer == nil }
    },
    test("Documents", "each note has its own PDF beside it, where it was left") { t in
        try t.putPDF("Slides.pdf", cells); try t.putPDF("Other.pdf", [("Other", ["words"])])
        let editor = try await t.open("A", "# One")
        t.w.showDocument("Slides", page: 3)
        try await t.wait("page 4") { t.pageShown == 4 }
        try await t.open("B", "# Two")
        t.equal(t.w.shownDocument, nil, "the other note has none")
        t.w.perform(.document)
        t.equal(t.w.shownDocument, "Other", "with nothing to go by, the first"); await t.pause(150)
        t.w.perform(.document); t.equal(t.w.shownDocument, nil)
        t.w.open("A", newTab: false)
        try await t.wait("page 4 again") { t.w.shownDocument == "Slides" && t.pageShown == 4 }
        await t.pause(200); t.viewer!.go(to: t.viewer!.document!.page(at: 1)!)
        try await t.wait("the place to be remembered") { t.w.documents.left(for: "A")?.page == 1 }
        t.w.perform(.document); await t.pause(100); t.w.perform(.document)
        try await t.wait("page 2") { t.pageShown == 2 }
        await t.quit(); t.launch()
        t.equal(t.w.active?.path, "A")
        try await t.wait("page 2 after a relaunch") { t.w.shownDocument == "Slides" && t.pageShown == 2 }
        _ = editor
    },
    test("Documents", "the viewer and the definitions share one place") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", "# One\nCell:: small")
        t.w.perform(.definitions); await t.pause(150)
        t.equal(await t.js(editor, "return document.getElementById('panel').hidden") as? Bool, false)
        t.w.showDocument("Slides"); await t.pause(250)
        t.equal(await t.js(editor, "return document.getElementById('panel').hidden") as? Bool, true); t.expect(!t.w.definitionsShown, "the button is off")
        t.w.perform(.definitions); await t.pause(250)
        t.equal(t.w.shownDocument, nil); t.equal(await t.js(editor, "return document.getElementById('panel').hidden") as? Bool, false)
        t.w.showDocument("Slides"); t.w.hideDocument(); await t.pause(200)
        t.expect(t.w.definitionsShown, "they come back")
    },
    test("Documents", "both have room, however wide the window is") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", cellNote)
        t.w.showDocument("Slides")
        for width in [1400, 1000, 720] {
            t.window.setContentSize(NSSize(width: width, height: 700)); await t.pause(250)
            let page = editor.web.frame.width, pages = t.viewer!.frame.width, room = t.window.contentView!.bounds.width - t.w.sidebarWidth - 1
            t.expect(abs(page + pages + Pencil.strip - room) < 2 && page >= min(320, room / 2 - 1) && pages + Pencil.strip >= min(280, room / 2 - 1), "\(width): \(page) and \(pages)")
            let shown = t.viewer!.documentView!.enclosingScrollView!.contentView.frame.width, wide = t.viewer!.convert(t.viewer!.document!.page(at: 0)!.bounds(for: .cropBox), from: t.viewer!.document!.page(at: 0)!).width
            t.expect(wide <= shown + 1 && wide > shown - 24, "\(width): the page is as wide as there is room: \(wide) in \(shown)")
            let high = t.viewer!.documentView!.enclosingScrollView!.contentView.frame.height
            t.expect(abs(high - t.viewer!.bounds.height) < 1, "\(width): it only scrolls up and down: \(high) of \(t.viewer!.bounds.height)")
        }
        t.window.setContentSize(NSSize(width: 1000, height: 600)); await t.pause(250) // small slides would all fit, and none could come to the top
        t.w.showDocument("Slides", page: 2); await t.pause(200)
        for share in [0.3, 0.6, 0.45] { t.w.documentShare = share; await t.pause(120); t.equal(t.pageShown, 3, "the same page stays at the top at \(share)") }
        t.w.documentShare = 0.7; await t.pause(100); t.window.setContentSize(NSSize(width: 1120, height: 760)); await t.pause(250)
        t.expect(abs(t.viewer!.superview!.frame.width - DocumentGrip.width(0.7, of: 1120 - t.w.sidebarWidth - 1)) < 2, "its share")
        for theme in [Appearance.dark, .light] {
            t.w.settings.value.appearance = theme; await t.pause(500)
            if let picture = t.windowPicture() { t.save(picture, "documents-\(theme.rawValue)") }
        }
    },
    test("Documents", "with no note open a PDF has the window, and goes along with a new note") { t in
        try t.putPDF("Bio/Slides.pdf", cells); try t.put("Art.md", "x")
        t.w.expanded = ["Bio"]; await t.pause(200)
        await t.click(t.row(.document("Bio/Slides")))
        try await t.wait("the viewer") { t.viewer != nil }
        await t.pause(200)
        t.expect(t.viewer!.frame.width > 800, "it is wide: \(t.viewer!.frame.width)")
        t.w.showDocument("Bio/Slides", page: 2); await t.pause(150)
        if let picture = t.windowPicture() { t.save(picture, "documents-alone") }
        t.w.perform(.newNote)
        try await t.wait("the note") { t.w.active?.isReady == true }
        t.equal(t.w.active?.path, "Bio/Untitled", "in the PDF's folder"); t.equal(t.w.shownDocument, "Bio/Slides")
        try await t.wait("the same page") { t.pageShown == 3 }
        t.w.perform(.closeTab); await t.pause(200)
        t.equal(t.w.shownDocument, "Bio/Slides", "alone again")
        t.w.open("Art", newTab: true); t.equal(t.w.shownDocument, nil, "not beside a note of another folder")
        t.w.perform(.closeTab); t.w.perform(.closeTab); t.equal(t.w.shownDocument, nil, "⌘W closes it")
    },

    test("Documents", "a place far down an upright page is gone to, and a slide shows from its top") { t in
        let lines = (1...26).map { "Line \($0) of the text" }
        try t.putPDF("Reading.pdf", (1...5).map { n in ("Part \(n)", lines.enumerated().map { $0 == 17 ? "Subject number \(["zero", "apples", "pears", "plums", "figs", "dates"][n])" : $1 }) }, size: CGSize(width: 612, height: 792))
        let editor = try await t.open("N", "# Subject number pears\n# Subject number figs")
        try await t.linked(editor, 2)
        t.equal(editor.linked.flatMap(\.links).map(\.page), [1, 3])
        await t.click(editor, "document.querySelector('.md-pages')")
        let y = editor.linked[0].links[0].y ?? 0
        await t.pause(700)
        if let picture = t.windowPicture() { t.save(picture, "documents-reading") }
        try await t.wait("the line at the top") {
            guard let view = t.viewer, let page = view.document?.page(at: 1) else { return false }
            let fromTop = view.bounds.height - view.convert(NSPoint(x: 40, y: 792 * (1 - y)), from: page).y
            return y > 0.6 && fromTop > 0 && fromTop < 60
        }
        await t.pause(700)
        t.w.documents.saveNow(); let left = t.w.documents.left(for: "N"); t.expect(left?.page == 1, "\(String(describing: left))")
    },
    test("Documents", "a note's own exported PDF isn't linked to it") { t in
        let editor = try await t.open("Bio/N", cellNote)
        t.savesAs = { _, _ in t.file("Bio/N.pdf") }
        _ = await t.exportPDF()
        try await t.wait("the export to show in the sidebar") { t.library.documents == ["Bio/N"] }
        try t.putPDF("Bio/Slides.pdf", cells)
        try await t.linked(editor, 3)
        t.expect(editor.linked.allSatisfy { $0.links.map(\.document) == ["Bio/Slides"] }, "only the slides")
    },

    // MARK: finding
    test("Documents", "Find looks in the note and the PDF beside it at once, and counts them together") { t in
        try t.putPDF("Slides.pdf", cells)
        let text = "A membrane here\n\n" + String(repeating: "words\n\n", count: 80) + "Last membrane\n"
        let editor = try await t.open("N", text)
        @MainActor func count() async -> String { await t.js(editor, "return document.querySelector('.find-count')?.textContent ?? 'closed'") as? String ?? "" }
        @MainActor func counts(_ want: String, line: Int = #line) async throws { try await t.wait("“\(want)”, not “\(await count())”", 4, line: line) { await count() == want } }
        @MainActor func selected() async -> Int { await t.js(editor, "return v.state.selection.main.from") as? Int ?? -1 }
        let search = t.w.documentSearch, last = (text as NSString).range(of: "membrane", options: .backwards).location
        t.window.setContentSize(NSSize(width: 1100, height: 560))
        await t.key("f", 3, .command); await t.type("membrane")
        try await counts("2 found") // no PDF is open
        t.w.showDocument("Slides"); try await counts("6 found")
        t.equal(search.matches.map(\.page), [1, 1, 2, 4]); t.equal(t.pageShown, 1, "opening a PDF doesn't scroll it")
        for want in ["1 of 6", "2 of 6"] { await t.press(("\r", 36)); try await counts(want) }
        t.equal(await selected(), last)
        t.expect(await t.js(editor, "const r = v.coordsAtPos(v.state.selection.main.from); return r.top > 0 && r.bottom < innerHeight") as? Bool == true, "it is in view")
        for (i, page) in [2, 2, 3, 5].enumerated() {
            await t.press(("\r", 36)); try await counts("\(i + 3) of 6")
            t.equal(search.at, i); t.expect(t.shows(page), "page \(page) shows"); t.equal(t.w.documents.viewed?.page, page - 1, "and is the one the bar names")
        }
        t.equal(await t.js(editor, "const all = [...document.querySelectorAll('.cm-search button:not(.find-word), .cm-search .find-count')].filter((e) => e.offsetWidth).map((e) => e.getBoundingClientRect()); return all.some((a, i) => all.some((b, j) => i < j && a.right > b.left + 1 && b.right > a.left + 1 && a.bottom > b.top + 1 && b.bottom > a.top + 1)) || document.querySelector('.find-row').offsetHeight > 34") as? Bool, false, "the bar is one row, and nothing in it overlaps")
        await t.pause(200)
        if let picture = t.windowPicture() { t.save(picture, "find-both") }
        await t.press(("\r", 36)); try await counts("1 of 6"); t.equal(search.at, nil); t.equal(await selected(), 2)
        await t.click(editor, "document.querySelector('[title^=Previous]')"); try await counts("6 of 6"); t.equal(search.at, 3)
        await t.click(editor, "document.querySelector('[title^=Previous]')"); try await counts("5 of 6")
        // Typing in the note counts again, and closing the PDF leaves the note's.
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'membrane '}})"); try await counts("6 of 7")
        t.w.hideDocument(); try await counts("2 of 3") // where the note was left
        t.w.showDocument("Slides"); try await counts("2 of 7")
        // Another note's bar is its own.
        try await t.open("M", "x"); t.w.showDocument("Slides"); try await t.wait("nothing marked", 3) { search.matches.isEmpty }
        t.w.open("N", newTab: true); try await t.wait("the first bar's words again", 3) { search.matches.count == 4 }
        await t.key("f", 3, .command); await t.press(TestApp.escape)
        try await t.wait("the marks to go", 3) { search.matches.isEmpty }
        t.equal(await count(), "closed"); t.expect(await t.text(editor).hasSuffix(text), "the note is as it was")
    },
    test("Documents", "Find goes to the nearest page while typing, and only the PDF may have the words") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", "nothing here"), search = t.w.documentSearch
        t.window.setContentSize(NSSize(width: 1100, height: 500))
        t.w.showDocument("Slides"); try await t.wait("the viewer") { search.isOpen && t.pageShown == 1 }
        await t.key("f", 3, .command); await t.type("sugar")
        try await t.wait("the first page with it", 4) { search.matches.count == 2 }; await t.pause(200)
        t.expect(t.shows(5), "page 5 shows, not \(t.pageShown); \(t.viewer!.frame) \(search.query)")
        t.equal(search.at, nil)
        for at in [0, 1, 0] { await t.press(("\r", 36)); try await t.wait("number \(at)", 3) { search.at == at && t.shows(at + 5) } }
        // Typed on, it looks again from where the person was.
        await t.js(editor, "const f = document.querySelector('.cm-search input'); f.select()"); t.viewer!.go(to: t.viewer!.document!.page(at: 0)!); await t.pause(100)
        await t.type("c"); await t.pause(150); await t.type("el"); await t.pause(200)
        t.equal(t.pageShown, 1, "Cell is on the first page")
        // Return right after typing waits for the answer.
        await t.js(editor, "const f = document.querySelector('.cm-search input'); f.value = 'chloro'; f.dispatchEvent(new Event('input')); f.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter', bubbles: true}))")
        try await t.wait("page 6", 3) { search.at == 0 && t.shows(6) }
        await t.js(editor, "const f = document.querySelector('.cm-search input'); f.value = 'zebra'; f.dispatchEvent(new Event('input'))"); await t.pause(200)
        t.equal(await t.js(editor, "return document.querySelector('.find-count').textContent") as? String, "None"); t.expect(t.shows(6), "it stays")
        // Words selected in the PDF are looked for.
        let page = t.viewer!.document!.page(at: 5)!, chosen = page.selection(for: (page.string! as NSString).range(of: "Calvin"))
        t.viewer!.setCurrentSelection(chosen, animate: false); t.window.makeFirstResponder(t.viewer!.documentView)
        await t.key("f", 3, .command)
        try await t.wait("the selected word", 3) { search.query.text == "Calvin" && search.matches.count == 1 }
        t.equal(await t.js(editor, "return document.activeElement.value") as? String, "Calvin", "and the bar has the keyboard")
    },
    test("Documents", "words are found however the PDF writes them") { t in
        @MainActor func found(_ words: String, _ page: String, matchCase: Bool = false, wholeWord: Bool = false, pattern: Bool = false, loose: Bool = false) -> [String] {
            guard let made = DocumentSearch.pattern(.init(text: words, matchCase: matchCase, wholeWord: wholeWord, pattern: pattern), loose: loose) else { return ["not a pattern"] }
            return PageWords(page).places(of: made) { false }.map { (page as NSString).substring(with: $0) }
        }
        t.equal(found("chain rule", "the chain\nrule and the Chain  Rule"), ["chain\nrule", "Chain  Rule"])
        t.equal(found("derivative", "a deriva-\ntive"), ["deriva-\ntive"], "divided at the end of a line")
        t.equal(found("well-known", "a well-\nknown and a well–known fact"), ["well-\nknown", "well–known"])
        t.equal(found("field", "the electric ﬁeld"), ["ﬁeld"], "joined letters")
        t.equal(found("Green's", "Green’s theorem"), ["Green’s"]); t.equal(found("poincare", "by Poincaré"), ["Poincaré"]); t.equal(found("naïve", "naive"), ["naive"])
        t.equal(found("x", "𝑥 + 1"), ["𝑥"], "letters of formulas")
        t.equal(found("a.b", "a.b acb"), ["a.b"]); t.equal(found("a.b", "a.b acb", pattern: true), ["a.b", "acb"]); t.equal(found("(", "f(x)"), ["("]); t.equal(found("(", "f(x)", pattern: true), ["not a pattern"])
        t.equal(found("Cell", "cell Cell cells", matchCase: true), ["Cell"]); t.equal(found("cell", "cell cells (cell)", wholeWord: true), ["cell", "cell"])
        t.equal(found("global extrema", "Globalextrema of f"), []); t.equal(found("global extrema", "Globalextrema of f", loose: true), ["Globalextrema"], "in a PDF without spaces")
        t.equal(found("x*", "abc", pattern: true), [], "nothing isn't found")
        t.equal(found("b", "🙂 a b"), ["b"])
    },
    test("Documents", "what is found is marked where it is, on turned and recognized pages too") { t in
        try t.putPDF("Slides.pdf", cells)
        // The same page, turned as a scanner may leave it, and cropped.
        let turned = PDFDocument(data: pdf([cells[1]]))!; turned.page(at: 0)!.rotation = 90; turned.page(at: 0)!.setBounds(CGRect(x: 20, y: 30, width: 600, height: 370), for: .cropBox)
        turned.write(to: t.file("Turned.pdf")); t.library.refresh()
        try await t.open("N", "x")
        for (name, number) in [("Slides", 1), ("Turned", 0)] {
            t.w.showDocument(name, page: number)
            t.w.documentSearch.look(for: .init(text: "double layer"))
            try await t.wait("it in \(name)", 4) { t.w.documentSearch.matches.count == 1 && t.viewer?.document?.page(at: number)?.string?.contains("double") == true }
            await t.pause(400)
            let view = t.viewer as! PagesView, page = view.document!.page(at: number)!, box = view.convert(t.w.documentSearch.boxes(t.w.documentSearch.matches[0], on: page)[0], from: page)
            guard let picture = t.windowPicture() else { t.expect(false, "no picture"); return }
            t.save(picture, "find-\(name)")
            // How much of the box, and of the same box beside it, has the color of the marks.
            @MainActor func tinted(_ rect: NSRect) -> Double {
                let place = view.convert(rect, to: nil), scale = Double(picture.pixelsWide) / t.window.frame.width; var seen = 0, all = 0
                for x in stride(from: place.minX + 1, to: place.maxX - 1, by: 2) { for y in stride(from: place.minY + 1, to: place.maxY - 1, by: 2) {
                    guard let color = picture.colorAt(x: Int(x * scale), y: picture.pixelsHigh - 1 - Int(y * scale))?.usingColorSpace(.sRGB) else { continue }
                    all += 1; if color.blueComponent - color.greenComponent > 0.04 { seen += 1 }
                } }
                return all == 0 ? -1 : Double(seen) / Double(all)
            }
            let away = box.width > box.height ? box.offsetBy(dx: 0, dy: box.height * 3) : box.offsetBy(dx: box.width * 3, dy: 0)
            t.expect(tinted(box) > 0.6 && tinted(away) < 0.05, "\(name): \(tinted(box)) there, \(tinted(away)) beside it")
        }
    },
    test("Documents", "words in a scan are found where they are", alone: true) { t in
        try t.putPDF("Scan.pdf", cells, picture: true)
        try await t.open("N", "no headings"); t.w.showDocument("Scan")
        let search = t.w.documentSearch
        search.look(for: .init(text: "diffusion"))
        try await t.wait("the pages to be read", 120) { search.matches.count == 2 }
        t.equal(search.matches.map(\.page), [2, 3])
        // Where the same words are in the PDF that has them as text.
        let page = PDFDocument(data: pdf([cells[2]]))!.page(at: 0)!, real = page.selection(for: (page.string! as NSString).range(of: "Diffusion"))!.bounds(for: page)
        let box = search.boxes(search.matches[0], on: t.viewer!.document!.page(at: 2)!).first ?? .zero
        t.expect(abs(box.minX - real.minX) < 12 && abs(box.maxX - real.maxX) < 12 && abs(box.midY - real.midY) < 10, "\(box), not \(real)")
    },
    test("Documents", "a PDF that is open alone has its own find bar") { t in
        try t.putPDF("Slides.pdf", cells)
        t.expect(!t.w.canPerform(.find), "nothing to find in")
        t.w.showDocument("Slides"); try await t.wait("the viewer") { t.w.documentSearch.isOpen }
        await t.key("f", 3, .command); t.expect(t.w.documentSearch.bar, "it opens")
        try await t.wait("the cursor in it", 3) { t.window.firstResponder is NSText }
        await t.type("cell"); let search = t.w.documentSearch
        try await t.wait("what is found", 3) { search.matches.count == 3 }
        await t.press(("\r", 36)); t.equal(search.at, 0); await t.press(("\r", 36)); t.equal(search.at, 1)
        await t.pause(200); if let picture = t.windowPicture() { t.save(picture, "find-alone") }
        search.step(-1); search.step(-1); t.equal(search.at, 2, "round to the last"); let last = search.matches[2], place = t.viewer!.convert(search.boxes(last, on: t.viewer!.document!.page(at: last.page)!)[0], from: t.viewer!.document!.page(at: last.page)!)
        t.expect(last.page == 3 && t.viewer!.bounds.contains(place), "which shows: \(last) \(place)")
        await t.press(TestApp.escape); t.expect(!search.bar && search.matches.isEmpty, "Escape closes it")
        await t.key("f", 3, .command); await t.pause(100); await t.type("cell"); try await t.open("N", "x")
        t.expect(!search.bar && search.matches.isEmpty, "and so does opening a note")
    },

    // MARK: adding, moving, removing
    test("Documents", "a PDF dropped on a note is copied to its folder and opens beside it") { t in
        let source = t.folder.appendingPathComponent("Week 1.pdf")
        try pdf(cells).write(to: source)
        let editor = try await t.open("Bio/N", cellNote)
        let board = { t.board { $0.writeObjects([source as NSURL]) } }
        t.expect(await t.drop(board(), at: t.middleOfPage), "it is taken")
        t.expect(t.has("Bio/docs/Week 1.pdf") && FileManager.default.fileExists(atPath: source.path), "a copy")
        t.equal(t.w.shownDocument, "Bio/docs/Week 1"); t.equal(await t.text(editor), cellNote)
        try await t.linked(editor, 3)
        await t.drop(board(), at: NSPoint(x: 400, y: 300))
        t.equal(t.library.documents, ["Bio/docs/Week 1"], "the same one again isn't copied")
        try pdf([("Different", ["now"])]).write(to: source)
        t.w.addDocuments([source], to: "Bio", for: "Bio/N")
        t.equal(t.library.documents, ["Bio/docs/Week 1", "Bio/docs/Week 1 2"], "another of the same name is kept beside it")
        let broken = t.folder.appendingPathComponent("Broken.pdf")
        try Data("not a pdf".utf8).write(to: broken)
        t.w.addDocuments([broken], to: "Bio", for: "Bio/N")
        t.expect(t.said("isn't a PDF that can be opened") && !t.has("Bio/docs/Broken.pdf"), "refused")
        // From the clipboard, as copied in Finder.
        try pdf(cells).write(to: t.folder.appendingPathComponent("Pasted.pdf"))
        editor.testPaste(t.board { $0.writeObjects([t.folder.appendingPathComponent("Pasted.pdf") as NSURL]) })
        t.expect(t.has("Bio/docs/Pasted.pdf"), "pasted"); t.equal(t.w.shownDocument, "Bio/docs/Pasted")
    },
    test("Documents", "PDFs can be dropped in the sidebar, on a folder or below the list") { t in
        try t.put("Bio/N.md", cellNote)
        let source = t.folder.appendingPathComponent("Slides.pdf")
        try pdf(cells).write(to: source); await t.pause(200)
        let board = { t.board { $0.writeObjects([source as NSURL]) } }
        t.expect(await t.drop(board(), at: t.row(.folder("Bio"))), "taken")
        try await t.wait("the copy") { t.has("Bio/docs/Slides.pdf") }
        t.expect(t.w.expanded.isSuperset(of: ["Bio", "Bio/docs"]) && t.said("“Slides” is in Bio › docs. Notes in “Bio” link to it by themselves."), "it shows, and says so")
        t.expect(await t.drop(board(), at: NSPoint(x: 120, y: 330)), "taken")
        try await t.wait("the copy") { t.has("docs/Slides.pdf") }
        // Its row can be dragged like any other: to a folder, and on a note.
        await t.drag(.document("docs/Slides"), to: t.row(.folder("Bio/docs")))
        try await t.wait("the move to be refused") { t.said("There is already a PDF called “Slides” in “docs”.") }
        let editor = try await t.open("Bio/N"); await t.pause(200)
        await t.drag(.document("Bio/docs/Slides"), to: t.middleOfPage)
        t.equal(t.w.shownDocument, "Bio/docs/Slides"); t.equal(await t.text(editor), cellNote)
        t.expect(t.w.documents.isAttached("Bio/docs/Slides", to: "Bio/N"), "it belongs to the note")
    },
    test("Documents", "a note and a PDF of one name are two things") { t in
        try t.putPDF("Week.pdf", cells); try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("Week", cellNote)
        t.w.showDocument("Week")
        t.equal(t.library.items.map(\.ref), [.document("Slides"), .note("Week"), .document("Week")])
        t.w.rename(.document("Week"), to: "Deck.pdf")
        try await t.wait("the PDF's new name") { t.has("Deck.pdf") }
        t.equal(t.w.active?.path, "Week", "the note keeps its name"); t.equal(t.w.shownDocument, "Deck", "and its PDF")
        t.w.rename(.note("Week"), to: "Deck")
        try await t.wait("the note's new name") { t.has("Deck.md") }
        t.equal(t.w.shownDocument, "Deck"); t.expect(t.has("Deck.pdf"), "still there")
        try await t.linked(editor, 3)
        t.w.trash(.document("Deck"))
        try await t.wait("the PDF to go") { !t.has("Deck.pdf") }
        t.equal(t.w.shownDocument, nil); t.equal(t.w.active?.path, "Deck", "the note stays open"); t.expect(t.has("Deck.md"), "and there")
        try await t.wait("the other PDF's links alone") { editor.linked.first?.links.map(\.document) == ["Slides"] }
    },
    test("Documents", "a newer version takes a PDF's place, and links are found again") { t in
        try t.putPDF("Slides.pdf", cells)
        let editor = try await t.open("N", cellNote)
        t.w.showDocument("Slides"); try await t.linked(editor, 3)
        let fresh = t.folder.appendingPathComponent("v2.pdf")
        try pdf([("Agenda", ["Hello"]), ("More", ["Hello"])] + cells).write(to: fresh)
        t.chosen = [fresh]
        t.w.replaceDocument("Slides")
        try await t.wait("the new pages") { await t.icons(editor).last == "Photosynthesis → Slides, p. 8" }
        try await t.wait("the viewer to show it") { t.viewer?.document?.pageCount == 8 }
        try FileManager.default.removeItem(at: t.file("Slides.pdf")); t.library.refresh()
        try await t.linked(editor, 0)
        t.equal(t.w.shownDocument, nil, "a PDF that is gone closes")
    },
    test("Documents", "Add PDF asks for one, and the search finds PDFs by name") { t in
        let source = t.folder.appendingPathComponent("Reading list.pdf")
        try pdf(cells).write(to: source)
        t.chosen = [source]
        try await t.open("Bio/N", cellNote)
        t.expect(t.w.canPerform(.document), "asks when there is none")
        t.w.perform(.addPDF)
        t.expect(t.has("Bio/docs/Reading list.pdf"), "added to its subject's docs"); t.equal(t.w.shownDocument, "Bio/docs/Reading list")
        t.w.search.query = "reading"
        try await t.wait("the result") { t.w.search.results.map(\.ref) == [.document("Bio/docs/Reading list")] }
        t.w.search.kind = .notes
        try await t.wait("no notes") { t.w.search.results.isEmpty }
        t.w.search.clear()
    },
]
#endif
