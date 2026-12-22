import AppKit
import NaturalLanguage

/// Which words are real, by the Mac's own spelling checker, so that typing errors and lost or extra spaces can be told from
/// words that only look alike: "extrmea" is "extrema", but "absorption" is not "adsorption". Nothing leaves this Mac.
final class RealWords: @unchecked Sendable {
    static let shared = RealWords()
    private let lock = NSLock()
    private var known: [String: Bool] = [:], mistyped: [String: Bool] = [:], languages: [String] = []
    /// The words as written that each stem stands for.
    private var forms: [String: Set<String>] = [:]

    private init() {
        languages = ["en"]
        for language in Locale.preferredLanguages.prefix(3) { if let new = Self.dictionary(for: language), !languages.contains(where: { $0.prefix(2) == new.prefix(2) }) { languages.append(new) } }
    }
    /// The spelling checker's name for a language, if it can tell its words. For a language with another alphabet, any word in
    /// Latin letters is fine.
    private static func dictionary(for language: String) -> String? {
        let code = language.prefix { $0 != "-" && $0 != "_" }
        guard let name = NSSpellChecker.shared.availableLanguages.first(where: { $0 == code || $0.hasPrefix(code + "_") }), !spelled("qzxvkjw", name) else { return nil }
        return name
    }
    /// Words of this text's language count from now on.
    func learnLanguage(of text: String) {
        let guess = NLLanguageRecognizer()
        guess.processString(String(text.prefix(4000)))
        guard let found = guess.languageHypotheses(withMaximum: 1).first, found.value > 0.8 else { return }
        guard let language = Self.dictionary(for: found.key.rawValue) else { return }
        lock.withLock {
            guard !languages.contains(where: { $0.prefix(2) == language.prefix(2) }) else { return }
            languages.append(language)
            known = known.filter(\.value)
        }
    }

    /// `word` is in small letters. Up to three letters there are too many words to tell.
    func isReal(_ word: String) -> Bool {
        if word.count < 4 { return true }
        if let answer = lock.withLock({ known[word] }) { return answer }
        let languages = lock.withLock { self.languages }
        // Names are only words with a capital.
        let answer = [word, word.capitalized].contains { word in languages.contains { Self.spelled(word, $0) } }
        lock.withLock { known[word] = answer }
        return answer
    }
    /// One error away from a real word: "photosynthsis", which is not photo, synths and is.
    func isMistyped(_ word: String) -> Bool {
        if let answer = lock.withLock({ mistyped[word] }) { return answer }
        let all = NSRange(location: 0, length: word.utf16.count), languages = lock.withLock { self.languages }
        let answer = languages.contains { language in
            (NSSpellChecker.shared.guesses(forWordRange: all, in: word, language: language, inSpellDocumentWithTag: 0) ?? []).contains { Tidy.errors(Array($0.lowercased().utf8), Array(word.utf8)) == 1 && $0.allSatisfy(\.isLetter) }
        }
        lock.withLock { mistyped[word] = answer }
        return answer
    }
    private static func spelled(_ word: String, _ language: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }

    func note(_ word: String, as stem: String) { lock.withLock { _ = forms[stem, default: []].insert(word) } }
    /// The words this stem stands for, and whether one of them is real.
    func forms(of stem: String) -> (words: Set<String>, real: Bool) {
        let words = lock.withLock { forms[stem] } ?? [stem]
        return (words, words.contains(where: isReal))
    }
}

/// Puts words right that lost their spaces or have too many, as far as that makes real words.
enum Tidy {
    /// The words of a text in small letters and without accents.
    static func words(_ text: String) -> [String] {
        let text = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var parts: [(word: String, joins: Bool)] = [], last = text.startIndex // whether only a space is before it
        for found in text.matches(of: /\p{L}+|\p{N}+(?:\.\p{N}+)?/) {
            parts.append((String(found.output), !parts.isEmpty && text[last..<found.range.lowerBound].allSatisfy(\.isWhitespace)))
            last = found.range.upperBound
        }
        var out: [String] = [], i = 0
        while i < parts.count {
            let word = parts[i].word
            guard word.first!.isLetter else { out.append(word); i += 1; continue }
            func run(_ most: Int, _ fits: (String) -> Bool) -> Int {
                var end = i + 1
                while end < parts.count, end - i < most, parts[end].joins, fits(parts[end].word) { end += 1 }
                return end
            }
            // M A R K E T S
            if word.count == 1 {
                let end = run(200) { $0.count == 1 && $0.first!.isLetter }, whole = parts[i..<end].map(\.word).joined()
                if end - i >= 4, let words = whole.count > 60 ? nil : real(whole) { out += words; i = end; continue }
            }
            // extre ma
            let end = run(3) { $0.first!.isLetter }
            if let to = (i + 2..<max(i + 2, end + 1)).first(where: { to in
                let pieces = parts[i..<to].map(\.word), whole = pieces.joined()
                return whole.count >= 5 && pieces.contains { $0.count == 1 && $0 != "a" && $0 != "i" || !RealWords.shared.isReal($0) || $0.count < 4 && !short.contains($0) } && RealWords.shared.isReal(whole)
            }) { out.append(parts[i..<to].map(\.word).joined()); i = to; continue }
            out += word.count >= 7 && !RealWords.shared.isReal(word) ? split(word) ?? [word] : [word]
            i += 1
        }
        return out.filter { $0.count > 1 || $0.first!.isNumber }
    }
    private static func real(_ word: String) -> [String]? { RealWords.shared.isReal(word) ? [word] : split(word) }

    private static let short = Set("a an as at be by do he if in is it no of on or so to up us we all and any are but can for get has how its let new not now off one our out per set sum the two use was way who why you law tax war act age end key map net sea set sun top tree man men art gas ion ray row".split(separator: " ").map(String.init))
    /// The fewest real words that make up this one: "ofglobalextrema" is of, global, extrema. nil if there are none.
    static func split(_ word: String) -> [String]? {
        let letters = Array(word)
        guard letters.count <= 60 else { return nil }
        // From each place to the end: how good the best way is, and where its first word ends.
        var best = [(cost: Double, next: Int)?](repeating: nil, count: letters.count + 1)
        best[letters.count] = (0, 0)
        for from in letters.indices.reversed() {
            for to in (from + 1)..<min(letters.count, from + 22) + 1 {
                guard let rest = best[to] else { continue }
                let count = to - from, cost = rest.cost + (count < 4 ? 1.8 : count == 4 ? 1.4 : 1)
                guard best[from].map({ cost < $0.cost }) ?? true else { continue }
                let piece = String(letters[from..<to])
                if count < 4 ? short.contains(piece) : RealWords.shared.isReal(piece) { best[from] = (cost, to) }
            }
        }
        guard let whole = best[0], whole.cost <= max(3, Double(letters.count) / 2.6), !RealWords.shared.isMistyped(word) else { return nil }
        var out: [String] = [], at = 0
        while at < letters.count { out.append(String(letters[at..<best[at]!.next])); at = best[at]!.next }
        return out
    }

    /// How many errors make one word of the other, if it can be that word with typing errors, or cut short, which counts as
    /// one. nil if not. Two real words are two words.
    static func slip(_ a: (words: Set<String>, real: Bool), _ b: (words: Set<String>, real: Bool)) -> Int? {
        guard a.real != b.real else { return nil }
        let (wrong, right) = a.real ? (b.words, a.words) : (a.words, b.words)
        return wrong.flatMap { wrong in right.compactMap { right in
            wrong.count >= 4 && right.count >= wrong.count + 3 && right.hasPrefix(wrong) ? 1 : errors(Array(wrong.utf8), Array(right.utf8))
        } }.min()
    }
    /// One letter wrong, missing, too many, or two that changed places; in long words, two such errors. nil if there are more.
    static func errors(_ a: [UInt8], _ b: [UInt8]) -> Int? {
        let least = min(a.count, b.count), most = least >= 9 ? 2 : 1
        guard least >= 5, abs(a.count - b.count) <= most else { return nil }
        var before: [Int] = [], row = Array(0...b.count)
        for i in 1...a.count {
            var next = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                next[j] = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { next[j] = min(next[j], before[j - 2] + 1) }
            }
            if next.min()! > most { return nil }
            before = row; row = next
        }
        return row[b.count] <= most ? row[b.count] : nil
    }
}
