#if MEMO_TESTS
import AppKit
import SwiftUI

@MainActor let starTests: [TestCase] = [
    test("Starred", "notes, folders and PDFs can be starred, put in order, and stay so") { t in
        for path in ["Bio/Cells.md", "Bio/Water.md", "Math/N.md", "Top.md"] { try t.put(path, "# A\ntext") }
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        try page.dataWithPDF(inside: page.bounds).write(to: t.file("Bio/Syllabus.pdf")); t.library.refresh()
        @MainActor func names() -> [String] { t.w.starredItems.map(\.ref.file) }
        t.expect(!t.w.canPerform(.star), "no note is open")
        try await t.open("Bio/Cells"); t.w.perform(.star); t.equal(names(), ["Bio/Cells.md"])
        t.w.toggleStar(.folder("Math")); t.w.toggleStar(.document("Bio/Syllabus")); t.w.toggleStar(.note("Top"))
        t.equal(names(), ["Bio/Cells.md", "Math", "Bio/Syllabus.pdf", "Top.md"])
        t.expect(t.w.dropStar([.row(Ref.note("Top").token)], before: .folder("Math")), "dragged up"); t.equal(names(), ["Bio/Cells.md", "Top.md", "Math", "Bio/Syllabus.pdf"])
        t.expect(t.w.dropStar([.row(Ref.note("Bio/Cells").token)], before: nil), "to the end"); t.equal(names(), ["Top.md", "Math", "Bio/Syllabus.pdf", "Bio/Cells.md"])
        t.expect(t.w.dropStar([.row(Ref.note("Top").token)], before: .note("Top")), "on itself"); t.equal(names().first, "Top.md")
        t.expect(t.w.dropStar([.row(Ref.note("Bio/Water").token)], before: .folder("Math")), "one without a star gets one"); t.equal(names()[1], "Bio/Water.md")
        t.expect(t.has("Bio/Water.md") && t.has("Bio/Cells.md"), "the files don't move")
        t.expect(!t.w.dropStar([.file(t.file("Top.md"))], before: nil), "files from Finder aren't taken")
        await t.quit(); t.launch(); t.equal(names(), ["Top.md", "Bio/Water.md", "Math", "Bio/Syllabus.pdf", "Bio/Cells.md"], "kept through a relaunch")
        t.w.activate(t.w.tabs[0].id); t.w.perform(.star); t.equal(names().count, 4, "the shortcut takes it away again")
        // A folder opens among the notes, a note in the tab.
        t.w.notesOpen = false; t.w.search.query = "x"; t.w.openStarred(.folder("Math"))
        t.expect(t.w.notesOpen && !t.w.search.isActive && t.w.expanded.contains("Math"), "the folder shows"); await t.pause(200); t.equal(t.w.scrollTo, nil)
        t.w.openStarred(.note("Top")); t.equal(t.w.activeTab?.path, "Top")
        t.w.openStarred(.document("Bio/Syllabus")); t.equal(t.w.shownDocument, "Bio/Syllabus")
    },
    test("Starred", "stars follow moves in Memo and in Finder, wait while archived, and go with the Trash") { t in
        OutsideMoves.wait = 0.1; defer { OutsideMoves.wait = 3600 }
        for path in ["A/B/n.md", "A/m.md", "k.md"] { try t.put(path, path); await t.pause(20) }
        await t.quit(); t.launch(); try await t.wait("the first look") { t.saved(".memo/places.json").contains("k.md") }
        for ref in [Ref.folder("A"), .note("A/B/n"), .note("k")] { t.w.toggleStar(ref) }
        t.w.rename(.folder("A"), to: "C"); try await t.wait("the rename") { t.has("C/m.md") }
        t.equal(t.library.starred, ["C", "C/B/n.md", "k.md"])
        await t.pause(400)
        try FileManager.default.moveItem(at: t.file("C"), to: t.file("D")); try FileManager.default.moveItem(at: t.file("k.md"), to: t.file("D/kk.md")); t.library.refresh()
        try await t.wait("the stars") { t.library.starred == ["D", "D/B/n.md", "D/kk.md"] }
        t.w.archive(.folder("D/B")); t.equal(t.w.starredItems.map(\.ref), [.folder("D"), .note("D/kk")])
        t.w.unarchive(.folder("D/B")); t.equal(t.w.starredItems.count, 3, "back in its place"); t.equal(t.w.starredItems[1].ref, .note("D/B/n"))
        t.w.trash(.note("D/kk")); try await t.wait("the Trash") { !t.has("D/kk.md") }; t.equal(t.library.starred, ["D", "D/B/n.md"])
        try FileManager.default.removeItem(at: t.file("D/B/n.md")); t.library.refresh(); t.equal(t.w.starredItems.map(\.ref), [.folder("D")])
        _ = try t.library.createNote(in: "D/B", name: "n"); t.equal(t.w.starredItems.map(\.ref), [.folder("D")], "a new note doesn't have an old one's star")
    },
    test("Starred", "Settings and the setup window have switches for the sidebar's parts") { t in
        @MainActor func switches(_ v: NSView) -> [NSSwitch] { ((v as? NSSwitch).map { [$0] } ?? []) + v.subviews.flatMap(switches) }
        let settings = NSHostingView(rootView: SettingsView(page: .sidebar).environmentObject(t.w).environmentObject(t.w.settings))
        settings.frame = NSRect(x: 0, y: 0, width: 660, height: 480)
        let holder = TestWindow(contentRect: NSRect(x: -20000, y: 0, width: 660, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        holder.isReleasedWhenClosed = false; holder.contentView = settings
        t.app.showSetup(); guard let setup = t.app.setupWindow else { throw TestFailure(message: "no setup window") }
        setup.model.page = 1; await t.pause(300)
        for (name, view) in [("Settings", settings as NSView), ("setup", setup.window.contentView!)] {
            t.w.showsStarredPart = true; t.w.showsOutlinePart = true; await t.pause(200)
            let found = switches(view)
            t.equal(found.map(\.state), [.on, .on], name); guard found.count == 2 else { continue }
            found[1].performClick(nil); await t.pause(200)
            t.expect(t.w.showsStarredPart && !t.w.showsOutlinePart, "\(name): Outline is off")
            found[0].performClick(nil); await t.pause(200); t.expect(!t.w.showsStarredPart, "\(name): Starred is off")
            // Changed elsewhere, the switches follow.
            t.w.showsOutlinePart = true; await t.pause(200); t.equal(switches(view).map(\.state), [.off, .on], name)
        }
        t.w.showsStarredPart = true; await t.pause(200)
        for (name, view) in [("sidebar-settings", settings as NSView), ("sidebar-setup", setup.window.contentView!)] {
            view.layoutSubtreeIfNeeded()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep); t.save(rep, name) }
        }
    },
    test("Starred", "the sidebar's parts can be left out, from the menus, and it looks right") { t in
        for path in ["Bio/Cells", "Bio/Water", "Math/Limits"] { try t.put(path + ".md", "# One\n## Two\ntext") }
        let editor = try await t.open("Bio/Cells"); t.w.expanded = ["Bio"]
        try await t.wait("the outline") { editor.outline.count == 2 }
        let line = NSColor(t.w.settings.theme.line)
        @MainActor func lines(_ name: String) async -> Int {
            await t.pause(350)
            guard let p = t.windowPicture() else { return -1 }
            t.save(p, "starred-\(name)")
            let scale = p.pixelsWide / Int(t.window.frame.width)
            return (0..<Int(t.window.frame.height)).filter { near(p.colorAt(x: 4 * scale, y: $0 * scale), line) }.count
        }
        t.equal(await lines("none"), 2, "nothing starred: as before")
        t.w.toggleStar(.note("Bio/Cells")); t.w.toggleStar(.folder("Math"))
        t.equal(await lines("two"), 3, "a line below Starred")
        // Each has a star at the right end of its row among the notes, at once: Starred takes 28 + 2 rows + 10 above them.
        @MainActor func star(_ row: Int) -> Bool {
            guard let p = t.windowPicture() else { return false }
            let scale = p.pixelsWide / Int(t.window.frame.width), top = 38 + 28 + 6 + 28 + 64 + 28 + 2 + row * 27, side = Int(t.w.sidebarWidth)
            let blank = p.colorAt(x: (side - 40) * scale, y: (top + 13) * scale)
            return ((side - 26) * scale..<(side - 12) * scale).contains { p.colorAt(x: $0, y: (top + 13) * scale) != blank }
        }
        t.equal((0..<4).map(star), [false, true, false, true], "Bio, Cells, Water, Math")
        t.w.toggleStar(.folder("Math")); t.w.toggleStar(.note("Bio/Water")); await t.pause(300)
        t.equal((0..<4).map(star), [false, true, true, false]); t.w.toggleStar(.note("Bio/Water")); t.w.toggleStar(.folder("Math"))
        t.w.starredOpen = false; t.equal(await lines("folded"), 3); t.w.starredOpen = true
        let view = MainMenu.build(t.w.settings, target: t.app).items.compactMap(\.submenu).first { $0.title == "View" }
        let parts = view?.items.first { $0.title == "Show in Sidebar" }?.submenu?.items ?? []
        t.equal(parts.map(\.title), ["Starred", "Outline"])
        t.expect(parts.allSatisfy { t.app.validateMenuItem($0) && $0.state == .on }, "both are checked")
        t.app.togglePart(parts[1]); t.expect(!t.w.showsOutline && t.w.outlineOpen, "hidden, not folded")
        _ = t.app.validateMenuItem(parts[1]); t.equal(parts[1].state, .off)
        t.equal(await lines("no-outline"), 2)
        t.app.togglePart(parts[0]); t.equal(await lines("notes-only"), 1, "only the line above the gear")
        t.expect(t.library.isStarred(.folder("Math")), "still starred")
        t.w.notesOpen = false; _ = await lines("all-folded"); t.w.notesOpen = true
        await t.quit(); t.launch(); t.expect(!t.w.showsStarredPart && !t.w.showsOutlinePart, "kept through a relaunch")
        t.w.perform(.outline); t.expect(t.w.showsOutline, "the shortcut brings the outline back")
        t.w.showsStarredPart = true
        for i in 0..<30 { try t.put("Many/n\(i).md", "x"); t.library.star(.note("Many/n\(i)")) }
        _ = await lines("many")
        t.w.showOptions(.folder("Math"), starred: true); t.expect(t.w.optionsShown(.folder("Math"), starred: true).wrappedValue && !t.w.optionsShown(.folder("Math")).wrappedValue, "at one row only")
        t.w.options = nil
    },
]
#endif
