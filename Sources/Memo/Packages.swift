import Foundation

/// Memo's own place for packages installed from a note, so terminal blocks add to this Mac without changing what is
/// already on it. Python, Node, R, Ruby and Julia code blocks look here first and then where they always did.
final class Packages {
    static let shared = Packages()
    /// Without spaces, which many install scripts can't handle.
    var root = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Memo/packages", isDirectory: true)
    /// Where Julia keeps the packages someone added outside Memo.
    var usualJulia = NSHomeDirectory() + "/.julia"
    private let files = FileManager.default

    private func path(_ name: String) -> String { root.appendingPathComponent(name).path }
    private func isInside(_ path: String, _ folder: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }

    /// The Python to run instead of `program`: one that has all its packages, and installs new ones here.
    /// Made the first time it is needed. If that fails, `program` itself.
    func python(for program: String) -> String {
        let bin = URL(fileURLWithPath: program).deletingLastPathComponent()
        // An environment chosen in Settings is already separate from the rest, and is where its packages belong.
        if files.fileExists(atPath: bin.deletingLastPathComponent().appendingPathComponent("pyvenv.cfg").path) { return program }
        // One for each Python on this Mac, by version and place: python3.14-opt-anaconda3
        let version = URL(fileURLWithPath: program).resolvingSymlinksInPath().lastPathComponent
        let place = bin.deletingLastPathComponent().pathComponents.dropFirst().joined(separator: "-").replacing(/[^A-Za-z0-9.-]/, with: "_")
        let folder = root.appendingPathComponent("\(version)-\(place)"), made = folder.appendingPathComponent("bin/python3").path
        if files.isExecutableFile(atPath: made), files.fileExists(atPath: folder.appendingPathComponent("bin/pip").path) { return made }

        try? files.createDirectory(at: root, withIntermediateDirectories: true)
        let make = Process()
        make.executableURL = URL(fileURLWithPath: program)
        make.arguments = ["-m", "venv", "--clear", "--system-site-packages", "--without-pip", folder.path]
        make.standardOutput = FileHandle.nullDevice; make.standardError = FileHandle.nullDevice; make.standardInput = FileHandle.nullDevice
        guard (try? make.run()) != nil else { return program }
        make.waitUntilExit()
        guard make.terminationStatus == 0, files.isExecutableFile(atPath: made) else { return program }
        // pip itself comes from the Python this is based on.
        for name in ["pip", "pip3"] {
            let script = folder.appendingPathComponent("bin/\(name)").path
            try? "#!/bin/sh\nexec \"$(dirname \"$0\")/python3\" -m pip \"$@\"\n".write(toFile: script, atomically: true, encoding: .utf8)
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        }
        return made
    }

    /// The folder of R packages for the installed version of R; a package built for one version may not load in another.
    private var rLibrary: String {
        let version = URL(fileURLWithPath: "/Library/Frameworks/R.framework/Versions/Current").resolvingSymlinksInPath().lastPathComponent
        return path("R-\(version == "Current" ? "other" : version)")
    }

    /// Where code blocks find what was installed here.
    func addPlaces(to environment: inout [String: String]) {
        func prepend(_ places: [String], to name: String) {
            environment[name] = (places + [environment[name] ?? ""]).filter { !$0.isEmpty }.joined(separator: ":")
        }
        prepend([path("node/node_modules"), path("node/lib/node_modules")], to: "NODE_PATH")
        prepend([rLibrary], to: "R_LIBS")
        environment["GEM_HOME"] = path("ruby")
        // The colon at the end stands for what comes with Julia, but not for the packages someone already has, so those are named.
        // What is added goes into a list of Memo's own, one for each version.
        environment["JULIA_DEPOT_PATH"] = path("julia") + ":" + (environment["JULIA_DEPOT_PATH"] ?? usualJulia + ":")
        environment["JULIA_PROJECT"] = "@memo-v#.#"
        environment["PIP_REQUIRE_VIRTUALENV"] = "1" // pip refuses to change any other Python
        environment["PIP_DISABLE_PIP_VERSION_CHECK"] = "1"
    }

    /// Julia only refreshes the list of all packages there are in the first place it looks, and is content with an old one
    /// from another place. So Memo starts with a copy of its own.
    func prepareJulia() {
        let from = usualJulia + "/registries", to = path("julia/registries")
        guard files.fileExists(atPath: from + "/General.toml"), !files.fileExists(atPath: to + "/General.toml") else { return }
        try? files.createDirectory(atPath: to, withIntermediateDirectories: true)
        // The .toml names the other file, so it comes last.
        for name in ["General.tar.gz", "General.tar.zst", "General.toml"] { try? files.copyItem(atPath: "\(from)/\(name)", toPath: "\(to)/\(name)") }
    }

    /// Everything a terminal session needs. `python` is the one code blocks use.
    func terminalEnvironment(python: String?, tools: URL, protected: Bool) -> [String: String] {
        try? files.createDirectory(atPath: rLibrary, withIntermediateDirectories: true) // R ignores it until it exists
        try? files.createDirectory(atPath: path("node"), withIntermediateDirectories: true)
        var environment = Toolchain.shared.environment(for: "/bin/zsh")
        addPlaces(to: &environment)
        let own = [tools.path] + (python.map { [($0 as NSString).deletingLastPathComponent] } ?? []) + [path("node/node_modules/.bin"), path("node/bin"), path("ruby/bin")]
        environment["PATH"] = (own + Toolchain.shared.path).joined(separator: ":")
        if let python { environment["VIRTUAL_ENV"] = URL(fileURLWithPath: python).deletingLastPathComponent().deletingLastPathComponent().path }
        environment["MEMO_PACKAGES"] = root.path
        environment["MEMO_PROTECTED"] = protected ? "1" : nil
        // Output goes to a note, not to a window programs could draw in.
        environment["TERM"] = "dumb"
        for pager in ["PAGER", "GIT_PAGER", "MANPAGER"] { environment[pager] = "cat" }
        environment["npm_config_fund"] = "false"
        environment["npm_config_update_notifier"] = "false"
        environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        return environment
    }

    /// What a protected terminal can't write to: programs and packages already on this Mac, and the shell's settings.
    /// This guards against accidents. It isn't a wall against a program that means harm.
    func protection(python: String?) -> String {
        let home = NSHomeDirectory()
        var places = ["/opt", "/usr/local", "/Applications", "/Library"]
            + ["Applications", "Library/Python", "Library/R", ".local", ".nvm", ".pyenv", ".rbenv", ".gem", ".cargo", ".rustup", ".julia", ".juliaup", ".opam", ".conda", ".condarc", "anaconda3", "miniconda3", "miniforge3",
               ".zshrc", ".zprofile", ".zshenv", ".zlogin", ".bashrc", ".bash_profile", ".profile"].map { "\(home)/\($0)" }
        // The Python in use may be somewhere else. Its folder is two above the program: …/bin/python3
        if let python { places.append(URL(fileURLWithPath: python).deletingLastPathComponent().deletingLastPathComponent().path) }
        let own = URL(fileURLWithPath: root.path).resolvingSymlinksInPath().path
        let rules = Set(places.flatMap { [$0, URL(fileURLWithPath: $0).resolvingSymlinksInPath().path] })
            .filter { $0.split(separator: "/").count > 0 && $0 != "/usr" && $0 != home && !isInside(own, $0) }.sorted()
            .map { "(subpath \"\($0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\")" }
        return "(version 1)(allow default)(deny file-write* \(rules.joined(separator: " ")))"
    }
}
