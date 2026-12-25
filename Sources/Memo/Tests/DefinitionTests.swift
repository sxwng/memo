#if MEMO_TESTS
import AppKit

/// Rests the pointer on what `find` (a JavaScript expression) gives, and returns the card's text, or "" when none comes.
@MainActor private func hover(_ t: TestApp, _ editor: EditorController, _ find: String, wait: Int = 500) async -> String {
    await t.js(editor, """
        const e = \(find); if (!e) throw new Error("nothing to hover");
        const r = e.getClientRects()[0] ?? e.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
        for (const n of [0, 1]) document.dispatchEvent(new MouseEvent("mousemove", {screenX: x + n, screenY: y, clientX: x, clientY: y, bubbles: true}));
        e.dispatchEvent(new MouseEvent("mouseover", {clientX: x, clientY: y, bubbles: true}));
        """)
    await t.pause(wait)
    return await card(t, editor)
}
@MainActor private func card(_ t: TestApp, _ editor: EditorController) async -> String {
    await t.js(editor, "const c = document.getElementById('card'); if (!c) return ''; const d = c.cloneNode(true); d.querySelectorAll('.katex-mathml').forEach((m) => m.remove()); return [...d.children].map((p) => p.textContent.trim()).join(' | ')") as? String ?? ""
}
private let word = "[...document.querySelectorAll('.md-term')].find((e) => e.textContent == '%')"
@MainActor private func terms(_ t: TestApp, _ editor: EditorController) async -> [String] {
    await t.js(editor, "return [...document.querySelectorAll('.md-term')].map((e) => (e.dataset.first != null ? '!' : '') + e.textContent)") as? [String] ?? []
}
@MainActor private func symbols(_ t: TestApp, _ editor: EditorController) async -> [String] {
    await t.js(editor, "return [...document.querySelectorAll('.katex [data-term]')].map((e) => e.textContent)") as? [String] ?? []
}

@MainActor let definitionTests: [TestCase] = [
    test("Definitions", "resting on a word shows its meaning, and a click goes to it") { t in
        try t.put("MATH/Week 1.md", String(repeating: "x\n", count: 100) + "Eigenvalue, $\\lambda$:: a number with $Av = \\lambda v$, see [Week 2]\n    for some **nonzero** $v$\nplain\n")
        try t.put("MATH/Week 2.md", "w")
        let editor = try await t.open("MATH/Week 9", "The eigenvalues of `eigenvalue` and $\\lambda^2 + x$.\n\nend")
        try await t.wait("the definitions") { await terms(t, editor) == ["!eigenvalues"] }
        await t.blur(editor)
        t.equal(await symbols(t, editor), ["λ"])
        let shown = await hover(t, editor, word.replacingOccurrences(of: "%", with: "eigenvalues"))
        t.equal(shown, "Eigenvalue, λ | a number with Av=λv, see Week 2for some nonzero v | MATH › Week 1")
        t.equal(await hover(t, editor, "document.querySelector('.katex [data-term]')"), shown, "the symbol means the same")
        await t.click(editor, "document.querySelector('.card-foot button')")
        try await t.wait("the note") { t.w.active?.path == "MATH/Week 1" && t.w.active?.isReady == true }
        await t.pause(400)
        let line = await t.js(t.w.active!, "const s = v.state.selection.main.head, c = v.coordsAtPos(s); return [v.state.doc.lineAt(s).number, c.top > 0 && c.top < innerHeight]") as? [Any]
        t.expect(line?[0] as? Int == 101 && line?[1] as? Bool == true, "\(line ?? [])")
        t.equal(await card(t, editor), "", "and the card is gone")
        // A link in the card is followed from the note the card is about.
        t.w.activate(t.w.tabs[0].id)
        _ = await hover(t, editor, word.replacingOccurrences(of: "%", with: "eigenvalues"))
        await t.click(editor, "document.querySelector('.card-body .md-link')")
        try await t.wait("the linked note") { t.w.active?.path == "MATH/Week 2" }
    },
    test("Definitions", "turned off, :: is only text, in the note, its PDF and the menu") { t in
        try t.put("Other.md", "Image:: what comes out\n")
        let source = "Kernel, $k$:: what is sent to zero\n\nThe kernel, the image and $k + 1$.\n\n| kernel |\n| --- |\n| $k$ |\n\nend"
        let editor = try await t.open("N", source), kernel = word.replacingOccurrences(of: "%", with: "kernel")
        try await t.wait("the definitions") { await terms(t, editor).contains("!image") }
        await t.blur(editor)
        let before = await terms(t, editor), marked = await symbols(t, editor)
        t.expect(await hover(t, editor, kernel) != "", "on to begin with")
        t.expect(t.w.canPerform(.definition), "")
        t.w.settings.value.definitions = false
        await t.pause(200)
        t.equal(await card(t, editor), "", "an open card goes away")
        t.equal(await terms(t, editor), []); t.equal(await symbols(t, editor), [])
        t.equal(await t.count(editor, ".md-defined"), 0)
        t.expect((await t.js(editor, "return document.querySelector('.cm-line').textContent") as? String ?? "").contains(":: what"), "both colons show")
        t.expect(!t.w.canPerform(.definition), "the command is off too")
        t.equal(await t.text(editor), source, "the note is as it was")
        let html = await t.js(editor, "return memo.exportHTML()") as? String ?? ""
        t.expect(html.contains(":: what") && !html.contains("md-defined"), html)
        // A note opened, and a definition written, while it is off.
        try await t.open("M", "The kernel.\n\nImage:: b\n\nend")
        await t.pause(300)
        t.equal(await terms(t, t.w.active!), [])
        t.w.settings.value.definitions = true
        try await t.wait("them again") { await terms(t, editor) == before }
        t.equal(await symbols(t, editor), marked)
        t.expect(!(await terms(t, t.w.active!)).isEmpty, "in the other note too")
    },
    test("Definitions", "the card waits, stays under the pointer, and keeps away while typing") { t in
        let editor = try await t.open("N", "Kernel:: what is sent to zero\n\nThe kernel here.\n\nend")
        await t.blur(editor)
        let kernel = word.replacingOccurrences(of: "%", with: "kernel")
        t.equal(await hover(t, editor, kernel, wait: 100), "", "not at once")
        await t.pause(400)
        t.equal(await card(t, editor), "Kernel | what is sent to zero | This note")
        await t.js(editor, "document.querySelector('#title').dispatchEvent(new MouseEvent('mouseover', {bubbles: true})); await new Promise((r) => setTimeout(r, 100)); document.querySelector('.card-body').dispatchEvent(new MouseEvent('mouseover', {bubbles: true}))")
        await t.pause(400)
        let kept = await card(t, editor)
        t.expect(kept != "", "moving onto the card keeps it")
        await t.js(editor, "document.querySelector('#title').dispatchEvent(new MouseEvent('mouseover', {bubbles: true}))")
        await t.pause(400)
        t.equal(await card(t, editor), "", "leaving closes it")
        _ = await hover(t, editor, kernel)
        await t.js(editor, "v.focus()")
        await t.press(TestApp.escape)
        t.equal(await card(t, editor), "", "Escape closes it")
        await t.cursor(editor, 47)
        _ = await hover(t, editor, kernel, wait: 50)
        await t.type("a")
        await t.js(editor, "\(kernel).dispatchEvent(new MouseEvent('mouseover', {bubbles: true}))")
        await t.pause(500)
        t.equal(await card(t, editor), "", "typing isn't asking")
        await t.js(editor, "const e = \(kernel); document.dispatchEvent(new MouseEvent('mousemove', {screenX: 5, bubbles: true})); e.dispatchEvent(new MouseEvent('mouseover', {bubbles: true, buttons: 1}))")
        await t.pause(500)
        t.equal(await card(t, editor), "", "nor is selecting")
    },
    test("Definitions", "words work in every course, symbols only in their own") { t in
        try t.put("STATS/A.md", "Normal, $\\sigma$:: the spread"); try t.put("PHYS/B.md", "$\\sigma$:: conductivity"); try t.put("PHYS/Sub/C.md", "Normal:: at a right angle")
        try t.put("PHYS/N.md", "normal $\\sigma$"); try t.put("CS/N.md", "normal $\\sigma$")
        for (path, wanted, sigma) in [("PHYS/N", "Normal | at a right angle | PHYS › Sub › CAlso inSTATS › A", "σ | conductivity | PHYS › B"), ("CS/N", "Normal, σ | the spread | STATS › AAlso inPHYS › Sub › C", "")] {
            let editor = try await t.open(path)
            try await t.wait("the definitions") { await terms(t, editor) == ["!normal"] }
            await t.blur(editor)
            t.equal(await hover(t, editor, "document.querySelector('.md-term')"), wanted)
            if sigma.isEmpty { t.equal(await symbols(t, editor), [], "σ isn't defined in this course") } else { t.equal(await hover(t, editor, "document.querySelector('.katex [data-term]')"), sigma) }
        }
    },
    test("Definitions", "a whole equation, and a symbol in it, each have their card") { t in
        let editor = try await t.open("N", "Pythagoras:: $a^2 + b^2 = c^2$\n$c$:: the long side\n\nUse $a^2+b^2=c^2$ and\n\n$$\na^2 + b^2 = c^2\n$$\n\nend")
        await t.blur(editor)
        for place in ["document.querySelectorAll('.md-math .katex[data-term]')[1]", "document.querySelector('.md-math-block .katex[data-term]')"] {
            let whole = await hover(t, editor, place + " ?? document.querySelector('.md-math .katex[data-term]')")
            t.expect(whole.hasPrefix("Pythagoras |"), whole)
            t.equal(await hover(t, editor, "(\(place) ?? document.querySelector('.md-math .katex[data-term]')).querySelector('[data-term]')"), "c | the long side | This note")
        }
        await t.click(editor, "document.querySelector('.md-math-block')")
        let editing = await t.count(editor, ".md-math-lines")
        t.expect(editing > 0, "a click still edits the equation")
    },
    test("Definitions", "marks don't change how anything is laid out") { t in
        let text = "The kernel of $x_i^2 + \\sum_{i=1}^n f'(x) \\otimes V^2_f$ is a kernel\n\n$$\n\\int_0^1 x_i \\, dx = \\frac{n}{f}\n$$\n\n| kernel $x_i$ |\n| --- |\n| n $n$ |\n\nend"
        let editor = try await t.open("A/N", text)
        await t.blur(editor)
        let measure = "return [...document.querySelectorAll('.md-math, .md-math-block, .katex-html span, td, th, .cm-line')].filter((e) => !e.closest('.katex-html') || (e.firstChild?.nodeType == 3 && !e.children.length)).map((e) => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map((n) => n.toFixed(1)).join(' '); }).slice(0, 400)"
        let sizes = "return ['.md-math', '.md-math-block', '.md-table', '.cm-content'].map((s) => { const r = document.querySelector(s).getBoundingClientRect(); return [r.width, r.height].map((n) => n.toFixed(2)).join('x'); })"
        let before = await t.js(editor, sizes) as? [String] ?? [], places = await t.js(editor, measure) as? [String] ?? []
        try t.put("A/Terms.md", "Kernel:: k\n$x_i$:: x\n$\\sum$, $\\int$:: s\n$n$, $f$, $V$, $\\otimes$, $=$:: y")
        try await t.wait("the marks") { await symbols(t, editor).count > 8 }
        t.equal(await t.js(editor, sizes) as? [String] ?? [], before)
        t.equal((await t.js(editor, measure) as? [String] ?? []).count, places.count)
        t.equal(await t.js(editor, measure) as? [String] ?? [], places)
        t.equal([await t.count(editor, "th .md-term"), await t.count(editor, "td .katex [data-term]")], [1, 1], "in tables as well")
        if let page = await t.pagePicture(editor) { t.save(page, "terms") }
    },
    test("Definitions", "a definition line shows a bold name and one colon, and its symbols where the cursor is") { t in
        let editor = try await t.open("N", "Slope, $m$:: how steep a line is\n- Rate :: a slope over time\nstd::vector and `a:: b`\n\nThe rate and the slope and slope.\n# More\nslope\n\nend")
        await t.blur(editor)
        let text = await t.visible(editor)
        t.expect(text.contains(": how steep") && !text.contains(":: how") && text.contains("Rate: a slope") && text.contains("std::vector"), text)
        t.equal(await t.count(editor, ".md-defined"), 2)
        t.equal(await terms(t, editor), ["!slope", "!rate", "slope", "slope", "!slope"], "underlined at the first use under each heading")
        await t.cursor(editor, 12)
        let raw = await t.visible(editor)
        t.expect(raw.contains(":: how steep"), "the symbols show")
    },
    test("Definitions", "changes show up at once here, and in other notes once saved") { t in
        try t.put("A.md", "Kernel:: old meaning")
        let editor = try await t.open("B", "the kernel and the image\n\nend")
        try await t.wait("the term") { await terms(t, editor) == ["!kernel"] }
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: '\\nImage:: what comes out'}})")
        t.equal(await terms(t, editor), ["!kernel", "!image"])
        try t.put("A.md", "Kernel:: new meaning")
        await t.blur(editor)
        try await t.wait("the new meaning") { await hover(t, editor, "document.querySelector('.md-term')") == "Kernel | new meaning | A" }
        t.w.rename(.note("A"), to: "Algebra")
        try await t.wait("the new name") { t.has("Algebra.md") }
        try await t.wait("the renamed note") { await hover(t, editor, "document.querySelector('.md-term')").hasSuffix("| Algebra") }
        t.w.trash(.note("Algebra"))
        try await t.wait("the term to go") { await terms(t, editor) == ["!image"] }
    },
    test("Definitions", "the shortcut defines a term, or shows what it means") { t in
        let editor = try await t.open("N", "a linear map\nis nice\n\n## Next\n- one $\\lambda + 1$\n    - two\n- three\n\nend")
        @MainActor func command() async { await t.key("d", 2, [.command, .shift]); await t.pause(150) }
        await t.cursor(editor, 2, to: 12)
        await command(); await t.type("keeps lines")
        t.equal(await t.text(editor), "a linear map\nis nice\nLinear map:: keeps lines\n\n## Next\n- one $\\lambda + 1$\n    - two\n- three\n\nend")
        await t.cursor(editor, 5)
        await command()
        t.equal(await card(t, editor), "Linear map | keeps lines | This note")
        await t.press(TestApp.escape)
        t.equal(await card(t, editor), "")
        let lambda = (await t.text(editor) as NSString).range(of: "\\lambda")
        await t.cursor(editor, lambda.location, to: lambda.location + lambda.length)
        await command(); await t.type("a number")
        let defined = await t.text(editor)
        t.expect(defined.contains("- three\n$\\lambda$:: a number\n\nend"), defined)
        await t.cursor(editor, lambda.location + 3)
        await command()
        t.equal(await card(t, editor), "λ | a number | This note")
        let head = (await t.text(editor) as NSString).range(of: "Linear map::").location
        await t.cursor(editor, head + 3)
        await command()
        t.equal(await t.js(editor, "return v.state.selection.main.head") as? Int, head + 13, "on the name itself, it goes to the meaning")
        let before = await t.text(editor), code = try await t.open("C", "```python\nx = 1\n```\n")
        await t.cursor(code, 11); await command()
        t.equal(await t.text(code), "```python\nx = 1\n```\n", "not in code")
        t.equal(await t.text(editor), before)
    },
    test("Definitions", "meanings with images, graphs and equations fit in the window") { t in
        _ = try FileManager.default.copyItem(at: t.image("p.png", width: 900), to: t.file("imgs/p.png"))
        try t.put("T.md", "Parabola::\n```graph\ny = x^2\n```\n![](imgs/p.png)\nLong one:: " + String(repeating: "word ", count: 600) + "\nChain rule:: how rates combine\n$$\n\\frac{dy}{dx} = \\frac{dy}{du} \\cdot \\frac{du}{dx}\n$$\n")
        let editor = try await t.open("N", "parabola and a long one\n" + String(repeating: "\n", count: 8) + "The chain rule")
        try await t.wait("the terms") { await terms(t, editor).count == 3 }
        await t.blur(editor)
        for (name, dark) in [("parabola", false), ("long one", true), ("chain rule", false), ("chain rule", true)] {
            t.w.settings.value.appearance = dark ? .dark : .light
            await t.pause(100)
            let shown = await hover(t, editor, word.replacingOccurrences(of: "%", with: name))
            t.expect(shown != "", name)
            let inside = await t.js(editor, "const r = document.getElementById('card').getBoundingClientRect(); const f = document.querySelector('.card-foot').getBoundingClientRect(), b = document.querySelector('.card-body'), edge = b.getBoundingClientRect().left + b.clientWidth; for (const line of b.querySelectorAll('.md-line')) { const g = document.createRange(); g.selectNodeContents(line); for (const c of g.getClientRects()) if (c.right > edge + 6) return false; } return r.left >= 0 && r.top >= 0 && r.right <= innerWidth && r.bottom <= innerHeight && r.height > 40 && f.bottom <= r.bottom") as? Bool
            t.equal(inside, true, name)
            if name == "parabola" { t.equal([await t.count(editor, "#card .memo-graph"), await t.count(editor, "#card .md-image")], [1, 1], "the graph and the image") }
            if let page = await t.pagePicture(editor) { t.save(page, "card-\(name.replacingOccurrences(of: " ", with: "-"))-\(dark ? "dark" : "light")") }
        }
    },
    test("Definitions", "other notes see the same definitions as the note itself") { t in
        let text = "One a, $x$ :: first\n    more\n\n    still\n\nnot\nTwo b:: second\nThree c::\n$$\ny\n$$\n- Four d:: 4\n    Five e:: 5\n```\nNo f:: x\n\nNo f:: x\n```\n$$\nNo g:: x\n$$\nstd::vector `No h:: x` a:::b\nSix i:: 6\n```graph\ny = x\n\nz = 1\n```\nafter\n# No j:: x\n| No k:: x |\nSeven m|Eight n, $z$:: both\n    of them\nLast l::"
        try t.put("A.md", text)
        t.w.settings.value.savePictures = true
        let own = try await t.open("A"), other = try await t.open("B", "x")
        try await t.wait("the graph's picture") { t.w.links.definitions.contains { $0.source.contains("a_graph1.png") } } // Memo adds it to the note
        await t.pause(300)
        let list = "return memo.test.definitions().map((d) => [d.names.join(','), String(d.line), String(d.last), d.body])"
        let here = await t.js(own, list) as? [[String]] ?? [], there = await t.js(other, list) as? [[String]] ?? []
        t.equal(here, there)
        t.equal(here.map { $0[0] }, ["One a,$x$", "Two b", "Three c", "Four d", "Five e", "Six i", "Seven m", "Eight n,$z$", "Last l"])
    },
    test("Definitions", "a long note with many definitions still types quickly") { t in
        let editor = try await t.open("Long", (0..<4000).map { "line \($0) with termaaa and termbca and $a_{\($0 % 1500)}^2$ and more words" }.joined(separator: "\n"))
        let key = "const n = 20, t = performance.now(); for (let i = 0; i < n; i++) v.dispatch({changes: {from: 100, insert: 'x'}, userEvent: 'input.type'}); return (performance.now() - t) / n"
        let without = await t.js(editor, key) as? Double ?? 999
        try t.put("Terms.md", (0..<1500).map { "Term\(String(UnicodeScalar(97 + $0 % 26)!))\(String(UnicodeScalar(97 + $0 / 26 % 26)!))\(String(UnicodeScalar(97 + $0 / 676)!)), $a_{\($0)}$:: meaning \($0)" }.joined(separator: "\n"))
        try await t.wait("the terms", 20) { await t.count(editor, ".md-term") > 10 }
        let with = await t.js(editor, key) as? Double ?? 999
        print("note\ta key in 4000 lines: \(without) ms, and \(with) ms with 1500 definitions")
        t.expect(with < without + 20, "each key took \(with) ms, and \(without) ms without definitions")
    },
]
#endif
