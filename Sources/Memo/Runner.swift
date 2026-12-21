import Foundation

/// Picks Memo's frames out of a language session's output. See Resources/kernels/PROTOCOL.md.
struct FrameReader {
    enum Part: Equatable { case text(String); case frame(String, String) }
    private var pending = Data()
    private let opening: Data
    private static let rs: UInt8 = 0x1e

    init(token: String) { opening = Data([Self.rs]) + Data((token + "\t").utf8) }

    mutating func read(_ data: Data) -> [Part] {
        pending.append(data)
        var parts: [Part] = []
        while let start = pending.firstIndex(of: Self.rs) {
            let rest = pending[start...]
            if rest.count < opening.count, opening.starts(with: rest) { break } // a frame may be arriving
            guard rest.starts(with: opening) else {                            // a stray byte the program printed
                text(through: start + 1, into: &parts)
                continue
            }
            let body = rest.dropFirst(opening.count)
            guard let end = body.firstIndex(of: Self.rs) else { break }
            let fields = String(decoding: body[..<end], as: UTF8.self).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let after = Data(pending[(end + 1)...]) // taken first: text(through:) renumbers `pending`
            text(through: start, into: &parts)
            parts.append(.frame(String(fields[0]), fields.count > 1 ? String(fields[1]) : ""))
            pending = after
        }
        let end = pending.firstIndex(of: Self.rs) ?? pending.endIndex
        text(through: Self.wholeCharacters(pending[..<end], more: end == pending.endIndex), into: &parts)
        return parts
    }

    private mutating func text(through end: Data.Index, into parts: inout [Part]) {
        guard end > pending.startIndex else { return }
        parts.append(.text(String(decoding: pending[..<end], as: UTF8.self)))
        pending = Data(pending[end...])
    }

    /// Where to cut so a character split between two reads waits for its other half.
    private static func wholeCharacters(_ data: Data, more: Bool) -> Data.Index {
        guard more else { return data.endIndex }
        for back in 1...3 where data.count >= back {
            let byte = data[data.endIndex - back]
            if byte & 0xC0 == 0x80 { continue }
            let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            return length > back ? data.endIndex - back : data.endIndex
        }
        return data.endIndex
    }
}

/// A running program whose output is delivered on the main thread, in order, and then its end.
final class Runner {
    let process = Process()
    private let input = Pipe()
    var onData: ((_ isError: Bool, Data) -> Void)?
    var onExit: ((_ status: Int32, _ crashed: Bool) -> Void)?
    private var open = 3 // two streams and the process itself

    init(_ program: String, _ arguments: [String], environment: [String: String], folder: URL) {
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
    }

    func start() throws {
        let out = Pipe(), err = Pipe()
        process.standardInput = input
        process.standardOutput = out
        process.standardError = err
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.close() } }
        try process.run()
        for (pipe, isError) in [(out, false), (err, true)] {
            Thread.detachNewThread { [weak self] in
                let handle = pipe.fileHandleForReading
                while true {
                    let data = handle.availableData
                    // Waiting for the main thread here slows a program that prints without end, so it can't flood Memo.
                    DispatchQueue.main.sync { if data.isEmpty { self?.close() } else { self?.onData?(isError, data) } }
                    if data.isEmpty || self == nil { break }
                }
            }
        }
    }
    private func close() {
        open -= 1
        if open == 0 { finish() }
        // Something the program left running in the background can hold the streams open; don't wait for it.
        else if !process.isRunning { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.finish() } }
    }
    private func finish() {
        guard let done = onExit, !process.isRunning else { return }
        onExit = nil
        done(process.terminationStatus, process.terminationReason == .uncaughtSignal)
    }

    func write(_ text: String) { try? input.fileHandleForWriting.write(contentsOf: Data(text.utf8)) }
    /// Ends everything the program started, after it has ended itself. Only for one that led its own group.
    func endGroup() { kill(-process.processIdentifier, SIGKILL) }
    /// Sends a signal to the program, and to what it started if it leads its own group.
    func signal(_ number: Int32) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        if getpgid(pid) == pid { kill(-pid, number) } else { kill(pid, number) }
    }
}
