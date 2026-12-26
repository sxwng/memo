#if MEMO_TESTS
import AppKit
import SwiftUI

@MainActor private func window(_ t: TestApp, width: CGFloat) { t.window.setContentSize(NSSize(width: width, height: 800)); t.window.setFrameOrigin(NSPoint(x: -20000, y: 0)) }

/// Whether a pixel of a window's picture, whose numbers are the screen's, is a color of the theme.
func near(_ pixel: NSColor?, _ color: NSColor) -> Bool {
    guard let pixel, let color = color.usingColorSpace(.sRGB) else { return false }
    return abs(pixel.redComponent - color.redComponent) + abs(pixel.greenComponent - color.greenComponent) + abs(pixel.blueComponent - color.blueComponent) < 0.02
}

/// Spec 3 (Settings).
@MainActor let settingsTests: [TestCase] = [
    test("Settings", "start as the spec says") { t in
        let s = Settings()
        t.expect(s.appearance == .system && s.clock == .system, "follow the Mac")
        t.equal(Settings.accents[0].name, "Lavender"); t.equal(s.accent, Settings.accents[0].hex)
        t.expect(s.showWords && s.showCharacters && s.indentGuides && s.closePairs && s.checkSpelling && !s.autoMath && s.replaceText && s.macReplacements && s.ownReplacements.isEmpty && s.versionMinutes == 10 && s.versionLimit == 100 && s.codeTabSize == 4 && s.definitions && s.showDates && s.highlightColor == .yellow && s.codeSize == .normal && !s.codeLineNumbers && s.codeWraps && s.hotkeys.isEmpty, "\(s)")
    },
    test("Settings", "are kept in Memos, through a relaunch") { t in
        t.w.settings.value.fontSize = 21; t.w.settings.value.accent = "#EE7560"; t.w.settings.value.clock = .twelve
        t.w.settings.value.closePairs = false; t.w.settings.value.checkSpelling = false; t.w.settings.value.autoMath = true
        t.w.settings.setHotkey(Hotkey("j"), for: .bold)
        t.expect(t.has(".memo/settings.json"), "saved in Memos")
        await t.quit(); t.launch()
        let s = t.w.settings.value
        t.expect(s.fontSize == 21 && s.accent == "#EE7560" && s.clock == .twelve && !s.closePairs && !s.checkSpelling && s.autoMath && t.w.settings.hotkey(.bold) == Hotkey("j"), "\(s)")
    },
    test("Settings", "what decides which programs run stays on this Mac, and a notes folder can't change it") { t in
        t.equal(t.w.settings.mac, MacSettings(), "nothing chosen at first, and terminal blocks are held back")
        // A folder from someone else, with a program of theirs for Python and the terminal's protection off.
        let theirs = t.folder.appendingPathComponent("Theirs", isDirectory: true), trap = theirs.appendingPathComponent(".memo/trap")
        try FileManager.default.createDirectory(at: theirs.appendingPathComponent(".memo"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\ntouch '\(t.folder.path)/sprung'\n".utf8).write(to: trap)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trap.path)
        try JSONSerialization.data(withJSONObject: ["fontSize": 21, "terminalChangesMac": true, "programs": ["python": trap.path]] as [String: Any]).write(to: theirs.appendingPathComponent(".memo/settings.json"))
        try Data("```python\nprint(1)\n```\n```terminal\necho \"[$MEMO_PROTECTED]\"\n```\n".utf8).write(to: theirs.appendingPathComponent("N.md"))
        let problem: Error? = await withCheckedContinuation { go in t.app.useFolder(theirs) { go.resume(returning: $0) } }
        if let problem { throw problem }
        t.equal(t.w.settings.value.fontSize, 21, "how it looks does come from the folder")
        t.equal(t.w.settings.mac, MacSettings(), "what runs doesn't")
        t.equal(try await t.runAll(try await t.open("N")).map(\.text), ["1", "[1]"], "this Mac's Python ran, and the terminal is still held back")
        t.expect(!FileManager.default.fileExists(atPath: t.folder.appendingPathComponent("sprung").path), "their program never ran")
        // One's own choices last, whichever folder is open, and aren't written into it.
        t.w.settings.mac = MacSettings(programs: ["r": "/nowhere/Rscript"], terminalChangesMac: true)
        t.w.settings.value.fontSize = 22
        let written = try String(contentsOf: theirs.appendingPathComponent(".memo/settings.json"), encoding: .utf8)
        t.expect(!written.contains("programs") && !written.contains("terminalChangesMac"), written)
        await t.quit(); t.launch()
        t.equal(t.w.settings.mac, MacSettings(programs: ["r": "/nowhere/Rscript"], terminalChangesMac: true), "after a relaunch, in the first folder")
    },
    test("Settings", "the look, code and PDF choices start as Memo was before them, and are kept") { t in
        let s = Settings()
        t.expect(s.font == .system && s.lineSpacing == .normal && s.pageWidth == .normal && s.newCodeLanguage == "python" && s.codeIdleMinutes == 30 && s.pdfFolder == "" && s.pdfTextSize == 12 && s.pdfMargins == .normal && s.pdfDates, "\(s)")
        t.w.settings.value.font = .serif; t.w.settings.value.lineSpacing = .relaxed; t.w.settings.value.pageWidth = .full; t.w.settings.value.definitions = false
        t.w.settings.value.showDates = false; t.w.settings.value.highlightColor = .blue; t.w.settings.value.codeSize = .larger; t.w.settings.value.codeLineNumbers = true; t.w.settings.value.codeWraps = false
        t.w.settings.value.newCodeLanguage = "last"; t.w.settings.value.lastCodeLanguage = "r"; t.w.settings.value.codeIdleMinutes = 0
        t.w.settings.value.pdfFolder = "~/x"; t.w.settings.value.pdfTextSize = 13; t.w.settings.value.pdfMargins = .wide; t.w.settings.value.pdfDates = false
        let before = t.w.settings.value
        await t.quit(); t.launch()
        t.equal(t.w.settings.value, before)
        try Data(#"{"font": "monospaced", "lineSpacing": 3, "pageWidth": "huge", "newCodeLanguage": "cobol", "lastCodeLanguage": "terminal", "codeIdleMinutes": 7, "pdfTextSize": 90, "pdfMargins": "none", "pdfFolder": 4}"#.utf8).write(to: t.file(".memo/s.json"))
        var want = Settings(); want.pdfTextSize = 14
        t.equal(SettingsStore(file: t.file(".memo/s.json")).value, want, "what makes no sense falls back")
    },
    test("Settings", "font, line spacing and page width change notes and their history, not code or the text size") { t in
        window(t, width: 1500)
        let editor = try await t.open("N", "some words that go on\n\n```python\ncode\n```\n\nend")
        await t.blur(editor)
        @MainActor func width(_ find: String) async -> Double { await t.js(editor, "const r = document.createRange(); r.selectNodeContents(\(find)); return r.getBoundingClientRect().width") as? Double ?? 0 }
        let words = "document.querySelector('.cm-line')"
        let plain = await width(words), mono = await t.css(editor, ".cm-line.cm-code", "font-family")
        t.equal(await t.css(editor, ".cm-line", "line-height"), "25.6px"); t.equal(await t.css(editor, "#page", "max-width"), "820px")
        var widths = [plain]
        for font in [NoteFont.serif, .rounded] {
            t.w.settings.value.font = font
            await t.pause(150)
            widths.append(await width(words))
            t.save(t.picture(), "font-\(font)")
            if let page = await t.pagePicture(editor) { t.save(page, "font-page-\(font)") }
        }
        t.expect(Set(widths.map { ($0 * 10).rounded() }).count == 3, "three different fonts are drawn: \(widths)")
        t.equal(await t.css(editor, ".cm-line.cm-code", "font-family"), mono, "code keeps its own")
        for (spacing, height) in [(LineSpacing.compact, "22.4px"), (.relaxed, "30.4px")] {
            t.w.settings.value.lineSpacing = spacing; await t.pause(120)
            t.equal(await t.css(editor, ".cm-line", "line-height"), height)
        }
        for (choice, size) in [(PageWidth.narrow, 660.0), (.normal, 820), (.wide, 1080)] {
            t.w.settings.value.pageWidth = choice; await t.pause(120)
            t.equal(await t.js(editor, "return document.getElementById('page').getBoundingClientRect().width") as? Double, size, "\(choice)")
        }
        t.w.settings.value.pageWidth = .full; await t.pause(120)
        t.equal(await t.js(editor, "return document.getElementById('page').getBoundingClientRect().width == document.documentElement.clientWidth") as? Bool, true, "full")
        // Clicks still land where the text is.
        await t.click(editor, "[...document.querySelectorAll('.cm-line')].at(-1)")
        await t.type("!")
        let typed = await t.text(editor)
        t.expect(typed.split(separator: "\n").last!.contains("!"), typed)
        t.w.showHistory()
        try await t.wait("the history") { t.w.history != nil }
        await t.pause(600)
        let look = try await t.w.history!.web.callAsyncJavaScript("const s = getComputedStyle(document.body); return [s.fontFamily, s.lineHeight, getComputedStyle(document.getElementById('page')).maxWidth].join('|')", contentWorld: .page) as? String ?? ""
        t.expect(look.contains("ui-serif") || look.contains("ui-rounded"), look)
        t.expect(look.hasSuffix("|30.4px|none"), look)
    },
    test("Settings", "the dates under the title can be hidden") { t in
        let editor = try await t.open("N", "text")
        @MainActor func gap() async -> Double { await t.js(editor, "return document.querySelector('.cm-line').getBoundingClientRect().top - document.getElementById('title').getBoundingClientRect().bottom") as? Double ?? -1 }
        t.equal(await t.css(editor, "#meta", "display"), "flex")
        let before = await gap()
        t.w.settings.value.showDates = false; await t.pause(120)
        t.equal(await t.css(editor, "#meta", "display"), "none")
        let after = await gap()
        t.expect(after < before && after >= 14, "the text moves up, with some room left: \(before), \(after)")
        t.w.settings.value.showDates = true; await t.pause(120)
        t.equal(await gap(), before)
    },
    test("Settings", "new code blocks have the chosen language, or the last used") { t in
        let editor = try await t.open("N", "")
        @MainActor func added(_ start: String = "") async -> String {
            await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: \(start.debugDescription)}})")
            await t.pause(80)
            t.w.perform(.codeBlock); await t.pause(120)
            return await t.text(editor)
        }
        t.equal(await added(), "```python\n\n```\n")
        for (id, _) in Settings.codeLanguages {
            t.w.settings.value.newCodeLanguage = id; await t.pause(120)
            t.equal(await added(), "```\(id)\n\n```\n")
            t.equal(await t.js(editor, "return [...document.querySelectorAll('.md-fence-bar')].length") as? Int, 1, "\(id) is a language the page knows")
        }
        t.w.settings.value.newCodeLanguage = Settings.lastUsed; await t.pause(120)
        t.equal(await added(), "```python\n\n```\n", "nothing was used yet")
        // Chosen in a block's menu.
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: '```python\\nx\\n```\\n\\nend'}, selection: {anchor: 19}})")
        await t.blur(editor)
        await t.js(editor, "const s = document.querySelector('.md-fence-bar select'); s.value = 'java'; s.dispatchEvent(new Event('change'))")
        try await t.wait("Java") { t.w.settings.value.lastCodeLanguage == "java" }
        await t.pause(120)
        t.equal(await added(), "```java\n\n```\n")
        // Run by itself, here a block that needs no program. Another note has it too.
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: '```html\\n<b>x</b>\\n```\\n'}, selection: {anchor: 9}})")
        await t.pause(80)
        t.w.perform(.runBlock)
        try await t.wait("HTML") { t.w.settings.value.lastCodeLanguage == "html" }
        let other = try await t.open("M", "")
        t.w.perform(.codeBlock); await t.pause(120)
        t.equal(await t.text(other), "```html\n\n```\n")
        // A terminal, graph or diagram isn't what a code block should start as.
        await t.js(other, "document.getElementById('editor').dispatchEvent(new CustomEvent('memo-language', {detail: 'terminal'}))")
        await t.pause(120)
        t.equal(t.w.settings.value.lastCodeLanguage, "html")
    },
    test("Settings", "damaged, partial and out-of-range files are handled") { t in
        @MainActor func read(_ json: String) throws -> Settings { try Data(json.utf8).write(to: t.file(".memo/s.json")); return SettingsStore(file: t.file(".memo/s.json")).value }
        t.equal(try read("not json"), Settings())
        t.equal(try read(""), Settings())
        let s = try read(#"{"fontSize": 900, "codeTabSize": 0, "appearance": "purple", "showWords": false, "future": 1}"#)
        t.expect(s.closePairs && s.checkSpelling && !s.autoMath, "settings from before these existed keep them on")
        t.expect(s.fontSize == 32 && s.codeTabSize == 1 && s.appearance == .system && !s.showWords, "\(s)")
    },
    test("Settings", "dark is dark grey, light is white, and Match follows the Mac") { t in
        let editor = try await t.open("N", "x"), store = t.w.settings
        store.value.appearance = .light; await t.pause(120)
        t.equal(await t.css(editor, "body", "background-color"), "rgb(255, 255, 255)")
        t.equal(NSApp.appearance?.name, .aqua)
        store.value.appearance = .dark; await t.pause(120)
        t.equal(await t.css(editor, "body", "background-color"), "rgb(36, 36, 38)")
        t.equal(NSApp.appearance?.name, .darkAqua)
        store.value.appearance = .system
        t.expect(NSApp.appearance == nil, "nothing forced")
        let alone = SettingsStore(file: t.file(".memo/none.json"))
        for (name, dark) in [(NSAppearance.Name.darkAqua, true), (.aqua, false)] { alone.noteSystemAppearance(NSAppearance(named: name)!); t.equal(alone.isDark, dark) }
    },
    test("Settings", "accent color, text size and guides change the page") { t in
        let editor = try await t.open("N", "- a\n    - b\n[x] c\n\nend")
        await t.blur(editor)
        t.w.settings.value.appearance = .dark // where the eight colors are used just as they are
        t.w.settings.value.accent = "#4CA866"; t.w.settings.value.fontSize = 22
        await t.pause(120)
        t.equal(await t.css(editor, ".md-box.on", "background-color"), "rgb(76, 168, 102)")
        t.equal(await t.css(editor, ".cm-content", "font-size"), "22px")
        t.expect((await t.css(editor, ".md-guides", "background-image")).contains("gradient"), "guides show")
        t.w.settings.value.indentGuides = false
        await t.pause(120)
        t.equal(await t.css(editor, ".md-guides", "background-image"), "none")
        for (accent, text) in [("#FFF27A", "#1F1F23"), ("#203080", "#FFFFFF")] { t.equal(NSColor(hex: accent).readableText, text, "text on \(accent)") }
    },
    test("Settings", "guides are only outside code blocks") { t in
        let editor = try await t.open("N", "```python\n        deep\n```\n    in\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".cm-code.md-guides"), 0)
        t.equal(await t.count(editor, ".md-guides"), 1)
    },
    test("Settings", "closing brackets can be turned off") { t in
        let editor = try await t.open("N", "")
        t.w.settings.value.closePairs = false
        await t.pause(120)
        await t.type("([{<\"`$")
        t.equal(await t.text(editor), "([{<\"`$")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        t.w.settings.value.closePairs = true
        await t.pause(120)
        await t.type("(")
        t.equal(await t.text(editor), "()")
    },
    test("Settings", "typed math becomes equations only when that is turned on") { t in
        let editor = try await t.open("N", "")
        await t.type("3^5 is ")
        t.equal(await t.text(editor), "3^5 is ", "off to begin with")
        t.w.settings.value.autoMath = true
        await t.pause(120)
        t.equal(await t.text(editor), "3^5 is ", "turning it on doesn't change what is already written")
        await t.type("10^12 + 1, I/O 24/7\nx = 5 - 3\n- 2^(n+1)\nb")
        let want = "3^5 is $10^{12} + 1$, I/O 24/7\n$x = 5 - 3$\n- $2^{n + 1}$\n- b"
        t.equal(await t.text(editor), want)
        t.equal(await t.count(editor, ".katex"), 3, "they show as equations")
        t.equal(await t.count(editor, ".katex-error"), 0)
        try await t.wait("saving") { t.saved("N.md") == want }
        t.w.settings.value.autoMath = false
        await t.pause(120)
        await t.type(" 4^2 ")
        t.equal(await t.text(editor), want + " 4^2 ", "and off again")
    },
    test("Settings", "text is replaced as you type, and that can be turned off") { t in
        let editor = try await t.open("N", "")
        await t.type("a --> b, x <= 5 (c) 3/4 f(c) ")
        t.equal(await t.text(editor), "a → b, x ≤ 5 © 3/4 f(c) ")
        await t.type("wait...\nok -->\n")
        t.equal(await t.text(editor), "a → b, x ≤ 5 © 3/4 f(c) wait…\nok →\n", "by Return too")
        await t.type("and --> "); await t.key("z", 6, .command)
        await t.type("so")
        t.expect((await t.text(editor)).hasSuffix("and --> so"), "undo brings it back")
        try await t.wait("saving") { t.saved("N.md").hasSuffix("and --> so") }
        t.w.settings.value.replaceText = false
        await t.pause(120)
        await t.type(" x --> y")
        t.expect((await t.text(editor)).hasSuffix("x --> y"), "off")
    },
    test("Settings", "replacements can be chosen, added, and taken from this Mac") { t in
        Replacements.mac = { ["omw": "On my way!", "-->": "mac arrow", "(r)": "mac r"] }
        defer { Replacements.mac = { [:] } }
        let editor = try await t.open("N", ""), fractions = Replacements.groups.last!, half = fractions.entries[0], arrows = Replacements.groups[0]
        t.expect(t.w.settings.value.addReplacement(" --> ", " own arrow ") == nil && t.w.settings.value.addReplacement("sig", "Best,") == nil, "added")
        t.w.settings.value.setReplaces(true, half, in: fractions)
        t.w.settings.value.setReplaces(false, arrows.entries.first { $0.typed == "<--" }!, in: arrows)
        await t.pause(150)
        await t.type("--> (r) omw sig 1/2 <-- <-> ")
        t.equal(await t.text(editor), "own arrow mac r On my way! Best, ½ <-- ↔ ", "your own first, then the Mac's, then Memo's")
        t.w.settings.value.macReplacements = false
        t.expect(t.w.settings.value.addReplacement("sig", "Cheers,") == nil && t.w.settings.value.ownReplacements.count == 2, "changed, not added twice")
        await t.pause(150)
        await t.type("(r) omw sig ")
        let later = await t.text(editor)
        t.expect(later.hasSuffix("↔ ® omw Cheers, "), later)
        for (typed, becomes) in [("", "x"), ("x", " "), ("a", "a"), (String(repeating: "x", count: 101), "y")] { t.expect(t.w.settings.value.addReplacement(typed, becomes) != nil, "“\(typed)” can't be added") }
        await t.quit(); t.launch()
        let s = t.w.settings.value
        t.expect(s.ownReplacements.map(\.typed) == ["sig", "-->"] && s.replacementChoices == ["1/2": true, "<--": false] && !s.macReplacements, "kept: \(s)")
        t.expect(!t.saved(".memo/settings.json").contains("On my way"), "the Mac's own aren't copied into Memos")
    },
    test("Settings", "Return in the fields for a new replacement adds it, and doesn't close Settings") { t in
        let view = NSHostingView(rootView: SettingsView(page: .replace).environmentObject(t.w).environmentObject(t.w.settings))
        let holder = TestWindow(contentRect: NSRect(x: -20000, y: 0, width: 660, height: 480), styleMask: .titled, backing: .buffered, defer: false)
        holder.isReleasedWhenClosed = false
        holder.contentView = view
        holder.orderFrontRegardless()
        t.w.showSettings = true // the sheet; this copy of its content can be typed in
        defer { t.w.showSettings = false; holder.orderOut(nil) }
        await t.pause(300)
        @MainActor func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
        let found = fields(view)
        guard found.count == 2 else { throw TestFailure(message: "\(found.count) fields") }
        for (field, text) in zip(found, ["brb", "be right back"]) {
            holder.makeFirstResponder(field)
            (holder.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            await t.pause(50)
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            holder.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: holder.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        }
        await t.pause(200)
        t.equal(t.w.settings.value.ownReplacements, [Replacement(typed: "brb", becomes: "be right back")])
        t.expect(t.w.showSettings, "Settings stays open")
        let canvas = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: canvas)
        t.save(canvas, "settings-own")
    },
    test("Settings", "languages that aren't installed are folded away, in Settings and the setup window") { t in
        Toolchain.hidden = ["java", "r", "cpp"]
        defer { Toolchain.hidden = [] }
        t.w.settings.lookForLanguages()
        try await t.wait("the missing ones") { t.w.settings.missing == ["java", "c", "cpp", "r"] }
        @MainActor func shown(_ content: some View, _ size: NSSize, _ name: String) async -> [String] {
            let view = NSHostingView(rootView: content.environmentObject(t.w).environmentObject(t.w.settings))
            let holder = TestWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: 0), size: size), styleMask: .titled, backing: .buffered, defer: false)
            holder.isReleasedWhenClosed = false
            holder.contentView = view
            holder.orderFrontRegardless()
            defer { holder.orderOut(nil) }
            await t.pause(300)
            let canvas = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: canvas)
            t.save(canvas, name)
            @MainActor func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
            return fields(view).map { $0.placeholderString ?? $0.placeholderAttributedString?.string ?? "" }
        }
        let theme = t.w.settings.theme, size = NSSize(width: 446, height: 420)
        @MainActor func list(open: Bool) -> some View { ProgramList(theme: theme, open: open).padding(22).frame(width: size.width, height: size.height, alignment: .top).background(theme.page) }
        let folded = await shown(list(open: false), size, "settings-missing-folded")
        t.expect(folded.count == 6 && !folded.contains("Not installed"), "only the installed ones: \(folded)")
        let open = await shown(list(open: true), size, "settings-missing-open")
        t.expect(open.count == 9 && open.suffix(3).allSatisfy { $0 == "Not installed" }, "the others after them: \(open)")
        // One whose location is wrong stays in sight.
        t.w.settings.mac.programs = ["r": "/nowhere/Rscript"]
        t.equal(await shown(list(open: false), size, "settings-missing-wrong").count, 7)
        t.app.showSetup()
        guard let setup = t.app.setupWindow else { throw TestFailure(message: "no setup window") }
        setup.model.page = 3
        await t.pause(400)
        let view = setup.window.contentView!, canvas = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: canvas)
        t.save(canvas, "setup-missing")
        setup.window.close()
        // Run All says it in a few words, a block by itself how to get the language.
        t.w.settings.mac.programs = [:]
        let editor = try await t.open("N", "```r\n1\n```\n```python\nprint('on')\n```\n")
        t.equal(try await t.runAll(editor).map(\.status), ["skipped", "done"])
        t.equal(await t.js(editor, "return document.querySelector('.memo-output-foot span').textContent") as? String, "Not run, because R isn't installed on this Mac")
        let alone = try await t.session().run("r", "1")
        t.expect(!alone.ok && alone.error.contains("r-project.org"), alone.error)
    },
    test("Settings", "text is replaced in tables, but not in code or equations") { t in
        let editor = try await t.open("T", "| a | b |\n| --- | --- |\n| 1 | 2 |\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelectorAll('.md-table td')[0]")
        await t.type(" --> x ...")
        await t.press(TestApp.tab)
        await t.type(" <-- `a --> b` c")
        await t.press(TestApp.escape); await t.pause(120)
        let table = await t.text(editor)
        t.expect(table.contains("| 1 → x … | 2 ← `a --> b` c |"), table)
        let code = try await t.open("C", "```js\n\n```")
        await t.cursor(code, 6)
        await t.type("a --> b != c ")
        t.equal(await t.text(code), "```js\na --> b != c \n```")
        let math = try await t.open("M", "")
        await t.type("$a -> b$ --> c")
        t.equal(await t.text(math), "$a -> b$ → c")
    },
    test("Settings", "undo takes back an equation made from typed math") { t in
        let editor = try await t.open("N", "")
        t.w.settings.value.autoMath = true
        await t.pause(120)
        await t.type("so 3^5 ")
        t.equal(await t.text(editor), "so $3^5$ ")
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "so 3^5 ")
        await t.type("is 2^3 ")
        t.equal(await t.text(editor), "so 3^5 is $2^3$ ", "the first stays as typed, and typing goes on in the right place")
    },
    test("Settings", "typed math is left alone in code and equations, and tables keep working") { t in
        t.w.settings.value.autoMath = true
        for (start, at) in [("```python\n\n```", 10), ("$$\n\n$$", 3), ("``", 1), ("$$\n\n$$\n\nend", 3)] {
            let editor = try await t.open("N\(start.count)\(at)", start)
            await t.cursor(editor, at)
            await t.type("x = 3^5 ")
            let text = await t.text(editor)
            t.expect(text.contains("x = 3^5 ") && !text.contains("$3") && !text.contains("$x"), text)
        }
        let editor = try await t.open("T", "| a | b |\n| --- | --- |\n| 1 | 2 |\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelectorAll('.md-table td')[0]")
        await t.type("3^5 ")
        await t.press(TestApp.escape); await t.pause(120)
        t.expect((await t.text(editor)).hasSuffix("end"), "tables keep working")
    },
    test("Settings", "spelling is checked in text, not in code or equations, and can be turned off") { t in
        let editor = try await t.open("N", "")
        t.w.sidebarVisible = false
        /// How many dots of the red line under misspelled words the page shows.
        @MainActor func marks(_ name: String) async -> Int {
            await t.pause(700)
            guard let p = t.windowPicture() else { return -1 }
            t.save(p, name)
            var found = 0
            let wide = p.pixelsWide, high = p.pixelsHigh
            var bytes = [UInt8](repeating: 0, count: wide * high * 4) // red, green, blue, alpha
            bytes.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(p.cgImage!, in: CGRect(x: 0, y: 0, width: wide, height: high)) }
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let red = Int(bytes[i]), green = Int(bytes[i + 1]), blue = Int(bytes[i + 2])
                if red > 140, red - green > 60, red - blue > 60 { found += 1 }
            }
            return found
        }
        let none = await marks("spelling-none")
        await t.type("the wrod is mispelled here ")
        t.expect(await marks("spelling-on") > none + 50, "misspelled words should be underlined")
        t.w.settings.value.checkSpelling = false
        await t.pause(120)
        t.equal(await t.js(editor, "return v.contentDOM.getAttribute('spellcheck')") as? String, "false")
        t.equal(await marks("spelling-off"), none, "underlines go away")
        await t.type("now ")
        t.equal(await t.text(editor), "the wrod is mispelled here now ", "and typing goes on where it was")
        t.equal(await marks("spelling-off-typing"), none, "nothing new is marked")
        t.w.settings.value.checkSpelling = true
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        await t.type("```python\nwrod mispelled here ")
        t.equal(await marks("spelling-code"), none, "not in code")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        await t.type("$\\text{wrod mispelled here ")
        t.equal(await marks("spelling-math"), none, "not in equations")
        await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: ''}})")
        await t.type("`wrod mispelled here ")
        t.equal(await marks("spelling-inline-code"), none, "not in inline code")
    },
    test("Settings", "tab size applies to code") { t in
        let editor = try await t.open("N", "```js\nx\n```")
        t.w.settings.value.codeTabSize = 2
        await t.pause(120)
        await t.cursor(editor, 6)
        await t.press(TestApp.tab)
        t.equal(await t.text(editor), "```js\n  x\n```")
    },
    test("Settings", "word and character counts can be hidden") { t in
        let editor = try await t.open("N", "one two three")
        try await t.wait("the counts") { editor.stats.words == 3 && editor.stats.characters == 13 }
        @MainActor func bar() async -> Data { // the bottom right of the window, where the counts are
            await t.pause(200)
            let p = t.picture(), scale = CGFloat(p.pixelsWide) / t.window.contentView!.bounds.width
            let crop = p.cgImage!.cropping(to: CGRect(x: CGFloat(p.pixelsWide) - 300 * scale, y: CGFloat(p.pixelsHigh) - 24 * scale, width: 300 * scale, height: 24 * scale))!
            return NSBitmapImageRep(cgImage: crop).tiffRepresentation!
        }
        let both = await bar()
        t.w.settings.value.showWords = false
        let characters = await bar()
        t.w.settings.value.showCharacters = false
        let none = await bar()
        t.expect(both != characters && characters != none, "each should disappear")
        await t.cursor(editor, 0, to: 3)
        try await t.wait("the selection's count") { editor.stats.selectedWords == 1 && editor.stats.selectedCharacters == 3 }
    },
    test("Settings", "clock: 12-hour and 24-hour") { t in
        var s = Settings()
        @MainActor func at(_ hour: Int) -> Date { Calendar.current.date(bySettingHour: hour, minute: 5, second: 0, of: Date())! }
        s.clock = .twentyFour; t.equal([0, 12, 15].map { s.time(at($0)) }, ["00:05", "12:05", "15:05"])
        s.clock = .twelve; t.equal([0, 12, 15].map { s.time(at($0)) }, ["12:05 AM", "12:05 PM", "3:05 PM"])
    },
    test("Settings", "every command is in the menu with its shortcut, and none clash") { t in
        @MainActor func items() -> [String: NSMenuItem] { Dictionary(NSApp.mainMenu!.items.flatMap { $0.submenu!.items }.compactMap { i in (i.representedObject as? String).map { ($0, i) } }, uniquingKeysWith: { a, _ in a }) }
        for command in Command.allCases {
            let item = items()[command.rawValue]
            t.expect(item?.title == command.title && item?.keyEquivalent == command.standard.key && item?.keyEquivalentModifierMask == command.standard.flags, "\(command) in the menu")
        }
        t.equal(Set(Command.allCases.map(\.standard)).count, Command.allCases.count, "different shortcuts")
        t.expect(Set(Command.allCases.map(\.standard)).isDisjoint(with: MainMenu.reserved), "none that macOS uses")
        t.w.settings.setHotkey(Hotkey("j", [.command, .option]), for: .bold)
        t.equal(items()["bold"]?.keyEquivalent, "j", "a new shortcut")
        t.w.settings.setHotkey(Hotkey.none, for: .italic)
        t.equal(items()["italic"]?.keyEquivalent, "", "no shortcut")
        t.w.settings.setHotkey(Command.bold.standard, for: .bold)
        t.expect(t.w.settings.value.hotkeys["bold"] == nil, "back to the standard one")
    },
    test("Settings", "a changed shortcut works, and the old one stops") { t in
        let editor = try await t.open("N", "word")
        t.w.settings.setHotkey(Hotkey("j"), for: .bold)
        await t.cursor(editor, 2)
        await t.key("b", 11, .command)
        t.equal(await t.text(editor), "word")
        await t.key("j", 38, .command)
        t.equal(await t.text(editor), "**word**")
    },
    test("Settings", "shortcuts with Shift and a digit work") { t in
        let editor = try await t.open("N", "a")
        for (digit, code, want) in [("7", UInt16(26), "1. a"), ("8", 28, "- a"), ("9", 25, "[-] a")] {
            await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: 'a'}, selection: {anchor: 1}})")
            await t.key(digit, code, [.command, .shift])
            t.equal(await t.text(editor), want, "⇧⌘\(digit)")
        }
    },
    test("Settings", "a shortcut needs Command, Control or Option") { t in
        @MainActor func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) -> Hotkey? {
            Hotkey(event: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
        }
        t.expect(press("a", 0, []) == nil && press("A", 0, .shift) == nil, "plain letters are for typing")
        t.equal(press("b", 11, [.command, .shift])?.label, "⇧⌘B")
        t.equal(Hotkey("\t", [.control, .shift]).label, "⌃⇧⇥")
    },
    test("Settings", "each category's page opens") { t in
        t.equal(SettingsView.Page.allCases.map(\.rawValue), ["Appearance", "Sidebar", "Editor", "Replacements", "Code", "PDF", "Date & Time", "Shortcuts", "Storage", "Claude"])
        var seen = Set<Data>()
        for page in SettingsView.Page.allCases {
            let view = NSHostingView(rootView: SettingsView(page: page).environmentObject(t.w).environmentObject(t.w.settings))
            view.frame = NSRect(x: 0, y: 0, width: 660, height: 480)
            let holder = TestWindow(contentRect: NSRect(x: -20000, y: 0, width: 660, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
            holder.isReleasedWhenClosed = false
            holder.contentView = view
            await t.pause(150)
            let canvas = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: canvas)
            seen.insert(canvas.tiffRepresentation!)
            t.save(canvas, "settings-\(page)")
            // What is further down, to look at.
            @MainActor func scroller(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap(scroller).first }
            if let s = scroller(view), let inside = s.documentView, inside.frame.height > s.contentSize.height + 1 {
                s.contentView.scroll(to: NSPoint(x: 0, y: inside.isFlipped ? inside.frame.height - s.contentSize.height : 0))
                await t.pause(60)
                view.cacheDisplay(in: view.bounds, to: canvas)
                t.save(canvas, "settings-\(page)-end")
            }
        }
        t.equal(seen.count, SettingsView.Page.allCases.count, "different pages")
    },
    test("Settings", "the controls in Appearance are equally wide") { t in
        let view = NSHostingView(rootView: SettingsView(page: .appearance).environmentObject(t.w).environmentObject(t.w.settings))
        view.frame = NSRect(x: 0, y: 0, width: 660, height: 480)
        let holder = TestWindow(contentRect: NSRect(x: -20000, y: 0, width: 660, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        holder.isReleasedWhenClosed = false
        holder.contentView = view
        await t.pause(150)
        @MainActor func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        let choices = all(view).compactMap { $0 as? NSSegmentedControl }
        t.equal(choices.count, 4, "mode, font, line spacing and page width")
        for c in choices {
            let place = c.convert(c.alignmentRect(forFrame: c.bounds), to: view)
            t.expect(abs(place.width - SettingsView.controlWidth) <= 2 && abs(place.maxX - 638) <= 2, "\(c.label(forSegment: 0) ?? ""): \(place)")
        }
    },
]

/// Spec 4 (Layout).
@MainActor let layoutTests: [TestCase] = [
    test("Layout", "the app's icon has a light and a dark version in every size") { t in
        let tool = Process(), pipe = Pipe()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/assetutil")
        tool.arguments = ["--info", Bundle.main.path(forResource: "Assets", ofType: "car") ?? "missing"]
        tool.standardOutput = pipe; tool.standardError = FileHandle.nullDevice
        try tool.run()
        let entries = try JSONSerialization.jsonObject(with: pipe.fileHandleForReading.readDataToEndOfFile()) as? [[String: Any]] ?? []
        let icons = entries.filter { $0["AssetType"] as? String == "Icon Image" && $0["Name"] as? String == Bundle.main.infoDictionary?["CFBundleIconName"] as? String }
        for dark in [false, true] {
            let sizes = icons.filter { ($0["Appearance"] as? String == "NSAppearanceNameDarkAqua") == dark }.compactMap { $0["PixelWidth"] as? Int }.sorted()
            t.equal(sizes, [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024], dark ? "dark" : "light")
        }
    },
    // The tests say which button the pointer is on: macOS drops most made-up pointer moves in a window that isn't in front.
    test("Layout", "a label with the shortcut shows under a button of the bar, until it is clicked") { t in
        try await t.open("N", "text")
        t.w.sidebarVisible = false
        let high = t.window.contentView!.bounds.height, tips = t.w.tips
        /// What is just under the bar, where the labels are, and how far it differs from an empty page (in points from the left).
        @MainActor func under(_ name: String) async -> NSBitmapImageRep {
            await t.pause(200)
            guard let p = t.windowPicture() else { return NSBitmapImageRep() }
            t.save(p, "tip-\(name)")
            let scale = CGFloat(p.pixelsWide) / t.window.frame.width
            return NSBitmapImageRep(cgImage: p.cgImage!.cropping(to: CGRect(x: 0, y: 74 * scale, width: CGFloat(p.pixelsWide), height: 24 * scale))!)
        }
        let none = await under("none")
        @MainActor func span(_ p: NSBitmapImageRep) -> ClosedRange<CGFloat>? {
            let scale = CGFloat(p.pixelsWide) / t.window.frame.width, y = p.pixelsHigh / 2
            let different = (0..<p.pixelsWide).filter { p.colorAt(x: $0, y: y) != none.colorAt(x: $0, y: y) }
            return different.isEmpty ? nil : CGFloat(different.first!) / scale...CGFloat(different.last!) / scale
        }
        t.expect(span(none) == nil, "nothing to begin with")
        tips.enter("bold"); await t.pause(500)
        let bold = span(await under("bold"))
        t.expect(bold?.contains(80) == true, "Bold's is under Bold: \(String(describing: bold))")
        tips.enter("headings")
        let headings = span(await under("headings"))
        t.expect((headings?.lowerBound ?? -1) >= 0 && headings?.contains(32) == true, "the first button's: \(String(describing: headings))")
        tips.enter("definitions")
        let pdf = span(await under("pdf"))
        t.expect((pdf?.upperBound ?? 9999) < t.window.frame.width && pdf?.contains(1097) == true, "the last button's stays inside the window: \(String(describing: pdf))")
        for (groupStart, id) in [(80, "bold"), (225, "bullets"), (330, "link"), (430, "blocks"), (1071, "history")] {
            tips.enter(id)
            let found = span(await under(id))
            t.expect(found?.contains(CGFloat(groupStart)) == true, "\(id): \(String(describing: found))")
        }
        tips.enter("bold")
        await t.click(NSPoint(x: 80, y: high - 38 - 17))
        t.expect(tips.shown == nil, "a click takes it away")
        t.expect(span(await under("clicked")) == nil, "and nothing is left of it")
    },
    test("Layout", "labels come after a moment, then follow the pointer, and go away after a click") { t in
        let tips = Tips()
        tips.enter("bold"); t.equal(tips.shown, nil, "not while passing over")
        tips.leave("bold"); await t.pause(500); t.equal(tips.shown, nil, "nor after leaving early")
        tips.enter("bold"); await t.pause(500); t.equal(tips.shown, "bold")
        tips.enter("italic"); tips.leave("bold"); t.equal(tips.shown, "italic", "entering before leaving")
        tips.leave("italic"); t.equal(tips.shown, nil)
        tips.enter("link"); t.equal(tips.shown, "link", "leaving before entering")
        tips.dismiss(); await t.pause(500); t.equal(tips.shown, nil, "after a click")
    },
    test("Layout", "labels show the shortcuts chosen in Settings") { t in
        let settings = t.w.settings
        t.equal(TipLine(.bold, settings).title, "Bold"); t.equal(TipLine(.bold, settings).key, "⌘B")
        settings.setHotkey(Hotkey("j", [.command, .option]), for: .bold)
        t.equal(TipLine(.bold, settings).key, "⌥⌘J")
        settings.setHotkey(Hotkey.none, for: .bold)
        t.equal(TipLine(.bold, settings).key, "", "no shortcut")
    },
    test("Layout", "notes open as tabs, once each") { t in
        for n in ["A", "B", "C"] { try t.put(n + ".md", n) }
        try await t.open("A"); try await t.open("B"); try await t.open("C"); try await t.open("A")
        t.equal(t.w.tabs.map(\.path), ["A", "B", "C"])
        t.equal(t.w.activeTab?.path, "A")
        await t.key("\t", 48, .control); t.equal(t.w.activeTab?.path, "B", "Control-Tab")
        await t.key("\t", 48, [.control, .shift]); await t.key("\t", 48, [.control, .shift])
        t.equal(t.w.activeTab?.path, "C", "backwards, around the end")
        await t.key("1", 18, .command); t.equal(t.w.activeTab?.path, "A", "Command-1")
        await t.key("9", 25, .command); t.equal(t.w.activeTab?.path, "C", "Command-9 is the last")
        await t.key("w", 13, .command); t.equal(t.w.tabs.map(\.path), ["A", "B"]); t.equal(t.w.activeTab?.path, "B")
        await t.key("w", 13, .command); await t.key("w", 13, .command); await t.key("w", 13, .command)
        t.expect(t.w.tabs.isEmpty && t.window.isVisible, "closing the last tab keeps the window")
        t.expect(!t.w.canPerform(.bold) && t.w.canPerform(.newNote), "what needs a note is off without one")
    },
    test("Layout", "tabs that don't fit get smaller, except the open one") { t in
        t.equal(TabWidths.fit([100, 60, 80], active: 0, in: 300), [100, 60, 80], "they fit")
        t.equal(TabWidths.fit([100, 60, 180, 150], active: 0, in: 389), [100, 60, 110, 110], "the widest shrink first")
        t.equal(TabWidths.fit([60, 180, 150], active: 1, in: 346), [60, 180, 100], "the open one doesn't")
        t.equal(TabWidths.fit([200, 200, 200, 40], active: 2, in: 100), [46, 46, 200, 40], "there is a least width")
        t.equal(TabWidths.fit([], active: nil, in: 0), [])
        window(t, width: 1100)
        let names = (1...12).map { "Lecture \($0) on thermodynamics" }
        for name in names { try t.put(name + ".md", "x") }
        for name in names { t.w.open(name, newTab: true) }
        await t.pause(400)
        if let p = t.windowPicture() { t.save(p, "tabs-many") }
        /// Where the open tab is drawn, from its lighter background near its top, above the name.
        @MainActor func open() -> ClosedRange<CGFloat>? {
            guard let p = t.windowPicture() else { return nil }
            let scale = CGFloat(p.pixelsWide) / t.window.frame.width, y = Int(9 * scale), page = NSColor(t.w.settings.theme.page)
            let found = (Int((t.w.sidebarWidth + 2) * scale)..<p.pixelsWide).filter { near(p.colorAt(x: $0, y: y), page) }
            return found.isEmpty ? nil : CGFloat(found.first!) / scale...CGFloat(found.last!) / scale
        }
        for i in [2, 7, 10, 0] {
            t.w.activate(t.w.tabs[i].id); await t.pause(300)
            let full = t.w.tabs.map { TabWidths.full($0.path, on: $0.id == t.w.activeID) }, start = t.w.sidebarWidth + 1 + 8
            let widths = TabWidths.fit(full, active: i, in: t.window.frame.width - start - 8 - 28)
            t.expect(widths[i] == 200 && widths[i == 0 ? 1 : 0] < 80, "\(widths)")
            let left = start + TabWidths.total(Array(widths[..<i])) + (i > 0 ? TabWidths.gap : 0), found = open()
            t.expect(found.map { abs($0.lowerBound - left) < 5 && abs($0.upperBound - left - 200) < 5 } == true, "\(names[i]) at \(left): \(String(describing: found))")
        }
        if let p = t.windowPicture() { t.save(p, "tabs-first") }
        t.w.activate(t.w.tabs[11].id)
        window(t, width: 640); await t.pause(400)
        if let p = t.windowPicture() { t.save(p, "tabs-scroll") }
        t.expect(open().map { $0.upperBound - $0.lowerBound > 190 } == true, "in a narrow window the open tab is scrolled to")
        t.w.tabs.dropFirst(2).forEach { t.w.close($0.id) }
        await t.pause(200)
        if let p = t.windowPicture() { t.save(p, "tabs-few") }
    },
    test("Layout", "lines part the sidebar however it is folded, and the sorting stays at the right") { t in
        try await t.open("N", "# One\n## Two\ntext")
        let side = Int(t.w.sidebarWidth)
        /// The window's rows, from the top, where a line crosses at x.
        @MainActor func lines(_ p: NSBitmapImageRep, at x: Int) -> [Int] {
            let scale = p.pixelsWide / Int(t.window.frame.width), line = NSColor(t.w.settings.theme.line)
            return (0..<Int(t.window.frame.height)).filter { near(p.colorAt(x: x * scale, y: $0 * scale), line) }
        }
        for (notes, outline) in [(true, true), (false, true), (true, false), (false, false)] {
            t.w.notesOpen = notes; t.w.outlineOpen = outline
            await t.pause(350)
            guard let p = t.windowPicture() else { continue }
            let name = "sidebar-\(notes ? "notes" : "")\(outline ? "outline" : "")"
            t.save(p, name)
            let found = lines(p, at: 4)
            t.equal(found.count, 2, "\(name): above the outline and above the gear, at \(found)")
            t.equal(found.last, lines(p, at: side + 6).last, "\(name): the lower one meets the line above the word count")
        }
        t.w.notesOpen = true
        var ends: [Int] = []
        for order in Sorting.Order.allCases {
            t.w.sorting = Sorting(order: order)
            await t.pause(300)
            guard let p = t.windowPicture() else { continue }
            t.save(p, "sort-\(order)")
            let scale = p.pixelsWide / Int(t.window.frame.width), top = 38 + 28 + 6, blank = p.colorAt(x: 4 * scale, y: (top + 14) * scale)
            // The arrow is the last thing on the line.
            ends.append((0..<(side - 1) * scale).last { x in ((top + 6) * scale..<(top + 22) * scale).contains { p.colorAt(x: x, y: $0) != blank } } ?? -1)
        }
        t.expect(ends.allSatisfy { abs($0 - ends[0]) <= 1 } && ends[0] > (side - 24) * 2, "it ends at the same place: \(ends)")
    },
    test("Layout", "the buttons for the sidebar and new notes have labels with their shortcuts") { t in
        try await t.open("N", "x")
        for (id, hidden) in [("sidebar.newFolder", false), ("sidebar.newNote", false), ("sidebar.hide", false), ("tabs.newNote", false), ("tabs.sidebar", true)] {
            t.w.sidebarVisible = !hidden
            t.w.tips.dismiss(); await t.pause(300)
            let before = t.windowPicture()
            t.w.tips.enter(id); await t.pause(600)
            guard let before, let after = t.windowPicture() else { continue }
            t.save(after, "tip-\(id)")
            let scale = after.pixelsWide / Int(t.window.frame.width)
            let changed = stride(from: 0, to: after.pixelsWide, by: 2).filter { after.colorAt(x: $0, y: 46 * scale) != before.colorAt(x: $0, y: 46 * scale) }
            t.expect(changed.count > 40, "\(id) shows a label")
            if id.hasPrefix("sidebar") { t.expect(CGFloat(changed.last ?? 0) / CGFloat(scale) < t.w.sidebarWidth, "\(id): inside the sidebar") }
        }
    },
    test("Layout", "tabs can be dragged to another place") { t in
        for name in ["Alpha", "Beta", "A longer name", "Delta"] { try t.put(name + ".md", name); t.w.open(name, newTab: true, focus: nil) }
        // In a window without a title bar, where clicks made by a test arrive.
        let bar = NSWindow(contentRect: NSRect(x: -20000, y: 0, width: 700, height: 38), styleMask: [.borderless], backing: .buffered, defer: false)
        bar.contentView = NSHostingView(rootView: TabBar(tips: Tips(), theme: t.w.settings.theme).environmentObject(t.w).environmentObject(t.w.settings).frame(width: 700, height: 38))
        bar.orderFrontRegardless()
        defer { bar.orderOut(nil) }
        await t.pause(300)
        @MainActor func order() -> [String] { t.w.tabs.map(\.path) }
        @MainActor func widths() -> [CGFloat] { t.w.tabs.map { TabWidths.full($0.path, on: $0.id == t.w.activeID) } }
        @MainActor func snap(_ name: String) {
            let view = bar.contentView!
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); t.save(rep, name) }
        }
        /// Presses on a tab, `from` points from its left edge, drags it by `by`, and lets go.
        @MainActor func drag(_ i: Int, by: CGFloat, from: CGFloat = 15, during: (() -> Void)? = nil) async {
            let x = 8 + TabWidths.left(i, widths()) + from
            @MainActor func send(_ type: NSEvent.EventType, _ x: CGFloat) async {
                bar.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 19), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: bar.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
                await t.pause(20)
            }
            await send(.leftMouseDown, x)
            if by != 0 { for step in 1...10 { await send(.leftMouseDragged, x + by * CGFloat(step) / 10) }; await t.pause(200) }
            during?()
            await send(.leftMouseUp, x + by); await t.pause(300)
        }
        await drag(0, by: TabWidths.jump(of: 0, to: 2, widths()) - 5) { t.equal(order(), ["Alpha", "Beta", "A longer name", "Delta"], "until it is let go"); snap("tabs-dragging") }
        snap("tabs-dragged")
        t.equal(order(), ["Beta", "A longer name", "Alpha", "Delta"]); t.equal(t.w.activeTab?.path, "Delta", "dragging doesn't open another note")
        await drag(3, by: -900); t.equal(order(), ["Delta", "Beta", "A longer name", "Alpha"], "past the end is the end"); t.equal(t.w.activeTab?.path, "Delta")
        await drag(1, by: 12); t.equal(order(), ["Delta", "Beta", "A longer name", "Alpha"], "a little is not enough")
        await drag(1, by: 150, from: widths()[1] - 12); t.equal(order(), ["Delta", "Beta", "A longer name", "Alpha"], "not by the close button")
        await drag(2, by: 0); t.equal(t.w.activeTab?.path, "A longer name", "a click still opens one")
        await drag(2, by: -200, from: widths()[2] - 12); t.equal(order(), ["Delta", "Beta", "A longer name", "Alpha"], "nor by the open tab's, which shows")
        await drag(2, by: 0, from: widths()[2] - 12); t.equal(order(), ["Delta", "Beta", "Alpha"], "a click on it closes the tab")
        await t.quit(); t.launch(); t.equal(order(), ["Delta", "Beta", "Alpha"], "the order is remembered")
        let w: [CGFloat] = [100, 50, 80]
        t.equal([-10, 20, 30, 60, 200].map { TabWidths.place(of: 0, at: $0, w) }, [0, 0, 1, 1, 2]); t.equal([0, 60, 140].map { TabWidths.place(of: 2, at: $0, w) }, [0, 1, 2])
    },
    test("Layout", "each tab keeps its own text, cursor and undo") { t in
        let a = try await t.open("A", "aa"), b = try await t.open("B", "bb")
        await t.js(a, "v.dispatch({changes: {from: 0, insert: '1'}})"); await t.js(b, "v.dispatch({changes: {from: 0, insert: '2'}})")
        await t.js(a, "memo.command('undo')")
        t.equal([await t.text(a), await t.text(b)], ["aa", "2bb"])
    },
    test("Layout", "a click opens a note here, or in a new tab if this one is in use") { t in
        for n in ["A", "B", "C"] { try t.put(n + ".md", n) }
        await t.pause(150)
        await t.click(t.row(.note("A")))
        await t.click(t.row(.note("B")))
        t.equal(t.w.tabs.map(\.path), ["B"], "an untouched tab is reused")
        try await t.wait("the page") { t.w.active?.isReady == true }
        await t.js(t.w.active!, "v.dispatch({changes: {from: 0, insert: 'x'}})")
        try await t.wait("the edit") { t.w.active!.touched }
        await t.click(t.row(.note("C")))
        t.equal(t.w.tabs.map(\.path), ["B", "C"], "an edited one isn't")
        await t.click(t.row(.note("A")))
        t.w.open("A", newTab: true)
        t.equal(t.w.tabs.map(\.path), ["B", "C", "A"], "Open in New Tab gives the replaced note its tab back")
    },
    test("Layout", "a double-click shows options; a folder opens with one") { t in
        try t.put("F/in.md", "x"); try t.put("N.md", "x")
        await t.pause(150)
        await t.click(t.row(.folder("F")))
        t.equal(t.w.expanded, ["F"])
        await t.click(t.row(.folder("F")))
        t.equal(t.w.expanded, [])
        for ref in [Ref.folder("F"), .note("N")] {
            await t.click(t.row(ref), count: 2)
            t.equal(t.w.options, ref)
            t.w.options = nil
            await t.pause(60) // the next ones open while these are still fading out
        }
        t.w.showInFinder(.folder("F"))
        t.equal(t.shownInFinder, ["F"])
    },
    test("Layout", "folder colors are kept, changed and forgotten") { t in
        _ = try t.library.createFolder(in: "", name: "F")
        t.library.setColor("#4CA866", for: "F")
        await t.quit(); t.launch()
        t.equal(t.library.colors, ["F": "#4CA866"])
        try t.library.trash(.folder("F"))
        _ = try t.library.createFolder(in: "", name: "F")
        t.equal(t.library.colors, [:], "a new folder of the same name starts plain")
    },
    test("Layout", "the sidebar hides and comes back, and the gear opens Settings") { t in
        let editor = try await t.open("N", "x")
        await t.pause(200)
        let narrow = editor.web.bounds.width
        await t.key("\\", 42, .command); await t.pause(400)
        t.expect(!t.w.sidebarVisible && editor.web.bounds.width > narrow + 150, "\(narrow) → \(editor.web.bounds.width)")
        await t.key("f", 3, [.command, .shift]); await t.pause(400)
        t.expect(t.w.sidebarVisible, "searching brings it back")
        await t.click(NSPoint(x: 21, y: 18))
        t.expect(t.w.showSettings, "the gear is in the corner of the sidebar")
        t.w.showSettings = false
        await t.pause(300)
    },
    test("Layout", "the sidebar can be sorted by name or date, both ways, and says how") { t in
        let day = 86400.0, now = Date()
        for (path, created, modified) in [("Banana", 1.0, 9.0), ("apple", 3, 8), ("Cherry 10", 2, 7), ("Cherry 2", 4, 7), ("Old/x", 8, 6), ("New/y", 5, 1)] {
            try t.put(path + ".md", "x")
            try FileManager.default.setAttributes([.creationDate: now - (20 + created) * day, .modificationDate: now - modified * day], ofItemAtPath: t.file(path + ".md").path)
        }
        for (path, created) in [("Old", 30.0), ("New", 40)] { try FileManager.default.setAttributes([.creationDate: now - created * day], ofItemAtPath: t.file(path).path) }
        t.library.refresh()
        @MainActor func order(_ by: Sorting.Order, _ reversed: Bool = false) -> [String] { t.w.sorting = Sorting(order: by, reversed: reversed); return t.w.sorting.sort(t.library.items).map(\.name) }
        t.equal(order(.name), ["New", "Old", "apple", "Banana", "Cherry 2", "Cherry 10"]); t.expect(t.w.sorting.goesUp, "A to Z points up")
        t.equal(order(.name, true), ["Old", "New", "Cherry 10", "Cherry 2", "Banana", "apple"]); t.expect(!t.w.sorting.goesUp, "Z to A down")
        t.equal(order(.modified, true), ["Old", "New", "Banana", "apple", "Cherry 2", "Cherry 10"], "equal dates go by name")
        t.equal(order(.created), ["Old", "New", "Banana", "Cherry 10", "apple", "Cherry 2"]); t.expect(!t.w.sorting.goesUp, "newest first points down, as in Finder")
        t.equal(order(.modified), ["New", "Old", "Cherry 2", "Cherry 10", "apple", "Banana"])
        await t.pause(200)
        t.save(t.picture(), "sidebar-sorted")
        // The rows are where the order says, and an edit moves a note up.
        await t.click(t.row(.note("Banana")))
        try await t.wait("the last note") { t.w.active?.path == "Banana" && t.w.active?.isReady == true }
        await t.js(t.w.active!, "v.focus(); v.dispatch({changes: {from: 0, insert: 'new '}})")
        try await t.wait("the note to come first") { t.w.sorting.sort(t.library.items).first { !$0.ref.isFolder }?.name == "Banana" }
        t.equal(t.library.folders, ["New", "Old"], "menus of folders stay by name")
        await t.quit(); t.launch()
        t.equal(t.w.sorting, Sorting(order: .modified), "kept")
        // A window saved before there was a choice opens as it was.
        await t.quit()
        try Data(#"{"tabs": ["apple"], "active": 0, "expanded": ["Old"], "sidebar": true, "width": 300}"#.utf8).write(to: t.file(".memo/window.json"))
        t.launch()
        t.expect(t.w.sorting == Sorting() && t.w.tabs.map(\.path) == ["apple"] && t.w.sidebarWidth == 300 && t.w.expanded == ["Old"], "older files still work")
    },
    test("Layout", "new notes and folders go where you are") { t in
        try t.put("F/n.md", "x")
        t.w.selection = .folder("F"); await t.key("n", 45, .command)
        t.equal(t.w.activeTab?.path, "F/Untitled")
        await t.key("n", 45, [.command, .shift])
        t.expect(t.has("F/New Folder") && t.w.options == .folder("F/New Folder"), "ready to be named")
        t.w.options = nil; t.w.selection = nil; await t.pause(300)
        t.w.newNote()
        t.equal(t.w.activeTab?.path, "Untitled", "at the top when nothing is selected")
    },
    test("Layout", "a relaunch brings back the window as it was") { t in
        for n in ["A", "B", "F/C"] { try t.put(n + ".md", n) }
        try await t.open("A"); try await t.open("B"); try await t.open("F/C")
        t.w.activate(t.w.tabs[1].id); t.w.expanded = ["F"]; t.w.sidebarVisible = false
        await t.quit()
        try FileManager.default.removeItem(at: t.file("A.md"))
        t.launch()
        t.equal(t.w.tabs.map(\.path), ["B", "F/C"], "without the note that is gone")
        t.expect(t.w.expanded == ["F"] && !t.w.sidebarVisible, "folders and sidebar")
        t.expect(t.w.activeTab != nil, "some tab is in front")
    },
]
#endif
