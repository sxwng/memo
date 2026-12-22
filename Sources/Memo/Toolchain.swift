import Foundation

/// Finds the programs that run code blocks. An app opened from the Dock doesn't get the Terminal's PATH,
/// so the login shell is asked for it once at launch.
final class Toolchain {
    static let shared = Toolchain()
    private let ready = DispatchGroup()
    private var loginPath: [String] = []
    private static let fallback = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    struct Language { var id: String; var label: String; var help: String }
    static let languages = [
        Language(id: "python", label: "Python", help: "Install Python from python.org or Anaconda."),
        Language(id: "java", label: "Java", help: "Install a Java Development Kit, for example with: brew install openjdk"),
        Language(id: "cpp", label: "C++", help: "Install Apple's command line tools with: xcode-select --install"),
        Language(id: "javascript", label: "JavaScript", help: "Install Node.js from nodejs.org."),
        Language(id: "r", label: "R", help: "Install R from r-project.org."),
        Language(id: "terminal", label: "Terminal", help: ""),
    ]

    /// The ones that are programs of their own. The terminal's shell is part of macOS.
    static let installable = languages.filter { $0.id != "terminal" }
    static func language(_ id: String) -> Language? { languages.first { $0.id == id } }

    /// Where a language can be downloaded, for the setup window. C++ comes with Apple's command line tools instead.
    static let downloadPage: [String: URL] = [
        "python": URL(string: "https://www.python.org/downloads/macos/")!,
        "java": URL(string: "https://adoptium.net/")!,
        "javascript": URL(string: "https://nodejs.org/en/download")!,
        "r": URL(string: "https://cran.r-project.org/bin/macosx/")!,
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
    private func onPath(_ name: String) -> [String] { path.map { $0 + "/" + name } }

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
            let installed = ((try? FileManager.default.contentsOfDirectory(atPath: "/Library/Java/JavaVirtualMachines")) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            return first(["/opt/homebrew/opt/openjdk/bin/java", "/usr/local/opt/openjdk/bin/java"]
                + installed.map { "/Library/Java/JavaVirtualMachines/\($0)/Contents/Home/bin/java" } + onPath("java").filter { $0 != "/usr/bin/java" })
        case "javascript": return first(onPath("node"))
        case "terminal": return "/bin/zsh"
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
