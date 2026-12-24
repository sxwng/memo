import Foundation

/// "1 note", "2 notes".
public func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

/// Where Memo and its connector for the Claude app keep what they tell each other: ~/Library/Memo/claude.
/// Memo writes connector.json (where the notes are, whether Claude may read them); the connector writes activity.json
/// (when Claude started it and which notes it read). Neither is in the notes folder, so nothing here syncs to other Macs.
public enum ClaudeFiles {
    /// A folder with this file in it is Secret: the connector acts as if it and everything in it didn't exist.
    /// Being inside the folder, it stays with it through renames and moves, in Memo, Finder or iCloud.
    public static let secretMarker = ".memo-secret"
    public static func marker(in folder: URL) -> URL { folder.appendingPathComponent(secretMarker) }
    /// Whether `folder` itself is marked Secret. What is inside a Secret folder isn't marked, but is Secret too.
    public static func isMarkedSecret(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: marker(in: folder).path) }
    public static let serverName = "memo"
    public static var standardHome: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Memo/claude", isDirectory: true)
    }
    public static func settingsFile(_ home: URL) -> URL { home.appendingPathComponent("connector.json") }
    public static func activityFile(_ home: URL) -> URL { home.appendingPathComponent("activity.json") }
    /// Whether a program is a Memo app's own connector, and not the copy that the Claude app keeps.
    public static func isInApp(_ connector: String) -> Bool { connector.hasPrefix("/") && connector.hasSuffix(".app/Contents/MacOS/memo-connector") }
    /// Where Memo is usually installed, for when it hasn't said where it is.
    public static var usualConnectors: [String] {
        ["", FileManager.default.homeDirectoryForCurrentUser.path].map { $0 + "/Applications/Memo.app/Contents/MacOS/memo-connector" }
    }
    public static var standardNotes: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Memos", isDirectory: true)
    }
}

/// What Memo tells the connector.
public struct ConnectorSettings: Codable, Equatable {
    public var notesFolder: String
    /// Off when the person turned Claude's access off in Memo's Settings.
    public var access: Bool
    /// Memo's own connector, which is as new as Memo. The copy that the Claude app keeps hands over to it.
    public var connector: String?
    public init(notesFolder: String, access: Bool, connector: String? = nil) { self.notesFolder = notesFolder; self.access = access; self.connector = connector }

    public static func load(_ home: URL) -> ConnectorSettings? {
        (try? Data(contentsOf: ClaudeFiles.settingsFile(home))).flatMap { try? JSONDecoder().decode(ConnectorSettings.self, from: $0) }
    }
    public func save(_ home: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: ClaudeFiles.settingsFile(home), options: .atomic)
    }
}

/// When Claude started the connector, and the notes it read, newest last.
public struct ClaudeActivity: Codable, Equatable {
    public struct Read: Codable, Equatable {
        public var at: Date
        /// The note's path in the notes folder, without .md: "MATH 1010/Lecture 12".
        public var path: String
        public init(at: Date, path: String) { self.at = at; self.path = path }
    }
    public var started: Date?
    public var reads: [Read] = []
    public init(started: Date? = nil, reads: [Read] = []) { self.started = started; self.reads = reads }

    static let kept = 300
    /// Reads closer together than this belong to one visit.
    public static let visitGap: TimeInterval = 10 * 60

    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
    public static func load(_ home: URL) -> ClaudeActivity {
        (try? Data(contentsOf: ClaudeFiles.activityFile(home))).flatMap { try? decoder.decode(ClaudeActivity.self, from: $0) } ?? ClaudeActivity()
    }
    public func save(_ home: URL) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: ClaudeFiles.activityFile(home), options: .atomic)
    }
    /// Adds to the file as it is now: Claude may run more than one connector at a time.
    public static func update(_ home: URL, _ change: (inout ClaudeActivity) -> Void) {
        var activity = load(home)
        change(&activity)
        if activity.reads.count > kept { activity.reads.removeFirst(activity.reads.count - kept) }
        try? activity.save(home)
    }

    /// The reads of the latest visit.
    public var lastVisit: [Read] {
        guard var at = reads.last?.at else { return [] }
        var out: [Read] = []
        for read in reads.reversed() {
            if at.timeIntervalSince(read.at) > Self.visitGap { break }
            out.insert(read, at: 0)
            at = read.at
        }
        return out
    }

    /// "Claude last read your notes today at 3:02 PM: Lecture 12 and Lecture 13 in MATH 1010." Past five notes, it
    /// counts them by folder instead. Nil when Claude hasn't read any.
    public func summary(now: Date = Date(), time: (Date) -> String, calendar: Calendar = .current) -> String? {
        let visit = lastVisit
        guard let first = visit.first else { return nil }
        var notes: [String] = []
        for read in visit where !notes.contains(read.path) { notes.append(read.path) }
        let when: String
        if calendar.isDate(first.at, inSameDayAs: now) { when = "today at \(time(first.at))" }
        else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(first.at, inSameDayAs: yesterday) { when = "yesterday at \(time(first.at))" }
        else {
            let f = DateFormatter()
            f.setLocalizedDateFormatFromTemplate(calendar.isDate(first.at, equalTo: now, toGranularity: .year) ? "MMMd" : "MMMdyyyy")
            when = "on \(f.string(from: first.at)) at \(time(first.at))"
        }
        // By folder, in the order Claude first read them.
        var folders: [(folder: String, names: [String])] = []
        for path in notes {
            let slash = path.lastIndex(of: "/")
            let folder = slash.map { String(path[..<$0]) } ?? "", name = slash.map { String(path[path.index(after: $0)...]) } ?? path
            if let i = folders.firstIndex(where: { $0.folder == folder }) { folders[i].names.append(name) } else { folders.append((folder, [name])) }
        }
        if notes.count <= 5 {
            let parts = folders.map { $0.folder.isEmpty ? Self.list($0.names) : "\(Self.list($0.names)) in \($0.folder)" }
            return "Claude last read your notes \(when): \(parts.joined(separator: "; "))."
        }
        let counted = folders.sorted { $0.names.count > $1.names.count }
        var parts = counted.prefix(counted.count > 3 ? 2 : 3).map { "\($0.names.count) \($0.folder.isEmpty ? "outside folders" : "in \($0.folder)")" }
        if counted.count > 3 { parts.append("\(counted.dropFirst(2).reduce(0) { $0 + $1.names.count }) elsewhere") }
        return "Claude last read \(notes.count) notes \(when): \(Self.list(parts))."
    }

    /// "a", "a and b", "a, b and c".
    public static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }
}

/// Finding folders by a name as Claude gives it: "Math 1010", "MATH1010" and "MATH 1010" are the same, and
/// "MATH 1010 Final Project" finds MATH 1010/Final Project, or MATH 1010 when it has no such folder.
public enum FolderNames {
    /// Letters and digits only, lowercase, without accents.
    public static func normalize(_ name: String) -> String {
        String(name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// The folders that match, best first.
    public static func find(_ query: String, in folders: [String]) -> [String] {
        let q = normalize(query)
        guard !q.isEmpty else { return [] }
        var scored: [(path: String, score: Double)] = []
        for path in folders {
            let parts = path.split(separator: "/").map { normalize(String($0)) }
            guard let last = parts.last, !last.isEmpty else { continue }
            let share = Double(last.count) / Double(max(q.count, last.count))
            var score = 0.0
            if q == last { score = 100 }
            else if (1..<parts.count).contains(where: { parts[$0...].joined() == q }) || parts.joined() == q { score = 95 }
            else if q.hasPrefix(last), last.count >= 2 { score = 70 + 20 * share }
            else if q.contains(last), last.count >= 3 { score = 50 + 20 * share }
            else if last.contains(q), q.count >= 3 { score = 40 + 20 * Double(q.count) / Double(last.count) }
            if score > 0 { scored.append((path, score)) }
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.path.count < $1.path.count }.prefix(10).map(\.path)
    }
}
