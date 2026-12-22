import AppKit
import WebKit
import UniformTypeIdentifiers

/// Serves the editor page (memo://app/…) and the files in Memos (memo://files/…), so nothing needs a web server.
final class PageFiles: NSObject, WKURLSchemeHandler {
    private let pages: URL, notes: URL, printing: Bool
    /// Finds the file that an image's link means in a note of some folder.
    private let find: (_ link: String, _ folder: String) -> String?
    private var waiting: Set<ObjectIdentifier> = []
    private let shrinking = OperationQueue()
    /// When printing, pictures come no larger than a page needs.
    init(pages: URL, notes: URL, printing: Bool = false, find: @escaping (_ link: String, _ folder: String) -> String? = { _, _ in nil }) {
        self.find = find
        self.pages = pages.standardizedFileURL; self.notes = notes.standardizedFileURL; self.printing = printing
        shrinking.maxConcurrentOperationCount = 4 // each holds a whole photo in memory
        shrinking.qualityOfService = .userInitiated
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let host = url.host() else { return fail(task) }
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [], text = { (name: String) in asked.first { $0.name == name }?.value }
        let found = host == "files" ? text("link").flatMap { find($0, text("from") ?? "") } : nil
        let base = host == "app" ? pages : notes // or "document": a small picture of a page of a PDF in the notes folder
        let file = base.appendingPathComponent(found ?? url.path(percentEncoded: false)).standardizedFileURL.resolvingSymlinksInPath()
        // Only what is inside the two folders, and never Memo's own hidden data.
        guard file.path.hasPrefix(base.resolvingSymlinksInPath().path + "/"), !file.pathComponents.contains(".memo") else { return fail(task) }
        if host == "app" { return answer(task, url, file, try? Data(contentsOf: file)) }
        // Read in the background: shrinking takes a moment for each photo, and in iCloud Drive a file may still have to download.
        let id = ObjectIdentifier(task), shrink = printing && Library.isImage(file)
        waiting.insert(id)
        if host == "document" {
            let number = { (name: String) in text(name).flatMap(Double.init) ?? 0 }
            shrinking.addOperation {
                let picture = file.isPDF ? PagePictures.shared.picture(of: file, page: Int(number("page")), y: number("y"), width: 600) : nil
                DispatchQueue.main.async { [self] in if waiting.remove(id) != nil { answer(task, url, file, picture, type: "image/png") } }
            }
            return
        }
        shrinking.addOperation {
            let data = try? Data(contentsOf: file), small = shrink ? data.flatMap(PrintPicture.smaller) : nil
            DispatchQueue.main.async { [self] in
                guard waiting.remove(id) != nil else { return } // the page no longer wants it
                answer(task, url, file, small?.data ?? data, type: small?.type)
            }
        }
    }
    private func answer(_ task: WKURLSchemeTask, _ url: URL, _ file: URL, _ data: Data?, type: String? = nil) {
        guard let data else { return fail(task) }
        let type = type ?? UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let headers = ["Content-Type": type.hasPrefix("text/") ? type + "; charset=utf-8" : type, "Content-Length": "\(data.count)", "Cache-Control": "no-cache"]
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { waiting.remove(ObjectIdentifier(task)) }
    private func fail(_ task: WKURLSchemeTask) { task.didFailWithError(URLError(.fileDoesNotExist)) }
}

/// The editor's web view: lets Memo's menu shortcuts through first, and files images that are dropped on it.
final class EditorWebView: WKWebView {
    var dropped: ((NSPasteboard, NSPoint) -> Bool)?
    var accepts: ((NSPasteboard) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts?(sender.draggingPasteboard) == true ? operation(sender) : super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts?(sender.draggingPasteboard) == true ? operation(sender) : super.draggingUpdated(sender)
    }
    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        let allowed = sender.draggingSourceOperationMask
        return allowed.contains(.move) ? .move : allowed.contains(.copy) ? .copy : allowed.contains(.generic) ? .generic : .link
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        accepts?(sender.draggingPasteboard) == true ? true : super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard accepts?(sender.draggingPasteboard) == true else { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        return dropped?(sender.draggingPasteboard, isFlipped ? point : NSPoint(x: point.x, y: bounds.height - point.y)) ?? false
    }
}
