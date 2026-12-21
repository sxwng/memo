import AppKit
import WebKit

/// Lays a note out on pages, in the light theme, and saves it as a PDF.
final class PDFExporter: NSObject, WKNavigationDelegate {
    private let web: WKWebView, window: NSWindow, settings: Settings
    private var loaded: (() -> Void)?
    private var finished: ((Error?) -> Void)?
    private var destination: URL?
    private static var running: Set<PDFExporter> = []

    /// A name in the folder that isn't taken: "Title.pdf", "Title 2.pdf", …
    static func destination(for title: String, in folder: URL) -> URL {
        var url = folder.appendingPathComponent(title + ".pdf"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(title) \(n).pdf"); n += 1 }
        return url
    }

    init(workspace: Workspace) {
        settings = workspace.settings.value
        let edges = settings.pdfMargins.points * 2
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 612 - edges, height: 792 - edges), configuration: EditorController.configuration(workspace, printing: true))
        window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        super.init()
        web.navigationDelegate = self
    }

    func export(title: String, dates: [String], html: String, to url: URL, done: @escaping (Error?) -> Void) {
        Self.running.insert(self)
        destination = url
        finished = done
        loaded = { [weak self] in
            guard let self else { return }
            let paper = Theme(dark: false, accentHex: settings.accent) // PDFs are always light
            web.callAsyncJavaScript("return await show(title, dates, html, style)", arguments: ["title": title, "dates": dates, "html": html, "style": settings.style(paper, printed: true)], in: nil, in: .page) { [weak self] result in
                if case .failure(let error) = result { self?.finish(error) } else { self?.printPages() }
            }
        }
        web.load(URLRequest(url: URL(string: "memo://app/print.html")!))
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?(); loaded = nil }

    private func printPages() {
        guard let destination else { return }
        let info = NSPrintInfo(dictionary: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: destination])
        info.paperSize = NSPrintInfo.shared.paperSize
        let edge = settings.pdfMargins.points
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (edge, edge, edge, edge)
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = web.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.view?.frame = NSRect(origin: .zero, size: info.paperSize)
        operation.runModal(for: window, delegate: self, didRun: #selector(didPrint(_:success:context:)), contextInfo: nil)
    }
    @objc private func didPrint(_ operation: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) {
        // A web page prints on a thread of its own, and this is called from there.
        DispatchQueue.main.async { self.finish(success ? nil : MemoError("macOS couldn't create the PDF.")) }
    }
    private func finish(_ error: Error?) {
        finished?(error)
        finished = nil
        window.close()
        Self.running.remove(self)
    }
}
