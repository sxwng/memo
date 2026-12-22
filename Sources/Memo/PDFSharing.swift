import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A note's PDF on its way to a file or another app. It is made while the person chooses where it goes, in a folder of
/// its own, so that it already has the note's name.
final class PDFExport {
    let title: String, tab: UUID, file: URL
    private(set) var result: Result<URL, Error>?
    private var waiting: ((Result<URL, Error>) -> Void)?
    private var dropped = false
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Memo PDFs", isDirectory: true)

    init(title: String, tab: UUID) throws {
        self.title = title
        self.tab = tab
        let own = Self.folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        file = own.appendingPathComponent(title + ".pdf")
        Self.cleanUp()
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    }
    func finish(_ error: Error?) {
        guard !dropped else { return remove() }
        if error == nil { Self.showEnding(of: file) }
        let result: Result<URL, Error> = error.map { .failure($0) } ?? .success(file)
        self.result = result
        waiting?(result)
        waiting = nil
    }
    func whenReady(_ use: @escaping (Result<URL, Error>) -> Void) {
        if let result { use(result) } else { waiting = use }
    }
    /// It isn't needed any more.
    func drop() {
        dropped = true
        if result != nil { remove() }
    }
    private func remove() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    /// An app that was given a PDF may read it much later, for example when a message is sent, so those stay for a day.
    static func cleanUp(olderThan age: TimeInterval = 86400) {
        let old = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for own in old {
            guard let made = try? own.resourceValues(forKeys: [.creationDateKey]).creationDate, Date().timeIntervalSince(made) > age else { continue }
            try? FileManager.default.removeItem(at: own)
        }
    }

    /// The Mac can keep a file's ending from showing in Finder and elsewhere. A PDF's always shows.
    static func showEnding(of file: URL) {
        var file = file, values = URLResourceValues()
        values.hasHiddenExtension = false
        try? file.setResourceValues(values)
    }

    /// Marks a PDF as made from a note here. Saved in a notes folder, it would match its own note best of all, so the
    /// document viewer doesn't link to it.
    static func mark(_ file: URL) { _ = file.withUnsafeFileSystemRepresentation { setxattr($0, attribute, "1", 1, 0, 0) } }
    static func isExport(_ file: URL) -> Bool { file.withUnsafeFileSystemRepresentation { getxattr($0, attribute, nil, 0, 0, 0) } > 0 }
    private static let attribute = "io.github.sxwng.memo.export"

    /// The Mac's dialog for where a file goes and what it is called.
    static func ask(name: String, folder: URL, window: NSWindow?, done: @escaping (URL?) -> Void) {
        let panel = panel(name: name, folder: folder)
        let answer = { (response: NSApplication.ModalResponse) in done(response == .OK ? panel.url : nil) }
        if let window, window.isVisible, window.attachedSheet == nil { panel.beginSheetModal(for: window, completionHandler: answer) } else { panel.begin(completionHandler: answer) }
    }
    static func panel(name: String, folder: URL) -> NSSavePanel {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = name
        panel.directoryURL = folder
        return panel
    }
}

/// The Mac's share menu, for a file.
final class ShareMenu: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private let window: NSWindow?, done: (_ shared: Bool, _ error: Error?) -> Void
    private static var current: ShareMenu? // the menu and the app chosen in it don't keep it

    static func show(_ file: URL, under view: NSView, done: @escaping (_ shared: Bool, _ error: Error?) -> Void) {
        let menu = ShareMenu(window: view.window, done: done)
        current = menu
        let picker = NSSharingServicePicker(items: [file])
        picker.delegate = menu
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }
    private init(window: NSWindow?, done: @escaping (Bool, Error?) -> Void) { self.window = window; self.done = done }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { done(false, nil) }
    }
    func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }
    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { done(true, nil) }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        done(false, (error as? CocoaError)?.code == .userCancelled ? nil : error)
    }
    func sharingService(_ service: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? { window }
}

/// Asks what to do with a note's PDF.
struct ExportOptions: View {
    @EnvironmentObject var workspace: Workspace
    var title: String
    var theme: Theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Export “\(title)” as PDF").font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 8).padding(.bottom, 4)
            Choice(title: "Save to Files…", symbol: "folder", theme: theme) { workspace.savePDF() }.keyboardShortcut(.defaultAction)
            Choice(title: "Share…", symbol: "square.and.arrow.up", theme: theme) { workspace.sharePDF() }
        }.foregroundStyle(theme.text).padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 8).frame(width: 230)
    }

    private struct Choice: View {
        var title: String, symbol: String, theme: Theme, run: () -> Void
        @State private var hovering = false
        var body: some View {
            Button(action: run) {
                Label(title, systemImage: symbol).labelStyle(ListedLabel()).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(hovering ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }
        }
    }
}

/// Marks where the open note's tab is, for the share menu to open under it.
struct OpenTabPlace: NSViewRepresentable {
    var workspace: Workspace
    var on: Bool
    final class Place: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> Place { Place() }
    func updateNSView(_ view: Place, context: Context) { if on { workspace.openTabPlace = view } }
}
