import AppKit
import PDFKit
import SwiftUI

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
        settings.lookForLanguages()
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
    private(set) var setupWindow: SetupWindow?
    func showSetup(firstTime: Bool = false) {
        if let setupWindow { setupWindow.window.makeKeyAndOrderFront(nil); return }
        let made = SetupWindow(app: self, firstTime: firstTime)
        made.closed = { [weak self] in self?.setupWindow = nil; NotesFolder.setUp = true }
        setupWindow = made
        made.show(over: window)
    }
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
    /// This Mac's text replacements may have been changed in System Settings, or a language installed.
    func applicationDidBecomeActive(_ notification: Notification) {
        workspace?.editors.values.forEach { $0.sendSettings() }
        workspace?.settings.lookForLanguages()
    }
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
    @objc func togglePart(_ sender: NSMenuItem) { if let part = sender.representedObject as? SidebarPart { workspace[keyPath: part.shown].toggle() } }
    @objc func selectTab(_ sender: NSMenuItem) { workspace.selectTab(sender.tag) }
    /// Undo, Redo and Select All go to the note's editor, or to a text field when one is being typed in.
    private func edit(_ command: String, _ standard: Selector) {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(standard, to: nil, from: nil) }
        else if let pages = sequence(first: NSApp.keyWindow?.firstResponder as? NSView, next: { $0?.superview }).first(where: { $0 is PDFView }) as? PDFView { if command == "selectAll" { pages.selectAll(nil) } } // a PDF has nothing to undo
        else if let page = workspace.history?.web { if command == "selectAll" { page.selectAll(nil) } } // the note behind it stays as it is
        else { workspace.active?.perform(command) }
    }
    @objc func undoTyping(_ sender: Any?) { edit("undo", Selector(("undo:"))) }
    @objc func redoTyping(_ sender: Any?) { edit("redo", Selector(("redo:"))) }
    @objc func selectEverything(_ sender: Any?) { edit("selectAll", #selector(NSText.selectAll(_:))) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let part = item.representedObject as? SidebarPart { item.state = workspace[keyPath: part.shown] ? .on : .off; return !workspace.showSettings }
        guard let name = item.representedObject as? String, let command = Command(rawValue: name) else {
            return item.action != #selector(selectTab(_:)) || item.tag == 9 || item.tag <= workspace.tabs.count
        }
        if workspace.showSettings { return command == .settings }
        return workspace.canPerform(command)
    }
}

if CommandLine.arguments.dropFirst().first == SQLSession.argument { SQLSession.run() }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
#if MEMO_TESTS
app.setActivationPolicy(.accessory) // no Dock icon, and never the front app
#else
app.setActivationPolicy(.regular)
#endif
app.run()
