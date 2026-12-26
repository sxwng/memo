import MemoShared
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case appearance = "Appearance", sidebar = "Sidebar", editor = "Editor", replace = "Replacements", code = "Code", pdf = "PDF", time = "Date & Time", shortcuts = "Shortcuts", storage = "Storage", claude = "Claude"
        var symbol: String {
            switch self {
            case .appearance: "paintpalette"
            case .sidebar: "sidebar.left"
            case .editor: "text.cursor"
            case .replace: "arrow.left.arrow.right"
            case .code: "curlybraces"
            case .pdf: "arrow.down.doc"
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
    /// Every control in Appearance.
    static let controlWidth: CGFloat = 260

    var body: some View {
        let theme = settings.theme
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 8).padding(.bottom, 8)
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        Label(item.rawValue, systemImage: item.symbol).labelStyle(ListedLabel()).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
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
                row("Mode") { wide(\.appearance, [(.system, "Match this Mac"), (.light, "Light"), (.dark, "Dark")]) }
                row("Accent color") { AccentSlider(label: "Accent color", theme: theme, hex: $settings.value.accent).frame(width: Self.controlWidth) }
                Divider()
                row("Font") { wide(\.font, [(.system, "System"), (.serif, "Serif"), (.rounded, "Rounded")]) }
                row("Text size") { TextSizeSlider(size: $settings.value.fontSize, width: Self.controlWidth) }
                row("Line spacing") { wide(\.lineSpacing, [(.compact, "Compact"), (.normal, "Normal"), (.relaxed, "Relaxed")]) }
                row("Page width") { wide(\.pageWidth, [(.narrow, "Narrow"), (.normal, "Normal"), (.wide, "Wide"), (.full, "Full")]) }
                Text("PDFs use this font and line spacing too. Full uses the whole window.").note(theme)
            }
        case .sidebar:
            form {
                ForEach(SidebarPart.allCases, id: \.self) { toggle($0.rawValue, workspace.shows($0), $0.about) }
                Text("Your notes always show. Right-clicking a title in the sidebar, such as Notes, offers the same choices.").note(theme)
            }
        case .editor:
            form {
                toggle("Dates under the title", \.showDates, "When the note was created and last modified. Double-clicking a note in the sidebar shows them too.")
                toggle("Word count", \.showWords)
                toggle("Character count", \.showCharacters)
                toggle("Indentation guides", \.indentGuides, "Faint vertical lines that show how far text is indented, outside code blocks.")
                toggle("Close brackets", \.closePairs, "Typing ( [ { < or a quote adds the closing one, in text, equations and code.")
                toggle("Check spelling", \.checkSpelling, "Underlines misspelled words as you write, except in code and equations.")
                toggle("Turn typed math into equations", \.autoMath, "3^5 becomes $3^5$ when you type a space or Return after it. It needs a number and a sign like ^ + * or =, so I/O, 1/2 and 12/19 stay as typed. Undo brings back what you typed.")
                toggle("Definitions", \.definitions, "A term followed by :: has its meaning shown wherever you use it. While this is off, :: is ordinary text; nothing in your notes changes.")
            }
        case .replace: ReplacementSettings(theme: theme)
        case .code:
            form {
                row("New code blocks") {
                    Picker("", selection: $settings.value.newCodeLanguage) {
                        let missing = settings.missing
                        ForEach(Settings.codeLanguages.filter { !missing.contains($0.id) }, id: \.id) { Text($0.label).tag($0.id) }
                        Divider()
                        Text("Last used").tag(Settings.lastUsed)
                        if !missing.isEmpty {
                            Section("Not installed") { ForEach(Settings.codeLanguages.filter { missing.contains($0.id) }, id: \.id) { Text($0.label).tag($0.id) } }
                        }
                    }.labelsHidden().fixedSize()
                }
                row("Text size") { picker(\.codeSize, [(.small, "Small"), (.normal, "Normal"), (.large, "Large"), (.larger, "Larger")]) }
                toggle("Line numbers", \.codeLineNumbers)
                VStack(alignment: .leading, spacing: 3) {
                    row("Long lines") { picker(\.codeWraps, [(true, "Wrap"), (false, "Scroll")]) }
                    Text("With Scroll, swipe sideways over a block or drag the bar at its bottom. What code prints scrolls too. PDFs always wrap, since paper can't scroll.").note(theme)
                }
                row("Tab size") { Stepper(counted(settings.value.codeTabSize, "space"), value: $settings.value.codeTabSize, in: 1...8) }
                VStack(alignment: .leading, spacing: 3) {
                    row("End idle sessions") {
                        Picker("", selection: $settings.value.codeIdleMinutes) {
                            ForEach(Settings.codeIdleChoices, id: \.self) { Text(Settings.idleTime($0).map { "After \($0)" } ?? "Never").tag($0) }
                        }.labelsHidden().fixedSize()
                    }
                    Text("Ending a session clears a note's imports and variables and frees its memory, about 150 MB for Python with pandas and plots, plus your data. With Never, that happens when the note closes. Running code is never ended.").note(theme)
                }
                Divider()
                Text("Programs that run code blocks").font(.system(size: 13, weight: .semibold))
                Text("Memo finds these by itself. Type a location only to use a different one; it is kept on this Mac, not with your notes. Changes apply the next time a note's code session starts.").note(theme)
                ProgramList(theme: theme)
                Divider()
                Text("Terminal blocks").font(.system(size: 13, weight: .semibold))
                Text("Packages they install with pip, npm or install.packages are kept apart from this Mac's own, in \(Packages.shared.root.path(percentEncoded: false)). All notes share them.").note(theme).textSelection(.enabled)
                toggle("Let terminal blocks change this Mac", $settings.mac.terminalChangesMac, "Needed for commands like brew install. While this is off, terminal blocks can't change Homebrew, Anaconda, apps or your shell's settings. Applies the next time a note's code session starts, on this Mac only.")
            }
        case .pdf:
            form {
                PDFFolderSetting(theme: theme)
                row("Text size") { Stepper("\(settings.value.pdfTextSize) pt", value: $settings.value.pdfTextSize, in: Settings.pdfTextSizes) }
                row("Margins") { picker(\.pdfMargins, [(.narrow, "Narrow"), (.normal, "Normal"), (.wide, "Wide")]) }
                Text("Half an inch, three quarters of an inch, or one inch.").note(theme)
                toggle("Show dates", \.pdfDates, "When the note was created and last modified, under its title.")
                Text("The font and line spacing are the ones in Appearance.").note(theme)
            }
        case .time:
            form {
                row("Clock") { picker(\.clock, [(.system, "Match this Mac"), (.twelve, "12-hour"), (.twentyFour, "24-hour")]) }
                Text("Example: \(settings.value.dayAndTime(Date()))").note(theme)
            }
        case .shortcuts:
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Click a shortcut, then press the new keys. Press Delete to remove it.").note(theme)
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
                toggle("Pictures of graphs and diagrams", \.savePictures, "Keeps a picture of each graph and diagram in \(Library.imageStorage), linked under it, so other apps and devices show it too. Memo hides these links.")
                Divider()
                VersionSettings(theme: theme)
            }
        case .claude: ClaudeSettings(library: workspace.library, theme: theme)
        }
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: 16, content: content) }
    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        SettingRow(label, control: content)
    }
    private func picker<T: Hashable>(_ path: WritableKeyPath<Settings, T>, _ choices: [(T, String)]) -> some View {
        segments(path, choices).fixedSize()
    }
    /// As wide as the sliders beside it.
    private func wide<T: Hashable>(_ path: WritableKeyPath<Settings, T>, _ choices: [(T, String)]) -> some View {
        segments(path, choices).frame(width: Self.controlWidth)
    }
    private func segments<T: Hashable>(_ path: WritableKeyPath<Settings, T>, _ choices: [(T, String)]) -> some View {
        Picker("", selection: $settings.value[dynamicMember: path]) {
            ForEach(choices, id: \.0) { Text($0.1).tag($0.0) }
        }.pickerStyle(.segmented).labelsHidden()
    }
    private func toggle(_ label: String, _ path: WritableKeyPath<Settings, Bool>, _ note: String? = nil) -> some View {
        toggle(label, $settings.value[dynamicMember: path], note)
    }
    private func toggle(_ label: String, _ isOn: Binding<Bool>, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            row(label) { Toggle("", isOn: isOn).toggleStyle(.switch).controlSize(.small).labelsHidden() }
            if let note { Text(note).note(settings.theme) }
        }
    }
}

/// The programs that were found, then the missing ones, folded away under one line.
struct ProgramList: View {
    @EnvironmentObject var settings: SettingsStore
    var theme: Theme
    /// Decided when the page opens, so a row doesn't move away while its location is being typed.
    @State private var tucked: [String] = []
    @State var open = false

    var body: some View {
        let missing = Toolchain.installable.filter { tucked.contains($0.id) }
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Toolchain.installable.filter { !tucked.contains($0.id) }, id: \.id) { ProgramRow(language: $0, theme: theme) }
            if !missing.isEmpty {
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 10)
                        Text("Not installed").font(.system(size: 13)).fixedSize()
                        if !open { Text(missing.map(\.row).joined(separator: ", ")).note(theme).lineLimit(1) }
                        Spacer(minLength: 0)
                    }.foregroundStyle(theme.muted).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open { ForEach(missing, id: \.id) { ProgramRow(language: $0, theme: theme) } }
            }
        }
        // One with a location of its own stays in sight: that location needs correcting.
        .onAppear { tucked = settings.missing.filter { (settings.mac.programs[$0] ?? "").isEmpty } }
    }
}

private struct ProgramRow: View {
    @EnvironmentObject var settings: SettingsStore
    var language: Toolchain.Language
    var theme: Theme
    @State private var found: String?
    @State private var looked = false

    var body: some View {
        let chosen = settings.mac.programs[language.id] ?? ""
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(language.row).font(.system(size: 13)).lineLimit(1).frame(width: 150, alignment: .leading)
                TextField(found ?? "", text: Binding(get: { chosen }, set: { settings.mac.programs[language.id] = $0.isEmpty ? nil : $0 }), prompt: Text(found ?? (looked ? "Not installed" : "Looking…")))
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
            }
            if looked, found == nil { Text(chosen.isEmpty ? language.help : "There is no program at this location.").font(.system(size: 11.5)).foregroundStyle(theme.muted).padding(.leading, 158) }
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
                Text(recording ? "Press keys…" : key.label).font(.system(size: 12.5)).foregroundStyle(recording ? theme.accentWords : theme.text)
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

/// Where the dialog for saving a PDF opens.
private struct PDFFolderSetting: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var settings: SettingsStore
    var theme: Theme

    var body: some View {
        let chosen = settings.value.pdfFolder
        VStack(alignment: .leading, spacing: 6) {
            SettingRow("Start saving in") {
                Image(systemName: "folder").foregroundStyle(theme.muted)
                Text(chosen.isEmpty ? "Last folder used" : chosen).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle).help(chosen)
                if !chosen.isEmpty { Button("Use Last Folder") { settings.value.pdfFolder = "" } }
                Button("Choose…", action: choose)
            }
            if workspace.pdfFolder == nil { Text("This folder can't be found. Until it is back, saving starts in the last folder used.").font(.system(size: 12)).foregroundStyle(theme.error) }
        }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where saving a PDF starts. You can still pick another folder each time."
        panel.directoryURL = workspace.pdfFolder ?? workspace.downloads
        if panel.runModal() == .OK, let url = panel.url { settings.value.pdfFolder = (url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath }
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
                Text(NotesFolder.describe(root)).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(root.path(percentEncoded: false))
                Spacer(minLength: 8)
                Button("Show in Finder") { workspace.showInFinder(.folder("")) }.fixedSize()
            }
            HStack {
                if let drive = NotesFolder.iCloudRoot, !NotesFolder.isInICloud(root) { Button("Move to iCloud Drive…") { asking = drive } }
                if !NotesFolder.same(root, Library.standardRoot) { Button("Move to This Mac…") { asking = Library.standardRoot } }
                Button("Choose Folder…") { if let url = NotesFolder.choose(starting: root.deletingLastPathComponent()) { asking = url } }
            }
            Text("Notes are ordinary .md files. Images are in \(Library.imageStorage), and each subject's PDFs are in its docs folder; settings and earlier versions are in a hidden folder called .memo. In iCloud Drive, they are on your other devices too.").note(theme)
            LooseImages(library: workspace.library, theme: theme)
            if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(theme.error) }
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

/// Offers to put images in imgs that are elsewhere, such as those that came with notes from another app.
private struct LooseImages: View {
    @EnvironmentObject var workspace: Workspace
    @ObservedObject var library: Library
    var theme: Theme

    var body: some View {
        let count = library.looseImages().count
        if count > 0 {
            HStack {
                Text("\(counted(count, "image")) \(count == 1 ? "is" : "are") outside \(Library.imageStorage). Moving \(count == 1 ? "it" : "them") there also updates the notes that use \(count == 1 ? "it" : "them").").note(theme).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(count == 1 ? "Move Image" : "Move Images") { workspace.fileImages() }.fixedSize()
            }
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
            SettingRow("Save a version") {
                Picker("", selection: $settings.value.versionMinutes) {
                    ForEach(Settings.versionMinuteChoices, id: \.self) { Text($0 == 0 ? "Only when the note closes" : "Every \($0) minutes of editing").tag($0) }
                }.labelsHidden().fixedSize()
            }
            SettingRow("Keep for each note") {
                Picker("", selection: Binding(get: { settings.value.versionLimit }, set: choose)) {
                    ForEach(Settings.versionLimitChoices, id: \.self) { Text($0 == 0 ? "All versions" : "\($0) versions").tag($0) }
                }.labelsHidden().fixedSize()
            }
            Text("Past that number, Memo deletes versions that are close together, older ones first. The first version stays, and so do those you save or name yourself, which aren't counted.\(size)").note(theme)
        }
        .onAppear(perform: measure)
        .confirmationDialog("Keep fewer versions?", isPresented: Binding(get: { fewer != nil }, set: { if !$0 { fewer = nil } }), presenting: fewer) { choice in
            Button("Delete \(counted(choice.versions, "Version"))", role: .destructive) { workspace.keepVersions(choice.limit); measure() }
        } message: { choice in
            Text("This deletes \(counted(choice.versions, "older version")) from \(counted(choice.notes, "note")). They can't be brought back. The notes themselves don't change.")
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
