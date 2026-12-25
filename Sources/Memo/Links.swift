import Foundation

/// Finds the note a link's text means. Mirrors findNote and findPlace in web/src/links.js; keep the two in step.
struct NoteIndex {
    private var byPath: [String: String] = [:]
    private var byName: [String: [String]] = [:]

    init(_ notes: [String]) {
        for note in notes {
            byPath[note.folded] = note
            byName[Ref.note(note).name.folded, default: []].append(note)
        }
    }

    func find(_ target: String, from folder: String) -> String? {
        var t = target.trimmingCharacters(in: .whitespaces)
        if t.lowercased().hasSuffix(".md") { t = String(t.dropLast(3)) }
        for top in ["/Memos/", "Memos/"] where t.hasPrefix(top) { t = String(t.dropFirst(top.count)); break }
        guard !t.isEmpty else { return nil }
        for base in t.hasPrefix("/") ? [""] : [folder.isEmpty ? "" : folder + "/", ""] {
            if let path = Self.clean(base + t), let hit = byPath[path.folded] { return hit }
        }
        guard let tail = Self.clean(t)?.folded, let last = tail.split(separator: "/").last else { return nil }
        let hits = (byName[String(last)] ?? []).filter { $0.folded == tail || $0.folded.hasSuffix("/" + tail) }
        return hits.count == 1 ? hits[0] : nil
    }

    /// [[Note|words]], as Obsidian writes a link with words of its own: the note's part, and what follows it from the | on.
    /// nil if it has none, or if a note is really called that. In a table the | is written \|. Mirrors splitLabel in links.js.
    func labelled(_ text: String, from folder: String) -> (target: String, rest: String)? {
        guard let bar = text.firstIndex(of: "|"), bar > text.startIndex, find(text, from: folder) == nil else { return nil }
        let words = text[text.index(after: bar)...], escaped = text[text.index(before: bar)] == "\\"
        guard !words.allSatisfy(\.isWhitespace) else { return nil }
        let end = escaped ? text.index(before: bar) : bar
        return (String(text[..<end]), String(text[end...]))
    }

    /// Looks for a note, or for Note#Heading. Names may have a # too, so the longest name that is a note's wins.
    func place(_ target: String, from folder: String) -> (note: String, heading: String?)? {
        let target = target.trimmingCharacters(in: .whitespaces)
        if let note = find(target, from: folder) { return (note, nil) }
        var end = target.endIndex
        while let at = target[..<end].lastIndex(of: "#"), at > target.startIndex {
            end = at
            let heading = target[target.index(after: at)...]
            if heading.first?.isWhitespace != false || target[target.index(before: at)].isWhitespace { continue }
            if let note = find(String(target[..<at]), from: folder) { return (note, String(heading)) }
        }
        return nil
    }

    /// A path without its . and .. parts, or nil if it leads out of the notes folder.
    static func clean(_ path: String) -> String? {
        var out: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { if out.isEmpty { return nil }; out.removeLast() } else { out.append(part) }
        }
        return out.joined(separator: "/")
    }
}

/// Finds the image or PDF a link means. Memo writes images from the top of the notes folder, as imgs/name.png. Notes from
/// other apps may also write a path from the note's own folder, or just a name, which has to be the only one there is.
struct FileIndex {
    private var byPath: [String: String] = [:]
    private var byName: [String: [String]] = [:]

    init(_ files: [String]) {
        for file in files {
            byPath[file.folded] = file
            byName[Self.name(file).folded, default: []].append(file)
        }
    }
    private static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
    func has(_ path: String) -> Bool { byPath[path.folded] != nil }

    /// `exactly` leaves out finding it by its name alone.
    func find(_ target: String, from folder: String, exactly: Bool = false) -> String? {
        let t = target.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let beside = t.hasPrefix("./") || t.hasPrefix("../")
        for base in t.hasPrefix("/") ? [""] : beside ? [folder] : ["", folder] {
            if let path = NoteIndex.clean(joinPath(base, t)), let hit = byPath[path.folded] { return hit }
        }
        guard !beside, !exactly, let tail = NoteIndex.clean(t)?.folded, !tail.isEmpty else { return nil }
        let hits = (byName[Self.name(tail)] ?? []).filter { $0.folded == tail || $0.folded.hasSuffix("/" + tail) }
        return hits.count == 1 ? hits[0] : nil
    }
}

enum Relinker {
    /// Changes the lines of a note, but nothing in its code: `change` gets each piece of a line between `code`.
    private static func eachPiece(_ text: String, _ change: (String) -> String) -> String {
        var fence: String?
        return text.components(separatedBy: "\n").map { line -> String in
            if line.utf8.contains(where: { $0 == 96 || $0 == 126 }), let m = line.firstMatch(of: /^\s*(`{3,}|~{3,})/) { // ` or ~
                let mark = String(m.1)
                if fence == nil { fence = mark } else if mark.hasPrefix(fence!) { fence = nil }
                return line
            }
            guard fence == nil, line.utf8.contains(UInt8(ascii: "[")) else { return line }
            // Split on `code` so brackets inside it stay as they are.
            var parts = line.components(separatedBy: "`")
            for i in parts.indices where i % 2 == 0 || i == parts.count - 1 { parts[i] = change(parts[i]) }
            return parts.joined(separator: "`")
        }.joined(separator: "\n")
    }

    /// Made once, since every line of every note goes through them.
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static let link = pattern(#"(!?)\[([^\[\]\n]*)\](?:\(([^()\n]+)\))?"#)
    private static let double = pattern(#"\[\[([^\[\]|\n]+?)((?:\\?\|[^\[\]\n]*)?)\]\]"#)
    private static let address = pattern(#"\]\((<[^<>\n]*>|(?:[^()\s]|\([^()\s]*\))+)((?:\s+(?:"[^"\n]*"|'[^'\n]*'))?)\)"#)
    /// Replaces what a pattern finds, except where `change` gives nil. It gets the parts in parentheses, nil for one that isn't there.
    private static func replace(_ pattern: NSRegularExpression, in text: String, _ change: (_ parts: [String?], _ range: NSRange, _ text: NSString) -> String?) -> String {
        let source = text as NSString, found = pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !found.isEmpty else { return text }
        var out = "", at = 0, changed = false
        for m in found {
            let parts = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : source.substring(with: m.range(at: $0)) }
            guard let new = change(parts, m.range, source) else { continue }
            out += source.substring(with: NSRange(location: at, length: m.range.location - at)) + new
            at = NSMaxRange(m.range)
            changed = true
        }
        return changed ? out + source.substring(from: at) : text
    }

    /// Rewrites the links to images and PDFs in notes after files or notes moved, but only those that would no longer lead to
    /// the same file. A link that was a path stays one, since not every app finds files by name; only [[name]] may be just a
    /// name. Links from other apps stay written as that app writes them.
    final class Files {
        private let old: FileIndex, new: FileIndex, notes: NoteIndex, moved: (String) -> String
        /// `notes` are those from before, whose names come first, and `moved` gives a file's path now.
        init(old: FileIndex, new: FileIndex, notes: NoteIndex, moved: @escaping (String) -> String) { self.old = old; self.new = new; self.notes = notes; self.moved = moved }

        private struct Asked: Hashable { var link: String, named: Bool, from: String, to: String }
        private var known: [Asked: (path: String, rest: String)?] = [:]
        /// Where a link has to lead now, and what follows the # in it, such as page=3. nil if it is fine as it is.
        private func target(_ asked: Asked) -> (path: String, rest: String)? {
            if let answer = known[asked] { return answer }
            let answer = work(asked)
            known[asked] = .some(answer)
            return answer
        }
        private func work(_ asked: Asked) -> (path: String, rest: String)? {
            let link = asked.link
            guard !link.contains("://"), notes.place(link, from: asked.from) == nil else { return nil }
            var written = link, found = old.find(link, from: asked.from)
            if found == nil, let at = link.lastIndex(of: "#") { written = String(link[..<at]); found = old.find(written, from: asked.from) }
            guard let found else { return nil }
            let after = moved(found)
            // Not if the file isn't there after all, such as when the move was undone meanwhile.
            guard new.has(after) else { return nil }
            let wasPath = old.find(written, from: asked.from, exactly: true) != nil && !(asked.named && !written.contains("/"))
            if new.find(written, from: asked.to, exactly: wasPath)?.folded == after.folded { return nil }
            return (after, String(link.dropFirst(written.count)))
        }

        /// nil if nothing in the note needs to change.
        func update(_ text: String, oldFolder: String, newFolder: String) -> String? {
            guard text.utf8.contains(UInt8(ascii: "[")) else { return nil }
            var changed = false
            let out = eachPiece(text) { piece in
                let linked = replace(double, in: piece) { m, _, _ in
                    // A path with brackets in it can't be written this way.
                    guard let t = self.target(Asked(link: m[1]!, named: true, from: oldFolder, to: newFolder)), !t.path.contains(where: { "[]|#".contains($0) }) else { return nil }
                    changed = true
                    return "[[\(t.path)\(t.rest)\(m[2]!)]]"
                }
                return replace(address, in: linked) { m, _, _ in
                    let address = m[1]!.hasPrefix("<") ? String(m[1]!.dropFirst().dropLast()) : m[1]!
                    guard let t = self.target(Asked(link: address.removingPercentEncoding ?? address, named: false, from: oldFolder, to: newFolder)) else { return nil }
                    changed = true
                    return "](\(encoded(t.path))\(t.rest.replacingOccurrences(of: " ", with: "%20"))\(m[2]!))"
                }
            }
            return changed ? out : nil
        }
    }
    /// The image files a text shows or links to, as written, outside code: the links that Files would change.
    static func imageLinks(in text: String) -> [String] {
        guard text.utf8.contains(UInt8(ascii: "[")) else { return [] }
        var out: [String] = []
        func add(_ link: String) { if !link.contains("://"), Library.imageTypes.contains((link as NSString).pathExtension.lowercased()) { out.append(link) } }
        _ = eachPiece(text) { piece in
            _ = replace(double, in: piece) { m, _, _ in add(m[1]!); return nil }
            _ = replace(address, in: piece) { m, _, _ in
                let address = m[1]!.hasPrefix("<") ? String(m[1]!.dropFirst().dropLast()) : m[1]!
                add(address.removingPercentEncoding ?? address)
                return nil
            }
            return piece
        }
        return out
    }
    /// Markdown ends an address at a space or parenthesis.
    static func encoded(_ path: String) -> String {
        (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path).replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    /// What links became, since after one move many notes have the same ones.
    final class Answers {
        fileprivate struct Asked: Hashable { var link: String, encoded: Bool, from: String, to: String }
        fileprivate var known: [Asked: String?] = [:]
    }
    /// Rewrites the links in one note after notes moved, so each still leads to the same note.
    /// Returns nil if nothing in it needs to change. Code is left alone.
    static func update(_ text: String, oldFolder: String, newFolder: String, old: NoteIndex, new: NoteIndex, answers: Answers = Answers(), moved: (String) -> String) -> String? {
        func target(_ link: String, encoded: Bool) -> String? {
            let asked = Answers.Asked(link: link, encoded: encoded, from: oldFolder, to: newFolder)
            if let known = answers.known[asked] { return known }
            let answer = work(link, encoded: encoded)
            answers.known[asked] = .some(answer)
            return answer
        }
        func work(_ link: String, encoded: Bool) -> String? {
            let plain = encoded ? link.removingPercentEncoding ?? link : link
            guard let before = old.place(plain, from: oldFolder) else { return nil }
            let after = moved(before.note)
            if let now = new.place(plain, from: newFolder), now == (after, before.heading) { return nil }
            let encode = { (text: String) in encoded ? text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? text : text }
            return encode(after) + (before.heading.map { "#" + encode($0) } ?? "")
        }
        var changed = false
        let out = eachPiece(text) { piece in
            replace(link, in: piece) { m, range, source in
                guard m[1]!.isEmpty else { return nil }
                if let address = m[3] {
                    guard let t = target(address, encoded: true) else { return nil }
                    changed = true
                    return "[\(m[2]!)](\(t))"
                }
                var link = m[2]!, rest = ""
                // [[Note|words]] keeps its words.
                let end = NSMaxRange(range), double = range.location > 0 && end < source.length && source.character(at: range.location - 1) == 91 && source.character(at: end) == 93
                if double, let label = old.labelled(link, from: oldFolder) { (link, rest) = label }
                guard let t = target(link, encoded: false) else { return nil }
                changed = true
                return "[\(t)\(rest)]"
            }
        }
        return changed ? out : nil
    }
}
