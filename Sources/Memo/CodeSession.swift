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
    func closeInput() { try? input.fileHandleForWriting.close() }
    /// Sends a signal to the program, and to what it started if it leads its own group.
    func signal(_ number: Int32) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        if getpgid(pid) == pid { kill(-pid, number) } else { kill(pid, number) }
    }
}

/// The code side of one open note: a session per language, started when first needed and kept until the note
/// closes or sits idle, so imports and variables carry from block to block. Blocks run one at a time.
final class CodeSession {
    struct Job { var cell: String; var language: String; var code: String }
    static var idleLimit: TimeInterval = 30 * 60

    var send: (([[String: Any]]) -> Void)?
    var statusChanged: (() -> Void)?
    var ended: ((String) -> Void)?
    var programs: [String: String] = [:]
    /// Whether terminal blocks may change programs already on this Mac.
    var terminalChangesMac = false
    /// The note's folder, where code reads and writes files.
    var workingFolder: URL

    private(set) var queue: [Job] = []
    private(set) var current: Job?
    private var kernels: [String: Kernel] = [:]
    private var cpp = CppProgram()
    private var cppRunner: Runner?
    private var cppUsed = false
    private var started = Date()
    private var lastCell: [String: String] = [:]
    private var stopRequested = false
    private var lastActivity = Date()
    private var timer: Timer?
    private var outbox: [[String: Any]] = []
    private var sending = false
    private let temporary: URL
    private let kernelFolder: URL

    private final class Kernel {
        let runner: Runner, token: String
        var out: FrameReader, err: FrameReader
        var outDone: Bool?, errDone = false
        init(runner: Runner, token: String) {
            self.runner = runner; self.token = token
            out = FrameReader(token: token); err = FrameReader(token: token)
        }
    }

    init(workingFolder: URL, kernelFolder: URL) {
        self.workingFolder = workingFolder
        self.kernelFolder = kernelFolder
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("Memo-\(UUID().uuidString)", isDirectory: true)
        timer = Timer.scheduledTimer(withTimeInterval: min(30, Self.idleLimit / 2), repeats: true) { [weak self] _ in self?.checkIdle() }
    }

    var isBusy: Bool { current != nil }
    /// The languages with something loaded, for the status bar.
    var active: [String] { Toolchain.languages.filter { kernels[$0.id] != nil || ($0.id == "cpp" && cppUsed) }.map(\.label) }

    #if MEMO_TESTS
    var processes: [Int32] { kernels.values.map(\.runner.process.processIdentifier) + [cppRunner?.process.processIdentifier].compactMap { $0 } }
    var temporaryFolder: URL { temporary }
    #endif

    func touch() { lastActivity = Date() }
    private func checkIdle() {
        guard !active.isEmpty, !isBusy, Date().timeIntervalSince(lastActivity) >= Self.idleLimit else { return }
        end()
        ended?("This note's code session ended after 30 minutes without activity. Run your imports again to continue.")
    }

    // MARK: running

    func run(_ job: Job) {
        touch()
        queue.append(job)
        next()
    }

    private func next() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        stopRequested = false
        started = Date()
        lastCell[job.language] = job.cell
        post(["cell": job.cell, "type": "started"])
        statusChanged?()
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            if job.language == "cpp" { try runCpp(job) } else { try runKernel(job) }
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func program(_ language: String) throws -> String {
        if let found = Toolchain.shared.find(language, chosen: programs[language]) { return found }
        let info = Toolchain.languages.first { $0.id == language }!
        if let chosen = programs[language], !chosen.isEmpty { throw MemoError("Memo can't find \(info.label) at \(chosen). Check its location in Settings → Code.") }
        throw MemoError("\(info.label) isn't installed on this Mac. \(info.help)\nIf it is installed somewhere unusual, set its location in Settings → Code.")
    }

    private func runKernel(_ job: Job) throws {
        let kernel = try kernels[job.language] ?? start(job.language)
        kernel.outDone = nil; kernel.errDone = false
        let file = temporary.appendingPathComponent("block-\(UUID().uuidString)")
        // Commands are often copied with the "$ " or "% " that a terminal shows before them.
        let code = job.language == "terminal" ? job.code.replacing(/(?m)^[ \t]*[$%] +(?=\S)/, with: "") : job.code
        try Data(code.utf8).write(to: file)
        kernel.runner.write("\u{1e}\(kernel.token)\trun\t\(file.path)\n")
    }

    private func start(_ language: String) throws -> Kernel {
        var program = try program(language)
        let token = UUID().uuidString
        func file(_ name: String) -> String { kernelFolder.appendingPathComponent(name).path }
        // Packages installed from a note live apart from this Mac's own; see Packages.
        let base = language == "python" ? program : language == "terminal" ? Toolchain.shared.find("python", chosen: programs["python"]) : nil
        let python = base.map(Packages.shared.python(for:))
        if language == "python", let python { program = python }
        var arguments: [String] = switch language {
        case "python": ["-u", file("kernel.py")]
        case "java": ["--add-modules", "jdk.jshell", "-Dfile.encoding=UTF-8", file("MemoKernel.java")]
        case "javascript": ["--no-warnings", file("kernel.mjs")]
        case "terminal": ["-f", file("kernel.zsh")]
        default: ["--no-save", "--no-restore", file("kernel.R")]
        }
        var environment = Toolchain.shared.environment(for: program)
        Packages.shared.addPlaces(to: &environment)
        if language == "terminal" {
            environment = Packages.shared.terminalEnvironment(python: python, tools: kernelFolder.appendingPathComponent("terminal"), protected: !terminalChangesMac)
            if !terminalChangesMac { arguments = ["-p", Packages.shared.protection(python: base), program] + arguments; program = "/usr/bin/sandbox-exec" }
            // Leading its own group lets Stop reach everything a block started.
            arguments = ["-e", "setpgrp(0, 0); exec @ARGV", program] + arguments
            program = "/usr/bin/perl"
        }
        environment["MEMO_TOKEN"] = token
        environment["MEMO_DIR"] = temporary.path
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        let runner = Runner(program, arguments, environment: environment, folder: workingFolder)
        let kernel = Kernel(runner: runner, token: token)
        runner.onData = { [weak self, weak kernel] isError, data in
            guard let self, let kernel else { return }
            for part in isError ? kernel.err.read(data) : kernel.out.read(data) { receive(part, isError: isError, from: kernel, language: language) }
        }
        runner.onExit = { [weak self, weak kernel] _, _ in
            guard let self, let kernel, kernels[language] === kernel else { return }
            kernels[language] = nil
            if language == "terminal" { kernel.runner.endGroup() } // what it left running in the background
            if current?.language == language {
                let again = language == "terminal" ? "Folders and variables set by earlier blocks are gone." : "Run your imports again to continue."
                fail(stopRequested ? "Stopped. The \(label(language)) session was restarted. \(again)" : "The \(label(language)) session ended unexpectedly. \(again)")
            }
            statusChanged?()
        }
        try runner.start()
        kernels[language] = kernel
        statusChanged?()
        return kernel
    }
    private func label(_ language: String) -> String { Toolchain.languages.first { $0.id == language }?.label ?? language }

    private func receive(_ part: FrameReader.Part, isError: Bool, from kernel: Kernel, language: String) {
        // Output can still arrive after a block is done (a timer in JavaScript); it belongs to the last block.
        guard let cell = lastCell[language] else { return }
        switch part {
        case .text(let text): stream(isError && language == "terminal" ? text.replacingOccurrences(of: "(eval):", with: "line ") : text, isError: isError, cell: cell)
        case .frame("done", let argument):
            if isError { kernel.errDone = true } else { kernel.outDone = argument == "ok" }
            if kernel.errDone, let ok = kernel.outDone, current?.language == language { kernel.outDone = nil; finish(ok: ok) }
        case .frame(let kind, let path):
            let url = URL(fileURLWithPath: path)
            guard let data = try? Data(contentsOf: url) else { return }
            try? FileManager.default.removeItem(at: url)
            switch kind {
            case "image": post(["cell": cell, "type": "image", "src": "data:image/png;base64," + data.base64EncodedString()])
            case "html": post(["cell": cell, "type": "html", "html": String(decoding: data, as: UTF8.self)])
            default:
                var text = String(decoding: data, as: UTF8.self)
                while kind != "input", text.hasSuffix("\n") { text.removeLast() }
                if text.hasSuffix("\n") { text.removeLast() }
                post(["cell": cell, "type": kind, "text": text])
            }
        }
    }

    private func runCpp(_ job: Job) throws {
        let compiler = try program("cpp")
        cppUsed = true
        let source = temporary.appendingPathComponent("block.cpp"), binary = temporary.appendingPathComponent("block-\(UUID().uuidString)")
        try Data(cpp.source(for: job.code, cell: job.cell).utf8).write(to: source)
        let arguments = ["-std=c++20", "-O1", "-fno-color-diagnostics", "-fno-caret-diagnostics", "-I", kernelFolder.appendingPathComponent("include").path, "-x", "c++",
            source.path, kernelFolder.appendingPathComponent("memo_io.cc").path, "-o", binary.path]
        let environment = Toolchain.shared.environment(for: compiler)
        let compile = Runner(compiler, arguments, environment: environment, folder: workingFolder)
        var messages = Data()
        compile.onData = { _, data in messages.append(data) }
        compile.onExit = { [weak self] status, _ in
            guard let self, current?.cell == job.cell else { return }
            if stopRequested { return fail("Stopped.") }
            let text = String(decoding: messages, as: UTF8.self)
            if status != 0 { return fail(Self.compilerMessages(text, code: job.code)) }
            cpp.remember(job.code, cell: job.cell)
            let run = Runner(binary.path, [], environment: environment, folder: workingFolder)
            var out = FrameReader(token: UUID().uuidString), err = out
            run.onData = { [weak self] isError, data in
                for case .text(let text) in isError ? err.read(data) : out.read(data) { self?.stream(text, isError: isError, cell: job.cell) }
            }
            run.onExit = { [weak self] status, crashed in
                try? FileManager.default.removeItem(at: binary)
                guard let self, current?.cell == job.cell else { return }
                cppRunner = nil
                if stopRequested { fail("Stopped.") }
                else if crashed { fail("The program crashed: \(String(cString: strsignal(status))).") }
                else if status != 0 { fail("The program ended with exit code \(status).") }
                else { finish(ok: true) }
            }
            cppRunner = run
            do { try run.start() } catch { fail(error.localizedDescription) }
        }
        cppRunner = compile
        try compile.start()
    }

    /// The compiler's errors, shortened to "Line 3: …" with the line itself.
    static func compilerMessages(_ text: String, code: String) -> String {
        let source = code.components(separatedBy: "\n")
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            if let m = line.firstMatch(of: /^(Block|an earlier block):(\d+):\d+: (?:fatal )?error: (.*)$/) {
                let number = Int(m.2) ?? 0
                let shown = m.1 == "Block" && source.indices.contains(number - 1) ? "Line \(number): \(source[number - 1].trimmingCharacters(in: .whitespaces))" : "In an earlier block, line \(number)"
                out.append("\(shown)\n    \(m.3)")
            } else if line.hasPrefix("Undefined symbols") || line.contains("\", referenced from:") || line.hasPrefix("ld: ") { out.append(line) }
        }
        return out.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : out.prefix(8).joined(separator: "\n")
    }

    private func fail(_ message: String) {
        guard let cell = current?.cell else { return }
        post(["cell": cell, "type": "error", "text": message])
        finish(ok: false)
    }

    private func finish(ok: Bool) {
        guard let job = current else { return }
        current = nil
        touch()
        post(["cell": job.cell, "type": "done", "ok": ok, "seconds": Date().timeIntervalSince(started)])
        // After a failure the blocks waiting behind it don't run, as in Jupyter's Run All.
        if !ok { cancelQueue() }
        statusChanged?()
        next()
    }
    private func cancelQueue() {
        for job in queue {
            post(["cell": job.cell, "type": "skipped", "text": "Not run, because an earlier block stopped with an error"])
        }
        queue = []
    }

    // MARK: controls

    func input(_ text: String) {
        touch()
        guard let job = current else { return }
        (job.language == "cpp" ? cppRunner : kernels[job.language]?.runner)?.write(text + "\n")
    }

    /// Stops a block: politely first, then by ending its language session if it doesn't respond.
    func stop(_ cell: String? = nil) {
        if let cell, let waiting = queue.firstIndex(where: { $0.cell == cell }) {
            queue.remove(at: waiting)
            post(["cell": cell, "type": "skipped", "text": "Not run"])
            return
        }
        guard let job = current, cell == nil || job.cell == cell else { return }
        stopRequested = true
        if job.language == "cpp" { cppRunner?.signal(SIGKILL); return }
        guard let runner = kernels[job.language]?.runner else { return }
        runner.signal(SIGINT)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, stopRequested, current?.cell == job.cell else { return }
            runner.signal(SIGKILL)
        }
    }

    /// Ends every language session; the next block that runs starts afresh.
    func end() {
        let cell = current?.cell
        queue.forEach { post(["cell": $0.cell, "type": "skipped", "text": "Not run"]) }
        queue = []
        current = nil
        if let cell {
            post(["cell": cell, "type": "error", "text": "Stopped."])
            post(["cell": cell, "type": "done", "ok": false])
        }
        for kernel in kernels.values { kernel.runner.onExit = nil; kernel.runner.onData = nil; kernel.runner.signal(SIGKILL) }
        kernels = [:]
        cppRunner?.onExit = nil
        cppRunner?.signal(SIGKILL)
        cppRunner = nil
        cpp = CppProgram()
        cppUsed = false
        try? FileManager.default.removeItem(at: temporary)
        statusChanged?()
    }
    func close() {
        timer?.invalidate()
        send = nil; statusChanged = nil; ended = nil
        end()
    }

    // MARK: results, sent to the page a few times a second

    private func stream(_ text: String, isError: Bool, cell: String) {
        let name = isError ? "stderr" : "stdout"
        if var last = outbox.last, last["type"] as? String == "stream", last["cell"] as? String == cell, last["stream"] as? String == name, let before = last["text"] as? String {
            var joined = before + text
            if joined.utf8.count > 300_000 { joined = "… some output left out …\n" + joined.suffix(100_000) }
            last["text"] = joined
            outbox[outbox.count - 1] = last
            schedule()
        } else { post(["cell": cell, "type": "stream", "stream": name, "text": text]) }
    }
    private func post(_ event: [String: Any]) { outbox.append(event); schedule() }
    private func schedule() {
        guard !sending else { return }
        sending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self else { return }
            sending = false
            let events = outbox
            outbox = []
            if !events.isEmpty { send?(events) }
        }
    }
}
