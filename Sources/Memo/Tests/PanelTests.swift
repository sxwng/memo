#if MEMO_TESTS
import AppKit

/// Rests the pointer on what `find` gives, and returns the words of the card that comes.
@MainActor private func card(_ t: TestApp, _ editor: EditorController, _ find: String) async -> String {
    await t.js(editor, """
        const e = \(find); if (!e) throw new Error("nothing to hover");
        const r = e.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
        for (const n of [0, 1]) document.dispatchEvent(new MouseEvent("mousemove", {screenX: x + n, screenY: y, bubbles: true}));
        e.dispatchEvent(new MouseEvent("mouseover", {clientX: x, clientY: y, bubbles: true}));
        """)
    await t.pause(500)
    return await t.js(editor, "const c = document.getElementById('card')?.cloneNode(true); if (!c) return ''; c.querySelectorAll('.katex-mathml').forEach((m) => m.remove()); return [...c.children].map((p) => p.textContent.trim()).join(' | ')") as? String ?? ""
}
/// The words of everything `selector` finds, equations only once.
@MainActor private func texts(_ t: TestApp, _ editor: EditorController, _ selector: String) async -> [String] {
    await t.js(editor, "return [...document.querySelectorAll(s)].map((e) => { const c = e.cloneNode(true); c.querySelectorAll('.katex-mathml').forEach((m) => m.remove()); return c.textContent.replace(/\\u200b/g, '').trim(); })", ["s": selector]) as? [String] ?? []
}
private extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
private let physics = """
    By [#energy] and [#mass], also [see it](#mass).

    $$
    E = mc^2 \\label{energy}
    $$

    | from [#mass] |
    | --- |

    $$m = \\frac{F}{a} \\label{mass}$$

    $$x$$

    end
    """

/// Types and deletes at every place in the equation of `source`, and says after which keys the next line didn't stay where it was.
@MainActor private func editEverywhere(_ t: TestApp, _ source: String) async throws {
    let editor = try await t.open("N", "x")
    let first = (source as NSString).range(of: "$$").location
    let close = (source as NSString).range(of: "$$", range: NSRange(location: first + 2, length: source.utf16.count - first - 2)).location
    for at in first...(close + 2) {
        for key in ["c", "^", "$", " ", "\\", "delete", "forward"] {
            await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: s}}); v.focus(); v.dispatch({selection: {anchor: a}}); await new Promise((r) => setTimeout(r, 15))", ["s": source, "a": at])
            if key == "delete" { await t.press(TestApp.delete) } else if key == "forward" { await t.key("\u{f728}", 117) } else { await t.type(key) }
            let got = await t.js(editor, """
                const text = v.state.doc.toString(), lines = [...v.contentDOM.querySelectorAll('.cm-line')], n = lines.find((l) => l.textContent.includes('next line'));
                const row = n?.getBoundingClientRect(), over = n && [...v.contentDOM.querySelectorAll('.cm-line, .md-math-block')].filter((e) => e != n && !e.contains(n)).some((e) => { const r = e.getBoundingClientRect(); return r.height > 1 && r.top < row.bottom - 2 && r.bottom > row.top + 2; });
                return [text, n ? n.textContent : "(none)", String(!!over)];
                """) as? [String] ?? []
            let joins = key == "delete" && (at == first || source[source.index(source.startIndex, offsetBy: at - 1)] == "\n") || key == "forward" && Array(source)[safe: at] == "\n"
            let ownLine = got.first?.components(separatedBy: "\n").contains { $0.replacing("- ", with: "") == "next line" } ?? false
            let lines = { (text: String) in text.components(separatedBy: "\n").count }
                if !joins, lines(got.first ?? "") != lines(source) || !ownLine || got.last == "true" || !(got.count > 1 && got[1].hasSuffix("next line") && got[1].count < 13) { t.failures.append("\(key) at \(at) of \(source.debugDescription) → \(got)") }
        }
    }
}

@MainActor let equationTests: [TestCase] = [
    test("Equations", "a label numbers an equation, and a reference shows the number and follows it") { t in
        let editor = try await t.open("N", physics)
        await t.blur(editor)
        t.equal(await texts(t, editor, ".md-math-block .katex-tag"), ["(1)", "(2)"], "the third has no label")
        t.equal(await texts(t, editor, "[data-equation]"), ["(1)", "(2)", "(2)"])
        t.equal(await texts(t, editor, ".cm-content .md-tag"), [], "a reference is no tag")
        t.equal(NoteScan(physics).tags, []); t.equal(NoteScan(physics).labels, ["energy", "mass"])
        let place = await t.js(editor, "const b = document.querySelector('.md-math-block'), n = b.querySelector('.katex-tag').getBoundingClientRect(), r = b.getBoundingClientRect(); return [r.right - n.right, b.scrollWidth - b.clientWidth]") as? [Double] ?? []
        t.expect(place.count == 2 && abs(place[0]) < 3 && place[1] < 1, "the number is at the right edge: \(place)")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: '$$\\na \\\\label{first}\\n$$\\n\\n'}})")
        await t.blur(editor)
        t.equal(await texts(t, editor, "[data-equation]"), ["(2)", "(3)", "(3)"], "they are counted again")
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        t.expect(html.contains(">(2)</span>") && !html.contains("[#energy]"), "in the PDF too")
        if let page = await t.pagePicture(editor) { t.save(page, "equations") }
    },
    test("Equations", "a reference shows its equation, and a click goes there") { t in
        let editor = try await t.open("N", "By [#mass].\n" + String(repeating: "line\n", count: 120) + physics)
        await t.blur(editor)
        t.equal(await card(t, editor, "document.querySelector('[data-equation]')"), "Equation (2) | m=aF\u{200b}(2) | This note")
        await t.click(editor, "document.querySelector('[data-equation]')")
        await t.pause(200)
        let there = await t.js(editor, "return [...document.querySelectorAll('.md-math-block')].some((e) => e.textContent.includes('(2)') && e.getBoundingClientRect().top > 0 && e.getBoundingClientRect().bottom < innerHeight)") as? Bool
        t.equal(there, true, "in view, and still drawn")
        t.w.settings.value.definitions = false; await t.pause(150)
        await t.js(editor, "document.getElementById('scroll').scrollTo(0, 0); await new Promise((r) => setTimeout(r, 150))")
        t.expect(await card(t, editor, "document.querySelector('[data-equation]')").hasPrefix("Equation (2)"), "without definitions too")
    },
    test("Equations", "typing [# lists them, and choosing one without a label gives it one") { t in
        let editor = try await t.open("N", "# Start\n\n$$\na = b\n$$\n\n$$c \\label{eq1}$$\n\nsee ")
        await t.js(editor, "v.focus(); v.dispatch({selection: {anchor: v.state.doc.length}})")
        await t.type("[#")
        try await t.wait("the list") { await t.count(editor, ".cm-tooltip-autocomplete li") == 3 }
        t.equal(await texts(t, editor, ".cm-tooltip-autocomplete completion-section"), ["Headings", "Equations"])
        t.equal(await t.count(editor, ".equation-picture .katex"), 2, "drawn as equations")
        await t.pause(150)
        if let page = await t.pagePicture(editor) { t.save(page, "equation-list") }
        await t.press(TestApp.down); await t.key("\r", 36)
        await t.pause(150)
        t.equal(await t.text(editor), "# Start\n\n$$\na = b \\label{eq2}\n$$\n\n$$c \\label{eq1}$$\n\nsee [#eq2]")
        await t.type(" x")
        t.expect(await t.text(editor).hasSuffix("[#eq2] x"), "the cursor is after it")
        t.equal(await texts(t, editor, "[data-equation]"), ["(1)"])
        await t.type(" [#eq1")
        try await t.wait("the one that matches") { await t.count(editor, ".cm-tooltip-autocomplete li") == 1 }
        await t.pause(150) // the list only takes keys a moment after it comes
        await t.key("\r", 36); await t.pause(150)
        let both = await t.text(editor)
        t.expect(both.hasSuffix("[#eq1]"), both)
        await t.js(editor, "memo.command('undo'); memo.command('undo'); memo.command('undo'); memo.command('undo')")
        t.expect(!(await t.text(editor)).contains("eq2"), "undo takes the label away as well")
    },
    test("Equations", "one in another note is linked by its name") { t in
        try t.put("Physics.md", String(repeating: "line\n", count: 120) + physics)
        let editor = try await t.open("N", "see [Physics#mass] ")
        await t.js(editor, "v.focus(); v.dispatch({selection: {anchor: v.state.doc.length}})")
        await t.type("[Physics#en")
        try await t.wait("the list") { await texts(t, editor, ".cm-tooltip-autocomplete li").contains { $0.contains("energy") } }
        await t.pause(150)
        await t.key("\r", 36); await t.pause(100)
        t.equal(await t.text(editor), "see [Physics#mass] [Physics#energy]")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('[data-link]')")
        try await t.wait("the note") { t.w.active?.path == "Physics" && t.w.active?.isReady == true }
        await t.pause(400)
        let there = await t.js(t.w.active!, "return [...document.querySelectorAll('.md-math-block')].some((e) => e.textContent.includes('(2)') && e.getBoundingClientRect().top > 0 && e.getBoundingClientRect().bottom < innerHeight)") as? Bool
        t.equal(there, true)
    },
    test("Equations", "editing one leaves the lines around it where they are: on one line") { t in try await editEverywhere(t, "before\n$$a+b$$\nnext line\nend") },
    test("Equations", "editing one leaves the lines around it where they are: on three lines") { t in try await editEverywhere(t, "before\n$$\na+b\n$$\nnext line\nend") },
    test("Equations", "editing one leaves the lines around it where they are: between empty lines") { t in try await editEverywhere(t, "before\n\n$$a+b$$\n\nnext line") },
    test("Equations", "editing one leaves the lines around it where they are: in a list") { t in try await editEverywhere(t, "- one\n$$a+b \\label{x}$$\n- next line") },
    test("Equations", "editing one leaves the lines around it where they are: above another") { t in try await editEverywhere(t, "$$a+b$$\n$$c$$\nnext line") },
    test("Equations", "editing one leaves the lines around it where they are: still empty") { t in try await editEverywhere(t, "before\n$$\n\n$$\nnext line") },
    test("Equations", "typing above a result or an open graph leaves the next line where it is") { t in
        let editor = try await t.open("N", "x")
        for source in ["```python\nprint(1)\n```\nnext line", "```graph\ny = x\n```\nnext line"] {
            for at in [(source as NSString).range(of: "\n```").location, (source as NSString).range(of: "\nnext").location] {
                await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: s}}); memo.test.runAll(); v.focus(); v.dispatch({selection: {anchor: a}}); await new Promise((r) => setTimeout(r, 150))", ["s": source, "a": at])
                try await t.wait("the block to finish", 30) { !editor.session.isBusy && editor.session.queue.isEmpty }
                await t.pause(100)
                t.expect(await t.count(editor, ".memo-output, .memo-embed") > 0, "something is drawn")
                await t.type(" z")
                let got = await t.text(editor)
                t.expect(got.contains(" z\n") && got.hasSuffix("\nnext line"), "at \(at): \(got)")
            }
        }
    },
    test("Equations", "the scroll bar of a long one can be dragged, and a click on the equation still edits it") { t in
        let editor = try await t.open("N", "top\n\n$$" + (1...60).map { "x_{\($0)}" }.joined(separator: " + ") + "$$\n\nend")
        await t.blur(editor)
        guard let box = await t.js(editor, "const r = document.querySelector('.md-math-block').getBoundingClientRect(); return [r.left, r.bottom, r.width]") as? [Double] else { return t.expect(false, "no equation") }
        @MainActor func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) -> NSEvent {
            let web = editor.web, point = web.convert(NSPoint(x: x, y: web.isFlipped ? y : web.bounds.height - y), to: nil)
            return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: t.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        let y = box[1] - 6
        editor.web.mouseDown(with: event(.leftMouseDown, box[0] + 30, y)); await t.pause(80)
        for step in 1...5 { editor.web.mouseDragged(with: event(.leftMouseDragged, box[0] + 30 + Double(step) * 30, y)); await t.pause(30) }
        t.equal(await t.count(editor, ".md-math-block"), 1, "it isn't opened while it is dragged")
        editor.web.mouseUp(with: event(.leftMouseUp, box[0] + 180, y)); await t.pause(200)
        t.equal(await t.count(editor, ".md-math-source, .md-math-lines"), 0, "nor after that")
        // Where the Mac only shows scroll bars while scrolling, there is none to drag here.
        let state = await t.js(editor, "const b = document.querySelector('.md-math-block'); return [b.offsetHeight - b.clientHeight, b.scrollLeft]") as? [Double] ?? []
        t.expect(state.count == 2 && (state[0] == 0 || state[1] > 50), "it scrolled: \(state)")
        await t.js(editor, "document.querySelector('.md-math-block').scrollLeft = 0")
        await t.click(editor, "document.querySelector('.md-math-block .katex-base')")
        t.expect(await t.count(editor, ".md-math-lines") > 0, "a click on the equation edits it")
    },
    test("Equations", "a long one keeps its number clear of it") { t in
        let editor = try await t.open("N", "$$" + (1...40).map { "x_{\($0)}" }.joined(separator: " + ") + " \\label{long}$$\n\n$$\n\\begin{align}\na &= b + \\frac{1}{2} \\\\\nc &= d\n\\end{align}\n$$\n\nend")
        await t.blur(editor)
        let gap = await t.js(editor, "const b = document.querySelector('.md-math-block'); b.scrollLeft = 1e5; const n = b.querySelector('.katex-tag').getBoundingClientRect(), last = [...b.querySelectorAll('.katex-base')].pop().getBoundingClientRect(); return [n.left - last.right, b.getBoundingClientRect().right - n.right]") as? [Double] ?? []
        t.expect(gap.count == 2 && gap[0] > 4 && abs(gap[1]) < 3, "\(gap)")
        t.equal((await texts(t, editor, ".katex-tag")).map { $0.filter { "()123".contains($0) } }, ["(1)", "(2)(3)"], "a number for each row")
        let edges = await t.js(editor, "const p = document.getElementById('title').getBoundingClientRect(); return [...document.querySelectorAll('.md-math-block')].every((e) => { const r = e.getBoundingClientRect(); return r.left >= p.left - 1 && r.right <= p.right + 1; })") as? Bool
        t.equal(edges, true, "neither is wider than the page")
        t.equal(await t.js(editor, "const b = document.querySelectorAll('.md-math-block')[1]; return b.scrollWidth - b.clientWidth") as? Int, 0, "and no scroll bar when it fits")
        await t.js(editor, "document.querySelector('.md-math-block').scrollLeft = 0")
        if let page = await t.pagePicture(editor) { t.save(page, "equation-long") }
    },
]

private let course = "# Limits\nThe kernel is here.\n## One-sided $x \\to 0^+$\ntext\n#### Deep ==🟢part==\n" + String(repeating: "line\n", count: 80) + "# Next [Other]\n" + String(repeating: "line\n", count: 80) + "## Last\nend"

@MainActor let panelTests: [TestCase] = [
    test("Outline", "the sidebar lists the headings, goes to one, and marks where you are") { t in
        try t.put("Other.md", "x")
        let editor = try await t.open("N", course)
        t.expect(t.w.notesOpen && t.w.outlineOpen, "both show at first")
        try await t.wait("the outline") { editor.outline.count == 5 }
        t.equal(editor.outline.map(\.title), ["Limits", "One-sided x→0⁺", "Deep part", "Next Other", "Last"])
        t.equal(editor.outline.map(\.depth), [1, 2, 4, 1, 2])
        if let window = t.windowPicture() { t.save(window, "outline") }
        editor.goToHeading(3); await t.pause(250)
        let at = await t.js(editor, "const h = v.state.selection.main.head, c = v.coordsAtPos(h); return v.state.doc.lineAt(h).text + (c.top >= 0 && c.top < 120)") as? String
        t.equal(at, "# Next [Other]true")
        t.equal(editor.outlineAt, 3)
        await t.js(editor, "document.getElementById('scroll').scrollTo(0, 1e6); await new Promise((r) => setTimeout(r, 300))")
        t.expect([3, 4].contains(editor.outlineAt), "\(editor.outlineAt)")
        await t.js(editor, "document.getElementById('scroll').scrollTo(0, 0); await new Promise((r) => setTimeout(r, 300))")
        t.equal(editor.outlineAt, 0, "follows scrolling when the cursor is out of sight")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: '# New\\n'}, userEvent: 'input.type'})")
        try await t.wait("the new heading") { editor.outline.first?.title == "New" }
        let other = try await t.open("M", "no headings")
        await t.pause(200)
        t.equal(other.outline, [])
        await t.key("o", 31, [.command, .option])
        t.expect(!t.w.outlineOpen && t.w.notesOpen, "the shortcut folds it away")
        try t.put("Q.md", "# Changed"); await t.pause(300)
        t.equal(other.outline, [], "and nothing is sent while it is")
        t.w.perform(.toggleSidebar); t.w.perform(.outline)
        t.expect(t.w.showsOutline, "and brings it back, with a hidden sidebar")
        t.w.notesOpen = false; t.w.outlineHeight = 300
        if let window = t.windowPicture() { t.save(window, "outline-only") }
        await t.quit(); t.launch()
        t.expect(t.w.outlineOpen && !t.w.notesOpen && t.w.outlineHeight == 300, "kept through a relaunch")
        t.w.notesOpen = true; await t.pause(200)
        if let window = t.windowPicture() { t.save(window, "outline-300") }
    },
    test("Outline", "a heading in a collapsed section is shown") { t in
        let editor = try await t.open("N", "# A\n## B\ntext\n# C\nend")
        try await t.wait("the outline") { editor.outline.count == 3 }
        await t.js(editor, "memo.command('foldAll')"); await t.pause(100)
        editor.goToHeading(1); await t.pause(200)
        t.expect(await t.visible(editor).contains("B"), "")
        t.equal(await t.js(editor, "return v.state.doc.lineAt(v.state.selection.main.head).text") as? String, "## B")
    },
    test("Panel", "definitions: the terms on the page, then all of them, and a search") { t in
        try t.put("MATH/Terms.md", "Kernel, $k$:: what is sent to **zero**\nUnused:: not on the page\n$\\sigma$:: a permutation\nTable word:: in a cell\n")
        try t.put("BIO/Cells.md", "Énzyme:: speeds up a reaction, see [Atoms]\n"); try t.put("BIO/Atoms.md", "a")
        let editor = try await t.open("MATH/N", "# The kernel\nOne kernel, $\\sigma + 1$.\nImage:: what comes out\n\n| table word |\n| --- |\n\nend")
        try await t.wait("the definitions") { await t.count(editor, ".md-term") > 1 }
        await t.key("l", 37, [.command, .option]); await t.pause(200)
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Image", "Kernel, k", "σ", "Table word"], "from A to Z")
        t.equal(await texts(t, editor, ".panel-term .panel-from"), ["This note", "MATH › Terms", "MATH › Terms", "MATH › Terms"])
        let edges = await t.js(editor, "const s = document.querySelector('.panel-order'), right = () => s.getBoundingClientRect().right, a = [right(), s.offsetWidth]; s.value = 'note'; const b = [right(), s.offsetWidth]; s.value = 'name'; return [a[0], b[0], document.querySelector('.panel-add').getBoundingClientRect().right, b[1] - a[1]]") as? [Double] ?? []
        t.expect(edges.count == 4 && edges[0] == edges[1] && edges[0] == edges[2] && edges[3] > 20, "the order ends at the right, however long its name: \(edges)")
        await t.js(editor, "const s = document.querySelector('.panel-order'); s.value = 'note'; s.dispatchEvent(new Event('change'))")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Kernel, k", "σ", "Image", "Table word"], "or in the order of the note")
        t.equal(t.w.panelSort, "note")
        if let page = await t.pagePicture(editor) { t.save(page, "panel-definitions") }
        await t.click(editor, "document.querySelectorAll('.panel-scope button')[1]")
        t.equal(await t.js(editor, "const s = document.querySelector('.panel-order'); return [s.value, ...[...s.options].map((o) => o.text)]") as? [String], ["name", "A–Z", "By folder"], "all notes have an order of their own")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Énzyme", "Image", "Kernel, k", "σ", "Table word", "Unused"], "from A to Z, whatever folder they are in")
        t.equal(await t.count(editor, ".panel-course"), 0)
        if let page = await t.pagePicture(editor) { t.save(page, "panel-all") }
        await t.js(editor, "const s = document.querySelector('.panel-order'); s.value = 'folder'; s.dispatchEvent(new Event('change'))")
        t.equal([t.w.panelSortAll, t.w.panelSort], ["folder", "note"], "and this note keeps its own")
        t.equal(await texts(t, editor, ".panel-course"), ["MATH", "BIO"], "this course first")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Image", "Kernel, k", "σ", "Table word", "Unused", "Énzyme"])
        await t.click(editor, "document.querySelector('.panel-filter')")
        await t.type("enz")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Énzyme"], "accents don't matter")
        t.expect(!(await t.text(editor)).contains("enz"), "typing goes in the box")
        await t.click(editor, "document.querySelector('.panel-meaning .md-link')")
        try await t.wait("the link in a meaning") { t.w.active?.path == "BIO/Atoms" && t.w.active?.isReady == true }
        t.w.activate(t.w.tabs.first { $0.path == "MATH/N" }!.id); await t.pause(150)
        await t.click(editor, "document.querySelectorAll('.panel-scope button')[0]")
        t.equal(await texts(t, editor, ".panel-more"), ["Look in all notes"])
        await t.click(editor, "document.querySelector('.panel-more')")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Énzyme"])
        await t.click(editor, "document.querySelector('.panel-from')")
        try await t.wait("where it is defined") { t.w.active?.path == "BIO/Cells" }
    },
    test("Panel", "words that share a meaning are listed apart") { t in
        try t.put("MATH/Terms.md", "One-to-one|Injective:: no two inputs share an output\n")
        let editor = try await t.open("MATH/N", "An injective map.\nOnto|Surjective:: every output is reached\n\nend")
        try await t.wait("the definitions") { await t.count(editor, ".md-term") == 1 }
        await t.key("l", 37, [.command, .option]); await t.pause(200)
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Injective", "Onto", "Surjective"], "only the word that is used, and both that are defined here")
        t.equal(await texts(t, editor, ".panel-term .panel-meaning"), ["no two inputs share an output", "every output is reached", "every output is reached"])
        if let page = await t.pagePicture(editor) { t.save(page, "panel-shared") }
        await t.click(editor, "document.querySelectorAll('.panel-scope button')[1]")
        t.equal(await texts(t, editor, ".panel-term .card-names"), ["Injective", "One-to-one", "Onto", "Surjective"])
        await t.click(editor, "document.querySelector('.panel-from')")
        try await t.wait("where it is defined") { t.w.active?.path == "MATH/Terms" }
    },
    test("Panel", "definitions follow what is typed, and + starts one") { t in
        let editor = try await t.open("N", "a kernel\n\nend")
        t.w.perform(.definitions); await t.pause(150)
        t.equal(await t.count(editor, ".panel-term"), 0); t.equal(await t.count(editor, ".panel-empty"), 1)
        await t.cursor(editor, 4)
        await t.click(editor, "document.querySelector('.panel-add')")
        await t.type("sent to zero")
        t.equal(await t.text(editor), "a kernel\nKernel:: sent to zero\n\nend")
        try await t.wait("it in the panel") { await texts(t, editor, ".panel-term .panel-meaning") == ["sent to zero"] }
        try t.put("Other.md", "End:: the last line")
        try await t.wait("one from another note") { await texts(t, editor, ".panel-term .card-names") == ["End", "Kernel"] }
        t.w.settings.value.definitions = false; await t.pause(200)
        t.expect(!t.w.definitionsShown && !t.w.canPerform(.definitions), "")
        t.equal(await t.count(editor, "#panel[hidden]"), 1, "the panel goes away")
        t.w.settings.value.definitions = true; await t.pause(200)
        t.equal(await t.count(editor, "#panel[hidden]"), 0, "and comes back")
    },
    test("Panel", "long meanings are cut short, and many terms come in parts") { t in
        try t.put("Terms.md", (0..<150).map { "Word\(["a", "b", "c"][$0 % 3])x\($0):: meaning \($0)" }.joined(separator: "\n") + "\nLong one:: " + String(repeating: "word ", count: 400) + "\nNumbered::\n$$x \\label{a}$$\n")
        let editor = try await t.open("N", "A long one, numbered")
        t.w.perform(.definitions)
        try await t.wait("the terms") { await t.count(editor, ".panel-term") == 2 }
        t.equal(await texts(t, editor, ".panel-rest"), ["Show all"])
        t.equal(await t.count(editor, "#panel .katex-tag"), 0, "a meaning by itself can't say what number an equation has")
        let short = await t.js(editor, "return document.querySelector('.panel-meaning').offsetHeight") as? Int ?? 0
        await t.click(editor, "document.querySelector('.panel-rest')")
        t.expect((await t.js(editor, "return document.querySelector('.panel-meaning').offsetHeight") as? Int ?? 0) > short * 2, "opens")
        t.equal(await texts(t, editor, ".panel-rest"), ["Show less"])
        await t.click(editor, "document.querySelectorAll('.panel-scope button')[1]")
        t.equal(await t.count(editor, ".panel-term"), 60)
        await t.js(editor, "document.querySelector('.panel-more').click()")
        t.equal(await t.count(editor, ".panel-term"), 120)
    },
    test("Panel", "a long note still types quickly with it open") { t in
        try t.put("Terms.md", (0..<600).map { "Term\(["a", "b", "c"][$0 % 3])x\($0):: meaning $x_{\($0)}$" }.joined(separator: "\n"))
        let editor = try await t.open("Long", (0..<3000).map { $0 % 30 == 0 ? "# Heading \($0)" : $0 % 30 == 5 ? "$$a_{\($0)} \\label{e\($0)}$$" : "line \($0) with termax\($0 % 600 / 3 * 3) and [#e\($0 / 30 * 30 + 5)]" }.joined(separator: "\n"))
        try await t.wait("the terms", 20) { await t.count(editor, ".md-term") > 5 }
        let type = "const n = 20, t = performance.now(); for (let i = 0; i < n; i++) v.dispatch({changes: {from: 100, insert: 'x'}, userEvent: 'input.type'}); return (performance.now() - t) / n"
        let closed = await t.js(editor, type) as? Double ?? 999
        for (panel, redraw) in [(Command.outline, "memo.setOutline(false); memo.setOutline(true)"), (.definitions, "memo.setPanel({kind: ''}); memo.setPanel({kind: 'definitions'})")] {
            t.w.perform(panel); await t.pause(400)
            let open = await t.js(editor, type) as? Double ?? 999
            let drawing = await t.js(editor, "const t = performance.now(); \(redraw); return performance.now() - t") as? Double ?? 999
            print("note\ta key in 3000 lines: \(closed) ms, with the \(panel.rawValue) \(open) ms, and drawing that \(drawing) ms")
            t.expect(open < closed + 20 && drawing < 400, "\(panel.rawValue): a key took \(open) ms, and \(closed) ms with the panel closed; drawing it \(drawing) ms")
        }
    },
    test("Panel", "it stays as wide and as open as it was, through a relaunch") { t in
        var editor = try await t.open("N", "# A\nKernel:: k\nend")
        t.w.perform(.definitions); await t.pause(150)
        await t.js(editor, "const s = document.querySelector('.panel-order'); s.value = 'note'; s.dispatchEvent(new Event('change'))")
        await t.js(editor, "const g = document.querySelector('.panel-grip'); g.setPointerCapture = () => {}; const x = g.getBoundingClientRect().left; for (const [n, d] of [['down', 0], ['move', -60], ['up', -60]]) g.dispatchEvent(new PointerEvent('pointer' + n, {clientX: x + d, pointerId: 1, bubbles: true}))")
        await t.pause(100)
        t.equal(t.w.panelWidth, 340)
        await t.quit(); t.launch()
        editor = t.w.active!
        try await t.wait("the editor") { editor.isReady }
        await t.pause(150)
        t.expect(t.w.showsDefinitions, "open")
        t.equal(await t.js(editor, "return [String(document.getElementById('panel').offsetWidth), document.querySelector('.panel-order').value]") as? [String], ["340", "note"])
    },
    test("Panel", "it looks right, light and dark, and in a narrow window") { t in
        try t.put("PHYS/Terms.md", "Work, $W$:: the energy a force moves, $W = \\int F \\cdot dx$\nMomentum, $p$::\n$$\np = mv\n$$\n")
        let editor = try await t.open("PHYS/Energy", "# Energy\nThe **work** done on a body changes its momentum $p$, by [#kinetic].\n\n$$\nK = \\frac{1}{2} m v^2 \\label{kinetic}\n$$\n\n## Potential energy\nNear the ground, $U = mgh$.\n\n$$\n\\begin{align}\nE &= K + U \\label{total} \\\\\n  &= \\frac{p^2}{2m} + mgh\n\\end{align}\n$$\n\n### Springs\nAs in [#total], the total stays the same.\n\n# Power\nPower:: work per unit of time\n\nend")
        try await t.wait("the definitions") { await t.count(editor, ".md-term") > 1 }
        await t.blur(editor)
        t.w.perform(.definitions)
        await t.pause(300)
        let sizes = await t.js(editor, "const p = document.getElementById('panel').getBoundingClientRect(); return [...document.querySelectorAll('#panel *')].filter((e) => { const r = e.getBoundingClientRect(); return r.width && (r.right > p.right + 0.5 || r.left < p.left - 4.5); }).map((e) => e.className + ' ' + e.getBoundingClientRect().width + ' ' + getComputedStyle(e).minWidth)") as? [String] ?? ["?"]
        t.equal(sizes, [], "everything in the panel fits in it")
        for dark in [false, true] {
            t.w.settings.value.appearance = dark ? .dark : .light
            await t.pause(300)
            if let window = t.windowPicture() { t.save(window, "panel-\(dark ? "dark" : "light")") }
        }
        t.window.setContentSize(NSSize(width: 620, height: 500)); await t.pause(300)
        t.w.panelWidth = 480; await t.pause(150)
        let fits = await t.js(editor, "const p = document.getElementById('panel').getBoundingClientRect(); return p.right <= innerWidth && document.getElementById('scroll').offsetWidth >= innerWidth / 2 - 1") as? Bool
        t.equal(fits, true, "the note keeps half the room")
        if let window = t.windowPicture() { t.save(window, "panel-narrow") }
        t.window.setContentSize(NSSize(width: 1120, height: 760))
    },
]
#endif
