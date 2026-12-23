import AppKit
import MemoShared

/// Where the notes are kept. Which folder is remembered on this Mac; the settings are in the folder itself, so they go
/// along with the notes, also to other Macs when the folder is in iCloud Drive. Only MacSettings stay on this Mac.
enum NotesFolder {
    static var defaults = UserDefaults.standard
    private static let files = FileManager.default

    static var current: URL {
        get { defaults.string(forKey: "notesFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Library.standardRoot }
        set { defaults.set(same(newValue, Library.standardRoot) ? nil : newValue.standardizedFileURL.path, forKey: "notesFolder") }
    }
    /// Whether the setup window was shown, or Memo was in use before it existed.
    static var setUp: Bool {
        get { defaults.bool(forKey: "setUp") }
        set { defaults.set(newValue, forKey: "setUp") }
    }

    /// iCloud Drive's folder, when iCloud Drive is turned on for this Mac.
    static var iCloudDrive: URL? {
        let url = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return files.fileExists(atPath: url.path) ? url : nil
    }
    static var iCloudRoot: URL? { iCloudDrive?.appendingPathComponent("Memos", isDirectory: true) }
    static func isInICloud(_ url: URL) -> Bool { iCloudDrive.map { inside(url, $0) } ?? false }

    static func same(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path }
    /// Whether `url` is somewhere in `folder`.
    static func inside(_ url: URL, _ folder: URL) -> Bool {
        url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/")
    }

    /// A folder as people know it: "iCloud Drive › Memos", "Documents › Memos", or its path from the home folder.
    static func describe(_ url: URL) -> String {
        if let drive = iCloudDrive, inside(url, drive) {
            return (["iCloud Drive"] + url.standardizedFileURL.path.dropFirst(drive.standardizedFileURL.path.count + 1).split(separator: "/").map(String.init)).joined(separator: " › ")
        }
        let home = files.homeDirectoryForCurrentUser
        if inside(url, home) { return url.standardizedFileURL.path.dropFirst(home.standardizedFileURL.path.count + 1).split(separator: "/").joined(separator: " › ") }
        return url.standardizedFileURL.path
    }

    /// The tests keep out of the real folders, which macOS asks the person about.
    static var mayLook: (URL) -> Bool = { _ in true }
    /// How many notes a folder has: .md files, leaving out hidden folders such as .memo.
    static func noteCount(_ url: URL) -> Int {
        guard mayLook(url) else { return 0 }
        guard let walk = files.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
        var count = 0
        for case let file as URL in walk where file.pathExtension.lowercased() == "md" { count += 1 }
        return count
    }

    /// What choosing another folder does: nothing, moving the notes there, or showing the notes already there
    /// (any notes or Memo settings) and leaving the others where they are.
    enum Plan: Equatable { case same, move, use(notes: Int) }
    static func plan(from old: URL, to new: URL) -> Plan {
        if same(old, new) { return .same }
        let notes = noteCount(new)
        return notes > 0 || files.fileExists(atPath: new.appendingPathComponent(".memo").path) ? .use(notes: notes) : .move
    }
    static func explain(_ plan: Plan, from old: URL, to new: URL) -> String {
        let mine = noteCount(old)
        switch plan {
        case .same: return ""
        case .move:
            return mine == 0 ? "Memo will keep its notes in \(describe(new))." : "Your \(counted(mine, "note")), their images and Memo's settings will move to \(describe(new))."
        case .use(let notes):
            let there = notes == 0 ? "\(describe(new)) already has Memo's settings, so Memo will use that folder." : "\(describe(new)) already has \(counted(notes, "note")), so Memo will show \(notes == 1 ? "it" : "those")."
            return mine == 0 ? there : there + " The \(counted(mine, "note")) in \(describe(old)) will stay where \(mine == 1 ? "it is" : "they are")."
        }
    }

    /// Moves everything in `old` into `new`. Nothing is moved if a name is already taken there, and anything moved
    /// is put back if one item can't be.
    static func move(from old: URL, to new: URL) throws {
        if same(old, new) { return }
        guard !inside(new, old), !inside(old, new) else { throw MemoError("The notes can't be moved into a folder inside themselves, or the folder they are in.") }
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        let ignored: Set<String> = [".DS_Store", ".localized"]
        let items = try files.contentsOfDirectory(at: old, includingPropertiesForKeys: nil).filter { !ignored.contains($0.lastPathComponent) }
        let taken = items.filter { files.fileExists(atPath: new.appendingPathComponent($0.lastPathComponent).path) }.map(\.lastPathComponent)
        guard taken.isEmpty else {
            throw MemoError("\(describe(new)) already has \(taken.prefix(3).map { "“\($0)”" }.joined(separator: ", "))\(taken.count > 3 ? " and more" : ""). Nothing was moved.")
        }
        var moved: [(URL, URL)] = []
        do {
            for item in items {
                let target = new.appendingPathComponent(item.lastPathComponent)
                try files.moveItem(at: item, to: target)
                moved.append((item, target))
            }
        } catch {
            for (from, to) in moved.reversed() { try? files.moveItem(at: to, to: from) }
            throw MemoError("The notes couldn't be moved, so they stay in \(describe(old)). \(error.localizedDescription)")
        }
        // The old folder goes if nothing is left in it.
        if let left = try? files.contentsOfDirectory(atPath: old.path), left.allSatisfy(ignored.contains) { try? files.removeItem(at: old) }
    }

    /// A folder Memo hasn't used gets the current settings, so it looks and works as before.
    static func keepSettings(_ settings: Settings, in folder: URL) throws {
        let file = folder.appendingPathComponent(".memo/settings.json")
        if !files.fileExists(atPath: file.path) { try settings.write(to: file) }
    }

    /// Asks for a folder. nil if the person cancelled.
    static func choose(starting: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Keep Notes Here"
        panel.message = "Choose the folder for your notes. Memo moves them there, unless it already has notes."
        panel.directoryURL = starting
        return panel.runModal() == .OK ? panel.url : nil
    }
}
