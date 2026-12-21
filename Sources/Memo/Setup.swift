import AppKit
import SwiftUI

/// Where the notes are kept. Which folder is remembered on this Mac; the settings are in the folder itself, so they go
/// along with the notes, also to other Macs when the folder is in iCloud Drive.
enum NotesFolder {
    static var defaults = UserDefaults.standard
    private static let files = FileManager.default

    static var current: URL {
        get { defaults.string(forKey: "notesFolder").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Library.standardRoot }
        set { defaults.set(same(newValue, Library.standardRoot) ? nil : newValue.standardizedFileURL.path, forKey: "notesFolder") }
    }
    /// Whether the setup window was shown, or Memo was in use before it existed.
    static var setUp: Bool {
        get { defaults.bool(forKey: "setUp") }
        set { defaults.set(newValue, forKey: "setUp") }
    }

    /// iCloud Drive's folder, when iCloud Drive is turned on for this Mac.
    static var iCloudDrive: URL? {
        let url = files.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return files.fileExists(atPath: url.path) ? url : nil
    }
    static var iCloudRoot: URL? { iCloudDrive?.appendingPathComponent("Memos", isDirectory: true) }
    static func isInICloud(_ url: URL) -> Bool { iCloudDrive.map { inside(url, $0) } ?? false }

    static func same(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path }
    /// Whether `url` is somewhere in `folder`.
    static func inside(_ url: URL, _ folder: URL) -> Bool {
        url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(folder.standardizedFileURL.resolvingSymlinksInPath().path + "/")
    }

    /// A folder as people know it: "iCloud Drive › Memos", "Documents › Memos", or its path from the home folder.
    static func describe(_ url: URL) -> String {
        if let drive = iCloudDrive, inside(url, drive) {
            return (["iCloud Drive"] + url.standardizedFileURL.path.dropFirst(drive.standardizedFileURL.path.count + 1).split(separator: "/").map(String.init)).joined(separator: " › ")
        }
        let home = files.homeDirectoryForCurrentUser
        if inside(url, home) { return url.standardizedFileURL.path.dropFirst(home.standardizedFileURL.path.count + 1).split(separator: "/").joined(separator: " › ") }
        return url.standardizedFileURL.path
    }

    /// How many notes a folder has: .md files, leaving out hidden folders such as .memo.
    static func noteCount(_ url: URL) -> Int {
        guard let walk = files.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
        var count = 0
        for case let file as URL in walk where file.pathExtension.lowercased() == "md" { count += 1 }
        return count
    }

    /// What choosing another folder does: nothing, moving the notes there, or showing the notes already there
    /// (any notes or Memo settings) and leaving the others where they are.
    enum Plan: Equatable { case same, move, use(notes: Int) }
    static func plan(from old: URL, to new: URL) -> Plan {
        if same(old, new) { return .same }
        let notes = noteCount(new)
        return notes > 0 || files.fileExists(atPath: new.appendingPathComponent(".memo").path) ? .use(notes: notes) : .move
    }
    static func explain(_ plan: Plan, from old: URL, to new: URL) -> String {
        let mine = noteCount(old)
        switch plan {
        case .same: return ""
        case .move:
            return mine == 0 ? "Memo will keep its notes in \(describe(new))." : "Your \(mine) note\(mine == 1 ? "" : "s"), their images and Memo's settings will move to \(describe(new))."
        case .use(let notes):
            let there = notes == 0 ? "\(describe(new)) already has Memo's settings, so Memo will use that folder." : "\(describe(new)) already has \(notes) note\(notes == 1 ? "" : "s"), so Memo will show \(notes == 1 ? "it" : "those")."
            return mine == 0 ? there : there + " The \(mine) note\(mine == 1 ? "" : "s") in \(describe(old)) will stay where \(mine == 1 ? "it is" : "they are")."
        }
    }

    /// Moves everything in `old` into `new`. Nothing is moved if a name is already taken there, and anything moved
    /// is put back if one item can't be.
    static func move(from old: URL, to new: URL) throws {
        if same(old, new) { return }
        guard !inside(new, old), !inside(old, new) else { throw MemoError("The notes can't be moved into a folder inside themselves, or the folder they are in.") }
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        let ignored: Set<String> = [".DS_Store", ".localized"]
        let items = try files.contentsOfDirectory(at: old, includingPropertiesForKeys: nil).filter { !ignored.contains($0.lastPathComponent) }
        let taken = items.filter { files.fileExists(atPath: new.appendingPathComponent($0.lastPathComponent).path) }.map(\.lastPathComponent)
        guard taken.isEmpty else {
            throw MemoError("\(describe(new)) already has \(taken.prefix(3).map { "“\($0)”" }.joined(separator: ", "))\(taken.count > 3 ? " and more" : ""). Nothing was moved.")
        }
        var moved: [(URL, URL)] = []
        do {
            for item in items {
                let target = new.appendingPathComponent(item.lastPathComponent)
                try files.moveItem(at: item, to: target)
                moved.append((item, target))
            }
        } catch {
            for (from, to) in moved.reversed() { try? files.moveItem(at: to, to: from) }
            throw MemoError("The notes couldn't be moved, so they stay in \(describe(old)). \(error.localizedDescription)")
        }
        // The old folder goes if nothing is left in it.
        if let left = try? files.contentsOfDirectory(atPath: old.path), left.allSatisfy(ignored.contains) { try? files.removeItem(at: old) }
    }

    /// A folder Memo hasn't used gets the current settings, so it looks and works as before.
    static func keepSettings(_ settings: Settings, in folder: URL) throws {
        let file = folder.appendingPathComponent(".memo/settings.json")
        guard !files.fileExists(atPath: file.path) else { return }
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: file, options: .atomic)
    }

    /// Asks for a folder. nil if the person cancelled.
    static func choose(starting: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Keep Notes Here"
        panel.message = "Choose the folder for your notes. Memo moves them there, unless it already has notes."
        panel.directoryURL = starting
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: the setup window

/// A short setup on the first launch: where notes are kept, how Memo looks, how it helps with writing, and which
/// languages can run. Everything in it is also in Settings.
final class SetupWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    let model: SetupModel
    var closed: (() -> Void)?
    private unowned let app: AppDelegate

    init(app: AppDelegate, firstTime: Bool) {
        self.app = app
        model = SetupModel(app: app, firstTime: firstTime)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Set Up Memo"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        super.init()
        window.delegate = self
        window.contentView = NSHostingView(rootView: SetupView(model: model))
        model.finish = { [weak self] in self?.window.close() }
        app.workspaceChanged = { [weak model] in model?.objectWillChange.send() }
    }

    func show(over parent: NSWindow) {
        let p = parent.frame, size = window.frame.size
        window.setFrameOrigin(NSPoint(x: p.midX - size.width / 2, y: p.midY - size.height / 2 + 30))
        #if MEMO_TESTS
        window.orderFrontRegardless() // off screen with its parent, and never the key window
        #else
        window.makeKeyAndOrderFront(nil)
        #endif
    }
    func windowWillClose(_ notification: Notification) {
        app.workspaceChanged = nil
        closed?()
    }
}

final class SetupModel: ObservableObject {
    enum Place: Equatable { case mac, iCloud, other(URL) }
    static let pages = ["Welcome", "Look", "Writing", "Code", "Claude"]

    unowned let app: AppDelegate
    let firstTime: Bool
    @Published var page = 0
    @Published var place: Place
    @Published var working = false
    @Published var problem: String?
    @Published var addWelcome = true
    var finish: (() -> Void)?
    /// How a missing language is installed. Replaced in the tests.
    var install: (Toolchain.Language) -> Void = SetupModel.installLanguage

    init(app: AppDelegate, firstTime: Bool) {
        self.app = app
        self.firstTime = firstTime
        let root = app.workspace.library.root
        place = NotesFolder.same(root, Library.standardRoot) ? .mac : NotesFolder.iCloudRoot.map { NotesFolder.same(root, $0) } == true ? .iCloud : .other(root)
    }

    var workspace: Workspace { app.workspace }
    var settings: SettingsStore { app.workspace.settings }
    var root: URL { app.workspace.library.root }
    var target: URL {
        switch place {
        case .mac: Library.standardRoot
        case .iCloud: NotesFolder.iCloudRoot ?? Library.standardRoot
        case .other(let url): url
        }
    }
    var plan: NotesFolder.Plan { NotesFolder.plan(from: root, to: target) }

    func back() { problem = nil; page = max(0, page - 1) }
    func next() {
        problem = nil
        if page == 0, plan != .same {
            working = true
            app.useFolder(target) { [weak self] error in
                guard let self else { return }
                working = false
                if let error { problem = error.localizedDescription } else { page = 1 }
            }
        } else if page == Self.pages.count - 1 { done() } else { page += 1 }
    }
    func done() {
        NotesFolder.setUp = true
        if firstTime, addWelcome { workspace.openWelcome() }
        finish?()
    }

    /// Opens where a language can be downloaded; Apple's command line tools (C++) install by themselves.
    static func installLanguage(_ language: Toolchain.Language) {
        if language.id == "cpp" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
            process.arguments = ["--install"]
            try? process.run()
        } else if let page = Toolchain.downloadPage[language.id] {
            NSWorkspace.shared.open(page)
        }
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    var body: some View { SetupPages(model: model, settings: model.settings) }
}

private struct SetupPages: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var settings: SettingsStore

    var body: some View {
        let theme = settings.theme
        VStack(spacing: 0) {
            Group {
                switch model.page {
                case 0: welcome(theme)
                case 1: look(theme)
                case 2: writing(theme)
                case 3: SetupCode(model: model, settings: settings, theme: theme)
                default: claude(theme)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 36).padding(.top, 40)
            if let problem = model.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Color(hex: "#C2353B")).padding(.horizontal, 36).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(SetupModel.pages.indices, id: \.self) { i in
                        Circle().fill(i == model.page ? theme.accent : theme.line).frame(width: 7, height: 7)
                    }
                }.accessibilityLabel("Step \(model.page + 1) of \(SetupModel.pages.count)")
                Spacer()
                if model.page > 0 { Button("Back") { model.back() }.disabled(model.working) }
                Button(model.page == SetupModel.pages.count - 1 ? "Start Writing" : model.page == 0 && model.plan != .same ? (model.plan == .move ? "Move and Continue" : "Use This Folder") : "Continue") { model.next() }
                    .buttonStyle(AccentButton(theme: theme)).keyboardShortcut(.defaultAction).disabled(model.working)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
        }
        .frame(width: 600, height: 500)
        .background(theme.page).foregroundStyle(theme.text).tint(theme.accent)
        .preferredColorScheme(theme.dark ? .dark : .light)
    }

    private func heading(_ title: String, _ detail: String, _ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 18)
    }

    // MARK: pages

    private func welcome(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.firstTime ? "Welcome to Memo" : "Set Up Memo").font(.system(size: 22, weight: .semibold))
                    Text("Notes that format as you type, with code, graphs and diagrams inside them.").font(.system(size: 13)).foregroundStyle(theme.muted)
                }
            }.padding(.bottom, 16)
            Text("Where should your notes be kept?").font(.system(size: 14, weight: .semibold))
            choice(.mac, "On this Mac", NotesFolder.describe(Library.standardRoot), theme)
            if let drive = NotesFolder.iCloudRoot {
                choice(.iCloud, "In iCloud Drive", "\(NotesFolder.describe(drive)), so your other Macs, iPhone and iPad have them too", theme)
            } else {
                choice(.iCloud, "In iCloud Drive", "Turn on iCloud Drive in System Settings → Apple Account → iCloud to use this", theme, disabled: true)
            }
            choice(other, "Somewhere else", { if case .other(let url) = model.place { return NotesFolder.describe(url) }; return "Choose a folder…" }(), theme) {
                if let url = NotesFolder.choose(starting: model.target.deletingLastPathComponent()) { model.place = .other(url) }
            }
            Text(model.plan == .same ? "Notes are ordinary .md files, so other apps can open them too. You can change this later in Settings → Storage."
                 : NotesFolder.explain(model.plan, from: model.root, to: model.target) + " You can change this later in Settings → Storage.")
                .font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }
    private var other: SetupModel.Place { if case .other = model.place { return model.place }; return .other(URL(fileURLWithPath: "/")) }

    private func choice(_ place: SetupModel.Place, _ title: String, _ detail: String, _ theme: Theme, disabled: Bool = false, pick: (() -> Void)? = nil) -> some View {
        let on: Bool = { if case .other = place, case .other = model.place { return true }; return model.place == place }()
        return Button { if let pick { pick() } else { model.place = place } } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 15)).foregroundStyle(on ? theme.accent : theme.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 12)).foregroundStyle(theme.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(on ? theme.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(disabled || model.working).opacity(disabled ? 0.5 : 1)
    }

    private func look(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("How Memo looks", "The window behind this one changes as you choose.", theme)
            row("Mode") {
                Picker("", selection: $settings.value.appearance) {
                    Text("Match this Mac").tag(Appearance.system); Text("Light").tag(Appearance.light); Text("Dark").tag(Appearance.dark)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            row("Accent color") {
                HStack(spacing: 9) {
                    ForEach(Settings.accents, id: \.hex) { choice in
                        Button { settings.value.accent = choice.hex } label: {
                            Circle().fill(Color(hex: choice.hex)).frame(width: 21, height: 21)
                                .overlay(Circle().strokeBorder(theme.text.opacity(settings.value.accent == choice.hex ? 0.85 : 0), lineWidth: 2))
                        }.buttonStyle(.plain).help(choice.name).accessibilityLabel(choice.name)
                    }
                }
            }
            row("Text size") {
                HStack { Slider(value: $settings.value.fontSize, in: 11...32, step: 1).frame(width: 190); Text("\(Int(settings.value.fontSize))").monospacedDigit().frame(width: 24, alignment: .trailing) }
            }
        }
    }

    private func writing(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            heading("Help while writing", "Any of these can be changed later in Settings. When Memo changes what you typed, ⌘Z right after brings it back.", theme)
            toggle("Turn arrows and symbols into one character", "--> becomes →, != becomes ≠, (c) becomes ©", \.replaceText, theme)
            toggle("Close brackets and quotes", "Typing ( adds the ), and the same for [ { \" and others", \.closePairs, theme)
            toggle("Check spelling", "Underlines misspelled words, except in code and equations", \.checkSpelling, theme)
            toggle("Turn typed math into equations", "3^5 and x_1 = 2 become equations when you type a space after them", \.autoMath, theme)
        }
    }

    private func claude(_ theme: Theme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Claude (optional)", "Let the Claude Mac app read your notes when you ask it about a course or project, so its answers can use them. It can't change your notes. Memo works the same without it, and this can be set up later in Settings → Claude.", theme)
            ClaudeSettings(library: model.workspace.library, theme: theme, compact: true).environmentObject(model.workspace)
            if model.firstTime {
                Toggle("Add a Welcome note with things to try", isOn: $model.addWelcome).toggleStyle(.checkbox).font(.system(size: 13)).padding(.top, 12)
            }
        }
    }

    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack { Text(label).font(.system(size: 13)).frame(width: 110, alignment: .leading); content(); Spacer(minLength: 0) }
    }
    private func toggle(_ title: String, _ example: String, _ path: WritableKeyPath<Settings, Bool>, _ theme: Theme) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(example).font(.system(size: 12)).foregroundStyle(theme.muted)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { settings.value[keyPath: path] }, set: { settings.value[keyPath: path] = $0 })).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }
}

/// Which languages can run on this Mac, and where to get the others.
private struct SetupCode: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var settings: SettingsStore
    var theme: Theme
    @State private var found: [String: String?] = [:]
    @State private var round = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Running code").font(.system(size: 22, weight: .semibold))
                Text("Code blocks run with the programs on this Mac. You only need the languages you'll use, and can add one any time.").font(.system(size: 13)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }.padding(.bottom, 8)
            ForEach(Toolchain.languages.filter { $0.id != "terminal" }, id: \.id) { language in
                HStack(spacing: 10) {
                    let state = found[language.id]
                    Image(systemName: state == nil ? "circle.dotted" : state! == nil ? "xmark.circle" : "checkmark.circle.fill")
                        .foregroundStyle(state == nil ? theme.muted : state! == nil ? theme.muted : Color(hex: "#4CA866")).font(.system(size: 15))
                    Text(language.label).font(.system(size: 13, weight: .medium)).frame(width: 90, alignment: .leading)
                    Text(state == nil ? "Looking…" : state!.map(Self.short) ?? "Not found").font(.system(size: 12)).foregroundStyle(theme.muted).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    if let state, state == nil {
                        Button(language.id == "cpp" ? "Install…" : "Get \(language.label)…") { model.install(language) }.controlSize(.small)
                    }
                }.frame(height: 24)
            }
            HStack {
                Button("Check Again") { round += 1 }.controlSize(.small)
                Spacer()
            }.padding(.top, 2)
        }
        .task(id: round) {
            found = [:]
            let chosen = settings.value.programs
            for language in Toolchain.languages where language.id != "terminal" {
                let id = language.id, pick = chosen[id]
                let path = await Task.detached { Toolchain.shared.find(id, chosen: pick) }.value
                found[id] = .some(path)
            }
        }
    }
    static func short(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
