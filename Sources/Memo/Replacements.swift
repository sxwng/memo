import AppKit
import SwiftUI

/// Something that turns into something else once it is typed, such as --> into →.
struct Replacement: Codable, Equatable, Hashable {
    var typed: String
    var becomes: String
}

/// The replacements Memo comes with, this Mac's own, and how they combine with the person's list.
enum Replacements {
    struct Group { var name: String, isOn = true, entries: [Replacement] }
    private static func list(_ pairs: [(String, String)]) -> [Replacement] { pairs.map { Replacement(typed: $0.0, becomes: $0.1) } }
    static let groups = [
        Group(name: "Arrows", entries: list([("-->", "→"), ("<--", "←"), ("<-->", "↔"), ("->", "→"), ("<->", "↔"), ("==>", "⇒"), ("<==", "⇐"), ("<==>", "⇔"), ("=>", "⇒"), ("<=>", "⇔")])),
        Group(name: "Symbols", entries: list([("!=", "≠"), ("<=", "≤"), (">=", "≥"), ("~=", "≈"), ("+/-", "±"), ("--", "—"), ("...", "…"), ("(c)", "©"), ("(r)", "®"), ("(tm)", "™")])),
        // Off at first: 3/4 is as often a date.
        Group(name: "Fractions", isOn: false, entries: list([("1/2", "½"), ("1/3", "⅓"), ("2/3", "⅔"), ("1/4", "¼"), ("3/4", "¾"), ("1/5", "⅕"), ("2/5", "⅖"), ("3/5", "⅗"), ("4/5", "⅘"),
                                                             ("1/6", "⅙"), ("5/6", "⅚"), ("1/8", "⅛"), ("3/8", "⅜"), ("5/8", "⅝"), ("7/8", "⅞")])),
    ]
    /// The list in System Settings → Keyboard → Text Replacements. The tests swap this out.
    static var mac: () -> [String: String] = { NSSpellChecker.shared.userReplacementsDictionary }

    /// Everything that is replaced with these settings. The person's own come before the Mac's, and those before Memo's.
    static func active(_ settings: Settings) -> [String: String] {
        guard settings.replaceText else { return [:] }
        var all: [String: String] = [:]
        for group in groups { for entry in group.entries where settings.replaces(entry, in: group) {
            all[entry.typed] = entry.becomes
            all[entry.typed.uppercased()] = entry.becomes // (C), (TM)
        } }
        if settings.macReplacements { for (typed, becomes) in mac() where !typed.isEmpty { all[typed] = becomes } }
        for entry in settings.ownReplacements { all[entry.typed] = entry.becomes }
        return all
    }
}

extension Settings {
    func replaces(_ entry: Replacement, in group: Replacements.Group) -> Bool { replacementChoices[entry.typed] ?? group.isOn }
    mutating func setReplaces(_ on: Bool, _ entry: Replacement, in group: Replacements.Group) { replacementChoices[entry.typed] = on == group.isOn ? nil : on }

    /// Adds to the person's own list, or changes what is there under that name. Returns why it can't, if so.
    mutating func addReplacement(_ typed: String, _ becomes: String) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines), becomes = becomes.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty || becomes.isEmpty { return "Fill in both." }
        if typed.count > 100 { return "What you type can have at most 100 characters." }
        if typed == becomes { return "Those are the same." }
        if let i = ownReplacements.firstIndex(where: { $0.typed == typed }) { ownReplacements[i].becomes = becomes } else { ownReplacements.insert(Replacement(typed: typed, becomes: becomes), at: 0) }
        return nil
    }
}

/// Settings → Replacements.
struct ReplacementSettings: View {
    @EnvironmentObject var settings: SettingsStore
    var theme: Theme
    @State private var typed = ""
    @State private var becomes = ""
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                toggle("Replace text as you type", $settings.value.replaceText)
                note("--> becomes → when you type a space, Return or something else after it. ⌘Z right after it brings back what you typed, and a \\ before it keeps it as it is. Code, equations and links are left alone.")
            }
            Group {
                Divider()
                own
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    toggle("Use this Mac's replacements", $settings.value.macReplacements)
                    let count = Replacements.mac().count
                    note("\(count == 0 ? "There are none yet" : "There \(count == 1 ? "is 1" : "are \(count)")"). They are in System Settings → Keyboard → Text Replacements.")
                }
                Divider()
                ForEach(Replacements.groups, id: \.name) { builtIn($0) }
            }.disabled(!settings.value.replaceText).opacity(settings.value.replaceText ? 1 : 0.5)
        }
    }

    private var own: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Your own").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                TextField("Replace", text: $typed).frame(width: 120).focused($typing)
                Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(theme.muted)
                TextField("With", text: $becomes)
                Button("Add", action: add).disabled(typed.isEmpty || becomes.isEmpty)
            }.textFieldStyle(.roundedBorder).font(.system(size: 13)).onSubmit(add)
            if let problem { note(problem) }
            ForEach(settings.value.ownReplacements, id: \.typed) { entry in
                HStack(spacing: 8) {
                    Text(entry.typed).lineLimit(1).frame(width: 120, alignment: .leading)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(theme.muted)
                    Text(entry.becomes).lineLimit(2)
                    Spacer(minLength: 4)
                    button("pencil", "Change “\(entry.typed)”") { (typed, becomes) = (entry.typed, entry.becomes); typing = true }
                    button("trash", "Remove “\(entry.typed)”") { settings.value.ownReplacements.removeAll { $0.typed == entry.typed } }
                }.font(.system(size: 13)).padding(.horizontal, 6)
            }
        }
    }
    private func add() {
        guard !(typed.isEmpty && becomes.isEmpty) else { return }
        problem = settings.value.addReplacement(typed, becomes)
        if problem == nil { typed = ""; becomes = ""; typing = true }
    }

    private func builtIn(_ group: Replacements.Group) -> some View {
        let all = group.entries.allSatisfy { settings.value.replaces($0, in: group) }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(group.name).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(all ? "Turn All Off" : "Turn All On") { for entry in group.entries { settings.value.setReplaces(!all, entry, in: group) } }.controlSize(.small)
            }
            if !group.isOn { note("Off at first, because 3/4 may be a date.") }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4), alignment: .leading, spacing: 6) {
                ForEach(group.entries, id: \.typed) { entry in
                    Toggle(isOn: Binding(get: { settings.value.replaces(entry, in: group) }, set: { settings.value.setReplaces($0, entry, in: group) })) {
                        Text("\(entry.typed)  ").font(.system(size: 12, design: .monospaced)) + Text(entry.becomes).font(.system(size: 14))
                    }.toggleStyle(.checkbox).accessibilityLabel("\(entry.typed) becomes \(entry.becomes)")
                }
            }
        }
    }

    private func toggle(_ label: String, _ on: Binding<Bool>) -> some View {
        HStack { Text(label).font(.system(size: 13)); Spacer(); Toggle(label, isOn: on).toggleStyle(.switch).controlSize(.small).labelsHidden() }
    }
    private func note(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(theme.muted) }
    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(theme.muted).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
