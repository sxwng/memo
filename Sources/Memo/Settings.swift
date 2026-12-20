import AppKit
import SwiftUI

enum Appearance: String, Codable, CaseIterable { case system, light, dark }
enum Clock: String, Codable, CaseIterable { case system, twelve, twentyFour }

/// Everything on the Settings page. Saved as Memos/.memo/settings.json.
struct Settings: Codable, Equatable {
    var appearance = Appearance.system
    var accent = Settings.accents[0].hex
    var clock = Clock.system
    var fontSize = 16.0
    var showWords = true
    var showCharacters = true
    var indentGuides = true
    var closePairs = true
    var checkSpelling = true
    var autoMath = false
    /// Whether --> becomes → and so on, with this Mac's own replacements too or not (see Replacements).
    var replaceText = true
    var macReplacements = true
    var ownReplacements: [Replacement] = []
    /// Built-in replacements that were turned on or off, by what is typed.
    var replacementChoices: [String: Bool] = [:]
    var codeTabSize = 4
    /// Programs that run code blocks, by language id; missing means "find it automatically".
    var programs: [String: String] = [:]
    /// Keyboard shortcuts that differ from the built-in ones, by command.
    var hotkeys: [String: Hotkey] = [:]
    var terminalChangesMac = false
    /// A version of a note is saved after this many minutes of editing; 0 is only when it closes.
    var versionMinutes = 10
    /// The most versions kept for each note, besides those the person saved; 0 is all.
    var versionLimit = 100
    /// Whether graphs and diagrams get a picture beside them, for other apps and devices.
    var savePictures = true
    static let versionMinuteChoices = [5, 10, 30, 60, 0], versionLimitChoices = [25, 50, 100, 200, 0]

    static let accents: [(name: String, hex: String)] = [
        ("Lavender", "#9B87F5"), ("Blue", "#4C8DF6"), ("Teal", "#2AA5A0"), ("Green", "#4CA866"),
        ("Amber", "#E0A030"), ("Coral", "#EE7560"), ("Pink", "#E573A8"), ("Graphite", "#8A8A93"),
    ]

    init() {}
    /// Missing or unreadable entries fall back to their defaults, so older settings files keep working.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        appearance = read(.appearance, appearance)
        accent = read(.accent, accent)
        clock = read(.clock, clock)
        fontSize = min(32, max(11, read(.fontSize, fontSize)))
        showWords = read(.showWords, showWords)
        showCharacters = read(.showCharacters, showCharacters)
        indentGuides = read(.indentGuides, indentGuides)
        closePairs = read(.closePairs, closePairs)
        checkSpelling = read(.checkSpelling, checkSpelling)
        autoMath = read(.autoMath, autoMath)
        replaceText = read(.replaceText, replaceText)
        macReplacements = read(.macReplacements, macReplacements)
        ownReplacements = read(.ownReplacements, ownReplacements).filter { !$0.typed.isEmpty }
        replacementChoices = read(.replacementChoices, replacementChoices)
        codeTabSize = min(8, max(1, read(.codeTabSize, codeTabSize)))
        programs = read(.programs, programs)
        hotkeys = read(.hotkeys, hotkeys)
        terminalChangesMac = read(.terminalChangesMac, terminalChangesMac)
        savePictures = read(.savePictures, savePictures)
        let minutes = read(.versionMinutes, versionMinutes), limit = read(.versionLimit, versionLimit)
        if Self.versionMinuteChoices.contains(minutes) { versionMinutes = minutes }
        if Self.versionLimitChoices.contains(limit) { versionLimit = limit }
    }

    var usesTwelveHours: Bool {
        switch clock {
        case .twelve: true
        case .twentyFour: false
        case .system: DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true
        }
    }

    func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return f.string(from: date)
    }
    func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = usesTwelveHours ? "h:mm a" : "HH:mm"
        return f.string(from: date)
    }
    func dayAndTime(_ date: Date) -> String { "\(day(date)) at \(time(date))" }
}

/// A key with modifiers, such as ⇧⌘F.
struct Hotkey: Codable, Equatable, Hashable {
    var key: String
    var modifiers: UInt

    init(_ key: String, _ flags: NSEvent.ModifierFlags = .command) {
        self.key = key
        modifiers = flags.intersection([.command, .shift, .option, .control]).rawValue
    }
    static let none = Hotkey("", [])
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    private static let special: [String: String] = ["\r": "↩", "\t": "⇥", "\u{1b}": "⎋", " ": "Space", "\u{8}": "⌫", "\u{7f}": "⌫",
        "\u{f700}": "↑", "\u{f701}": "↓", "\u{f702}": "←", "\u{f703}": "→"]
    var label: String {
        guard !key.isEmpty else { return "None" }
        var out = ""
        if flags.contains(.control) { out += "⌃" }
        if flags.contains(.option) { out += "⌥" }
        if flags.contains(.shift) { out += "⇧" }
        if flags.contains(.command) { out += "⌘" }
        return out + (Self.special[key] ?? key.uppercased())
    }

    /// The shortcut a key press means, or nil if it lacks ⌘, ⌃ or ⌥ and would get in the way of typing.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !flags.isDisjoint(with: [.command, .control, .option]),
              let key = event.characters(byApplyingModifiers: [])?.lowercased(), !key.isEmpty else { return nil }
        self.init(key, flags)
    }
}

/// Everything in Memo's menus. Each can be given another shortcut in Settings.
enum Command: String, CaseIterable {
    case newNote, newFolder, closeTab, nextTab, previousTab, exportPDF, saveVersion, history
    case search, find, toggleSidebar, settings
    case bold, italic, underline, highlight, strike, code, link
    case heading1, heading2, heading3, body, bullets, numbers, checkbox, quote, fold, foldAll
    case table, math, codeBlock, terminal, graph, diagram
    case runBlock, runAll, stop, restart

    enum Group: String, CaseIterable { case notes = "Notes", find = "Find and view", format = "Format text", lines = "Headings and lists", insert = "Insert", code = "Code" }

    var group: Group {
        switch self {
        case .newNote, .newFolder, .closeTab, .nextTab, .previousTab, .exportPDF, .saveVersion, .history: .notes
        case .search, .find, .toggleSidebar, .settings: .find
        case .bold, .italic, .underline, .highlight, .strike, .code, .link: .format
        case .heading1, .heading2, .heading3, .body, .bullets, .numbers, .checkbox, .quote, .fold, .foldAll: .lines
        case .table, .math, .codeBlock, .terminal, .graph, .diagram: .insert
        case .runBlock, .runAll, .stop, .restart: .code
        }
    }

    var title: String {
        switch self {
        case .newNote: "New Note"
        case .newFolder: "New Folder"
        case .closeTab: "Close Tab"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .exportPDF: "Export as PDF"
        case .saveVersion: "Save Version Now"
        case .history: "Version History"
        case .search: "Search Notes"
        case .find: "Find in Note"
        case .toggleSidebar: "Show or Hide Sidebar"
        case .settings: "Settings…"
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .highlight: "Highlight"
        case .strike: "Strikethrough"
        case .code: "Inline Code"
        case .link: "Link"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .body: "Plain Text"
        case .bullets: "Bulleted List"
        case .numbers: "Numbered List"
        case .checkbox: "Checkbox"
        case .quote: "Quote"
        case .fold: "Collapse or Expand Section"
        case .foldAll: "Collapse or Expand All Sections"
        case .table: "Table"
        case .math: "Equation"
        case .codeBlock: "Code Block"
        case .terminal: "Terminal"
        case .graph: "Graph"
        case .diagram: "Diagram"
        case .runBlock: "Run Code Block"
        case .runAll: "Run All Code Blocks"
        case .stop: "Stop Running Code"
        case .restart: "Restart Code Session"
        }
    }

    var standard: Hotkey {
        switch self {
        case .newNote: Hotkey("n")
        case .newFolder: Hotkey("n", [.command, .shift])
        case .closeTab: Hotkey("w")
        case .nextTab: Hotkey("\t", .control)
        case .previousTab: Hotkey("\t", [.control, .shift])
        case .exportPDF: Hotkey("e", [.command, .shift])
        case .saveVersion: Hotkey("s", [.command, .option])
        case .history: Hotkey("y")
        case .search: Hotkey("f", [.command, .shift])
        case .find: Hotkey("f")
        case .toggleSidebar: Hotkey("\\")
        case .settings: Hotkey(",")
        case .bold: Hotkey("b")
        case .italic: Hotkey("i")
        case .underline: Hotkey("u")
        case .highlight: Hotkey("h", [.command, .shift])
        case .strike: Hotkey("x", [.command, .shift])
        case .code: Hotkey("e")
        case .link: Hotkey("k")
        case .heading1: Hotkey("1", [.command, .option])
        case .heading2: Hotkey("2", [.command, .option])
        case .heading3: Hotkey("3", [.command, .option])
        case .body: Hotkey("0", [.command, .option])
        case .bullets: Hotkey("8", [.command, .shift])
        case .numbers: Hotkey("7", [.command, .shift])
        case .checkbox: Hotkey("9", [.command, .shift])
        case .quote: Hotkey("'")
        case .fold: Hotkey("[", [.command, .option])
        case .foldAll: Hotkey("]", [.command, .option])
        case .table: Hotkey("t", [.command, .option])
        case .math: Hotkey("m", [.command, .option])
        case .codeBlock: Hotkey("c", [.command, .option])
        case .terminal: Hotkey("t", [.command, .control])
        case .graph: Hotkey("g", [.command, .control])
        case .diagram: Hotkey("b", [.command, .control])
        case .runBlock: Hotkey("\r")
        case .runAll: Hotkey("\r", [.command, .shift])
        case .stop: Hotkey(".")
        case .restart: Hotkey("r", [.command, .shift])
        }
    }

    /// Commands that are carried out by the editor page itself.
    var isEditing: Bool {
        switch group {
        case .format, .lines, .insert: true
        default: self == .find || self == .runBlock || self == .runAll
        }
    }
    var needsNote: Bool { isEditing || [.closeTab, .nextTab, .previousTab, .exportPDF, .saveVersion, .history, .stop, .restart].contains(self) }
}

/// Holds the settings, saves them, and works out the current theme.
final class SettingsStore: ObservableObject {
    @Published var value: Settings { didSet { if value != oldValue { save(); changed?() } } }
    @Published private(set) var systemIsDark = false
    var changed: (() -> Void)?
    private let file: URL

    init(file: URL) {
        self.file = file
        value = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))) ?? Settings()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(value).write(to: file, options: .atomic)
    }

    func noteSystemAppearance(_ appearance: NSAppearance) {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if dark != systemIsDark { systemIsDark = dark; changed?() }
    }
    var isDark: Bool {
        switch value.appearance { case .dark: true; case .light: false; case .system: systemIsDark }
    }
    var theme: Theme { Theme(dark: isDark, accentHex: value.accent) }

    func hotkey(_ command: Command) -> Hotkey { value.hotkeys[command.rawValue] ?? command.standard }
    func setHotkey(_ key: Hotkey?, for command: Command) {
        value.hotkeys[command.rawValue] = key == command.standard ? nil : key
    }
}
