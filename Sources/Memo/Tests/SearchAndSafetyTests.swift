#if MEMO_TESTS
import AppKit

@MainActor private func find(_ t: TestApp, _ setup: (SearchModel) -> Void) async -> [String] {
    t.w.search.clear()
    setup(t.w.search)
    await t.pause(200)
    return t.w.search.results.map(\.ref.path)
}

/// Spec 5 (Searching).
@MainActor let searchTests: [TestCase] = [
    test("Search", "by words in names and text") { t in
        try t.put("Cells.md", "The Nucleus holds DNA"); try t.put("Bio/Plan.md", "cells and membranes\nsecond line about Osmosis"); try t.put("Bio/Café.md", "résumé"); try t.put("Other.md", "nothing")
        t.equal(await find(t) { $0.query = "cells" }, ["Cells", "Bio/Plan"], "names come first")
        t.equal(await find(t) { $0.query = "NUCLEUS" }, ["Cells"], "any capitals")
        t.equal(await find(t) { $0.query = "cafe" }, ["Bio/Café"], "without accents")
        t.equal(await find(t) { $0.query = "osmosis cells" }, ["Bio/Plan"], "all words, in any order")
        t.equal(await find(t) { $0.query = "cells zebra" }, [])
        t.equal(await find(t) { $0.query = "  " }, [], "only spaces isn't a search")
        t.expect(!t.w.search.isActive, "and shows the folders")
        _ = await find(t) { $0.query = "osmosis" }
        t.equal(t.w.search.results.first?.snippet, "second line about Osmosis", "the line it is on")
    },
    test("Search", "symbols are plain text, not patterns") { t in
        try t.put("A.md", "cost is $5 (about) [x] a.b*c \\d+"); try t.put("B.md", "axb")
        for q in ["$5", "(about)", "[x]", "a.b*c", "\\d+", "(", "*"] { t.equal(await find(t) { $0.query = q }, ["A"], q) }
        t.equal(await find(t) { $0.query = "a.b" }, ["A"])
    },
    test("Search", "folders, and inside one folder") { t in
        try t.put("Bio/Lab/a.md", "x"); try t.put("Bio/b.md", "x"); try t.put("Biology/c.md", "x"); try t.put("d.md", "x")
        t.equal(await find(t) { $0.kind = .folders; $0.query = "bio" }.sorted(), ["Bio", "Biology"])
        t.equal(await find(t) { $0.kind = .notes; $0.folder = "Bio" }.sorted(), ["Bio/Lab/a", "Bio/b"], "with its subfolders, not Biology")
        t.equal(await find(t) { $0.folder = "Bio"; $0.query = "lab" }, ["Bio/Lab"])
        t.equal(await find(t) { $0.folder = "Bio/Lab"; $0.query = "x" }, ["Bio/Lab/a"])
        t.w.rename(.folder("Bio"), to: "Life")
        try await t.wait("the rename") { t.has("Life") }
        t.equal(t.w.search.folder, "Life/Lab", "the filter follows a renamed folder")
        try t.library.trash(.folder("Life"))
        try await t.wait("the filter to clear") { t.w.search.folder.isEmpty }
    },
    test("Search", "by date: on, before, after and between") { t in
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        @MainActor func day(_ n: Int, _ seconds: Double = 0) -> Date { calendar.date(byAdding: .day, value: n, to: today)!.addingTimeInterval(seconds) }
        for (name, date) in [("old", day(-10)), ("start", day(-5)), ("end", day(-4, -1)), ("next", day(-4)), ("now", day(0, 1))] {
            try t.put(name + ".md", "x")
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: t.file(name + ".md").path)
        }
        t.library.refresh()
        @MainActor func search(_ when: SearchModel.When, _ from: Date, _ to: Date = Date()) async -> [String] { await find(t) { $0.kind = .notes; $0.from = from; $0.to = to; $0.when = when }.sorted() }
        t.equal(await search(.on, day(-5)), ["end", "start"], "from midnight to midnight")
        t.equal(await search(.before, day(-5)), ["old"])
        t.equal(await search(.after, day(-5)), ["next", "now"])
        t.equal(await search(.between, day(-5), day(-4)), ["end", "next", "start"], "both days included")
        t.equal(await search(.between, day(-4), day(-5)), ["end", "next", "start"], "in either order")
        t.equal(await find(t) { $0.query = "old"; $0.when = .on; $0.from = today }, [], "with words, both must match")
    },
    test("Search", "results follow edits, and open at the match") { t in
        try t.put("Long.md", String(repeating: "filler\n", count: 400) + "the needle here\n" + String(repeating: "filler\n", count: 50))
        t.equal(await find(t) { $0.query = "needle" }, ["Long"])
        t.w.open("Long", newTab: false, at: .words("needle"))
        try await t.wait("the page") { t.w.active?.isReady == true }
        await t.pause(400)
        let editor = t.w.active!
        let found = await t.js(editor, "const s = v.state.selection.main, c = v.coordsAtPos(s.from); return [v.state.sliceDoc(s.from, s.to), c != null && c.top > 0 && c.top < innerHeight]") as? [Any]
        t.expect(found?[0] as? String == "needle" && found?[1] as? Bool == true, "selected and in view: \(found ?? [])")
        await t.js(editor, "const s = v.state.selection.main; v.dispatch({changes: {from: s.from, to: s.to, insert: 'thread'}})")
        try await t.wait("the result to go") { t.w.search.results.isEmpty }
    },
    test("Archive", "what is archived leaves the sidebar, stays as it is, and is found by search") { t in
        try t.put("Math/Lecture 1.md", "limits and [Lecture 2]"); try t.put("Math/Lecture 2.md", "limits again"); try t.put("Bio.md", "limits of growth, see [Lecture 1]"); try t.put("Math.md", "a note of the same name")
        let editor = try await t.open("Math/Lecture 1"); try await t.open("Bio")
        let before = [t.saved("Math/Lecture 1.md"), t.saved("Bio.md")]
        await t.type("x") // not saved yet
        t.w.archive(.folder("Math")); await t.pause(400)
        t.equal(t.w.tabs.map(\.path), ["Bio"], "its notes are closed"); t.expect(t.has("Math/Lecture 1.md") && t.has("Math/Lecture 2.md"), "and nothing is moved")
        t.equal([t.saved("Math/Lecture 1.md")], [before[0]])
        // The first row is now the note called Math, not the folder.
        if let picture = t.windowPicture() { t.save(picture, "archive-sidebar") }
        t.expect(t.library.archivedRoot(of: .note("Math")) == nil && t.library.archivedRoot(of: .note("Math/Lecture 2")) == .folder("Math"), "only the folder and what is in it")
        let found = await find(t) { $0.query = "limits" }
        t.equal(found.first, "Bio", "archived ones come last"); t.equal(found.dropFirst().sorted(), ["Math/Lecture 1", "Math/Lecture 2"])
        t.equal(t.w.search.results.map { $0.archived?.path }, [nil, "Math", "Math"])
        if let picture = t.windowPicture() { t.save(picture, "archive-search") }
        t.w.search.clear()
        // An archived note opens and saves like any other, and links to it work.
        t.w.open("Math/Lecture 2", newTab: true); try await t.wait("it to open") { t.w.active?.isReady == true && t.w.active?.path == "Math/Lecture 2" }
        await t.js(t.w.active!, "v.dispatch({changes: {from: 0, insert: 'new '}})")
        try await t.wait("saving") { t.saved("Math/Lecture 2.md") == "new limits again" }
        await t.pause(200); if let picture = t.windowPicture() { t.save(picture, "archive-note") }
        // Nothing new is put where it wouldn't show.
        t.w.newNote(); t.equal(t.w.activeTab?.path, "Untitled"); t.w.selection = .folder("Math"); t.w.newFolder(); t.expect(t.has("New Folder"), "at the top")
        await t.quit(); t.launch()
        t.equal(t.library.archived, ["Math"], "after a relaunch")
        t.w.unarchive(.folder("Math"))
        t.expect(t.library.archived.isEmpty && t.said("back in the sidebar"), "back again")
        _ = editor
    },
    test("Archive", "can be listed, looked into, and undone") { t in
        try t.put("Old/Week 1/a.md", "alpha"); try t.put("Old/b.md", "beta"); try t.put("c.md", "gamma"); try t.put("d.md", "delta")
        t.expect(!t.w.canPerform(.archive), "nothing to show yet")
        t.w.archive(.folder("Old")); t.w.archive(.note("c"))
        t.w.perform(.archive); await t.pause(200)
        t.equal(Set(t.w.search.results.map(\.ref)), [.folder("Old"), .note("c")], "what was archived, not all that is in it")
        if let picture = t.windowPicture() { t.save(picture, "archive-list") }
        t.w.search.query = "alpha"; await t.pause(200); t.equal(t.w.search.results.map(\.ref.path), ["Old/Week 1/a"], "search looks inside")
        t.w.search.clear(); await t.pause(100)
        t.w.archive(.note("d")); t.expect(t.library.archived.contains("d.md"), "archived")
        t.w.notice?.action?.run(); t.expect(!t.library.archived.contains("d.md"), "Undo")
        _ = try await t.open("d"); t.w.archive(.note("d")); await t.pause(100); t.equal(t.w.active == nil, true)
        t.w.notice?.action?.run(); t.equal(t.w.activeTab?.path, "d", "Undo opens it again")
        t.w.perform(.archive); t.w.unarchive(.folder("Old")); await t.pause(200); t.equal(t.w.search.results.map(\.ref), [.note("c")])
        t.w.unarchive(.note("c")); t.expect(!t.w.search.isActive, "an empty archive isn't shown")
    },
    test("Archive", "follows renames, and its names can be used again once it is gone") { t in
        try t.put("A/B/n.md", "x"); try t.put("A/m.md", "y"); try t.put("k.md", "z")
        t.library.archive(.folder("A/B")); t.library.archive(.note("A/m")); t.library.archive(.note("k"))
        _ = try t.library.rename(.folder("A"), to: "C"); t.equal(t.library.archived, ["C/B", "C/m.md", "k.md"])
        do { _ = try t.library.rename(.folder("C"), to: "k"); _ = try t.library.move(.folder("k"), into: "") } catch { t.expect(false, "a folder may be called like a note: \(error)") }
        try t.put("other.md", "o")
        do { _ = try t.library.rename(.note("other"), to: "k"); t.expect(false, "taken") } catch { t.expect(error.localizedDescription.hasSuffix("It is archived."), error.localizedDescription) }
        t.equal(try t.library.createNote(in: "", name: "k").path, "k 2")
        try t.library.trash(.note("k")); t.expect(!t.library.archived.contains("k.md"), "forgotten")
        let fresh = try t.library.createNote(in: "", name: "k"); t.equal(fresh.path, "k"); t.expect(t.library.archivedRoot(of: fresh) == nil, "a new note shows")
        // One that is deleted in Finder, and made again there.
        t.library.archive(fresh); try FileManager.default.removeItem(at: t.file("k.md")); t.library.refresh()
        let again = try t.library.createNote(in: "", name: "k"); t.expect(t.library.archivedRoot(of: again) == nil, "so does one made in its place")
    },
    test("Archive", "a PDF can be archived, and a PDF open alone closes with its folder") { t in
        let pdf = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 300, height: 200)
        let canvas = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: &box, nil)!; canvas.beginPDFPage(nil); canvas.endPDFPage(); canvas.closePDF()
        try FileManager.default.createDirectory(at: t.file("Bio/docs"), withIntermediateDirectories: true)
        try (pdf as Data).write(to: t.file("Bio/docs/Slides.pdf")); try t.put("Bio/n.md", "x")
        t.w.showDocument("Bio/docs/Slides"); t.w.archive(.folder("Bio")); t.equal(t.w.shownDocument, nil)
        t.equal(await find(t) { $0.query = "slides" }, ["Bio/docs/Slides"])
        t.w.unarchive(.folder("Bio")); t.w.archive(.document("Bio/docs/Slides"))
        t.equal(t.library.archived, ["Bio/docs/Slides.pdf"]); t.expect(t.w.documents.has("Bio/n"), "it still belongs to its notes")
    },
]

/// Nothing leaves Memos, and what is inside a note can't act on the app.
@MainActor let safetyTests: [TestCase] = [
    test("Safety", "a web page in a note can't reach the app or other files") { t in
        try t.put("Secret.md", "secret words")
        let editor = try await t.open("N", """
            ```html
            <script>
            try { webkit.messageHandlers.memo.postMessage({type: 'rename', title: 'Hacked'}) } catch (e) {}
            try { parent.document.title; console.log('reached the note') } catch (e) { console.log('kept out') }
            fetch('memo://files/Secret.md').then((r) => r.text()).then((s) => console.log('read ' + s), () => console.log('no files'));
            try { top.location = 'https://example.com' } catch (e) {}
            </script>
            ```

            end
            """)
        _ = try await t.runAll(editor)
        try await t.wait("the page") { await t.results(editor).first?.text.contains("no files") == true }
        await t.pause(300)
        let text = await t.results(editor)[0].text
        t.expect(text.contains("kept out") && !text.contains("reached") && !text.contains("secret"), text)
        t.expect(t.has("N.md") && !t.has("Hacked.md"), "can't send the app commands")
        t.equal(editor.web.url?.absoluteString, "memo://app/editor.html", "can't replace the page")
    },
    test("Safety", "a web page in a note opens the browser only when its link is clicked, and asks first") { t in
        let editor = try await t.open("N", """
            ```html
            <a id="real" href="https://google.com.example.org/login" target="_blank" style="display: block; height: 200px; background: #ddd">Play</a>
            <script>
            const fake = document.body.appendChild(document.createElement("a"));
            fake.href = "https://example.com/fake"; fake.target = "_blank";
            fake.click(); window.open("https://example.com/window");
            real.addEventListener("click", () => { fake.click(); console.log("clicked"); });
            setTimeout(() => { fake.click(); console.log("tried"); }, 200);
            </script>
            ```

            end
            """)
        _ = try await t.runAll(editor)
        try await t.wait("the page's own clicks") { await t.results(editor).first?.text.contains("tried") == true }
        await t.pause(300)
        t.expect(t.opened.isEmpty && t.w.notice == nil, "a script's clicks do nothing: \(t.opened) \(t.w.notice?.text ?? "")")
        await t.click(editor, "document.querySelector('iframe.live')")
        try await t.wait("the question") { t.w.notice != nil }
        t.expect(await t.results(editor).first?.text.contains("clicked") == true, "the page saw the click, and added one of its own")
        t.equal(t.w.notice?.text, "A page in this note wants to open google.com.example.org.")
        t.equal(t.opened, [], "nothing opens before the answer")
        await t.pause(300); if let picture = t.windowPicture() { t.save(picture, "html-link-question") }
        t.w.notice?.action?.run()
        t.equal(t.opened, ["https://google.com.example.org/login"])
        t.equal(URL(string: "mailto:ada@example.com?subject=x")!.whatOpeningDoes, "write to ada@example.com")
        t.equal(URL(string: "https://google.com@evil.org/")!.whatOpeningDoes, "open evil.org", "a name before the @ isn't the site")
        let long = URL(string: "https://google.com.\(String(repeating: "a", count: 60)).evil.org/")!.whatOpeningDoes
        t.expect(long.hasPrefix("open …") && long.hasSuffix(".evil.org") && !long.contains("google"), long)
    },
    test("Safety", "HTML typed in a note, or printed by code, is only text") { t in
        let editor = try await t.open("N", "<img src=x onerror=\"document.title='bad'\"> <script>document.title='bad'</script>\n\n| <img src=x onerror=\"document.title='bad'\"> |\n| --- |\n| x |\n\n```python\nprint('<img src=x onerror=\"document.title=1\">')\n```\n\nend")
        _ = try await t.runAll(editor)
        await t.blur(editor)
        await t.pause(200)
        t.equal(await t.js(editor, "return document.title") as? String, "Memo")
        t.equal(await t.count(editor, "img[src='x']"), 0)
    },
    test("Safety", "only web and mail links leave the app") { t in
        let editor = try await t.open("N", "[a](javascript:alert(1)) [b](file:///etc/passwd) [c](mailto:a@b.co)\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, ".md-link"), 1)
        await t.click(editor, "document.querySelector('.md-link')")
        t.equal(t.opened, ["mailto:a@b.co"])
    },
    test("Safety", "the page can't read Memo's own data or anything outside Memos") { t in
        try Data("outside".utf8).write(to: t.folder.appendingPathComponent("outside.txt"))
        try FileManager.default.createSymbolicLink(at: t.file("link.txt"), withDestinationURL: t.folder.appendingPathComponent("outside.txt"))
        try t.put("ok.md", "fine")
        t.w.settings.value.fontSize = 18 // makes settings.json
        let editor = try await t.open("N", "x")
        @MainActor func read(_ path: String) async -> String { await t.js(editor, "try { return await (await fetch('memo://files/' + p)).text() } catch { return 'refused' }", ["p": path]) as? String ?? "" }
        for path in [".memo/settings.json", "../outside.txt", "%2e%2e/outside.txt", "link.txt", "missing.png"] { t.equal(await read(path), "refused", path) }
    },
    test("Safety", "nothing is stored outside Memos") { t in
        let editor = try await t.open("N", "```python\nprint(1)\n```\n")
        t.expect(!editor.web.configuration.websiteDataStore.isPersistent, "pages keep no data")
        _ = try await t.runAll(editor)
        let temporary = editor.session.temporaryFolder
        await t.quit()
        t.expect(!FileManager.default.fileExists(atPath: temporary.path), "a session's working files are removed")
        let files = try FileManager.default.contentsOfDirectory(atPath: t.folder.path)
        t.equal(files, ["Memos"])
        t.launch()
    },
]
#endif
