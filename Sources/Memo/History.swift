import Foundation

/// One earlier version of a note. Its id is when it was saved, in milliseconds.
struct Version: Identifiable, Equatable {
    let id: Int64
    /// Set for versions the person saved or named, "" without a name. Those are never thinned out.
    var name: String?
    var date: Date { Date(timeIntervalSince1970: Double(id) / 1000) }
    var isKept: Bool { name != nil }
}

/// Earlier versions of every note, as whole copies in .memo/history. A folder there is named after its note's path:
/// "Bio/Week 1.md/" has a .md file for each version, and note.json.
final class History {
    /// What note.json holds.
    private struct About: Codable {
        /// When the note was created. A renamed file keeps this, so its versions can be found again.
        var created: Double?
        /// The names of kept versions, by id.
        var kept: [String: String] = [:]
        /// When Memo first noticed that the note is gone.
        var missing: Double?
    }
    private let root: URL
    private unowned let library: Library
    private let files = FileManager.default
    /// Versions of a note that is gone are kept this long, in case it comes back from the Trash.
    static let grace: TimeInterval = 30 * 24 * 3600

    init(library: Library) {
        self.library = library
        root = library.dataFolder.appendingPathComponent("history", isDirectory: true)
    }

    private func folder(_ ref: Ref) -> URL { root.appendingPathComponent(ref.isFolder ? ref.path : ref.path + ".md", isDirectory: true) }
    private func file(_ id: Int64, _ note: String) -> URL { folder(.note(note)).appendingPathComponent("\(id).md") }
    private func about(_ note: String) -> About? {
        (try? Data(contentsOf: folder(.note(note)).appendingPathComponent("note.json"))).flatMap { try? JSONDecoder().decode(About.self, from: $0) }
    }
    private func write(_ about: About, _ note: String) throws {
        try JSONEncoder().encode(about).write(to: folder(.note(note)).appendingPathComponent("note.json"), options: .atomic)
    }
    /// Every note that has versions, whether or not it still exists.
    private var all: [String] {
        (files.subpaths(atPath: root.path) ?? []).filter { $0.hasSuffix(".md/note.json") }.map { String($0.dropLast(".md/note.json".count)) }
    }

    // MARK: reading

    /// Newest first.
    func versions(of note: String) -> [Version] {
        adopt(note)
        return read(note)
    }
    private func read(_ note: String) -> [Version] {
        let kept = about(note)?.kept ?? [:]
        return ((try? files.contentsOfDirectory(atPath: folder(.note(note)).path)) ?? [])
            .compactMap { $0.hasSuffix(".md") ? Int64($0.dropLast(3)) : nil }.sorted(by: >)
            .map { Version(id: $0, name: kept[String($0)]) }
    }
    func text(_ version: Version, of note: String) throws -> String { String(decoding: try Data(contentsOf: file(version.id, note)), as: UTF8.self) }

    /// How much room all versions take.
    var size: Int {
        guard let found = files.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return found.reduce(0) { $0 + ((($1 as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]) })?.fileSize ?? 0) }
    }

    // MARK: saving

    /// Saves a version, unless the newest one already says the same. With a name ("" for none) it is kept for good.
    @discardableResult
    func save(_ text: String, of note: String, name: String? = nil, at date: Date = Date(), limit: Int) throws -> Version? {
        let before = versions(of: note)
        if let last = before.first, (try? self.text(last, of: note)) == text {
            if let name, last.name == nil || !name.isEmpty { try rename(last, of: note, to: name) }
            return read(note).first
        }
        if before.isEmpty, name == nil, text.allSatisfy(\.isWhitespace) { return nil } // a new note starts out empty
        let id = max(Int64(date.timeIntervalSince1970 * 1000), (before.first?.id ?? 0) + 1)
        try files.createDirectory(at: folder(.note(note)), withIntermediateDirectories: true)
        var about = about(note) ?? About(created: library.dates(note)?.created.timeIntervalSince1970)
        about.missing = nil
        if let name { about.kept[String(id)] = name }
        try write(about, note)
        try Data(text.utf8).write(to: file(id, note), options: .atomic)
        thin(note, limit)
        return Version(id: id, name: name)
    }
    /// Names a version, which also keeps it for good.
    func rename(_ version: Version, of note: String, to name: String) throws {
        var about = about(note) ?? About(created: library.dates(note)?.created.timeIntervalSince1970)
        about.kept[String(version.id)] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try write(about, note)
    }
    func delete(_ version: Version, of note: String) throws {
        try files.removeItem(at: file(version.id, note))
        guard var about = about(note), about.kept.removeValue(forKey: String(version.id)) != nil else { return }
        try write(about, note)
    }

    // MARK: thinning out

    /// Which versions to delete so that at most `limit` (0: any number) are left, besides the kept ones. Each time it is the one that
    /// adds least: close to its neighbors for its age. So recent versions stay close together and older ones end up
    /// further apart. The first and the newest always stay.
    static func surplus(_ versions: [Version], limit: Int, now: Date = Date()) -> [Version] {
        guard limit > 0 else { return [] }
        var left = versions.sorted { $0.id < $1.id }, out: [Version] = []
        var extra = left.filter { !$0.isKept }.count - max(limit, 2)
        let today = Double(now.timeIntervalSince1970 * 1000)
        while extra > 0 {
            var least = Double.infinity, pick: Int?
            for i in left.indices.dropFirst().dropLast() where !left[i].isKept {
                let worth = Double(left[i + 1].id - left[i - 1].id) / max(1000, today - Double(left[i].id))
                if worth < least { least = worth; pick = i }
            }
            guard let pick else { break }
            out.append(left.remove(at: pick))
            extra -= 1
        }
        return out
    }
    private func thin(_ note: String, _ limit: Int) { for version in Self.surplus(read(note), limit: limit) { try? delete(version, of: note) } }

    /// What a lower limit would delete.
    func surplus(limit: Int) -> (versions: Int, notes: Int) {
        let counts = all.map { Self.surplus(read($0), limit: limit).count }.filter { $0 > 0 }
        return (counts.reduce(0, +), counts.count)
    }
    func thin(limit: Int) { all.forEach { thin($0, limit) } }

    // MARK: following the notes

    /// A note or folder was moved or renamed in Memo.
    func moved(from old: Ref, to new: Ref) {
        guard old != new else { return }
        if old.path.folded != new.path.folded { setAside(new) }
        guard files.fileExists(atPath: folder(old).path) else { return }
        try? files.createDirectory(at: folder(new).deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try files.moveItem(at: folder(old), to: folder(new)) } catch { NSLog("Memo history: %@", String(describing: error)) }
    }
    /// A new note has nothing to do with an earlier one of the same name, whose versions may still be here.
    func setAside(_ ref: Ref) {
        guard files.fileExists(atPath: folder(ref).path) else { return }
        try? files.moveItem(at: folder(ref), to: folder(Ref(path: UUID().uuidString, isFolder: ref.isFolder)))
    }
    /// A note without versions may have been renamed outside Memo, or be back from the Trash under another name: then versions whose note is
    /// gone have its creation date. That is exact to a millionth of a second, so no other note has the same. Files that were
    /// unpacked or synced may have only whole seconds, which many can share, so those are left alone.
    private func adopt(_ note: String) {
        guard !files.fileExists(atPath: folder(.note(note)).path), let created = library.dates(note)?.created.timeIntervalSince1970,
              abs(created - created.rounded()) > 0.00001 else { return }
        for other in all where !library.exists(.note(other)) {
            if let was = about(other)?.created, abs(was - created) < 0.00001 { return moved(from: .note(other), to: .note(note)) }
        }
    }
    /// Deletes versions whose note has been gone for a month.
    func cleanUp(now: Date = Date()) {
        for note in all {
            guard var about = about(note) else { continue }
            if library.exists(.note(note)) {
                if about.missing != nil { about.missing = nil; try? write(about, note) }
            } else if let missing = about.missing {
                if now.timeIntervalSince1970 - missing > Self.grace { try? files.removeItem(at: folder(.note(note))) }
            } else { about.missing = now.timeIntervalSince1970; try? write(about, note) }
        }
    }
}
