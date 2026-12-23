import Foundation

/// Finds the programs that run code blocks. An app opened from the Dock doesn't get the Terminal's PATH,
/// so the login shell is asked for it once at launch.
final class Toolchain {
    static let shared = Toolchain()
    private let ready = DispatchGroup()
    private var loginPath: [String] = []
    private static let fallback = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    struct Language {
        var id: String, label: String, help: String
        /// The language whose program also runs this one, so Settings and setup list the two together.
        var owner: String? = nil
        /// Its name where it stands for the others that its program runs too.
        var together: String? = nil
        var row: String { together ?? label }
        /// Comes with Apple's command line tools, which macOS installs by itself.
        var isApples: Bool { id == "cpp" || id == "swift" }
    }
    static let languages = [
        Language(id: "python", label: "Python", help: "Install Python from python.org or Anaconda."),
        Language(id: "java", label: "Java", help: "Install a Java Development Kit, for example with: brew install openjdk"),
        Language(id: "c", label: "C", help: "Install Apple's command line tools with: xcode-select --install", owner: "cpp"),
        Language(id: "cpp", label: "C++", help: "Install Apple's command line tools with: xcode-select --install", together: "C, C++"),
        Language(id: "javascript", label: "JavaScript", help: "Install Node.js from nodejs.org.", together: "JavaScript, TypeScript"),
        Language(id: "typescript", label: "TypeScript", help: "Install Node.js from nodejs.org.", owner: "javascript"),
        Language(id: "r", label: "R", help: "Install R from r-project.org."),
        Language(id: "sql", label: "SQL", help: ""),
        Language(id: "swift", label: "Swift", help: "Install Apple's command line tools with: xcode-select --install"),
        Language(id: "ruby", label: "Ruby", help: "Install Ruby from ruby-lang.org, or with: brew install ruby"),
        Language(id: "julia", label: "Julia", help: "Install Julia from julialang.org."),
        Language(id: "ocaml", label: "OCaml", help: "Install OCaml from ocaml.org, or with: brew install ocaml"),
        Language(id: "terminal", label: "Terminal", help: ""),
    ]

    /// The ones that need a program. The terminal's shell and SQLite are part of macOS.
    static let needing = languages.filter { $0.id != "terminal" && $0.id != "sql" }
    /// Those programs, one for each: what Settings and setup list.
    static let installable = needing.filter { $0.owner == nil }
    static func language(_ id: String) -> Language? { languages.first { $0.id == id } }

    /// Where a language can be downloaded, for the setup window. C++ and Swift come with Apple's command line tools instead.
    static let downloadPage: [String: URL] = [
        "python": URL(string: "https://www.python.org/downloads/macos/")!,
        "java": URL(string: "https://adoptium.net/")!,
        "javascript": URL(string: "https://nodejs.org/en/download")!,
        "r": URL(string: "https://cran.r-project.org/bin/macosx/")!,
        "ruby": URL(string: "https://www.ruby-lang.org/en/downloads/")!,
        "julia": URL(string: "https://julialang.org/downloads/")!,
        "ocaml": URL(string: "https://ocaml.org/install")!,
    ]

    func prepare() {
        ready.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { ready.leave() }
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-lic", "printf '\\nMEMO_PATH=%s\\n' \"$PATH\""]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if process.isRunning { process.terminate() } }
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            if let line = text.split(separator: "\n").last(where: { $0.hasPrefix("MEMO_PATH=") }) {
                loginPath = line.dropFirst("MEMO_PATH=".count).split(separator: ":").map(String.init)
            }
        }
    }

    /// The folders to look in, in order. Waits for the shell's answer if it is still on its way.
    var path: [String] {
        _ = ready.wait(timeout: .now() + 7)
        var seen = Set<String>()
        return (loginPath + Self.fallback).filter { seen.insert($0).inserted }
    }

    private func first(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    /// What a folder holds, the highest version number first.
    private func newest(in folder: String, where fits: (String) -> Bool = { _ in true }) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter(fits).sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(folder)/\($0)" }
    }
    private func onPath(_ name: String) -> [String] { path.map { $0 + "/" + name } }

    /// The program for a language, given the ones picked in Settings.
    func find(_ id: String, in programs: [String: String]) -> String? {
        let owner = Self.language(id)?.owner ?? id
        return find(owner, chosen: programs[owner])
    }

    #if MEMO_TESTS
    /// Languages the tests pretend this Mac doesn't have.
    static var hidden: Set<String> = []
    #endif

    /// The program for a language: the one picked in Settings, or the best one found.
    func find(_ id: String, chosen: String?) -> String? {
        if let chosen, !chosen.isEmpty {
            let path = (chosen as NSString).expandingTildeInPath
            return first([path])
        }
        #if MEMO_TESTS
        if Self.hidden.contains(id) { return nil }
        #endif
        let home = NSHomeDirectory()
        switch id {
        case "python":
            // Anaconda first: it comes with numpy, pandas and matplotlib.
            return first([home, "/opt"].flatMap { base in ["anaconda3", "miniconda3", "miniforge3"].map { "\(base)/\($0)/bin/python3" } }
                + onPath("python3").filter { $0 != "/usr/bin/python3" })
                // macOS's own only asks to install Apple's command line tools until they are there.
                ?? (first(["/Library/Developer/CommandLineTools/usr/bin/python3", "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]) == nil ? nil : first(["/usr/bin/python3"]))
        case "java":
            // /usr/bin/java is only a stub that asks to install Java, so it doesn't count.
            return first(["/opt/homebrew/opt/openjdk/bin/java", "/usr/local/opt/openjdk/bin/java"]
                + newest(in: "/Library/Java/JavaVirtualMachines").map { "\($0)/Contents/Home/bin/java" } + onPath("java").filter { $0 != "/usr/bin/java" })
        case "javascript": return first(onPath("node"))
        case "terminal": return "/bin/zsh"
        case "sql": return Bundle.main.executablePath // Memo itself; see SQLSession
        case "swift":
            guard first(["/Library/Developer/CommandLineTools/usr/bin/swiftc", "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"]) == nil else { return "/usr/bin/swiftc" }
            return first(onPath("swiftc").filter { $0 != "/usr/bin/swiftc" })
        case "ruby": return first(["/opt/homebrew/opt/ruby/bin/ruby", "/usr/local/opt/ruby/bin/ruby"] + onPath("ruby"))
        case "julia":
            // The ones from julialang.org first, juliaup's or an app such as Julia-1.12.app: Plots and others can't load in Homebrew's.
            return first(["\(home)/.juliaup/bin/julia"]
                + newest(in: "/Applications") { $0.hasPrefix("Julia-") && $0.hasSuffix(".app") }.map { "\($0)/Contents/Resources/julia/bin/julia" } + onPath("julia"))
        case "ocaml": return first(onPath("ocaml") + newest(in: "\(home)/.opam") { !$0.hasPrefix(".") }.map { "\($0)/bin/ocaml" })
        case "r": return first(onPath("Rscript") + ["/Library/Frameworks/R.framework/Resources/bin/Rscript"])
        case "cpp":
            guard let clang = first(["/Library/Developer/CommandLineTools/usr/bin/clang++", "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang++"] + onPath("clang++").filter { $0 != "/usr/bin/clang++" }) else { return nil }
            // Through /usr/bin the compiler also finds the macOS headers.
            return clang.hasPrefix("/Library") || clang.hasPrefix("/Applications") ? "/usr/bin/clang++" : clang
        default: return nil
        }
    }

    func environment(for program: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ([(program as NSString).deletingLastPathComponent] + path).joined(separator: ":")
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["LC_CTYPE"] = "UTF-8"
        env["NO_COLOR"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        env.removeValue(forKey: "FORCE_COLOR")
        return env
    }
}
