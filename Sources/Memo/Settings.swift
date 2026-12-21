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

    func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: file, options: .atomic)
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

    private func save() { try? value.write(to: file) }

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
