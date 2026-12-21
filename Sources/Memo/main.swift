import AppKit
import SwiftUI

/// Builds the menu bar from `Command`, with the shortcuts chosen in Settings.
enum MainMenu {
    /// Shortcuts that belong to the standard menu items and can't be given to a command.
    static let reserved = Set<Hotkey>([Hotkey("q"), Hotkey("h"), Hotkey("h", [.command, .option]), Hotkey("m"), Hotkey("c"), Hotkey("v"), Hotkey("x"), Hotkey("a"), Hotkey("z"),
        Hotkey("z", [.command, .shift]), Hotkey("f", [.command, .control])] + (1...9).map { Hotkey("\($0)") })

    static func build(_ settings: SettingsStore, target: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            bar.addItem(holder)
            if title == "Window" { NSApp.windowsMenu = menu }
            if title == "Help" { NSApp.helpMenu = menu }
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, to receiver: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            item.target = receiver
            return item
        }
        func command(_ command: Command) -> NSMenuItem {
            let key = settings.hotkey(command)
            let made = item(command.title, #selector(AppDelegate.runCommand(_:)), key.key, key.flags, to: target)
            made.representedObject = command.rawValue
            return made
        }
        let line = { NSMenuItem.separator() }
        menu("Memo", [item("About Memo", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), line(), command(.settings), line(),
                      item("Hide Memo", #selector(NSApplication.hide(_:)), "h"), item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
                      item("Show All", #selector(NSApplication.unhideAllApplications(_:))), line(), item("Quit Memo", #selector(NSApplication.terminate(_:)), "q")])
        menu("File", [command(.newNote), command(.newFolder), line(), command(.closeTab), line(), command(.saveVersion), command(.history), line(), command(.exportPDF)])
        menu("Edit", [item("Undo", #selector(AppDelegate.undoTyping(_:)), "z", to: target), item("Redo", #selector(AppDelegate.redoTyping(_:)), "z", [.command, .shift], to: target), line(),
                      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
                      item("Select All", #selector(AppDelegate.selectEverything(_:)), "a", to: target), line(), command(.find), command(.search)])
        let groups: [[Command]] = [[.bold, .italic, .underline, .highlight, .strike, .code, .link], [.body, .heading1, .heading2, .heading3], [.bullets, .numbers, .checkbox, .quote], [.table, .math, .codeBlock, .terminal, .graph, .diagram]]
        menu("Format", Array(groups.map { $0.map(command) + [line()] }.joined().dropLast()))
        menu("Code", [command(.runBlock), command(.runAll), line(), command(.stop), command(.restart)])
        menu("View", [command(.toggleSidebar), line(), command(.fold), command(.foldAll), line(), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
        let numbers = (1...9).map { n in
            let made = item(n == 9 ? "Last Tab" : "Tab \(n)", #selector(AppDelegate.selectTab(_:)), "\(n)", to: target)
            made.tag = n
            return made
        }
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:))), line(), command(.nextTab), command(.previousTab), line()] + numbers)
        menu("Help", [item("Welcome Note", #selector(AppDelegate.openWelcome(_:)), to: target), item("Set Up Memo…", #selector(AppDelegate.openSetup(_:)), to: target)])
        return bar
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSWindowDelegate {
    private(set) var workspace: Workspace!
    private(set) var window: NSWindow!
    private var appearanceWatch: NSKeyValueObservation?
    /// The shortcuts in the current menu bar; nil until Memo has built one (macOS starts with an empty one).
    private var shownKeys: [String: Hotkey]?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Toolchain.shared.prepare()
        // WebKit marks misspelled words only if this is on; Settings → Editor then decides for each page.
        UserDefaults.standard.set(true, forKey: "WebContinuousSpellCheckingEnabled")
        appearanceWatch = NSApp.observe(\.effectiveAppearance) { [weak self] app, _ in
            DispatchQueue.main.async { if self?.workspace?.settings.value.appearance == .system { self?.workspace.settings.noteSystemAppearance(app.effectiveAppearance) } }
        }
        #if MEMO_TESTS
        TestRun.start(self)
        #else
        let root = NotesFolder.current
        // A folder Memo has used has its hidden .memo folder; one without it means Memo is new here.
        let firstTime = !NotesFolder.setUp && !FileManager.default.fileExists(atPath: root.appendingPathComponent(".memo").path)
        open(root, in: NSWindow.self)
        window.center()
        window.setFrameAutosaveName("Memo")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if firstTime { showSetup(firstTime: true) } else { NotesFolder.setUp = true }
        #endif
    }

    /// Sets up the window on a Memos folder.
    func open(_ root: URL, in kind: NSWindow.Type) {
        window = kind.init(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Memo"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 620, height: 400)
        window.tabbingMode = .disallowed
        window.delegate = self
        attach(root)
    }

    /// Shows the notes in `root` in the window, with the settings kept there.
    private func attach(_ root: URL) {
        let library = Library(root: root)
        ClaudeLink.shared.useNotes(root)
        let settings = SettingsStore(file: library.dataFolder.appendingPathComponent("settings.json"))
        settings.noteSystemAppearance(NSApp.effectiveAppearance)
        workspace = Workspace(library: library, settings: settings, resources: Bundle.main.resourceURL!)
        settings.changed = { [weak self] in self?.settingsChanged() }
        window.contentView = NSHostingView(rootView: RootView(library: library).environmentObject(workspace).environmentObject(settings))
        workspace.window = window
        shownKeys = nil
        settingsChanged()
        workspaceChanged?()
    }
    /// Called when the window shows another folder's notes, so the setup window can follow.
    var workspaceChanged: (() -> Void)?

    /// Keeps the notes in another folder from now on: moves them there, or opens the notes already there (see
    /// NotesFolder.plan). Everything open is saved and closed first; the settings go along with the notes.
    func useFolder(_ target: URL, done: @escaping (Error?) -> Void) {
        let old = workspace.library.root, target = target.standardizedFileURL
        let plan = NotesFolder.plan(from: old, to: target)
        if case .same = plan { return done(nil) }
        workspace.showSettings = false
        workspace.closeHistory()
        workspace.flushAll { [self] in
            workspace.remember()
            let settings = workspace.settings.value
            workspace.editors.values.forEach { $0.close() }
            do {
                if case .move = plan { try NotesFolder.move(from: old, to: target) }
                else { try NotesFolder.keepSettings(settings, in: target) }
            } catch {
                let before = workspace!
                attach(old) // as it was
                workspace.carryOver(from: before)
                return done(error)
            }
            NotesFolder.current = target
            let before = workspace!
            attach(target)
            workspace.carryOver(from: before)
            done(nil)
        }
    }

    /// The setup window: on the first launch, and from Help → Set Up Memo.
    private var setup: SetupWindow?
    func showSetup(firstTime: Bool = false) {
        if let setup { setup.window.makeKeyAndOrderFront(nil); return }
        let made = SetupWindow(app: self, firstTime: firstTime)
        made.closed = { [weak self] in self?.setup = nil; NotesFolder.setUp = true }
        setup = made
        made.show(over: window)
    }
    var setupWindow: SetupWindow? { setup }
    @objc func openSetup(_ sender: Any?) { showSetup() }
    @objc func openWelcome(_ sender: Any?) { workspace.openWelcome() }

    private func settingsChanged() {
        let settings = workspace.settings
        NSApp.appearance = switch settings.value.appearance { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
        if settings.value.appearance == .system { settings.noteSystemAppearance(NSApp.effectiveAppearance) }
        window.backgroundColor = NSColor(settings.theme.page)
        if shownKeys != settings.value.hotkeys {
            shownKeys = settings.value.hotkeys
            NSApp.mainMenu = MainMenu.build(settings, target: self)
        }
        workspace.settingsChanged()
    }

    // The window closes with the app's work kept; clicking the Dock icon brings it back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { window.makeKeyAndOrderFront(nil); return true }
    /// This Mac's text replacements may have been changed in System Settings.
    func applicationDidBecomeActive(_ notification: Notification) { workspace?.editors.values.forEach { $0.sendSettings() } }
    func applicationDidResignActive(_ notification: Notification) { workspace?.flushAll {} }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var answered = false
        let quit = { [self] in
            guard !answered else { return }
            answered = true
            workspace.remember()
            workspace.editors.values.forEach { $0.close() }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        workspace.flushAll(quit)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: quit) // a page that no longer answers can't block quitting
        return .terminateLater
    }

    // MARK: menu actions

    @objc func runCommand(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let command = Command(rawValue: name) else { return }
        workspace.perform(command)
    }
    @objc func selectTab(_ sender: NSMenuItem) { workspace.selectTab(sender.tag) }
    /// Undo, Redo and Select All go to the note's editor, or to a text field when one is being typed in.
    private func edit(_ command: String, _ standard: Selector) {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(standard, to: nil, from: nil) }
        else if let page = workspace.history?.web { if command == "selectAll" { page.selectAll(nil) } } // the note behind it stays as it is
        else { workspace.active?.perform(command) }
    }
    @objc func undoTyping(_ sender: Any?) { edit("undo", Selector(("undo:"))) }
    @objc func redoTyping(_ sender: Any?) { edit("redo", Selector(("redo:"))) }
    @objc func selectEverything(_ sender: Any?) { edit("selectAll", #selector(NSText.selectAll(_:))) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let name = item.representedObject as? String, let command = Command(rawValue: name) else {
            return item.action != #selector(selectTab(_:)) || item.tag == 9 || item.tag <= workspace.tabs.count
        }
        if workspace.showSettings { return command == .settings }
        return workspace.canPerform(command)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
#if MEMO_TESTS
app.setActivationPolicy(.accessory) // no Dock icon, and never the front app
#else
app.setActivationPolicy(.regular)
#endif
app.run()
