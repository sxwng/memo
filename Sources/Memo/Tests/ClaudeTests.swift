#if MEMO_TESTS
import AppKit
import SwiftUI
import MemoShared

/// Talks to Memo's connector as the Claude app does: starts it, sends each message on a line, and reads the answers.
@MainActor final class ConnectorRun {
    let program: URL, home: URL
    init(program: URL, home: URL) { self.program = program; self.home = home }

    /// Sends the messages and returns the answers by id. Each message gets the id of its place in the list.
    func send(_ messages: [[String: Any]], arguments: [String] = []) async throws -> [Int: [String: Any]] {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = program
        process.arguments = ["--home", home.path] + arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        var data = Data()
        for (i, message) in messages.enumerated() {
            var m = message
            m["jsonrpc"] = "2.0"
            if m["id"] == nil, !(m["method"] as? String ?? "").hasPrefix("notifications/") { m["id"] = i }
            data.append(try JSONSerialization.data(withJSONObject: m))
            data.append(0x0A)
        }
        input.fileHandleForWriting.write(data)
        try input.fileHandleForWriting.close()
        let out = await Task.detached { output.fileHandleForReading.readDataToEndOfFile() }.value
        process.waitUntilExit()
        var answers: [Int: [String: Any]] = [:]
        for line in out.split(separator: 0x0A) {
            if let json = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let id = json["id"] as? Int { answers[id] = json }
        }
        return answers
    }

    static func call(_ tool: String, _ arguments: [String: Any]) -> [String: Any] {
        ["method": "tools/call", "params": ["name": tool, "arguments": arguments]]
    }
    /// The text of a tool's answer, and whether it was an error.
    static func text(_ answer: [String: Any]?) -> (text: String, error: Bool, images: Int) {
        let result = answer?["result"] as? [String: Any] ?? [:], content = result["content"] as? [[String: Any]] ?? []
        return (content.compactMap { $0["text"] as? String }.joined(separator: "\n"), result["isError"] as? Bool ?? true, content.filter { $0["type"] as? String == "image" }.count)
    }
}

@MainActor let claudeTests: [TestCase] = [
    test("Claude", "the connector finds, lists, reads and searches notes, and never anything Secret") { t in
        let files = FileManager.default
        @MainActor func write(_ path: String, _ text: String) throws {
            let url = t.file(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write("MATH 1010/Lecture 12.md", "# Limits\n\nThe limit $\\lim_{x \\to 0} \\frac{\\sin x}{x} = 1$.\n\n```python\n# not a heading\n```\n\n## Continuity\n\n![Graph](imgs/math_1010_lecture_12_graph1.png \"https://example.com/graph.png\")\n")
        try write("MATH 1010/Final Project/Plan.md", "Due in May. Uses the squeeze theorem.")
        try write("PHYS 2020/Waves.md", "# Waves\n\nNothing about the theorem here, except squeeze theorem once.")
        try write("Diary/Day.md", "My squeeze theorem secret.")
        try write("Diary/Inner/Deep.md", "Deeper squeeze theorem secret.")
        try write("Welcome.md", "At the top.")
        // A picture in imgs, linked from a public note.
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { r in NSColor.systemBlue.setFill(); r.fill(); return true }
        try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: t.file("imgs/math_1010_lecture_12_graph1.png"))
        // Links that lead outside the notes, or into a Secret folder, are never followed.
        let outside = t.folder.appendingPathComponent("Outside", isDirectory: true)
        try files.createDirectory(at: outside, withIntermediateDirectories: true)
        try "Outside squeeze theorem.".write(to: outside.appendingPathComponent("Out.md"), atomically: true, encoding: .utf8)
        try files.createSymbolicLink(at: t.file("Link"), withDestinationURL: outside)
        try files.createSymbolicLink(at: t.file("MATH 1010/Sneaky.md"), withDestinationURL: t.file("Diary/Day.md"))
        t.library.refresh()
        t.library.setSecret("Diary", true)
        t.expect(t.library.isSecret("Diary/Inner") && !t.library.isSecret("MATH 1010"), "Diary and what is in it are Secret")
        t.equal(ConnectorSettings.load(ClaudeLink.shared.home)?.notesFolder, t.root.standardizedFileURL.path, "Memo told the connector where the notes are")

        // Every note's bytes, to see that nothing changes.
        @MainActor func snapshot() -> [String: Data] {
            var out: [String: Data] = [:]
            for case let url as URL in files.enumerator(at: t.root, includingPropertiesForKeys: nil)! where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                out[url.path] = try? Data(contentsOf: url)
            }
            return out
        }
        let before = snapshot()
        guard let program = ClaudeLink.shared.connector else { throw TestFailure(message: "the connector isn't in the app") }
        let run = ConnectorRun(program: program, home: ClaudeLink.shared.home)
        typealias C = ConnectorRun
        let a = try await run.send([
            ["method": "server/discover"],
            ["method": "initialize", "params": ["protocolVersion": "2024-11-05", "capabilities": [:] as [String: Any], "clientInfo": ["name": "test", "version": "1"]]],
            ["method": "notifications/initialized"],
            ["method": "tools/list"],
            C.call("find_folders", ["name": "Math 1010"]),
            C.call("find_folders", ["name": "MATH1010"]),
            C.call("find_folders", ["name": "math 1010 final project"]),
            C.call("find_folders", ["name": "MATH 1010 Homework"]),
            C.call("find_folders", ["name": "diary"]),
            C.call("list_notes", ["folder": "MATH 1010"]),
            C.call("list_notes", ["folder": ""]),
            C.call("list_notes", ["folder": "Diary"]),
            C.call("read_note", ["path": "MATH 1010/Lecture 12"]),
            C.call("read_note", ["path": "MATH 1010/Final Project/Plan.md"]),
            C.call("search_notes", ["query": "Squeeze Theorem"]),
            C.call("search_notes", ["query": "theorem", "folder": "PHYS 2020"]),
        ])
        t.equal((a[0]?["error"] as? [String: Any])?["code"] as? Int, -32601, "newer clients are told to use initialize")
        let started = a[1]?["result"] as? [String: Any] ?? [:]
        t.equal(started["protocolVersion"] as? String, "2024-11-05", "it speaks the version it was asked for")
        t.expect((started["instructions"] as? String ?? "").contains("find_folders"), "and tells Claude when to look")
        let tools = (a[3]?["result"] as? [String: Any])?["tools"] as? [[String: Any]] ?? []
        t.equal(tools.map { $0["name"] as? String ?? "" }, ["find_folders", "list_notes", "read_note", "search_notes"])
        t.expect(tools.allSatisfy { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true }, "all of them only read")
        for i in [4, 5] { t.expect(C.text(a[i]).text.contains("- MATH 1010: 2 notes; folders in it: Final Project"), "capitals and spaces don't matter: \(C.text(a[i]).text)") }
        t.expect(C.text(a[6]).text.contains("best first:\n- MATH 1010/Final Project: 1 note\n- MATH 1010:"), C.text(a[6]).text)
        t.expect(C.text(a[7]).text.contains("best first:\n- MATH 1010:"), "a project name starting with the course finds the course: \(C.text(a[7]).text)")
        let diary = C.text(a[8]).text
        t.expect(diary.hasPrefix("No folder in Memo matches") && !diary.contains("Diary,") && !diary.contains(", Diary") && diary.contains("MATH 1010"), "a Secret folder isn't found or named: \(diary)")
        let math = C.text(a[9]).text
        t.expect(math.contains("- MATH 1010/Lecture 12 (changed") && math.contains(": Limits · Continuity") && math.contains("- MATH 1010/Final Project/Plan") && !math.contains("not a heading"), math)
        t.expect(!math.contains("Sneaky"), "a link to a Secret note is left out")
        let all = C.text(a[10]).text
        t.expect(all.contains("Welcome") && all.contains("PHYS 2020/Waves") && !all.contains("Diary") && !all.contains("Out") && !all.contains("Link"), all)
        t.expect(C.text(a[11]).error && C.text(a[11]).text.hasPrefix("There is no folder"), "a Secret folder can't be listed")
        let lecture = C.text(a[12])
        t.expect(!lecture.error && lecture.text.contains("\\frac{\\sin x}{x}") && lecture.text.hasPrefix("Note: MATH 1010/Lecture 12"), lecture.text)
        t.equal(lecture.images, 1, "with its picture")
        t.expect(C.text(a[13]).text.contains("Due in May"), "a path with .md works too")
        let squeeze = C.text(a[14]).text
        t.expect(squeeze.contains("MATH 1010/Final Project/Plan") && squeeze.contains("PHYS 2020/Waves") && !squeeze.contains("secret") && !squeeze.contains("Outside"), "search leaves Secret and outside notes out: \(squeeze)")
        t.expect(C.text(a[15]).text.contains("PHYS 2020/Waves") && !C.text(a[15]).text.contains("Plan"), "and can keep to one folder")

        // Every way to ask for what it mustn't give gets the same answer as a note that doesn't exist.
        let tricks = ["Diary/Day", "Diary/Inner/Deep", "diary/day", "MATH 1010/../Diary/Day", "../Outside/Out", "/etc/hosts", "Link/Out", "MATH 1010/Sneaky", ".memo/settings", "imgs/math_1010_lecture_12_graph1", "Nope"]
        let b = try await run.send(tricks.map { C.call("read_note", ["path": $0]) })
        for (i, trick) in tricks.enumerated() {
            let answer = C.text(b[i])
            t.expect(answer.error && answer.text.hasPrefix("There is no note") && !answer.text.contains("secret"), "\(trick): \(answer.text)")
        }
        let c = try await run.send([C.call("list_notes", ["folder": "../Outside"]), C.call("search_notes", ["query": "secret", "folder": "Diary"]), C.call("list_notes", ["folder": "Link"])])
        t.expect((0..<3).allSatisfy { C.text(c[$0]).error }, "folders outside or Secret can't be listed or searched")
        t.expect(snapshot() == before, "no file in the notes folder changed")

        // What Claude read, for Settings.
        let activity = ClaudeActivity.load(ClaudeLink.shared.home)
        t.expect(activity.started != nil, "it noted that Claude started it")
        t.equal(activity.reads.map(\.path), ["MATH 1010/Lecture 12", "MATH 1010/Final Project/Plan"], "and only the notes actually read")

        // Turned off in Memo, it gives nothing.
        ClaudeLink.shared.setAccess(false, root: t.root)
        let off = try await run.send([C.call("find_folders", ["name": "MATH 1010"]), C.call("read_note", ["path": "Welcome"])])
        t.expect(C.text(off[0]).error && C.text(off[0]).text.contains("turned off in Memo's Settings") && C.text(off[1]).error, C.text(off[0]).text)
        ClaudeLink.shared.setAccess(true, root: t.root)
        t.expect(!C.text(try await run.send([C.call("read_note", ["path": "Welcome"])])[0]).error, "and on again, it reads")
    },
    test("Claude", "Secret folders stay Secret when renamed or moved, new ones are Public, and the sidebar shows a lock") { t in
        let library = t.library
        _ = try library.createFolder(in: "", name: "Journal")
        _ = try library.createFolder(in: "Journal", name: "Old")
        _ = try library.createFolder(in: "", name: "MATH 1010")
        library.setSecret("Journal", true)
        t.equal(library.secrets, ["Journal"])
        t.expect(library.isSecret("Journal/Old") && !library.isSecret("MATH 1010"), "what is inside is Secret too")
        _ = try library.rename(.folder("Journal"), to: "Private Journal")
        t.equal(library.secrets, ["Private Journal"], "a rename keeps it Secret")
        _ = try library.move(.folder("Private Journal"), into: "MATH 1010")
        t.equal(library.secrets, ["MATH 1010/Private Journal"], "so does a move")
        // In Finder too: the marker is inside the folder.
        try FileManager.default.moveItem(at: t.file("MATH 1010/Private Journal"), to: t.file("Moved in Finder"))
        library.refresh()
        t.equal(library.secrets, ["Moved in Finder"])
        _ = try library.createFolder(in: "", name: "New Course")
        t.expect(!library.isSecret("New Course"), "a new folder is Public")
        t.expect(!library.notes.contains { $0.contains("memo-secret") }, "the marker isn't a note")
        library.setSecret("Moved in Finder", false)
        t.expect(library.secrets.isEmpty && !t.has("Moved in Finder/.memo-secret"), "Public again")
        library.setSecret("New Course", true)
        await t.pause(150)
        if let picture = t.windowPicture() { t.save(picture, "claude-sidebar-lock") }
    },
    test("Claude", "double-clicking a folder in Settings makes it Secret, and again Public") { t in
        _ = try t.library.createFolder(in: "", name: "BIO 1010")
        _ = try t.library.createFolder(in: "", name: "Journal")
        let host = NSHostingView(rootView: SecretFolderList(library: t.library, theme: t.w.settings.theme).frame(width: 400, height: 200))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        await t.pause(100)
        // Rows are 26 points tall, from the top: BIO 1010, then Journal.
        @MainActor func doubleClick(row: Int) async {
            let point = NSPoint(x: 100, y: 200 - 13 - CGFloat(row) * 26)
            for n in 1...2 { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: n, clickCount: n, pressure: 1)!)
            } }
            await t.pause(150)
        }
        await doubleClick(row: 1)
        t.equal(t.library.secrets, ["Journal"], "double-click makes it Secret")
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: rep); t.save(rep, "claude-folders") }
        await doubleClick(row: 1)
        t.expect(t.library.secrets.isEmpty, "and again Public")
    },
    test("Claude", "what Claude last read: up to five notes by name, more counted by folder") { t in
        let calendar = Calendar(identifier: .gregorian), now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 15, minute: 30))!
        let time: (Date) -> String = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "h:mm a"; return f.string(from: $0) }
        func reads(_ paths: [String], at start: Date) -> [ClaudeActivity.Read] { paths.enumerated().map { .init(at: start.addingTimeInterval(Double($0.offset) * 60), path: $0.element) } }
        let earlier = now.addingTimeInterval(-28 * 60)
        t.equal(ClaudeActivity().summary(now: now, time: time, calendar: calendar), nil)
        t.equal(ClaudeActivity(reads: reads(["MATH 1010/Lecture 12", "MATH 1010/Lecture 13", "MATH 1010/Lecture 12"], at: earlier)).summary(now: now, time: time, calendar: calendar),
                "Claude last read your notes today at 3:02 PM: Lecture 12 and Lecture 13 in MATH 1010.")
        t.equal(ClaudeActivity(reads: reads(["MATH 1010/Lecture 12", "PHYS 2020/Waves", "Welcome", "MATH 1010/HW/Set 3"], at: earlier)).summary(now: now, time: time, calendar: calendar),
                "Claude last read your notes today at 3:02 PM: Lecture 12 in MATH 1010; Waves in PHYS 2020; Welcome; Set 3 in MATH 1010/HW.")
        let six = ["MATH 1010/A", "MATH 1010/B", "MATH 1010/C", "MATH 1010/D", "PHYS 2020/E", "PHYS 2020/F"]
        t.equal(ClaudeActivity(reads: reads(six, at: earlier)).summary(now: now, time: time, calendar: calendar),
                "Claude last read 6 notes today at 3:02 PM: 4 in MATH 1010 and 2 in PHYS 2020.")
        let many = six + ["BIO/G", "CS/H", "CS/I", "Top"]
        t.equal(ClaudeActivity(reads: reads(many, at: earlier)).summary(now: now, time: time, calendar: calendar),
                "Claude last read 10 notes today at 3:02 PM: 4 in MATH 1010, 2 in PHYS 2020 and 4 elsewhere.")
        // An earlier visit, more than ten minutes before, isn't part of the last one.
        let old = reads(["OLD/X", "OLD/Y"], at: earlier.addingTimeInterval(-3600)), yesterday = earlier.addingTimeInterval(-86_400)
        t.equal(ClaudeActivity(reads: old + reads(["MATH 1010/A"], at: earlier)).summary(now: now, time: time, calendar: calendar), "Claude last read your notes today at 3:02 PM: A in MATH 1010.")
        t.equal(ClaudeActivity(reads: reads(["MATH 1010/A"], at: yesterday)).summary(now: now, time: time, calendar: calendar), "Claude last read your notes yesterday at 3:02 PM: A in MATH 1010.")
        // In Settings.
        ClaudeActivity.update(ClaudeLink.shared.home) { $0.reads = reads(["MATH 1010/Lecture 12"], at: Date()) }
        ClaudeLink.shared.refresh()
        t.expect(ClaudeLink.shared.activity.summary(time: time)?.hasPrefix("Claude last read your notes today at") == true, "Settings reads what the connector wrote")
        t.equal(ClaudeLink.projectInstructions(for: "MATH 1010"), "My notes for this are in Memo, in the folder “MATH 1010”. Before answering, use the Memo connector to look at that folder and read the notes that bear on my question.")
    },
    test("Claude", "the Claude app's copy of the connector hands over to the one in Memo, and works without it") { t in
        let link = ClaudeLink.shared, files = FileManager.default
        try t.put("Math/N.md", "limits")
        guard let own = link.connector else { throw TestFailure(message: "the connector isn't in the app") }
        t.equal(ConnectorSettings.load(link.home)?.connector, own.path, "Memo says where its connector is")
        let copy = t.folder.appendingPathComponent("Claude's copy/memo-connector")
        try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true); try files.copyItem(at: own, to: copy)
        // A newer Memo, whose connector writes down how it was started and then does its work.
        let newer = t.folder.appendingPathComponent("New/Memo.app/Contents/MacOS/memo-connector"), seen = t.folder.appendingPathComponent("seen.txt")
        try files.createDirectory(at: newer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/sh\necho \"$@\" >> '\(seen.path)'\nexec '\(own.path)' \"$@\"\n".write(to: newer, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: newer.path)
        @MainActor func tell(_ connector: String?) throws { try ConnectorSettings(notesFolder: t.root.path, access: true, connector: connector).save(link.home) }
        @MainActor func answers(_ program: URL) async throws -> Bool {
            let got = try await ConnectorRun(program: program, home: link.home).send([["method": "initialize", "params": ["protocolVersion": "2025-11-25"]], ["method": "notifications/initialized"], ConnectorRun.call("read_note", ["path": "Math/N"])])
            return got[0] != nil && ConnectorRun.text(got[2]).text.contains("limits")
        }
        func runs() -> Int { ((try? String(contentsOf: seen, encoding: .utf8)) ?? "").split(separator: "\n").count }
        try tell(newer.path)
        t.expect(try await answers(copy), "every message gets its answer from the newer one"); t.equal(runs(), 1)
        t.equal(try String(contentsOf: seen, encoding: .utf8), "--home \(link.home.path)\n", "started in the same way")
        t.expect(try await answers(own), "Memo's own doesn't hand over"); t.equal(runs(), 1)
        // Memo is gone, was never there, can't be started, or something else is named: the copy does it.
        let broken = t.folder.appendingPathComponent("Broken/Memo.app/Contents/MacOS/memo-connector")
        try files.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true); try Data([0xCF, 0xFA, 0xED, 0xFE, 1, 2]).write(to: broken)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: broken.path)
        for place in [t.folder.path + "/Gone/Memo.app/Contents/MacOS/memo-connector", nil, broken.path, "/bin/echo", "relative.app/Contents/MacOS/memo-connector", ""] {
            try tell(place); t.expect(try await answers(copy), "without Memo's: \(place ?? "nothing")")
        }
        t.equal(runs(), 1)
        // Turning reading off and on, or opening another folder, keeps where Memo is.
        link.setAccess(false, root: t.root); t.equal(ConnectorSettings.load(link.home)?.connector, own.path)
        link.connector = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/y/d/Memo.app/Contents/MacOS/memo-connector")
        link.useNotes(t.root); t.equal(ConnectorSettings.load(link.home)?.connector, nil, "not a place that is gone later"); t.equal(ConnectorSettings.load(link.home)?.access, false)
        link.connector = own; link.setAccess(true, root: t.root)
        // One from before says so in Settings, until Claude has the new one.
        let installed = link.extensionsFolder.appendingPathComponent("local.mcpb.memo.memo-notes/manifest.json")
        try files.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        @MainActor func install(_ version: String) throws { try Data(#"{"name": "memo-notes", "version": "\#(version)"}"#.utf8).write(to: installed); link.refresh() }
        try install("1.0.0"); t.expect(link.install == .app && link.outdated, "an older one")
        link.waiting = true; link.refresh(); t.expect(link.waiting, "still waiting for the new one")
        t.w.showSettings = false
        let view = NSHostingView(rootView: ClaudeSettings(library: t.library, theme: t.w.settings.theme).environmentObject(t.w).padding(22).frame(width: 446, height: 420, alignment: .top).background(t.w.settings.theme.page))
        link.waiting = false; view.frame = NSRect(x: 0, y: 0, width: 446, height: 420); view.layoutSubtreeIfNeeded(); await t.pause(200)
        if let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: picture); t.save(picture, "claude-update") }
        link.waiting = true
        try install(ClaudeLink.extensionVersion); t.expect(link.install == .app && !link.outdated && !link.waiting, "the new one")
        try install("1.10.0"); t.expect(!link.outdated, "versions are numbers")
    },
    test("Claude", "connecting: the file the Claude app installs, or its settings file with a backup, and disconnecting") { t in
        let link = ClaudeLink.shared, files = FileManager.default
        var given: [URL] = []
        link.findClaude = { URL(fileURLWithPath: "/Applications/Claude.app") }
        link.openInClaude = { file, _ in given.append(file) }
        link.refresh()
        t.equal(link.install, .none)
        let theme = t.w.settings.theme
        t.equal(NSHostingView(rootView: Button("Same") {}.buttonStyle(AccentButton(theme: theme))).fittingSize, NSHostingView(rootView: Button("Same") {}.buttonStyle(OutlineButton(theme: theme))).fittingSize, "both Connect buttons are one size")
        let page = NSHostingView(rootView: ClaudeSettings(library: t.library, theme: theme).environmentObject(t.w).padding(20).frame(width: 490, height: 400).background(theme.page).foregroundStyle(theme.text))
        page.frame = NSRect(x: 0, y: 0, width: 490, height: 400)
        page.layoutSubtreeIfNeeded()
        await t.pause(100)
        if let rep = page.bitmapImageRepForCachingDisplay(in: page.bounds) { page.cacheDisplay(in: page.bounds, to: rep); t.save(rep, "claude-connect") }
        try link.connect()
        t.equal(given.map(\.lastPathComponent), ["Memo.mcpb"], "the Claude app was given the file")
        t.expect(link.waiting, "and Memo waits for it to be installed")
        // It is a zip with the manifest at the top, and its connector runs.
        let unpacked = t.folder.appendingPathComponent("unpacked", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", given[0].path, unpacked.path]
        try unzip.run(); unzip.waitUntilExit()
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: unpacked.appendingPathComponent("manifest.json"))) as? [String: Any] ?? [:]
        t.equal(manifest["name"] as? String, ClaudeLink.extensionName)
        t.equal(((manifest["server"] as? [String: Any])?["mcp_config"] as? [String: Any])?["command"] as? String, "${__dirname}/server/memo-connector")
        t.expect(files.isExecutableFile(atPath: unpacked.appendingPathComponent("server/memo-connector").path) && files.fileExists(atPath: unpacked.appendingPathComponent("icon.png").path), "with its program and icon")
        let packed = ConnectorRun(program: unpacked.appendingPathComponent("server/memo-connector"), home: link.home)
        let hello = try await packed.send([["method": "initialize", "params": ["protocolVersion": "2025-11-25", "capabilities": [:] as [String: Any], "clientInfo": ["name": "test", "version": "1"]]]])
        t.equal((hello[0]?["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-11-25", "the packed connector answers")
        // Once the Claude app has installed it, Memo sees it.
        let installed = link.extensionsFolder.appendingPathComponent("local.mcpb.memo.memo-notes", isDirectory: true)
        try files.createDirectory(at: installed, withIntermediateDirectories: true)
        try files.copyItem(at: unpacked.appendingPathComponent("manifest.json"), to: installed.appendingPathComponent("manifest.json"))
        link.refresh()
        t.equal(link.install, .app)
        t.expect(!link.waiting, "no longer waiting")
        // Disconnecting can't uninstall it from Claude, so it turns reading off.
        try link.disconnect(root: t.root)
        t.expect(!link.access, "reading is off")
        link.setAccess(true, root: t.root)
        try files.removeItem(at: installed)

        // The other way: Claude's settings file, whose other contents stay as they were.
        let original = #"{"preferences":{"sidebarMode":"chat"},"mcpServers":{"other":{"command":"/bin/echo","args":["hi"]}}}"#
        try files.createDirectory(at: link.claudeSupport, withIntermediateDirectories: true)
        try original.write(to: link.configFile, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: link.configFile.path)
        try link.connectInSettings()
        t.equal(link.install, .config)
        let config = try JSONSerialization.jsonObject(with: Data(contentsOf: link.configFile)) as? [String: Any] ?? [:]
        let servers = config["mcpServers"] as? [String: Any] ?? [:]
        t.equal((servers["memo"] as? [String: Any])?["command"] as? String, link.connector?.path, "Memo is in the list")
        t.expect(servers["other"] != nil && (config["preferences"] as? [String: Any])?["sidebarMode"] as? String == "chat", "and everything else stayed")
        t.equal(try String(contentsOf: link.configFile.appendingPathExtension("memo-backup"), encoding: .utf8), original, "with a backup of how it was")
        t.equal((try files.attributesOfItem(atPath: link.configFile.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600, "and only you can read it, as before")
        try link.disconnect(root: t.root)
        let after = try JSONSerialization.jsonObject(with: Data(contentsOf: link.configFile)) as? [String: Any] ?? [:]
        t.expect((after["mcpServers"] as? [String: Any])?["memo"] == nil && (after["mcpServers"] as? [String: Any])?["other"] != nil, "Disconnect takes only Memo out")
        t.equal(link.install, .none)
        t.expect(link.access, "and reading stays on for next time")
        // A settings file Memo can't read is left alone.
        try "{ not json".write(to: link.configFile, atomically: true, encoding: .utf8)
        do { try link.connectInSettings(); t.expect(false, "should have refused") } catch { t.expect(error.localizedDescription.contains("left it as it was"), error.localizedDescription) }
        t.equal(try String(contentsOf: link.configFile, encoding: .utf8), "{ not json")
    },
]
#endif
