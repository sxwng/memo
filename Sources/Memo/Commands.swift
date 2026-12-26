import AppKit
import SwiftUI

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

extension Hotkey {
    /// The same for SwiftUI, which shows it in a menu of its own, such as those in the formatting bar.
    var shortcut: KeyboardShortcut? {
        guard let character = key.first else { return nil }
        let names: [Character: KeyEquivalent] = ["\r": .return, "\t": .tab, "\u{1b}": .escape, " ": .space, "\u{7f}": .delete, "\u{f700}": .upArrow, "\u{f701}": .downArrow, "\u{f702}": .leftArrow, "\u{f703}": .rightArrow]
        var modifiers: EventModifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return KeyboardShortcut(names[character] ?? KeyEquivalent(character), modifiers: modifiers)
    }
}

/// Everything in Memo's menus. Each can be given another shortcut in Settings.
enum Command: String, CaseIterable {
    case newNote, newFolder, closeTab, nextTab, previousTab, addPDF, exportPDF, saveVersion, history, star
    case search, find, archive, toggleSidebar, outline, definitions, document, settings
    case bold, italic, underline, highlight, strike, code, link
    case heading1, heading2, heading3, body, bullets, numbers, checkbox, quote, fold, foldAll
    case table, math, codeBlock, terminal, graph, diagram, definition
    case runBlock, runAll, stop, restart

    enum Group: String, CaseIterable { case notes = "Notes", find = "Find and view", format = "Format text", lines = "Headings and lists", insert = "Insert", code = "Code" }

    var group: Group {
        switch self {
        case .newNote, .newFolder, .closeTab, .nextTab, .previousTab, .addPDF, .exportPDF, .saveVersion, .history, .star: .notes
        case .search, .find, .archive, .toggleSidebar, .outline, .definitions, .document, .settings: .find
        case .bold, .italic, .underline, .highlight, .strike, .code, .link: .format
        case .heading1, .heading2, .heading3, .body, .bullets, .numbers, .checkbox, .quote, .fold, .foldAll: .lines
        case .table, .math, .codeBlock, .terminal, .graph, .diagram, .definition: .insert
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
        case .addPDF: "Add PDF…"
        case .exportPDF: "Export as PDF…"
        case .saveVersion: "Save Version Now"
        case .history: "Version History"
        case .star: "Star or Unstar Note"
        case .search: "Search Notes"
        case .find: "Find"
        case .archive: "Show Archive"
        case .toggleSidebar: "Show or Hide Sidebar"
        case .outline: "Show or Hide Outline"
        case .definitions: "Show or Hide Definitions"
        case .document: "Show or Hide PDF"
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
        case .definition: "Define or Show Meaning"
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
        case .addPDF: Hotkey("p", [.command, .shift])
        case .exportPDF: Hotkey("e", [.command, .shift])
        case .saveVersion: Hotkey("s", [.command, .option])
        case .history: Hotkey("y")
        case .star: Hotkey("s", [.command, .shift])
        case .search: Hotkey("f", [.command, .shift])
        case .find: Hotkey("f")
        case .archive: .none
        case .toggleSidebar: Hotkey("\\")
        case .outline: Hotkey("o", [.command, .option])
        case .definitions: Hotkey("l", [.command, .option])
        case .document: Hotkey("p", [.command, .option])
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
        case .definition: Hotkey("d", [.command, .shift])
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
    var needsNote: Bool { isEditing || [.closeTab, .nextTab, .previousTab, .exportPDF, .saveVersion, .history, .star, .definitions, .stop, .restart].contains(self) }
}
