import Foundation

/// For C and C++. They have no interpreter, so each block is compiled into a small program and run. To let blocks build on each
/// other, the #includes, using lines, types and functions of earlier blocks are put in front of the next one.
/// Values of variables do not carry over: every block is its own run.
struct CppProgram {
    struct Chunk: Equatable {
        enum Kind { case preprocessor, declaration, variable, statement, main }
        var kind: Kind
        var text: String
        var line: Int
        /// Names a declaration, so a later version replaces an earlier one instead of clashing with it.
        var key: String
    }

    /// What earlier blocks declared, in order, with the block each came from.
    private(set) var carried: [(cell: String, chunk: Chunk)] = []

    /// The program for one block. `#line` makes the compiler report the block's own line numbers.
    func source(for code: String, cell: String) -> String {
        let chunks = Self.split(code)
        let keys = Set(chunks.filter { $0.kind != .statement }.map(\.key))
        var out = ""
        for item in carried where item.cell != cell && !keys.contains(item.chunk.key) {
            out += "#line \(item.chunk.line) \"an earlier block\"\n\(item.chunk.text)\n"
        }
        func put(_ chunk: Chunk) -> String { "#line \(chunk.line) \"Block\"\n\(chunk.text)\n" }
        if chunks.contains(where: { $0.kind == .main }) {
            return out + chunks.map(put).joined()
        }
        // Without main(), statements go into one. Variables written above a function stay global so it can use them.
        let lastFunction = Self.lastFunction(chunks)
        var body = ""
        for (i, chunk) in chunks.enumerated() {
            let isGlobal = chunk.kind == .preprocessor || chunk.kind == .declaration || (chunk.kind == .variable && i < lastFunction)
            if isGlobal { out += put(chunk) } else { body += put(chunk) }
        }
        return out + "int main() {\n" + body + "\nreturn 0;\n}\n"
    }

    /// Remembers what a block declared, once it has compiled.
    mutating func remember(_ code: String, cell: String) {
        let chunks = Self.split(code)
        let hasMain = chunks.contains { $0.kind == .main }
        let lastFunction = Self.lastFunction(chunks)
        let kept = chunks.enumerated().filter { i, c in
            c.kind == .preprocessor || c.kind == .declaration || (c.kind == .variable && (hasMain || i < lastFunction))
        }.map(\.element)
        let keys = Set(kept.map(\.key))
        carried.removeAll { $0.cell == cell || keys.contains($0.chunk.key) }
        carried += kept.map { (cell, $0) }
    }

    private static func lastFunction(_ chunks: [Chunk]) -> Int { chunks.lastIndex { $0.kind == .declaration && $0.key.hasPrefix("f:") } ?? -1 }

    // MARK: splitting source into top-level pieces

    static func split(_ code: String) -> [Chunk] {
        let s = Array(code.unicodeScalars)
        var chunks: [Chunk] = []
        var start = 0, i = 0, line = 1, startLine = 1
        var depth = 0
        var sawAssign = false   // "=" outside brackets: the next { } is a value, not a body
        var blank = true        // nothing but space and comments since `start`

        func at(_ k: Int) -> UnicodeScalar? { k < s.count && k >= 0 ? s[k] : nil }
        func text(_ a: Int, _ b: Int) -> String { var u = String.UnicodeScalarView(); u.append(contentsOf: s[a..<b]); return String(u) }
        func isWord(_ c: UnicodeScalar?) -> Bool { c.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" } ?? false }
        func step() { if s[i] == "\n" { line += 1 }; i += 1 }
        func finish() {
            let raw = text(start, i)
            if !blank { chunks.append(classify(raw, line: startLine)) }
            start = i; startLine = line; blank = true; sawAssign = false
        }
        /// The next thing after space and comments, without moving.
        func peek(_ from: Int) -> Int {
            var k = from
            while let c = at(k) {
                if CharacterSet.whitespacesAndNewlines.contains(c) { k += 1 }
                else if c == "/", at(k + 1) == "/" { while at(k) != nil, at(k) != "\n" { k += 1 } }
                else if c == "/", at(k + 1) == "*" { k += 2; while at(k) != nil, !(at(k) == "*" && at(k + 1) == "/") { k += 1 }; k += 2 }
                else { break }
            }
            return k
        }
        func word(_ k: Int) -> String { var e = k; while isWord(at(e)) { e += 1 }; return e > k ? text(k, e) : "" }

        while i < s.count {
            let c = s[i]
            if c == "/", at(i + 1) == "/" { while i < s.count, s[i] != "\n" { step() }; continue }
            if c == "/", at(i + 1) == "*" {
                i += 2
                while i < s.count, !(s[i] == "*" && at(i + 1) == "/") { step() }
                i = min(i + 2, s.count)
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(c) {
                if blank { step(); start = i; startLine = line } else { step() }
                continue
            }
            if c == "#", blank, depth == 0 {
                start = i; startLine = line; blank = false
                while i < s.count, s[i] != "\n" { if s[i] == "\\", at(i + 1) == "\n" { step() }; step() }
                let raw = text(start, i)
                chunks.append(Chunk(kind: .preprocessor, text: raw, line: startLine, key: preprocessorKey(raw)))
                start = i; startLine = line; blank = true
                continue
            }
            if blank { start = i; startLine = line; blank = false }
            if c == "\"" {
                if at(i - 1) == "R", !isWord(at(i - 2)) {   // raw string: R"tag( ... )tag"
                    var tag: [UnicodeScalar] = []
                    step()
                    while i < s.count, s[i] != "(" { tag.append(s[i]); step() }
                    let end = [")"] + tag + ["\""]
                    while i < s.count, !(i + end.count <= s.count && Array(s[i..<(i + end.count)]) == end) { step() }
                    i = min(i + end.count, s.count)
                } else { skipQuoted("\"") }
                continue
            }
            if c == "'" {
                if isWord(at(i - 1)), CharacterSet.alphanumerics.contains(at(i + 1) ?? " "), at(i + 2) != "'" { step() }  // 1'000'000
                else { skipQuoted("'") }
                continue
            }
            switch c {
            case "(", "[", "{": depth += 1; step()
            case ")", "]": depth = max(0, depth - 1); step()
            case "=" where depth == 0: sawAssign = true; step()
            case ";":
                step()
                if depth == 0 { finish() }
            case "}":
                depth = max(0, depth - 1)
                step()
                guard depth == 0 else { break }
                let next = peek(i), after = at(next), follows = word(next)
                let head = text(start, i)
                if after == ";" { while i <= next { step() }; finish() }
                else if sawAssign || ["else", "catch"].contains(follows) || (follows == "while" && firstWord(head) == "do") { break }
                else if after == "," || after == ")" || after == "." || after == "(" || after == "[" { break }
                else if ["struct", "class", "enum", "union", "typedef"].contains(firstWord(head)), isWord(after) || after == "*",
                        !head.contains("(") || head.hasPrefix("enum") || head.hasPrefix("typedef") { break }  // struct A { } a;
                else { finish() }
            default: step()
            }
        }
        finish()
        return chunks

        func skipQuoted(_ quote: UnicodeScalar) {
            step()
            while i < s.count, s[i] != quote, s[i] != "\n" { if s[i] == "\\" { step() }; if i < s.count { step() } }
            if i < s.count { step() }
        }
    }

    private static func firstWord(_ text: String) -> String {
        String(text.drop { $0.isWhitespace }.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
    }

    private static func preprocessorKey(_ raw: String) -> String {
        let flat = squash(raw)
        // #if/#endif pairs must never be merged with each other.
        if flat.contains(/^# ?(include|define|undef|pragma)/) { return flat.contains(/^# ?define/) ? "d:" + flat.split(separator: " ").dropFirst().prefix(1).joined() : flat }
        return flat + UUID().uuidString
    }

    private static func squash(_ text: String) -> String {
        text.replacing(/\/\/[^\n]*|\/\*[\s\S]*?\*\//, with: " ").replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func classify(_ raw: String, line: Int) -> Chunk {
        var flat = squash(raw)
        func chunk(_ kind: Chunk.Kind, _ key: String) -> Chunk { Chunk(kind: kind, text: raw, line: line, key: key) }
        let bare = flat
        while let m = flat.prefixMatch(of: /(template ?<[^;{(]*?> ?(?=[a-z])|\[\[[^\]]*\]\] ?)/) { flat = String(flat[m.range.upperBound...]) }
        if flat.contains(/^(using|typedef|namespace|extern|static_assert|concept)\b/) {
            // Written again in another block, a type replaces the earlier one.
            if flat.hasPrefix("typedef"), let m = flat.firstMatch(of: /(\w+) ?(?:\[[^\]]*\] ?)*;$/) { return chunk(.declaration, "y:\(m.1)") }
            return chunk(.declaration, flat.hasPrefix("namespace") ? "n:" + UUID().uuidString : "u:" + bare)
        }
        if let m = flat.prefixMatch(of: /(?:struct|class|union|enum(?: class| struct)?) (\w+) ?(?:final ?)?(?::[^={;]*)?\{/) { return chunk(.declaration, "t:\(m.1)") }
        if let m = flat.wholeMatch(of: /(?:struct|class|union|enum(?: class| struct)?) (\w+) ?;/) { return chunk(.declaration, "forward:\(m.1)") }
        let words: Set = ["if", "for", "while", "do", "switch", "try", "else", "return", "case", "default", "goto", "delete", "throw", "new", "co_return", "break", "continue"]
        if words.contains(firstWord(flat)) { return chunk(.statement, "") }
        // type name(parameters) ... { body }
        if flat.hasSuffix("}"), let brace = flat.firstIndex(of: "{") {
            let head = String(flat[..<brace])
            if let m = head.firstMatch(of: /^([\w:<>,&*\s\[\]]+?[\s&*>])((?:\w+::)*~?(?:operator ?[^\s(]{1,3}(?: ?\(\))?|\w+)) ?(\(.*\))/), !head.contains(/^[^(]*=(?!=)/) || head.contains("operator") {
                if m.2 == "main" { return chunk(.main, "f:main") }
                return chunk(.declaration, "f:\(m.2)\(parameterTypes(String(m.3)))")
            }
        }
        if flat.contains(/^constexpr\b/), let m = flat.firstMatch(of: /(\w+) ?[={\[]/) { return chunk(.declaration, "v:\(m.1)") }
        if let m = flat.firstMatch(of: /^const [\w:<>, ]+? (\w+) ?= ?(?:[-\d.'a-fxA-FXuUlL]+|"[^"]*"|true|false|'[^']*');$/) { return chunk(.declaration, "v:\(m.1)") }
        // struct point p = {1, 2};
        flat = flat.replacing(/^((?:static |const )*)(?:struct|union|enum) (?=\w)/) { $0.1 }
        if let m = flat.firstMatch(of: /^(?:(?:static|const|unsigned|signed|long|short|inline|volatile) )*[A-Za-z_][\w:]*(?: ?<.*?>)?(?: (?:int|long|double|char))*[ &*]+(\w+) ?(?:=|\{|\(|\[|;|,)/), firstWord(flat) != "cout" {
            return chunk(.variable, "v:\(m.1)")
        }
        return chunk(.statement, "")
    }

    /// Parameter types without names, so f(int a) and f(int b) are the same function and f(double) is another.
    private static func parameterTypes(_ list: String) -> String {
        let inner = list.dropFirst().prefix { $0 != ")" }
        return "(" + inner.split(separator: ",").map { part in
            let type = part.split(separator: "=")[0].trimmingCharacters(in: .whitespaces)
            // "const string& name" → "const string&"; a lone word is the type itself.
            guard let m = type.firstMatch(of: /^(.*[\s&*>])(\w+)(?:\[\])?$/), !["int", "long", "char", "double", "short"].contains(String(m.2)) else { return type }
            return String(m.1).trimmingCharacters(in: .whitespaces)
        }.joined(separator: ",") + ")"
    }
}
