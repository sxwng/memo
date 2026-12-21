import SwiftUI

/// A small borderless button with an icon.
struct IconButton: View {
    var symbol: String
    var help: String
    var theme: Theme
    var size: CGFloat = 13
    var on = false
    /// Off for buttons that have a label of Memo's own (see Tips).
    var systemTip = true
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(on ? theme.accent : theme.muted)
                .frame(width: size + 13, height: size + 12)
                .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(systemTip ? help : "").accessibilityLabel(help).onHover { hovering = $0 }
    }
}

struct Sidebar: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @ObservedObject var library: Library
    @ObservedObject var search: SearchModel
    @FocusState private var searching: Bool
    @State private var rootTargeted = false

    private struct Row: Identifiable { var item: Item; var depth: Int; var id: Ref { item.ref } }
    private func rows(_ items: [Item], depth: Int = 0) -> [Row] {
        items.flatMap { [Row(item: $0, depth: depth)] + ($0.ref.isFolder && workspace.expanded.contains($0.ref.path) ? rows($0.children, depth: depth + 1) : []) }
    }

    var body: some View {
        let theme = settings.theme
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Spacer()
                IconButton(symbol: "folder.badge.plus", help: "New folder", theme: theme) { workspace.perform(.newFolder) }
                IconButton(symbol: "square.and.pencil", help: "New note", theme: theme) { workspace.perform(.newNote) }
                IconButton(symbol: "sidebar.left", help: "Hide sidebar", theme: theme) { workspace.perform(.toggleSidebar) }
            }.frame(height: 38).padding(.trailing, 8)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(theme.muted)
                TextField("Search", text: $search.query).textFieldStyle(.plain).font(.system(size: 13)).focused($searching)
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
            if search.showFilters { SearchFilters(model: search, library: library, theme: theme).padding(.horizontal, 12).padding(.top, 10) }

            if search.isActive { SearchResults(model: search) } else { tree(theme) }

            HStack {
                IconButton(symbol: "gearshape", help: "Settings", theme: theme, size: 13) { workspace.showSettings = true }
                Spacer()
            }.padding(.horizontal, 8).padding(.vertical, 6)
        }
        .background(theme.side)
        .onChange(of: workspace.searchFocus) { searching = true }
    }

    private func tree(_ theme: Theme) -> some View {
        let rows = rows(library.items)
        return GeometryReader { space in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(rows) { SidebarRow(item: $0.item, depth: $0.depth, theme: theme, color: library.colors[$0.item.ref.path]) }
                    if rows.isEmpty {
                        Text("No notes yet.\nPress ⌘N to write one.").font(.system(size: 12)).foregroundStyle(theme.muted).padding(12)
                    }
                    // The empty space below the list is the top level: drop here to take something out of its folder.
                    Color.clear.frame(minHeight: max(40, space.size.height - CGFloat(rows.count) * 27 - 16)).contentShape(Rectangle())
                        .onTapGesture { workspace.selection = nil }
                        .contextMenu {
                            Button("New Note") { workspace.newNote(in: "") }
                            Button("New Folder") { workspace.newFolder(in: "") }
                            Divider()
                            Button("Show Memos in Finder") { workspace.showInFinder(.folder("")) }
                        }
                        .dropDestination(for: String.self) { tokens, _ in drop(tokens) } isTargeted: { rootTargeted = $0 }
                }
                .padding(8)
            }
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.accent, lineWidth: rootTargeted ? 2 : 0).padding(4).allowsHitTesting(false))
        }
    }
    private func drop(_ tokens: [String]) -> Bool {
        let refs = tokens.compactMap(Ref.init(token:))
        refs.forEach { workspace.move($0, into: "") }
        return !refs.isEmpty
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
        let ref = item.ref, open = workspace.expanded.contains(ref.path), current = workspace.activeTab?.path == ref.path && !ref.isFolder
        HStack(spacing: 5) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(theme.muted)
                .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 11).opacity(ref.isFolder ? 1 : 0)
            Image(systemName: ref.isFolder ? "folder.fill" : "doc.text").font(.system(size: 12))
                .foregroundStyle(ref.isFolder ? color.map { Color(hex: $0) } ?? theme.accent : theme.muted).frame(width: 17)
            Text(item.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.text)
            Spacer(minLength: 0)
            if ref.isFolder, workspace.library.secrets.contains(ref.path) {
                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(theme.muted).help("Secret: the Claude app can't see this folder")
            }
        }
        .padding(.leading, CGFloat(depth) * 15 + 4).padding(.trailing, 6).frame(height: 26)
        .background(current ? theme.selected : hovering || workspace.selection == ref ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.accent, lineWidth: targeted ? 2 : 0))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: click)
        .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.options = ref })
        .draggable(ref.token) { Label(item.name, systemImage: ref.isFolder ? "folder.fill" : "doc.text").padding(6) }
        // Dropping on a folder puts things in it; dropping on a note puts them beside it.
        .dropDestination(for: String.self) { tokens, _ in
            let refs = tokens.compactMap(Ref.init(token:))
            refs.forEach { workspace.move($0, into: ref.isFolder ? ref.path : ref.parent) }
            if ref.isFolder, !refs.isEmpty { workspace.expanded.insert(ref.path) }
            return !refs.isEmpty
        } isTargeted: { targeted = $0 && ref.isFolder }
        .popover(isPresented: Binding(get: { workspace.options == ref }, set: { if !$0, workspace.options == ref { workspace.options = nil } }), arrowEdge: .trailing) {
            ItemOptions(item: item, color: color, theme: theme)
        }
        .contextMenu {
            if ref.isFolder {
                Button("New Note Here") { workspace.newNote(in: ref.path) }
                Button("New Folder Here") { workspace.newFolder(in: ref.path) }
            } else { Button("Open in New Tab") { workspace.open(ref.path, newTab: true) } }
            Divider()
            Button(ref.isFolder ? "Rename or Change Color…" : "Rename…") { workspace.options = ref }
            Button("Show in Finder") { workspace.showInFinder(ref) }
            if ref.isFolder {
                Divider()
                let library = workspace.library, own = library.secrets.contains(ref.path)
                Button(own ? "Make Public" : "Make Secret") { library.setSecret(ref.path, !own) }.disabled(!own && library.isSecret(ref.path))
                Button("Copy Instructions for a Claude Project") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeLink.projectInstructions(for: ref.path), forType: .string)
                }.disabled(library.isSecret(ref.path))
            }
            Divider()
            Button("Move to Trash") { workspace.trash(ref) }
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private func click() {
        workspace.selection = item.ref
        if item.ref.isFolder {
            if workspace.expanded.contains(item.ref.path) { workspace.expanded.remove(item.ref.path) } else { workspace.expanded.insert(item.ref.path) }
        } else if workspace.activeTab?.path != item.ref.path { workspace.open(item.ref.path, newTab: false, focus: nil) }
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
                HStack(spacing: 7) {
                    ForEach(Settings.accents, id: \.hex) { choice in
                        let on = (color ?? settings.value.accent) == choice.hex
                        Button { workspace.library.setColor(choice.hex, for: ref.path) } label: {
                            Circle().fill(Color(hex: choice.hex)).frame(width: 17, height: 17)
                                .overlay(Circle().strokeBorder(theme.text.opacity(on ? 0.85 : 0), lineWidth: 2))
                        }.buttonStyle(.plain).help(choice.name).accessibilityLabel(choice.name)
                    }
                    ColorPicker("", selection: Binding(get: { Color(hex: color ?? settings.value.accent) }, set: { workspace.library.setColor(NSColor($0).hex, for: ref.path) }), supportsOpacity: false)
                        .labelsHidden().controlSize(.mini).help("Another color")
                }
            }
            Divider()
            if !ref.isFolder { action("Open in New Tab", "plus.square.on.square") { workspace.open(ref.path, newTab: true) } }
            action("Show in Finder", "folder") { workspace.showInFinder(ref) }
            action("Move to Trash", "trash") { workspace.trash(ref) }
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                Text("Created \(settings.value.dayAndTime(item.created))")
                Text("Last modified \(settings.value.dayAndTime(item.modified))")
            }.font(.system(size: 11)).foregroundStyle(.secondary)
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
        Button { workspace.options = nil; run() } label: { Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
    }
}
