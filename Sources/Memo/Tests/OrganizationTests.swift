#if MEMO_TESTS
import AppKit

/// Spec 1 (Organization) and the dates from spec 2: folders, names, moving, links, and other apps changing files.
@MainActor let organizationTests: [TestCase] = [
    test("Organization", "everything lives in Documents/Memos") { t in
        t.equal(Library.standardRoot.path, NSHomeDirectory() + "/Documents/Memos")
        t.expect(t.has("imgs") && t.has(".memo"), "imgs and .memo should be made")
        t.expect(t.library.items.isEmpty, "a new Memos folder should look empty, imgs included")
    },
    test("Organization", "folders nest, and may share names in different places") { t in
        for path in ["A/B/C", "A/D/C", "A/B/C/D/E/F"] { try t.put(path + "/n.md", path) }
        t.equal(t.library.folders.filter { $0.hasSuffix("/C") }, ["A/B/C", "A/D/C"])
        t.equal(try t.library.read("A/B/C/D/E/F/n"), "A/B/C/D/E/F")
        _ = try t.library.createNote(in: "A", name: "B") // a note may be called the same as a folder
        t.expect(t.has("A/B.md") && t.has("A/B"), "note B and folder B should both exist")
    },
    test("Organization", "the same path can't be used twice") { t in
        try t.put("A/One.md", "1"); try t.put("A/Two.md", "2"); try t.put("One.md", "3")
        _ = try t.library.createFolder(in: "", name: "X"); _ = try t.library.createFolder(in: "A", name: "X")
        t.refuses("renaming onto another note") { _ = try t.library.rename(.note("A/Two"), to: "One") }
        t.refuses("renaming onto another note in other capitals") { _ = try t.library.rename(.note("A/Two"), to: "ONE") }
        t.refuses("moving onto a note") { _ = try t.library.move(.note("One"), into: "A") }
        t.refuses("moving onto a folder") { _ = try t.library.move(.folder("X"), into: "A") }
        t.equal([t.saved("A/One.md"), t.saved("A/Two.md"), t.saved("One.md")], ["1", "2", "3"], "nothing overwritten")
        t.equal(try t.library.rename(.note("A/One"), to: "ONE").path, "A/ONE", "changing only capitals")
    },
    test("Organization", "new notes and folders get a free name") { t in
        let names = try (0..<3).map { _ in try t.library.createNote(in: "").path }
        t.equal(names, ["Untitled", "Untitled 2", "Untitled 3"])
        t.equal(try (0..<2).map { _ in try t.library.createFolder(in: "").path }, ["New Folder", "New Folder 2"])
    },
    test("Organization", "names that can't work are refused; unusual ones that can are fine") { t in
        try t.put("N.md", "x"); try t.put("F/n.md", "y")
        for bad in ["", "   ", "a/b", "a:b", ".hidden", String(repeating: "x", count: 300)] { t.refuses("“\(bad.prefix(20))”") { _ = try t.library.rename(.note("N"), to: bad) } }
        t.refuses("a top-level folder called imgs") { _ = try t.library.rename(.folder("F"), to: "Imgs") }
        var ref = Ref.note("N")
        for good in ["Week 1: no".replacingOccurrences(of: ":", with: ""), "été 漢字 🙂", "a.b (c) [d] #1 100%", "imgs", "it's \"quoted\""] {
            ref = try t.library.rename(ref, to: good)
            t.equal(try t.library.read(ref.path), "x", good)
        }
        t.equal(try t.library.rename(ref, to: "  Plan.md ").path, "Plan", "spaces and .md are dropped")
        let editor = try await t.open("Plan")
        t.equal(await t.text(editor), "x")
    },
    test("Organization", "a folder can't go inside itself") { t in
        try t.put("A/B/n.md", "x")
        t.refuses("into itself") { _ = try t.library.move(.folder("A"), into: "A") }
        t.refuses("into its own subfolder") { _ = try t.library.move(.folder("A"), into: "A/B") }
        t.w.move(.folder("A/B"), into: "A") // where it already is
        await t.pause(100)
        t.expect(t.has("A/B/n.md") && t.log.isEmpty, "nothing should happen: \(t.log)")
        try t.put("AB/n.md", "y")
        t.equal(try t.library.move(.folder("A"), into: "AB").path, "AB/A", "a similar name isn't a subfolder")
    },
    test("Organization", "dragging in the sidebar moves notes and folders") { t in
        try t.put("Box/in.md", "x"); try t.put("Shelf/s.md", "x"); try t.put("Loose.md", "x")
        await t.drag(.note("Loose"), to: t.row(.folder("Box")))
        t.expect(t.has("Box/Loose.md") && !t.has("Loose.md"), "onto a folder")
        await t.drag(.note("Box/Loose"), to: NSPoint(x: 120, y: t.row(.folder("Shelf")).y - 27 * 3)) // below the rows
        t.expect(t.has("Loose.md"), "onto empty space goes to the top")
        t.w.expanded = ["Box"]
        await t.drag(.note("Loose"), to: t.row(.note("Box/in")))
        t.expect(t.has("Box/Loose.md"), "onto a note goes beside it")
        await t.drag(.folder("Box"), to: t.row(.folder("Shelf")))
        t.expect(t.has("Shelf/Box/Loose.md") && !t.has("Box"), "a folder into a folder")
        await t.drop(t.board { $0.setString("just some text", forType: .string) }, at: t.row(.folder("Shelf")))
        t.equal(t.library.notes.count, 3, "other text dropped there is ignored")
    },
    test("Organization", "open tabs, colors and open folders follow a move") { t in
        try t.put("A/B/n.md", "x"); try t.put("C/m.md", "y")
        t.library.setColor("#4CA866", for: "A/B")
        t.w.expanded = ["A", "A/B"]
        let editor = try await t.open("A/B/n")
        t.w.move(.folder("A/B"), into: "C")
        try await t.wait("the move") { t.has("C/B/n.md") }
        t.equal(t.w.tabs.map(\.path), ["C/B/n"])
        t.equal(t.library.colors, ["C/B": "#4CA866"])
        t.expect(t.w.expanded.contains("C/B") && !t.w.expanded.contains("A/B"), "\(t.w.expanded)")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'new '}})")
        try await t.wait("saving in the new place") { t.saved("C/B/n.md") == "new x" }
        t.expect(!t.has("A/B"), "the old place shouldn't come back")
    },
    test("Organization", "typing just before a move or rename isn't lost") { t in
        let editor = try await t.open("N", "")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'fresh'}})")
        t.w.rename(.note("N"), to: "M")
        try await t.wait("the rename") { t.has("M.md") }
        await t.pause(500)
        t.equal(t.saved("M.md"), "fresh")
        t.expect(!t.has("N.md"), "the old name shouldn't come back")
    },
    test("Organization", "links keep working when notes move, and code is left alone") { t in
        try t.put("Cells.md", "c"); try t.put("Bio/Cells.md", "other"); try t.put("Bio/Plan.md", "[Guide]"); try t.put("Bio/Guide.md", "g")
        let text = "[Cells] [text](Cells) `[Cells]` ![Cells](imgs/c.png)\n```\n[Cells]\n```\n[nothing]"
        try t.put("Index.md", text)
        let past = Date(timeIntervalSinceNow: -86400 * 30)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: t.file("Index.md").path)
        _ = try t.library.rename(.note("Cells"), to: "Cells 2")
        t.equal(t.saved("Index.md"), "[Cells 2] [text](Cells%202) `[Cells]` ![Cells](imgs/c.png)\n```\n[Cells]\n```\n[nothing]")
        t.expect(abs(t.library.dates("Index")!.modified.timeIntervalSince(past)) < 2, "updating a link isn't an edit by the person")
        _ = try t.library.rename(.folder("Bio"), to: "Biology")
        t.equal(t.saved("Biology/Plan.md"), "[Guide]", "links within a moved folder still lead there")
        _ = try t.library.move(.note("Biology/Guide"), into: "")
        t.equal(NoteIndex(t.library.notes).find("Guide", from: "Biology"), "Guide")
    },
    test("Organization", "trash removes a note or folder and its tabs, for good") { t in
        try t.put("F/a.md", "1"); try t.put("F/b.md", "2"); try t.put("F2.md", "3")
        let a = try await t.open("F/a"); try await t.open("F2")
        await t.js(a, "v.dispatch({changes: {from: 0, insert: 'unsaved '}})")
        t.w.trash(.folder("F"))
        try await t.wait("the folder to go") { !t.has("F") }
        await t.pause(700)
        t.expect(!t.has("F"), "late saving must not bring it back")
        t.equal(t.w.tabs.map(\.path), ["F2"])
    },
    test("Organization", "changes made in Finder or other apps show up") { t in
        let editor = try await t.open("N", "first")
        try FileManager.default.createDirectory(at: t.file("From Finder"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: t.file("From Finder/new.md"))
        for hidden in ["data.csv", ".secret.md", "pic.png"] { try Data("x".utf8).write(to: t.file(hidden)) }
        try await t.wait("the sidebar") { t.library.notes.contains("From Finder/new") }
        t.equal(t.library.notes.sorted(), ["From Finder/new", "N"], "only notes are listed")
        try Data("changed\r\nelsewhere".utf8).write(to: t.file("N.md"), options: .atomic)
        try await t.wait("the open note") { await t.text(editor) == "changed\nelsewhere" }
        try FileManager.default.moveItem(at: t.file("N.md"), to: t.file("Elsewhere.md"))
        try await t.wait("the tab to close") { t.w.tabs.isEmpty }
        t.expect(t.said("moved or deleted outside Memo"), "\(t.log)")
        t.expect(!t.has("N.md"), "closing that tab must not save the note again")
    },
    test("Organization", "edits here and in another app at once are both kept") { t in
        let editor = try await t.open("N", "base")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'mine '}})")
        try Data("theirs".utf8).write(to: t.file("N.md"))
        try await t.wait("both versions") { t.saved("N.md") == "mine base" && t.saved("N (other version).md") == "theirs" }
        t.expect(t.said("also changed outside Memo"), "\(t.log)")
    },
    test("Organization", "a Memos folder that can't be opened is explained") { t in
        await t.quit()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: t.root.path)
        t.launch()
        t.expect(t.library.problem?.contains("Privacy & Security") == true, t.library.problem ?? "no explanation")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: t.root.path)
        t.library.open()
        t.expect(t.library.problem == nil, "Try Again should work")
    },

    test("Dates", "created stays, modified moves only with an edit") { t in
        try t.put("N.md", "x")
        let born = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.creationDate: born, .modificationDate: born.addingTimeInterval(60)], ofItemAtPath: t.file("N.md").path)
        let editor = try await t.open("N")
        await t.pause(500)
        t.equal(t.library.dates("N")!.modified, born.addingTimeInterval(60), "opening isn't an edit")
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'y'}})")
        try await t.wait("saving") { t.saved("N.md") == "yx" }
        t.equal(t.library.dates("N")!.created, born, "after saving")
        t.expect(t.library.dates("N")!.modified.timeIntervalSinceNow > -10, "modified should be now")
        _ = try t.library.createFolder(in: "", name: "F")
        _ = try t.library.move(try t.library.rename(.note("N"), to: "M"), into: "F")
        t.equal(t.library.dates("F/M")!.created, born, "after renaming and moving")
    },
    test("Dates", "both dates show on the note, with the time") { t in
        t.w.settings.value.clock = .twentyFour
        let editor = try await t.open("N", "x")
        let made = await t.js(editor, "return document.getElementById('created').textContent") as? String ?? ""
        let changed = await t.js(editor, "return document.getElementById('modified').textContent") as? String ?? ""
        t.expect(made.firstMatch(of: /^Created .*20\d\d at \d\d:\d\d$/) != nil, made)
        t.expect(changed.firstMatch(of: /^Last modified .*20\d\d at \d\d:\d\d$/) != nil, changed)
        t.w.settings.value.clock = .twelve
        await t.pause(100)
        let twelve = await t.js(editor, "return document.getElementById('modified').textContent") as? String ?? ""
        t.expect(twelve.hasSuffix("M"), twelve)
    },
]
#endif
