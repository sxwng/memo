import AppKit
import SwiftUI

/// A short setup on the first launch: where notes are kept, how Memo and its sidebar look, how it helps with writing, and which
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

    /// Opens where a language can be downloaded; Apple's command line tools (C++ and Swift) install by themselves.
    static func installLanguage(_ language: Toolchain.Language) {
        if language.isApples {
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
                Text(problem).font(.system(size: 12)).foregroundStyle(theme.error).padding(.horizontal, 36).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(SetupModel.pages.indices, id: \.self) { i in
                        Circle().fill(i == model.page ? theme.accent : theme.line).frame(width: 7, height: 7)
                    }
                }.accessibilityLabel("Step \(model.page + 1) of \(SetupModel.pages.count)")
                Spacer()
                if model.page > 0 { Button { model.back() } label: { SetupButtonLabel("Back") }.buttonStyle(OutlineButton(theme: theme)).disabled(model.working) }
                Button { model.next() } label: {
                    SetupButtonLabel(model.page == SetupModel.pages.count - 1 ? "Start Writing" : model.page == 0 && model.plan != .same ? (model.plan == .move ? "Move and Continue" : "Use This Folder") : "Continue")
                }.buttonStyle(AccentButton(theme: theme)).keyboardShortcut(.defaultAction).disabled(model.working)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .ruled(.top, theme)
        }
        .frame(width: 600, height: 500)
        .background(theme.page).foregroundStyle(theme.text).tint(theme.accent)
        .preferredColorScheme(theme.dark ? .dark : .light)
    }

    private func heading(_ title: String, _ detail: String, _ theme: Theme) -> some View {
        SetupHeading(title: title, detail: detail, theme: theme).padding(.bottom, 18)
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
                .note(theme).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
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
                    Text(detail).note(theme).lineLimit(2)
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
            row("Accent color") { AccentSlider(label: "Accent color", theme: theme, hex: $settings.value.accent).frame(width: 260) }
            row("Text size") { TextSizeSlider(size: $settings.value.fontSize) }
            Divider()
            Text("Sidebar").font(.system(size: 14, weight: .semibold))
            SetupSidebar(theme: theme).environmentObject(model.workspace)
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
        SetupToggle(title: title, example: example, isOn: $settings.value[dynamicMember: path], theme: theme)
    }
}

/// The parts of the sidebar that can be left out.
private struct SetupSidebar: View {
    @EnvironmentObject var workspace: Workspace
    var theme: Theme
    var body: some View { ForEach(SidebarPart.allCases, id: \.self) { SetupToggle(title: $0.rawValue, example: $0.about, isOn: workspace.shows($0), theme: theme) } }
}

private struct SetupToggle: View {
    var title: String, example: String
    @Binding var isOn: Bool
    var theme: Theme
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(example).note(theme)
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }
}

/// The words on Back and Continue: equally wide on every page, so only color tells the two apart. The longer words
/// on the first page, where there is no Back, may take more room.
struct SetupButtonLabel: View {
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).lineLimit(1).frame(minWidth: 90) }
}

private struct SetupHeading: View {
    var title: String, detail: String, theme: Theme
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 22, weight: .semibold))
            Text(detail).font(.system(size: 13)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Which languages can run on this Mac, and where to get the others.
private struct SetupCode: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var settings: SettingsStore
    var theme: Theme
    /// Where each language is, or nil if it is missing. One that hasn't been looked for yet has no entry.
    @State private var found: [String: String?] = [:]
    @State private var round = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupHeading(title: "Running code", detail: "Code blocks run with the programs on this Mac. You only need the languages you'll use, and can add one any time. A block can do anything you can do on this Mac, so only run code you trust.", theme: theme).padding(.bottom, 8)
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }
            }
            HStack {
                Button("Check Again") { round += 1 }.controlSize(.small)
                Spacer()
            }.padding(.top, 2)
        }
        .task(id: round) {
            found = [:]
            let chosen = settings.mac.programs
            // All at once, so the rows take their places only once.
            found = await Task.detached {
                Dictionary(uniqueKeysWithValues: Toolchain.installable.map { ($0.id, Toolchain.shared.find($0.id, chosen: chosen[$0.id])) })
            }.value
            settings.lookForLanguages()
        }
    }

    /// The languages that were found, then the others.
    private var list: some View {
        let missing = Toolchain.installable.filter { found[$0.id] == .some(nil) }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Toolchain.installable.filter { found[$0.id] != .some(nil) }, id: \.id, content: row)
            if !missing.isEmpty {
                Text("Not installed").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.muted).padding(.top, 4)
                ForEach(missing, id: \.id, content: row)
            }
        }
    }
    private func row(_ language: Toolchain.Language) -> some View {
        HStack(spacing: 10) {
            let looked = found.keys.contains(language.id), place = found[language.id] ?? nil
            Image(systemName: !looked ? "circle.dotted" : place == nil ? "xmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(place == nil ? theme.muted : theme.good).font(.system(size: 15))
            Text(language.row).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(width: 156, alignment: .leading)
            Text(!looked ? "Looking…" : place.map(Self.short) ?? "").note(theme).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if looked, place == nil {
                Button(language.isApples ? "Install…" : "Get \(language.label)…") { model.install(language) }.controlSize(.small)
            }
        }.frame(height: 24)
    }
    static func short(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
