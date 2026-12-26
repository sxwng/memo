import Foundation
import MemoShared

/// Keeps links working after someone moves or renames notes, images or PDFs outside Memo, such as in Finder. It
/// remembers where each file was, also while Memo isn't open, and knows it again by what a move doesn't change. What Memo
/// moves itself, Library.relocate and Workspace.followFiles take care of.
final class OutsideMoves {
    /// It only looks once this long has passed, so that files moved together are found together. The tests make it shorter.
    static var wait: TimeInterval = 2
    /// How long a file that is gone is remembered: a synced folder may lose it a while before it has it in the new place.
    private static let memory: TimeInterval = 30 * 86400

    /// Files are written from the top of Memos, "imgs/a.png" and "Bio/Cells.md", each with its mark.
    private struct Places: Codable, Equatable {
        struct Gone: Codable, Equatable { var mark: String, since: Date }
        var here: [String: String] = [:], gone: [String: Gone] = [:]
    }
    private unowned let workspace: Workspace
    private var library: Library { workspace.library }
    private var file: URL { library.dataFolder.appendingPathComponent("places.json") }
    /// nil until the first look ever, which only notes where everything is.
    private var places: Places?
    private let queue = DispatchQueue(label: "memo.places", qos: .utility)
    private var waiting = false, round = 0

    init(_ workspace: Workspace) {
        self.workspace = workspace
        places = try? JSONDecoder().decode(Places.self, from: Data(contentsOf: file))
        look()
    }

    /// A note's mark is when it was made, which stays when it is edited. An image's or PDF's is its size and when it last changed.
    private static func mark(created: Date) -> String { "n\(stamp(created))" }
    private static func mark(_ file: URL) -> String? {
        guard let v = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]), let size = v.fileSize, let changed = v.contentModificationDate else { return nil }
        return "\(size)-\(stamp(changed))"
    }
    private static func stamp(_ date: Date) -> Int { Int((date.timeIntervalSince1970 * 1000).rounded()) }

    /// Something in the notes folder changed.
    func look() {
        guard !waiting, library.problem == nil else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wait) { [weak self] in self?.read() }
    }

    private func read() {
        waiting = false
        guard library.problem == nil else { return }
        let files = Set(library.images + library.documents.map { Ref.document($0).file }), urls = files.map { ($0, library.root.appendingPathComponent($0)) }
        let notes = library.all.filter { $0.ref.kind == .note }.map { ($0.ref.file, Self.mark(created: $0.created)) }
        round += 1
        let id = round
        queue.async { [weak self] in
            let marks = urls.compactMap { path, url in Self.mark(url).map { (path, $0) } }
            DispatchQueue.main.async {
                guard let self, self.round == id else { return }
                // Something moved while the files were read.
                guard Set(self.library.images + self.library.documents.map { Ref.document($0).file }) == files, marks.count == files.count else { return self.look() }
                self.compare(Dictionary(notes + marks, uniquingKeysWith: { a, _ in a }))
            }
        }
    }

    private func compare(_ now: [String: String]) {
        guard let before = places else { return keep(Places(here: now)) }
        var gone = before.gone.filter { now[$0.key] == nil && $0.value.since.timeIntervalSinceNow > -Self.memory }
        for (path, mark) in before.here where now[path] == nil { gone[path] = .init(mark: mark, since: Date()) }
        let new = now.filter { before.here[$0.key] != $0.value && before.gone[$0.key]?.mark != $0.value }
        let moves = Self.pairs(gone.mapValues(\.mark), new)
        for from in moves.keys { gone[from] = nil }
        keep(Places(here: now, gone: gone))
        if !moves.isEmpty { workspace.followOutside(moves) }
    }

    /// Which file is where now, {from: to}. Of several with the same mark, only one that kept its name is sure to be the same.
    static func pairs(_ gone: [String: String], _ new: [String: String]) -> [String: String] {
        func name(_ path: String) -> String { (path as NSString).lastPathComponent.folded }
        let lost = Dictionary(grouping: gone.keys) { gone[$0]! }, found = Dictionary(grouping: new.keys) { new[$0]! }
        var out: [String: String] = [:]
        for (mark, from) in lost {
            guard let to = found[mark] else { continue }
            if from.count == 1, to.count == 1 { out[from[0]] = to[0]; continue }
            for path in from where from.filter({ name($0) == name(path) }).count == 1 {
                let same = to.filter { name($0) == name(path) }
                if same.count == 1 { out[path] = same[0] }
            }
        }
        return out
    }

    /// Memo moved something itself and has already changed the links.
    func moved(from old: Ref, to new: Ref) {
        guard var now = places else { return }
        let place = { (path: String) in path == old.file ? new.file : old.isFolder ? Library.moved(path, from: old, to: new) : path }
        now.here = Dictionary(now.here.map { (place($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        round += 1 // what is being read has the old places
        keep(now)
        look()
    }

    private func keep(_ fresh: Places) {
        guard fresh != places else { return }
        places = fresh
        try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
    }
}

extension Workspace {
    /// Has links follow what was moved outside Memo, {from: to}, and says so if any had to change.
    func followOutside(_ moves: [String: String]) {
        library.moveStars(moves)
        var notes: [String: String] = [:], files: [String: String] = [:]
        for (from, to) in moves {
            // What is open beside a note, and the links between notes and PDFs made by hand, follow too.
            if from.hasSuffix(".md") { notes[String(from.dropLast(3))] = String(to.dropLast(3)); documents.moved(from: .note(String(from.dropLast(3))), to: .note(String(to.dropLast(3)))) }
            else {
                files[from] = to
                if from.lowercased().hasSuffix(".pdf") { documents.moved(from: .document(String(from.dropLast(4))), to: .document(String(to.dropLast(4)))) }
            }
        }
        let arrived = Set(files.values)
        let before = FileIndex((library.images + library.documents.map { Ref.document($0).file }).filter { !arrived.contains($0) } + files.keys)
        guard !library.outdatedLinks(before, files, movedNotes: notes).isEmpty else { return }
        flushAll { [self] in
            let changes = library.outdatedLinks(before, files, movedNotes: notes)
            guard !changes.isEmpty else { return }
            library.writeLinks(changes)
            showRewritten(changes)
            notify("Files were moved outside Memo. The links to them in \(counted(changes.count, "note")) were updated.")
        }
    }
}
