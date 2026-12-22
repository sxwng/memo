import Foundation
import SQLite3

/// The session behind SQL blocks: SQLite, which is part of macOS, so these run on every Mac. It is Memo itself, started
/// again with --sql and without its windows, so it can be stopped and ended like the other languages' programs.
/// The database is in memory until a block opens a file. See Resources/kernels/PROTOCOL.md.
enum SQLSession {
    static let argument = "--sql"
    static let shownRows = 500
    private static var database: OpaquePointer?
    private static var token = "", folder = "", files = 0

    struct Problem: Error { var text: String }

    static func run() -> Never {
        let environment = ProcessInfo.processInfo.environment
        token = environment["MEMO_TOKEN"] ?? ""; folder = environment["MEMO_DIR"] ?? ""
        sqlite3_open(":memory:", &database)
        signal(SIGINT) { _ in sqlite3_interrupt(SQLSession.database) } // Stop ends the query, not the session
        let start = "\u{1e}\(token)\trun\t"
        while let line = readLine() {
            guard line.hasPrefix(start) else { continue }
            var ok = true
            do { try execute((try? String(contentsOfFile: String(line.dropFirst(start.count)), encoding: .utf8)) ?? "") } catch {
                ok = false
                send("error", (error as? Problem)?.text ?? error.localizedDescription)
            }
            fputs("\u{1e}\(token)\tdone\t\u{1e}", stderr)
            frame("done", ok ? "ok" : "error")
        }
        exit(0)
    }

    private static func frame(_ kind: String, _ argument: String) {
        fputs("\u{1e}\(token)\t\(kind)\t\(argument)\u{1e}", stdout)
        fflush(stdout)
    }
    private static func send(_ kind: String, _ text: String) {
        files += 1
        let path = "\(folder)/sql\(files)"
        try? text.write(toFile: path, atomically: false, encoding: .utf8)
        frame(kind, path)
    }

    // MARK: running

    private static func execute(_ code: String) throws {
        let bytes = Array(code.utf8) + [0]
        let before = sqlite3_total_changes(database)
        var at = 0, showed = false
        while true {
            at = skipSpace(bytes, at)
            if bytes[at] == 0 { break }
            if bytes[at] == UInt8(ascii: ".") {
                let end = bytes[at...].firstIndex { $0 == 10 || $0 == 0 }!
                if try command(String(decoding: bytes[at..<end], as: UTF8.self), line: line(bytes, at)) { showed = true }
                at = end
                continue
            }
            var statement: OpaquePointer?, used = 0
            let status = bytes.withUnsafeBufferPointer { all -> Int32 in
                let start = UnsafeRawPointer(all.baseAddress! + at).assumingMemoryBound(to: CChar.self)
                var tail: UnsafePointer<CChar>?
                let status = sqlite3_prepare_v2(database, start, -1, &statement, &tail)
                used = tail.map { $0 - start } ?? 0
                return status
            }
            defer { sqlite3_finalize(statement) }
            guard status == SQLITE_OK else {
                let offset = Int(sqlite3_error_offset(database))
                throw problem(bytes, at + max(0, offset))
            }
            if statement != nil, try step(statement, bytes, at) { showed = true }
            guard used > 0 else { break }
            at += used
        }
        let changed = sqlite3_total_changes(database) - before
        if !showed, changed > 0 { send("result", changed == 1 ? "1 row changed" : "\(changed) rows changed") }
    }

    /// Runs one statement and shows its rows. False if it is one that has none to show.
    private static func step(_ statement: OpaquePointer?, _ bytes: [UInt8], _ at: Int) throws -> Bool {
        let columns = sqlite3_column_count(statement)
        var rows: [[Cell]] = [], more = false
        loop: while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if rows.count == shownRows { more = true; break loop }
                rows.append((0..<columns).map { Cell(statement, $0) })
            case SQLITE_DONE: break loop
            case SQLITE_INTERRUPT: throw Problem(text: "Stopped.")
            default: throw problem(bytes, at)
            }
        }
        guard columns > 0 else { return false }
        send("html", table((0..<columns).map { sqlite3_column_name(statement, $0).map { String(cString: $0) } ?? "" }, rows, more: more))
        return true
    }

    private static func skipSpace(_ bytes: [UInt8], _ from: Int) -> Int {
        var i = from
        while bytes[i] != 0 {
            if [9, 10, 12, 13, 32, 59].contains(bytes[i]) { i += 1 } // 59 is ;
            else if bytes[i] == 45, bytes[i + 1] == 45 { while bytes[i] != 0, bytes[i] != 10 { i += 1 } }
            else if bytes[i] == 47, bytes[i + 1] == 42 {
                i += 2
                while bytes[i] != 0, !(bytes[i] == 42 && bytes[i + 1] == 47) { i += 1 }
                if bytes[i] != 0 { i += 2 }
            } else { break }
        }
        return i
    }
    private static func line(_ bytes: [UInt8], _ at: Int) -> Int { bytes[..<min(at, bytes.count - 1)].reduce(1) { $1 == 10 ? $0 + 1 : $0 } }
    private static func problem(_ bytes: [UInt8], _ at: Int) -> Problem {
        let number = line(bytes, at), lines = String(decoding: bytes.dropLast(), as: UTF8.self).components(separatedBy: "\n")
        return Problem(text: "Line \(number): \(lines[number - 1].trimmingCharacters(in: .whitespaces))\n    \(String(cString: sqlite3_errmsg(database)))")
    }

    // MARK: the sqlite3 program's own commands that a note can use

    private static func command(_ text: String, line: Int) throws -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"';")) }
        let name = words.dropFirst().first
        switch words[0] {
        case ".open":
            guard let name else { throw Problem(text: "Line \(line): .open needs the name of a file, such as .open class.db") }
            var opened: OpaquePointer?
            guard sqlite3_open((name as NSString).expandingTildeInPath, &opened) == SQLITE_OK else {
                defer { sqlite3_close(opened) }
                throw Problem(text: "Line \(line): \(name) can't be opened: \(String(cString: sqlite3_errmsg(opened)))")
            }
            let old = database
            database = opened
            sqlite3_close_v2(old)
            return false
        case ".tables", ".schema":
            let schema = words[0] == ".schema"
            var statement: OpaquePointer?
            sqlite3_prepare_v2(database, "SELECT name, sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' AND (\(schema ? "sql IS NOT NULL" : "type IN ('table', 'view')")) ORDER BY \(schema ? "rowid" : "name")", -1, &statement, nil)
            defer { sqlite3_finalize(statement) }
            var found: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                let own = Cell(statement, 0).text
                if schema, let name, own.caseInsensitiveCompare(name) != .orderedSame { continue }
                found.append(schema ? Cell(statement, 1).text + ";" : own)
            }
            send("result", found.isEmpty ? "No tables" : found.joined(separator: "\n"))
            return true
        case ".mode", ".headers", ".header", ".width", ".nullvalue": return false // how a terminal shows rows; here it is always a table
        default: throw Problem(text: "Line \(line): \(words[0]) isn't available in SQL blocks. They have .open, .tables and .schema.")
        }
    }

    // MARK: showing rows

    struct Cell {
        enum Kind { case null, number, text }
        var kind: Kind, text: String
        init(_ statement: OpaquePointer?, _ column: Int32) {
            switch sqlite3_column_type(statement, column) {
            case SQLITE_NULL: (kind, text) = (.null, "NULL")
            case SQLITE_BLOB: (kind, text) = (.text, "\(sqlite3_column_bytes(statement, column)) bytes of data")
            case let type:
                kind = type == SQLITE_TEXT ? .text : .number
                let all = sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
                text = all.count > 2000 ? all.prefix(2000) + "…" : all
            }
        }
    }

    static func table(_ names: [String], _ rows: [[Cell]], more: Bool) -> String {
        func safe(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        // Numbers line up at the right, words at the left.
        let styles = names.indices.map { i in
            let kinds = Set(rows.map { $0[i].kind })
            return kinds.contains(.number) && !kinds.contains(.text) ? "" : " style=\"text-align:left\""
        }
        var out = "<table><thead><tr>" + zip(names, styles).map { "<th\($1)>\(safe($0))</th>" }.joined() + "</tr></thead><tbody>"
        for row in rows {
            out += "<tr>" + zip(row, styles).map { cell, style in "<td\(style)>" + (cell.kind == .null ? "<span style=\"opacity:.6\">NULL</span>" : safe(cell.text)) + "</td>" }.joined() + "</tr>"
        }
        out += "</tbody></table>"
        if rows.isEmpty { out += "<p style=\"opacity:.7\">No rows</p>" }
        if more { out += "<p style=\"opacity:.7\">Only the first \(shownRows) rows are shown.</p>" }
        return out
    }
}
