import SwiftUI

extension Workspace {
    /// What the sidebar lists under Starred. What is archived, or gone for now, keeps its star and place but doesn't show.
    var starredItems: [Item] {
        guard !library.starred.isEmpty else { return [] }
        let all = Dictionary(library.all.map { ($0.ref.file, $0) }, uniquingKeysWith: { a, _ in a })
        return library.starred.compactMap { all[$0] }.filter { library.archivedRoot(of: $0.ref) == nil }
    }
    func toggleStar(_ ref: Ref) { if library.isStarred(ref) { library.unstar(ref) } else { library.star(ref) } }

    /// Puts what was dragged above another starred thing, or last. Something without a star gets one. Its file stays where it is.
    func dropStar(_ things: [Dropped], before place: Ref?) -> Bool {
        let refs = things.compactMap { thing -> Ref? in if case .row(let token) = thing { Ref(token: token) } else { nil } }.filter { library.exists($0) }
        for ref in refs { library.star(ref, before: place) }
        return !refs.isEmpty
    }

    /// Opens something starred. A folder opens in the list of notes, where what is in it shows.
    func openStarred(_ ref: Ref) {
        switch ref.kind {
        case .note: if activeTab?.path != ref.path { open(ref.path, newTab: false, focus: nil) } else { selection = ref }
        case .document: selection = ref; showDocument(ref.path)
        case .folder:
            search.clear()
            notesOpen = true
            reveal(ref)
            expanded.insert(ref.path)
            selection = ref
            scrollTo = ref
        }
    }
}

/// The parts of the sidebar that can be left out. The notes always stay.
enum SidebarPart: String, CaseIterable {
    case starred = "Starred", outline = "Outline"
    /// For Settings and the setup window.
    var about: String { switch self { case .starred: "Notes, folders and PDFs you star, at the top. It appears once you star something."; case .outline: "The open note's headings, below your notes. Click one to go to it." } }
    var shown: ReferenceWritableKeyPath<Workspace, Bool> { switch self { case .starred: \.showsStarredPart; case .outline: \.showsOutlinePart } }
}

/// What a right-click on the title of a part offers.
struct SidebarParts: View {
    @EnvironmentObject var workspace: Workspace
    var body: some View {
        Section("Show in Sidebar") {
            ForEach(SidebarPart.allCases, id: \.self) { Toggle($0.rawValue, isOn: workspace.shows($0)) }
        }
    }
}
extension Workspace {
    func shows(_ part: SidebarPart) -> Binding<Bool> { Binding(get: { self[keyPath: part.shown] }, set: { self[keyPath: part.shown] = $0 }) }
}

/// The starred notes, folders and PDFs, in the order they were dragged to.
struct StarredList: View {
    @EnvironmentObject var workspace: Workspace
    var items: [Item]
    var theme: Theme
    @State private var last = false
    private static let row: CGFloat = 27, end: CGFloat = 10

    /// As high as its rows, but never so high that the notes have no room.
    static func height(_ count: Int, in space: CGFloat) -> CGFloat { min(CGFloat(count) * row + end, max(3 * row + end, space * 0.35)) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    StarredRow(item: item, theme: theme, color: workspace.library.colors[item.ref.path]).padding(.bottom, 1)
                }
                Color.clear.frame(height: Self.end).contentShape(Rectangle())
                    .overlay(alignment: .top) { DropLine(on: last, theme: theme) }
                    .dropDestination(for: Dropped.self) { things, _ in workspace.dropStar(things, before: nil) } isTargeted: { last = $0 }
            }.padding(.horizontal, 8)
        }.scrollBounceBehavior(.basedOnSize)
    }
}

private struct DropLine: View {
    var on: Bool, theme: Theme
    var body: some View { Capsule().fill(theme.accent).frame(height: 2).padding(.horizontal, 4).offset(y: -1.5).opacity(on ? 1 : 0).allowsHitTesting(false) }
}

private struct StarredRow: View {
    @EnvironmentObject var workspace: Workspace
    var item: Item, theme: Theme, color: String?
    @State private var hovering = false
    @State private var targeted = false

    var body: some View {
        let ref = item.ref, current = ref.kind == .note ? workspace.activeTab?.path == ref.path : ref.kind == .document && workspace.active == nil && workspace.shownDocument == ref.path
        HStack(spacing: 5) {
            Image(systemName: ref.kind.symbol).font(.system(size: 12)).foregroundStyle(ref.isFolder ? color.map(theme.visible) ?? theme.accent : theme.muted).frame(width: 17)
            Text(item.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(theme.text)
            Spacer(minLength: 0)
            if ref.kind == .document { Text("PDF").font(.system(size: 9.5, weight: .medium)).foregroundStyle(theme.muted) }
        }
        .padding(.leading, 20).padding(.trailing, 6).frame(height: 26) // its icon is below those of the notes
        .background(current ? theme.selected : hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .top) { DropLine(on: targeted, theme: theme) }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { workspace.openStarred(ref) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { workspace.showOptions(ref, starred: true) })
        .draggable(ref.token) { Label(item.name, systemImage: ref.kind.symbol).padding(6) }
        .dropDestination(for: Dropped.self) { things, _ in workspace.dropStar(things, before: ref) } isTargeted: { targeted = $0 }
        .popover(isPresented: workspace.optionsShown(ref, starred: true), arrowEdge: .trailing) { ItemOptions(item: item, color: color, theme: theme) }
        .contextMenu { ItemMenu(item: item, starred: true) }
        .help(ref.parent.isEmpty ? "" : ref.parent.replacingOccurrences(of: "/", with: " › ")) // two may have the same name
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}
