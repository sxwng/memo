import PDFKit

/// Some PDFs, many made with LaTeX among them, set words so close that macOS finds no space between them, and reads
/// "Globalextrema". The space still shows on the page: macOS gives half of it to the letter before and half to the letter
/// after, which are then wider than those letters usually are.
struct LostSpaces {
    /// In widths of an em. Real spaces are about 0.25; what is less than this is only uneven spacing.
    private static let least = 0.16
    private struct Kind: Hashable { var letter: Character, size: Int }
    private var usual: [Kind: Double] = [:], anySize: [Character: Double] = [:]
    /// By page, each letter's width, or 0 where there is none.
    private var widths: [[Double]] = [], sizes: [[Double]] = [], texts: [[Character]] = []

    /// Whether many words are too long to be words.
    static func show(in text: DocumentText) -> Bool {
        var words = 0, long = 0
        for page in text.pages { for line in page.lines { for word in line.text.split(whereSeparator: { !$0.isLetter }) { words += 1; if word.count > 14 { long += 1 } } } }
        return long >= 3 && Double(long) >= 0.015 * Double(words)
    }

    init?(_ pdf: PDFDocument, stopped: () -> Bool) {
        var all: [Kind: [Double]] = [:]
        for i in 0..<pdf.pageCount {
            if stopped() { return nil }
            autoreleasepool {
                var wide: [Double] = [], size: [Double] = [], text: [Character] = []
                if let page = pdf.page(at: i), let styled = page.attributedString {
                    let string = styled.string as NSString
                    for k in 0..<string.length {
                        let letter = UnicodeScalar(string.character(at: k)).map(Character.init) ?? " "
                        let em = letter.isWhitespace ? 0 : Double((styled.attribute(.font, at: k, effectiveRange: nil) as? NSFont)?.pointSize ?? 0)
                        let width = em > 0 ? Double(page.selection(for: NSRange(location: k, length: 1))?.bounds(for: page).width ?? 0) / em : 0
                        text.append(letter); size.append(em); wide.append(width)
                        if width > 0, letter.isLetter { all[Kind(letter: letter, size: Int(em.rounded())), default: []].append(width) }
                    }
                }
                widths.append(wide); sizes.append(size); texts.append(text)
            }
        }
        // Most letters aren't beside a space, but some, such as f, mostly are: so not the middle one, but one of the narrow.
        func narrow(_ widths: [Double]) -> Double { widths.sorted()[widths.count / 10] }
        usual = all.filter { $0.value.count >= 8 }.mapValues(narrow)
        // Titles have too few letters of their size to tell, and go by the rest of the document.
        anySize = Dictionary(grouping: all, by: \.key.letter).mapValues { narrow($0.flatMap(\.value)) }
    }

    /// How much wider the letter is than usual.
    private func extra(_ page: Int, _ k: Int) -> Double {
        let letter = texts[page][k], width = widths[page][k]
        guard width > 0, let usual = usual[Kind(letter: letter, size: Int(sizes[page][k].rounded()))] ?? anySize[letter] else { return 0 }
        return width - usual
    }
    /// The part of the page's text in this range, with its spaces.
    func text(_ page: Int, _ range: NSRange) -> String? {
        guard texts.indices.contains(page), range.length > 0, range.location >= 0, NSMaxRange(range) <= texts[page].count else { return nil }
        let letters = texts[page]
        var out = "", before = 0.0 // the space before this letter, half of which is in its width
        for k in range.location..<NSMaxRange(range) {
            let letter = letters[k]
            out.append(letter)
            guard k + 1 < NSMaxRange(range), widths[page][k] > 0, widths[page][k + 1] > 0 else { before = 0; continue }
            let next = letters[k + 1]
            var space = 2 * extra(page, k) - before
            // "fi" and the like are drawn as one, and their widths mean nothing.
            if space < Self.least || extra(page, k + 1) < Self.least / 3 || letter == "f" && "fil".contains(next) { space = 0 }
            before = space
            if letter.isLetter, next.isLetter, space > 0 || letter.isLowercase && next.isUppercase { out.append(" ") } // "domain D"
        }
        return out
    }
}
