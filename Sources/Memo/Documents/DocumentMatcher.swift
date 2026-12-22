import Foundation

/// A part of a note: a heading, as plain words, and what is written under it, up to the next heading.
struct NoteSection: Equatable {
    /// As it is in the note, after the #s, and which of the headings that say the same it is, counted from 0. The page finds the heading by these.
    var heading: String, nth: Int
    let words: String, body: String
    /// The words that count in both: see DocumentIndex.words.
    let keys: [String], bodyKeys: [String: Int], letters: [UInt8]

    init(heading: String, nth: Int, body: String) {
        self.heading = heading; self.nth = nth
        words = Self.plain(heading); self.body = Self.plain(body)
        keys = DocumentIndex.words(words); letters = DocumentIndex.letters(words)
        bodyKeys = Dictionary(DocumentIndex.words(self.body).map { ($0, 1) }, uniquingKeysWith: +)
    }

    /// Lines in code blocks aren't headings: the rules are those of NoteScan and headingsOf in web/src/links.js.
    static func all(in note: String) -> [NoteSection] {
        var out: [NoteSection] = [], seen: [String: Int] = [:], fence: Substring?, drawn = false, heading: String?, body = ""
        func end() {
            if let heading { out.append(NoteSection(heading: heading, nth: seen[heading, default: 0], body: body)); seen[heading, default: 0] += 1 }
            body = ""
        }
        for line in note.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open), trimmed.allSatisfy({ $0 == open.first }) { fence = nil } else if !drawn { body += line + "\n" }
            } else if let mark = trimmed.prefixMatch(of: /~{3,}|`{3,}(?!.*`)/) {
                fence = Substring(String(mark.output))
                // What a graph or diagram is made of, its colors and places, isn't what the note says.
                drawn = ["graph", "diagram"].contains(trimmed.drop { $0 == "`" || $0 == "~" }.trimmingCharacters(in: .whitespaces).lowercased())
            }
            else if let found = line.wholeMatch(of: /#{1,6}[ \t]+(.*?)(?:(?:^|\s+)#+)?\s*/), !found.1.trimmingCharacters(in: .whitespaces).isEmpty {
                end()
                heading = found.1.trimmingCharacters(in: .whitespaces)
            } else { body += line + "\n" }
        }
        end()
        return out
    }
    /// Without addresses, LaTeX's commands and Markdown's symbols, which no document has.
    static func plain(_ text: String) -> String {
        text.replacing(/!\[[^\]\n]*\]\([^)\n]*\)/, with: " ").replacing(/\]\([^)\n]*\)/, with: " ").replacing(/https?:\/\/\S+/, with: " ")
            .replacing(/\\(?:begin|end)\{[^}\n]*\}/, with: " ").replacing(/\\[a-zA-Z]+/, with: " ").replacing(/[*_=~`$\[\]\\{}🟡🟠🔴🟣🔵🟢]+/, with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Where a heading is in a document. Pages are counted from 0.
struct DocumentPlace: Equatable {
    var first: Int, last: Int
    /// How far down the first page it starts, if a line there is about it.
    var y: Double?
    /// 0.5 is only just sure enough to show.
    var sure: Double
}

/// Finds a note's headings in a document: by the words of the heading, compared with the document's titles first and then
/// all it says; by the words under it; and by order, since notes mostly follow the document. It would rather find nothing
/// than something wrong. Colors play no part, since not everyone marks headings with one.
final class DocumentIndex {
    static let need = 0.5
    /// For a section that is found by its text alone: how alike it must be, and how many times more than any other page.
    private static let needAlike = 0.3, clearly = 1.6
    let text: DocumentText
    private struct Page {
        var titles: [(words: [String], y: Double?)] = []
        var words: [String] = [], count: [String: Int] = [:]
        var lines: [(words: [String], y: Double)] = []
        var norm = 0.0, recognized = false
        /// It only says what is to come: a cover, or a list of topics.
        var isCover = false
        /// All it says without the spaces, which some PDFs lose or have too many of.
        var letters: [UInt8] = []
    }
    private let pages: [Page]
    private var pagesWith: [String: Int] = [:]
    /// The words each stem stands for here, and whether they are words. A term that is used again and again is one too.
    private let vocabulary: [String: (words: Set<String>, real: Bool)]
    /// The lines that have each number, as page and line.
    private var numbers: [Substring: [(page: Int, line: Int)]] = [:]
    /// By section: how well each page fits, and how much alike what is said there is, without the heading.
    private var rows: [String: (fits: [Double], alike: [Double])] = [:], kin: [String: [String]] = [:]

    init(_ text: DocumentText) {
        self.text = text
        RealWords.shared.learnLanguage(of: text.pages.lazy.flatMap(\.lines).prefix(200).map(\.text).joined(separator: " "))
        let titles = Self.titles(text), often = Self.repeated(text)
        var made: [Page] = []
        for (i, source) in text.pages.enumerated() {
            var page = Page(titles: titles[i].map { (Self.words($0.text), $0.y) }.filter { !$0.0.isEmpty }, recognized: source.recognized)
            for (n, line) in source.lines.enumerated() where !Self.isListed(line.text) {
                for number in Set(line.text.split { !($0.isASCII && $0.isNumber) }) { numbers[number, default: []].append((i, n)) }
            }
            var rest = ""
            for line in source.lines where !often.contains(Self.shape(line.text)) && !Self.isListed(line.text) {
                // A word that goes on in the next line is one word there.
                let whole = rest + line.text, cut = whole.firstMatch(of: /(\p{L}{2,})[-\u{AD}\u{2010}]\s*$/)
                rest = cut.map { String($0.1) } ?? ""
                let words = Self.words(cut.map { String(whole[..<$0.range.lowerBound]) } ?? whole)
                page.words += words
                if !words.isEmpty { page.lines.append((words, line.y)) }
                page.letters += Self.letters(line.text)
            }
            page.words += Self.words(rest)
            page.count = Dictionary(page.words.map { ($0, 1) }, uniquingKeysWith: +)
            page.isCover = text.pages.count >= 4 && Self.isCover(source, i, page.words.count)
            for word in page.count.keys { pagesWith[word, default: 0] += 1 }
            made.append(page)
        }
        let total = Double(made.count), with = pagesWith
        for i in made.indices { made[i].norm = made[i].count.reduce(0) { $0 + pow(Double(min($1.value, 3)) * Self.weight(with[$1.key] ?? 0, total), 2) } }
        pages = made
        var times: [String: Int] = [:]
        for page in made { for (word, count) in page.count { times[word, default: 0] += count } }
        vocabulary = Dictionary(uniqueKeysWithValues: times.map { word, count in
            let forms = RealWords.shared.forms(of: word)
            return (word, (forms.words, forms.real || count >= 3))
        })
    }

    // MARK: words

    private static let small = Set("a an the of for to in on at by with and or is are be as from that this it we do how what which when if not no its into can s ex example eg cont warm up".split(separator: " ").map(String.init))
    private static let endings = ["ition", "ization", "ized", "izing", "ation", "ically", "ical", "ing", "er", "ion", "ie", "ed", "ic", "ally", "al", "y", "e"]
    static func stem(_ word: String) -> String {
        var word = word
        if word.count > 4, word.hasSuffix("s"), !word.hasSuffix("ss") { word.removeLast() } // integrals, like integral
        // Decomposing and decomposition; but not partition and part.
        for end in endings where word.hasSuffix(end) && word.count - end.count >= (end == "ition" ? 6 : 4) { return String(word.dropLast(end.count)) }
        return word
    }
    /// The words that say something, without their endings: "Integrals in Polar Coordinates" gives integr, polar, coordinat.
    static func words(_ text: String) -> [String] {
        Tidy.words(text).filter { !small.contains($0) }.map { word in
            let stem = stem(word)
            RealWords.shared.note(word, as: stem)
            return stem
        }
    }
    /// Its letters and numbers alone.
    static func letters(_ text: String) -> [UInt8] {
        Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased().filter { $0.isLetter || $0.isNumber }.utf8)
    }
    private static func has(_ page: [UInt8], letters: [UInt8]) -> Bool {
        page.withUnsafeBytes { page in letters.withUnsafeBytes { memmem(page.baseAddress ?? $0.baseAddress!, page.count, $0.baseAddress!, $0.count) != nil } }
    }
    /// Headings that any document may have. They are only looked for in a document that surely belongs to the note.
    private static let general = Set(["introduction", "intro", "overview", "summary", "review", "recap", "notes", "questions", "question", "homework", "agenda", "announcements", "conclusion", "outline", "definitions", "definition", "problems", "problem", "exercises", "exercise", "solutions", "solution", "answers", "answer", "references", "reading", "readings", "goals", "objectives", "today", "next", "other", "practice", "background", "discussion", "results", "methods", "appendix", "contents", "lecture", "chapter", "section", "part", "class", "topics", "terms", "vocabulary", "formulas", "proof", "examples", "tips", "steps"].map(stem))
    /// Words that say how the notes are set out rather than what they are about: "Types of volcanoes" is about volcanoes.
    private static let filler = Set("type kind sort form use usage application benefit advantage disadvantage pros cons basic idea main key important point fact detail feature property characteristic aspect way issue concept term meaning common general simple special different various more extra note why example".split(separator: " ").map { stem(String($0)) })
    static func isGeneral(_ words: [String]) -> Bool { words.allSatisfy { general.contains($0) || filler.contains($0) || $0.allSatisfy(\.isNumber) } }

    private static func weight(_ with: Int, _ total: Double) -> Double { log(1 + (total + 1) / (Double(with) + 0.5)) }
    private func weight(_ word: String) -> Double { Self.weight(pagesWith[word] ?? 0, Double(pages.count)) }
    /// In a heading, filler counts little.
    private func headingWeight(_ word: String) -> Double { weight(word) * (Self.filler.contains(word) ? 0.25 : 1) }

    /// How far two words are the same: "cylinders" and "cylindrical" share a root, "electron" and "electric" don't.
    private static func alike(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let least = min(a.utf8.count, b.utf8.count), most = max(a.utf8.count, b.utf8.count)
        guard least >= 6, Double(least) > 0.8 * Double(most) else { return 0 }
        let shared = zip(a.utf8, b.utf8).prefix { $0 == $1 }.count
        return shared >= 6 && Double(shared) > 0.8 * Double(most) ? 0.9 : 0
    }
    /// How much of `some` is among `others`, unusual words counting more.
    private func shared(_ some: Set<String>, with isThere: (String) -> Bool) -> Double {
        some.reduce(0) { sum, word in
            sum + headingWeight(word) * (isThere(word) ? 1 : relatives(word).contains { isThere($0) } ? 0.9 : 0)
        }
    }
    /// The document's words that share a root with this one.
    private func relatives(_ word: String) -> [String] {
        if let known = kin[word] { return known }
        let own = RealWords.shared.forms(of: word)
        guard word.utf8.count >= 4, !word.first!.isNumber else { return [] }
        let slips = vocabulary.compactMap { other, forms in other == word ? nil : Tidy.slip(own, forms).map { (word: other, errors: $0) } }
        // The nearest are meant, and what is two errors away from a word that is there as it should be is another word's slip.
        let least = min(vocabulary[word] == nil ? 2 : 1, slips.map(\.errors).min() ?? 0)
        let found = vocabulary.keys.filter { $0 != word && Self.alike(word, $0) > 0 } + slips.filter { $0.errors <= least && Self.alike(word, $0.word) == 0 }.map(\.word)
        kin[word] = found
        return found
    }

    // MARK: titles

    /// What a line looks like whatever numbers are in it.
    private static func shape(_ line: String) -> String { line.lowercased().filter { !$0.isNumber && !$0.isWhitespace } }
    /// Lines on most pages, such as the course's name at the top.
    private static func repeated(_ text: DocumentText) -> Set<String> {
        guard text.pages.count >= 5 else { return [] }
        var count: [String: Int] = [:]
        for page in text.pages { for line in Set(page.lines.map { shape($0.text) }) where !line.isEmpty { count[line, default: 0] += 1 } }
        return Set(count.filter { Double($0.value) > 0.6 * Double(text.pages.count) }.keys)
    }
    /// A line of a printed table of contents: "Surfaces ........ 12"
    private static func isListed(_ line: String) -> Bool { line.contains(/(?:\.\s?){4,}\s*\d+\s*$/) }

    /// A first page with few words and a date, a teacher or the number of the lecture, or one titled Outline or Agenda.
    private static func isCover(_ page: DocumentPage, _ number: Int, _ words: Int) -> Bool {
        let lines = page.lines.map { $0.text.lowercased() }
        if number < 4, let title = lines.first(where: hasWords), title.wholeMatch(of: /\W*(?:(?:lecture |today.s |course )?(?:outline|agenda|overview|contents|topics|roadmap|plan)|table of contents|learning (?:goals|objectives)|today)(?: (?:for )?today)?\W*/) != nil { return true }
        return number == 0 && words <= 45 && lines.contains { $0.contains(/\b(?:lecture|lec|week|class|session|chapter|unit|module|part)\.?\s*\d|\b(?:prof|professor|instructor|lecturer|dr)\b|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}|\b\d{1,4}[\/.-]\d{1,2}[\/.-]\d{1,4}\b/) }
    }
    private static func hasWords(_ line: String) -> Bool { line.contains(/\p{L}{3}|(?:\p{L}\s+){3}\p{L}/) } // also T I T L E
    private static func titles(_ text: DocumentText) -> [[(text: String, y: Double?)]] {
        var sizes: [Int: Int] = [:]
        for page in text.pages where !page.recognized { for line in page.lines { sizes[Int(line.size.rounded()), default: 0] += line.text.count } }
        // The size most words have is that of the text; what is larger is a title.
        let body = Double(sizes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0), often = repeated(text)
        var out = text.pages.map { page -> [(text: String, y: Double?)] in
            let heights = page.lines.map(\.height).sorted(), usual = heights.isEmpty ? 0 : heights[heights.count / 2]
            let own = page.lines.map(\.size).sorted(), ownBody = own.isEmpty ? 0 : own[(own.count - 1) / 2]
            var found: [DocumentLine] = []
            for (i, line) in page.lines.enumerated() where line.text.count < 110 && hasWords(line.text) && !often.contains(shape(line.text)) && !isListed(line.text) {
                // In a picture there are no type sizes: the first lines and the larger ones are taken as titles.
                guard page.recognized ? i < 2 || line.height >= 1.25 * usual : line.size >= 1.12 * body || i == 0 && line.size >= 1.12 * ownBody else { continue }
                // A title on two lines is one title.
                if let last = found.last, !page.recognized, abs(last.size - line.size) < 0.6, line.y - last.y - max(0, last.height - line.height) < 0.07 { found[found.count - 1].text += " " + line.text; found[found.count - 1].height = line.y + line.height - last.y }
                else { found.append(line) }
            }
            // Nothing is larger: the first line is the title, if it is short and a line to itself.
            if found.isEmpty, let first = page.lines.first(where: { !often.contains(shape($0.text)) && hasWords($0.text) }), first.text.count < 60, !first.text.contains(/[.,;:-]\s*$/) { found = [first] }
            return found.map { ($0.text, $0.y) }
        }
        for entry in text.contents where out.indices.contains(entry.page) { out[entry.page].append((entry.title, nil)) }
        return out
    }

    // MARK: how well a page fits

    /// `others` are the words of the note's other headings.
    private func row(_ section: NoteSection, _ others: Set<Set<String>>, _ belongs: Bool) -> (fits: [Double], alike: [Double]) {
        // A title that is just what another heading says is that heading's: "Global Extrema", for "Finding Global Extrema".
        let taken = others.filter { $0.isStrictSubset(of: section.keys) }
        let key = [belongs ? "own" : "", section.words, section.body, taken.map { $0.sorted().joined(separator: " ") }.sorted().joined(separator: ",")].joined(separator: "\n")
        if let known = rows[key] { return known }
        let words = section.keys, heading = Set(words)
        // Words that aren't in the document count as the one there that they are a slip of.
        let body = Dictionary(section.bodyKeys.map { word, count in (pagesWith[word] != nil || RealWords.shared.forms(of: word).real ? word : relatives(word).first ?? word, count) }, uniquingKeysWith: +)
        let total = heading.reduce(0) { $0 + headingWeight($1) }
        let norm = body.reduce(0) { $0 + pow(Double(min($1.value, 3)) * weight($1.key), 2) }
        let rows = pages.map { page -> (fits: Double, alike: Double) in
            guard total > 0 else { return (0, 0) }
            var best = 0.0
            for title in page.titles {
                let isTaken = !taken.isEmpty && taken.contains(Set(title.words.filter { !$0.allSatisfy { $0.isNumber || $0 == "." } }))
                best = max(best, fits(heading, total, Set(title.words)) * (isTaken ? 0.6 : 1))
            }
            if words.count > 1, best < 0.85, heading.allSatisfy({ page.count[$0] != nil || relatives($0).contains { page.count[$0] != nil } }) {
                if page.lines.contains(where: { starts($0.words, with: words) && $0.words.count <= 2 * words.count + 1 }) { best = 0.85 }
                else if has(page.words, words) { best = max(best, 0.7) }
                // All of it is there, and most of it together.
                else if words.count > 2, has(page.words, Array(words.dropFirst())) || has(page.words, words.dropLast()) { best = max(best, 0.5) }
            }
            // Word for word, but with other spaces. Shorter ones may be in other words by chance.
            let exact = words.count > 1 && section.letters.count >= 12 && best < 0.7 && Self.has(page.letters, letters: section.letters)
            if exact { best = 0.7 }
            // In the note's own document, a part of the heading that is said word for word counts for as much as it is of it, but
            // never more than a page that has all of it.
            if belongs, words.count > 2, best < 0.5, let part = [Array(words.dropFirst()), words.dropLast()].filter({ has(page.words, $0) }).map({ Set($0).reduce(0) { $0 + headingWeight($1) } }).max() { best = max(best, 0.5 * part / total) }
            let inPage = exact ? 1 : shared(heading) { page.count[$0] != nil } / total
            let both = body.reduce(0) { sum, word in sum + Double(min(word.value, 3) * min(page.count[word.key] ?? 0, 3)) * pow(weight(word.key), 2) }
            let alike = both / max(1e-9, (norm * page.norm).squareRoot()), most = page.isCover ? 0.6 : 1
            return (most * (0.6 * best + 0.25 * inPage + 0.35 * alike), most * alike)
        }
        let row = (fits: rows.map(\.fits), alike: rows.map(\.alike))
        if self.rows.count > 400 { self.rows = [:] }
        self.rows[key] = row
        return row
    }
    private func fits(_ heading: Set<String>, _ total: Double, _ title: Set<String>) -> Double {
        // Words that are only in the heading aren't among the document's, so its relatives are found from the heading's side.
        let there = shared(heading) { title.contains($0) }
        guard there > 0 else { return 0 }
        let kin = heading.union(heading.flatMap(relatives))
        return 0.75 * there / total + 0.25 * title.reduce(0) { $0 + (kin.contains($1) ? weight($1) : 0) } / title.reduce(0) { $0 + weight($1) }
    }
    private func same(_ a: String, _ b: String) -> Bool { a == b || relatives(a).contains(b) }
    private func starts(_ line: [String], with words: [String]) -> Bool { line.count >= words.count && zip(words, line).allSatisfy(same) }
    private func has(_ page: [String], _ words: [String]) -> Bool {
        guard page.count >= words.count else { return false }
        return (0...(page.count - words.count)).contains { at in words.indices.allSatisfy { same(words[$0], page[at + $0]) } }
    }

    // MARK: problems, figures and other numbered things

    /// "Problem 3", "Figure 2.1", and problems from a book, "22-7".
    struct Numbered: Equatable {
        var kind: String, number: String
        private static let kinds = [["problem", "prob", "question", "exercise", "q"], ["figure", "fig"], ["example", "ex"], ["theorem", "thm"], ["lemma"], ["table"], ["equation", "eq"], ["proposition", "prop"], ["corollary"], ["chapter", "ch"]]
        var names: [String] { Self.kinds.first { $0[0] == kind } ?? [] }
        init?(_ heading: String) {
            let text = heading.lowercased().replacingOccurrences(of: "–", with: "-").trimmingCharacters(in: .whitespaces)
            if let found = text.prefixMatch(of: /(\d{1,2})\s?-\s?(\d{1,3})(?=[).,:]|\s|$)/) { (kind, number) = ("", "\(found.1)-\(found.2)"); return }
            guard let found = text.prefixMatch(of: /([a-z]+)\.?\s*#?\s*(\d+(?:[.-]\d+)*)(?![\d%])/), let names = Self.kinds.first(where: { $0.contains(String(found.1)) || $0.contains(String(found.1.dropLast())) && found.1.hasSuffix("s") }) else { return nil }
            (kind, number) = (names[0], String(found.2))
        }
    }
    private func place(of item: Numbered) -> DocumentPlace? {
        let number = NSRegularExpression.escapedPattern(for: item.number).replacingOccurrences(of: "-", with: #"\s?[-–]\s?"#), end = #"(?![\d]|[.\-–]\d)"#
        // Most telling first: a line that starts with its name, the name anywhere, and, for problems, a line that starts with "3." or "3)".
        var patterns = item.kind.isEmpty ? [#"(?<![\d.\-–])"# + number + #"(?=\)|,|\.?\s|\.?$)"#]
            : ["^", #"(?<!\p{L})"#].map { $0 + "(?:" + item.names.joined(separator: "|") + #")s?\.?\s*#?\s*"# + number + end }
        if item.kind == "problem" { patterns.append(#"^\(?"# + number + #"\s?[.)](?!\d)"#) }
        let lines = item.number.split { !$0.isNumber }.last.flatMap { numbers[$0] } ?? []
        for pattern in patterns where !lines.isEmpty {
            guard let search = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            for at in lines {
                let line = text.pages[at.page].lines[at.line]
                if search.firstMatch(in: line.text, range: NSRange(location: 0, length: line.text.utf16.count)) != nil { return DocumentPlace(first: at.page, last: at.page, y: line.y, sure: 1) }
            }
        }
        return nil
    }

    // MARK: finding the note's headings

    /// Where each section is, or nil. `belongs` is for a document that is surely this note's: then general headings and
    /// numbered problems count, and one heading found among many isn't taken for chance.
    func places(of sections: [NoteSection], belongs: Bool) -> [DocumentPlace?] {
        guard !pages.isEmpty else { return sections.map { _ in nil } }
        var out = [DocumentPlace?](repeating: nil, count: sections.count), worded: [Int] = [], fromBook: [Int] = []
        for (i, section) in sections.enumerated() {
            if let item = Numbered(section.words) {
                if let place = place(of: item) {
                    if item.kind.isEmpty { fromBook.append(i); out[i] = place } else if belongs { out[i] = place }
                } else if !item.kind.isEmpty, section.words.contains(/\p{L}{3,}.*\d.*\p{L}{3,}/) { worded.append(i) } // Example 2: Area of a sphere
            } else {
                if !section.keys.isEmpty, belongs || !Self.isGeneral(section.keys) { worded.append(i) }
            }
        }
        if fromBook.count == 1, !belongs { out[fromBook[0]] = nil } // "12-21" may be a date
        let all = Set(sections.map { Set($0.keys) }.filter { !$0.isEmpty })
        let rows = worded.map { row(sections[$0], all, belongs) }, scores = rows.map(\.fits), path = Self.path(scores, pages.count)
        var hits: [Int] = []
        for (n, i) in worded.enumerated() {
            let page = path[n], sure = scores[n][page]
            guard sure >= Self.need else { continue }
            hits.append(i)
            out[i] = spread(page, sections[i].keys, sure)
        }
        if worded.count >= 4, hits.count < 2, !belongs { hits.forEach { out[$0] = nil } }
        // A heading in one's own words, "Uses" or "Pitfalls", is where its text is, if one page between those of the headings
        // around it is clearly more like it than all others.
        if belongs {
            for (n, i) in worded.enumerated() where out[i] == nil && sections[i].bodyKeys.count >= 4 {
                let before = worded[..<n].last { out[$0] != nil }.map { out[$0]!.first } ?? 0, after = worded[(n + 1)...].first { out[$0] != nil }.map { out[$0]!.first } ?? pages.count - 1
                guard before <= after else { continue }
                let alike = rows[n].alike, page = (before...after).max { alike[$0] < alike[$1] || alike[$0] == alike[$1] && $0 > $1 }!
                let next = alike.indices.filter { $0 != page }.map { alike[$0] }.max() ?? 0
                if alike[page] >= Self.needAlike, alike[page] >= Self.clearly * next { out[i] = DocumentPlace(first: page, last: page, y: nil, sure: Self.need) }
            }
        }
        return out
    }
    /// The best way through the pages: going on is free, going back costs a little, and between equals the earlier page wins.
    private static func path(_ scores: [[Double]], _ count: Int) -> [Int] {
        guard var best = scores.first else { return [] }
        let early = 0.05 / Double(count), back = 0.12
        for p in best.indices { best[p] -= early * Double(p) }
        var from: [[Int]] = []
        for row in scores.dropFirst() {
            let top = best.indices.max { best[$0] < best[$1] || best[$0] == best[$1] && $0 > $1 }!
            var next = row, source = [Int](repeating: 0, count: count), before = 0
            for p in 0..<count {
                if best[p] > best[before] { before = p }
                let stays = best[before] >= best[top] - back
                source[p] = stays ? before : top
                next[p] += (stays ? best[before] : best[top] - back) - early * Double(p)
            }
            from.append(source); best = next
        }
        var p = best.indices.max { best[$0] < best[$1] || best[$0] == best[$1] && $0 > $1 }!, path = [p]
        for source in from.reversed() { p = source[p]; path.append(p) }
        return path.reversed()
    }
    /// A topic that goes on over several pages with the same title: all of them, and where it starts on the first.
    private func spread(_ page: Int, _ heading: [String], _ sure: Double) -> DocumentPlace {
        let key = { (p: Int) in self.pages[p].titles.first?.words ?? [] }, own = key(page)
        let goesOn = { (p: Int) in let other = key(p); return other.count == own.count && zip(own, other).allSatisfy(self.same) }
        var first = page, last = page
        if !own.isEmpty {
            while first > 0, goesOn(first - 1) { first -= 1 }
            while last + 1 < pages.count, goesOn(last + 1) { last += 1 }
        }
        let words = Set(heading), total = words.reduce(0) { $0 + headingWeight($1) }
        var y: Double?, best = 0.45
        for title in pages[first].titles { if let place = title.y, fits(words, total, Set(title.words)) > best { best = fits(words, total, Set(title.words)); y = place } }
        if y == nil { y = pages[first].lines.first { heading.count > 1 && has($0.words, heading) }?.y }
        return DocumentPlace(first: first, last: last, y: y, sure: sure)
    }
}

/// The numbers in the names of notes and documents, such as "Lecture 24" and "HW 12": two lectures' materials in one folder
/// are often about much the same, and the number says which belong together.
struct SeriesNumbers: Equatable {
    private var numbers: [String: Set<Int>] = [:]
    private static let kinds = [["lecture", "lec", "class"], ["week", "wk"], ["homework", "hw", "assignment", "problemset", "pset", "ps"], ["chapter", "ch", "chap"], ["unit", "module"], ["lab"], ["section", "sec", "recitation", "discussion"], ["session", "day"], ["quiz"], ["exam", "midterm", "prelim"]]

    init(_ name: String) {
        let text = name.lowercased().replacingOccurrences(of: "problem set", with: "problemset").replacingOccurrences(of: "–", with: "-")
        for found in text.matches(of: /([a-z]+)[\s._#-]*0*(\d{1,3})(?!\d)(?:\s*(?:-|&|and|to)\s*0*(\d{1,3})(?!\d))?/) {
            let word = String(found.1), single = word.hasSuffix("s") && word.count > 3 ? String(word.dropLast()) : word
            guard let kind = Self.kinds.first(where: { $0.contains(word) || $0.contains(single) }), let from = Int(found.2) else { continue }
            let to = found.3.flatMap { Int($0) } ?? from
            numbers[kind[0], default: []].formUnion(to > from && to - from < 20 ? Array(from...to) : [from])
        }
    }
    var isEmpty: Bool { numbers.isEmpty }
    /// Both have a number of the same kind: whether they agree. nil if there is nothing to compare.
    func agrees(with other: SeriesNumbers) -> Bool? {
        let common = numbers.keys.filter { other.numbers[$0] != nil }
        return common.isEmpty ? nil : common.contains { !numbers[$0]!.isDisjoint(with: other.numbers[$0]!) }
    }
}
