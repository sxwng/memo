import SwiftUI

struct Sidebar: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var library: Library
    @ObservedObject var search: SearchModel
    @FocusState private var searching: Bool
    @State private var rootTargeted = false

    private struct Row: Identifiable { var item: Item; var depth: Int; var id: Ref { item.ref } }
    private func rows(_ items: [Item], depth: Int = 0) -> [Row] {
        workspace.sorting.sort(items).filter { !library.archived.contains($0.ref.file) }.flatMap { [Row(item: $0, depth: depth)] + ($0.ref.isFolder && workspace.expanded.contains($0.ref.path) ? rows($0.children, depth: depth + 1) : []) }
    }

    var body: some View {
        let theme = settings.theme
        VStack(spacing: 0) {
            SidebarTop(tips: workspace.tips, theme: theme).zIndex(1) // its labels hang over the search field
            searchBox(theme)
            GeometryReader { space in
                let title = SidebarSection<EmptyView>.height, outline = workspace.showsOutlinePart, both = workspace.notesOpen && workspace.outlineOpen
                let stars = workspace.showsStarredPart ? workspace.starredItems : [], starred = StarredList.height(stars.count, in: space.size.height)
                // What the notes and the outline share.
                let room = space.size.height - (outline ? 2 : 1) * title - (stars.isEmpty ? 0 : title + (workspace.starredOpen ? starred : 0))
                VStack(spacing: 0) {
                    if !stars.isEmpty {
                        SidebarSection(title: "Starred", open: $workspace.starredOpen, theme: theme) { EmptyView() }
                        if workspace.starredOpen { StarredList(items: stars, theme: theme).frame(height: starred) }
                    }
                    SidebarSection(title: "Notes", open: $workspace.notesOpen, theme: theme) {
                        if !search.isActive { SortMenu(sorting: $workspace.sorting, theme: theme) }
                    }.overlay(alignment: .top) { if !stars.isEmpty { Color.clear.frame(height: 1).ruled(.top, theme) } }
                    if workspace.notesOpen { notes(theme).frame(maxHeight: .infinity) }
                    if outline {
                        SidebarSection(title: "Outline", open: $workspace.outlineOpen, theme: theme) { EmptyView() }
                            .ruled(.top, theme)
                            .overlay(alignment: .top) { if both { SectionGrip(height: $workspace.outlineHeight, most: max(60, room - 120)) } }
                        if workspace.outlineOpen {
                            OutlineList(theme: theme).frame(height: both ? min(max(60, workspace.outlineHeight), max(60, room - 120)) : nil)
                                .frame(maxHeight: both ? nil : .infinity, alignment: .top)
                        }
                    }
                    if !workspace.notesOpen && !(outline && workspace.outlineOpen) { Spacer(minLength: 0) }
                }
            }.padding(.top, 6)
            HStack {
                IconButton(symbol: "gearshape", help: "Settings", theme: theme, size: 13) { workspace.showSettings = true }
                Spacer()
            }.padding(.horizontal, 8).frame(height: bottomBarHeight).ruled(.top, theme)
        }
        .background(theme.side)
        .onChange(of: workspace.searchFocus) { searching = true }
    }

    @ViewBuilder private func searchBox(_ theme: Theme) -> some View {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(theme.muted)
                TextField("Search", text: $search.query, prompt: Text("")).textFieldStyle(.plain).font(.system(size: 13)).focused($searching)
                    // Not the field's own placeholder: macOS draws that too pale to read.
                    .overlay(alignment: .leading) { if search.query.isEmpty { Text("Search").font(.system(size: 13)).foregroundStyle(theme.muted).allowsHitTesting(false).accessibilityHidden(true) } }
                    .onExitCommand { search.clear(); searching = false }
                if search.isActive {
                    Button { search.clear() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(theme.muted) }.buttonStyle(.plain).help("Clear search")
                }
                Button { search.showFilters.toggle() } label: {
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11, weight: .medium)).foregroundStyle(search.isFiltering || search.showFilters ? theme.accent : theme.muted)
                }.buttonStyle(.plain).help("Filter by type, folder or date")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(theme.hover, in: RoundedRectangle(cornerRadius: 7)).padding(.horizontal, 10)
            .onChange(of: search.query) { if !search.query.isEmpty { workspace.notesOpen = true } }
            if search.showFilters { SearchFilters(model: search, library: library, links: workspace.links, theme: theme).padding(.horizontal, 12).padding(.top, 10) }
    }
    @ViewBuilder private func notes(_ theme: Theme) -> some View {
        if search.isActive { SearchResults(model: search) } else { tree(theme) }
    }

    private func tree(_ theme: Theme) -> some View {
        let rows = rows(library.items)
        return GeometryReader { space in
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { SidebarRow(item: $0.item, depth: $0.depth, theme: theme, color: library.colors[$0.item.ref.path]) }
                    if rows.isEmpty {
                        Text(library.archived.isEmpty ? "No notes yet.\nPress ⌘N to write one." : "Everything is archived.\nPress ⌘N to write a new note.").note(theme).padding(12)
                    }
                    // The empty space below the list is the top level: drop here to take something out of its folder.
                    Color.clear.frame(minHeight: max(40, space.size.height - CGFloat(rows.count) * 27 - 10)).contentShape(Rectangle())
                        .onTapGesture { workspace.selection = nil }
                        .contextMenu {
                            Button("New Note") { workspace.newNote(in: "") }
                            Button("New Folder") { workspace.newFolder(in: "") }
                            Button("Add PDF…") { workspace.addPDFs(to: "") }
                            Divider()
                            if !library.archived.isEmpty { Button(Command.archive.title) { workspace.perform(.archive) } }
                            Button("Show Memos in Finder") { workspace.showInFinder(.folder("")) }
                        }
                        .dropDestination(for: Dropped.self) { things, _ in workspace.drop(things, into: "") } isTargeted: { rootTargeted = $0 }
                }
                .padding(EdgeInsets(top: 2, leading: 8, bottom: 8, trailing: 8))
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: rootTargeted ? 2 : 0).padding(4).allowsHitTesting(false))
            // A moment later, when the folders around it have opened.
            .onChange(of: workspace.scrollTo, initial: true) {
                guard let ref = workspace.scrollTo else { return }
                DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.14)) { scroll.scrollTo(ref, anchor: .top) }; workspace.scrollTo = nil }
            } }
        }
    }
}

/// The buttons above the sidebar.
private struct SidebarTop: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var tips: Tips
    var theme: Theme

    var body: some View {
        HStack(spacing: 2) {
            Spacer()
            BarButton(id: "sidebar.newFolder", symbol: "folder.badge.plus", command: .newFolder, tips: tips, theme: theme)
            BarButton(id: "sidebar.newNote", symbol: "square.and.pencil", command: .newNote, tips: tips, theme: theme)
            BarButton(id: "sidebar.hide", symbol: "sidebar.left", command: .toggleSidebar, title: "Hide Sidebar", tips: tips, theme: theme)
        }.padding(.trailing, 8).frame(height: 38).tipLabels(tips, theme)
    }
}

/// A button for a command, with a label of Memo's own that shows its shortcut.
struct BarButton: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    var id: String, symbol: String, command: Command
    var title: String?
    var size: CGFloat = 13
    var tips: Tips
    var theme: Theme

    var body: some View {
        IconButton(symbol: symbol, help: title ?? command.title, theme: theme, size: size, systemTip: false) { tips.dismiss(); workspace.perform(command) }
            .tip(id, [TipLine(command, settings, title: title)], tips)
    }
}

/// The title of a part of the sidebar, which folds it away or brings it back, with what else belongs on its line.
struct SidebarSection<Extra: View>: View {
    var title: String
    @Binding var open: Bool
    var theme: Theme
    var extra: Extra
    init(title: String, open: Binding<Bool>, theme: Theme, @ViewBuilder extra: () -> Extra) { self.title = title; _open = open; self.theme = theme; self.extra = extra() }
    static var height: CGFloat { 28 }
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.14)) { open.toggle() } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                    Text(title).font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 0)
                }.foregroundStyle(hovering ? theme.text : theme.muted).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .help(open ? "Hide \(title.lowercased())" : "Show \(title.lowercased())")
            .accessibilityLabel(title).accessibilityValue(open ? "shown" : "hidden").accessibilityAddTraits(.isHeader)
            if open { extra }
        }.padding(.leading, 12).padding(.trailing, 10).frame(height: Self.height).contextMenu { SidebarParts() } // its right edge is the search field's
    }
}

/// Lies on the line between the notes and the outline, to drag it and give one more room.
struct SectionGrip: View {
    @EnvironmentObject var workspace: Workspace
    @Binding var height: Double
    var most: CGFloat
    @State private var start: Double?

    var body: some View {
        Color.clear.frame(height: 7).frame(maxWidth: .infinity).contentShape(Rectangle()).offset(y: -3)
            .onHover { if $0 { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? min(height, Double(most))
                    start = from
                    height = min(Double(most), max(60, from - drag.translation.height))
                }
                .onEnded { _ in start = nil; workspace.remember() })
            .accessibilityHidden(true)
    }
}

/// The open note's headings. A click goes to one; the one you are at is marked.
struct OutlineList: View {
    @EnvironmentObject var workspace: Workspace
    var theme: Theme

    var body: some View {
        if let editor = workspace.active, workspace.history == nil { Headings(editor: editor, theme: theme) } else {
            Text(workspace.history == nil ? "Open a note to see its headings." : "Close the version history to see the note's headings.").note(theme)
                .padding(.horizontal, 20).padding(.vertical, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private struct Headings: View {
        @ObservedObject var editor: EditorController
        var theme: Theme
        var body: some View {
            let items = editor.outline
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        // Each level is indented once below the nearest heading above it of a higher level.
                        ForEach(Array(levels(items).enumerated()), id: \.offset) { i, level in
                            HeadingRow(title: items[i].title, level: level, on: i == editor.outlineAt, theme: theme) { editor.goToHeading(i) }.id(i)
                        }
                        if items.isEmpty {
                            Text("This note has no headings yet. Start a line with # and a space to make one.").note(theme).padding(.horizontal, 12).padding(.vertical, 4)
                        }
                    }.padding(.horizontal, 8).padding(.bottom, 8)
                }
                .onChange(of: editor.outlineAt) { if editor.outlineAt >= 0 { withAnimation(.easeOut(duration: 0.12)) { scroll.scrollTo(editor.outlineAt) } } }
            }
        }
        private func levels(_ items: [OutlineItem]) -> [Int] {
            var above: [Int] = []
            return items.map { item in
                while let last = above.last, last >= item.depth { above.removeLast() }
                defer { above.append(item.depth) }
                return above.count
            }
        }
    }

    private struct HeadingRow: View {
        var title: String, level: Int, on: Bool, theme: Theme, go: () -> Void
        @State private var hovering = false
        var body: some View {
            Button(action: go) {
                Text(title).font(.system(size: 13, weight: level == 0 ? .medium : .regular)).foregroundStyle(on ? theme.accentWords : level == 0 ? theme.text : theme.muted)
                    .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, CGFloat(level) * 14 + 8).padding(.trailing, 6).padding(.vertical, 4)
                    .background(on ? theme.selected : hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

/// Says how the notes are sorted, and changes it.
struct SortMenu: View {
    @Binding var sorting: Sorting
    var theme: Theme
    @State private var hovering = false

    var body: some View {
        Menu {
            Picker("Sort by", selection: Binding(get: { sorting.order }, set: { if $0 != sorting.order { sorting = Sorting(order: $0) } })) {
                ForEach(Sorting.Order.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.inline)
            Picker("Direction", selection: $sorting.reversed) {
                ForEach([false, true], id: \.self) { Text(sorting.order.direction(reversed: $0)).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 4) {
                Text(sorting.order.label).font(.system(size: 11))
                Image(systemName: sorting.goesUp ? "arrow.up" : "arrow.down").font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(theme.muted).padding(.horizontal, 8).frame(height: 20)
            .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .onHover { hovering = $0 }
        .help("Sorted by \(sorting.order.label.lowercased()), \(sorting.order.direction(reversed: sorting.reversed)). Click to change.")
        .accessibilityLabel("Sorted by \(sorting.order.label.lowercased()), \(sorting.order.direction(reversed: sorting.reversed))")
    }
}

struct SidebarRow: View {
    @EnvironmentObject var workspace: Workspace
    var item: Item
    var depth: Int
    var theme: Theme
    var color: String?
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let ref = item.ref, open = workspace.expanded.contains(ref.path), current = ref.kind == .note && workspace.activeTab?.path == ref.path
        let beside = ref.kind == .document && workspace.shownDocument == ref.path
        HStack(spacing: 5) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.muted)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 11).opacity(ref.isFolder ? 1 : 0)
            Image(systemName: ref.kind.symbol).font(.system(size: 12))
                .foregroundStyle(ref.isFolder ? color.map(theme.visible) ?? theme.accent : beside ? theme.accent : theme.muted).frame(width: 17)
            Text(item.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.text)
            Spacer(minLength: 0)
            if workspace.library.isStarred(ref) { Image(systemName: "star.fill").font(.system(size: 8.5)).foregroundStyle(theme.muted).help("Starred").accessibilityLabel("Starred") }
            if ref.kind == .document { Text("PDF").font(.system(size: 9.5, weight: .medium)).foregroundStyle(theme.muted) }
            if ref.isFolder, workspace.library.secrets.contains(ref.path) {
                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(theme.muted).help("Secret: the Claude app can't see this folder")
            }
        }
        .padding(.leading, CGFloat(depth) * 15 + 4).padding(.trailing, 6).frame(height: 26)
        .background(current || beside && workspace.active == nil ? theme.selected : hovering || workspace.selection == ref ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.accent, lineWidth: targeted ? 2 : 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: click)
        .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.showOptions(ref) })
        .draggable(ref.token) { Label(item.name, systemImage: ref.kind.symbol).padding(6) }
        // Dropping on a folder puts things in it; dropping on a note puts them beside it.
        .dropDestination(for: Dropped.self) { things, _ in
            let dropped = workspace.drop(things, into: ref.isFolder ? ref.path : ref.parent)
            if ref.isFolder, dropped { workspace.expanded.insert(ref.path) }
            return dropped
        } isTargeted: { targeted = $0 && ref.isFolder }
        .popover(isPresented: workspace.optionsShown(ref), arrowEdge: .trailing) {
            ItemOptions(item: item, color: color, theme: theme)
        }
        .contextMenu { ItemMenu(item: item) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private func click() {
        workspace.selection = item.ref
        if item.ref.isFolder {
            if workspace.expanded.contains(item.ref.path) { workspace.expanded.remove(item.ref.path) } else { workspace.expanded.insert(item.ref.path) }
        } else if item.ref.kind == .document { workspace.showDocument(item.ref.path) }
        else if workspace.activeTab?.path != item.ref.path { workspace.open(item.ref.path, newTab: false, focus: nil) }
    }
}

/// What a right-click on a note, folder or PDF offers, among the notes or under Starred.
struct ItemMenu: View {
    @EnvironmentObject var workspace: Workspace
    var item: Item
    var starred = false

    var body: some View {
        let ref = item.ref
        Group {
            if ref.isFolder {
                Button("New Note Here") { workspace.newNote(in: ref.path) }
                Button("New Folder Here") { workspace.newFolder(in: ref.path) }
                Button("Add PDF…") { workspace.addPDFs(to: ref.path) }
                let unfiled = Workspace.unfiled(in: item)
                if !unfiled.isEmpty { Button(unfiled.count == 1 ? "Move PDF to docs" : "Move \(unfiled.count) PDFs to docs") { workspace.fileDocuments(unfiled) } }
                let images = workspace.library.looseImages(in: ref.path).count
                if images > 0 { Button(images == 1 ? "Move Image to Image Storage" : "Move \(images) Images to Image Storage") { workspace.fileImages(in: ref.path) } }
            } else if ref.kind == .document {
                Button("Open") { workspace.showDocument(ref.path) }
                Button("Replace with Another PDF…") { workspace.replaceDocument(ref.path) }
            } else {
                Button("Open in New Tab") { workspace.open(ref.path, newTab: true) }
                Button("Export as PDF…") { workspace.exportPDF(ref.path) }
            }
            Divider()
            Button(ref.isFolder ? "Rename or Change Color…" : "Rename…") { workspace.showOptions(ref, starred: starred) }
            Button("Show in Finder") { workspace.showInFinder(ref) }
            if ref.isFolder {
                Divider()
                let library = workspace.library, own = library.secrets.contains(ref.path)
                Button(own ? "Make Public" : "Make Secret") { library.setSecret(ref.path, !own) }.disabled(!own && library.isSecret(ref.path))
                Button("Copy Instructions for a Claude Project") { NSPasteboard.put(ClaudeLink.projectInstructions(for: ref.path)) }.disabled(library.isSecret(ref.path))
            }
            Divider()
            Button(workspace.library.isStarred(ref) ? "Unstar" : "Star") { workspace.toggleStar(ref) }
            Button("Archive") { workspace.archive(ref) }
            Button("Move to Trash") { workspace.trash(ref) }
        }
    }
}

/// What a double-click on a note or folder offers.
struct ItemOptions: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    var item: Item
    var color: String?
    var theme: Theme
    @State private var name = ""
    @FocusState private var naming: Bool

    var body: some View {
        let ref = item.ref
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($naming).onSubmit(rename)
            if ref.isFolder {
                AccentSlider(label: "Folder color", theme: theme, hex: Binding(get: { color ?? settings.value.accent }, set: { workspace.library.setColor($0, for: ref.path) }))
            }
            Divider()
            if ref.kind == .note { action("Open in New Tab", "plus.square.on.square") { workspace.open(ref.path, newTab: true) } }
            action("Show in Finder", "folder") { workspace.showInFinder(ref) }
            action(workspace.library.isStarred(ref) ? "Unstar" : "Star", workspace.library.isStarred(ref) ? "star.slash" : "star") { workspace.toggleStar(ref) }
            action("Archive", "archivebox") { workspace.archive(ref) }
            action("Move to Trash", "trash") { workspace.trash(ref) }
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                Text("Created \(settings.value.dayAndTime(item.created))")
                Text("Last modified \(settings.value.dayAndTime(item.modified))")
            }.font(.system(size: 11)).foregroundStyle(theme.muted)
        }
        .padding(14).frame(width: 260)
        .onAppear { name = item.name; DispatchQueue.main.async { naming = true } }
        .onDisappear { if workspace.library.exists(ref) { rename() } }
    }
    private func rename() {
        let fresh = name.trimmingCharacters(in: .whitespaces)
        if workspace.options == item.ref { workspace.options = nil } // another item's options may already be open
        if !fresh.isEmpty, fresh != item.name { name = item.name; workspace.rename(item.ref, to: fresh) }
    }
    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { workspace.options = nil; run() } label: { Label(title, systemImage: symbol).labelStyle(ListedLabel()).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}
