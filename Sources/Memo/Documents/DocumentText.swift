import CryptoKit
import PDFKit
import Vision

/// A line of a page: what it says, how far down the page it starts (0 is the top, 1 the bottom), how high it is, and the
/// size of its type, which is 0 when the words were read from a picture. Of those, `edges` says where each word starts and
/// ends across the page, from 0 to 1, two numbers for each part between spaces.
struct DocumentLine: Codable, Equatable { var text: String, y: Double, height: Double, size: Double; var edges: [Double]? }

struct DocumentPage: Codable, Equatable {
    /// The number printed on it, when the PDF says; otherwise its place in the PDF.
    var label: String
    var lines: [DocumentLine]
    /// It has next to no text, so what it says may be in a picture, a scan or handwriting, and hasn't been read yet.
    var unread = false
    /// Its words were read from a picture of it.
    var recognized = false
}

/// What a PDF says, page by page.
struct DocumentText: Codable, Equatable {
    var pages: [DocumentPage] = []
    /// The PDF's own table of contents: titles, and the pages they are on, counted from 0.
    var contents: [Entry] = []
    struct Entry: Codable, Equatable { var title: String, page: Int }
}

/// Reads PDFs, in two steps: what they have as text, which is quick, and then the pages that are pictures, with the Mac's
/// own text recognition. Nothing leaves this Mac. What was read is kept in the Caches folder, by the PDF's contents, so each
/// is read only once.
final class DocumentReader {
    /// Raised when reading changes, so that files kept from before are read again.
    private static let edition = 3
    static var cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Memo", isDirectory: true).appendingPathComponent("documents", isDirectory: true)

    /// nil if it can't be opened, or needs a password. With `pictures`, that many of the pages still `unread` are recognized
    /// too. It ends early once `stopped` says so.
    static func read(_ url: URL, pictures: Int = 0, stopped: () -> Bool = { false }) throws -> DocumentText? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), let pdf = PDFDocument(data: data), !pdf.isLocked else { return nil }
        let name = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "-\(edition).json", kept = cache.appendingPathComponent(name)
        var text = DocumentText()
        func keep() {
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try? JSONEncoder().encode(text).write(to: kept, options: .atomic)
        }
        if let known = try? JSONDecoder().decode(DocumentText.self, from: Data(contentsOf: kept)), known.pages.count == pdf.pageCount {
            text = known
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: kept.path)
        } else {
            text.contents = contents(of: pdf)
            for i in 0..<pdf.pageCount {
                if stopped() { return nil }
                text.pages.append(autoreleasepool { pdf.page(at: i).map { page($0) } ?? DocumentPage(label: "", lines: []) })
            }
            if LostSpaces.show(in: text) {
                guard let spaces = LostSpaces(pdf, stopped: stopped) else { return nil }
                for i in 0..<pdf.pageCount where !text.pages[i].lines.isEmpty {
                    if stopped() { return nil }
                    autoreleasepool { if let page = pdf.page(at: i) { text.pages[i] = self.page(page) { spaces.text(i, $0) } } }
                }
            }
            keep()
        }
        let left = text.pages.indices.filter { text.pages[$0].unread }.prefix(pictures)
        guard !left.isEmpty else { return text }
        defer { keep() }
        for i in left {
            if stopped() { return nil }
            try autoreleasepool {
                if let page = pdf.page(at: i) {
                    let found = try recognize(page), own = text.pages[i].lines, count = { (lines: [DocumentLine]) in lines.reduce(0) { $0 + $1.text.count } }
                    if count(found) > count(own) { text.pages[i].lines = found; text.pages[i].recognized = true }
                }
                text.pages[i].unread = false
            }
        }
        return text
    }
    /// Forgets what was read from PDFs that weren't used for a long time.
    static func cleanUp(olderThan age: TimeInterval = 120 * 86400) {
        for file in (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            guard let used = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date().timeIntervalSince(used) > age else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func contents(of pdf: PDFDocument) -> [DocumentText.Entry] {
        var out: [DocumentText.Entry] = []
        func walk(_ item: PDFOutline, _ depth: Int) {
            for i in 0..<item.numberOfChildren where out.count < 5000 {
                guard let child = item.child(at: i) else { continue }
                if let title = child.label, let page = child.destination?.page ?? (child.action as? PDFActionGoTo)?.destination.page {
                    let number = pdf.index(for: page)
                    if number != NSNotFound { out.append(.init(title: title, page: number)) }
                }
                if depth < 8 { walk(child, depth + 1) }
            }
        }
        if let root = pdf.outlineRoot { walk(root, 0) }
        return out
    }

    /// `spaced` gives a part of the page's text with the spaces macOS didn't find.
    private static func page(_ page: PDFPage, spaced: (NSRange) -> String? = { _ in nil }) -> DocumentPage {
        let label = page.label ?? "", box = page.bounds(for: .cropBox)
        guard box.width > 1, box.height > 1 else { return DocumentPage(label: label, lines: []) }
        let hasText = (page.string ?? "").lazy.filter { !$0.isWhitespace }.prefix(21).count > 20
        return DocumentPage(label: label, lines: own(page, box, spaced).sorted { $0.y < $1.y }, unread: !hasText)
    }
    private static func own(_ page: PDFPage, _ box: CGRect, _ spaced: (NSRange) -> String?) -> [DocumentLine] {
        // Places are those of the page as it shows: one that was scanned sideways is turned.
        let turn = page.transform(for: .cropBox), shown = box.applying(turn)
        return (page.selection(for: box)?.selectionsByLine() ?? []).compactMap { line in
            let parts = (0..<line.numberOfTextRanges(on: page)).compactMap { spaced(line.range(at: $0, on: page)) }
            guard let text = (parts.isEmpty ? line.string : parts.joined(separator: " "))?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            var size = 0.0
            if let styled = line.attributedString {
                styled.enumerateAttribute(.font, in: NSRange(location: 0, length: styled.length)) { font, _, _ in size = max(size, (font as? NSFont)?.pointSize ?? 0) }
            }
            let place = line.bounds(for: page).applying(turn)
            return DocumentLine(text: text, y: 1 - (place.maxY - shown.minY) / shown.height, height: place.height / shown.height, size: size)
        }
    }
    /// The page is drawn in grey, three times its size: larger wasn't read any better.
    private static func recognize(_ page: PDFPage) throws -> [DocumentLine] {
        let box = page.bounds(for: .cropBox)
        guard box.width > 1, box.height > 1, let picture = picture(of: page, scale: min(3, 5000 / max(box.width, box.height)), grey: true) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: picture).perform([request])
        return (request.results ?? []).compactMap { found in
            guard let best = found.topCandidates(1).first else { return nil }
            let edges = best.string.split(separator: " ", omittingEmptySubsequences: false).flatMap { word -> [Double] in
                let box = (word.isEmpty ? nil : try? best.boundingBox(for: word.startIndex..<word.endIndex))?.boundingBox ?? found.boundingBox
                return [box.minX, box.maxX]
            }
            return DocumentLine(text: best.string, y: 1 - found.boundingBox.maxY, height: found.boundingBox.height, size: 0, edges: edges)
        }.sorted { $0.y < $1.y }
    }
    static func picture(of page: PDFPage, scale: CGFloat, grey: Bool = false) -> CGImage? {
        let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        let width = Int((turned ? box.height : box.width) * scale), height = Int((turned ? box.width : box.height) * scale)
        guard width > 0, height > 0, let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: grey ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: grey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: canvas)
        return canvas.makeImage()
    }
}
