import AppKit
import MemoShared
import SwiftUI

enum Appearance: String, Codable, CaseIterable { case system, light, dark }
enum Clock: String, Codable, CaseIterable { case system, twelve, twentyFour }
/// What notes are written in. Code always has the Mac's monospaced font.
enum NoteFont: String, Codable, CaseIterable {
    case system, serif, rounded
    var css: String {
        switch self {
        case .system: "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"
        case .serif: "ui-serif, \"New York\", Georgia, serif"
        case .rounded: "ui-rounded, \"SF Pro Rounded\", -apple-system, sans-serif"
        }
    }
}
enum LineSpacing: String, Codable, CaseIterable {
    case compact, normal, relaxed
    var onScreen: Double { switch self { case .compact: 1.4; case .normal: 1.6; case .relaxed: 1.9 } }
    var onPaper: Double { switch self { case .compact: 1.3; case .normal: 1.5; case .relaxed: 1.8 } }
}
enum PageWidth: String, Codable, CaseIterable {
    case narrow, normal, wide, full
    var css: String { switch self { case .narrow: "660px"; case .normal: "820px"; case .wide: "1080px"; case .full: "none" } }
}
/// How large code is beside the text around it.
enum CodeSize: String, Codable, CaseIterable {
    case small, normal, large, larger
    var css: String { switch self { case .small: "0.76em"; case .normal: "0.86em"; case .large: "0.95em"; case .larger: "1.05em" } }
}
/// In the order of HIGHLIGHTS in web/src/highlight.js.
enum HighlightColor: String, Codable, CaseIterable {
    case yellow, orange, red, purple, blue, green
    var label: String { rawValue.capitalized }
    var dot: String { switch self { case .yellow: "🟡"; case .orange: "🟠"; case .red: "🔴"; case .purple: "🟣"; case .blue: "🔵"; case .green: "🟢" } }
    /// The highlight itself. The same as --mark and --mark-… in style.css.
    func hex(dark: Bool) -> String {
        switch self {
        case .yellow: dark ? "#6B5B1C" : "#FFF0A3"
        case .orange: dark ? "#87451A" : "#FFDCB0"
        case .red: dark ? "#86303A" : "#FFD0D0"
        case .purple: dark ? "#5D4390" : "#ECD3FF"
        case .blue: dark ? "#27538A" : "#C2E4FF"
        case .green: dark ? "#28613A" : "#CDF1CF"
        }
    }
    /// Stronger, for the thin mark under the button.
    var markHex: String { switch self { case .yellow: "#E8B923"; case .orange: "#EE7F22"; case .red: "#E0484D"; case .purple: "#9A63D8"; case .blue: "#3F8AE8"; case .green: "#43A857" } }
}
/// The white edge of a PDF's pages, in points: half an inch, three quarters, and one inch.
enum PDFMargins: String, Codable, CaseIterable {
    case narrow, normal, wide
    var points: CGFloat { switch self { case .narrow: 36; case .normal: 54; case .wide: 72 } }
}

/// The settings that decide which programs run and what they may change. They are kept on this Mac, not with the notes:
/// a notes folder can come from someone else, and must not bring programs of its own.
struct MacSettings: Equatable {
    /// Programs that run code blocks, by language id; missing means "find it automatically".
    var programs: [String: String] = [:]
    /// Whether terminal blocks may change programs already on this Mac.
    var terminalChangesMac = false

    static func load() -> MacSettings {
        let d = NotesFolder.defaults
        return MacSettings(programs: d.dictionary(forKey: "programs") as? [String: String] ?? [:], terminalChangesMac: d.bool(forKey: "terminalChangesMac"))
    }
    func save() {
        NotesFolder.defaults.set(programs, forKey: "programs")
        NotesFolder.defaults.set(terminalChangesMac, forKey: "terminalChangesMac")
    }
}

/// Everything else on the Settings page. Saved as Memos/.memo/settings.json, so it goes along with the notes. That file may
/// come from someone else: nothing in it may decide what runs (see MacSettings).
struct Settings: Codable, Equatable {
    var appearance = Appearance.system
    var accent = Settings.accents[0].hex
    var clock = Clock.system
    var font = NoteFont.system
    var fontSize = 16.0
    var lineSpacing = LineSpacing.normal
    var pageWidth = PageWidth.normal
    /// Whether a note shows when it was created and last modified under its title.
    var showDates = true
    /// The highlight color chosen last, which the button and the shortcut use.
    var highlightColor = HighlightColor.yellow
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
    /// Whether :: gives a term a meaning that shows wherever it is used. Off, it is only text.
    var definitions = true
    var codeTabSize = 4
    var codeSize = CodeSize.normal
    var codeLineNumbers = false
    /// Whether long lines of code go on below; otherwise the block scrolls sideways.
    var codeWraps = true
    /// What a new code block is written in: a language's id, or lastUsed.
    var newCodeLanguage = "python"
    /// The language that was last run or chosen in a block's menu.
    var lastCodeLanguage = "python"
    /// A note's code session ends after this many minutes without activity; 0 is never.
    var codeIdleMinutes = 30
    /// Keyboard shortcuts that differ from the built-in ones, by command.
    var hotkeys: [String: Hotkey] = [:]
    /// A version of a note is saved after this many minutes of editing; 0 is only when it closes.
    var versionMinutes = 10
    /// The most versions kept for each note, besides those the person saved; 0 is all.
    var versionLimit = 100
    /// Whether graphs and diagrams get a picture beside them, for other apps and devices.
    var savePictures = true
    /// Where the dialog for saving a PDF opens, written with ~ so that it fits other Macs too; empty is the last folder used.
    var pdfFolder = ""
    var pdfTextSize = 12
    var pdfMargins = PDFMargins.normal
    var pdfDates = true

    static let lastUsed = "last"
    /// The languages a new code block can have. The page's list is RUNNABLE in syntax.js.
    static let codeLanguages: [(id: String, label: String)] = [("python", "Python"), ("java", "Java"), ("c", "C"), ("cpp", "C++"), ("javascript", "JavaScript"), ("typescript", "TypeScript"),
        ("html", "HTML"), ("css", "CSS"), ("r", "R"), ("sql", "SQL"), ("swift", "Swift"), ("ruby", "Ruby"), ("julia", "Julia"), ("ocaml", "OCaml")]
    static let codeIdleChoices = [30, 60, 120, 0], pdfTextSizes = 9...14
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
        font = read(.font, font)
        lineSpacing = read(.lineSpacing, lineSpacing)
        pageWidth = read(.pageWidth, pageWidth)
        fontSize = min(32, max(11, read(.fontSize, fontSize)))
        showDates = read(.showDates, showDates)
        highlightColor = read(.highlightColor, highlightColor)
        codeSize = read(.codeSize, codeSize)
        codeLineNumbers = read(.codeLineNumbers, codeLineNumbers)
        codeWraps = read(.codeWraps, codeWraps)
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
        definitions = read(.definitions, definitions)
        let new = read(.newCodeLanguage, newCodeLanguage), last = read(.lastCodeLanguage, lastCodeLanguage), idle = read(.codeIdleMinutes, codeIdleMinutes)
        if new == Self.lastUsed || Self.isCodeLanguage(new) { newCodeLanguage = new }
        if Self.isCodeLanguage(last) { lastCodeLanguage = last }
        if Self.codeIdleChoices.contains(idle) { codeIdleMinutes = idle }
        pdfFolder = read(.pdfFolder, pdfFolder)
        pdfTextSize = min(Self.pdfTextSizes.upperBound, max(Self.pdfTextSizes.lowerBound, read(.pdfTextSize, pdfTextSize)))
        pdfMargins = read(.pdfMargins, pdfMargins)
        pdfDates = read(.pdfDates, pdfDates)
        hotkeys = read(.hotkeys, hotkeys)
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

    static func isCodeLanguage(_ id: String) -> Bool { codeLanguages.contains { $0.id == id } }
    var codeLanguage: String { newCodeLanguage == Self.lastUsed ? lastCodeLanguage : newCodeLanguage }
    /// "30 minutes", "1 hour", or nil for never.
    static func idleTime(_ minutes: Int) -> String? { minutes == 0 ? nil : minutes % 60 == 0 ? counted(minutes / 60, "hour") : counted(minutes, "minute") }

    /// How a note looks, as the variables at the top of style.css: on screen, or on paper.
    func style(_ theme: Theme, printed: Bool = false) -> [String: String] {
        // WebKit prints a page's points 16/15 as large as they are.
        func points(_ size: CGFloat) -> String { "\(size * 15 / 16)pt" }
        return ["accent": theme.accentShown, "accent-ink": theme.accentInk, "accent-text": theme.accentTextHex, "font": font.css, "width": pageWidth.css, "code": codeSize.css,
         // The tallest a picture can be on a page, with room for the line it is in.
         "picture": points(792 - pdfMargins.points * 2 - 36),
         "font-size": printed ? points(CGFloat(pdfTextSize)) : "\(fontSize)px", "spacing": "\(printed ? lineSpacing.onPaper : lineSpacing.onScreen)"]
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
    @Published var value: Settings {
        didSet {
            guard value != oldValue else { return }
            save(); changed?()
        }
    }
    @Published var mac: MacSettings {
        didSet {
            guard mac != oldValue else { return }
            mac.save(); changed?()
            if mac.programs != oldValue.programs { lookForLanguages() }
        }
    }
    /// The languages whose program isn't on this Mac. Lists show them last; their blocks can be written but not run.
    @Published private(set) var missing: [String] = []
    private var looks = 0
    @Published private(set) var systemIsDark = false
    var changed: (() -> Void)?
    private let file: URL

    init(file: URL) {
        self.file = file
        value = (try? JSONDecoder().decode(Settings.self, from: Data(contentsOf: file))) ?? Settings()
        mac = .load()
    }

    private func save() { try? value.write(to: file) }

    func noteSystemAppearance(_ appearance: NSAppearance) {
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if dark != systemIsDark { systemIsDark = dark; changed?() }
    }
    /// Finds out again what is missing: at launch, on coming back to Memo, and when a program's location changes.
    func lookForLanguages() {
        looks += 1
        let look = looks, chosen = mac.programs
        Task.detached { [weak self] in
            let missing = Toolchain.needing.map(\.id).filter { Toolchain.shared.find($0, in: chosen) == nil }
            await MainActor.run { [weak self] in
                guard let self, look == looks, missing != self.missing else { return }
                self.missing = missing
                changed?()
            }
        }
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
