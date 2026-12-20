#if MEMO_TESTS
import AppKit
import SwiftUI

/// The texts of a note's versions, oldest first.
@MainActor private func texts(_ t: TestApp, _ note: String) -> [String] {
    let history = t.library.history
    return history.versions(of: note).reversed().map { (try? history.text($0, of: note)) ?? "unreadable" }
}
@MainActor private func write(_ t: TestApp, _ editor: EditorController, _ text: String) async throws {
    await t.js(editor, "v.dispatch({changes: {from: 0, to: v.state.doc.length, insert: s}})", ["s": text])
    try await t.wait("saving") { editor.savedText == text }
}
/// The history page of the open note, once it shows what was chosen.
@MainActor private func page(_ t: TestApp, _ script: String) async -> Any? {
    await t.pause(250)
    guard let web = t.w.history?.web else { return nil }
    return try? await web.callAsyncJavaScript("return " + script, contentWorld: .page)
}

@MainActor let historyTests: [TestCase] = [
    test("History", "versions are saved while writing, and when the note closes") { t in
        EditorController.minute = 0.05 // "10 minutes" is half a second
        defer { EditorController.minute = 60 }
        let editor = try await t.open("N", "first")
        await t.pause(700)
        t.equal(texts(t, "N"), [], "opening a note saves nothing")
        try await write(t, editor, "second")
        t.equal(texts(t, "N"), ["first"], "the text from before the first edit")
        try await t.wait("a version") { texts(t, "N") == ["first", "second"] }
        await t.pause(700)
        t.equal(texts(t, "N").count, 2, "nothing more without an edit")
        EditorController.minute = 60
        try await write(t, editor, "third")
        t.equal(texts(t, "N"), ["first", "second"], "not due yet")
        t.w.close(t.w.activeID!)
        try await t.wait("the version on closing") { texts(t, "N") == ["first", "second", "third"] }
        try await t.open("N")
        await t.quit(); t.launch()
        t.equal(texts(t, "N").count, 3, "the same text isn't saved twice")
    },
    test("History", "versions can be saved only on closing, and changing that applies at once") { t in
        EditorController.minute = 0.05
        defer { EditorController.minute = 60 }
        t.w.settings.value.versionMinutes = 0
        let editor = try await t.open("N", "a")
        try await write(t, editor, "b")
        await t.pause(800)
        t.equal(texts(t, "N"), ["a"])
        t.w.settings.value.versionMinutes = 5
        try await t.wait("a version") { texts(t, "N") == ["a", "b"] }
        t.w.settings.value.versionMinutes = 0
        try await write(t, editor, "c")
        await t.quit()
        t.equal(texts(t, "N"), ["a", "b", "c"], "quitting closes it")
        t.launch()
    },
    test("History", "a new note's empty text is no version, and another app's edit is one") { t in
        t.w.newNote()
        try await t.wait("the page") { t.w.active?.isReady == true }
        let editor = t.w.active!
        try await write(t, editor, "words")
        t.equal(texts(t, "Untitled"), [])
        t.w.saveVersion(name: "")
        try await t.wait("the version") { texts(t, "Untitled") == ["words"] }
        try t.put("Untitled.md", "from elsewhere")
        try await t.wait("the other app's text") { editor.savedText == "from elsewhere" }
        t.w.close(t.w.activeID!)
        try await t.open("Untitled")
        try await write(t, t.w.active!, "mine again")
        t.equal(texts(t, "Untitled"), ["words", "from elsewhere"])
    },
    test("History", "thinning keeps the first, the newest and the kept ones, and old ones further apart") { t in
        let minute: Int64 = 60_000, now = Date(timeIntervalSince1970: 2_000_000_000), end = Int64(2_000_000_000_000)
        @MainActor func left(_ all: [Version], _ limit: Int) -> [Version] { let gone = Set(History.surplus(all, limit: limit, now: now).map(\.id)); return all.filter { !gone.contains($0.id) } }
        // Ten minutes apart for a month.
        var all = (0..<4320).map { Version(id: end - Int64($0) * 10 * minute) }
        all[2000].name = "kept"; all[2001].name = ""
        t.equal(left(all, 0).count, 4320, "no limit")
        t.equal(left(all, 5000).count, 4320)
        let some = left(all, 50)
        t.equal(some.count, 52, "kept ones aren't counted")
        t.expect(some.contains(all[2000]) && some.contains(all[2001]), "kept ones stay")
        t.expect(some.first == all.first && some.last == all.last, "the newest and the first stay")
        let hours = some.map { Double(end - $0.id) / 3_600_000 }
        let day = hours.filter { $0 <= 24 }.count, month = hours.filter { $0 > 360 }.count
        t.expect(day >= 15 && (3...20).contains(month), "most are recent, but every time has some: \(hours.map { ($0 * 10).rounded() / 10 })")
        let gaps = zip(hours, hours.dropFirst()).map { $1 - $0 }
        t.expect(gaps.max()! < 200, "no week-long hole: \(gaps.max()!)")
        // The same when they come one at a time, as they really do.
        var slowly: [Version] = []
        for k in (0..<1500).reversed() {
            slowly.insert(Version(id: end - Int64(k) * 10 * minute), at: 0)
            let gone = Set(History.surplus(slowly, limit: 25, now: Date(timeIntervalSince1970: Double(slowly[0].id) / 1000)).map(\.id))
            slowly.removeAll { gone.contains($0.id) }
        }
        t.equal(slowly.count, 25)
        t.expect(slowly.last!.id == end - 1499 * 10 * minute && slowly.filter { end - $0.id > 2 * 24 * 60 * minute }.count >= 4, "days ago are still there: \(slowly.map { (end - $0.id) / minute / 60 })")
    },
    test("History", "a note keeps no more than the limit, and lowering it deletes the rest") { t in
        let history = t.library.history
        try t.put("N.md", "x"); try t.put("M.md", "x")
        for k in 0..<40 { try history.save("text \(k)", of: "N", name: k == 7 ? "seven" : nil, at: Date(timeIntervalSinceNow: Double(k - 40) * 600), limit: 25) }
        t.equal(history.versions(of: "N").count, 26, "25 and the kept one")
        t.expect(texts(t, "N").first == "text 0" && texts(t, "N").last == "text 39" && texts(t, "N").contains("text 7"), "\(texts(t, "N"))")
        for k in 0..<60 { try history.save("text \(k)", of: "M", at: Date(timeIntervalSinceNow: Double(k - 60) * 600), limit: 0) }
        t.equal(history.versions(of: "M").count, 60, "no limit")
        let surplus = history.surplus(limit: 50)
        t.expect(surplus == (10, 1), "\(surplus)")
        t.equal(history.versions(of: "M").count, 60, "asking deletes nothing")
        t.w.keepVersions(50)
        t.equal(history.versions(of: "M").count, 50)
        t.equal(t.w.settings.value.versionLimit, 50)
        t.expect(history.surplus(limit: 50) == (0, 0) && history.size > 0, "nothing is over it now")
    },
    test("History", "saved and named versions") { t in
        let editor = try await t.open("N", "a"), history = t.library.history
        try await write(t, editor, "b")
        t.w.saveVersion(name: " before rewrite ")
        try await t.wait("the version") { history.versions(of: "N").first?.name == "before rewrite" }
        t.w.saveVersion(name: "")
        await t.pause(200)
        t.equal(history.versions(of: "N").map(\.name), ["before rewrite", nil], "the same text again keeps its version and name")
        t.w.saveVersion(name: "final")
        try await t.wait("the new name") { history.versions(of: "N").first?.name == "final" }
        let first = history.versions(of: "N")[1]
        try history.rename(first, of: "N", to: "start")
        t.equal(history.versions(of: "N").map(\.name), ["final", "start"])
        try history.delete(history.versions(of: "N")[0], of: "N")
        t.equal(texts(t, "N"), ["a"]); t.equal(t.saved("N.md"), "b", "the note isn't touched")
    },
    test("History", "versions follow a note that is renamed or moved, alone or with its folder") { t in
        let editor = try await t.open("A/N", "one")
        try await write(t, editor, "two")
        t.w.saveVersion(name: "v")
        try await t.wait("the version") { texts(t, "A/N") == ["one", "two"] }
        t.w.rename(.note("A/N"), to: "M"); try await t.wait("the rename") { t.has("A/M.md") }
        t.equal(texts(t, "A/M"), ["one", "two"])
        t.w.rename(.note("A/M"), to: "m"); try await t.wait("the capitals") { t.w.activeTab?.path == "A/m" }
        t.equal(texts(t, "A/m"), ["one", "two"], "only capitals changed")
        t.w.move(.note("A/m"), into: ""); try await t.wait("the move") { t.has("m.md") }
        t.equal(texts(t, "m"), ["one", "two"])
        _ = try t.library.createFolder(in: "", name: "B")
        t.w.move(.note("m"), into: "B"); try await t.wait("the move") { t.has("B/m.md") }
        t.w.rename(.folder("B"), to: "C"); try await t.wait("the folder") { t.has("C/m.md") }
        t.equal(texts(t, "C/m"), ["one", "two"]); t.equal(t.library.history.versions(of: "C/m").first?.name, "v")
        try await write(t, editor, "three")
        t.w.close(t.w.activeID!)
        try await t.wait("the version on closing") { texts(t, "C/m") == ["one", "two", "three"] }
    },
    test("History", "a note renamed outside Memo, or back from the Trash, has its versions") { t in
        let history = t.library.history
        try t.put("N.md", "x"); try t.put("Other.md", "x")
        try history.save("old", of: "N", limit: 0)
        try FileManager.default.moveItem(at: t.file("N.md"), to: t.file("Renamed.md")); t.library.refresh()
        t.equal(texts(t, "Other"), [], "not another note's")
        t.equal(texts(t, "Renamed"), ["old"])
        for note in ["P", "Q"] { try t.put(note + ".md", "x"); try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: t.file(note + ".md").path) }
        try history.save("p's", of: "P", limit: 0); try t.library.trash(.note("P"))
        t.equal(texts(t, "Q"), [], "the same whole second proves nothing")
        let trash = t.folder.appendingPathComponent("trashed.md")
        t.library.discard = { try FileManager.default.moveItem(at: $0, to: trash) }
        t.w.trash(.note("Renamed")); try await t.wait("the Trash") { !t.has("Renamed.md") }
        try FileManager.default.moveItem(at: trash, to: t.file("Renamed.md")); t.library.refresh()
        t.equal(texts(t, "Renamed"), ["old"])
    },
    test("History", "a new note doesn't get the versions of an earlier one with its name") { t in
        let history = t.library.history
        for note in ["Untitled", "F/Untitled", "Taken"] { try t.put(note + ".md", "x"); try history.save("secret", of: note, limit: 0) }
        try t.library.trash(.note("Untitled")); try t.library.trash(.folder("F")); try t.library.trash(.note("Taken"))
        _ = try t.library.createNote(in: "")
        t.equal(texts(t, "Untitled"), [])
        _ = try t.library.createFolder(in: "", name: "F"); _ = try t.library.createNote(in: "F")
        t.equal(texts(t, "F/Untitled"), [])
        _ = try t.library.rename(.note("Untitled"), to: "Taken")
        t.equal(texts(t, "Taken"), [], "nor by being renamed")
    },
    test("History", "versions of a note that is gone are deleted after a month") { t in
        let history = t.library.history, now = Date()
        for note in ["Gone", "Here"] { try t.put(note + ".md", "x"); try history.save("old", of: note, limit: 0) }
        try t.library.trash(.note("Gone"))
        history.cleanUp(now: now); history.cleanUp(now: now.addingTimeInterval(History.grace - 60))
        t.expect(t.has(".memo/history/Gone.md/note.json"), "not before")
        try t.put("Gone.md", "back"); history.cleanUp(now: now); try t.library.trash(.note("Gone"))
        history.cleanUp(now: now.addingTimeInterval(History.grace + 60))
        t.expect(t.has(".memo/history/Gone.md/note.json"), "coming back starts the month again")
        history.cleanUp(now: now.addingTimeInterval(2 * History.grace + 120))
        t.expect(!t.has(".memo/history/Gone.md"), "then it goes")
        t.equal(texts(t, "Here"), ["old"])
    },
    test("History", "the history shows a version with what changed, and compares with the note now") { t in
        let history = t.library.history
        _ = try t.image("p.png")
        try FileManager.default.copyItem(at: t.folder.appendingPathComponent("p.png"), to: t.file("imgs/p.png"))
        let one = "# Plan\nthe quick brown fox\nstays\n![](imgs/p.png)\n- [example.com](https://example.com)\n```python\na = 1\nb = 2\n```\n| x | y |\n| --- | --- |\n| 1 | 2 |\n\n```graph\ny = x^2\n```\n", two = one.replacingOccurrences(of: "brown", with: "red").replacingOccurrences(of: "stays", with: "stays\nand $x^2$ is new here")
        let editor = try await t.open("N", one)
        try history.save(one, of: "N", at: Date(timeIntervalSinceNow: -90000), limit: 0)
        try history.save(two, of: "N", at: Date(timeIntervalSinceNow: -3600), limit: 0)
        try history.save(two + "more\n", of: "N", name: "before rewrite", at: Date(timeIntervalSinceNow: -60), limit: 0)
        try await write(t, editor, two.replacingOccurrences(of: "red", with: "blue").replacingOccurrences(of: "b = 2", with: "b = 3"))
        t.w.perform(.history)
        try await t.wait("the history") { t.w.history?.changes != nil }
        let model = t.w.history!
        t.equal(model.versions.count, 4, "with the one from before the edit")
        t.equal(await page(t, "[...document.querySelectorAll('ins')].map((e) => e.textContent)") as? [String], ["blue"], "what changed since the last version")
        t.save(t.windowPicture()!, "history-now")
        model.selected = model.versions.first { $0.name == nil && $0.id < model.versions[1].id }!.id
        t.equal(await page(t, "[...document.querySelectorAll('ins, del, .v-added')].map((e) => e.className || e.textContent)") as? [String], ["brown", "red", "v-added"])
        t.equal(await page(t, "document.querySelector('.md-image').naturalWidth > 0 && !!document.querySelector('.v-added .katex')") as? Bool, true, "pictures and equations show")
        t.save(t.windowPicture()!, "history-version")
        model.comparison = .now
        t.equal(await page(t, "[...document.querySelectorAll('ins, del')].map((e) => e.textContent)") as? [String], ["blue", "red"], "red comes back, blue goes")
        model.comparison = .none
        t.equal(await page(t, "document.querySelectorAll('ins, del, .v-added, .v-changed').length") as? Int, 0)
        t.expect(model.changes == nil, "nothing is compared")
        model.comparison = .before; model.selected = model.versions.last!.id
        t.equal(await page(t, "document.querySelectorAll('ins, del, .v-added, .v-changed').length + ' ' + document.querySelector('.md-h1').textContent") as? String, "0 Plan", "the first has nothing before it")
        t.w.settings.value.appearance = .light
        model.selected = model.versions.dropLast().last!.id
        t.equal(await page(t, "document.documentElement.dataset.theme") as? String, "light")
        t.save(t.windowPicture()!, "history-light")
        t.window.setContentSize(NSSize(width: 620, height: 400)); await t.pause(300)
        t.save(t.windowPicture()!, "history-small")
        _ = try? await model.web.callAsyncJavaScript("document.querySelector('.md-link').click()", contentWorld: .page)
        await t.pause(200)
        t.equal(t.opened, ["https://example.com/"], "links open in the browser")
        t.equal(model.web.url?.absoluteString, "memo://app/version.html")
    },
    test("History", "nothing done in the history changes the note") { t in
        let editor = try await t.open("N", "one")
        try await write(t, editor, "two")
        await t.key("y", 16, .command)
        try await t.wait("the history") { t.w.history != nil }
        await t.pause(300)
        await t.type("xyz\n"); await t.key("b", 11, .command); await t.key("z", 6, .command); await t.press(TestApp.delete)
        t.expect(!t.w.canPerform(.bold) && !t.w.canPerform(.runAll) && t.w.canPerform(.exportPDF), "editing is off, exporting is not")
        t.equal(await t.text(editor), "two")
        await t.press(TestApp.escape)
        try await t.wait("Escape to close it") { t.w.history == nil }
        await t.pause(200)
        await t.js(editor, "v.focus(); v.dispatch({selection: {anchor: 3}})")
        await t.type("!")
        t.equal(await t.text(editor), "two!", "and writing goes on")
        t.w.showHistory(); try await t.wait("the history") { t.w.history != nil }
        try t.put("M.md", "m"); t.w.open("M", newTab: true)
        t.expect(t.w.history == nil, "opening another note leaves it")
    },
    test("History", "restoring saves the note first, and can be undone") { t in
        let editor = try await t.open("N", "old text"), history = t.library.history
        try await write(t, editor, "new text")
        await t.js(editor, "v.dispatch({changes: {from: 8, insert: ' unsaved'}})")
        t.w.showHistory(); try await t.wait("the history") { t.w.history != nil }
        await withCheckedContinuation { go in t.w.restore(history.versions(of: "N").last!) { go.resume() } }
        t.equal(t.saved("N.md"), "old text"); t.equal(await t.text(editor), "old text")
        t.expect(t.w.history == nil && t.w.notice != nil, "back in the note, with a word about it")
        t.equal(texts(t, "N"), ["old text", "new text unsaved"], "what it said is a version")
        await t.pause(200)
        await t.key("z", 6, .command)
        t.equal(await t.text(editor), "new text unsaved", "one undo")
        t.w.showHistory(); try await t.wait("the history") { t.w.history != nil }
        let lost = history.versions(of: "N").last!
        try FileManager.default.removeItem(at: t.file(".memo/history/N.md/\(lost.id).md"))
        await withCheckedContinuation { go in t.w.restore(lost) { go.resume() } }
        t.expect(t.said("couldn't be restored"), "says so"); t.equal(await t.text(editor), "new text unsaved", "a version that can't be read changes nothing")
    },
    test("History", "a very long note's history opens quickly") { t in
        let long = (0..<8000).map { "line \($0) with **some** words" }.joined(separator: "\n"), editor = try await t.open("N", long)
        try await write(t, editor, long.replacingOccurrences(of: "7 with", with: "7 and"))
        let began = Date()
        t.w.showHistory()
        try await t.wait("the history") { t.w.history?.changes != nil }
        t.expect(t.w.history!.changes == 800 && Date().timeIntervalSince(began) < 4, "\(t.w.history!.changes!) changes took \(Date().timeIntervalSince(began)) s")
    },
]
#endif
