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
        t = t.replacing(/^\/?Memos\//, with: "")
        guard !t.isEmpty else { return nil }
        for base in t.hasPrefix("/") ? [""] : [folder.isEmpty ? "" : folder + "/", ""] {
            if let path = Self.clean(base + t), let hit = byPath[path.folded] { return hit }
        }
        guard let tail = Self.clean(t)?.folded, let last = tail.split(separator: "/").last else { return nil }
        let hits = (byName[String(last)] ?? []).filter { $0.folded == tail || $0.folded.hasSuffix("/" + tail) }
        return hits.count == 1 ? hits[0] : nil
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

    private static func clean(_ path: String) -> String? {
        var out: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { if out.isEmpty { return nil }; out.removeLast() } else { out.append(part) }
        }
        return out.joined(separator: "/")
    }
}

enum Relinker {
    /// Rewrites the links in one note after notes moved, so each still leads to the same note.
    /// Returns nil if nothing in it needs to change. Code is left alone.
    static func update(_ text: String, oldFolder: String, newFolder: String, old: NoteIndex, new: NoteIndex, moved: (String) -> String) -> String? {
        func target(_ link: String, encoded: Bool) -> String? {
            let plain = encoded ? link.removingPercentEncoding ?? link : link
            guard let before = old.place(plain, from: oldFolder) else { return nil }
            let after = moved(before.note)
            if let now = new.place(plain, from: newFolder), now == (after, before.heading) { return nil }
            let encode = { (text: String) in encoded ? text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? text : text }
            return encode(after) + (before.heading.map { "#" + encode($0) } ?? "")
        }
        var changed = false, fence: String?
        let lines = text.components(separatedBy: "\n").map { line -> String in
            if let m = line.firstMatch(of: /^\s*(`{3,}|~{3,})/) {
                let mark = String(m.1)
                if fence == nil { fence = mark } else if mark.hasPrefix(fence!) { fence = nil }
                return line
            }
            guard fence == nil, line.contains("[") else { return line }
            // Split on `code` so brackets inside it stay as they are.
            var parts = line.components(separatedBy: "`")
            for i in parts.indices where i % 2 == 0 || i == parts.count - 1 {
                parts[i] = parts[i].replacing(/(?<image>!?)\[(?<text>[^\[\]\n]*)\](?:\((?<address>[^()\n]+)\))?/) { m in
                    guard m.image.isEmpty else { return String(m.0) }
                    if let address = m.address {
                        guard let t = target(String(address), encoded: true) else { return String(m.0) }
                        changed = true
                        return "[\(m.text)](\(t))"
                    }
                    guard let t = target(String(m.text), encoded: false) else { return String(m.0) }
                    changed = true
                    return "[\(t)]"
                }
            }
            return parts.joined(separator: "`")
        }
        return changed ? lines.joined(separator: "\n") : nil
    }
}
