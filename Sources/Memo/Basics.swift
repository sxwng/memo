import AppKit
import SwiftUI

/// A problem worth telling the person about, in plain words.
struct MemoError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A note or folder, by its path from the top of Memos. Notes are written without ".md".
struct Ref: Hashable, Codable {
    var path: String
    var isFolder: Bool
    var name: String { path.split(separator: "/").last.map(String.init) ?? "Memos" }
    var parent: String { path.split(separator: "/").dropLast().joined(separator: "/") }

    static func note(_ path: String) -> Ref { Ref(path: path, isFolder: false) }
    static func folder(_ path: String) -> Ref { Ref(path: path, isFolder: true) }

    /// How a row travels when it is dragged.
    var token: String { "memo-item:" + (isFolder ? "folder:" : "note:") + path }
    init?(token: String) {
        let parts = token.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "memo-item" else { return nil }
        self.init(path: String(parts[2]), isFolder: parts[1] == "folder")
    }
    init(path: String, isFolder: Bool) { self.path = path; self.isFolder = isFolder }
}

func joinPath(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

extension String {
    /// APFS treats "Note" and "note" as one name, so comparisons do too.
    var folded: String { precomposedStringWithCanonicalMapping.lowercased() }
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
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.68 ? "#1F1F23" : "#FFFFFF"
    }
}
extension Color { init(hex: String) { self.init(nsColor: NSColor(hex: hex)) } }

/// The interface's colors: dark grey or white, plus the chosen accent.
struct Theme {
    var dark: Bool
    var accentHex: String
    var accent: Color { Color(hex: accentHex) }
    var accentText: Color { Color(hex: NSColor(hex: accentHex).readableText) }
    var page: Color { Color(hex: dark ? "#242426" : "#FFFFFF") }
    var side: Color { Color(hex: dark ? "#1C1C1E" : "#F7F7F9") }
    var text: Color { Color(hex: dark ? "#DEDEDF" : "#1F1F23") }
    var muted: Color { Color(hex: dark ? "#95959D" : "#7C7C85") }
    var line: Color { Color(hex: dark ? "#38383C" : "#E6E6EA") }
    var hover: Color { Color(hex: dark ? "#2E2E31" : "#ECECF0") }
    var selected: Color { accent.opacity(dark ? 0.26 : 0.2) }
}
