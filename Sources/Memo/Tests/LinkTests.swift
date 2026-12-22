#if MEMO_TESTS
import AppKit
import SwiftUI

@MainActor private func link(_ t: TestApp, _ editor: EditorController, _ n: Int = 0) async { await t.click(editor, "document.querySelectorAll('.cm-content .md-link')[\(n)]") }
/// The text of the line the cursor is on, and whether it is in view.
@MainActor private func here(_ t: TestApp, _ editor: EditorController) async -> String {
    await t.js(editor, "const s = v.state.selection.main, c = v.coordsAtPos(s.head); return v.state.doc.lineAt(s.head).text + (c && c.top >= 0 && c.top < innerHeight ? '' : ' (out of view)')") as? String ?? ""
}
@MainActor private func suggested(_ t: TestApp, _ editor: EditorController) async -> [String] {
    await t.pause(350)
    return await t.js(editor, "return [...document.querySelectorAll('.cm-tooltip-autocomplete .cm-completionLabel')].map((e) => e.textContent)") as? [String] ?? []
}

/// Links to headings, the notes that link here, and tags.
@MainActor let linkTests: [TestCase] = [
    test("Links", "a link to a heading opens the note there") { t in
        let filler = String(repeating: "filler\n", count: 200)
        try t.put("Bio/Cells.md", "# Cells\n\(filler)## The **cell** wall\nit is stiff\n\(filler)")
        let editor = try await t.open("Plan", "See [Cells#the cell wall] or [this](Cells#The%20cell%20wall) or [Cells#Nucleus].\n\nend")
        await t.blur(editor)
        let shown = await t.visible(editor)
        t.expect(shown.contains("See Cells › the cell wall or this or Cells › Nucleus."), shown)
        for n in [0, 1] {
            await link(t, editor, n)
            try await t.wait("the note") { t.w.active?.path == "Bio/Cells" && t.w.active?.isReady == true }
            await t.pause(400)
            t.equal(await here(t, t.w.active!), "## The **cell** wall", "link \(n)")
            t.w.close(t.w.activeID!); t.w.activate(t.w.tabs[0].id)
            await t.pause(150)
        }
        await link(t, editor, 2)
        try await t.wait("the notice") { t.said("“Cells” has no heading or equation called “Nucleus”") }
        t.equal(t.w.active?.path, "Bio/Cells", "the note opens all the same")
    },
    test("Links", "a link to a heading in the same note goes there, out of a collapsed section too") { t in
        let editor = try await t.open("N", "[#Deep part] and [#Missing]\n| a |\n| --- |\n| [#Deep part] |\n\n" + String(repeating: "x\n", count: 150) + "# Top\nx\n## Deep part\nhere\n\nend")
        await t.js(editor, "memo.command('foldAll')")
        await t.blur(editor)
        t.expect(await t.visible(editor).contains("Deep part and [#Missing]"), "only a heading that exists makes a link")
        for find in ["document.querySelector('.cm-line .md-link')", "document.querySelector('td .md-link')"] {
            await t.js(editor, "memo.command('foldAll'); v.dispatch({selection: {anchor: 0}}); document.getElementById('scroll').scrollTo(0, 0); v.contentDOM.blur(); await new Promise((r) => setTimeout(r, 100))")
            await t.click(editor, find)
            await t.pause(250)
            t.equal(await here(t, editor), "## Deep part", find)
        }
        t.equal(t.w.tabs.count, 1)
        // A heading typed later makes the link work, in the table as well.
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: '| [#New] |\\n| --- |\\n\\n'}}); document.getElementById('scroll').scrollTo(0, 0); await new Promise((r) => setTimeout(r, 200))")
        await t.blur(editor)
        let before = await t.count(editor, ".md-link")
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: '\\n# New'}}); await new Promise((r) => setTimeout(r, 100))")
        t.equal(await t.count(editor, ".md-link"), before + 1)
    },
    test("Links", "links to headings follow a renamed or moved note") { t in
        try t.put("Cells.md", "# Wall"); try t.put("C#.md", "# Intro")
        try t.put("Index.md", "[Cells#Wall] [w](Cells#The%20Wall) [#Cells] [C##Intro] [Cells #tag]")
        _ = try t.library.rename(.note("Cells"), to: "Cells 2")
        _ = try t.library.rename(.note("C#"), to: "C++")
        t.equal(t.saved("Index.md"), "[Cells 2#Wall] [w](Cells%202#The%20Wall) [#Cells] [C++#Intro] [Cells #tag]")
        _ = try t.library.createFolder(in: "", name: "Bio")
        _ = try t.library.move(.note("Cells 2"), into: "Bio")
        t.equal(NoteIndex(t.library.notes).place("Cells 2#Wall", from: "")?.note, "Bio/Cells 2")
    },
    test("Links", "a link in a table opens the note it is for, not the one its words name") { t in
        try t.put("Real.md", "r"); try t.put("words.md", "w")
        let editor = try await t.open("N", "| a |\n| --- |\n| [words](Real) |\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('td .md-link')")
        try await t.wait("the note") { t.w.active?.path == "Real" }
    },
    test("Links", "a note knows which notes link to it") { t in
        try t.put("Cells.md", "[Cells] itself doesn't count"); try t.put("Bio/Plan.md", "# Plan\n- [-] read **about** [the cell](Cells) first\n\nand [Cells#Wall]"); try t.put("Lab.md", "`[Cells]`\n```\n[Cells]\n```\n![Cells](imgs/x.png) [x] [1]"); try t.put("Other.md", "nothing")
        try await t.wait("the links") { !t.w.links.sources(of: "Cells").isEmpty }
        let sources = t.w.links.sources(of: "Cells")
        t.equal(sources.map(\.path), ["Bio/Plan"], "not code, images or itself")
        t.equal(sources.first?.links.map { [String($0.line), $0.before, $0.text, $0.after] }, [["2", "read about ", "the cell", " first"], ["4", "and ", "Cells#Wall", ""]])
        // A new link counts as soon as it is saved, and a rename keeps them all, though it doesn't change the dates.
        let editor = try await t.open("Other")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: '[Cells] '}})")
        try await t.wait("the new link") { t.w.links.sources(of: "Cells").map(\.path) == ["Other", "Bio/Plan"] }
        t.w.rename(.note("Cells"), to: "Units")
        try await t.wait("the rename") { t.w.links.sources(of: "Units").map(\.path) == ["Other", "Bio/Plan"] }
        t.expect(t.w.links.sources(of: "Cells").isEmpty, "nothing under the old name")
        t.w.trash(.note("Other"))
        try await t.wait("a deleted note to go") { t.w.links.sources(of: "Units").map(\.path) == ["Bio/Plan"] }
    },
    test("Links", "the status bar lists the notes that link here, and opens them at the line") { t in
        try t.put("Plan.md", String(repeating: "x\n", count: 120) + "- see [Cells] tomorrow\n" + String(repeating: "x\n", count: 120)); try t.put("Bio/Notes.md", "The [Cells#Wall] is a long story about [Cells] and more")
        try await t.open("Cells", "# Wall\ntext")
        try await t.wait("the links") { t.w.links.sources(of: "Cells").count == 2 }
        await t.pause(200)
        t.save(t.picture(), "linked-from-bar")
        t.w.showsLinkedFrom = true
        await t.pause(500)
        t.expect(NSApp.windows.contains { $0.isVisible && String(describing: Swift.type(of: $0)).contains("Popover") }, "the list should show")
        for dark in [false, true] {
            let theme = Theme(dark: dark, accentHex: Settings.accents[0].hex)
            let host = NSHostingView(rootView: LinkedFromList(sources: t.w.links.sources(of: "Cells"), theme: theme).environmentObject(t.w))
            host.frame.size = host.fittingSize
            let canvas = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: canvas)
            t.save(canvas, "linked-from-\(dark ? "dark" : "light")")
        }
        t.w.open("Plan", newTab: true, at: .line(t.w.links.sources(of: "Cells").last!.links[0].line))
        try await t.wait("the note") { t.w.active?.isReady == true }
        await t.pause(400)
        t.equal(await here(t, t.w.active!), "- see [Cells] tomorrow")
        t.expect(!t.w.showsLinkedFrom, "another note closes the list")
    },
    test("Links", "a line in a table is shown without turning the table into text") { t in
        try t.put("T.md", String(repeating: "x\n", count: 100) + "\n| a |\n| --- |\n| b |\n\nend")
        t.w.open("T", newTab: true, at: .line(104))
        try await t.wait("the note") { t.w.active?.isReady == true }
        await t.pause(400)
        t.equal(await t.js(t.w.active!, "const r = document.querySelector('.md-table').getBoundingClientRect(); return r.top > 0 && r.top < innerHeight") as? Bool, true)
    },
    test("Links", "headings are suggested after a note's name and a #") { t in
        try t.put("Cells.md", "# Zebra\n```\n# code\n```\n## The **wall** [a](b)\n## Zebra")
        let editor = try await t.open("N", "# Mine\n\n")
        await t.cursor(editor, 8)
        await t.type("[Cells#")
        t.equal(await suggested(t, editor), ["Zebra", "The wall a"], "in the note's order, each once")
        await t.type("wa")
        t.equal(await suggested(t, editor), ["The wall a"])
        await t.type("\n")
        await t.type(" [#")
        t.equal(await suggested(t, editor), ["Mine"])
        await t.type("\n")
        t.equal(await t.text(editor), "# Mine\n\n[Cells#The wall a] [#Mine]")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-link"), 2)
    },

    test("Tags", "show in color, and a click finds the notes that have it") { t in
        try t.put("A.md", "#math here"); try t.put("B.md", "about #Math/calculus"); try t.put("C.md", "`#math` and #mathematics"); try t.put("D.md", "math")
        let editor = try await t.open("N", "start #math and **#bold-tag**\n| #math/calculus |\n| --- |\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-tag"), 3)
        try await t.wait("the tags") { t.w.links.tags.map(\.name) == ["bold-tag", "math", "math/calculus", "mathematics"] || t.w.links.tags.map(\.name) == ["bold-tag", "math", "Math/calculus", "mathematics"] }
        t.w.sidebarVisible = false; t.w.search.kind = .folders
        await t.pause(300) // the page moves when the sidebar hides
        await t.click(editor, "document.querySelector('.md-tag')")
        try await t.wait("the search") { t.w.search.results.count == 3 }
        t.equal(t.w.search.query, "#math")
        t.equal(Set(t.w.search.results.map(\.ref.path)), ["A", "B", "N"], "with tags inside it; not #mathematics, code or words")
        t.expect(t.w.sidebarVisible && !t.w.search.isFiltering, "shown in the sidebar, without older filters")
        t.save(t.picture(), "tags")
        await t.click(editor, "document.querySelector('th .md-tag')")
        try await t.wait("the tag in a table") { t.w.search.query == "#math/calculus" && t.w.search.results.count == 2 }
    },
    test("Tags", "search with words, from the filters, and for what isn't a tag") { t in
        try t.put("A.md", "#bio cells"); try t.put("B.md", "#bio plants #todo"); try t.put("C.md", "```c\n#include <x>\n```\ncells")
        try await t.wait("the tags") { t.w.links.tags.count == 2 }
        @MainActor func find(_ query: String) async -> [String] { t.w.search.query = query; await t.pause(200); return t.w.search.results.map(\.ref.path).sorted() }
        t.equal(await find("#BIO"), ["A", "B"])
        t.equal(await find("#bio cells"), ["A"])
        t.equal(await find("#todo #bio"), ["B"])
        t.equal(await find("#bi"), ["A", "B"], "half a tag, while typing")
        t.equal(await find("#include"), ["C"], "other text with a #")
        t.w.search.query = "plants"
        t.w.search.tag = "bio"
        t.equal(t.w.search.query, "plants #bio"); t.equal(t.w.search.tag, "bio")
        t.w.search.tag = "todo"
        t.equal(t.w.search.query, "plants #todo", "one takes the other's place")
        t.w.search.tag = ""
        t.equal(t.w.search.query, "plants")
        let editor = try await t.open("C")
        t.equal(await find("#new"), [])
        await t.js(editor, "v.dispatch({changes: {from: v.state.doc.length, insert: ' #new'}})")
        try await t.wait("a new tag") { t.w.search.results.map(\.ref.path) == ["C"] }
    },
    test("Tags", "are suggested while typing, and Return still makes a line") { t in
        try t.put("A.md", "#biology #biology/cells #math")
        try await t.wait("the tags") { t.w.links.tags.count == 3 }
        let editor = try await t.open("N", "")
        await t.type("#")
        t.equal(await suggested(t, editor), [], "it may be a heading")
        await t.type("bio")
        t.equal(await suggested(t, editor), ["#biology", "#biology/cells"])
        await t.type("\n")
        t.equal(await t.text(editor), "#biology")
        await t.pause(200)
        await t.type(" #math")
        t.equal(await suggested(t, editor), [], "a whole tag needs no suggestion")
        await t.type("\nx")
        t.equal(await t.text(editor), "#biology #math\nx")
    },
    test("Tags", "the page and the search agree on what is a tag, a heading and a link") { t in
        let text = """
            # One #head
            #start, (#paren) **#bold** ==#mark== _#under_ "#quote" #a/b/c #a/ #x- #é漢字 #MATH1010
            #1 #12 C# a#b \\#esc `#code` $#math$ ## # &#x41; https://a.com/#web www.a.com/#web [t](https://a.com/#addr) ![#alt](imgs/a.png)
            costs $5 #price and $10
            > #inquote
            - #inlist
            [-] #check
            [#One #head] [#free] [Other#Part] [Other #beside]
            ~~~
            #no
            ~~~
            ``` inline #tick ```
            $$
            #no
            $$
            $$ open #dollars
            ```python
            #no
            ```
            end #last
            """
        try t.put("Other.md", "x")
        let editor = try await t.open("N", text)
        await t.blur(editor)
        let page = await t.js(editor, "return [...document.querySelectorAll('.cm-content .md-tag')].map((e) => e.textContent.slice(1))") as? [String] ?? []
        t.equal(NoteScan(text).tags, page)
        t.equal(NoteScan(text).headings, ["One #head"])
        t.expect(page.contains("beside") && page.contains("free") && page.contains("last") && !page.contains("no"), "\(page)")
    },
    test("Tags", "many notes are read quickly, and again only when they change", alone: true) { t in
        for i in 0..<400 { try Data((0..<60).map { "line \($0) with [Note \($0 * 7 % 400)] and #tag\(i % 9)\n" }.joined().utf8).write(to: t.file("Note \(i).md")) }
        let began = Date()
        t.library.refresh()
        try await t.wait("the links") { t.w.links.tags.count == 9 }
        let first = Date().timeIntervalSince(began)
        t.expect(first < 6, "400 notes took \(first) s")
        try t.put("Note 1.md", "#fresh")
        let again = Date()
        try await t.wait("the change") { t.w.links.tags.contains { $0.name == "fresh" } }
        t.expect(Date().timeIntervalSince(again) < 1.5, "one change took \(Date().timeIntervalSince(again)) s")
        print("note\t400 notes: \(first) s, then \(Date().timeIntervalSince(again)) s")
    },

    test("Search", "text that a rename changed is found") { t in
        try t.put("Cells.md", "c"); try t.put("Index.md", "see [Cells]")
        t.w.search.query = "see"
        try await t.wait("the first search") { t.w.search.results.count == 1 }
        t.w.rename(.note("Cells"), to: "Units")
        try await t.wait("the rename") { t.has("Units.md") }
        t.w.search.query = "see units"
        try await t.wait("the new name") { t.w.search.results.map(\.ref.path) == ["Index"] }
    },
]
#endif
