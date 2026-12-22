// Memo's Swift session. Each block is compiled into a small library of its own and loaded into this program, which
// stays running, so variables, functions and types carry over. A block imports the ones before it. See ../PROTOCOL.md.
import Foundation

let token = ProcessInfo.processInfo.environment["MEMO_TOKEN"] ?? "", folder = ProcessInfo.processInfo.environment["MEMO_DIR"] ?? ""
let compiler = CommandLine.arguments[1], made = CommandLine.arguments[2]
unsetenv("MEMO_TOKEN"); unsetenv("MEMO_DIR")
setvbuf(stdout, nil, _IOLBF, 0)
setvbuf(stdin, nil, _IOLBF, 0) // so a prompt shows before the program waits for an answer
setpgid(0, 0) // so Stop also reaches programs a block started
var files = 0, blocks = 0, failed = false

// MARK: talking to Memo

func frame(_ kind: String, _ argument: String = "") {
    fflush(stdout)
    fputs("\u{1e}\(token)\t\(kind)\t\(argument)\u{1e}", stdout)
    fflush(stdout)
}
func send(_ kind: String, _ text: String) {
    files += 1
    let path = "\(folder)/swift\(files)"
    // Types are named after the block they were written in, which says nothing to a reader.
    try? text.replacingOccurrences(of: #"\bBlock\d+\."#, with: "", options: .regularExpression).write(toFile: path, atomically: false, encoding: .utf8)
    frame(kind, path)
}
func finish(_ ok: Bool) {
    fflush(stdout); fflush(stderr)
    fputs("\u{1e}\(token)\tdone\t\u{1e}", stderr)
    frame("done", ok ? "ok" : "error")
}
@_cdecl("memo_send") public func memoSend(_ kind: UnsafePointer<CChar>, _ text: UnsafePointer<CChar>) { send(String(cString: kind), String(cString: text)) }
@_cdecl("memo_failed") public func memoFailed(_ text: UnsafePointer<CChar>) { failed = true; send("error", "Uncaught error: " + String(cString: text)) }
/// The block has ended in the middle. Its code can't be returned to, so the session goes on from here.
@_cdecl("memo_end") public func memoEnd(_ ok: Bool) { finish(ok); listen() }
@_cdecl("memo_uncaught") public func memoUncaught(_ error: UnsafeRawPointer) {
    send("error", "Uncaught error: \(unsafeBitCast(error, to: (any Error).self))")
    memoEnd(false)
}

// MARK: reading code

/// The code with the insides of strings and comments blanked out, and how deep in brackets each line starts.
struct Outline {
    var lines: [String] = [], depths: [Int] = []

    init(_ code: String) {
        let s = Array(code.unicodeScalars)
        var out = String.UnicodeScalarView(), i = 0, depth = 0
        depths = [0]
        func at(_ k: Int) -> UnicodeScalar? { k < s.count ? s[k] : nil }
        func blank() { if s[i] == "\n" { out.append("\n"); depths.append(depth) } else { out.append(" ") }; i += 1 }
        /// From an opening quote to just after the closing one. Code inside \( ) may have strings of its own.
        func string() {
            var hashes = 0
            while at(i) == "#" { hashes += 1; blank() }
            let long = at(i + 1) == "\"" && at(i + 2) == "\"", quotes = long ? 3 : 1
            for _ in 0..<quotes { out.append("\""); i += 1 }
            func has(_ c: UnicodeScalar, _ n: Int, at k: Int) -> Bool { n == 0 || (k..<(k + n)).allSatisfy { at($0) == c } }
            while i < s.count {
                if !long, s[i] == "\n" { return }
                if s[i] == "\"", has("\"", quotes, at: i), has("#", hashes, at: i + quotes) {
                    for _ in 0..<quotes { out.append("\""); i += 1 }
                    for _ in 0..<hashes { blank() }
                    return
                }
                if s[i] == "\\", has("#", hashes, at: i + 1) {
                    for _ in 0...hashes { blank() }
                    if at(i) == "(" {
                        var inside = 0
                        repeat {
                            if at(i) == "(" { inside += 1 } else if at(i) == ")" { inside -= 1 }
                            if at(i) == "\"" { string() } else if i < s.count { blank() }
                        } while inside > 0 && i < s.count
                    } else if i < s.count { blank() }
                    continue
                }
                blank()
            }
        }
        while i < s.count {
            let c = s[i]
            if c == "/", at(i + 1) == "/" { while i < s.count, s[i] != "\n" { blank() }; continue }
            if c == "/", at(i + 1) == "*" {
                var inside = 0
                repeat {
                    if at(i) == "/", at(i + 1) == "*" { inside += 1; blank(); blank() }
                    else if at(i) == "*", at(i + 1) == "/" { inside -= 1; blank(); blank() }
                    else { blank() }
                } while inside > 0 && i < s.count
                continue
            }
            if c == "\"" { string(); continue }
            if c == "#" {
                var k = i
                while at(k) == "#" { k += 1 }
                if at(k) == "\"" { string(); continue }
            }
            if "([{".unicodeScalars.contains(c) { depth += 1 } else if ")]}".unicodeScalars.contains(c) { depth = max(0, depth - 1) }
            out.append(c)
            i += 1
            if c == "\n" { depths.append(depth) }
        }
        lines = String(out).components(separatedBy: "\n")
    }
}

func matches(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern), let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
}

/// Something a block declares, for the blocks after it.
struct Declaration { var kind: String, name: String, key: String }

func declarations(_ outline: Outline) -> [Declaration] {
    var found: [Declaration] = []
    let modifiers = #"^\s*((?:(?:@\w+(?:\([^)]*\))?|[a-z]+(?:\([a-z]+\))?)\s+)*?)"#
    for (i, line) in outline.lines.enumerated() where outline.depths[i] == 0 {
        guard let m = matches(modifiers + #"(func|var|let|struct|class|enum|protocol|typealias|actor|extension)\s+(\([^)]*\)|[\w`]+)(.*)$"#, line) else { continue }
        if m[1].contains("private") { continue }
        switch m[2] {
        case "extension": found.append(.init(kind: "extension", name: "", key: "extension " + m[3] + m[4].filter { !$0.isWhitespace }))
        case "func":
            // Two functions with one name but other parameters are both kept.
            var rest = m[4], next = i + 1
            while !rest.contains(")"), next < outline.lines.count { rest += outline.lines[next]; next += 1 }
            let types: [String] = matches(#"\(([^)]*)"#, rest)?[1].components(separatedBy: ",").map { (part: String) -> String in
                let sides = part.components(separatedBy: ":")
                return (sides[0].split(separator: " ").first.map(String.init) ?? "") + ":" + sides.dropFirst().joined(separator: ":").filter { !$0.isWhitespace }
            } ?? []
            found.append(.init(kind: "func", name: m[3], key: "func \(m[3])(\(types.joined(separator: ",")))"))
        case "var", "let":
            var names = m[3].trimmingCharacters(in: CharacterSet(charactersIn: "()")).components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            // var a = 1, b = 2
            var rest = m[4]
            while let inner = rest.range(of: #"[(\[{][^()\[\]{}]*[)\]}]"#, options: .regularExpression) { rest.replaceSubrange(inner, with: "") }
            for part in rest.components(separatedBy: ",").dropFirst() { if let name = matches(#"^\s*(\w+)\s*[:=]"#, part)?[1] { names.append(name) } }
            for name in names where name != "_" && !name.isEmpty { found.append(.init(kind: "var", name: name, key: name)) }
        default: found.append(.init(kind: m[2] == "actor" ? "class" : m[2], name: m[3], key: m[3]))
        }
    }
    return found
}

func isImport(_ line: String) -> Bool { matches(#"^\s*(?:@\w+\s+)*import\s+[\w.]"#, line) != nil }

/// Where the block's last statement starts, if it looks like a value to show.
func lastValue(_ outline: Outline) -> Int? {
    let filled = outline.lines.indices.filter { !outline.lines[$0].allSatisfy(\.isWhitespace) }
    for (n, i) in filled.enumerated().reversed() {
        let line = outline.lines[i].trimmingCharacters(in: .whitespaces)
        if outline.depths[i] > 0 || matches(#"^(?:[.)\]}?:&|+*/<>=]|else\b|catch\b)"#, line) != nil { continue }
        if n > 0, matches(#"(?:[-+*/%&|<>=?:,.]|\breturn)\s*$"#, outline.lines[filled[n - 1]]) != nil { continue }
        let all = outline.lines[i...].joined(separator: "\n")
        if all.contains(";") || matches(#"^(?:@|#|func|var|let|struct|class|enum|protocol|typealias|actor|extension|import|if|for|while|repeat|switch|guard|do|defer|return|throw|break|continue|private|public|fileprivate|final|indirect|static|infix|prefix|postfix|operator|precedencegroup)\b"#, line) != nil || line.hasPrefix("@") || line.hasPrefix("#") { return nil }
        // An assignment, but not a comparison or an argument in brackets.
        var flat = all
        while let inner = flat.range(of: #"[(\[{][^()\[\]{}]*[)\]}]"#, options: .regularExpression) { flat.replaceSubrange(inner, with: "") }
        return matches(#"(?:^|[^=!<>])=(?!=)|[-+*/%&|^]="#, flat) == nil || flat.contains("==") ? i : nil
    }
    return nil
}

// MARK: building

struct Built { var module: String, cell: String, declares: [Declaration] }
var earlier: [Built] = [], imports: [String] = []

/// The lines that bring in the earlier blocks. Where two of them declare the same thing, the later one is named.
func opening(_ declares: [Declaration]) -> [String] {
    let own = Set(declares.map(\.name))
    var latest: [String: (kind: String, blocks: [String: String])] = [:], places: [String: Set<String>] = [:]
    for block in earlier {
        for d in block.declares where d.kind != "extension" && !own.contains(d.name) {
            places[d.name, default: []].insert(block.module)
            if d.kind == "func", latest[d.name]?.kind == "func" { latest[d.name]!.blocks[d.key] = block.module }
            else { latest[d.name] = (d.kind, [d.key: block.module]) }
        }
    }
    var lines = earlier.map { "@testable import \($0.module)" }
    for (name, entry) in latest.sorted(by: { $0.key < $1.key }) where places[name]!.count > 1 {
        lines += Set(entry.blocks.values).sorted().map { "import \(entry.kind) \($0).\(name)" }
    }
    return lines
}

func call(_ arguments: [String]) -> (ok: Bool, text: String) {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: compiler)
    process.arguments = arguments
    process.standardOutput = pipe; process.standardError = pipe; process.standardInput = FileHandle.nullDevice
    do { try process.run() } catch { return (false, error.localizedDescription) }
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus == 0, text)
}

func compile(_ source: String, _ module: String) -> (ok: Bool, text: String) {
    let place = "\(made)/\(module)"
    do {
        try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)
        // Only a file of this name may have statements outside functions.
        try source.write(toFile: place + "/main.swift", atomically: false, encoding: .utf8)
    } catch { return (false, error.localizedDescription) }
    return call(["-swift-version", "5", "-Onone", "-wmo", "-suppress-warnings", "-diagnostic-style=llvm", "-enable-testing", "-c", place + "/main.swift",
                 "-I", made, "-module-name", module, "-emit-module", "-emit-module-path", "\(made)/\(module).swiftmodule", "-o", place + "/main.o"])
}

/// The compiler's errors, shortened to "Line 3: …" with the line itself.
func shorten(_ text: String, _ code: String) -> String {
    let source = code.components(separatedBy: "\n")
    var out: [String] = []
    for line in text.components(separatedBy: "\n") {
        guard let m = matches(#"^Block:(\d+):\d+: error: (.*)$"#, line), let number = Int(m[1]) else { continue }
        let own = source.indices.contains(number - 1) ? ": " + source[number - 1].trimmingCharacters(in: .whitespaces) : ""
        var said = "Line \(number)\(own)\n    \(m[2])"
        // Swift tells an old and a new version of a type apart, but to a reader they have the same name.
        if let same = matches(#"type '(?:Block\d+\.)?([^']+)' to .*type '(?:Block\d+\.)?\1'"#, m[2]) { said += "\n    \(same[1]) was written again after one of these was made. Run the block that makes it again." }
        if !out.contains(said) { out.append(said) }
    }
    return out.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : out.prefix(8).joined(separator: "\n")
}

func run(_ code: String, cell: String) {
    blocks += 1
    failed = false
    let outline = Outline(code), module = "Block\(blocks)", own = code.components(separatedBy: "\n")
    if outline.lines.allSatisfy({ $0.allSatisfy(\.isWhitespace) }) { return finish(true) }
    var declares = declarations(outline)
    let mine = outline.lines.filter(isImport).map { $0.trimmingCharacters(in: .whitespaces) }
    let above = (["import MemoTools"] + imports + opening(declares)).joined(separator: "\n")
    func source(_ body: String) -> String { above + "\n#sourceLocation(file: \"Block\", line: 1)\n" + body + "\n" }

    // First with its last value shown. If that isn't a value after all, as it was written.
    var body = code
    var result = (ok: false, text: "")
    if let last = lastValue(outline) {
        body = (own[..<last] + ["memoShow(" + own[last...].joined(separator: "\n"), ")"]).joined(separator: "\n")
        result = compile(source(body), module)
    }
    if !result.ok { body = code; result = compile(source(body), module) }
    guard result.ok else { send("error", shorten(result.text, code)); return finish(false) }

    let object = "\(made)/\(module)/main.o"
    if let data = FileManager.default.contents(atPath: object), data.range(of: Data("asyncMainDrainQueue".utf8)) != nil {
        // Swift ends the program after such code, so here it goes in a function. What it declares stays in the block.
        let inside = body.components(separatedBy: "\n").enumerated().map { outline.lines.indices.contains($0) && outline.depths[$0] == 0 && isImport(outline.lines[$0]) ? "" : $1 }
        let wrapped = mine.joined(separator: "\n") + "\n" + above + "\n@MainActor func memoBody() async throws {\n#sourceLocation(file: \"Block\", line: 1)\n"
            + inside.joined(separator: "\n") + "\n}\nmemoWait(memoBody)\n"
        result = compile(wrapped, module)
        guard result.ok else { send("error", shorten(result.text, code)); return finish(false) }
        declares = []
    }

    let library = "\(made)/\(module).dylib"
    result = call(["-emit-library", object, made + "/tools.o", made + "/leave.o", "-Xlinker", "-undefined", "-Xlinker", "dynamic_lookup", "-o", library])
    guard result.ok else { send("error", result.text); return finish(false) }
    guard let loaded = dlopen(library, RTLD_NOW | RTLD_GLOBAL), let start = dlsym(loaded, "main") else {
        send("error", String(cString: dlerror()))
        return finish(false)
    }
    for line in mine where !imports.contains(line) { imports.append(line) }
    if !declares.isEmpty {
        // An extension written again would clash with itself, since its members can't be told apart by block.
        let keys = Set(declares.map(\.key))
        earlier.removeAll { old in old.declares.contains { $0.kind == "extension" } && (old.cell == cell || old.declares.allSatisfy { keys.contains($0.key) }) }
        earlier.append(Built(module: module, cell: cell, declares: declares))
    }
    typealias Main = @convention(c) (Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    _ = unsafeBitCast(start, to: Main.self)(0, nil)
    finish(!failed)
}

func listen() -> Never {
    let start = "\u{1e}\(token)\trun\t"
    while let line = readLine() {
        guard line.hasPrefix(start) else { continue }
        let path = String(line.dropFirst(start.count)), parts = (path as NSString).lastPathComponent.components(separatedBy: "-")
        run((try? String(contentsOfFile: path, encoding: .utf8)) ?? "", cell: parts.count > 1 ? parts[1] : path)
    }
    _exit(0)
}
listen()
