import MemoShared
import SwiftUI

/// The sidebar's search: words, what to look for, which folder, and when it was last modified.
final class SearchModel: ObservableObject {
    enum Kind: String, CaseIterable { case all = "All", notes = "Notes", folders = "Folders" }
    enum When: String, CaseIterable { case any = "Any time", on = "On", after = "After", before = "Before", between = "Between" }
    struct Result: Identifiable, Equatable {
        var ref: Ref
        var modified: Date
        /// What was found in the text, and the line it is on.
        var found: String?, snippet: String?
        var matches: Int
        /// What was archived that this is, or is in.
        var archived: Ref?
        var id: Ref { ref }
    }

    /// Stands for the archive where a folder is chosen. No folder can be called this.
    static let archive = ":archive"
    @Published var query = "" { didSet { refresh() } }
    @Published var kind = Kind.all { didSet { refresh() } }
    @Published var folder = "" { didSet { refresh() } }
    @Published var when = When.any { didSet { refresh() } }
    @Published var from = Calendar.current.startOfDay(for: Date()) { didSet { refresh() } }
    @Published var to = Calendar.current.startOfDay(for: Date()) { didSet { refresh() } }
    @Published var showFilters = false
    @Published private(set) var results: [Result] = []

    private let library: Library, links: NoteLinks
    private let queue = DispatchQueue(label: "memo.search", qos: .userInitiated)
    private var round = 0
    private var texts: [String: (Date, String)] = [:] // only touched on `queue`

    init(library: Library, links: NoteLinks) { self.library = library; self.links = links }

    var isFiltering: Bool { kind != .all || !folder.isEmpty || when != .any }
    var isActive: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty || isFiltering }
    func clear() { query = ""; kind = .all; folder = ""; when = .any }
    func moved(from old: Ref, to new: Ref) { if old.isFolder, !folder.isEmpty { folder = Library.moved(folder, from: old, to: new) } }

    private var words: [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }
    /// The tag a word of the search means, if notes have it. Any other word with a # is looked for as text.
    private func tag(_ word: String) -> NoteLinks.Tag? {
        guard word.hasPrefix("#") else { return nil }
        let name = word.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: "/")).folded
        return links.tags.first { $0.id == name }
    }
    /// The tag among the words, "" for none. Choosing one in the filters writes it there.
    var tag: String {
        get { words.lazy.compactMap { self.tag($0)?.name }.first ?? "" }
        set { query = (words.filter { tag($0) == nil } + (newValue.isEmpty ? [] : ["#" + newValue])).joined(separator: " ") }
    }

    /// The modified dates that count, as [start, end).
    private var range: (Date, Date) {
        let calendar = Calendar.current
        func next(_ d: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: d))! }
        return switch when {
        case .any: (.distantPast, .distantFuture)
        case .on: (calendar.startOfDay(for: from), next(from))
        case .after: (next(from), .distantFuture)
        case .before: (.distantPast, calendar.startOfDay(for: from))
        case .between: (calendar.startOfDay(for: min(from, to)), next(max(from, to)))
        }
    }

    func refresh() {
        round += 1
        guard isActive else { if !results.isEmpty { results = [] }; return }
        if !folder.isEmpty, folder != Self.archive, !library.exists(.folder(folder)) { folder = ""; return }
        let id = round, range = range, kind = kind, scope = folder
        let all = self.words, tags = all.compactMap { tag($0)?.id }, tagged = links.tagged
        let words = all.filter { tag($0) == nil }, phrase = query.trimmingCharacters(in: .whitespaces)
        let archived = Dictionary(uniqueKeysWithValues: library.all.compactMap { item in library.archivedRoot(of: item.ref).map { (item.ref, $0) } })
        // Without anything to look for, the archive is what was put there, not all that is in it.
        let whole = scope == Self.archive && all.isEmpty && kind == .all && when == .any
        let items = library.all.filter { item in
            (kind == .all || item.ref.kind == (kind == .folders ? .folder : .note))
                && (tags.isEmpty || item.ref.kind == .note && tagged[item.ref.path]?.isSuperset(of: tags) == true)
                && (scope.isEmpty || (scope == Self.archive ? archived[item.ref].map { !whole || $0 == item.ref } ?? false : item.ref.path.hasPrefix(scope + "/")))
                && item.modified >= range.0 && item.modified < range.1
        }
        let urls = Dictionary(uniqueKeysWithValues: items.map { ($0.ref, library.url($0.ref)) })
        queue.async { [weak self] in
            guard let self else { return }
            let found = items.compactMap { item -> (Result, Int)? in
                let name = item.name
                let inName = words.allSatisfy { name.localizedStandardContains($0) }
                if words.isEmpty, tags.isEmpty { return (Result(ref: item.ref, modified: item.modified, matches: 0), 0) }
                if item.ref.kind != .note { return inName ? (Result(ref: item.ref, modified: item.modified, matches: 0), 0) : nil }
                let text = self.text(item, urls[item.ref]!)
                let inText = words.allSatisfy { name.localizedStandardContains($0) || text.localizedStandardContains($0) }
                guard inName || inText else { return nil }
                let best = text.localizedStandardRange(of: phrase) ?? all.lazy.compactMap { text.localizedStandardRange(of: $0) }.first
                let count = best == nil ? 0 : max(1, text.lowercased().components(separatedBy: phrase.lowercased()).count - 1)
                return (Result(ref: item.ref, modified: item.modified, found: best.map { String(text[$0]) }, snippet: best.map { Self.snippet(text, $0) }, matches: count), inName ? 0 : 1)
            }
            // Names first, then the most recently modified.
            let sorted = found.map { result, rank in
                var result = result
                result.archived = archived[result.ref]
                return (result, rank)
            }.sorted { a, b in
                if (a.0.archived == nil) != (b.0.archived == nil) { return a.0.archived == nil } // what is archived comes last
                return a.1 != b.1 ? a.1 < b.1 : a.0.modified > b.0.modified
            }.map(\.0)
            DispatchQueue.main.async { if self.round == id, self.results != sorted { self.results = sorted } }
        }
    }

    private func text(_ item: Item, _ url: URL) -> String {
        let stamp = Library.stamp(url) ?? item.modified
        if let (date, text) = texts[item.ref.path], date == stamp { return text }
        let text = (try? String(decoding: Data(contentsOf: url), as: UTF8.self)) ?? ""
        texts[item.ref.path] = (stamp, text)
        return text
    }
    private static func snippet(_ text: String, _ match: Range<String.Index>) -> String {
        let line = text.lineRange(for: match.lowerBound..<match.lowerBound)
        let start = text.index(match.lowerBound, offsetBy: -28, limitedBy: line.lowerBound) ?? line.lowerBound
        let end = text.index(match.lowerBound, offsetBy: 90, limitedBy: line.upperBound) ?? line.upperBound
        return (start > line.lowerBound ? "…" : "") + text[start..<max(start, end)].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct SearchFilters: View {
    @ObservedObject var model: SearchModel
    @ObservedObject var library: Library
    @ObservedObject var links: NoteLinks
    var theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Look for", selection: $model.kind) { ForEach(SearchModel.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden()
            row("In") {
                Picker("In", selection: $model.folder) {
                    Text("All of Memos").tag("")
                    if !library.archived.isEmpty || model.folder == SearchModel.archive { Text("Archive").tag(SearchModel.archive) }
                    ForEach(library.folders.filter { $0 == model.folder || library.archivedRoot(of: .folder($0)) == nil }, id: \.self) { Text($0.replacingOccurrences(of: "/", with: " › ")).tag($0) }
                }.labelsHidden()
            }
            if !links.tags.isEmpty {
                row("Tag") {
                    Picker("Tag", selection: $model.tag) {
                        Text("Any").tag("")
                        ForEach(links.tags) { Text("#\($0.name) (\($0.notes))").tag($0.name) }
                    }.labelsHidden()
                }
            }
            row("Modified") {
                Picker("Modified", selection: $model.when) { ForEach(SearchModel.When.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden()
            }
            if model.when != .any {
                row(model.when == .between ? "From" : "") { DatePicker("", selection: $model.from, displayedComponents: .date).labelsHidden() }
                if model.when == .between { row("To") { DatePicker("", selection: $model.to, displayedComponents: .date).labelsHidden() } }
            }
        }
        .controlSize(.small).font(.system(size: 12))
    }
    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 6) { Text(label).foregroundStyle(theme.muted).frame(width: 54, alignment: .leading); content(); Spacer(minLength: 0) }
    }
}

struct SearchResults: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var model: SearchModel

    var body: some View {
        let theme = settings.theme
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                let live = model.results.filter { $0.archived == nil }, archived = model.results.filter { $0.archived != nil }
                if !live.isEmpty || archived.isEmpty { title(model.results.isEmpty ? "Nothing found" : counted(live.count, "result"), theme) }
                ForEach(live) { row($0, theme) }
                if !archived.isEmpty { title("Archived · \(archived.count)", theme).padding(.top, live.isEmpty ? 0 : 10) }
                ForEach(archived) { row($0, theme) }
            }.padding(.horizontal, 8).padding(.vertical, 6)
        }
    }
    private func title(_ text: String, _ theme: Theme) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(theme.muted).padding(.horizontal, 8).padding(.bottom, 2)
    }
    private func row(_ result: SearchModel.Result, _ theme: Theme) -> some View {
        SearchRow(result: result, theme: theme, date: settings.value.dayAndTime(result.modified)) { open(result) }
            .contextMenu {
                Button("Open") { open(result) }
                Button("Show in Finder") { workspace.showInFinder(result.ref) }
                Divider()
                if let root = result.archived { Button(root == result.ref ? "Unarchive" : "Unarchive “\(root.name)”") { workspace.unarchive(root) } }
                else {
                    Button(workspace.library.isStarred(result.ref) ? "Unstar" : "Star") { workspace.toggleStar(result.ref) }
                    Button("Archive") { workspace.archive(result.ref) }
                }
            }
    }
    private func open(_ result: SearchModel.Result) {
        if result.ref.isFolder, result.archived != nil {
            // It has no row in the sidebar to go to, so what is in it is listed here.
            model.clear()
            model.folder = result.ref.path
        } else if result.ref.isFolder {
            workspace.selection = result.ref
            workspace.expanded.insert(result.ref.path)
            workspace.reveal(result.ref)
            model.clear()
        } else if result.ref.kind == .document { workspace.showDocument(result.ref.path) } else {
            workspace.open(result.ref.path, newTab: false, at: result.found.map(Place.words))
        }
    }
}

private struct SearchRow: View {
    var result: SearchModel.Result
    var theme: Theme
    var date: String
    var open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: result.ref.kind.symbol).font(.system(size: 11)).foregroundStyle(theme.accent)
                    Text(result.ref.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                if let snippet = result.snippet { Text(snippet).font(.system(size: 11.5)).foregroundStyle(theme.muted).lineLimit(2) }
                Text([result.ref.parent.replacingOccurrences(of: "/", with: " › "), date].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10.5)).foregroundStyle(theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 5)
            .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}
