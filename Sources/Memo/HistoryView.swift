import SwiftUI
import WebKit

/// The version history of the open note, while it is showing.
final class HistoryModel: NSObject, ObservableObject, WKNavigationDelegate {
    enum Comparison: String, CaseIterable { case before = "Version before", now = "Note now", none = "Nothing" }
    /// Newest first.
    @Published private(set) var versions: [Version] = []
    /// The version that shows; nil is the note as it is now.
    @Published var selected: Int64? { didSet { if selected != oldValue { render(jump: true) } } }
    @Published var comparison = Comparison.before { didSet { if comparison != oldValue { render(jump: true) } } }
    /// How many places are marked; nil when nothing is compared.
    @Published private(set) var changes: Int?
    @Published var naming: Version?
    @Published var deleting: Version?
    let editor: EditorController, web: WKWebView
    private unowned let workspace: Workspace
    private var history: History { workspace.library.history }
    private var pageReady = false, turn = 0

    init(_ editor: EditorController, _ workspace: Workspace) {
        self.editor = editor
        self.workspace = workspace
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), configuration: EditorController.configuration(workspace))
        super.init()
        web.navigationDelegate = self
        web.underPageBackgroundColor = NSColor(workspace.settings.theme.page)
        web.setValue(false, forKey: "drawsBackground") // no white flash in dark mode
        versions = history.versions(of: editor.path)
        web.load(URLRequest(url: URL(string: "memo://app/version.html")!))
    }

    var version: Version? { versions.first { $0.id == selected } }
    private func older(than id: Int64?) -> Version? { versions.first { id == nil || $0.id < id! } }
    private func text(_ version: Version?) -> String? { version.map { (try? history.text($0, of: editor.path)) ?? "" } ?? editor.savedText }
    /// Whether there is another text to compare the one that shows with.
    var canCompare: Bool { comparison == .before ? older(than: selected) != nil : comparison == .now && selected != nil }

    func reload() {
        versions = history.versions(of: editor.path)
        if selected != nil, version == nil { selected = nil } else { render(jump: false) }
    }

    func render(jump: Bool) {
        guard pageReady else { return }
        turn += 1
        let mine = turn, other = !canCompare ? nil : comparison == .now ? editor.savedText : text(older(than: selected))
        editor.call("memo.versionHTML(text, other)", ["text": text(version) ?? "", "other": other ?? NSNull()]) { [weak self] result in
            guard let self, mine == turn, let result = result as? [String: Any], let html = result["html"] as? String else { return }
            changes = other == nil ? nil : result["changes"] as? Int
            let theme = workspace.settings.theme, s = workspace.settings.value
            web.underPageBackgroundColor = NSColor(theme.page)
            web.callAsyncJavaScript("show(page)", arguments: ["page": ["title": editor.title, "html": html, "dark": theme.dark, "accent": s.accent, "fontSize": s.fontSize, "jump": jump]], in: nil, in: .page)
        }
    }

    func rename(_ version: Version, to name: String) { attempt { try history.rename(version, of: editor.path, to: name) } }
    func delete(_ version: Version) { attempt { try history.delete(version, of: editor.path) } }
    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { workspace.show(error) }
        reload()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { pageReady = true; render(jump: true) }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.absoluteString == "memo://app/version.html" { return decisionHandler(.allow) }
        if action.navigationType == .linkActivated, let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) { workspace.openInBrowser(url) }
        decisionHandler(.cancel)
    }
}

/// Takes the place of the editor: a version of the note, beside the list of all of them.
struct HistoryView: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var model: HistoryModel
    var theme: Theme
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            bar
            HStack(spacing: 0) {
                Page(web: model.web)
                Rectangle().fill(theme.line).frame(width: 1)
                list.frame(minWidth: 120, maxWidth: 232).background(theme.side)
            }
        }
        .background(theme.page)
        .alert("Name this version", isPresented: Binding(get: { model.naming != nil }, set: { if !$0 { model.naming = nil } }), presenting: model.naming) { version in
            TextField("Name", text: $name)
            Button("Save") { model.rename(version, to: name) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Named versions are kept until you delete them.") }
        .confirmationDialog("Delete this version?", isPresented: Binding(get: { model.deleting != nil }, set: { if !$0 { model.deleting = nil } }), presenting: model.deleting) { version in
            Button("Delete Version", role: .destructive) { model.delete(version) }
        } message: { Text("The version from \(settings.value.dayAndTime($0.date)) can't be brought back. The note itself doesn't change.") }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Text(status).font(.system(size: 12)).foregroundStyle(theme.muted).lineLimit(1)
            Spacer(minLength: 4)
            ViewThatFits(in: .horizontal) { Text("Compare with").font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(); Color.clear.frame(width: 0, height: 0) }
            Picker("Compare with", selection: $model.comparison) { ForEach(HistoryModel.Comparison.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .labelsHidden().controlSize(.small).fixedSize().id(theme.dark) // made again for the other mode, or its text keeps the old color
            if let version = model.version {
                Button("Restore") { workspace.restore(version) }.controlSize(.small).fixedSize().help("Make this the note's text. What it says now is saved as a version first.")
                Menu { actions(version) } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Name or delete this version").help("Name or delete this version")
            }
            Button("Done") { workspace.closeHistory() }.controlSize(.small).fixedSize().keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
    }
    private var status: String {
        guard let changes = model.changes else { return model.version != nil && model.comparison == .before ? "The first version" : "" }
        let other = model.comparison == .now ? "the note now" : "the version before"
        return changes == 0 ? "The same as \(other)" : "\(changes) change\(changes == 1 ? "" : "s") from \(other)"
    }

    private var days: [(day: Date, versions: [Version])] {
        Dictionary(grouping: model.versions) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }
    private func title(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : Calendar.current.isDateInYesterday(day) ? "Yesterday" : settings.value.day(day)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                row(nil)
                ForEach(days, id: \.day) { day, versions in
                    Text(title(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.muted).padding(.horizontal, 9).padding(.top, 12).padding(.bottom, 3)
                    ForEach(versions) { row($0) }
                }
                if model.versions.isEmpty {
                    Text("No earlier versions yet. Memo saves them as you write.").font(.system(size: 12)).foregroundStyle(theme.muted).padding(9)
                }
            }.padding(8)
        }
    }
    private func row(_ version: Version?) -> some View {
        let on = model.selected == version?.id
        return Button { model.selected = version?.id } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(version.map { $0.name?.isEmpty == false ? $0.name! : settings.value.time($0.date) } ?? "Now").font(.system(size: 13, weight: version?.name?.isEmpty == false ? .medium : .regular)).lineLimit(2)
                    if let version, let name = version.name, !name.isEmpty { Text(settings.value.time(version.date)).font(.system(size: 11)).foregroundStyle(theme.muted) }
                }
                Spacer(minLength: 0)
                if version?.isKept == true { Image(systemName: "bookmark.fill").font(.system(size: 10)).foregroundStyle(theme.accent).help("Kept until you delete it") }
            }
            .padding(.horizontal, 9).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let version {
                Button("Restore") { workspace.restore(version) }
                actions(version)
            }
        }
    }
    @ViewBuilder private func actions(_ version: Version) -> some View {
        Button("Name…") { name = version.name ?? ""; model.naming = version }
        Button("Delete…") { model.deleting = version }
    }

    private struct Page: NSViewRepresentable {
        var web: WKWebView
        func makeNSView(context: Context) -> WKWebView { web }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
}
