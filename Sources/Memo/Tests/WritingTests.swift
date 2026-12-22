#if MEMO_TESTS
import AppKit

/// Spec 2 (Notes): text formatting as it shows on the page, typing with real keys, tables, math, links and saving.
/// The rules of the syntax itself are tested in web/test.
@MainActor let writingTests: [TestCase] = [
    test("Writing", "each style shows, and its symbols hide until the cursor is there") { t in
        let editor = try await t.open("N", "*it* **bo** __un__ ==hi== ~~st~~ `co`\n\nend")
        await t.blur(editor)
        t.equal(String(await t.visible(editor).prefix(17)), "it bo un hi st co")
        t.equal(await t.css(editor, ".md-em", "font-style"), "italic")
        t.expect(Int(await t.css(editor, ".md-strong", "font-weight")) ?? 0 >= 600, "bold")
        t.expect(await t.css(editor, ".md-underline", "text-decoration-line") == "underline", "underline")
        t.expect(await t.css(editor, ".md-highlight", "background-color") != "rgba(0, 0, 0, 0)", "highlight")
        await t.cursor(editor, 7)
        let shown = await t.visible(editor)
        t.expect(shown.hasPrefix("it **bo** un"), "only the symbols at the cursor show: \(shown)")
    },
    test("Writing", "highlights have colors, chosen from a list after == or by the button") { t in
        let editor = try await t.open("N", "")
        @MainActor func listed() async -> [String] { await t.js(editor, "return [...document.querySelectorAll('.cm-tooltip-autocomplete li')].map((e) => e.textContent)") as? [String] ?? [] }
        await t.type("a ==")
        try await t.wait("the colors") { await listed().count == 6 }
        t.equal(await listed(), HighlightColor.allCases.map(\.label), "the page and the app have the same colors")
        await t.pause(150)
        for _ in 1...5 { await t.press(TestApp.down) }
        if let p = t.windowPicture() { t.save(p, "highlight-list") }
        await t.type("\n")
        t.equal(await t.text(editor), "a ==🟢==", "with the closing symbols")
        await t.type("one two== b")
        t.equal(await t.text(editor), "a ==🟢one two== b", "which are typed over")
        t.equal(await listed(), [], "ending a highlight offers nothing")
        await t.type(" ==plain== c")
        t.equal(await t.text(editor), "a ==🟢one two== b ==plain== c", "typing on ignores the list")
        await t.blur(editor)
        t.equal(await t.visible(editor), "a one two b plain c", "the dot is hidden")
        let green = await t.css(editor, ".hl-green", "background-color"), yellow = await t.css(editor, ".md-highlight:not(.hl-green)", "background-color")
        t.expect(green != yellow, "its own color")
        await t.cursor(editor, 8)
        t.expect((await t.visible(editor)).hasPrefix("a ==🟢one two== b plain"), "and shows with the cursor in it")
        // The button's menu, and the shortcut, which goes on in the same color.
        t.w.highlight(.blue); await t.pause(80)
        t.equal(await t.text(editor), "a ==🔵one two== b ==plain== c")
        t.equal(t.w.settings.value.highlightColor, .blue)
        await t.js(editor, "v.dispatch({selection: {anchor: v.state.doc.length}})")
        await t.type(" word"); await t.pause(100)
        await t.key("h", 4, [.command, .shift]); await t.pause(80)
        let blue = await t.text(editor)
        t.expect(blue.hasSuffix("c ==🔵word=="), blue)
        await t.key("h", 4, [.command, .shift]); await t.pause(80)
        t.expect((await t.text(editor)).hasSuffix("c word"), "again takes it away")
        await t.cursor(editor, 8)
        t.w.highlight(nil); await t.pause(80)
        t.equal(await t.text(editor), "a one two b ==plain== c word")
        t.equal(t.w.settings.value.highlightColor, .blue, "removing isn't a color")
        // Code offers nothing.
        let code = try await t.open("C", "```python\n\n```")
        await t.cursor(code, 10)
        await t.type("a ==")
        await t.pause(400)
        t.equal(await t.count(code, ".cm-tooltip-autocomplete"), 0)
    },
    test("Writing", "headings come in three sizes") { t in
        let editor = try await t.open("N", "# one\n## two\n### three\nplain")
        await t.blur(editor)
        var sizes: [Double] = []
        for line in [".md-h1", ".md-h2", ".md-h3", ".cm-line:last-child"] { sizes.append(Double(await t.css(editor, line, "font-size").dropLast(2)) ?? 0) }
        t.expect(sizes[0] > sizes[1] && sizes[1] > sizes[2] && sizes[2] > sizes[3], "\(sizes)")
        t.expect(!(await t.visible(editor)).contains("#"), "hashes should hide")
    },
    test("Writing", "every list form shows as a list") { t in
        let editor = try await t.open("N", "- a\n* b\n1. c\n1) d\n(1) e\n[1] f\n[-] g\n[x] h\n- [ ] i\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-bullet"), 2)
        t.equal(await t.count(editor, ".md-item"), 9)
        t.equal(await t.count(editor, ".md-box"), 3)
        t.equal(await t.count(editor, ".md-box.on"), 1)
    },
    test("Writing", "clicking a checkbox ticks and unticks it") { t in
        let editor = try await t.open("N", "[-] a\n- [ ] b\n\nend")
        await t.click(editor, "document.querySelectorAll('.md-box')[0]")
        await t.click(editor, "document.querySelectorAll('.md-box')[1]")
        t.equal(await t.text(editor), "[x] a\n- [x] b\n\nend")
        await t.click(editor, "document.querySelectorAll('.md-box')[0]")
        await t.click(editor, "document.querySelectorAll('.md-box')[1]")
        t.equal(await t.text(editor), "[-] a\n- [ ] b\n\nend")
    },
    test("Writing", "Return on an empty bullet steps back a level, then removes the bullet, without a new line") { t in
      for math in [false, true] {
        t.w.settings.value.autoMath = math // Return goes another way with typed math on
        let editor = try await t.open("N", "")
        await t.js(editor, "v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: '' } })")
        await t.type("- a\n")
        await t.press(TestApp.tab)
        t.equal(await t.text(editor), "- a\n    - ")
        await t.type("\n")
        t.equal(await t.text(editor), "- a\n- ", "back a level")
        await t.type("\n")
        t.equal(await t.text(editor), "- a\n", "the bullet is gone and the cursor stays on its line")
        await t.type("b")
        t.equal(await t.text(editor), "- a\nb")
        // With the cursor at the start of an empty item too, as a click there can put it.
        for (start, want) in [("1. a\n2. ", "1. a\n"), ("- [ ] a\n- [ ] ", "- [ ] a\n")] {
            await t.js(editor, "v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: s }, selection: { anchor: s.length - (s.endsWith('2. ') ? 3 : 6) } }); v.focus()", ["s": start])
            await t.type("\n")
            t.equal(await t.text(editor), want, start)
        }
      }
    },
    test("Writing", "typing in front of an equation never draws over it") { t in
        t.w.settings.value.autoMath = true
        /// How many spots differ between the page as it is and the page drawn afresh: what wasn't redrawn.
        func stale(_ editor: EditorController) async -> Int {
            guard let before = await t.pagePicture(editor) else { return -1 }
            await t.js(editor, "const c = v.contentDOM; c.style.display = 'none'; c.offsetHeight; c.style.display = ''; await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))")
            guard let after = await t.pagePicture(editor), after.pixelsWide == before.pixelsWide else { return -1 }
            var differ = 0
            for x in stride(from: 0, to: before.pixelsWide, by: 2) {
                for y in stride(from: 0, to: min(before.pixelsHigh, 400), by: 2) where before.colorAt(x: x, y: y) != after.colorAt(x: x, y: y) { differ += 1 }
            }
            return differ
        }
        let edge = "({ getBoundingClientRect() { const r = document.querySelector('.md-math').getBoundingClientRect(); return { left: r.left - 3, width: 0, top: r.top, height: r.height }; } })"
        let left = ("\u{f702}", UInt16(123))
        var n = 0
        for (start, how) in [("- a $x = b$", "after a"), ("a $x = b$", "after a"), ("- $x = b$", "click on, left"), ("- $x = b$", "click before"), ("1. $x = b$ and $y$", "after a")] {
            n += 1
            let editor = try await t.open("N\(n)", start)
            await t.blur(editor)
            await t.pause(150)
            switch how {
            case "after a": await t.js(editor, "v.dispatch({ selection: { anchor: v.state.doc.toString().indexOf('$') - (v.state.doc.toString().includes('a $') ? 1 : 0) } }); v.focus()")
            case "click on": await t.click(editor, "document.querySelector('.md-math')")
            case "click on, left": await t.click(editor, "document.querySelector('.md-math')"); await t.press(left); await t.press(left); await t.press(left)
            default: await t.click(editor, edge)
            }
            await t.type("where")
            await t.pause(200)
            let text = await t.text(editor), wrong = await stale(editor)
            t.expect(text.contains("where"), "\(start), \(how): typed into the note: \(text)")
            t.expect(wrong == 0, "\(start), \(how): \(wrong) spots weren't redrawn (\(text))")
            if let page = await t.pagePicture(editor) { t.save(page, "math-typing-\(n)") }
        }
    },
    test("Writing", "a click on any line puts the cursor on that line") { t in
        // Graphs, a diagram, equations and lists in a row: each block above a line must be measured right, or clicks
        // land on the wrong line, more so the further down they are.
        let graph = "```graph\ny=x^2\n```\n"
        let diagram = "```diagram\na: One {blue}\nb: Two\na -> b\n```\n"
        let part = "## Part\n\ndefined by\n$$\\sigma(z)=\\frac{1}{2}$$\n" + graph + "- first item\n- second item with $x$\n    - deeper\n\n"
        let text = "Intro\n\n" + diagram + "after the diagram\n\n" + part + part + part + "end"
        t.w.settings.value.savePictures = true
        let editor = try await t.open("N", text)
        try await t.wait("the picture's line") { await t.text(editor).contains("![Graph]") }
        await t.pause(1500)
        let lines = (await t.text(editor)).components(separatedBy: "\n")
        // Lines shown as themselves: not those in blocks shown as something else.
        let plain = await t.js(editor, "const out = []; for (let n = 1; n <= v.state.doc.lines; n++) { const l = v.state.doc.line(n); if (memo.test.blocksIn(v.state, l.from, l.to).length == 0) out.push(n); } return out") as? [Int] ?? []
        for (number, line) in lines.enumerated() where plain.contains(number + 1) && !line.hasPrefix("![") {
          for across in [30, 250] {
            // The middle of the line as drawn, at two places along it.
            let find = "({ getBoundingClientRect() { const c = v.coordsAtPos(v.state.doc.line(\(number + 1)).from, 1); const r = v.contentDOM.getBoundingClientRect(); return { left: r.left + \(across), width: 0, top: (c.top + c.bottom) / 2, height: 0 }; } })"
            await t.js(editor, "const b = v.lineBlockAt(v.state.doc.line(\(number + 1)).from); v.dispatch({ effects: v.constructor.scrollIntoView(b.from, { y: 'center' }) }); await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)))")
            await t.click(editor, find)
            let at = await t.js(editor, "return v.state.doc.lineAt(v.state.selection.main.head).number") as? Int ?? -1
            t.equal(at, number + 1, "a click on line \(number + 1), “\(line)”, \(across) in")
            await t.pause(60)
          }
        }
    },
    test("Writing", "deleting numbered items moves the later ones up, and one undo puts it all back") { t in
        let editor = try await t.open("N", "1. a\n2. b\n3. c\n4. d")
        await t.js(editor, "v.dispatch({ selection: { anchor: 5, head: 10 } }); v.focus()") // "2. b\n"
        await t.press(TestApp.delete)
        t.equal(await t.text(editor), "1. a\n2. c\n3. d")
        await t.js(editor, "v.dispatch({ selection: { anchor: 0, head: 5 } }); v.focus()") // the first item
        await t.press(TestApp.delete)
        t.equal(await t.text(editor), "1. c\n2. d")
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "1. a\n2. c\n3. d")
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "1. a\n2. b\n3. c\n4. d")
    },
    test("Writing", "typing with the keyboard") { t in
        let editor = try await t.open("N", "")
        await t.type("- hi\nyou")
        t.equal(await t.text(editor), "- hi\n- you")
        await t.press(TestApp.tab)
        t.equal(await t.text(editor), "- hi\n    - you")
        await t.press(TestApp.tab, .shift)
        await t.key("b", 11, .command)
        t.equal(await t.text(editor), "- hi\n- **you**")
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "- hi\n- you")
        await t.key("z", 6, [.command, .shift])
        t.equal(await t.text(editor), "- hi\n- **you**", "redo")
        await t.key("a", 0, .command)
        await t.press(TestApp.delete)
        t.equal(await t.text(editor), "", "select all, delete")
        await t.type("```python\nif x:\ny")
        t.equal(await t.text(editor), "```python\nif x:\n    y\n```")
    },
    test("Writing", "brackets and quotes close as they are typed") { t in
        let editor = try await t.open("N", "")
        await t.type("(a [b] \"c\" x < y don't $5")
        t.equal(await t.text(editor), "(a [b] \"c\" x < y don't $5)")
        await t.press(TestApp.delete); await t.press(TestApp.delete)
        await t.type("{")
        t.equal(await t.text(editor), "(a [b] \"c\" x < y don't {})")
        await t.press(TestApp.delete)
        t.equal(await t.text(editor), "(a [b] \"c\" x < y don't )", "delete takes both halves of an empty pair")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: '```js\\n\\n```'}, selection: {anchor: 6}})")
        await t.type("f({")
        t.equal(await t.text(editor), "```js\nf({})\n```")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: 'word'}, selection: {anchor: 0, head: 4}})")
        await t.type("*")
        t.equal(await t.text(editor), "*word*", "typing a symbol over a selection wraps it")
    },
    test("Writing", "code blocks, equation blocks and links can be typed with closing brackets on") { t in
        let editor = try await t.open("N", "")
        try t.put("Other.md", "x")
        await t.type("```python\nx = [1]")
        t.equal(await t.text(editor), "```python\nx = [1]\n```")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        await t.type("$$\na<b")
        t.equal(await t.text(editor), "$$\na<b\n$$")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        await t.type("- [ ] see [example.com] and $x^{2}$.")
        t.equal(await t.text(editor), "- [ ] see [example.com] and $x^{2}$.")
    },
    test("Writing", "a backslash and what follows it keep the color of the text") { t in
        let editor = try await t.open("N", "plain \\*not italic\\* \\$5\n\n```js\nlet a = \"s\\n\"\n```\n")
        await t.cursor(editor, 8)
        let colors = await t.js(editor, "const l = document.querySelector('.cm-line'), own = getComputedStyle(l).color; return [...l.querySelectorAll('*')].map((e) => getComputedStyle(e).color + '|' + own + '|' + e.className)") as? [String] ?? []
        for c in colors { let p = c.components(separatedBy: "|"); t.expect(p[0] == p[1] || p[2].contains("md-symbol"), c) }
        t.expect(await t.css(editor, ".cm-code .tok-string", "color") != (await t.css(editor, ".cm-line", "color")), "code keeps its colors")
    },
    test("Writing", "LaTeX is monospace while it is edited, even before it is closed") { t in
        t.w.settings.value.closePairs = false
        let editor = try await t.open("N", "")
        await t.type("so $x^2")
        t.equal(await t.js(editor, "return document.querySelector('.md-math-source')?.textContent") as? String, "$x^2")
        t.expect(await t.css(editor, ".md-math-source", "font-family").lowercased().contains("mono"), "monospace")
        await t.type("$ and $5 more")
        t.equal(await t.count(editor, ".md-math-source"), 0, "a price is not an equation")
        t.equal(await t.count(editor, ".katex"), 1)
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: '$$\\nx\\n$$\\n\\nend'}, selection: {anchor: 4}}); await new Promise((r) => setTimeout(r, 40))")
        t.equal(await t.count(editor, ".md-math-lines"), 3)
        t.expect(await t.css(editor, ".md-math-lines", "font-family").lowercased().contains("mono"), "monospace block")
    },
    test("Writing", "mistakes in LaTeX are red while it is edited") { t in
        let editor = try await t.open("N", "a $x + \\nope y$ b\n\n$$\nx &= \\oops \\\\\n$$\n\nend")
        let bad = "return [...document.querySelectorAll('.md-math-bad')].map((e) => e.textContent).join()"
        await t.cursor(editor, 4)
        t.equal(await t.js(editor, bad) as? String, "\\nope")
        t.equal(await t.css(editor, ".md-math-bad", "color"), await t.js(editor, "const e = document.body.appendChild(document.createElement('i')); e.style.color = 'var(--error)'; const c = getComputedStyle(e).color; e.remove(); return c") as? String ?? "")
        t.expect((await t.js(editor, "return document.querySelector('.md-math-bad').title") as? String ?? "").contains("nope"), "says what is wrong")
        await t.cursor(editor, 12)
        t.equal(await t.js(editor, bad) as? String, "", "not while the command is still being typed")
        await t.cursor(editor, 23)
        t.equal(await t.js(editor, bad) as? String, "\\oops")
        t.expect((await t.js(editor, "return document.querySelector('.md-math-problem')?.textContent") as? String ?? "").contains("oops"), "a block says it below")
        await t.js(editor, "const at = v.state.doc.toString().indexOf('\\\\oops'); v.dispatch({changes: {from: at, to: at + 5, insert: '1'}}); await new Promise((r) => setTimeout(r, 40))")
        t.equal(await t.js(editor, bad) as? String, "")
        t.equal(await t.count(editor, ".md-math-problem"), 0)
    },
    test("Writing", "headings collapse and expand") { t in
        let editor = try await t.open("N", "# One\nalpha\n## Two\nbeta\n# Three\ngamma")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-arrow"), 3)
        await t.click(editor, "document.querySelectorAll('.md-arrow')[1]")
        var seen = await t.visible(editor)
        t.expect(seen.contains("alpha") && !seen.contains("beta") && seen.contains("gamma"), seen)
        await t.click(editor, "document.querySelectorAll('.md-arrow')[0]")
        seen = await t.visible(editor)
        t.expect(!seen.contains("alpha") && !seen.contains("Two") && seen.contains("Three"), seen)
        await t.click(editor, "document.querySelectorAll('.md-arrow')[0]")
        seen = await t.visible(editor)
        t.expect(seen.contains("alpha") && !seen.contains("beta"), "the one inside stays collapsed: \(seen)")
        await t.click(editor, "document.querySelector('.md-folded')")
        t.expect((await t.visible(editor)).contains("beta"), "the … expands it")
        t.equal(await t.text(editor), "# One\nalpha\n## Two\nbeta\n# Three\ngamma", "the note itself is unchanged")
    },
    test("Writing", "collapsing from the keyboard, and typing near a collapsed heading") { t in
        let editor = try await t.open("N", "# One\nalpha\n# Three\ngamma")
        await t.cursor(editor, 9)
        await t.key("[", 33, [.command, .option])
        t.expect(!(await t.visible(editor)).contains("alpha"), "⌥⌘[ collapses the section the cursor is in")
        t.equal(await t.js(editor, "return v.state.selection.main.head") as? Int, 5, "the cursor waits at the heading")
        await t.type("!")
        t.equal(await t.text(editor), "# One!\nalpha\n# Three\ngamma")
        t.expect(!(await t.visible(editor)).contains("alpha"), "renaming it leaves it collapsed")
        await t.key("[", 33, [.command, .option])
        t.expect((await t.visible(editor)).contains("alpha"), "and expands it")
        await t.key("]", 30, [.command, .option])
        let seen = await t.visible(editor)
        t.expect(!seen.contains("alpha") && !seen.contains("gamma"), "⌥⌘] collapses everything: \(seen)")
        await t.cursor(editor, 9)
        t.expect((await t.visible(editor)).contains("alpha"), "going to a place inside shows it")
        await t.js(editor, "const s = v.state.field(memo.test.folds); if (s.lines.length != 1) throw new Error('only that one opens')")
    },
    test("Writing", "a table shows with a bold top row and is edited in place") { t in
        let editor = try await t.open("N", "| a | b |\n| --- | --- |\n| 1 | 2 |\n\nend")
        await t.blur(editor)
        t.expect(Int(await t.css(editor, ".md-table th", "font-weight")) ?? 0 >= 600, "top row should be bold")
        t.expect(Int(await t.css(editor, ".md-table td", "font-weight")) ?? 900 < 600, "other rows shouldn't")
        await t.click(editor, "document.querySelectorAll('.md-table td')[0]")
        await t.type("x|y")
        await t.press(TestApp.tab)
        await t.pause(120)
        await t.type("3")
        await t.press(TestApp.tab)
        await t.pause(120)
        await t.type("new")
        await t.press(TestApp.escape)
        await t.pause(120)
        t.equal(await t.text(editor), "| a | b |\n| --- | --- |\n| 1x\\|y | 23 |\n| new |  |\n\nend")
    },
    test("Writing", "table buttons add and remove rows and columns") { t in
        let editor = try await t.open("N", "| a | b |\n| --- | :---: |\n| 1 | 2 |\n\nend")
        @MainActor func tool(_ name: String, cell: Int) async {
            await t.click(editor, "document.querySelectorAll('.md-table th, .md-table td')[\(cell)]")
            await t.click(editor, "[...document.querySelectorAll('.md-table-bar button')].find((b) => b.textContent == '\(name)' && b.offsetParent)")
            await t.press(TestApp.escape)
            await t.pause(100)
        }
        await tool("+ Row", cell: 2)
        t.equal(await t.text(editor), "| a | b |\n| --- | :---: |\n| 1 | 2 |\n|  |  |\n\nend")
        await tool("− Row", cell: 4)
        await tool("+ Column", cell: 0)
        t.equal(await t.text(editor), "| a |  | b |\n| --- | --- | :---: |\n| 1 |  | 2 |\n\nend")
        await tool("− Column", cell: 1)
        t.equal(await t.text(editor), "| a | b |\n| --- | :---: |\n| 1 | 2 |\n\nend")
        await tool("− Column", cell: 1)
        await tool("− Column", cell: 0)
        t.equal(await t.text(editor), "\n\nend", "removing the last column removes the table")
    },
    test("Writing", "typing can go on after a table, code or equation that ends the note") { t in
        for end in ["| a |\n| --- |\n| 1 |", "```js\nx\n```", "$$\nx\n$$"] {
            let editor = try await t.open("N\(end.count)", end)
            await t.js(editor, "document.getElementById('below').dispatchEvent(new MouseEvent('mousedown', {bubbles: true, cancelable: true}))")
            await t.type("ok")
            t.equal(await t.text(editor), end + "\nok")
        }
    },
    test("Writing", "equations show as math; broken and unfinished ones don't break the note") { t in
        let editor = try await t.open("N", "in $x^2$ line\n\n$$\na &= b \\\\\nc &= d\n$$\n\nbad $\\frac{1$ and $5\n\n$$\nnot closed\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-math .katex"), 1, "inline")
        t.equal(await t.count(editor, ".md-math .katex-error"), 1, "broken")
        t.equal(await t.count(editor, ".md-math-block .katex"), 1, "multi-line")
        t.expect((await t.visible(editor)).contains("not closed"), "text after an unclosed $$ stays text")
        await t.js(editor, "document.querySelector('.md-math-block').dispatchEvent(new MouseEvent('mousedown', {bubbles: true, cancelable: true}))")
        await t.pause(60)
        t.expect((await t.visible(editor)).contains("a &= b"), "clicking an equation shows its source")
    },
    test("Writing", "links open notes, websites and files") { t in
        try t.put("F/Other.md", "o"); try t.put("F/N.md", "[Other] [example.com] [site](https://a.org/x) [~/Desktop] [nowhere]\n\nend")
        let editor = try await t.open("F/N")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-link"), 4, "brackets that lead nowhere aren't links")
        for i in [1, 2, 3] { await t.click(editor, "document.querySelectorAll('.md-link')[\(i)]") }
        t.equal(t.opened, ["https://example.com", "https://a.org/x"])
        t.equal(t.shownInFinder, ["Desktop"], "files are shown, never run")
        await t.click(editor, "document.querySelectorAll('.md-link')[0]")
        t.equal(t.w.activeTab?.path, "F/Other")
        t.equal(t.w.tabs.count, 2, "in a tab of its own")
    },
    test("Writing", "a link starts working when its note appears") { t in
        let editor = try await t.open("N", "[Later]\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-link"), 0)
        try t.put("Later.md", "x")
        try await t.wait("the link") { await t.count(editor, ".md-link") == 1 }
    },
    test("Writing", "note names are suggested after a bracket") { t in
        try t.put("F/Chemistry.md", "x")
        let editor = try await t.open("N", "")
        await t.type("[chem")
        try await t.wait("suggestions", 3) { await t.count(editor, ".cm-tooltip-autocomplete li") == 1 }
        await t.pause(120)
        await t.type("\n")
        t.equal(await t.text(editor), "[F/Chemistry]")
    },
    test("Writing", "the title renames the note, and refuses bad names") { t in
        let editor = try await t.open("N", "x")
        @MainActor func title(_ s: String) async { await t.js(editor, "const e = document.getElementById('title'); e.focus(); e.textContent = s; e.blur()", ["s": s]); await t.pause(300) }
        await title("Better")
        t.expect(t.has("Better.md") && !t.has("N.md"), "renamed")
        for bad in ["", "a/b", ".x"] {
            await title(bad)
            t.equal(await t.js(editor, "return document.getElementById('title').textContent") as? String, "Better", "after “\(bad)”")
        }
        t.equal(t.library.notes, ["Better"])
    },
    test("Writing", "Find in Note finds and moves") { t in
        let editor = try await t.open("N", "one two one")
        await t.key("f", 3, .command)
        try await t.wait("the find bar", 3) { await t.count(editor, ".cm-search") == 1 }
        await t.type("one")
        t.equal(await t.count(editor, ".cm-searchMatch"), 2)
        await t.press(("\r", 36)); await t.press(("\r", 36))
        t.equal(await t.js(editor, "return [v.state.selection.main.from, document.querySelector('.find-count').textContent]") as? [AnyHashable], [8, "2 of 2"])
        await t.press(TestApp.escape)
        t.equal(await t.count(editor, ".cm-search"), 0)
    },
    test("Writing", "the find bar takes LaTeX as it is typed, has its choices, and replaces") { t in
        let editor = try await t.open("N", "the $\\nabla f$ and Cat cat cats\n\n" + String(repeating: "more\n\n", count: 90) + "zebra")
        @MainActor func look(_ words: String) async -> String {
            await t.js(editor, "const f = document.querySelector('.cm-search input'); f.value = w; f.dispatchEvent(new Event('input')); await new Promise((r) => setTimeout(r, 120)); return document.querySelector('.find-count').textContent", ["w": words]) as? String ?? ""
        }
        @MainActor func press(_ title: String) async { await t.js(editor, "document.querySelector(`.cm-search [title^='${s}']`).click(); await new Promise((r) => setTimeout(r, 60))", ["s": title]) }
        await t.key("f", 3, .command)
        t.equal(await look("\\nabla"), "1 found"); t.equal(await look("cat"), "3 found")
        await press("Match cap"); t.equal(await look("cat"), "2 found"); await press("Whole"); t.equal(await look("cat"), "1 found")
        await press("Match cap"); await press("Whole"); await press("Pattern"); t.equal(await look("c.t"), "3 found"); t.equal(await look("c("), "Not a pattern"); await press("Pattern")
        t.equal(await look("zebra"), "1 found"); await t.pause(100)
        t.expect(await t.js(editor, "const r = document.querySelector('.cm-searchMatch')?.getBoundingClientRect(); return !!r && r.top > 0 && r.bottom < innerHeight") as? Bool == true, "typing scrolls to it")
        t.equal(await t.js(editor, "return document.querySelector('.find-replace').hidden") as? Bool, true, "replacing is out of the way")
        await look("cat"); await press("Replace"); await t.type("dog")
        if let page = await t.pagePicture(editor) { t.save(page, "find-replace") }
        await press("Replace all"); t.expect(await t.text(editor).hasPrefix("the $\\nabla f$ and dog dog dogs"), "replaced")
        t.w.perform(.find); await t.press(TestApp.escape); t.equal(await t.count(editor, ".cm-search"), 0)
    },

    test("Saving", "a note saves by itself, during long typing too") { t in
        let editor = try await t.open("N", "")
        await t.type("abc")
        try await t.wait("saving") { t.saved("N.md") == "abc" }
        await t.js(editor, "window.typing = setInterval(() => v.dispatch({changes: {from: 0, insert: 'x'}}), 100)")
        await t.pause(5200)
        let during = t.saved("N.md")
        await t.js(editor, "clearInterval(window.typing)")
        t.expect(during.count > 10, "should save without a pause in typing: \(during)")
    },
    test("Saving", "closing a tab or quitting right after typing keeps the text") { t in
        var editor = try await t.open("N", "")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'closed'}})")
        t.w.close(t.w.activeID!)
        try await t.wait("the closed tab's text", 2) { // well before the backup save would hide a problem
            t.saved("N.md") == "closed" }
        editor = try await t.open("M", "| a |\n| --- |\n| 1 |\n\nend")
        await t.click(editor, "document.querySelector('.md-table td')")
        await t.type("2")
        await t.quit()
        t.equal(t.saved("M.md"), "| a |\n| --- |\n| 12 |\n\nend", "even a table cell still being edited")
        t.launch()
    },
    test("Saving", "any text comes back exactly") { t in
        let text = "é漢字🙂👩‍👩‍👧 שלום\t\ttabs  \n\n\n   trailing  \n\\ | ` $ * _ = [ ] { } <x> &amp;\u{a0}\u{200b}\nlast\n\n"
        let editor = try await t.open("N", text)
        t.equal(await t.text(editor), text)
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: '.'}})")
        try await t.wait("saving") { t.saved("N.md") == text + "." }
    },
    test("Saving", "an unwritable note says so and keeps the text on screen") { t in
        let editor = try await t.open("F/N", "x")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: t.file("F").path)
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'y'}})")
        try await t.wait("a message") { t.said("couldn't be saved") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: t.file("F").path)
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'z'}})")
        try await t.wait("saving again") { t.saved("F/N.md") == "zyx" }
    },
    test("Saving", "a very long note opens and types quickly") { t in
        let part = "## Part\nSome *text* with **styles** and $x^2$.\n- item\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n```python\nprint(1)\n```\n\n"
        let began = Date()
        let editor = try await t.open("Long", String(repeating: part, count: 800))
        t.expect(Date().timeIntervalSince(began) < 5, "opening 10,400 lines took \(Date().timeIntervalSince(began)) s")
        let each = await t.js(editor, "const a = performance.now(); for (let i = 0; i < 20; i++) { v.dispatch({changes: {from: 8, insert: 'x'}, selection: {anchor: 9}}); v.contentDOM.offsetHeight; } return (performance.now() - a) / 20") as? Double ?? 999
        t.expect(each < 60, "each key took \(Int(each)) ms")
    },
]
#endif
