import AppKit
import Combine
import SwiftUI

/// Settings → Claude, and the same on the setup window's last page.
struct ClaudeSettings: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var link = ClaudeLink.shared
    @ObservedObject var library: Library
    var theme: Theme
    /// On the setup window: shorter, and the folders in a smaller box.
    var compact = false
    /// A new user has no folders yet, so the setup window only says how to make one Secret later.
    var showsFolders: Bool { !compact || !library.folders.isEmpty }
    @State private var problem: String?
    @State private var restart = false
    private static let buttonWidth: CGFloat = 145
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !compact {
                Text("Let the Claude Mac app read your notes when you ask it about a course or project. It can't change them.").font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            connection
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(theme.error) }
            Divider()
            if showsFolders {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Folders").font(.system(size: 13, weight: .semibold))
                    Text("Double-click a folder to make it Secret or Public. Claude can't see Secret folders or anything in them. New folders are Public.")
                        .note(theme).fixedSize(horizontal: false, vertical: true)
                    SecretFolderList(library: library, theme: theme).frame(height: compact ? 120 : nil)
                }
            } else {
                Text("Claude can see new folders unless you make them Secret: right-click a folder in the sidebar, or go to Settings → Claude.")
                    .note(theme).fixedSize(horizontal: false, vertical: true)
            }
            if !compact {
                Divider()
                Text("To have Claude look at a folder in every chat of a Claude project, right-click the folder in the sidebar, choose Copy Instructions for a Claude Project, and paste them into the project's instructions.")
                    .note(theme).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { link.refresh() }
        .onReceive(tick) { _ in link.refresh() }
    }

    @ViewBuilder private var connection: some View {
        let root = library.root
        if link.claudeApp == nil && link.install == .none {
            VStack(alignment: .leading, spacing: 8) {
                Label("The Claude app isn't on this Mac.", systemImage: "xmark.circle").font(.system(size: 13))
                HStack {
                    Button("Get the Claude App") { NSWorkspace.shared.open(URL(string: "https://claude.ai/download")!) }
                    Button("Check Again") { link.refresh() }
                }
            }
        } else if link.install == .none {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { act { try link.connect() } } label: { Text("Connect to Claude").frame(width: Self.buttonWidth) }.buttonStyle(AccentButton(theme: theme))
                    Button { act { try link.connectInSettings(); restart = true } } label: { Text("Connect Another Way").frame(width: Self.buttonWidth) }.buttonStyle(OutlineButton(theme: theme))
                        .help("Adds Memo to the list of connectors in the Claude app's settings file, for when the Install window doesn't appear")
                }
                Text(link.waiting ? "Finish in Claude: click Install in the window it opened. If no window appeared, try Connect Another Way."
                     : "The Claude app will ask you to install Memo's connector. Nothing is downloaded: it comes with Memo.")
                    .font(.system(size: 12)).foregroundStyle(link.waiting ? theme.text : theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.good)
                    Text(link.install == .app ? "Connected to Claude" : "Connected to Claude through its settings file").font(.system(size: 13, weight: .medium))
                    if compact { Spacer(); access(root).font(.system(size: 12)) }
                }
                if !compact { SettingRow("Claude can read my notes") { access(root).labelsHidden() } }
                Text(lastRead).note(theme).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("claude-last-read")
                if link.outdated {
                    HStack(alignment: .top) {
                        Text(link.waiting ? "Finish in Claude, in the window it opened."
                             : "Claude has an older copy of Memo's connector. Update it once, and from then on it updates along with Memo.")
                            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Update…") { act { try link.connect() } }.controlSize(.small)
                    }
                }
                if restart || (link.install == .config && link.activity.started == nil) {
                    HStack {
                        Text("Quit and reopen Claude so it finds Memo.").font(.system(size: 12))
                        Button("Restart Claude") { link.restartClaude(); restart = false }.controlSize(.small)
                    }
                }
                if !compact {
                    if link.install == .config {
                        Button("Disconnect") { act { try link.disconnect(root: root) } }
                    } else {
                        Text("To remove Memo from Claude, open Claude → Settings → Extensions. Turning off the switch above stops it right away.").note(theme).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func access(_ root: URL) -> some View {
        Toggle("Claude can read my notes", isOn: Binding(get: { link.access }, set: { link.setAccess($0, root: root) })).toggleStyle(.switch).controlSize(.small)
    }

    private var lastRead: String {
        if !link.access { return "Reading is off: Claude gets no notes until you turn it on again." }
        if let summary = link.activity.summary(time: { workspace.settings.value.time($0) }) { return summary }
        if link.activity.started != nil { return "Claude has started Memo's connector but hasn't read any notes yet. Ask it about one of your folders." }
        return "Claude hasn't used Memo's connector yet. Ask it about one of your folders, such as a course."
    }

    private func act(_ work: () throws -> Void) {
        problem = nil
        do { try work() } catch { problem = error.localizedDescription }
    }
}

/// Every folder, with whether Claude can see it. Double-clicking switches between Secret and Public.
struct SecretFolderList: View {
    @ObservedObject var library: Library
    var theme: Theme

    var body: some View {
        let folders = library.folders
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if folders.isEmpty { Text("No folders yet.").note(theme).padding(8) }
                ForEach(folders, id: \.self) { path in
                    let own = library.secrets.contains(path), inherited = !own && library.isSecret(path)
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(library.colors[path].map(theme.visible) ?? theme.accent)
                        Text(Ref.folder(path).name).font(.system(size: 13)).lineLimit(1)
                        Spacer()
                        if own || inherited { Image(systemName: "lock.fill").font(.system(size: 10)) }
                        Text(own ? "Secret" : inherited ? "Secret, inside \(Ref.folder(path).parent)" : "Public").font(.system(size: 12))
                    }
                    .foregroundStyle(inherited ? theme.muted : theme.text)
                    .padding(.leading, CGFloat(path.split(separator: "/").count - 1) * 16 + 8).padding(.trailing, 8).frame(height: 26)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { if !inherited { library.setSecret(path, !own) } }
                    .help(inherited ? "Secret because a folder it is in is Secret" : own ? "Double-click to make it Public" : "Double-click to make it Secret")
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { if !inherited { library.setSecret(path, !own) } }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.side, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
    }
}
