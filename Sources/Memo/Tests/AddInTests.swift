#if MEMO_TESTS
import AppKit
import PDFKit

/// Terminal blocks: what carries over, stopping, questions, and that installing stays apart from the rest of the Mac.
@MainActor let terminalTests: [TestCase] = [
    test("Terminal", "folders, variables and functions carry from block to block") { t in
        try t.put("Bio/Week 1.md", "x")
        let c = t.session("Bio")
        var r = try await c.run("terminal", "pwd; ls\nname=Ada; export YEAR=1843; typeset -a list; list=(1 2)\nhi() { echo \"hi $1\" }")
        t.expect(r.ok && r.out.contains("/Bio\n") && r.out.contains("Week 1.md"), r.all)
        r = try await c.run("terminal", "hi $name; echo $YEAR $list; cd ..; echo 'é🙂' # a comment")
        t.equal(r.out, "hi Ada\n1843 1 2\né🙂\n")
        r = try await c.run("terminal", "pwd")
        t.expect(r.ok && !r.out.contains("/Bio"), "cd lasts: \(r.out)")
        r = try await c.run("terminal", "$ echo one\n% echo two\necho three four | tr a-z A-Z\nfor i in 1 2; do\n  echo $i\ndone")
        t.equal(r.out, "one\ntwo\nTHREE FOUR\n1\n2\n", "a copied prompt is ignored")
        r = try await c.run("terminal", "cat <<END\n  text $name\nEND")
        t.equal(r.out, "  text Ada\n")
        r = try await c.run("terminal", "")
        t.expect(r.ok && r.out.isEmpty, "an empty block: \(r.all)")
        t.equal(c.session.active, ["Terminal"])
    },
    test("Terminal", "errors: messages, exit codes, exit, and what stops Run All") { t in
        let c = t.session()
        var r = try await c.run("terminal", "echo a\nnosuchthing\necho b")
        t.expect(r.ok && r.out == "a\nb\n" && r.err.contains("line 2: command not found: nosuchthing"), "goes on as a terminal does: \(r.all)")
        r = try await c.run("terminal", "ls /nowhere")
        t.expect(!r.ok && r.err.contains("No such file") && r.error.contains("exit code 1"), r.all)
        r = try await c.run("terminal", "if then")
        t.expect(!r.ok && r.err.contains("parse error"), r.all)
        r = try await c.run("terminal", "x=1; echo still here")
        t.equal(r.out, "still here\n", "the session survives mistakes")
        let failed = c.start("terminal", "false"), after = c.start("terminal", "echo no")
        _ = try await c.finish(failed)
        r = try await c.finish(after)
        t.expect(r.skipped && r.out.isEmpty, "a failure stops the blocks after it")
        r = try await c.run("terminal", "echo bye; exit 3; echo no")
        t.expect(!r.ok && r.out == "bye\n" && r.error.contains("exit code 3"), r.all)
        r = try await c.run("terminal", "echo \"[$x]\"")
        t.equal(r.out, "[]\n", "exit starts over")
        r = try await c.run("terminal", "exit")
        t.expect(r.ok, "leaving is not an error: \(r.all)")
        r = try await c.run("terminal", "echo ok")
        t.equal(r.out, "ok\n")
    },
    test("Terminal", "Stop ends a command and what it started, and keeps the session") { t in
        let c = t.session()
        _ = try await c.run("terminal", "kept=yes")
        for command in ["sleep 41.5; echo no", "(sleep 41.5 | cat); echo no", "while true; do :; done", "sleep 41.5 &\nwait; echo no", "cat"] {
            let id = c.start("terminal", command)
            await t.pause(500)
            c.session.stop()
            let r = try await c.finish(id)
            t.expect(!r.ok && r.out.isEmpty && r.error == "Stopped.", "\(command): \(r.all)")
            let after = try await c.run("terminal", "echo $kept")
            t.equal(after.out, "yes\n", "after \(command)")
        }
        let id = c.start("terminal", "/usr/bin/perl -e '$SIG{INT} = \"IGNORE\"; print \"up\\n\"; sleep 41'")
        await t.pause(500)
        c.session.stop()
        let r = try await c.finish(id)
        t.expect(!r.ok && r.error.contains("restarted"), "one that won't stop is ended: \(r.all)")
        c.session.close()
        await t.pause(400)
        let left = Process(), pipe = Pipe()
        left.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); left.arguments = ["-f", "sleep 41"]; left.standardOutput = pipe
        try left.run(); left.waitUntilExit()
        t.equal(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), "", "nothing is left running")
    },
    test("Terminal", "a command can ask, and whole-window programs say why they can't run") { t in
        let editor = try await t.open("N", "```terminal\nread -r 'name?Who? '; echo \"hi $name\"\n```\n\n```terminal\necho quick\n```")
        await t.js(editor, "memo.test.run(memo.test.blocksIn(v.state)[0])")
        try await t.wait("the box to answer in") { await t.count(editor, ".memo-output-ask input") == 1 }
        await t.js(editor, "const f = document.querySelector('.memo-output-ask'); f.firstChild.value = 'Ada'; f.requestSubmit()")
        try await t.wait("the answer") { (await t.results(editor)).first?.text.contains("hi Ada") == true }
        t.equal(await t.count(editor, ".memo-output-ask"), 0)
        let c = t.session()
        var r = try await c.run("terminal", "vim x")
        t.expect(!r.ok && r.err.contains("Terminal app"), r.all)
        r = try await c.run("terminal", "echo long | less; git --version")
        t.expect(r.ok && r.out.hasPrefix("long\n"), r.all)
        r = try await c.run("terminal", "sudo ls")
        t.expect(!r.ok && r.err.contains("Terminal app"), r.all)
    },
    test("Terminal", "pip installs for notes only, and Python blocks can use it") { t in
        let c = t.session()
        var r = try await c.run("python", "import sys, numpy, pandas, matplotlib\nprint(sys.prefix.startswith(\(t.quoted(Packages.shared.root.path))), sys.base_prefix != sys.prefix)")
        t.equal(r.out, "True True\n", "separate, with this Mac's packages still there: \(r.all)")
        try await t.makeWheel(c)
        r = try await c.run("terminal", "pip install --no-index ./memo_probe-1.0-py3-none-any.whl && python -c 'import memo_probe; print(memo_probe.word)' && which python pip")
        t.expect(r.ok && r.out.contains("works") && r.out.contains(Packages.shared.root.path) && !r.out.contains("/opt/"), r.all)
        r = try await c.run("python", "import memo_probe\nmemo_probe.word")
        t.equal(r.result, "'works'", "in the session that was already running: \(r.all)")
        let base = Toolchain.shared.find("python", chosen: nil)!
        r = try await c.run("terminal", "\(base) -c 'import memo_probe'")
        t.expect(!r.ok && r.err.contains("No module named"), "this Mac's Python doesn't have it: \(r.all)")
        r = try await c.run("terminal", "\(base) -m pip install --no-index ./memo_probe-1.0-py3-none-any.whl")
        t.expect(!r.ok, "and can't be given it from here: \(r.all)")
        r = try await c.run("terminal", "pip uninstall memo_probe", answer: "y")
        t.expect(r.ok && r.out.contains("Successfully uninstalled"), r.all)
        r = try await t.session().run("python", "!pip --version")
        t.expect(r.out.contains("python") && r.ok, r.all)
    },
    test("Terminal", "npm and R packages go to the same place") { t in
        let c = t.session()
        var r = try await c.run("terminal", "mkdir -p made && cd made && echo '{\"name\":\"memo-probe\",\"version\":\"1.0.0\",\"main\":\"i.js\"}' > package.json && echo 'module.exports = \"works\"' > i.js && npm pack --silent && mv *.tgz .. && cd .. && rm -r made\nnpm install ./memo-probe-1.0.0.tgz && ls")
        t.expect(r.ok && !r.out.contains("node_modules") && !r.out.contains("package.json"), "notes aren't cluttered: \(r.all)")
        r = try await c.run("javascript", "const p = require('memo-probe');\np")
        t.equal(r.result, "'works'", r.all)
        r = try await t.session().run("javascript", "import q from 'memo-probe';\nq")
        t.equal(r.result, "'works'", r.all)
        r = try await c.run("terminal", "npm uninstall memo-probe; npm ls")
        t.expect(!r.out.contains("memo-probe@"), r.all)
        r = try await c.run("r", "cat(.libPaths()[1])")
        t.expect(r.out.contains(Packages.shared.root.path), "R installs here first: \(r.all)")
    },
    test("Terminal", "can't change what is already on this Mac, unless that is turned on") { t in
        let probe = "memo-probe-\(UUID().uuidString)"
        let c = t.session()
        for place in ["/opt/homebrew", "/opt/anaconda3", "/usr/local/bin", "/Applications", NSHomeDirectory() + "/.nvm", NSHomeDirectory() + "/.local"] where FileManager.default.fileExists(atPath: place) {
            let r = try await c.run("terminal", "touch '\(place)/\(probe)'")
            t.expect(!r.ok && r.err.contains("not permitted"), "\(place): \(r.all)")
            t.expect(!FileManager.default.fileExists(atPath: "\(place)/\(probe)"), place)
        }
        var r = try await c.run("terminal", "echo >> ~/.zshrc")
        t.expect(!r.ok || r.err.contains("not permitted"), ".zshrc: \(r.all)")
        for command in ["brew install wget", "conda install numpy", "brew upgrade"] {
            r = try await c.run("terminal", command)
            t.expect(!r.ok && r.err.contains("Settings → Code"), "\(command): \(r.all)")
        }
        r = try await c.run("terminal", "brew --version")
        t.expect(r.ok || !FileManager.default.fileExists(atPath: "/opt/homebrew"), "looking is fine: \(r.all)")
        r = try await c.run("terminal", "echo note > made.txt; cat made.txt; echo x > $TMPDIR/\(probe) && rm $TMPDIR/\(probe)")
        t.equal(r.out, "note\n", "files beside the note can be made")

        let open = t.session()
        open.session.terminalChangesMac = true
        r = try await open.run("terminal", "echo \"[$MEMO_PROTECTED]\"; ps -o command= -p $$")
        t.expect(r.out.hasPrefix("[]\n") && !r.out.contains("sandbox-exec"), r.all)
        t.expect(Packages.shared.protection(python: "/Users/x/my py/bin/python3").contains("(subpath \"/Users/x/my py\")"), "a Python somewhere else is covered")
        t.expect(!Packages.shared.protection(python: "/usr/bin/python3").contains("(subpath \"/usr\")"), "but not all of /usr")
    },
]

/// Puts the keyboard at the end of the graph line being typed in.
let graphEnd = "await new Promise((r) => setTimeout(r, 30)); const f = document.activeElement; f.position = f.lastOffset"

/// Graph blocks. What they understand and compute is tested in web/test/graph.test.js.
@MainActor let graphTests: [TestCase] = [
    test("Graph", "a block shows as a graph, and typing in it writes the note") { t in
        let editor = try await t.open("N", "before\n\n```graph\ny = x^2\n```\n\nafter")
        await t.blur(editor)
        try await t.wait("the curve") { await t.inked(editor) > 200 }
        t.expect(!(await t.visible(editor)).contains("```"), "its text is hidden")
        await t.click(editor, "document.querySelector('.graph-row .graph-line')")
        await t.js(editor, graphEnd)
        await t.type(" + 1\na = 2\ny = a x")
        t.equal(await t.text(editor), "before\n\n```graph\ny = x^2 + 1\na = 2\ny = a x\n```\n\nafter")
        t.equal(await t.count(editor, ".graph-row"), 3)
        t.equal(await t.count(editor, ".graph-slider input[type=range]"), 1)
        try await t.wait("saving") { t.saved("N.md").contains("y = a x") }
        await t.press(TestApp.escape)
        t.equal(await t.js(editor, "return v.hasFocus && v.state.sliceDoc(v.state.selection.main.head)") as? String, "\nafter", "Escape goes on after it")
    },
    test("Graph", "lines are typed as math: / makes a fraction, ^ a power, words become functions, brackets close") { t in
        let editor = try await t.open("N", "```graph\ny = (x+1)/2\na = 1 [0, 5]\n// a note\n```\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".graph-tex .mfrac"), 1, "a fraction in the text shows as one")
        t.equal(await t.js(editor, "return document.querySelectorAll('.graph-tex annotation')[1].textContent") as? String, "\\displaystyle a=1", "a slider's range is shown by the slider")
        t.equal(await t.js(editor, "return document.querySelector('.graph-note').value") as? String, "a note", "a note's line is plain text")
        t.equal(await t.count(editor, "math-field"), 0, "no line is a field until it is typed in")
        await t.click(editor, "document.querySelectorAll('.graph-line')[2]")
        await t.type("\ny=1/x")
        await t.press(TestApp.right)
        await t.type("+x^2+1\ny=sqrtx")
        await t.press(TestApp.right)
        await t.type("+2(x+1\nr=sintheta\ny=pi")
        t.equal(await t.text(editor), "```graph\ny = (x+1)/2\na = 1 [0, 5]\n// a note\ny = 1/x + x^2 + 1\ny = sqrt(x) + 2(x + 1)\nr = sin θ\ny = π\n```\n\nend")
        if let p = await t.pagePicture(editor) { t.save(p, "graph-typing") }
        await t.press(TestApp.up)
        await t.press(TestApp.up)
        t.equal(await t.js(editor, "return document.activeElement.getValue('latex-unstyled')") as? String, "y=\\sqrt{x}+2\\left(x+1\\right)", "↑ goes to the line above")
        await t.press(TestApp.up)
        t.equal(await t.js(editor, "return document.activeElement.getValue('latex-unstyled')") as? String, "y=\\frac{1}{x}+x^2+1")
        t.equal(await t.count(editor, "math-field"), 1, "only the line being typed in is a field")
        await t.js(editor, "document.documentElement.dataset.theme = 'dark'; document.dispatchEvent(new Event('memo-theme'))")
        await t.pause(100)
        if let p = await t.pagePicture(editor) { t.save(p, "graph-typing-dark") }
        await t.js(editor, "document.documentElement.dataset.theme = 'light'; document.dispatchEvent(new Event('memo-theme'))")
        await t.press(TestApp.up)
        t.equal(await t.js(editor, "return document.activeElement.className") as? String, "block-input graph-note", "and on up to the note")
        // A slider's line keeps its range when its value is typed.
        await t.click(editor, "document.querySelectorAll('.graph-line')[1]")
        await t.js(editor, graphEnd)
        await t.press(TestApp.delete)
        await t.type("3")
        var now = await t.text(editor)
        t.expect(now.contains("\na = 3 [0, 5]\n"), now)
        // " in an empty line starts a note, as in Desmos.
        await t.click(editor, "document.querySelectorAll('.graph-line')[6]")
        await t.type("\n\"why")
        now = await t.text(editor)
        t.expect(now.contains("\ny = π\n// why\n```"), now)
        t.w.settings.value.closePairs = false
        await t.pause(120)
        await t.click(editor, "document.querySelectorAll('.graph-line')[0]")
        await t.js(editor, graphEnd)
        await t.type("+(x")
        now = await t.text(editor)
        t.expect(now.contains("\ny = (x + 1)/2 + (x\n"), "with closing brackets off, ( stays alone: \(now)")
        t.w.settings.value.closePairs = true
    },
    test("Graph", "notes with many graphs open and type as quickly as before") { t in
        let plain = try await t.open("P", "just text")
        await t.blur(plain)
        t.equal(await t.js(plain, "return typeof memoMath") as? String, "undefined", "a note without graphs never loads the math fields")
        let lines = ["a = 1 [0, 3]", "y = a sin(x)/2", "y = (x^2 + 1)/(x - 2)", "f(x) = e^(-x^2/2)", "r = 1 + cos(θ)"].joined(separator: "\n")
        let note = (1...12).map { "## Part \($0)\n\nSome words.\n\n```graph\n\(lines)\n```\n" }.joined(separator: "\n")
        let began = Date()
        let editor = try await t.open("N", note)
        try await t.wait("the first graphs") { await t.count(editor, ".graph-tex .mfrac") >= 4 }
        let opened = Date().timeIntervalSince(began)
        t.expect(opened < 1.5, "opened in \(opened) s")
        await t.blur(editor)
        await t.click(editor, "document.querySelectorAll('.graph-line')[1]")
        try await t.wait("a field") { await t.count(editor, "math-field") == 1 }
        await t.js(editor, graphEnd)
        let typing = Date()
        await t.type("+x+x+x+x+x+x+x+x+x+x")
        let typed = Date().timeIntervalSince(typing) / 20
        t.expect((await t.text(editor)).contains("y = a sin(x)/2 + x + x + x + x + x + x + x + x + x + x\n"), "every key arrived")
        t.expect(typed < 0.06, "\(Int(typed * 1000)) ms a key, of which the test waits 25")
    },
    test("Graph", "undo, removing lines, and mistakes") { t in
        let editor = try await t.open("N", "```graph\ny = x\n```\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('.graph-row .graph-line')")
        await t.type("\ny = q x")
        t.expect((await t.js(editor, "return document.querySelector('.graph-error')?.textContent") as? String ?? "").contains("q has no value yet"), "says what is wrong")
        await t.click(editor, "document.querySelector('.graph-error button')")
        t.equal(await t.text(editor), "```graph\ny = x\ny = q x\nq = 1\n```\n\nend")
        t.equal(await t.count(editor, ".graph-error"), 0)
        await t.click(editor, "document.querySelectorAll('.graph-row .graph-line')[2]")
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "```graph\ny = x\ny = q x\n```\n\nend")
        t.equal(await t.count(editor, ".graph-row"), 2, "the list follows undo")
        await t.js(editor, "document.querySelectorAll('.graph-remove')[0].click()")
        t.equal(await t.text(editor), "```graph\ny = q x\n```\n\nend")
    },
    test("Graph", "sliders redraw while they move and are written when let go") { t in
        let editor = try await t.open("N", "```graph\ny = a\na = 1 [0, 5]\n```\n\nend")
        await t.blur(editor)
        try await t.wait("the line") { await t.inked(editor) > 100 }
        let before = await t.canvas(editor)
        await t.js(editor, "const r = document.querySelector('input[type=range]'); r.value = 4; r.dispatchEvent(new Event('input', {bubbles: true}))")
        await t.pause(150)
        t.expect(await t.canvas(editor) != before, "it moved")
        t.expect((await t.text(editor)).contains("a = 1 [0, 5]"), "not written yet")
        await t.js(editor, "document.querySelector('input[type=range]').dispatchEvent(new Event('change', {bubbles: true}))")
        await t.wrote(editor, "a = 4 [0, 5]")
        await t.click(editor, "document.querySelector('.graph-play')")
        await t.pause(400)
        await t.click(editor, "document.querySelector('.graph-play')")
        let text = await t.text(editor)
        t.expect(!text.contains("a = 4 ") && text.contains("[0, 5]"), "playing changes it: \(text)")
    },
    test("Graph", "2D and 3D, moving and zooming, kept in the note") { t in
        let editor = try await t.open("N", "```graph\ny = sin(x)\nz = x y / 5\n```\n\nend")
        await t.blur(editor)
        t.equal(await t.js(editor, "return document.querySelector('.embed-modes .on').textContent") as? String, "3D", "z makes it 3D by itself")
        try await t.wait("the surface") { await t.inked(editor) > 5000 }
        await t.click(editor, "document.querySelector('.embed-modes button')")
        await t.wrote(editor, "\nview: 2d  x -10 10  y -6 6\n```")
        t.expect((await t.js(editor, "return document.querySelectorAll('.graph-extra')[1].textContent") as? String) == "Show in 3D", "what can't be shown says so")
        await t.drag(editor, "document.querySelector('.graph-stage canvas')", by: (60, 0))
        try await t.wait("the view to be written") { !(await t.text(editor)).contains("x -10 10") }
        await t.js(editor, "const c = document.querySelector('.graph-stage canvas'), b = c.getBoundingClientRect(); c.dispatchEvent(new WheelEvent('wheel', {deltaY: 40, ctrlKey: true, bubbles: true, cancelable: true, clientX: b.left + 50, clientY: b.top + 50}))")
        await t.pause(500)
        let zoomed = await t.text(editor)
        let notTaken = await t.js(editor, "const c = document.querySelector('.graph-stage canvas'), e = new WheelEvent('wheel', {deltaY: 40, bubbles: true, cancelable: true}); c.dispatchEvent(e); return !e.defaultPrevented") as? Bool
        t.expect(notTaken == true, "plain scrolling still scrolls the note")
        await t.pause(450)
        t.equal(await t.text(editor), zoomed)
        await t.click(editor, "document.querySelectorAll('.embed-modes button')[1]")
        let flat = await t.canvas(editor)
        await t.drag(editor, "document.querySelector('.graph-stage canvas')", by: (80, 20))
        try await t.wait("the turn to be written") { (await t.text(editor)).contains("turn 75") }
        t.expect(await t.canvas(editor) != flat, "it turned")
    },
    test("Graph", "color, hiding, fit, height and editing as text") { t in
        let editor = try await t.open("N", "```graph\ny = 100x^2\n```\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('.graph-dot')")
        await t.click(editor, "document.querySelectorAll('.graph-swatch')[1]")
        await t.wrote(editor, "y = 100x^2 #red")
        t.equal(await t.js(editor, "return document.querySelector('.graph-tex annotation').textContent") as? String, "\\displaystyle y=100x^{2}", "the line shows without its tags")
        await t.js(editor, "[...document.querySelectorAll('.embed-bar button')].find((b) => b.textContent == 'Fit').click()")
        await t.wrote(editor, "free")
        await t.drag(editor, "document.querySelector('.embed-grip')", by: (0, 60))
        await t.wrote(editor, "height 400")
        await t.click(editor, "document.querySelector('.graph-dot')")
        await t.js(editor, "document.querySelector('.graph-colors').lastChild.click()")
        await t.wrote(editor, "#red #hidden")
        await t.js(editor, "[...document.querySelectorAll('.embed-bar button')].find((b) => b.textContent == 'Edit as text').click()")
        await t.pause(80)
        t.expect((await t.visible(editor)).contains("y = 100x^2 #red #hidden"), "the text shows")
        t.equal(await t.count(editor, ".memo-graph"), 1, "with the graph still below")
        await t.js(editor, "const at = v.state.doc.toString().indexOf(' #red'); v.dispatch({changes: {from: at, to: at + 13, insert: ''}})")
        t.equal(await t.js(editor, "return document.querySelector('.graph-dot').classList.contains('off')") as? Bool, false, "which follows the text")
        await t.press(("\r", 36), .shift)
        await t.pause(80)
        t.expect(!(await t.visible(editor)).contains("```"), "Shift-Return goes back to the graph")
    },
    test("Graph", "the menu adds one ready to type in; the PDF has its picture; odd blocks don't break the note") { t in
        let editor = try await t.open("N", "")
        t.w.perform(.graph)
        try await t.wait("the first line to have the keyboard") { (await t.js(editor, "return document.activeElement.classList.contains('block-input')") as? Bool) == true }
        await t.type("z = x")
        t.equal(await t.text(editor), "```graph\nz = x\n```\n")
        let url: URL? = await withCheckedContinuation { go in t.w.exportPDF { go.resume(returning: $0) } }
        let pdf = PDFDocument(url: url!)!
        t.expect(pdf.string!.contains("z = x") && !pdf.string!.contains("```"), pdf.string!)
        t.expect(t.colored(pdf) > 800, "\(t.colored(pdf)) colored points")
        let odd = try await t.open("O", "```graph\n((((\n\n- ```graph\n  y = x\n  ```\n\n```graph\n```\n\nend")
        await t.blur(odd)
        t.expect((await t.visible(odd)).contains("end"), "the rest shows")
        let list = try await t.open("L", "- item\n  ```graph\n  y = x\n  ```\n\n```graph\n```\n\nend")
        await t.blur(list)
        t.equal(await t.count(list, ".memo-graph"), 2)
        await t.click(list, "document.querySelector('.graph-line')")
        await t.js(list, graphEnd)
        await t.type("^2\ny = 1")
        t.equal(await t.text(list), "- item\n  ```graph\n  y = x^2\n  y = 1\n  ```\n\n```graph\n```\n\nend", "inside a list it keeps its indentation")
    },
]

/// Diagram blocks. How they are written and laid out is tested in web/test/diagram.test.js.
@MainActor let diagramTests: [TestCase] = [
    test("Diagram", "boxes are added, written on, moved and connected") { t in
        let editor = try await t.open("N", "")
        t.w.perform(.diagram)
        try await t.wait("the diagram to have the keyboard") { (await t.js(editor, "return document.activeElement.classList.contains('dg-stage')") as? Bool) == true }
        await t.click(t.point(await t.spot(editor, "document.querySelector('.dg-stage')", dx: -150, dy: -60), in: editor), count: 2)
        try await t.wait("a place to type") { await t.count(editor, ".dg-text") == 1 }
        await t.type("Start here\n")
        await t.wrote(editor, /^```diagram\nn1: Start here @ -?\d+,-?\d+\n```\n$/)
        await t.drag(editor, "document.querySelector('[data-node=n1]')", by: (40, 20))
        let moved = await t.text(editor)
        await t.move(editor, "document.querySelector('[data-node=n1] rect')")
        await t.drag(editor, "document.querySelectorAll('.dg-dot')[1]", by: (160, 90))
        try await t.wait("a connected box to type in") { await t.count(editor, ".dg-text") == 1 }
        await t.type("Next\n")
        let text = await t.text(editor)
        t.expect(text.contains("n2: Next @") && text.contains("n1 -> n2\n"), text)
        t.expect(text.contains(moved.split(separator: "\n")[1]), "the first stays put: \(text)")
        await t.click(editor, "document.querySelector('.dg-grab')", count: 2)
        try await t.wait("a place to write on the line") { await t.count(editor, ".dg-text") == 1 }
        await t.type("then\n")
        await t.wrote(editor, "n1 -> n2: then\n")
        try await t.wait("saving") { t.saved("N.md").contains("n1 -> n2: then") }
    },
    test("Diagram", "colors, shapes, arrows, deleting and undo") { t in
        let editor = try await t.open("N", "```diagram\na: A @ 40,40\nb: B @ 300,40\na -> b\n```\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('[data-node=a]')")
        await t.click(editor, "document.querySelector('.dg-swatch.green')")
        await t.js(editor, "const s = document.querySelector('.embed-select'); s.value = 'diamond'; s.dispatchEvent(new Event('change'))")
        await t.wrote(editor, "a: A @ 40,40 {diamond, green}")
        await t.click(editor, "document.querySelector('.dg-grab')")
        await t.js(editor, "const s = document.querySelectorAll('.embed-select')[1]; s.value = '<->'; s.dispatchEvent(new Event('change')); [...document.querySelectorAll('.embed-bar button')].find((b) => b.textContent == 'Dashed').click()")
        await t.wrote(editor, "a <-> b {dashed}")
        t.equal(await t.count(editor, ".dg-head"), 2)
        await t.click(editor, "document.querySelector('[data-node=a]')")
        await t.press(TestApp.delete)
        t.equal(await t.text(editor), "```diagram\nb: B @ 300,40\n```\n\nend", "its connections go with it")
        await t.key("z", 6, .command)
        await t.wrote(editor, "a <-> b {dashed}")
        t.equal(await t.count(editor, ".dg-node"), 2)
        await t.key("a", 0, .command)
        t.equal(await t.count(editor, ".dg-node.on"), 2, "Select All is for the diagram")
        await t.press(TestApp.down)
        await t.wrote(editor, "b: B @ 300,50")
    },
    test("Diagram", "typed connections are laid out; text mode, resizing and the PDF") { t in
        let editor = try await t.open("N", "```diagram\nEgg -> Chicken: hatches\nChicken -> Egg: lays\n```\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".dg-node"), 2); t.equal(await t.count(editor, ".dg-edge"), 2)
        t.expect((await t.text(editor)).contains("Egg -> Chicken: hatches\nChicken"), "looking doesn't change it")
        await t.click(editor, "document.querySelector('[data-node=Egg]')")
        await t.drag(editor, "document.querySelector('.dg-size')", by: (50, 30))
        await t.wrote(editor, /Egg: Egg @ \d+,\d+ \d+x\d+/)
        let url: URL? = await withCheckedContinuation { go in t.w.exportPDF { go.resume(returning: $0) } }
        let pdf = PDFDocument(url: url!)!
        for word in ["Egg", "Chicken", "hatches", "lays"] { t.expect(pdf.string!.contains(word), "the PDF should have “\(word)”") }
        t.expect(!pdf.string!.contains("->"), pdf.string!)
        await t.js(editor, "[...document.querySelectorAll('.embed-bar button')].find((b) => b.textContent == 'Edit as text').click()")
        await t.pause(80)
        t.expect((await t.visible(editor)).contains("Egg -> Chicken: hatches"), "the text shows")
        await t.js(editor, "[...document.querySelectorAll('.md-fence-bar button')].find((b) => b.textContent == 'Done')?.click()")
    },
]

extension TestApp {
    func wrote(_ editor: EditorController, _ part: String, line: Int = #line) async { let text = await text(editor); expect(text.contains(part), "no “\(part)” in: \(text)", line: line) }
    func wrote(_ editor: EditorController, _ part: some RegexComponent, line: Int = #line) async { let text = await text(editor); expect(text.firstMatch(of: part) != nil, "unexpected: \(text)", line: line) }
    /// How many points of a graph's canvas are colored, as curves and surfaces are and grids aren't.
    func inked(_ editor: EditorController) async -> Int {
        await js(editor, """
            const c = document.querySelector('.graph-stage canvas'); if (!c?.width) return 0;
            const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data; let n = 0;
            for (let i = 0; i < d.length; i += 4) if (Math.max(d[i], d[i + 1], d[i + 2]) - Math.min(d[i], d[i + 1], d[i + 2]) > 40) n++;
            return n
            """) as? Int ?? -1
    }
    func canvas(_ editor: EditorController) async -> String {
        await js(editor, "await new Promise((r) => setTimeout(r, 120)); return document.querySelector('.graph-stage canvas').toDataURL()") as? String ?? ""
    }
    /// The middle of something on the page, in the page's points.
    func spot(_ editor: EditorController, _ find: String, dx: Double = 0, dy: Double = 0) async -> NSPoint {
        let p = await js(editor, "const b = (\(find)).getBoundingClientRect(); return [b.left + b.width / 2, b.top + b.height / 2]") as? [Double] ?? [0, 0]
        return NSPoint(x: p[0] + dx, y: p[1] + dy)
    }
    func point(_ spot: NSPoint, in editor: EditorController) -> NSPoint { editor.web.convert(NSPoint(x: spot.x, y: editor.web.isFlipped ? spot.y : editor.web.bounds.height - spot.y), to: nil) }
    private func pointer(_ editor: EditorController, _ find: String, _ events: String) async {
        await js(editor, """
            const el = \(find), b = el.getBoundingClientRect(), x = b.left + b.width / 2, y = b.top + b.height / 2;
            const root = el.closest('.dg-stage') || el, wait = () => new Promise((r) => setTimeout(r, 30));
            root.setPointerCapture = () => {};
            const send = (type, dx, dy, to = root) => to.dispatchEvent(new PointerEvent(type, {bubbles: true, cancelable: true, button: 0, pointerId: 1, clientX: x + dx, clientY: y + dy}));
            \(events)
            """)
    }
    /// Presses on something on the page, moves and lets go.
    func drag(_ editor: EditorController, _ find: String, by d: (Double, Double)) async {
        await pointer(editor, find, "send('pointerdown', 0, 0, el); for (const k of [0.3, 0.7, 1]) { send('pointermove', \(d.0) * k, \(d.1) * k); await wait(); } send('pointerup', \(d.0), \(d.1)); await wait();")
        await pause(60)
    }
    func move(_ editor: EditorController, _ find: String) async { await pointer(editor, find, "send('pointermove', 0, 0, el); await wait();") }
    func colored(_ pdf: PDFDocument) -> Int {
        let page = NSBitmapImageRep(data: pdf.page(at: 0)!.thumbnail(of: NSSize(width: 400, height: 520), for: .mediaBox).tiffRepresentation!)!
        var n = 0
        for x in 0..<page.pixelsWide { for y in 0..<page.pixelsHigh { if let c = page.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.2 { n += 1 } } }
        return n
    }
    func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "\\'") + "'" }
    /// A tiny Python package in the note's folder, so installing can be tested without the internet.
    func makeWheel(_ c: TestCode) async throws {
        let r = try await c.run("python", """
            import zipfile
            with zipfile.ZipFile('memo_probe-1.0-py3-none-any.whl', 'w') as z:
                z.writestr('memo_probe.py', "word = 'works'")
                z.writestr('memo_probe-1.0.dist-info/METADATA', 'Metadata-Version: 2.1\\nName: memo-probe\\nVersion: 1.0\\n')
                z.writestr('memo_probe-1.0.dist-info/WHEEL', 'Wheel-Version: 1.0\\nGenerator: memo\\nRoot-Is-Purelib: true\\nTag: py3-none-any\\n')
                z.writestr('memo_probe-1.0.dist-info/RECORD', 'memo_probe.py,,\\nmemo_probe-1.0.dist-info/METADATA,,\\nmemo_probe-1.0.dist-info/WHEEL,,\\nmemo_probe-1.0.dist-info/RECORD,,\\n')
            """)
        expect(r.ok, r.all)
    }
}
extension TestCode {
    /// Runs a block that asks something, and answers it.
    func run(_ language: String, _ code: String, answer: String) async throws -> TestResult {
        let id = start(language, code)
        try? await Task.sleep(for: .milliseconds(1500))
        session.input(answer)
        return try await finish(id)
    }
}
#endif
