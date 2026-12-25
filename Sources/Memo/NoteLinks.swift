import SwiftUI

/// What one note says that matters to the others: its headings, its links and its tags. The rules for them mirror
/// headingsOf in web/src/links.js and readTag in web/src/syntax.js; keep them in step.
struct NoteScan {
    struct Link: Equatable {
        var target: String
        var line: Int // from 1
        /// The line as written, and where in it the link and its words are.
        fileprivate var source: String, range: NSRange, words: NSRange
        /// Written with two brackets, which may have words of their own after a |: see NoteIndex.labelled.
        fileprivate(set) var double = false
        /// The link with its own words, `rest`, which end where the link does.
        fileprivate func labelled(_ target: String, _ rest: String) -> Link {
            var link = self
            let count = rest.utf16.count - ((rest as NSString).range(of: "|").location + 1)
            link.target = target
            link.words = NSRange(location: NSMaxRange(words) - count, length: count)
            return link
        }

        /// The link's line without its symbols: what comes before it, its words, and what comes after.
        var before: String {
            let text = NoteScan.plain((source as NSString).substring(to: range.location).replacing(/^\s*(?:(?:#{1,6}|[\-*+]|>|\d+[.)])\s+)*(?:\[[ xX\-]\]\s+)?/, with: ""))
            return text.count > 60 ? "…" + text.suffix(60) : text
        }
        var text: String { NoteScan.plain((source as NSString).substring(with: words)) }
        var after: String {
            let text = NoteScan.plain((source as NSString).substring(from: NSMaxRange(range)))
            return text.count > 100 ? text.prefix(100) + "…" : text
        }
    }
    /// A line that may define something, "Eigenvalue:: a number …", with what follows that may be part of the meaning.
    /// The page decides exactly: see splitDefinition and definitionsIn in web/src/terms.js.
    struct Definition: Equatable { var line: Int, source: String }
    private(set) var definitions: [Definition] = []
    /// As written, without the #s in front.
    private(set) var headings: [String] = []
    /// What its equations are called with \label{…}, to refer to them with [#label]: see equations.js.
    private(set) var labels: [String] = []
    private(set) var links: [Link] = []
    /// Without the #, each once in any capitals.
    private(set) var tags: [String] = []
    /// The image files it shows or links to, as written.
    private(set) var images: [String] = []

    // Every line of every note goes through these, so they are made once.
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static let heading = pattern(#"^#{1,6}[ \t]+(.*?)(?:(?:^|\s+)#+)?\s*$"#)
    private static let fenceMark = pattern(#"^(?:~{3,}|`{3,}(?!.*`))"#)
    private static let defines = pattern(#"[^\s:]\s*::(?=\s|$)"#)
    private static let label = pattern(#"\\label\s*\{([^{}]*)\}"#)
    private static let code = pattern("`+[^`]*`+"), equation = pattern(#"\$\$?(?!\s)[^$]*[^\s$]\$\$?(?!\d)"#), address = pattern(#"(?:https?://|www\.)\S+"#)
    private static let bracket = pattern(#"(!?)\[([^\[\]]*)\](?:(\(([^()]+)\)))?"#)
    private static let marker = pattern(#"^(?:[xX-]|\d+)$"#) // [x], [-] and [1] are a checkbox's or a list's
    private static let word = #"[\p{L}\p{N}\p{M}_](?:[\p{L}\p{N}\p{M}_-]*[\p{L}\p{N}\p{M}_])?"#
    private static let tag = pattern(#"(?<![^\s(\[{"'“‘«*_=~>|,;—–🟡🟠🔴🟣🔵🟢])#("# + word + "(?:/" + word + ")*)")

    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> [NSTextCheckingResult] {
        pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    init(_ text: String) {
        var fence: String?, math = false, seen = Set<String>(), lines: [(number: Int, text: String)] = []
        let all = text.components(separatedBy: "\n")
        for (i, line) in all.enumerated() {
            guard fence != nil || math || line.utf8.contains(where: { $0 == 35 || $0 == 91 || $0 == 96 || $0 == 126 || $0 == 36 || $0 == 58 }) else { continue } // # [ ` ~ $ :
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open), trimmed.allSatisfy({ $0 == open.first }) { fence = nil }
                continue
            }
            if math { readLabels(line); if trimmed.hasSuffix("$$") { math = false }; continue }
            if let mark = Self.matches(Self.fenceMark, trimmed).first { fence = (trimmed as NSString).substring(with: mark.range); continue }
            if trimmed.hasPrefix("$$"), !trimmed.dropFirst(2).contains("$$") {
                math = all[(i + 1)...].contains { $0.trimmingCharacters(in: .whitespaces).hasSuffix("$$") } // only an equation once it is closed
                if math { readLabels(line); continue }
            }
            if line.contains("$$") { readLabels(line) }
            if line.hasPrefix("#"), let m = Self.matches(Self.heading, line).first {
                let heading = (line as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { headings.append(heading) }
            }
            if line.contains("::"), !Self.matches(Self.defines, line).isEmpty { definitions.append(Definition(line: i + 1, source: Self.passage(all, from: i))) }
            lines.append((i + 1, line))
        }
        let own = Set(headings.map(Self.headingKey) + labels.map(Self.labelKey))
        for (number, line) in lines { read(line, number, own, &seen) }
        images = Relinker.imageLinks(in: text)
    }

    private mutating func readLabels(_ line: String) {
        guard line.contains("\\label") else { return }
        for m in Self.matches(Self.label, line) {
            let label = (line as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !label.isEmpty { labels.append(label) }
        }
    }
    private static func labelKey(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ").folded }

    private mutating func read(_ line: String, _ number: Int, _ own: Set<String>, _ seen: inout Set<String>) {
        // Code, equations and addresses are covered by a character that can't be beside a tag, so places stay the same.
        let rest = NSMutableString(string: line), has = { (byte: UInt8) in line.utf8.contains(byte) }
        func cover(_ range: NSRange) { rest.replaceCharacters(in: range, with: String(repeating: "\u{FFFC}", count: range.length)) }
        if has(96) { Self.matches(Self.code, rest as String).forEach { cover($0.range) } }
        if has(36) { Self.matches(Self.equation, rest as String).forEach { cover($0.range) } }
        if has(91) {
            for m in Self.matches(Self.bracket, rest as String) {
                if m.range(at: 1).length > 0 { cover(m.range); continue } // an image
                let text = rest.substring(with: m.range(at: 2)), hasAddress = m.range(at: 4).location != NSNotFound
                let address = hasAddress ? rest.substring(with: m.range(at: 4)) : text
                if hasAddress || Self.matches(Self.marker, text).isEmpty {
                    let end = NSMaxRange(m.range), double = !hasAddress && m.range.location > 0 && end < rest.length && rest.character(at: m.range.location - 1) == 91 && rest.character(at: end) == 93
                    let range = double ? NSRange(location: m.range.location - 1, length: m.range.length + 2) : m.range
                    links.append(Link(target: hasAddress ? address.removingPercentEncoding ?? address : text, line: number, source: line, range: range, words: m.range(at: 2), double: double))
                }
                if hasAddress { cover(m.range(at: 3)) } else if text.hasPrefix("#"), !own.isDisjoint(with: [Self.headingKey(String(text.dropFirst())), Self.labelKey(String(text.dropFirst()))]) { cover(m.range) }
            }
        }
        guard has(35) else { return }
        Self.matches(Self.address, rest as String).forEach { cover($0.range) }
        for m in Self.matches(Self.tag, rest as String) {
            let tag = rest.substring(with: m.range(at: 1))
            if tag.contains(where: \.isLetter), seen.insert(tag.folded).inserted { tags.append(tag) }
        }
    }

    /// The lines from `start` until an empty line that nothing indented follows, code blocks whole.
    private static func passage(_ lines: [String], from start: Int) -> String {
        var end = start, fence: String?, math = false, i = start + 1
        while i < lines.count, i < start + 400 {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence { if trimmed.hasPrefix(open), trimmed.allSatisfy({ $0 == open.first }) { fence = nil } }
            else if math { if trimmed.hasSuffix("$$") { math = false } }
            else if trimmed.isEmpty { i += 1; continue }
            else if i > end + 1, line.first?.isWhitespace != true { break }
            else if let mark = matches(fenceMark, trimmed).first { fence = (trimmed as NSString).substring(with: mark.range) }
            else if trimmed.hasPrefix("$$"), !trimmed.dropFirst(2).contains("$$") { math = true }
            // Another definition starts here; it isn't part of this one.
            else if line.first?.isWhitespace != true, line.contains("::"), !matches(defines, line).isEmpty { break }
            end = i
            i += 1
        }
        return lines[start...end].joined(separator: "\n")
    }

    static func headingKey(_ text: String) -> String {
        withoutDots(text).filter { !"*_=~`$[]\\".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ").folded
    }
    /// A highlight may start with a colored dot, as in ==🟢this==: see withoutDots in web/src/highlight.js.
    private static func withoutDots(_ text: String) -> String {
        text.contains("==") ? text.replacing(/==(?:🟡|🟠|🔴|🟣|🔵|🟢)\u{FE0F}? ?(?!\s|==|$)/, with: "==") : text
    }
    private static func plain(_ text: String) -> String {
        withoutDots(text).replacing(/!\[[^\]]*\]\([^)]*\)/, with: "").replacing(/\[\[(?:[^\[\]|]*\|)?([^\[\]]*)\]\]/) { String($0.1) }.replacing(/\[([^\[\]]*)\](?:\([^()]*\))?/) { String($0.1) }.replacing(/\*\*|__|==|~~|`/, with: "")
    }
}

/// Which notes link to which, and the tags in them. Worked out in the background whenever files change.
final class NoteLinks: ObservableObject {
    /// A note that links to another, and where in it.
    struct Source: Identifiable, Equatable {
        var path: String
        var links: [NoteScan.Link]
        var id: String { path }
    }
    struct Tag: Identifiable, Equatable {
        var name: String
        var notes: Int
        var id: String { name.folded }
    }
    struct Definition: Equatable {
        var path: String, line: Int, source: String, created: Date
        /// How the page gets it.
        var message: [String: Any] { ["path": path, "line": line, "source": source, "created": created.timeIntervalSince1970] }
    }
    private struct Found: Equatable { var definitions: [Definition] = [], sources: [String: [Source]] = [:], tags: [Tag] = [], tagged: [String: Set<String>] = [:], images: Set<String> = [] }

    @Published private var found = Found()
    /// Every tag in use by name, with the ones above it: #math/calculus is also in #math.
    var tags: [Tag] { found.tags }
    /// The tags of each note that has any, folded, with the ones above them.
    var tagged: [String: Set<String>] { found.tagged }
    /// What is defined in all notes.
    var definitions: [Definition] { found.definitions }
    /// The image files in Memos that notes show or link to.
    var images: Set<String> { found.images }
    func sources(of path: String) -> [Source] { found.sources[path] ?? [] }
    var changed: (() -> Void)?

    private let library: Library
    private let queue = DispatchQueue(label: "memo.links", qos: .utility)
    private var work: DispatchWorkItem?, round = 0
    private var known: [String: (stamp: Date, scan: NoteScan)] = [:] // only touched on `queue`

    init(library: Library) { self.library = library }

    func refresh() {
        work?.cancel()
        let notes = library.all.filter { $0.ref.kind == .note }.map { ($0.ref.path, library.url($0.ref), $0.created) }
        let files = library.fileIndex
        round += 1
        let id = round
        let fresh = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let found = read(notes, files)
            DispatchQueue.main.async { if self.round == id, self.found != found { self.found = found; self.changed?() } }
        }
        work = fresh
        queue.async(execute: fresh)
    }

    private func read(_ notes: [(path: String, url: URL, created: Date)], _ files: FileIndex) -> Found {
        var next: [String: (stamp: Date, scan: NoteScan)] = [:]
        for (path, url, _) in notes {
            guard let stamp = Library.stamp(url) else { continue }
            if let old = known[path], old.stamp == stamp { next[path] = old; continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            next[path] = (stamp, NoteScan(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")))
        }
        known = next

        var found = Found(), names: [String: String] = [:], counts: [String: Int] = [:]
        let index = NoteIndex(notes.map(\.path))
        for (path, _, created) in notes {
            guard let scan = next[path]?.scan else { continue }
            let folder = Ref.note(path).parent
            found.images.formUnion(scan.images.compactMap { files.find($0, from: folder) })
            found.definitions += scan.definitions.map { Definition(path: path, line: $0.line, source: $0.source, created: created) }
            var links: [String: [NoteScan.Link]] = [:]
            for link in scan.links.map({ link in link.double ? index.labelled(link.target, from: folder).map { link.labelled($0.target, $0.rest) } ?? link : link }) { if let target = index.place(link.target, from: folder)?.note, target != path { links[target, default: []].append(link) } }
            for (target, links) in links { found.sources[target, default: []].append(Source(path: path, links: links)) }
            var all = Set<String>()
            for tag in scan.tags {
                let parts = tag.split(separator: "/")
                for n in 1...parts.count {
                    let name = parts.prefix(n).joined(separator: "/")
                    if names[name.folded] == nil { names[name.folded] = name }
                    all.insert(name.folded)
                }
            }
            if !all.isEmpty { found.tagged[path] = all }
            for tag in all { counts[tag, default: 0] += 1 }
        }
        for target in found.sources.keys { found.sources[target]!.sort { Ref.note($0.path).name.localizedStandardCompare(Ref.note($1.path).name) == .orderedAscending } }
        found.tags = names.map { Tag(name: $1, notes: counts[$0] ?? 0) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return found
    }
}

/// In the status bar: how many notes link to this one. A click lists them.
struct LinkedFrom: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var links: NoteLinks
    var path: String
    var theme: Theme

    var body: some View {
        let sources = links.sources(of: path)
        if !sources.isEmpty {
            Button { workspace.showsLinkedFrom.toggle() } label: {
                Label("Linked from \(sources.count == 1 ? "1 note" : "\(sources.count) notes")", systemImage: "link").labelStyle(.titleAndIcon).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Show the notes that link to this one")
            .popover(isPresented: $workspace.showsLinkedFrom, arrowEdge: .top) { LinkedFromList(sources: sources, theme: theme).environmentObject(workspace) }
        }
    }
}

struct LinkedFromList: View {
    var sources: [NoteLinks.Source]
    var theme: Theme
    private static let shown = 5 // links from one note; more only repeat it

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(sources) { source in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(theme.accent)
                            Text(Ref.note(source.path).name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(Ref.note(source.path).parent.replacingOccurrences(of: "/", with: " › ")).font(.system(size: 11)).foregroundStyle(theme.muted).lineLimit(1)
                        }.padding(.horizontal, 6)
                        ForEach(Array(source.links.prefix(Self.shown).enumerated()), id: \.offset) { LinkedFromRow(path: source.path, link: $1, theme: theme) }
                        if source.links.count > Self.shown { Text("and \(source.links.count - Self.shown) more").font(.system(size: 11)).foregroundStyle(theme.muted).padding(.horizontal, 6) }
                    }
                }
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 360).frame(maxHeight: 340).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(theme.text).background(theme.page)
    }
}

private struct LinkedFromRow: View {
    @EnvironmentObject var workspace: Workspace
    var path: String
    var link: NoteScan.Link
    var theme: Theme
    @State private var hovering = false

    var body: some View {
        Button {
            workspace.showsLinkedFrom = false
            workspace.open(path, newTab: true, at: .line(link.line))
        } label: {
            (Text(link.before) + Text(link.text).fontWeight(.semibold).foregroundColor(theme.accentWords) + Text(link.after))
                .font(.system(size: 12)).foregroundStyle(theme.muted).lineLimit(2).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.vertical, 3)
                .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}
