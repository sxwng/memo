import AppKit

/// Files PDFs that were put in a folder from outside Memo, such as in Finder, in its subject's docs folder. It leaves alone
/// what was there before, what someone moved out of docs, and folders without notes, which may be kept for PDFs.
final class Filing {
    /// A PDF is only moved once it hasn't changed for this long, since it may still be being copied. The tests make it shorter.
    static var wait: TimeInterval = 2
    private unowned let workspace: Workspace
    private var library: Library { workspace.library }
    private var documents: Documents { workspace.documents }
    /// Each PDF's number on the disk, which stays the same when it is moved or renamed.
    private var numbers: [String: Int] = [:]
    private var sizes: [String: Int] = [:]
    private var looking = false

    init(_ workspace: Workspace) {
        self.workspace = workspace
        numbers = Dictionary(uniqueKeysWithValues: library.documents.compactMap { path in number(path).map { (path, $0) } })
        // The first time, everything there stays where it is.
        if documents.settled == nil, library.problem == nil { documents.settled = loose }
        look()
    }

    private func attributes(_ path: String) -> [FileAttributeKey: Any]? { try? FileManager.default.attributesOfItem(atPath: library.url(.document(path)).path) }
    private func number(_ path: String) -> Int? { attributes(path)?[.systemFileNumber] as? Int }
    /// The PDFs that aren't in a docs folder.
    private var loose: Set<String> { library.documents.filter { !Library.isDocumentFolder(Ref.document($0).parent) } }

    /// Something in the notes folder changed: looks for new PDFs a moment later, when they have arrived.
    func look() {
        guard documents.settled != nil, library.problem == nil else { return }
        // A PDF that was already in Memos and is now somewhere else was moved there on purpose. This is noted at once, even
        // while waiting for others, since its old place is soon forgotten.
        let known = Set(numbers.values)
        for path in library.documents where numbers[path] == nil {
            guard let number = number(path) else { continue }
            if known.contains(number), !Library.isDocumentFolder(Ref.document(path).parent) { documents.settled?.insert(path) }
            numbers[path] = number
        }
        guard !looking, !loose.subtracting(documents.settled ?? []).isEmpty || !numbers.keys.allSatisfy(library.documents.contains) else { return }
        looking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait) { [weak self] in self?.file() }
    }

    private func file() {
        looking = false
        guard library.problem == nil else { return }
        numbers = numbers.filter { library.documents.contains($0.key) }
        documents.settled?.formIntersection(library.documents)
        var ready: [Ref] = [], again = false
        for path in loose.subtracting(documents.settled ?? []).sorted() {
            let ref = Ref.document(path), size = attributes(path)?[.size] as? Int
            // Until there is a note beside it, the folder may be one for PDFs.
            guard hasNotes(ref.parent) else { continue }
            // Saved there from Memo itself, or made by code that may want to find it again.
            if PDFExport.isExport(library.url(ref)) || workspace.editors.values.contains(where: { Ref.note($0.path).parent == ref.parent && !$0.languages.isEmpty }) { documents.settled?.insert(path); continue }
            if let size, size > 0, sizes[path] == size { sizes[path] = nil; ready.append(ref) } else { sizes[path] = size ?? 0; again = true }
        }
        if !ready.isEmpty { workspace.fileDocuments(ready) }
        if again { look() }
    }
    private func hasNotes(_ folder: String) -> Bool {
        (folder.isEmpty ? library.items : library.item(.folder(folder))?.children ?? []).contains { $0.ref.kind == .note }
    }
}

extension Workspace {
    /// The PDFs right in a folder that could go to its docs folder.
    static func unfiled(in folder: Item) -> [Ref] {
        Library.isDocumentFolder(folder.ref.path) ? [] : folder.children.map(\.ref).filter { $0.kind == .document }
    }

    /// Moves PDFs to the docs folders of their subjects, and says so.
    func fileDocuments(_ refs: [Ref]) {
        var moves: [(from: Ref, to: Ref)] = [], rewritten: Library.Rewritten = [:]
        let before = library.fileIndex
        for ref in refs {
            let home = library.documentHome(for: ref.parent), name = library.freeName(ref.name, in: home, .document)
            // The same PDF is there already: this one is left to the person.
            if FileManager.default.contentsEqual(atPath: library.url(ref).path, andPath: library.url(.document(joinPath(home, ref.name))).path) { documents.settled?.insert(ref.path); continue }
            if let to = move(ref, to: .document(joinPath(home, name))) { moves.append((ref, to)) }
        }
        filesMoved()
        guard let first = moves.first else { return }
        followFiles(before, Dictionary(uniqueKeysWithValues: moves.map { ($0.from.file, $0.to.file) })) { rewritten = $0 }
        let place = Set(moves.map(\.to.parent)).count == 1 ? first.to.parent.replacingOccurrences(of: "/", with: " › ") : "their docs folders"
        notify(moves.count == 1 ? "“\(first.to.name)” was filed in \(place)." : "\(moves.count) PDFs were filed in \(place).", action: ("Undo", { [weak self] in
            guard let self else { return }
            let before = library.fileIndex
            var back: [String: String] = [:]
            for (from, to) in moves {
                documents.settled?.insert(from.path) // it stays there now
                if move(to, to: from) != nil { back[to.file] = from.file; rmdir(library.url(.folder(to.parent)).path) } // which only removes an empty folder
            }
            filesMoved()
            guard !rewritten.isEmpty || !library.outdatedLinks(before, back).isEmpty else { return }
            flushAll {
                if back.count == moves.count { self.restoreLinks(rewritten) }
                self.followFiles(before, back)
            }
        }))
    }
}
