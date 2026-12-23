import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Getting images from websites, to keep a copy in imgs. Only ever for an image the person added or asked for: the site
/// learns who gets it and when. The page's side is web/src/webimages.js.
enum WebImage {
    struct Picture { var data: Data, type: String }
    static let largest = 50_000_000

    /// The address to use: https, also where http is written, since macOS lets apps load nothing else.
    static func address(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()), parts.host?.isEmpty == false else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Sends nothing along that says who asks: no cookies, no sign-ins, and not where the image is shown.
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 120
        return URLSession(configuration: c)
    }()

    static func fetch(_ url: URL) async throws -> Picture {
        let site = url.host() ?? "The site"
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(from: url) } catch { throw MemoError("The image couldn't be fetched from \(site). \(error.localizedDescription)") }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else { throw MemoError([404, 410].contains(status) ? "\(site) doesn't have this image any more." : "\(site) didn't give the image (error \(status)).") }
        let tooLarge = MemoError("The image on \(site) is larger than \(largest / 1_000_000) MB.")
        guard response.expectedContentLength <= largest else { throw tooLarge }
        var data = Data()
        do { for try await byte in bytes { data.append(byte); if data.count > largest { throw tooLarge } } }
        catch let error as MemoError { throw error }
        catch { throw MemoError("The image couldn't be fetched from \(site). \(error.localizedDescription)") }
        guard let type = type(of: data) else { throw MemoError("What \(site) sent isn't an image.") }
        return Picture(data: data, type: type)
    }

    /// The file type an image is, by what is in it and not by what the site says. nil if it isn't one Memo can show.
    static func type(of data: Data) -> String? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
           let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0)?.preferredFilenameExtension }) {
            return type == "jpeg" ? "jpg" : Library.imageTypes.contains(type) ? type : nil
        }
        // An SVG is text: it may start with a comment or the like, but not as an HTML page does.
        let start = String(decoding: data.prefix(2000), as: UTF8.self).lowercased()
        return start.contains("<svg") && !start.contains("<html") && !start.contains("<!doctype html") ? "svg" : nil
    }
    static func same(_ a: String, _ b: String) -> Bool { let plain = { (t: String) in ["jpeg": "jpg", "tiff": "tif", "heif": "heic"][t.lowercased()] ?? t.lowercased() }; return plain(a) == plain(b) }
}

extension EditorController {
    /// Whether this note is still open, after waiting for a site.
    private func isOpen(in workspace: Workspace) -> Bool { workspace.editors.values.contains { $0 === self } }

    /// Keeps a copy of an image in imgs and has the note show that.
    func saveImage(from text: String) {
        guard let url = WebImage.address(text) else { return call("memo.imageSaved(answer)", ["answer": ["url": text, "problem": "This isn't the address of an image."]]) }
        Task { @MainActor [weak self, weak workspace = workspace] in
            guard let fetch = workspace?.fetchImage else { return }
            do {
                let picture = try await fetch(url)
                guard let self, let workspace, isOpen(in: workspace) else { return }
                let file = try workspace.library.fileImage(picture.data, type: picture.type, note: path)
                call("memo.imageSaved(answer)", ["answer": ["url": text, "address": workspace.library.address(file), "source": url.absoluteString]]) { placed in
                    if placed as? Bool == false { try? FileManager.default.removeItem(at: file) } // it was deleted from the note meanwhile
                }
            } catch {
                guard let self, let workspace, isOpen(in: workspace) else { return }
                call("memo.imageSaved(answer)", ["answer": ["url": text, "problem": error.localizedDescription]])
            }
        }
    }

    /// Gets an image from its site again and puts it in the place of the copy, in every note that shows it.
    func refreshImage(_ src: String, from text: String) {
        let done = { [weak self] (address: String?) -> Void in
            self?.call("memo.imageRefreshed(answer)", ["answer": ["src": src, "url": text].merging(address.map { ["address": $0] } ?? [:]) { a, _ in a }])
        }
        guard let url = WebImage.address(text) else { return done(nil) }
        let site = url.host() ?? ""
        Task { @MainActor [weak self, weak workspace = workspace] in
            guard let fetch = workspace?.fetchImage else { return }
            do {
                let picture = try await fetch(url)
                guard let self, let workspace, isOpen(in: workspace) else { return }
                let library = workspace.library, index = library.fileIndex, folder = Ref.note(path).parent
                let found = (src.removingPercentEncoding.flatMap { index.find($0, from: folder) } ?? index.find(src, from: folder)).map { library.root.appendingPathComponent($0) }
                // Another type of image needs another name, and a copy that is gone a new file.
                guard let file = found, WebImage.same(file.pathExtension, picture.type), let old = try? Data(contentsOf: file) else {
                    return done(library.address(try library.fileImage(picture.data, type: picture.type, note: path)))
                }
                done(nil)
                if old == picture.data { return workspace.notify("The image on \(site) hasn't changed.") }
                try picture.data.write(to: file, options: .atomic)
                workspace.imageChanged(file)
                workspace.notify("The image from \(site) was refreshed.", action: ("Undo", { [weak workspace] in
                    do { try old.write(to: file, options: .atomic); workspace?.imageChanged(file) } catch { workspace?.show(error) }
                }))
            } catch {
                done(nil)
                workspace?.notify(error.localizedDescription + " The copy stays as it was.")
            }
        }
    }
}

extension Workspace {
    /// Has every open note show a file in imgs as it is now.
    func imageChanged(_ file: URL) { editors.values.forEach { $0.call("memo.imageChanged(name)", ["name": file.lastPathComponent]) } }
}
