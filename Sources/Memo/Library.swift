import AppKit
import CoreServices
import MemoShared
import PDFKit

/// One row of the sidebar's tree.
struct Item: Identifiable, Equatable {
    var ref: Ref
    var created: Date
    var modified: Date
    var children: [Item] = []
    var id: Ref { ref }
    var name: String { ref.name }
}

/// How the sidebar is sorted. Folders always come first.
struct Sorting: Equatable {
    enum Order: String, CaseIterable {
        case name, modified, created
        var label: String { switch self { case .name: "Name"; case .modified: "Last modified"; case .created: "Date created" } }
        func direction(reversed: Bool) -> String { self == .name ? (reversed ? "Z to A" : "A to Z") : reversed ? "oldest first" : "newest first" }
    }
    var order = Order.name
    /// Z to A, or oldest first.
    var reversed = false
    /// Whether A or the oldest is at the top, which is an arrow up, as in Finder.
    var goesUp: Bool { (order == .name) != reversed }

    /// `items` are sorted by name, as the library has them; that also decides between equal dates.
    func sort(_ items: [Item]) -> [Item] {
        let split = items.firstIndex { !$0.ref.isFolder } ?? items.count
        return [items[..<split], items[split...]].flatMap { group in
            guard order != .name else { return reversed ? group.reversed() : Array(group) }
            return group.enumerated().sorted { a, b in
                let (x, y) = order == .modified ? (a.element.modified, b.element.modified) : (a.element.created, b.element.created)
                return x == y ? a.offset < b.offset : (x > y) != reversed
            }.map(\.element)
        }
    }
}

/// The Memos folder: what is in it, and every change made to it. Notes are plain .md files; Memo's own data
/// (settings, folder colors, open tabs) is in the hidden .memo folder inside it.
final class Library: ObservableObject {
    static let imageFolder = "imgs"
    /// What everything people read calls that folder. Only the Welcome note gives its name, once, to say what it is.
    static let imageStorage = "Memo's image storage"
    let root: URL
    @Published private(set) var items: [Item] = [] { didSet { documents = Set(all.filter { $0.ref.kind == .document }.map(\.ref.path)) } }
    /// The PDFs in Memos, for the document viewer.
    private(set) var documents: Set<String> = []
    /// The images in Memos, as files are written: "imgs/bio_img1.png". The sidebar doesn't list them.
    @Published private(set) var images: [String] = []
    @Published private(set) var problem: String?
    /// Folder icon colors by folder path.
    @Published private(set) var colors: [String: String] = [:]
    /// Folders made Secret, which the Claude app can't see (see ClaudeLink). Folders inside them are Secret too.
    @Published private(set) var secrets: Set<String> = []
    /// What was archived: it stays where it is, with everything that belongs to it, and only the sidebar leaves it out.
    /// Written as files are, "Math/Lecture 1.md"; everything in an archived folder is archived too.
    @Published private(set) var archived: Set<String> = []
    /// What is starred, written the same way and in the order the sidebar lists it.
    @Published private(set) var starred: [String] = []
    var changed: (() -> Void)?

    private let files = FileManager.default
    /// How things are thrown away. The tests swap this out, to stay away from the real Trash.
    var discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    private(set) lazy var history = History(library: self)
    private var stream: FSEventStreamRef?
    private let scanQueue = DispatchQueue(label: "memo.scan")

    init(root: URL) {
        self.root = root.standardizedFileURL
        open()
    }
    deinit { stopWatching() }

    static var standardRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Memos", isDirectory: true)
    }
    var imagesFolder: URL { root.appendingPathComponent(Self.imageFolder, isDirectory: true) }
    var dataFolder: URL { root.appendingPathComponent(".memo", isDirectory: true) }

    func open() {
        do {
            try files.createDirectory(at: dataFolder, withIntermediateDirectories: true)
            try files.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
            _ = try files.contentsOfDirectory(atPath: root.path)
            problem = nil
        } catch {
            problem = "Memo can't open its folder, \(root.path(percentEncoded: false)).\n\(error.localizedDescription)\n\nIf macOS asked for access to your Documents folder and it was turned down, allow Memo in System Settings → Privacy & Security → Files & Folders."
            return
        }
        colors = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: colorsFile))) ?? [:]
        (items, images) = Self.list(root)
        secrets = findSecrets()
        starred = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: starredFile))) ?? []
        archived = ((try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: archiveFile))) ?? []).filter { files.fileExists(atPath: root.appendingPathComponent($0).path) }
        watch()
    }

    // MARK: reading

    func url(_ ref: Ref) -> URL {
        ref.path.isEmpty ? root : root.appendingPathComponent(ref.path + ref.kind.ending, isDirectory: ref.isFolder)
    }

    /// Everything in Memos: what the sidebar shows, and the images.
    private static func list(_ root: URL) -> ([Item], [String]) {
        var images: [String] = []
        let items = scan(root, path: "", &images)
        return (items, images.sorted())
    }
    /// The images in the imgs folder, whose folders the sidebar leaves out.
    private static func filedImages(_ folder: URL, _ name: String) -> [String] {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs]) else { return [] }
        return walk.compactMap { ($0 as? URL).flatMap { isImage($0) ? joinPath(name, $0.relativePath) : nil } }
    }
    private static func scan(_ folder: URL, path: String, _ images: inout [String]) -> [Item] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .creationDateKey, .contentModificationDateKey]
        guard let found = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return [] }
        var out: [Item] = []
        for url in found {
            guard let v = try? url.resourceValues(forKeys: keys) else { continue }
            let created = v.creationDate ?? .distantPast, modified = v.contentModificationDate ?? .distantPast
            let name = url.lastPathComponent
            if v.isDirectory == true, v.isPackage != true {
                if path.isEmpty, name.folded == imageFolder { images += filedImages(url, name); continue }
                let ref = Ref.folder(joinPath(path, name))
                let children = scan(url, path: ref.path, &images)
                // A folder counts as modified when anything inside it last was.
                out.append(Item(ref: ref, created: created, modified: children.map(\.modified).max() ?? modified, children: children))
            } else if url.pathExtension.lowercased() == "md" {
                out.append(Item(ref: .note(joinPath(path, String(name.dropLast(3)))), created: created, modified: modified))
            } else if url.pathExtension.lowercased() == "pdf", v.isDirectory != true {
                out.append(Item(ref: .document(joinPath(path, String(name.dropLast(4)))), created: created, modified: modified))
            } else if isImage(url), v.isDirectory != true {
                images.append(joinPath(path, name))
            }
        }
        return out.sorted {
            if $0.ref.isFolder != $1.ref.isFolder { return $0.ref.isFolder }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.ref.kind == .note && $1.ref.kind != .note : order == .orderedAscending // a note before the PDF of the same name
        }
    }

    func refresh() {
        let (fresh, pictures) = Self.list(root)
        if pictures != images { images = pictures }
        if fresh != items { items = fresh; changed?() }
        let secret = findSecrets()
        if secret != secrets { secrets = secret }
    }

    // MARK: Secret folders

    /// The marker is a file inside the folder, so it goes wherever the folder goes.
    private func findSecrets() -> Set<String> {
        Set(folders.filter { ClaudeFiles.isMarkedSecret(url(.folder($0))) })
    }
    func isSecret(_ path: String) -> Bool {
        secrets.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
    func setSecret(_ folder: String, _ on: Bool) {
        guard !folder.isEmpty else { return }
        let marker = ClaudeFiles.marker(in: url(.folder(folder)))
        if on { try? "This folder is Secret in Memo: the Claude app can't see it or anything in it. Deleting this file makes it Public.\n".write(to: marker, atomically: true, encoding: .utf8) }
        else { try? files.removeItem(at: marker) }
        secrets = findSecrets()
    }

    // MARK: the archive

    private var archiveFile: URL { dataFolder.appendingPathComponent("archive.json") }
    private func setArchived(_ now: Set<String>) {
        guard now != archived else { return }
        archived = now
        try? JSONEncoder().encode(now.sorted()).write(to: archiveFile, options: .atomic)
    }
    func archive(_ ref: Ref) { if !ref.path.isEmpty { setArchived(archived.union([ref.file])) } }
    func unarchive(_ ref: Ref) { setArchived(archived.subtracting([ref.file])) }
    /// What was archived that this is, or is in: the outermost folder, if there are several. nil if it isn't archived.
    func archivedRoot(of ref: Ref) -> Ref? {
        guard !archived.isEmpty else { return nil }
        var root = archived.contains(ref.file) ? ref : nil, folder = ref.parent
        while !folder.isEmpty { if archived.contains(folder) { root = .folder(folder) }; folder = Ref.folder(folder).parent }
        return root
    }
    /// Something new has this place now, which isn't what was archived there once.
    private func isNew(_ ref: Ref) { unarchive(ref); unstar(ref) }

    // MARK: stars

    private var starredFile: URL { dataFolder.appendingPathComponent("starred.json") }
    private func setStarred(_ now: [String]) {
        guard now != starred else { return }
        starred = now
        try? JSONEncoder().encode(now).write(to: starredFile, options: .atomic)
    }
    func isStarred(_ ref: Ref) -> Bool { starred.contains(ref.file) }
    /// Stars something, or moves it above another that is starred. Without one it comes last.
    func star(_ ref: Ref, before place: Ref? = nil) {
        guard !ref.path.isEmpty, ref != place else { return }
        var now = starred.filter { $0 != ref.file }
        now.insert(ref.file, at: place.flatMap { now.firstIndex(of: $0.file) } ?? now.count)
        setStarred(now)
    }
    func unstar(_ ref: Ref) { setStarred(starred.filter { $0 != ref.file }) }
    /// Stars follow what was moved outside Memo, {from: to}. Only files are known to have moved, so where a folder is now
    /// shows from what was in it.
    func moveStars(_ moves: [String: String]) {
        setStarred(starred.map { star in
            if let to = moves[star] { return to }
            guard !files.fileExists(atPath: root.appendingPathComponent(star).path) else { return star }
            for (from, to) in moves where from.hasPrefix(star + "/") {
                let rest = from.dropFirst(star.count)
                if to.hasSuffix(rest), to.count > rest.count, exists(.folder(String(to.dropLast(rest.count)))) { return String(to.dropLast(rest.count)) }
            }
            return star
        })
    }

    private func flat(_ items: [Item]) -> [Item] { items.flatMap { [$0] + flat($0.children) } }
    var all: [Item] { flat(items) }
    var notes: [String] { all.filter { $0.ref.kind == .note }.map(\.ref.path) }
    var folders: [String] { all.filter(\.ref.isFolder).map(\.ref.path) }
    func item(_ ref: Ref) -> Item? { all.first { $0.ref == ref } }
    func exists(_ ref: Ref) -> Bool { files.fileExists(atPath: url(ref).path) }

    func read(_ path: String) throws -> String {
        let data = try Data(contentsOf: url(.note(path)))
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
    }
    func dates(_ path: String) -> (created: Date, modified: Date)? {
        guard let a = try? files.attributesOfItem(atPath: url(.note(path)).path), let c = a[.creationDate] as? Date, let m = a[.modificationDate] as? Date else { return nil }
        return (c, m)
    }

    /// Differs after anything wrote to the file, even when its modified date was kept.
    static func stamp(_ url: URL) -> Date? { try? url.resourceValues(forKeys: [.attributeModificationDateKey]).attributeModificationDate }

    // MARK: changing

    /// Saving through a temporary file makes a new file each time, so the creation date is carried over by hand.
    func write(_ text: String, to path: String, keepModified: Bool = false) throws {
        let url = url(.note(path)), before = dates(path)
        try Data(text.utf8).write(to: url, options: .atomic)
        if let before {
            var attributes: [FileAttributeKey: Any] = [.creationDate: before.created]
            if keepModified { attributes[.modificationDate] = before.modified }
            try? files.setAttributes(attributes, ofItemAtPath: url.path)
        }
    }

    /// The name cleaned up, or an explanation of why it can't be used.
    private func checked(_ name: String, in folder: String, _ kind: Ref.Kind) throws -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind != .folder, name.lowercased().hasSuffix(kind.ending) { name = String(name.dropLast(kind.ending.count)).trimmingCharacters(in: .whitespaces) } // Memo adds it
        guard !name.isEmpty else { throw MemoError("Please type a name.") }
        guard !name.contains("/"), !name.contains(":") else { throw MemoError("Names can't contain / or : because macOS uses them in file paths.") }
        guard !name.hasPrefix(".") else { throw MemoError("Names can't start with a period, because macOS hides those files.") }
        guard name.utf8.count <= 240 else { throw MemoError("That name is too long.") }
        if folder.isEmpty, kind == .folder, name.folded == Self.imageFolder { throw MemoError("\(Self.imageStorage) already uses that name. Please pick another one.") }
        return name
    }
    private func requireFree(_ ref: Ref, except old: Ref? = nil) throws {
        if let old, old.path.folded == ref.path.folded { return } // only capitals changed
        if exists(ref) { throw MemoError("There is already a \(ref.kind.word) called “\(ref.name)” in \(ref.parent.isEmpty ? "Memos" : "“\(Ref.folder(ref.parent).name)”").\(archivedRoot(of: ref) == nil ? "" : " It is archived.")") }
    }

    func freeName(_ base: String, in folder: String, _ kind: Ref.Kind) -> String {
        var name = base, n = 2
        while exists(Ref(path: joinPath(folder, name), kind: kind)) { name = "\(base) \(n)"; n += 1 }
        return name
    }

    func createNote(in folder: String, name: String = "Untitled", text: String = "") throws -> Ref {
        let ref = Ref.note(joinPath(folder, freeName(name, in: folder, .note)))
        try Data(text.utf8).write(to: url(ref), options: .withoutOverwriting)
        history.setAside(ref)
        isNew(ref)
        refresh()
        return ref
    }
    func createFolder(in folder: String, name: String = "New Folder") throws -> Ref {
        let ref = Ref.folder(joinPath(folder, freeName(name, in: folder, .folder)))
        try files.createDirectory(at: url(ref), withIntermediateDirectories: false)
        isNew(ref)
        refresh()
        return ref
    }

    func rename(_ ref: Ref, to name: String) throws -> Ref {
        let name = try checked(name, in: ref.parent, ref.kind)
        return try relocate(ref, to: Ref(path: joinPath(ref.parent, name), kind: ref.kind))
    }
    func move(_ ref: Ref, into folder: String) throws -> Ref {
        if ref.isFolder, folder == ref.path || folder.hasPrefix(ref.path + "/") { throw MemoError("A folder can't be moved into itself.") }
        _ = try checked(ref.name, in: folder, ref.kind)
        return try relocate(ref, to: Ref(path: joinPath(folder, ref.name), kind: ref.kind))
    }

    // MARK: PDFs

    /// Each subject keeps its PDFs together in a folder of this name, as images are kept in imgs: Math/docs.
    static let documentFolder = "docs"
    static func isDocumentFolder(_ path: String) -> Bool { Ref.folder(path).name.folded == documentFolder && !path.isEmpty }
    /// The folder whose PDFs are in `folder`: Math, for Math/docs. Any other folder is its own.
    static func subject(of folder: String) -> String { isDocumentFolder(folder) ? Ref.folder(folder).parent : folder }
    /// Folders that only divide a subject, besides those with a number such as Week 3.
    private static let divisions: Set<String> = ["notes", "lectures", "lecture notes", "classes", "homework", "homeworks", "hw", "assignments", "problem sets", "psets", "readings", "reading notes", "labs", "discussion", "discussions", "recitations", "sections", "exams", "review", "study guides"]

    /// Where a PDF for `folder` goes: the nearest docs folder there is, in it or around it, or a new one in its subject,
    /// which is Math for Math/Week 3.
    func documentHome(for folder: String) -> String {
        let folder = Self.subject(of: folder), have = Dictionary(folders.filter(Self.isDocumentFolder).map { (Self.subject(of: $0), $0) }, uniquingKeysWith: { a, _ in a })
        var around = folder
        while !around.isEmpty { if let home = have[around] { return home }; around = Ref.folder(around).parent }
        var subject = folder
        while subject.contains("/"), Self.divisions.contains(Ref.folder(subject).name.folded) || !SeriesNumbers(Ref.folder(subject).name).isEmpty { subject = Ref.folder(subject).parent }
        return have[subject] ?? joinPath(subject, Self.documentFolder)
    }

    /// Copies a PDF into a folder, unless the same one is already there.
    func addDocument(_ source: URL, in folder: String) throws -> Ref {
        guard source.pathExtension.lowercased() == "pdf", PDFDocument(url: source) != nil else { throw MemoError("“\(source.lastPathComponent)” isn't a PDF that can be opened.") }
        let name = try checked(source.lastPathComponent, in: folder, .document), wanted = Ref.document(joinPath(folder, name))
        if exists(wanted), files.contentsEqual(atPath: source.path, andPath: url(wanted).path) { return wanted }
        let ref = Ref.document(joinPath(folder, freeName(name, in: folder, .document)))
        try files.createDirectory(at: url(.folder(folder)), withIntermediateDirectories: true)
        try files.copyItem(at: source, to: url(ref))
        isNew(ref)
        refresh()
        return ref
    }
    /// Moves a PDF, making the folder it goes to if there is none. Links to it are for the caller, who may move several.
    func file(_ ref: Ref, to place: Ref) throws -> Ref {
        try files.createDirectory(at: url(.folder(place.parent)), withIntermediateDirectories: true)
        return try relocate(ref, to: place, relinking: false)
    }
    /// Puts another PDF in the place of one, such as a newer version of the same slides. The old one goes to the Trash.
    func replaceDocument(_ path: String, with source: URL) throws {
        guard PDFDocument(url: source) != nil else { throw MemoError("“\(source.lastPathComponent)” isn't a PDF that can be opened.") }
        let place = url(.document(path)), fresh = place.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        guard source.standardizedFileURL.path != place.standardizedFileURL.path else { return }
        try files.copyItem(at: source, to: fresh)
        do { try discard(place); try files.moveItem(at: fresh, to: place) } catch { try? files.removeItem(at: fresh); throw error }
        refresh()
    }

    /// What `ref` is after `old` became `new`.
    static func moved(_ ref: Ref, from old: Ref, to new: Ref) -> Ref {
        ref == old ? new : old.isFolder && ref.path.hasPrefix(old.path + "/") ? Ref(path: moved(ref.path, from: old, to: new), kind: ref.kind) : ref
    }
    /// Where `path` is after `old` became `new`.
    static func moved(_ path: String, from old: Ref, to new: Ref) -> String {
        if path == old.path { return new.path }
        if old.isFolder, path.hasPrefix(old.path + "/") { return new.path + path.dropFirst(old.path.count) }
        return path
    }

    private func relocate(_ old: Ref, to new: Ref, relinking: Bool = true) throws -> Ref {
        if old == new { return old }
        try requireFree(new, except: old)
        let before = notes, filesBefore = images + documents.map { Ref.document($0).file }
        try files.moveItem(at: url(old), to: url(new))
        let follow = { (file: String) in file == old.file ? new.file : old.isFolder && file.hasPrefix(old.path + "/") ? new.path + file.dropFirst(old.path.count) : file }
        setArchived(Set(archived.map(follow)))
        setStarred(starred.map(follow))
        if old.kind == .document {
            if relinking { relink(before, filesBefore, old: old, new: new) }
            refresh()
            return new
        }
        history.moved(from: old, to: new)
        if old.isFolder {
            colors = Dictionary(colors.map { (Self.moved($0.key, from: old, to: new), $0.value) }, uniquingKeysWith: { a, _ in a })
            saveColors()
        }
        relink(before, filesBefore, old: old, new: new)
        refresh()
        return new
    }

    /// Keeps links working after a move: each note's links to notes, images and PDFs are rewritten where they would lead elsewhere.
    private func relink(_ before: [String], _ filesBefore: [String], old: Ref, new: Ref) {
        let place = { (path: String) -> String in
            // A note "A" and a folder "A" are different things; only the one that moved changes.
            old.kind == .document || !old.isFolder && path != old.path ? path : Self.moved(path, from: old, to: new)
        }
        let oldIndex = NoteIndex(before), newIndex = NoteIndex(before.map(place))
        let placeOfFile = { (path: String) in old.isFolder ? Self.moved(path, from: old, to: new) : old.kind == .document && path.folded == old.file.folded ? new.file : path }
        let filesNow = filesBefore.map(placeOfFile), linked = Relinker.Files(old: FileIndex(filesBefore), new: FileIndex(filesNow), notes: oldIndex, moved: placeOfFile)
        let answers = Relinker.Answers()
        for path in before {
            let now = place(path)
            guard let text = try? read(now) else { continue }
            let from = Ref.note(path).parent, to = Ref.note(now).parent
            let noted = Relinker.update(text, oldFolder: from, newFolder: to, old: oldIndex, new: newIndex, answers: answers, moved: place)
            let filed = from == to && filesNow == filesBefore ? nil : linked.update(noted ?? text, oldFolder: from, newFolder: to)
            if let fixed = filed ?? noted { try? write(fixed, to: now, keepModified: true) }
        }
    }

    // MARK: files that notes link to

    /// The images and PDFs there are now, to find what a link means.
    var fileIndex: FileIndex { if let known = knownFiles, known.images == images, known.documents == documents { return known.index }
        let index = FileIndex(images + documents.map { Ref.document($0).file })
        knownFiles = (images, documents, index)
        return index
    }
    private var knownFiles: (images: [String], documents: Set<String>, index: FileIndex)?

    /// What a note said before and says after its links were rewritten.
    typealias Rewritten = [String: (before: String, after: String)]
    /// The notes whose links have to change after files moved, {from: to}. Nothing is written yet. `movedNotes` are those
    /// that moved too, written like "Bio/Cells".
    func outdatedLinks(_ before: FileIndex, _ moves: [String: String], movedNotes: [String: String] = [:]) -> Rewritten {
        let notes = notes, cameFrom = Dictionary(movedNotes.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        let newIndex = NoteIndex(notes), oldIndex = movedNotes.isEmpty ? newIndex : NoteIndex(notes.map { cameFrom[$0] ?? $0 })
        let linked = Relinker.Files(old: before, new: fileIndex, notes: oldIndex, moved: { moves[$0] ?? $0 }), answers = Relinker.Answers()
        var out: Rewritten = [:]
        for path in notes {
            let to = Ref.note(path).parent, from = cameFrom[path].map { Ref.note($0).parent } ?? to
            guard let text = try? read(path) else { continue }
            let noted = movedNotes.isEmpty ? nil : Relinker.update(text, oldFolder: from, newFolder: to, old: oldIndex, new: newIndex, answers: answers, moved: { movedNotes[$0] ?? $0 })
            guard let fixed = linked.update(noted ?? text, oldFolder: from, newFolder: to) ?? noted else { continue }
            out[path] = (text, fixed)
        }
        return out
    }
    /// Updating links isn't an edit by the person, so the notes keep their dates.
    func writeLinks(_ changes: Rewritten) { for (path, text) in changes { try? write(text.after, to: path, keepModified: true) } }
    /// A file's path in Memos, or nil if it is somewhere else.
    func path(of file: URL) -> String? {
        let path = file.standardizedFileURL.path, top = root.path + "/"
        return path.hasPrefix(top) ? String(path.dropFirst(top.count)) : nil
    }

    /// The images in a folder and the folders inside it that aren't in imgs, such as those that came with notes from another app.
    /// Of everything ("" is all of Memos), what is archived stays where it is.
    func looseImages(in folder: String = "") -> [String] {
        images.filter { path in
            guard !path.folded.hasPrefix(Self.imageFolder + "/") else { return false }
            return folder.isEmpty ? archivedRoot(of: .folder((path as NSString).deletingLastPathComponent)) == nil : path.hasPrefix(folder + "/")
        }
    }
    /// Images that were moved to imgs, {from: to}, and the folders that went because nothing was left in them.
    struct FiledImages { var moves: [String: String] = [:], emptied: [String] = [] }

    /// Moves images to imgs under the names they have, with a number where a name is taken. All of them or, if one can't be, none.
    func fileImages(_ paths: [String]) throws -> FiledImages {
        try files.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        var done = FiledImages()
        do {
            for path in paths {
                let name = freeImageName((path as NSString).lastPathComponent)
                try files.moveItem(at: root.appendingPathComponent(path), to: imagesFolder.appendingPathComponent(name))
                done.moves[path] = joinPath(Self.imageFolder, name)
            }
        } catch {
            for (from, to) in done.moves { try? files.moveItem(at: root.appendingPathComponent(to), to: root.appendingPathComponent(from)) }
            refresh()
            throw MemoError("The images couldn't be moved, so they stay where they are. \(error.localizedDescription)")
        }
        for folder in Set(paths.map { ($0 as NSString).deletingLastPathComponent }).sorted() where !folder.isEmpty {
            // Anything else in it, also what is hidden, keeps a folder. .DS_Store is only how Finder shows it.
            let url = url(.folder(folder))
            guard let left = try? files.contentsOfDirectory(atPath: url.path), left.allSatisfy({ $0 == ".DS_Store" }) else { continue }
            if !left.isEmpty { try? files.removeItem(at: url.appendingPathComponent(".DS_Store")) }
            if rmdir(url.path) == 0 { done.emptied.append(folder) }
        }
        refresh()
        return done
    }
    /// Puts images back where they were. One whose place was taken meanwhile stays in imgs. Returns what moved, {from: to}.
    func unfileImages(_ filed: FiledImages) -> [String: String] {
        for folder in filed.emptied { try? files.createDirectory(at: url(.folder(folder)), withIntermediateDirectories: true) }
        var back: [String: String] = [:]
        for (from, to) in filed.moves where (try? files.moveItem(at: root.appendingPathComponent(to), to: root.appendingPathComponent(from))) != nil { back[to] = from }
        refresh()
        return back
    }
    /// Never a name like those of the pictures Memo draws of graphs and diagrams, because it deletes those by itself.
    private func freeImageName(_ name: String) -> String {
        let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
        var free = name, n = 2
        while Self.isPictureName(free) || files.fileExists(atPath: imagesFolder.appendingPathComponent(free).path) { free = "\(base) \(n).\(type)"; n += 1 }
        return free
    }

    func trash(_ ref: Ref) throws {
        try discard(url(ref))
        let stays = { (file: String) in file != ref.file && !(ref.isFolder && file.hasPrefix(ref.path + "/")) }
        setArchived(archived.filter(stays))
        setStarred(starred.filter(stays))
        if ref.isFolder { colors = colors.filter { $0.key != ref.path && !$0.key.hasPrefix(ref.path + "/") }; saveColors() }
        refresh()
    }

    private var colorsFile: URL { dataFolder.appendingPathComponent("folder-colors.json") }
    private func saveColors() { try? JSONEncoder().encode(colors).write(to: colorsFile, options: .atomic) }
    func setColor(_ hex: String?, for folder: String) { colors[folder] = hex; saveColors() }

    // MARK: images

    /// What a note's images are called before their number: its folders and title. "Bio/Week 1" → "bio_week_1"
    static func imageName(for note: String) -> String {
        let name = note.lowercased().replacing(/[^\p{L}\p{N}]+/, with: "_").trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        // Too long for a file name: keep the end, which has the title.
        return name.isEmpty ? "note" : String(name.suffix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg", "avif"]
    static func isImage(_ url: URL) -> Bool { imageTypes.contains(url.pathExtension.lowercased()) }

    /// The next image file for a note. Images keep their names when notes are moved or renamed, so another note may
    /// already have used this name: a number is taken while its file exists or any note still links to it.
    /// `kind` is img, or graph or diagram for the pictures Memo draws of those.
    private func nextImage(for note: String, type: String, kind: String = "img") throws -> URL {
        let folder = imagesFolder
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Self.imageName(for: note), prefix = (name + "_" + kind).folded
        func number(_ file: Substring) -> Int? { file.hasPrefix(prefix) ? Int(file.dropFirst(prefix.count).prefix { $0 != "." }) : nil }
        var last = try files.contentsOfDirectory(atPath: folder.path).compactMap { number($0.folded[...]) }.max() ?? 0
        for path in notes {
            guard let text = try? read(path).folded, text.contains(prefix) else { continue }
            for part in text.split(separator: "\(Self.imageFolder)/").dropFirst() { last = max(last, number(part) ?? 0) }
        }
        return folder.appendingPathComponent("\(name)_\(kind)\(last + 1).\(type.lowercased())")
    }
    /// Markdown ends an address at a space or parenthesis, so those are written as %20 and so on.
    func link(_ image: URL) -> String { "![](\(address(image)))" }
    func address(_ image: URL) -> String {
        let name = [("%", "%25"), (" ", "%20"), ("(", "%28"), (")", "%29")].reduce(image.lastPathComponent) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        return "\(Self.imageFolder)/\(name)"
    }

    func addImage(_ data: Data, type: String, note: String) throws -> String { link(try fileImage(data, type: type, note: note)) }
    /// The same, giving the file.
    func fileImage(_ data: Data, type: String, note: String) throws -> URL {
        let url = try nextImage(for: note, type: type)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }
    /// Files an image: moved there when it was dragged in, copied when it was pasted. One already in imgs is only linked.
    func addImage(_ source: URL, note: String, move: Bool) throws -> String { link(try fileImage(source, note: note, move: move)) }
    /// The same, giving the file.
    func fileImage(_ source: URL, note: String, move: Bool) throws -> URL {
        if source.standardizedFileURL.deletingLastPathComponent().path == imagesFolder.standardizedFileURL.path { return source }
        let url = try nextImage(for: note, type: source.pathExtension)
        if move { try files.moveItem(at: source, to: url) } else { try files.copyItem(at: source, to: url) }
        return url
    }

    // MARK: pictures of graphs and diagrams

    /// Under each graph and diagram, a note links to a picture of it, for other apps and devices. Which version of
    /// the block each picture shows is kept here, by file name, so it is drawn again only when the block changed.
    private var picturesFile: URL { dataFolder.appendingPathComponent("pictures.json") }
    static let pictureKinds: Set<String> = ["graph", "diagram"]
    static func isPictureName(_ name: String) -> Bool {
        name.wholeMatch(of: /[^\/()\s]+_(graph|diagram)[0-9]+\.png/) != nil
    }
    private var allPictures: [String: String] { (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: picturesFile))) ?? [:] }
    /// What each picture on file shows, {file name: fingerprint}, leaving out any whose file is gone.
    var pictures: [String: String] {
        allPictures.filter { files.fileExists(atPath: imagesFolder.appendingPathComponent($0.key).path) }
    }
    private func setPicture(_ name: String, _ hash: String?) {
        var all = allPictures
        all[name] = hash
        try? JSONEncoder().encode(all).write(to: picturesFile, options: .atomic)
    }
    /// Files the picture of a graph or diagram: under `name`, or under a new name for `note`. Returns the name.
    @discardableResult
    func savePicture(_ data: Data, kind: String, name: String?, hash: String, note: String) throws -> String {
        guard Self.pictureKinds.contains(kind), let image = NSBitmapImageRep(data: data), image.pixelsWide > 0 else { throw MemoError("That isn't a picture.") }
        let url: URL
        if let name, Self.isPictureName(name) {
            try files.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
            url = imagesFolder.appendingPathComponent(name)
            // The same picture again changes nothing, so nothing is synced again either.
            if (try? Data(contentsOf: url)) == data { setPicture(name, hash); return name }
            try data.write(to: url, options: .atomic)
        } else {
            url = try nextImage(for: note, type: "png", kind: kind)
            try data.write(to: url, options: .withoutOverwriting)
        }
        setPicture(url.lastPathComponent, hash)
        return url.lastPathComponent
    }
    /// A picture `note` no longer uses. Only Memo's own graph and diagram pictures are ever deleted this way, and only
    /// when no other note links to them.
    func dropPicture(_ name: String, from note: String) {
        guard Self.isPictureName(name) else { return }
        let url = imagesFolder.appendingPathComponent(name)
        let link = "\(Self.imageFolder)/\(name)".folded
        if notes.contains(where: { $0 != note && (try? read($0).folded.contains(link)) == true }) { return }
        try? files.removeItem(at: url)
        setPicture(name, nil)
    }

    // MARK: noticing changes made outside Memo

    private func watch() {
        stopWatching()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let library = Unmanaged<Library>.fromOpaque(info).takeUnretainedValue()
            library.scanQueue.async { [weak library] in
                guard let root = library?.root else { return }
                let (fresh, images) = Library.list(root)
                DispatchQueue.main.async {
                    guard let library else { return }
                    if fresh != library.items || images != library.images { library.refresh() }
                    library.changed?()
                }
            }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }
    private func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
        self.stream = nil
    }
}
