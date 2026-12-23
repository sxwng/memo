import AppKit
import SwiftUI

/// A problem worth telling the person about, in plain words.
struct MemoError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A note, folder or PDF, by its path from the top of Memos. Notes are written without ".md", and PDFs without ".pdf".
struct Ref: Hashable {
    enum Kind: String {
        case note, folder, document
        /// What the names of its files end in.
        var ending: String { switch self { case .note: ".md"; case .folder: ""; case .document: ".pdf" } }
        var word: String { switch self { case .note: "note"; case .folder: "folder"; case .document: "PDF" } }
    }
    var path: String
    var kind: Kind
    var isFolder: Bool { kind == .folder }
    var name: String { path.split(separator: "/").last.map(String.init) ?? "Memos" }
    var parent: String { path.split(separator: "/").dropLast().joined(separator: "/") }

    static func note(_ path: String) -> Ref { Ref(path: path, isFolder: false) }
    static func folder(_ path: String) -> Ref { Ref(path: path, isFolder: true) }
    static func document(_ path: String) -> Ref { Ref(path: path, kind: .document) }

    /// How a row travels when it is dragged.
    /// Its file, from the notes folder.
    var file: String { path + kind.ending }
    var token: String { "memo-item:" + kind.rawValue + ":" + path }
    init?(token: String) {
        let parts = token.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "memo-item", let kind = Kind(rawValue: String(parts[1])) else { return nil }
        self.init(path: String(parts[2]), kind: kind)
    }
    init(path: String, kind: Kind) { self.path = path; self.kind = kind }
    init(path: String, isFolder: Bool) { self.init(path: path, kind: isFolder ? .folder : .note) }
}

func joinPath(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

extension String {
    /// APFS treats "Note" and "note" as one name, so comparisons do too.
    var folded: String { precomposedStringWithCanonicalMapping.lowercased() }
}

extension URL {
    var isPDF: Bool { isFileURL && pathExtension.lowercased() == "pdf" }
    /// Whether it may be opened in the browser: a web page or a mail address, not a file or another app's link.
    var isWebLink: Bool { ["http", "https", "mailto"].contains(scheme?.lowercased()) }
    /// "open example.com" or "write to ada@example.com". Of a long name the end stays, since that says whose site it is:
    /// google.com.example.org belongs to example.org.
    var whatOpeningDoes: String {
        let mail = scheme?.lowercased() == "mailto", name = mail ? path(percentEncoded: false) : host() ?? absoluteString
        return (mail ? "write to " : "open ") + (name.count > 60 ? "…" + name.suffix(59) : name)
    }
}

extension NSPasteboard {
    /// Copies text, as ⌘C does.
    static func put(_ text: String) { general.clearContents(); general.setString(text, forType: .string) }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x9B87F5
        self.init(srgbRed: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
    /// White or near-black, whichever reads better on this color.
    var readableText: String {
        let own = RGB(hex: hex)
        return own.contrast(RGB(hex: "#1F1F23")) >= own.contrast(RGB(hex: "#FFFFFF")) ? "#1F1F23" : "#FFFFFF"
    }
}
extension Color { init(hex: String) { self.init(nsColor: NSColor(hex: hex)) } }

/// The interface's colors: dark grey or white, plus the chosen accent. Everything written in them can be read on every
/// surface here (a contrast of 4.5), and icons and buttons stand out (3); the tests check each pair. The editor's page
/// has the same greys in style.css.
struct Theme: Equatable {
    var dark: Bool
    /// The accent as it was picked. What is drawn is accentShown and accentInk, which this mode's background may darken or lighten.
    var accentHex: String

    var pageHex: String { dark ? "#242426" : "#FFFFFF" }
    var sideHex: String { dark ? "#1C1C1E" : "#F7F7F9" }
    var textHex: String { dark ? "#DEDEDF" : "#1F1F23" }
    var mutedHex: String { dark ? "#AFAFB7" : "#5C5C65" }
    var hoverHex: String { dark ? "#2E2E31" : "#ECECF0" }
    var errorHex: String { dark ? "#FF8A8A" : "#B3282F" }
    var goodHex: String { dark ? "#5DBB78" : "#2F8548" }
    /// What things are drawn on, here and in the editor (whose hover and code header are a little lighter when dark).
    var surfaces: [RGB] { [pageHex, sideHex, hoverHex, dark ? "#303033" : "#EFEFF3"].map(RGB.init(hex:)) }

    /// For icons, buttons and marks.
    var accentShown: String { visibleHex(accentHex) }
    /// For words, such as links.
    var accentInk: String { RGB(hex: accentHex).standingOut(from: surfaces, by: 4.5, dark: dark).hex }
    /// For words on the accent.
    var accentTextHex: String { NSColor(hex: accentShown).readableText }
    func visibleHex(_ hex: String) -> String { RGB(hex: hex).standingOut(from: surfaces, by: 3, dark: dark).hex }

    var accent: Color { Color(hex: accentShown) }
    var accentWords: Color { Color(hex: accentInk) }
    var accentText: Color { Color(hex: accentTextHex) }
    func visible(_ hex: String) -> Color { Color(hex: visibleHex(hex)) }
    var page: Color { Color(hex: pageHex) }
    var side: Color { Color(hex: sideHex) }
    var text: Color { Color(hex: textHex) }
    var muted: Color { Color(hex: mutedHex) }
    var line: Color { Color(hex: dark ? "#38383C" : "#E6E6EA") }
    var hover: Color { Color(hex: hoverHex) }
    var error: Color { Color(hex: errorHex) }
    var good: Color { Color(hex: goodHex) }
    var selectedOpacity: Double { dark ? 0.22 : 0.2 }
    var selected: Color { accent.opacity(selectedOpacity) }
}
