import Foundation

/// The code side of one open note: a session per language, started when first needed and kept until the note
/// closes or sits idle, so imports and variables carry from block to block. Blocks run one at a time.
final class CodeSession {
    struct Job {
        var cell: String, language: String, code: String
        /// Run with all the note's blocks, not by itself.
        var amongAll = false
    }
    /// A language without a program on this Mac: in a few words for Run All, and with what to do about it.
    private struct Missing: Error { var short: String, help: String }
    /// The tests make minutes shorter.
    static var minute: TimeInterval = 60
    /// The session ends after this many minutes without activity; 0 is never.
    var idleMinutes = 30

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
    /// C and C++: what earlier blocks declared, and the program that is compiling or running.
    private var compiled: [String: CppProgram] = [:]
    private var programRunner: Runner?
    private static func isCompiled(_ language: String) -> Bool { language == "c" || language == "cpp" }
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
        timer = Timer.scheduledTimer(withTimeInterval: Self.minute / 2, repeats: true) { [weak self] _ in self?.checkIdle() }
    }

    var isBusy: Bool { current != nil }
    /// The languages with something loaded, for the status bar.
    var active: [String] { Toolchain.languages.filter { kernels[$0.id] != nil || compiled[$0.id] != nil }.map(\.label) }

    #if MEMO_TESTS
    var processes: [Int32] { kernels.values.map(\.runner.process.processIdentifier) + [programRunner?.process.processIdentifier].compactMap { $0 } }
    var temporaryFolder: URL { temporary }
    #endif

    func touch() { lastActivity = Date() }
    private func checkIdle() {
        guard let time = Settings.idleTime(idleMinutes), !active.isEmpty, !isBusy, Date().timeIntervalSince(lastActivity) >= Double(idleMinutes) * Self.minute else { return }
        end()
        ended?("This note's code session ended after \(time) without activity. Run your imports again to continue.")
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
            if Self.isCompiled(job.language) { try runProgram(job) } else { try runKernel(job) }
        } catch let missing as Missing {
            // Nothing went wrong in the code, so the blocks after it still run.
            if job.amongAll { post(["cell": job.cell, "type": "skipped", "text": "Not run, because \(missing.short)"]) }
            else { post(["cell": job.cell, "type": "error", "text": missing.help]); post(["cell": job.cell, "type": "done", "ok": false]) }
            current = nil
            statusChanged?()
            next()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func program(_ language: String) throws -> String {
        if let found = Toolchain.shared.find(language, in: programs) { return found }
        let info = Toolchain.language(language)!
        if let chosen = programs[info.owner ?? language], !chosen.isEmpty {
            let short = "Memo can't find \(info.label) at \(chosen)"
            throw Missing(short: short, help: "\(short). Check its location in Settings → Code.")
        }
        let short = "\(info.label) isn't installed on this Mac"
        throw Missing(short: short, help: "\(short). \(info.help)\nIf it is installed somewhere unusual, set its location in Settings → Code.")
    }

    private func runKernel(_ job: Job) throws {
        let kernel = try kernels[job.language] ?? start(job.language)
        kernel.outDone = nil; kernel.errDone = false
        let file = temporary.appendingPathComponent("block-\(job.cell)-\(UUID().uuidString)")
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
        case "javascript", "typescript": ["--no-warnings", file("kernel.mjs"), language]
        case "ruby": [file("kernel.rb")]
        case "julia": ["--startup-file=no", "--color=no", file("kernel.jl")]
        // Where the toplevel's own parts are, the libraries that come with OCaml, and opam's place for ocamlfind.
        case "ocaml": ["+compiler-libs", "+unix", "+str", ((program as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent + "/lib/toplevel"].flatMap { ["-I", $0] } + [file("kernel.ml")]
        case "sql": [SQLSession.argument]
        case "swift": [file("swift/kernel.sh"), program]
        case "terminal": ["-f", file("kernel.zsh")]
        default: ["--no-save", "--no-restore", file("kernel.R")]
        }
        var environment = Toolchain.shared.environment(for: program)
        if language == "swift" { program = "/bin/sh" }
        Packages.shared.addPlaces(to: &environment)
        if language == "r" {
            // R would run a .Rprofile in the note's folder by itself, which may have come with someone else's notes and which
            // Finder hides. Naming the person's own files, whether or not they exist, makes it look nowhere else.
            environment["R_PROFILE_USER"] = environment["R_PROFILE_USER"] ?? NSHomeDirectory() + "/.Rprofile"
            environment["R_ENVIRON_USER"] = environment["R_ENVIRON_USER"] ?? NSHomeDirectory() + "/.Renviron"
        }
        if language == "julia" || language == "terminal" { Packages.shared.prepareJulia() }
        if language == "terminal" {
            environment = Packages.shared.terminalEnvironment(python: python, tools: kernelFolder.appendingPathComponent("terminal"), protected: !terminalChangesMac)
            if !terminalChangesMac { arguments = ["-p", Packages.shared.protection(python: base), program] + arguments; program = "/usr/bin/sandbox-exec" }
        }
        if language == "terminal" || language == "ocaml" {
            // Leading its own group lets Stop reach everything a block started. The other sessions see to that themselves.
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
                let again = switch language {
                case "terminal": "Folders and variables set by earlier blocks are gone."
                case "sql": "Tables that aren't in a file are gone."
                default: "Run your imports again to continue."
                }
                fail(stopRequested ? "Stopped. The \(label(language)) session was restarted. \(again)" : "The \(label(language)) session ended unexpectedly. \(again)")
            }
            statusChanged?()
        }
        try runner.start()
        kernels[language] = kernel
        statusChanged?()
        return kernel
    }
    private func label(_ language: String) -> String { Toolchain.language(language)?.label ?? language }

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

    private func runProgram(_ job: Job) throws {
        let compiler = try program(job.language), isC = job.language == "c"
        var program = compiled[job.language] ?? CppProgram()
        compiled[job.language] = program
        let source = temporary.appendingPathComponent(isC ? "block.c" : "block.cpp"), binary = temporary.appendingPathComponent("block-\(UUID().uuidString)")
        try Data(program.source(for: job.code, cell: job.cell).utf8).write(to: source)
        let arguments = ["-std=\(isC ? "gnu17" : "c++20")", "-O1", "-fno-color-diagnostics", "-fno-caret-diagnostics", "-I", kernelFolder.appendingPathComponent("include").path, "-x", isC ? "c" : "c++",
            source.path, kernelFolder.appendingPathComponent("memo_io.c").path, "-o", binary.path]
        let environment = Toolchain.shared.environment(for: compiler)
        let compile = Runner(compiler, arguments, environment: environment, folder: workingFolder)
        var messages = Data()
        compile.onData = { _, data in messages.append(data) }
        compile.onExit = { [weak self] status, _ in
            guard let self, current?.cell == job.cell else { return }
            if stopRequested { return fail("Stopped.") }
            let text = String(decoding: messages, as: UTF8.self)
            if status != 0 { return fail(Self.compilerMessages(text, code: job.code)) }
            program.remember(job.code, cell: job.cell)
            compiled[job.language] = program
            let run = Runner(binary.path, [], environment: environment, folder: workingFolder)
            var out = FrameReader(token: UUID().uuidString), err = out
            run.onData = { [weak self] isError, data in
                for case .text(let text) in isError ? err.read(data) : out.read(data) { self?.stream(text, isError: isError, cell: job.cell) }
            }
            run.onExit = { [weak self] status, crashed in
                try? FileManager.default.removeItem(at: binary)
                guard let self, current?.cell == job.cell else { return }
                programRunner = nil
                if stopRequested { fail("Stopped.") }
                else if crashed { fail("The program crashed: \(String(cString: strsignal(status))).") }
                else if status != 0 { fail("The program ended with exit code \(status).") }
                else { finish(ok: true) }
            }
            programRunner = run
            do { try run.start() } catch { fail(error.localizedDescription) }
        }
        programRunner = compile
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
        if !ok { cancelQueue("Not run, because an earlier block stopped with an error") }
        statusChanged?()
        next()
    }
    private func cancelQueue(_ reason: String) {
        for job in queue { post(["cell": job.cell, "type": "skipped", "text": reason]) }
        queue = []
    }

    // MARK: controls

    func input(_ text: String) {
        touch()
        guard let job = current else { return }
        (Self.isCompiled(job.language) ? programRunner : kernels[job.language]?.runner)?.write(text + "\n")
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
        if Self.isCompiled(job.language) { programRunner?.signal(SIGKILL); return }
        guard let runner = kernels[job.language]?.runner else { return }
        runner.signal(SIGINT)
        // A Julia loop that does nothing else only listens when asked repeatedly.
        if job.language == "julia" { for i in 0..<10 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6 + Double(i) / 10) { [weak self] in
            if let self, stopRequested, current?.cell == job.cell { runner.signal(SIGINT) }
        } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, stopRequested, current?.cell == job.cell else { return }
            runner.signal(SIGKILL)
        }
    }

    /// Ends every language session; the next block that runs starts afresh.
    func end() {
        let cell = current?.cell
        cancelQueue("Not run")
        current = nil
        if let cell {
            post(["cell": cell, "type": "error", "text": "Stopped."])
            post(["cell": cell, "type": "done", "ok": false])
        }
        for kernel in kernels.values { kernel.runner.onExit = nil; kernel.runner.onData = nil; kernel.runner.signal(SIGKILL) }
        kernels = [:]
        programRunner?.onExit = nil
        programRunner?.signal(SIGKILL)
        programRunner = nil
        compiled = [:]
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
