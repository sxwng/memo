import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case appearance = "Appearance", editor = "Editor", replace = "Replacements", code = "Code", time = "Date & Time", shortcuts = "Shortcuts", storage = "Storage", claude = "Claude"
        var symbol: String {
            switch self {
            case .appearance: "paintpalette"
            case .editor: "text.cursor"
            case .replace: "arrow.left.arrow.right"
            case .code: "curlybraces"
            case .time: "clock"
            case .shortcuts: "keyboard"
            case .storage: "internaldrive"
            case .claude: "sparkle"
            }
        }
    }
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    @State var page = Page.appearance

    var body: some View {
        let theme = settings.theme
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 8).padding(.bottom, 8)
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        Label(item.rawValue, systemImage: item.symbol).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(page == item ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.padding(12).frame(width: 170).background(theme.side)
            Rectangle().fill(theme.line).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView { content(theme).padding(22).frame(maxWidth: .infinity, alignment: .topLeading) }
                HStack { Spacer(); Button("Done") { workspace.showSettings = false }.buttonStyle(AccentButton(theme: theme)).keyboardShortcut(.defaultAction) }.padding(14)
            }
        }
        .frame(width: 660, height: 480).background(theme.page).foregroundStyle(theme.text).tint(theme.accent)
        .onExitCommand { workspace.showSettings = false }
    }

    @ViewBuilder private func content(_ theme: Theme) -> some View {
        switch page {
        case .appearance:
            form {
                row("Mode") { picker(\.appearance, [(.system, "Match this Mac"), (.light, "Light"), (.dark, "Dark")]) }
                row("Accent color") {
                    HStack(spacing: 9) {
                        ForEach(Settings.accents, id: \.hex) { choice in
                            Button { settings.value.accent = choice.hex } label: {
                                Circle().fill(Color(hex: choice.hex)).frame(width: 21, height: 21)
                                    .overlay(Circle().strokeBorder(theme.text.opacity(settings.value.accent == choice.hex ? 0.85 : 0), lineWidth: 2))
                            }.buttonStyle(.plain).help(choice.name).accessibilityLabel(choice.name)
                        }
                        ColorPicker("", selection: Binding(get: { Color(hex: settings.value.accent) }, set: { settings.value.accent = NSColor($0).hex }), supportsOpacity: false).labelsHidden().help("Another color")
                    }
                }
            }
        case .editor:
            form {
                row("Text size") {
                    HStack { Slider(value: $settings.value.fontSize, in: 11...32, step: 1).frame(width: 190); Text("\(Int(settings.value.fontSize))").monospacedDigit().frame(width: 24, alignment: .trailing) }
                }
                toggle("Word count", \.showWords)
                toggle("Character count", \.showCharacters)
                toggle("Indentation guides", \.indentGuides, "Faint vertical lines that show how far text is indented, outside code blocks.")
                toggle("Close brackets", \.closePairs, "Typing ( [ { < or a quote adds the closing one, in text, equations and code.")
                toggle("Check spelling", \.checkSpelling, "Underlines misspelled words as you write, except in code and equations.")
                toggle("Turn typed math into equations", \.autoMath, "3^5 becomes $3^5$ when you type a space or Return after it. It needs a number and a sign like ^ + * or =, so I/O, 1/2 and 12/19 stay as typed. Undo brings back what you typed.")
            }
        case .replace: ReplacementSettings(theme: theme)
        case .code:
            form {
                row("Tab size") { Stepper("\(settings.value.codeTabSize) space\(settings.value.codeTabSize == 1 ? "" : "s")", value: $settings.value.codeTabSize, in: 1...8) }
                Divider()
                Text("Programs that run code blocks").font(.system(size: 13, weight: .semibold))
                Text("Memo finds these by itself. Type a location only to use a different one. Changes apply the next time a note's code session starts.").font(.system(size: 12)).foregroundStyle(theme.muted)
                ForEach(Toolchain.languages.filter { $0.id != "terminal" }, id: \.id) { ProgramRow(language: $0, theme: theme) }
                Divider()
                Text("Terminal blocks").font(.system(size: 13, weight: .semibold))
                Text("Packages they install with pip, npm or install.packages are kept apart from this Mac's own, in \(Packages.shared.root.path(percentEncoded: false)). All notes share them.").font(.system(size: 12)).foregroundStyle(theme.muted).textSelection(.enabled)
                toggle("Let terminal blocks change this Mac", \.terminalChangesMac, "Needed for commands like brew install. While this is off, terminal blocks can't change Homebrew, Anaconda, apps or your shell's settings. Applies the next time a note's code session starts.")
            }
        case .time:
            form {
                row("Clock") { picker(\.clock, [(.system, "Match this Mac"), (.twelve, "12-hour"), (.twentyFour, "24-hour")]) }
                Text("Example: \(settings.value.dayAndTime(Date()))").font(.system(size: 12)).foregroundStyle(theme.muted)
            }
        case .shortcuts:
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Click a shortcut, then press the new keys. Press Delete to remove it.").font(.system(size: 12)).foregroundStyle(theme.muted)
                    Spacer()
                    Button("Restore All") { settings.value.hotkeys = [:] }.disabled(settings.value.hotkeys.isEmpty)
                }
                ForEach(Command.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(group.rawValue).font(.system(size: 13, weight: .semibold))
                        ForEach(Command.allCases.filter { $0.group == group }, id: \.self) { HotkeyRow(command: $0, theme: theme) }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("While typing").font(.system(size: 13, weight: .semibold))
                    ForEach([("Run block and go to the next", "⇧↩"), ("Indent, or move to the next table cell", "⇥"), ("Outdent", "⇧⇥"), ("Go to tab 1–9", "⌘1 – ⌘9")], id: \.0) { name, keys in
                        HStack { Text(name); Spacer(); Text(keys).foregroundStyle(theme.muted).padding(.trailing, 10) }.font(.system(size: 13))
                    }
                }
            }
        case .storage:
            form {
                FolderSettings(theme: theme)
                toggle("Pictures of graphs and diagrams", \.savePictures, "Keeps a picture of each graph and diagram in imgs, linked under it, so other apps and devices show it too. Memo hides these links.")
                Divider()
                VersionSettings(theme: theme)
            }
        case .claude: ClaudeSettings(library: workspace.library, theme: theme)
        }
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: 16, content: content) }
    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack { Text(label).font(.system(size: 13)).frame(width: 130, alignment: .leading); content(); Spacer(minLength: 0) }
    }
    private func picker<T: Hashable>(_ path: WritableKeyPath<Settings, T>, _ choices: [(T, String)]) -> some View {
        Picker("", selection: Binding(get: { settings.value[keyPath: path] }, set: { settings.value[keyPath: path] = $0 })) {
            ForEach(choices, id: \.0) { Text($0.1).tag($0.0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
    private func toggle(_ label: String, _ path: WritableKeyPath<Settings, Bool>, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            row(label) { Toggle("", isOn: Binding(get: { settings.value[keyPath: path] }, set: { settings.value[keyPath: path] = $0 })).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(settings.theme.muted) }
        }
    }
}

private struct ProgramRow: View {
    @EnvironmentObject var settings: SettingsStore
    var language: Toolchain.Language
    var theme: Theme
    @State private var found: String?
    @State private var looked = false

    var body: some View {
        let chosen = settings.value.programs[language.id] ?? ""
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(language.label).font(.system(size: 13)).frame(width: 130, alignment: .leading)
                TextField(found ?? "", text: Binding(get: { chosen }, set: { settings.value.programs[language.id] = $0.isEmpty ? nil : $0 }), prompt: Text(found ?? (looked ? "Not installed" : "Looking…")))
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
            }
            if looked, found == nil { Text(chosen.isEmpty ? language.help : "There is no program at this location.").font(.system(size: 11.5)).foregroundStyle(theme.muted).padding(.leading, 138) }
        }
        .task(id: chosen) {
            let id = language.id
            found = await Task.detached { Toolchain.shared.find(id, chosen: chosen) }.value
            looked = true
        }
    }
}

private struct HotkeyRow: View {
    @EnvironmentObject var settings: SettingsStore
    var command: Command
    var theme: Theme
    @State private var recording = false
    @State private var monitor: Any?
    @State private var clash: String?

    var body: some View {
        let key = settings.hotkey(command)
        HStack {
            Text(command.title.replacingOccurrences(of: "…", with: "")).font(.system(size: 13))
            Spacer()
            if let clash { Text(clash).font(.system(size: 11.5)).foregroundStyle(theme.muted) }
            if settings.value.hotkeys[command.rawValue] != nil, !recording {
                Button { settings.setHotkey(nil, for: command); clash = nil } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 10)) }.buttonStyle(.plain).help("Back to \(command.standard.label)")
            }
            Button { recording ? stop() : start() } label: {
                Text(recording ? "Press keys…" : key.label).font(.system(size: 12.5)).foregroundStyle(recording ? theme.accent : theme.text)
                    .frame(minWidth: 74).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(theme.hover, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(recording ? theme.accent : theme.line))
            }.buttonStyle(.plain)
        }.onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        clash = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }                                   // Escape
            if event.keyCode == 51, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) { settings.setHotkey(Hotkey.none, for: command); stop(); return nil } // Delete
            guard let key = Hotkey(event: event) else { NSSound.beep(); return nil }
            if let other = Command.allCases.first(where: { $0 != command && settings.hotkey($0) == key }) { clash = "\(key.label) is used by \(other.title)" }
            else if MainMenu.reserved.contains(key) { clash = "\(key.label) is used by macOS" }
            else { settings.setHotkey(key, for: command) }
            stop()
            return nil
        }
    }
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

/// Where the notes are kept, and moving them elsewhere, such as to iCloud Drive.
private struct FolderSettings: View {
    @EnvironmentObject var workspace: Workspace
    var theme: Theme
    @State private var asking: URL?
    @State private var problem: String?

    var body: some View {
        let root = workspace.library.root
        VStack(alignment: .leading, spacing: 10) {
            Text("Everything Memo saves is in one folder:").font(.system(size: 13))
            HStack(spacing: 8) {
                Image(systemName: NotesFolder.isInICloud(root) ? "icloud" : "folder").foregroundStyle(theme.muted)
                Text(NotesFolder.describe(root)).font(.system(size: 13, weight: .medium)).textSelection(.enabled).help(root.path(percentEncoded: false))
            }
            HStack {
                Button("Show in Finder") { workspace.showInFinder(.folder("")) }
                if let drive = NotesFolder.iCloudRoot, !NotesFolder.isInICloud(root) { Button("Move to iCloud Drive…") { asking = drive } }
                if !NotesFolder.same(root, Library.standardRoot) { Button("Move to This Mac…") { asking = Library.standardRoot } }
                Button("Choose Folder…") { if let url = NotesFolder.choose(starting: root.deletingLastPathComponent()) { asking = url } }
            }
            Text("Notes are ordinary .md files. Images are in imgs; settings and earlier versions are in a hidden folder called .memo. In iCloud Drive, they are on your other devices too.").font(.system(size: 12)).foregroundStyle(theme.muted)
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(Color(hex: "#C2353B")) }
        }
        .confirmationDialog(asking.map { NotesFolder.plan(from: root, to: $0) == .move ? "Move your notes to \(NotesFolder.describe($0))?" : "Use \(NotesFolder.describe($0))?" } ?? "",
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { target in
            Button(NotesFolder.plan(from: root, to: target) == .move ? "Move Notes" : "Use This Folder") {
                problem = nil
                (NSApp.delegate as? AppDelegate)?.useFolder(target) { error in if let error { workspace.show(error) } }
            }
        } message: { target in
            Text(NotesFolder.explain(NotesFolder.plan(from: root, to: target), from: root, to: target) + " Open notes are saved and closed first.")
        }
    }
}

/// How often versions are saved, and how many are kept. Keeping fewer asks first, because it deletes some.
private struct VersionSettings: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    var theme: Theme
    @State private var size = ""
    @State private var fewer: (limit: Int, versions: Int, notes: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Version history").font(.system(size: 13, weight: .semibold))
            HStack {
                Text("Save a version").font(.system(size: 13)).frame(width: 130, alignment: .leading)
                Picker("", selection: $settings.value.versionMinutes) {
                    ForEach(Settings.versionMinuteChoices, id: \.self) { Text($0 == 0 ? "Only when the note closes" : "Every \($0) minutes of editing").tag($0) }
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text("Keep for each note").font(.system(size: 13)).frame(width: 130, alignment: .leading)
                Picker("", selection: Binding(get: { settings.value.versionLimit }, set: choose)) {
                    ForEach(Settings.versionLimitChoices, id: \.self) { Text($0 == 0 ? "All versions" : "\($0) versions").tag($0) }
                }.labelsHidden().fixedSize()
            }
            Text("Past that number, Memo deletes versions that are close together, older ones first. The first version stays, and so do those you save or name yourself, which aren't counted.\(size)").font(.system(size: 12)).foregroundStyle(theme.muted)
        }
        .onAppear(perform: measure)
        .confirmationDialog("Keep fewer versions?", isPresented: Binding(get: { fewer != nil }, set: { if !$0 { fewer = nil } }), presenting: fewer) { choice in
            Button("Delete \(choice.versions) Version\(choice.versions == 1 ? "" : "s")", role: .destructive) { workspace.keepVersions(choice.limit); measure() }
        } message: { choice in
            Text("This deletes \(choice.versions) older version\(choice.versions == 1 ? "" : "s") from \(choice.notes) note\(choice.notes == 1 ? "" : "s"). They can't be brought back. The notes themselves don't change.")
        }
    }
    private func choose(_ limit: Int) {
        let surplus = workspace.library.history.surplus(limit: limit)
        if surplus.versions > 0 { fewer = (limit, surplus.versions, surplus.notes) } else { settings.value.versionLimit = limit }
    }
    private func measure() {
        let bytes = workspace.library.history.size
        size = bytes == 0 ? "" : " All versions together take up \(Int64(bytes).formatted(.byteCount(style: .file)))."
    }
}
