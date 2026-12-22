import SwiftUI
import WebKit

struct RootView: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var library: Library
    @State private var startWidth: Double?
    @State private var versionName = ""

    var body: some View {
        let theme = settings.theme
        Group {
            if let problem = library.problem { trouble(problem, theme) } else {
                HStack(spacing: 0) {
                    if workspace.sidebarVisible {
                        Sidebar(library: library, search: workspace.search).frame(width: workspace.sidebarWidth)
                        Rectangle().fill(theme.line).frame(width: 1).overlay(grip)
                            .zIndex(1)
                    }
                    VStack(spacing: 0) {
                        TabBar(tips: workspace.tips, theme: theme).zIndex(2)
                        if let editor = workspace.active, workspace.history == nil { FormatBar(editor: editor, tips: workspace.tips, theme: theme).zIndex(1) } // the bars' labels hang over what is below
                        beside(theme) {
                            EditorStack(workspace: workspace, active: workspace.history == nil ? workspace.activeID : nil, count: workspace.tabs.count, paths: workspace.tabs.map(\.path))
                            if workspace.active == nil { welcome(theme) }
                            if let history = workspace.history { HistoryView(model: history, theme: theme).id(ObjectIdentifier(history)) }
                        }
                        if let editor = workspace.active, workspace.history == nil { StatusBar(editor: editor, library: library, theme: theme) }
                    }.background(theme.page)
                }
            }
        }
        .foregroundStyle(theme.text).tint(theme.accent)
        .background(theme.page)
        .overlay(alignment: .bottom) { if let notice = workspace.notice { NoticeView(notice: notice, theme: theme).padding(.bottom, 38).transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: workspace.notice?.id)
        .ignoresSafeArea()
        .alert("Save a version of this note", isPresented: $workspace.savingVersion) {
            TextField("Name (optional)", text: $versionName)
            Button("Save") { workspace.saveVersion(name: versionName); versionName = "" }
            Button("Cancel", role: .cancel) { versionName = "" }
        } message: { Text("It is kept until you delete it. ") + Text("\(settings.hotkey(.history).key.isEmpty ? "File → Version History" : settings.hotkey(.history).label) shows all versions.") }
        .sheet(isPresented: $workspace.showSettings) { SettingsView().environmentObject(workspace).environmentObject(settings) }
    }

    /// The note, or what is there in its place, with the PDF at its right. With no note open, the PDF has all the room.
    private func beside(_ theme: Theme, @ViewBuilder _ note: @escaping () -> some View) -> some View {
        GeometryReader { space in
            let document = workspace.shownDocument, alone = workspace.active == nil
            let width = document == nil ? 0 : alone ? space.size.width : DocumentGrip.width(workspace.documentShare, of: space.size.width)
            HStack(spacing: 0) {
                ZStack(content: note).frame(width: max(0, space.size.width - width)).clipped()
                if let document {
                    DocumentPane(documents: workspace.documents, search: workspace.documentSearch, path: document, note: workspace.activeTab?.path, theme: theme).frame(width: width)
                        .overlay(alignment: .leading) { if !alone { Rectangle().fill(theme.line).frame(width: 1).overlay(DocumentGrip(total: space.size.width)) } }
                }
            }
        }
    }
    private var grip: some View {
        Color.clear.frame(width: 9).contentShape(Rectangle())
            .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = startWidth ?? workspace.sidebarWidth
                    startWidth = start
                    workspace.sidebarWidth = min(480, max(190, start + drag.translation.width))
                }
                .onEnded { _ in startWidth = nil; workspace.remember() })
    }
    private func welcome(_ theme: Theme) -> some View {
        VStack(spacing: 12) {
            Text("No note is open").font(.system(size: 15, weight: .medium))
            Button("New Note") { workspace.perform(.newNote) }.buttonStyle(AccentButton(theme: theme))
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.page)
            .dropDestination(for: Dropped.self) { things, _ in workspace.drop(things, into: "") }
    }
    private func trouble(_ text: String, _ theme: Theme) -> some View {
        VStack(spacing: 14) {
            Text(text).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button("Try Again") { library.open() }.buttonStyle(AccentButton(theme: theme))
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TabBar: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var tips: Tips
    var theme: Theme

    var body: some View {
        HStack(spacing: 4) {
            if !workspace.sidebarVisible { BarButton(id: "tabs.sidebar", symbol: "sidebar.left", command: .toggleSidebar, title: "Show Sidebar", tips: tips, theme: theme) }
            GeometryReader { space in
                let room = max(0, space.size.width - 28) // beside the + button
                let full = workspace.tabs.map { TabWidths.full(Ref.note($0.path).name, on: $0.id == workspace.activeID) }
                let widths = TabWidths.fit(full, active: workspace.tabs.firstIndex { $0.id == workspace.activeID }, in: room)
                HStack(spacing: TabWidths.gap) {
                    ScrollViewReader { scroll in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: TabWidths.gap) {
                                ForEach(Array(zip(workspace.tabs, zip(widths, full))), id: \.0.id) { tab, width in
                                    TabButton(tab: tab, narrow: width.0 < width.1, theme: theme).frame(width: width.0).id(tab.id)
                                }
                            }
                        }
                        .frame(width: min(room, TabWidths.total(widths)))
                        .onChange(of: [workspace.activeID.map(\.uuidString) ?? "", "\(widths)", "\(room)"]) { if let id = workspace.activeID { scroll.scrollTo(id) } }
                    }
                    BarButton(id: "tabs.newNote", symbol: "plus", command: .newNote, size: 12, tips: tips, theme: theme)
                }.frame(maxHeight: .infinity)
            }
        }
        .padding(.leading, workspace.sidebarVisible ? 8 : 82).padding(.trailing, 8).frame(height: 38)
        .background(theme.side)
        .ruled(.bottom, theme)
        .tipLabels(tips, theme)
    }
}

/// How wide the tabs are. When they don't all fit, the open one keeps its size and the widest of the others shrink
/// first, so short names stay readable longest. Past the least width the row scrolls.
enum TabWidths {
    static let gap: CGFloat = 3, least: CGFloat = 46, most: CGFloat = 200

    static func full(_ name: String, on: Bool) -> CGFloat {
        let text = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: on ? .medium : .regular)]).width
        return min(most, ceil(text) + 1 + 37) // and the space around it and the close button
    }
    static func total(_ widths: [CGFloat]) -> CGFloat { widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1)) }

    static func fit(_ full: [CGFloat], active: Int?, in room: CGFloat) -> [CGFloat] {
        guard total(full) > room else { return full }
        let others = full.indices.filter { $0 != active }
        var left = room - gap * CGFloat(full.count - 1) - (active.map { full[$0] } ?? 0), cap = least
        // The widest a tab may be: the narrow ones keep their size, and the rest share what is left.
        for (n, i) in others.sorted(by: { full[$0] < full[$1] }).enumerated() {
            let share = (left / CGFloat(others.count - n)).rounded(.down)
            if full[i] > share { cap = max(least, share); break }
            left -= full[i]
        }
        return full.indices.map { $0 == active ? full[$0] : min(full[$0], cap) }
    }
}

struct TabButton: View {
    @EnvironmentObject var workspace: Workspace
    var tab: Workspace.Tab
    /// Smaller than its name needs: the name has all the room until the pointer is there and the close button shows.
    var narrow = false
    var theme: Theme
    @State private var hovering = false

    var body: some View {
        let on = workspace.activeID == tab.id
        HStack(spacing: 5) {
            Text(Ref.note(tab.path).name).font(.system(size: 12.5, weight: on ? .medium : .regular)).lineLimit(1).foregroundStyle(on ? theme.text : theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if on || hovering || !narrow {
                Button { workspace.close(tab.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(theme.muted).frame(width: 16, height: 16).contentShape(Rectangle())
                }.buttonStyle(.plain).opacity(on || hovering ? 1 : 0).help("Close tab").accessibilityLabel("Close \(Ref.note(tab.path).name)")
            }
        }
        .padding(.leading, narrow ? 8 : 11).padding(.trailing, 5).frame(height: 27)
        .background(on ? theme.page : hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.line, lineWidth: on ? 1 : 0))
        .background(OpenTabPlace(workspace: workspace, on: on))
        .contentShape(Rectangle()).onTapGesture { workspace.activate(tab.id) }.onHover { hovering = $0 }
        .popover(isPresented: Binding(get: { workspace.exporting?.tab == tab.id }, set: { if !$0, workspace.exporting?.tab == tab.id { workspace.cancelExport() } }), arrowEdge: .bottom) {
            ExportOptions(title: Ref.note(tab.path).name, theme: theme)
        }
        .help(tab.path.replacingOccurrences(of: "/", with: " › "))
        .contextMenu {
            Button("Close Tab") { workspace.close(tab.id) }
            Button("Close Other Tabs") { workspace.tabs.filter { $0.id != tab.id }.forEach { workspace.close($0.id) } }
            Divider()
            Button("Export as PDF…") { workspace.exportPDF(tab.path) }
            Button("Show in Finder") { workspace.showInFinder(.note(tab.path)) }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Buttons for the formatting most notes need, so the symbols don't have to be remembered.
struct FormatBar: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var editor: EditorController
    @ObservedObject var tips: Tips
    var theme: Theme
    @State private var choosingColor = false

    private static let headings: [Command] = [.body, .heading1, .heading2, .heading3, .quote]
    private static let blocks: [Command] = [.codeBlock, .terminal, .graph, .diagram]
    private static let groups: [[(Command, String)]] = [
        [(.bold, "bold"), (.italic, "italic"), (.underline, "underline"), (.highlight, "highlighter"), (.strike, "strikethrough")],
        [(.bullets, "list.bullet"), (.numbers, "list.number"), (.checkbox, "checkmark.square")],
        [(.link, "link"), (.table, "tablecells"), (.math, "function")],
    ]

    var body: some View {
        HStack(spacing: 1) {
            Menu {
                ForEach(Self.headings, id: \.self, content: menuItem)
                Divider()
                ForEach([Command.fold, .foldAll], id: \.self) { command in Button(command.title) { workspace.perform(command) } }
            } label: { Image(systemName: "textformat.size").font(.system(size: 13)) }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Headings").padding(.horizontal, 4)
                .tip("headings", Self.headings.map { TipLine($0, settings) }, tips)
            ForEach(Self.groups.indices, id: \.self) { i in
                Rectangle().fill(theme.line).frame(width: 1, height: 16).padding(.horizontal, 5)
                ForEach(Self.groups[i], id: \.0) { command, symbol in
                    button(command, symbol)
                    if command == .highlight { highlightColors }
                }
            }
            // Code, terminals, graphs and diagrams: blocks of their own, in one menu.
            Menu { ForEach(Self.blocks, id: \.self, content: menuItem) } label: { Image(systemName: "square.stack.3d.up").font(.system(size: 12.5)) }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Insert a block").padding(.horizontal, 4)
                .disabled(!workspace.canPerform(.codeBlock))
                .tip("blocks", Self.blocks.map { TipLine($0, settings) }, tips)
            Spacer(minLength: 8)
            if editor.isRunning { button(.stop, "stop.fill", on: true) }
            button(.history, "clock.arrow.circlepath")
            // These open what is below them. A folder without PDFs has no use for the first.
            if workspace.shownDocument != nil || workspace.documents.has(editor.path) { button(.document, Ref.Kind.document.symbol, on: workspace.shownDocument != nil) }
            if settings.value.definitions { button(.definitions, "character.book.closed", on: workspace.definitionsShown) }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .ruled(.bottom, theme)
        .tipLabels(tips, theme)
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in tips.dismiss() }
    }
    private var highlightColors: some View {
        Button { tips.dismiss(); choosingColor.toggle() } label: { Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold)).foregroundStyle(theme.muted).frame(width: 13, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!workspace.canPerform(.highlight)).help("Highlight color").accessibilityLabel("Highlight color")
            // The color the button uses.
            .background(alignment: .bottomLeading) { Capsule().fill(Color(hex: settings.value.highlightColor.markHex)).frame(width: 13, height: 2.5).offset(x: -19, y: -1).allowsHitTesting(false) }
            .popover(isPresented: $choosingColor, arrowEdge: .bottom) {
                HighlightColors(theme: theme, current: settings.value.highlightColor) { choosingColor = false; workspace.highlight($0) }
            }
    }
    /// A command in one of the bar's menus, with its shortcut.
    private func menuItem(_ command: Command) -> some View {
        Button(command.title) { workspace.perform(command) }
            .keyboardShortcut(settings.hotkey(command).shortcut)
    }
    private func button(_ command: Command, _ symbol: String, on: Bool = false) -> some View {
        IconButton(symbol: symbol, help: command.title, theme: theme, size: 12.5, on: on, systemTip: false) { tips.dismiss(); workspace.perform(command) }
            .tip(command.rawValue, [TipLine(command, settings)], tips)
    }
}

struct StatusBar: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var editor: EditorController
    @ObservedObject var library: Library
    var theme: Theme

    var body: some View {
        let stats = editor.stats, s = settings.value
        HStack(spacing: 12) {
            if !editor.languages.isEmpty || stats.hasCode {
                Menu {
                    Button(Command.runAll.title) { workspace.perform(.runAll) }
                        .keyboardShortcut(settings.hotkey(.runAll).shortcut)
                    Button("Restart Code Session") { workspace.perform(.restart) }.disabled(editor.languages.isEmpty)
                } label: {
                    Text(editor.languages.isEmpty ? "Code" : "\(editor.languages.joined(separator: ", ")) \(editor.isRunning ? "running" : "ready")").font(.system(size: 11))
                }.menuStyle(.borderlessButton).fixedSize().help("Imports and variables are kept until this note is closed\(Settings.idleTime(s.codeIdleMinutes).map { " or left alone for \($0)" } ?? "")")
            }
            if let root = library.archivedRoot(of: .note(editor.path)) {
                Menu { Button("Unarchive “\(root.name)”") { workspace.unarchive(root) } } label: { Text("Archived").font(.system(size: 11)) }
                    .menuStyle(.borderlessButton).fixedSize().help("This note isn’t in the sidebar")
            }
            LinkedFrom(links: workspace.links, path: editor.path, theme: theme)
            Spacer()
            if s.showWords { Text(count(stats.words, stats.selectedWords, "word")) }
            if s.showCharacters { Text(count(stats.characters, stats.selectedCharacters, "character")) }
        }
        .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.muted).padding(.horizontal, 14).frame(height: bottomBarHeight)
        .ruled(.top, theme)
    }
    private func count(_ all: Int, _ selected: Int?, _ noun: String) -> String {
        let total = "\(all.formatted()) \(noun)\(all == 1 ? "" : "s")"
        return selected.map { "\($0.formatted()) of \(total)" } ?? total
    }
}

struct NoticeView: View {
    @EnvironmentObject var workspace: Workspace
    var notice: Notice
    var theme: Theme
    var body: some View {
        HStack(spacing: 12) {
            Text(notice.text).font(.system(size: 12.5)).lineLimit(3)
            if let action = notice.action { Button(action.label) { action.run(); workspace.notice = nil }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(theme.accentWords) }
            Button { workspace.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(theme.muted) }.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 9).frame(maxWidth: 560)
        .background(theme.side, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line)).shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Keeps every open note's page alive and shows the active one.
struct EditorStack: NSViewRepresentable {
    var workspace: Workspace
    var active: UUID?
    var count: Int
    var paths: [String]

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        let pages = workspace.editors
        for old in view.subviews where !pages.values.contains(where: { $0.web === old }) { old.removeFromSuperview() }
        for (id, editor) in pages {
            if editor.web.superview !== view {
                editor.web.frame = view.bounds
                editor.web.autoresizingMask = [.width, .height]
                view.addSubview(editor.web)
            }
            editor.web.isHidden = id != active
        }
    }
}
