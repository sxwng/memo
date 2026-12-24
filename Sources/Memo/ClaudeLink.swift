import AppKit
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
    /// Raised only when people have to install the extension again. Since 1.1.0 it runs the connector in the Memo app, so
    /// that changes to the connector need no new one.
    static let extensionVersion = "1.1.0"

    let home: URL
    /// The Claude app's folder of settings. The tests use a folder of their own.
    var claudeSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    /// Where the Claude app is. Replaced in the tests.
    var findClaude: () -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: ClaudeLink.claudeID) }
    /// Hands the extension to the Claude app, which asks the person to install it. Replaced in the tests.
    var openInClaude: (URL, URL) -> Void = { file, app in NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) }
    var connector: URL? = Bundle.main.url(forAuxiliaryExecutable: "memo-connector")

    @Published private(set) var install = Install.none
    /// The Claude app has an extension from before it kept itself up to date.
    @Published private(set) var outdated = false
    @Published private(set) var activity = ClaudeActivity()
    @Published private(set) var access = true
    @Published private(set) var claudeApp: URL?
    /// Set after "Connect to Claude" or "Update", until Claude has it.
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
        if install != now.install { install = now.install }
        if outdated != now.outdated { outdated = now.outdated }
        if install != .none, !outdated { waiting = false }
        let read = ClaudeActivity.load(home)
        if read != activity { activity = read }
        let on = ConnectorSettings.load(home)?.access ?? true
        if on != access { access = on }
    }

    private func detect() -> (install: Install, outdated: Bool) {
        let files = FileManager.default
        for folder in (try? files.contentsOfDirectory(at: extensionsFolder, includingPropertiesForKeys: nil)) ?? [] {
            let manifest = folder.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["name"] as? String == Self.extensionName {
                return (.app, (json["version"] as? String ?? "0").compare(Self.extensionVersion, options: .numeric) == .orderedAscending)
            }
        }
        return (isInConfig ? .config : .none, false)
    }

    /// Tells the connector where the notes are, and the Claude app's copy of it where Memo is. Done whenever Memo opens a notes folder.
    func useNotes(_ root: URL) { tell(root, access: ConnectorSettings.load(home)?.access ?? true) }
    private func tell(_ root: URL, access: Bool) {
        // Not a place that is gone later: a disk image, or where macOS runs an app that was just downloaded.
        let place = connector.flatMap { $0.path.hasPrefix("/Volumes/") || $0.path.contains("/AppTranslocation/") ? nil : $0.path }
        let settings = ConnectorSettings(notesFolder: root.standardizedFileURL.path, access: access, connector: place)
        if ConnectorSettings.load(home) != settings { try? settings.save(home) }
    }
    func setAccess(_ on: Bool, root: URL) {
        tell(root, access: on)
        refresh()
    }

    // MARK: adding it to the Claude app

    private func connectorFile() throws -> URL {
        guard let connector else { throw MemoError("Memo's connector is missing from the app. Reinstalling Memo should bring it back.") }
        return connector
    }

    /// Memo.mcpb: the connector, packed as the Claude app installs extensions (a zip with manifest.json at the top).
    func makeExtension() throws -> URL {
        let connector = try connectorFile()
        let files = FileManager.default, folder = home.appendingPathComponent("extension", isDirectory: true)
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder.appendingPathComponent("server", isDirectory: true), withIntermediateDirectories: true)
        try files.copyItem(at: connector, to: folder.appendingPathComponent("server/memo-connector"))
        if let icon = NSApp.applicationIconImage, let png = Self.png(icon, size: 256) { try png.write(to: folder.appendingPathComponent("icon.png")) }
        let manifest: [String: Any] = [
            "manifest_version": "0.3",
            "name": Self.extensionName,
            "display_name": "Memo",
            "version": Self.extensionVersion,
            "description": "Lets Claude read your Memo notes when they help answer a question. It can't change them, and it can't see folders you made Secret in Memo.",
            "long_description": "Claude can find a folder by name (such as a course, “MATH 1010”), list its notes with their headings, read the notes that matter, and search all notes. Graphs and diagrams come with their pictures. Turn it off, or make folders Secret, in Memo → Settings → Claude.",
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
        let connector = try connectorFile()
        try changeConfig { $0[ClaudeFiles.serverName] = ["command": connector.path, "args": [] as [String]] }
        refresh()
    }

    /// Takes Memo out of the Claude app's settings file. An extension can only be removed in the Claude app, so then
    /// reading is turned off here instead.
    func disconnect(root: URL) throws {
        if isInConfig { try changeConfig { $0[ClaudeFiles.serverName] = nil } }
        refresh()
        if install == .app { setAccess(false, root: root) }
    }

    private func readConfig() -> [String: Any]? {
        (try? Data(contentsOf: configFile)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    private var isInConfig: Bool { (readConfig()?["mcpServers"] as? [String: Any])?[ClaudeFiles.serverName] != nil }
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
