import AppKit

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
        menu("File", [command(.newNote), command(.newFolder), line(), command(.star), command(.closeTab), line(), command(.saveVersion), command(.history), line(), command(.addPDF), command(.exportPDF)])
        menu("Edit", [item("Undo", #selector(AppDelegate.undoTyping(_:)), "z", to: target), item("Redo", #selector(AppDelegate.redoTyping(_:)), "z", [.command, .shift], to: target), line(),
                      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
                      item("Select All", #selector(AppDelegate.selectEverything(_:)), "a", to: target), line(), command(.find), command(.search)])
        let groups: [[Command]] = [[.bold, .italic, .underline, .highlight, .strike, .code, .link], [.body, .heading1, .heading2, .heading3], [.bullets, .numbers, .checkbox, .quote], [.table, .math, .codeBlock, .terminal, .graph, .diagram], [.definition]]
        menu("Format", Array(groups.map { $0.map(command) + [line()] }.joined().dropLast()))
        menu("Code", [command(.runBlock), command(.runAll), line(), command(.stop), command(.restart)])
        let parts = item("Show in Sidebar", #selector(AppDelegate.togglePart(_:))), list = NSMenu(title: parts.title)
        for part in SidebarPart.allCases {
            let made = item(part.rawValue, #selector(AppDelegate.togglePart(_:)), to: target)
            made.representedObject = part
            list.addItem(made)
        }
        parts.submenu = list
        menu("View", [command(.toggleSidebar), parts, command(.outline), command(.definitions), command(.document), command(.archive), line(), command(.fold), command(.foldAll), line(), item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])])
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
