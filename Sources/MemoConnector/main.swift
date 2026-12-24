// Memo's connector for the Claude Mac app: an MCP server that the Claude app starts, which lets Claude find, list,
// read and search notes. It only reads. Secret folders (those with a .memo-secret file) are left out entirely: their
// names, notes and search results, and everything inside them.
//
// It speaks MCP over standard input and output, one JSON message per line. Usage, as the Claude app runs it:
//   memo-connector [--home <folder>] [--folder <notes folder>]
// --home is where Memo and the connector keep connector.json and activity.json (normally ~/Library/Memo/claude);
// --folder overrides the notes folder that Memo wrote there. Both are for tests.

import Foundation
import ImageIO
import UniformTypeIdentifiers
import MemoShared

let version = "1.1.0"
/// Protocol versions with the initialize handshake that this understands, newest first.
let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

var home = ClaudeFiles.standardHome
var folderOverride: URL?
do {
    let a = CommandLine.arguments
    func value(_ name: String) -> String? { a.firstIndex(of: name).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
    if let h = value("--home") { home = URL(fileURLWithPath: h, isDirectory: true) }
    if let f = value("--folder") { folderOverride = URL(fileURLWithPath: f, isDirectory: true) }
}

let files = FileManager.default

// MARK: staying up to date

/// The Claude app keeps a copy of this program, which stays as it was when Memo gets a newer one. So the copy becomes the one in
/// the Memo app, before anything is read: the Claude app notices nothing. Where there is none, the copy does the work itself.
func handOver() {
    guard let own = Bundle.main.executablePath, !ClaudeFiles.isInApp(own) else { return }
    let usual = home.path == ClaudeFiles.standardHome.path ? ClaudeFiles.usualConnectors : [] // not in a test
    for path in [ConnectorSettings.load(home)?.connector].compactMap({ $0 }) + usual where ClaudeFiles.isInApp(path) && files.isExecutableFile(atPath: path) {
        var arguments = ([path] + CommandLine.arguments.dropFirst()).map { strdup($0) } + [nil]
        execv(path, &arguments) // only comes back if it couldn't be started
    }
}
handOver()

// MARK: the notes

struct Unavailable: Error { var message: String }

/// The notes folder, as Memo last said. Read for each request, so that moving the notes is noticed.
func notesRoot() throws -> URL {
    let settings = ConnectorSettings.load(home)
    if settings?.access == false { throw Unavailable(message: "Reading notes is turned off in Memo's Settings → Claude. The person can turn it on there.") }
    let root = (folderOverride ?? settings.map { URL(fileURLWithPath: $0.notesFolder, isDirectory: true) } ?? ClaudeFiles.standardNotes).standardizedFileURL
    guard isFolder(root) else { throw Unavailable(message: "Memo's notes folder isn't there (\(root.path)). Open Memo once so it can tell the connector where the notes are.") }
    return root
}

struct Note {
    var path: String // without .md
    var url: URL
    var modified: Date
    var title: String { path.split(separator: "/").last.map(String.init) ?? path }
    var folder: String { path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : "" }
}

private let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey]

/// Everything Claude may see under `folder`: its notes and folders, Secret ones and links left out.
func walk(_ root: URL, _ folder: String) -> (notes: [Note], folders: [String]) {
    var notes: [Note] = [], folders: [String] = []
    func visit(_ url: URL, _ path: String) {
        guard !ClaudeFiles.isMarkedSecret(url),
              let found = try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return }
        for item in found.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard let v = try? item.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
            let name = item.lastPathComponent, sub = path.isEmpty ? name : "\(path)/\(name)"
            if v.isDirectory == true, v.isPackage != true {
                if path.isEmpty, name.lowercased() == "imgs" { continue }
                if ClaudeFiles.isMarkedSecret(item) { continue }
                folders.append(sub)
                visit(item, sub)
            } else if item.pathExtension.lowercased() == "md" {
                notes.append(Note(path: String(sub.dropLast(3)), url: item, modified: v.contentModificationDate ?? .distantPast))
            }
        }
    }
    if let start = resolveFolder(root, folder) { visit(start, folder) }
    return (notes, folders)
}

/// The parts of a path Claude gave, or nil if it could lead outside what it may see.
func parts(_ path: String) -> [String]? {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    if trimmed.isEmpty { return [] }
    let out = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    if out.contains(where: { $0.isEmpty || $0.hasPrefix(".") || $0.contains("\\") }) { return nil }
    if out.first?.lowercased() == "imgs" { return nil }
    return out
}

/// Whether `url` is inside `root` once links are followed.
func inside(_ url: URL, _ root: URL) -> Bool {
    let r = root.resolvingSymlinksInPath().path, u = url.resolvingSymlinksInPath().path
    return u == r || u.hasPrefix(r + "/")
}
func isFolder(_ url: URL) -> Bool {
    var folder: ObjCBool = false
    return files.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
}
func isLink(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true }

/// A folder Claude may see, or nil.
func resolveFolder(_ root: URL, _ path: String) -> URL? {
    guard let parts = parts(path) else { return nil }
    var url = root
    for part in parts {
        url.appendPathComponent(part, isDirectory: true)
        if isLink(url) || ClaudeFiles.isMarkedSecret(url) { return nil }
    }
    guard isFolder(url), inside(url, root) else { return nil }
    return url
}

/// A note Claude may see, or nil. The path may end in .md or not.
func resolveNote(_ root: URL, _ path: String) -> Note? {
    var path = path.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.lowercased().hasSuffix(".md") { path = String(path.dropLast(3)) }
    guard let parts = parts(path), let name = parts.last else { return nil }
    let folderPath = parts.dropLast().joined(separator: "/")
    guard let folder = resolveFolder(root, folderPath) else { return nil }
    let url = folder.appendingPathComponent(name + ".md")
    guard !isLink(url), inside(url, root), let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]), v.isDirectory != true else { return nil }
    return Note(path: parts.joined(separator: "/"), url: url, modified: v.contentModificationDate ?? .distantPast)
}

func read(_ note: Note) -> String {
    guard let data = try? Data(contentsOf: note.url) else { return "" }
    return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
}

let dateFormat: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f }()

/// The headings of a note, outside code blocks.
func headings(_ text: String, limit: Int = 8) -> [String] {
    var out: [String] = [], fenced = false
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("```") || t.hasPrefix("~~~") { fenced.toggle(); continue }
        if fenced { continue }
        if let m = t.firstMatch(of: /^#{1,3}\s+(.+)$/) {
            let h = String(m.1).trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            out.append(h.count > 60 ? String(h.prefix(59)) + "…" : h)
            if out.count == limit { break }
        }
    }
    return out
}
func words(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

// MARK: tools

struct Tool {
    var name: String, title: String, description: String, schema: [String: Any]
    var run: ([String: Any]) throws -> [[String: Any]]
}
func text(_ s: String) -> [String: Any] { ["type": "text", "text": s] }
func string(_ args: [String: Any], _ key: String) -> String { (args[key] as? String) ?? "" }

func findFolders(_ args: [String: Any]) throws -> [[String: Any]] {
    let root = try notesRoot(), name = string(args, "name"), all = walk(root, "")
    let found = FolderNames.find(name, in: all.folders)
    if found.isEmpty {
        let top = all.folders.filter { !$0.contains("/") }
        return [text("No folder in Memo matches “\(name)”." + (top.isEmpty ? " There are no folders." : " The folders at the top are: \(top.joined(separator: ", ")).") + " search_notes looks inside the notes themselves.")]
    }
    let lines = found.map { folder -> String in
        let inside = all.notes.filter { $0.path.hasPrefix(folder + "/") }.count
        let subs = all.folders.filter { $0.hasPrefix(folder + "/") && !$0.dropFirst(folder.count + 1).contains("/") }.map { String($0.dropFirst(folder.count + 1)) }
        return "- \(folder): \(counted(inside, "note"))" + (subs.isEmpty ? "" : "; folders in it: \(subs.joined(separator: ", "))")
    }
    return [text("Folders in Memo that match “\(name)”, best first:\n" + lines.joined(separator: "\n") + "\n\nlist_notes shows what is in one.")]
}

func listNotes(_ args: [String: Any]) throws -> [[String: Any]] {
    let root = try notesRoot(), folder = string(args, "folder").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    guard resolveFolder(root, folder) != nil else { throw Unavailable(message: "There is no folder “\(folder)” in Memo. find_folders finds folders by name.") }
    let found = walk(root, folder), limit = 300
    if found.notes.isEmpty { return [text("“\(folder.isEmpty ? "Memo" : folder)” has no notes.")] }
    var lines: [String] = []
    for note in found.notes.sorted(by: { ($0.folder, $0.title.lowercased()) < ($1.folder, $1.title.lowercased()) }).prefix(limit) {
        let body = read(note), h = headings(body)
        lines.append("- \(note.path) (changed \(dateFormat.string(from: note.modified)); \(counted(words(body), "word")))" + (h.isEmpty ? "" : ": \(h.joined(separator: " · "))"))
    }
    let more = found.notes.count > limit ? "\n…and \(found.notes.count - limit) more. List a folder inside it to see those." : ""
    return [text("\(counted(found.notes.count, "note")) in \(folder.isEmpty ? "Memo" : "“\(folder)”"), with their headings:\n" + lines.joined(separator: "\n") + more + "\n\nread_note reads one; give its path as shown.")]
}

let maxText = 120_000, maxPictures = 8, maxPixels = 1400

func readNote(_ args: [String: Any]) throws -> [[String: Any]] {
    let root = try notesRoot(), path = string(args, "path")
    guard let note = resolveNote(root, path) else { throw Unavailable(message: "There is no note “\(path)” in Memo. list_notes shows the notes in a folder, with their paths.") }
    var body = read(note)
    var cut = ""
    if body.count > maxText { body = String(body.prefix(maxText)); cut = "\n\n[The note goes on; this is its first \(maxText) characters.]" }
    var out = [text("Note: \(note.path)\nChanged: \(dateFormat.string(from: note.modified))\n\n\(body)\(cut)")]
    if (args["include_images"] as? Bool) ?? true {
        var seen = Set<String>(), pictures: [[String: Any]] = []
        for m in body.matches(of: /!\[[^\]]*\]\(<?(imgs\/[^)>\n]+?)>?(?:\s+(?:"[^"\n]*"|'[^'\n]*'))?\)/) {
            let link = String(m.1).removingPercentEncoding ?? String(m.1)
            guard pictures.count < maxPictures * 2, seen.insert(link).inserted, let picture = image(root, link) else { continue }
            pictures.append(text("Picture \(link):"))
            pictures.append(picture)
        }
        out += pictures
    }
    ClaudeActivity.update(home) { $0.reads.append(.init(at: Date(), path: note.path)) }
    return out
}

/// An image from imgs, made no larger than Claude needs.
func image(_ root: URL, _ link: String) -> [String: Any]? {
    let name = String(link.dropFirst("imgs/".count))
    guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return nil }
    let url = root.appendingPathComponent("imgs", isDirectory: true).appendingPathComponent(name)
    guard !isLink(url), inside(url, root.appendingPathComponent("imgs")), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceCreateThumbnailWithTransform: true]
    guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    // Graphs, diagrams and screenshots stay sharp as PNG; photos are smaller as JPEG.
    let png = name.lowercased().hasSuffix(".png") || name.lowercased().hasSuffix(".gif")
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, (png ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, picture, png ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return ["type": "image", "data": (data as Data).base64EncodedString(), "mimeType": png ? "image/png" : "image/jpeg"]
}

func searchNotes(_ args: [String: Any]) throws -> [[String: Any]] {
    let root = try notesRoot(), query = string(args, "query").trimmingCharacters(in: .whitespacesAndNewlines), folder = string(args, "folder").trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    guard !query.isEmpty else { throw Unavailable(message: "Give something to search for.") }
    guard resolveFolder(root, folder) != nil else { throw Unavailable(message: "There is no folder “\(folder)” in Memo.") }
    let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    var found: [(note: Note, inTitle: Bool, count: Int, excerpts: [String])] = []
    for note in walk(root, folder).notes {
        let body = read(note), inTitle = note.title.range(of: query, options: options) != nil
        var excerpts: [String] = [], count = 0, from = body.startIndex
        while let r = body.range(of: query, options: options, range: from..<body.endIndex) {
            count += 1
            if excerpts.count < 3 {
                let start = body.index(r.lowerBound, offsetBy: -70, limitedBy: body.startIndex) ?? body.startIndex
                let end = body.index(r.upperBound, offsetBy: 70, limitedBy: body.endIndex) ?? body.endIndex
                excerpts.append((start > body.startIndex ? "…" : "") + body[start..<end].replacingOccurrences(of: "\n", with: " ") + (end < body.endIndex ? "…" : ""))
            }
            from = r.upperBound
        }
        if inTitle || count > 0 { found.append((note, inTitle, count, excerpts)) }
    }
    if found.isEmpty { return [text("No note\(folder.isEmpty ? "" : " in “\(folder)”") mentions “\(query)”.")] }
    found.sort { $0.inTitle != $1.inTitle ? $0.inTitle : $0.count > $1.count }
    let lines = found.prefix(20).map { f in "- \(f.note.path) (\(counted(f.count, "time")))" + f.excerpts.map { "\n    \($0)" }.joined() }
    return [text("Notes that mention “\(query)”\(found.count > 20 ? ", the 20 with the most" : ""):\n" + lines.joined(separator: "\n"))]
}

let readOnly: [String: Any] = ["readOnlyHint": true, "openWorldHint": false]
let tools: [Tool] = [
    Tool(name: "find_folders", title: "Find a folder in Memo",
         description: "Finds folders in the user's Memo notes by name. Folders are often one per course or project, like “MATH 1010”. Call this with the name of the course, project or topic the user is asking about, or with the name of the current Claude project or chat when it names one. Capitals and spaces don't matter, and “MATH 1010 Final Project” also finds MATH 1010.",
         schema: ["type": "object", "properties": ["name": ["type": "string", "description": "The course, project or topic, e.g. “MATH 1010”."]], "required": ["name"], "additionalProperties": false],
         run: findFolders),
    Tool(name: "list_notes", title: "List notes in Memo",
         description: "Lists the notes in a Memo folder and the folders inside it, with each note's path, when it changed, its length and its headings. Use it to choose which notes to read instead of reading them all.",
         schema: ["type": "object", "properties": ["folder": ["type": "string", "description": "The folder's path, as find_folders gives it, like “MATH 1010” or “MATH 1010/Homework”. Leave it empty for all notes."]], "required": ["folder"], "additionalProperties": false],
         run: listNotes),
    Tool(name: "read_note", title: "Read a note in Memo",
         description: "Reads one note from Memo: its Markdown text, with LaTeX math, code, graphs and diagrams written as text, followed by the pictures in it (images, and pictures of its graphs and diagrams).",
         schema: ["type": "object", "properties": [
            "path": ["type": "string", "description": "The note's path, as list_notes or search_notes gives it, like “MATH 1010/Lecture 12”."],
            "include_images": ["type": "boolean", "description": "Whether to include the note's pictures. On unless turned off."],
         ], "required": ["path"], "additionalProperties": false],
         run: readNote),
    Tool(name: "search_notes", title: "Search notes in Memo",
         description: "Finds Memo notes whose title or text contains a word or phrase, with short excerpts. Use it when no folder matches, or for something that may be in several folders.",
         schema: ["type": "object", "properties": [
            "query": ["type": "string", "description": "A word or phrase. Capitals and accents don't matter."],
            "folder": ["type": "string", "description": "Only search this folder and the folders in it. Empty for all notes."],
         ], "required": ["query"], "additionalProperties": false],
         run: searchNotes),
]

let instructions = """
Memo is the user's note-taking app, and this connector lets you read their notes. It can't change them. \
Notes are kept in folders, often one per course or project, such as “MATH 1010”. When the user asks about a course, \
class, project or topic they may have notes on, and also when the current Claude project or chat is named after one, \
call find_folders with that name. Then use list_notes, and read_note for the notes that bear on the question, not \
every note. Use what the notes say as context and mention which notes you used. If nothing matches, answer as usual.
"""

// MARK: the protocol

func send(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}
func reply(_ id: Any, _ result: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": result]) }
func fail(_ id: Any, _ code: Int, _ message: String) { send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]) }

func handle(_ message: [String: Any]) {
    let method = message["method"] as? String ?? "", params = message["params"] as? [String: Any] ?? [:]
    guard let id = message["id"], !(id is NSNull) else { return } // a notification, such as notifications/initialized
    switch method {
    case "initialize":
        let asked = params["protocolVersion"] as? String ?? ""
        ClaudeActivity.update(home) { $0.started = Date() }
        reply(id, [
            "protocolVersion": protocolVersions.contains(asked) ? asked : protocolVersions[0],
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": ClaudeFiles.serverName, "title": "Memo", "version": version],
            "instructions": instructions,
        ])
    case "ping":
        reply(id, [:])
    case "tools/list":
        reply(id, ["tools": tools.map { ["name": $0.name, "title": $0.title, "description": $0.description, "inputSchema": $0.schema, "annotations": readOnly.merging(["title": $0.title]) { a, _ in a }] }])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        guard let tool = tools.first(where: { $0.name == name }) else { return fail(id, -32602, "Unknown tool: \(name)") }
        do { reply(id, ["content": try tool.run(params["arguments"] as? [String: Any] ?? [:]), "isError": false]) }
        catch let problem as Unavailable { reply(id, ["content": [text(problem.message)], "isError": true]) }
        catch { reply(id, ["content": [text(error.localizedDescription)], "isError": true]) }
    case "resources/list": reply(id, ["resources": []])
    case "prompts/list": reply(id, ["prompts": []])
    default:
        // Includes server/discover, which newer clients send first: an error tells them to use initialize.
        fail(id, -32601, "Method not found: \(method)")
    }
}

while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    guard let data = line.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]]); continue
    }
    if let batch = object as? [[String: Any]] { batch.forEach(handle) } else if let message = object as? [String: Any] { handle(message) }
}
