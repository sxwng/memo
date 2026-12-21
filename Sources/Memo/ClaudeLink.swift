import AppKit
import SwiftUI
import MemoShared

/// Memo's side of its connector for the Claude Mac app: telling the connector where the notes are, adding it to the
/// Claude app, and showing what Claude last read. The connector itself is Sources/MemoConnector.
final class ClaudeLink: ObservableObject {
    static var shared = ClaudeLink(home: ClaudeFiles.standardHome)

    enum Install: Equatable {
        case none
        /// Installed in the Claude app as an extension (Claude → Settings → Extensions).
        case app
        /// Listed in the Claude app's own settings file, claude_desktop_config.json.
        case config
    }
    static let claudeID = "com.anthropic.claudefordesktop"
    static let extensionName = "memo-notes"

    let home: URL
    /// The Claude app's folder of settings. The tests use a folder of their own.
    var claudeSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    /// Where the Claude app is. Replaced in the tests.
    var findClaude: () -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClaudeLink.claudeID) }
    /// Hands the extension to the Claude app, which asks the person to install it. Replaced in the tests.
    var openInClaude: (URL, URL) -> Void = { file, app in NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    var connector: URL? = Bundle.main.url(forAuxiliaryExecutable: "memo-connector")

    @Published private(set) var install = Install.none
    @Published private(set) var activity = ClaudeActivity()
    @Published private(set) var access = true
    @Published private(set) var claudeApp: URL?
    /// Set after "Connect to Claude", until Claude has it.
    @Published var waiting = false

    init(home: URL) { self.home = home }
    #if MEMO_TESTS
    /// One that never touches the real Claude app: its settings are in `folder`, and it isn't found.
    static func testing(_ folder: URL) -> ClaudeLink {
        let link = ClaudeLink(home: folder.appendingPathComponent("memo", isDirectory: true))
        link.claudeSupport = folder.appendingPathComponent("Claude app", isDirectory: true)
        link.findClaude = { nil }
        link.openInClaude = { _, _ in }
        return link
    }
    #endif

    var configFile: URL { claudeSupport.appendingPathComponent("claude_desktop_config.json") }
    var extensionsFolder: URL { claudeSupport.appendingPathComponent("Claude Extensions", isDirectory: true) }
    var extensionFile: URL { home.appendingPathComponent("Memo.mcpb") }

    /// Looks again at what the Claude app has and what the connector wrote.
    func refresh() {
        claudeApp = findClaude()
        let now = detect()
        if install != now { install = now }
        if install != .none { waiting = false }
        let read = ClaudeActivity.load(home)
        if read != activity { activity = read }
        let on = ConnectorSettings.load(home)?.access ?? true
        if on != access { access = on }
    }

    private func detect() -> Install {
        let files = FileManager.default
        for folder in (try? files.contentsOfDirectory(at: extensionsFolder, includingPropertiesForKeys: nil)) ?? [] {
            let manifest = folder.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["name"] as? String == Self.extensionName { return .app }
        }
        if let servers = readConfig()?["mcpServers"] as? [String: Any], servers[ClaudeFiles.serverName] != nil { return .config }
        return .none
    }

    /// Tells the connector where the notes are. Done whenever Memo opens a notes folder.
    func useNotes(_ root: URL) {
        let settings = ConnectorSettings(notesFolder: root.standardizedFileURL.path, access: ConnectorSettings.load(home)?.access ?? true)
        if ConnectorSettings.load(home) != settings { try? settings.save(home) }
    }
    func setAccess(_ on: Bool, root: URL) {
        try? ConnectorSettings(notesFolder: root.standardizedFileURL.path, access: on).save(home)
        refresh()
    }

    // MARK: adding it to the Claude app

    /// Memo.mcpb: the connector, packed as the Claude app installs extensions (a zip with manifest.json at the top).
    func makeExtension() throws -> URL {
        guard let connector else { throw MemoError("Memo's connector is missing from the app. Reinstalling Memo should bring it back.") }
        let files = FileManager.default, folder = home.appendingPathComponent("extension", isDirectory: true)
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder.appendingPathComponent("server", isDirectory: true), withIntermediateDirectories: true)
        try files.copyItem(at: connector, to: folder.appendingPathComponent("server/memo-connector"))
        if let icon = NSApp.applicationIconImage, let png = Self.png(icon, size: 256) { try png.write(to: folder.appendingPathComponent("icon.png")) }
        let manifest: [String: Any] = [
            "manifest_version": "0.3",
            "name": Self.extensionName,
            "display_name": "Memo",
            "version": "1.0.0",
            "description": "Lets Claude read your Memo notes when they help answer a question. It can't change them, and it can't see folders you made Secret in Memo.",
            "long_description": "Claude can find a folder by name (such as a course, “MATH 1920”), list its notes with their headings, read the notes that matter, and search all notes. Graphs and diagrams come with their pictures. Turn it off, or make folders Secret, in Memo → Settings → Claude.",
            "author": ["name": "Memo"],
            "icon": "icon.png",
            "license": "MIT",
            "server": ["type": "binary", "entry_point": "server/memo-connector",
                       "mcp_config": ["command": "${__dirname}/server/memo-connector", "args": [] as [String], "env": [:] as [String: String]]],
            "tools": [
                ["name": "find_folders", "description": "Finds folders of notes by name, such as a course or project."],
                ["name": "list_notes", "description": "Lists the notes in a folder, with their headings."],
                ["name": "read_note", "description": "Reads a note, with its pictures."],
                ["name": "search_notes", "description": "Finds notes that mention a word or phrase."],
            ],
            "compatibility": ["platforms": ["darwin"]],
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: folder.appendingPathComponent("manifest.json"))
        try? files.removeItem(at: extensionFile)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--norsrc", "--noextattr", folder.path, extensionFile.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0, files.fileExists(atPath: extensionFile.path) else { throw MemoError("Memo couldn't make the file for the Claude app.") }
        return extensionFile
    }

    /// Gives the extension to the Claude app, which shows its own Install window.
    func connect() throws {
        guard let app = findClaude() else { throw MemoError("The Claude app isn't on this Mac.") }
        openInClaude(try makeExtension(), app)
        waiting = true
    }

    /// The other way: adds the connector to the list in the Claude app's settings file. A copy of the file is kept
    /// beside it first, as claude_desktop_config.json.memo-backup. Claude reads the list when it starts.
    func connectInSettings() throws {
        guard let connector else { throw MemoError("Memo's connector is missing from the app. Reinstalling Memo should bring it back.") }
        try changeConfig { $0[ClaudeFiles.serverName] = ["command": connector.path, "args": [] as [String]] }
        refresh()
    }

    /// Takes Memo out of the Claude app's settings file. An extension can only be removed in the Claude app, so then
    /// reading is turned off here instead.
    func disconnect(root: URL) throws {
        if let servers = readConfig()?["mcpServers"] as? [String: Any], servers[ClaudeFiles.serverName] != nil {
            try changeConfig { $0[ClaudeFiles.serverName] = nil }
        }
        refresh()
        if install == .app { setAccess(false, root: root) }
    }

    private func readConfig() -> [String: Any]? {
        (try? Data(contentsOf: configFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    private func changeConfig(_ change: (inout [String: Any]) -> Void) throws {
        let files = FileManager.default
        var json: [String: Any] = [:], permissions: Any?
        if files.fileExists(atPath: configFile.path) {
            guard let read = readConfig() else { throw MemoError("Memo couldn't read the Claude app's settings file, so it left it as it was.") }
            json = read
            permissions = try? files.attributesOfItem(atPath: configFile.path)[.posixPermissions]
            let backup = configFile.appendingPathExtension("memo-backup")
            try? files.removeItem(at: backup)
            try files.copyItem(at: configFile, to: backup)
        } else {
            try files.createDirectory(at: claudeSupport, withIntermediateDirectories: true)
        }
        var servers = json["mcpServers"] as? [String: Any] ?? [:]
        change(&servers)
        json["mcpServers"] = servers
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .withoutEscapingSlashes]).write(to: configFile, options: .atomic)
        if let permissions { try? files.setAttributes([.posixPermissions: permissions], ofItemAtPath: configFile.path) }
    }

    /// Quits the Claude app and opens it again, so it reads its settings file.
    func restartClaude() {
        guard let app = findClaude() else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeID)
        running.forEach { $0.terminate() }
        Task { @MainActor in
            for _ in 0..<40 where running.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(250)) }
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func png(_ image: NSImage, size: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// What a Claude project's instructions can say so that Claude always looks at a folder.
    static func projectInstructions(for folder: String) -> String {
        "My notes for this are in Memo, in the folder “\(folder)”. Before answering, use the Memo connector to look at that folder and read the notes that bear on my question."
    }
}

/// Settings → Claude, and the same on the setup window's last page.
struct ClaudeSettings: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var link = ClaudeLink.shared
    @ObservedObject var library: Library
    var theme: Theme
    /// On the setup window: shorter, and the folders in a smaller box.
    var compact = false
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
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Color(hex: "#C2353B")) }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Folders").font(.system(size: 13, weight: .semibold))
                Text("Double-click a folder to make it Secret or Public. Claude can't see Secret folders or anything in them. New folders are Public.")
                    .font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                SecretFolderList(library: library, theme: theme).frame(height: compact ? 120 : nil)
            }
            if !compact {
                Divider()
                Text("To have Claude look at a folder in every chat of a Claude project, right-click the folder in the sidebar, choose Copy Instructions for a Claude Project, and paste them into the project's instructions.")
                    .font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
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
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: "#4CA866"))
                    Text(link.install == .app ? "Connected to Claude" : "Connected to Claude through its settings file").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Toggle("Claude can read my notes", isOn: Binding(get: { link.access }, set: { link.setAccess($0, root: root) })).toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                }
                Text(lastRead).font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("claude-last-read")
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
                        Text("To remove Memo from Claude, open Claude → Settings → Extensions. Turning off the switch above stops it right away.").font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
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
                if folders.isEmpty { Text("No folders yet.").font(.system(size: 12)).foregroundStyle(theme.muted).padding(8) }
                ForEach(folders, id: \.self) { path in
                    let own = library.secrets.contains(path), inherited = !own && library.isSecret(path)
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(library.colors[path].map { Color(hex: $0) } ?? theme.accent)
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
