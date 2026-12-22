import Foundation

// MARK: - Remote - SSH, fase 8: the shell of the remote terminal and the languages of the computer
// Only Foundation here (no UI): tools/ssh_test compiles this file with SSHClient.swift on a Mac and tries it
// against a real sshd.

// The remote terminal is ONE shell that stays open (the login shell, with a pseudo-terminal), like a terminal of
// VS Code: cd, export, source venv/bin/activate and python3 / node in interactive mode stay between the commands.
// How the app knows that a command ended: the prompt of the shell is a mark, GS "IDLE:" exit code ":" folder RS.
// The shell prints it every time it's ready again (also after Ctrl-C), and it's never part of a program's output.
final class RemoteShellIO: @unchecked Sendable {
    enum Phase { case starting, idle, running, closed }

    // called in order, on the thread of the connection
    let onLine: @Sendable (String) -> Void                 // a whole line of output
    let onPartial: @Sendable (String) -> Void              // text without a newline (a question: "Name: "); "" = none
    let onReady: @Sendable (Int, String) -> Void           // the shell is ready: exit code of the command, folder
    let onClosed: @Sendable () -> Void

    private let lock = NSLock()
    private var buf: [UInt8] = []
    private var phase = Phase.starting
    private var echo: [String] = []                        // the lines just sent: the terminal repeats them
    private var partialShown = false
    private var quiet: DispatchWorkItem?

    init(onLine: @escaping @Sendable (String) -> Void, onPartial: @escaping @Sendable (String) -> Void,
         onReady: @escaping @Sendable (Int, String) -> Void, onClosed: @escaping @Sendable () -> Void) {
        self.onLine = onLine
        self.onPartial = onPartial
        self.onReady = onReady
        self.onClosed = onClosed
    }

    // Typed when the shell starts (bash, zsh, sh, dash, ksh: what one of them doesn't know fails silently).
    // The line editors are turned off (the terminal repeats what is typed), then the prompt becomes the mark: last,
    // so the first mark means that everything is ready.
    static let setup = [
        "set +o emacs 2>/dev/null; set +o vi 2>/dev/null",
        "unsetopt zle prompt_cr prompt_sp 2>/dev/null; setopt prompt_subst interactive_comments 2>/dev/null",
        "trap - DEBUG 2>/dev/null; unset PROMPT_COMMAND precmd_functions preexec_functions 2>/dev/null; unset -f precmd preexec 2>/dev/null",
        "export TERM=dumb PAGER=cat GIT_PAGER=cat MANPAGER=cat PYTHON_BASIC_REPL=1 PYTHONUNBUFFERED=1; RPROMPT=''; RPS1=''; PS2=''",
        "PS1=$(printf '\\035IDLE:')'$?:$PWD'$(printf '\\036')"
    ]
    private static let mark: [UInt8] = [0x1D] + Array("IDLE:".utf8)
    private static let markEnd: UInt8 = 0x1E

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return phase == .running }

    // call it right before sending the command
    func willRun(_ command: String) {
        lock.lock()
        phase = .running
        echo = command.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        buf = []
        partialShown = false
        lock.unlock()
    }

    func handle(_ e: SSHChannelEvent) {
        switch e {
        case .stdout(let d), .stderr(let d): add(d)
        case .exit, .eof: break
        case .closed:
            lock.lock()
            let was = phase
            phase = .closed
            let rest = was == .running ? buf : []
            buf = []
            quiet?.cancel()
            lock.unlock()
            let t = RemoteShellIO.clean(rest)
            if !t.isEmpty { onLine(t) }
            if was != .closed { onClosed() }
        }
    }

    private enum Out { case line(String), partial(String), ready(Int, String) }

    private func add(_ d: [UInt8]) {
        lock.lock()
        buf += d
        var out: [Out] = []
        while true {
            if let m = RemoteShellIO.find(RemoteShellIO.mark, in: buf),
               let end = buf[m...].firstIndex(of: RemoteShellIO.markEnd) {
                let before = Array(buf[..<m])
                let text = String(decoding: buf[(m + RemoteShellIO.mark.count)..<end], as: UTF8.self)
                buf.removeSubrange(...end)
                if phase == .running {
                    var rest = before
                    takeLines(&rest, &out)
                    let t = RemoteShellIO.clean(rest)
                    if !t.isEmpty { out.append(.line(t)) }
                }
                let wasIdle = phase == .idle
                phase = .idle
                let p = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                // a second mark while nothing runs (Ctrl-C at the prompt) isn't the end of a command
                if !wasIdle { out.append(.ready(Int(p.first ?? "") ?? 0, p.count > 1 ? p[1] : "")) }
                continue
            }
            break
        }
        if phase == .running {
            takeLines(&buf, &out)
        } else if phase == .idle {
            buf = RemoteShellIO.find(RemoteShellIO.mark, in: buf) == nil && !buf.contains(0x1D) ? [] : buf
        }
        if partialShown, out.contains(where: { if case .partial = $0 { return false } else { return true } }) {
            partialShown = false
            out.insert(.partial(""), at: 0)
        }
        quiet?.cancel()
        quiet = nil
        if phase == .running, !buf.isEmpty {
            // text without a newline: a question, shown after a moment of silence
            let w = DispatchWorkItem { [weak self] in self?.showPartial() }
            quiet = w
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15, execute: w)
        }
        lock.unlock()
        for o in out {
            switch o {
            case .line(let t): onLine(t)
            case .partial(let t): onPartial(t)
            case .ready(let c, let d): onReady(c, d)
            }
        }
    }

    // the whole lines of b → out (b keeps what has no newline yet); call it with the lock
    private func takeLines(_ b: inout [UInt8], _ out: inout [Out]) {
        while let nl = b.firstIndex(of: 10) {
            let raw = Array(b[..<nl])
            // a mark that isn't complete yet stays in the buffer
            if raw.contains(0x1D) { return }
            b.removeSubrange(...nl)
            let t = RemoteShellIO.clean(raw)
            if let e = echo.first {
                echo.removeFirst()
                if t.hasSuffix(e) { continue }
            }
            out.append(.line(t))
        }
    }

    private func showPartial() {
        lock.lock()
        guard phase == .running, !buf.isEmpty, !buf.contains(0x1D), echo.isEmpty else { lock.unlock(); return }
        partialShown = true
        let t = RemoteShellIO.clean(buf)
        lock.unlock()
        onPartial(t)
    }

    static func find(_ pat: [UInt8], in b: [UInt8]) -> Int? {
        guard b.count >= pat.count else { return nil }
        var from = 0
        while let i = b[from...].firstIndex(of: pat[0]) {
            if i + pat.count > b.count { return nil }
            if Array(b[i..<(i + pat.count)]) == pat { return i }
            from = i + 1
        }
        return nil
    }

    private static let ansi = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)|\u{1B}[()][A-Z0-9]|\u{1B}[=>]")

    // One line as the screen would show it: no colors, a \r writes again from the start (progress bars), \b goes back
    static func clean(_ b: [UInt8]) -> String {
        var s = String(decoding: b, as: UTF8.self)
        if s.contains("\u{1B}") {
            s = ansi.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        // by scalars: "\r\n" is one Character in Swift
        var u = Array(s.unicodeScalars)
        while u.last == "\r" { u.removeLast() }
        if let r = u.lastIndex(of: "\r") { u.removeSubrange(...r) }
        var out = String.UnicodeScalarView()
        for c in u {
            if c == "\u{08}" { if !out.isEmpty { out.removeLast() } }
            else if c != "\u{07}" { out.append(c) }
        }
        return String(out)
    }
}

// MARK: The languages of the computer

struct RemoteTool: Equatable, Identifiable {
    let name: String            // the command: python3, gcc…
    let path: String
    let version: String         // the first line of --version ("" = not known)
    var id: String { name }

    // "3.11.2" from "Python 3.11.2", "gcc (Debian 12.2.0-14) 12.2.0"…
    var shortVersion: String {
        // "swift-driver version: 1.120.5 Apple Swift version 6.1.2"
        if name == "swift", let r = version.range(of: "Swift version [0-9.]+", options: .regularExpression) {
            return String(version[r].dropFirst("Swift version ".count))
        }
        guard let r = version.range(of: "[0-9]+(\\.[0-9]+)+", options: .regularExpression) else { return "" }
        return String(version[r])
    }
}

enum RemoteTools {
    // language → its commands, in the order in which they are looked for
    static let groups: [(String, [String])] = [
        ("Python", ["python3", "python"]), ("JavaScript", ["node", "bun", "deno"]),
        ("TypeScript", ["tsx", "ts-node", "bun", "deno", "npx"]), ("C", ["gcc", "clang", "cc"]),
        ("C++", ["g++", "clang++", "c++"]), ("Java", ["java", "javac"]), ("Kotlin", ["kotlinc", "kotlin"]),
        ("Go", ["go"]), ("Rust", ["cargo", "rustc"]), ("Swift", ["swift"]), ("C#", ["dotnet", "mcs", "mono"]),
        ("Ruby", ["ruby"]), ("PHP", ["php"]), ("Perl", ["perl"]), ("Lua", ["lua", "lua5.4", "lua5.3", "luajit"]),
        ("R", ["Rscript"]), ("Julia", ["julia"]), ("Haskell", ["runghc", "ghc"]), ("Dart", ["dart"]),
        ("Elixir", ["elixir"]), ("Erlang", ["escript"]), ("Scala", ["scala", "scala-cli"]), ("Zig", ["zig"]),
        ("Nim", ["nim"]), ("OCaml", ["ocaml"]), ("Fortran", ["gfortran"]), ("Pascal", ["fpc"]), ("D", ["rdmd"]),
        ("Crystal", ["crystal"]), ("Clojure", ["clojure"]), ("Groovy", ["groovy"]), ("Racket", ["racket"]),
        ("Scheme", ["guile"]), ("Common Lisp", ["sbcl"]), ("Tcl", ["tclsh"]), ("SQL", ["sqlite3"]),
        ("PowerShell", ["pwsh"]), ("Shell", ["bash", "zsh", "fish"]), ("Build", ["make", "cmake"])
    ]
    static var all: [String] {
        var seen = Set<String>()
        return groups.flatMap(\.1).filter { seen.insert($0).inserted }
    }

    // Run once after connecting. The ones with a slow start (a Java or BEAM machine) don't get --version;
    // on a Mac without the developer tools /usr/bin/gcc, python3… only open a window that offers to install them
    // (after an update of macOS the folder of the tools can still be there, but broken: xcrun says it).
    static let probe: String = """
    if [ "$(uname -s)" = Darwin ] && { ! xcode-select -p >/dev/null 2>&1 || ! /usr/bin/xcrun -f clang >/dev/null 2>&1; }; then stub=1; fi
    for t in \(all.joined(separator: " ")); do
      p=$(command -v "$t" 2>/dev/null) || continue
      case "$p" in /*) ;; *) continue ;; esac
      if [ -n "$stub" ]; then case "$p" in /usr/bin/python3|/usr/bin/gcc|/usr/bin/g++|/usr/bin/cc|/usr/bin/c++|/usr/bin/clang*|/usr/bin/swift|/usr/bin/make) continue ;; esac; fi
      if [ "$p" = /usr/bin/java ] || [ "$p" = /usr/bin/javac ]; then "$p" -version >/dev/null 2>&1 </dev/null || continue; fi
      case "$t" in
        go|zig) v=$("$t" version 2>&1 </dev/null | head -n 1) ;;
        lua*|tclsh) v=$("$t" -v 2>&1 </dev/null | head -n 1) ;;
        java|javac) v=$("$t" -version 2>&1 </dev/null | head -n 1) ;;
        kotlin*|scala*|elixir|escript|clojure|groovy|npx|fpc|ocaml|mono) v= ;;
        *) v=$("$t" --version 2>&1 </dev/null | grep -m 1 '[0-9]') ;;
      esac
      printf 'IDLETOOL|%s|%s|%s\\n' "$t" "$p" "$v"
    done
    printf 'IDLEOS|%s\\n' "$(uname -sm)"
    """

    // what is sent with exec: the probe in the login shell of the user, interactive, so the PATH is the one of the
    // terminal (nvm, cargo, Homebrew… are added in .zshrc / .bashrc). It's long: a terminal line on a Mac stops at 1024.
    static var probeCommand: String {
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        return "sh -c " + q("case \"$SHELL\" in */bash|*/zsh|*/ksh) s=$SHELL ;; *) s=sh ;; esac; \"$s\" -lic " + q(probe) + " </dev/null 2>/dev/null")
    }

    static func parse(_ out: String) -> (tools: [RemoteTool], os: String) {
        var tools: [RemoteTool] = []
        var os = ""
        for raw in out.split(whereSeparator: \.isNewline) {
            let l = String(raw)
            if let r = l.range(of: "IDLETOOL|") {
                let f = l[r.upperBound...].split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                guard f.count == 3 else { continue }
                tools.append(RemoteTool(name: f[0], path: f[1], version: f[2].trimmingCharacters(in: .whitespaces)))
            } else if let r = l.range(of: "IDLEOS|") {
                os = String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return (tools, os)
    }

    // MARK: Run

    enum Command: Equatable {
        case run(String)
        case missing(String)        // the language isn't installed: what was looked for ("gcc, clang or cc")
        case unknown                // no command for this kind of file
    }

    static func ext(_ f: String) -> String { (f as NSString).pathExtension.lowercased() }

    // quotes only when they are needed (the command is shown in the terminal)
    static func quote(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/+@%:=,")
        // a name that starts with "-" would be read as an option
        let t = s.hasPrefix("-") ? "./" + s : s
        if !t.isEmpty, t.unicodeScalars.allSatisfy({ safe.contains($0) }) { return t }
        return "'" + t.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // The command for a file, to run in its folder. have: the commands installed (nil = not known yet: the usual one).
    // files: every path of the folder open. text: the text of one of them (to find main).
    // custom: code-runner.executorMap of settings.json (by extension or language).
    static func command(for path: String, language: String = "", have: Set<String>?, custom: [String: String] = [:],
                        files: Set<String> = [], root: String = "", text: (String) -> String = { _ in "" }) -> Command {
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let e = ext(name)
        let f = quote(name)
        let bin = "/tmp/idle-run-$(id -u)"

        if let c = custom[e] ?? custom["." + e] ?? custom[language], !c.isEmpty {
            let full = root + "/" + path
            let absDir = dir.isEmpty ? root : root + "/" + dir
            var t = c
            var used = false
            // the longer names first: $fileName is the start of $fileNameWithoutExt
            for (k, v) in [("$fileNameWithoutExt", quote(stem)), ("$fullFileName", quote(full)), ("$fileName", f),
                           ("$dirWithoutTrailingSlash", quote(absDir)), ("$dir", quote(absDir + "/")),
                           ("$workspaceRoot", quote(root))] where t.contains(k) {
                t = t.replacingOccurrences(of: k, with: v)
                used = true
            }
            return .run(used ? t : t + " " + f)
        }

        // the first command installed, put in the text
        func first(_ names: [String], _ make: (String) -> String) -> Command {
            guard let have = have else { return .run(make(names[0])) }
            if let n = names.first(where: have.contains) { return .run(make(n)) }
            let l = names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
            return .missing(l)
        }
        // the nearest folder above the file that has this file (Cargo.toml, go.mod…): "" = the top
        func above(_ test: (String) -> Bool) -> String? {
            var d = dir
            while true {
                let pre = d.isEmpty ? "" : d + "/"
                if files.contains(where: { $0.hasPrefix(pre) && !$0.dropFirst(pre.count).contains("/") && test(String($0.dropFirst(pre.count))) }) { return d }
                if d.isEmpty { return nil }
                d = (d as NSString).deletingLastPathComponent
            }
        }
        func siblings(_ exts: Set<String>) -> [String] {
            let pre = dir.isEmpty ? "" : dir + "/"
            return files.filter { $0 != path && $0.hasPrefix(pre) && !$0.dropFirst(pre.count).contains("/") && exts.contains(ext($0)) }.sorted()
        }
        // from the folder of the file to one above it
        func up(to d: String) -> String {
            let n = dir.split(separator: "/").count - d.split(separator: "/").count
            return n <= 0 ? "." : Array(repeating: "..", count: n).joined(separator: "/")
        }
        // C / C++: the other sources of the folder that have no main()
        func parts(_ exts: Set<String>) -> String {
            let l = siblings(exts).filter { text($0).range(of: "\\bmain\\s*\\(", options: .regularExpression) == nil }
            return ([f] + l.map { quote(($0 as NSString).lastPathComponent) }).joined(separator: " ")
        }

        if ["makefile", "gnumakefile"].contains(name.lowercased()) { return first(["make"]) { $0 } }

        switch e {
        case "py", "pyw": return first(["python3", "python"]) { "\($0) -u \(f)" }
        case "js", "mjs", "cjs": return first(["node", "bun", "deno"]) { $0 == "deno" ? "deno run -A \(f)" : "\($0) \(f)" }
        case "jsx": return first(["bun", "deno"]) { $0 == "deno" ? "deno run -A \(f)" : "\($0) \(f)" }
        case "ts", "mts", "cts", "tsx":
            guard have != nil else { return .run("npx --yes tsx \(f)") }
            return first(["tsx", "ts-node", "bun", "deno", "npx"]) {
                $0 == "deno" ? "deno run -A \(f)" : $0 == "npx" ? "npx --yes tsx \(f)" : "\($0) \(f)"
            }
        case "c": return first(["gcc", "clang", "cc"]) { "\($0) \(parts(["c"])) -o \(bin) -lm && \(bin)" }
        case "cpp", "cc", "cxx", "c++":
            return first(["g++", "clang++", "c++"]) { "\($0) -std=c++17 \(parts(["cpp", "cc", "cxx", "c++"])) -o \(bin) && \(bin)" }
        case "m": return first(["clang"]) { "\($0) \(f) -framework Foundation -o \(bin) && \(bin)" }
        case "java":
            let src = text(path)
            var cls = stem
            if let r = src.range(of: "(?m)^\\s*package\\s+[\\w.]+", options: .regularExpression) {
                let pkg = src[r].split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
                if !pkg.isEmpty { cls = pkg + "." + stem }
            }
            // one file: java runs it by itself (11 and later); more files: compiled together
            if siblings(["java"]).isEmpty { return first(["java"]) { "\($0) \(f)" } }
            return first(["javac"]) { "\($0) -d \(bin)-java *.java && java -cp \(bin)-java \(quote(cls))" }
        case "kt": return first(["kotlinc"]) { "\($0) \(f) -include-runtime -d \(bin).jar && java -jar \(bin).jar" }
        case "kts": return first(["kotlinc"]) { "\($0) -script \(f)" }
        case "go": return first(["go"]) { above({ $0 == "go.mod" }) != nil && !name.hasSuffix("_test.go") ? "\($0) run ." : "\($0) run \(f)" }
        case "rs":
            if above({ $0 == "Cargo.toml" }) != nil {
                if dir.hasSuffix("src/bin") || dir == "bin" { return first(["cargo"]) { "\($0) run --bin \(quote(stem))" } }
                if (dir as NSString).lastPathComponent == "examples" { return first(["cargo"]) { "\($0) run --example \(quote(stem))" } }
                return first(["cargo"]) { "\($0) run" }
            }
            return first(["rustc"]) { "\($0) \(f) -o \(bin) && \(bin)" }
        case "swift":
            if name != "Package.swift", let d = above({ $0 == "Package.swift" }) {
                return first(["swift"]) { "\($0) run --package-path \(up(to: d))" }
            }
            return first(["swift"]) { "\($0) \(f)" }
        case "cs", "fs", "vb":
            let proj = e == "cs" ? "csproj" : e == "fs" ? "fsproj" : "vbproj"
            if let d = above({ ext($0) == proj }) { return first(["dotnet"]) { "\($0) run --project \(up(to: d))" } }
            if e == "fs" { return first(["dotnet"]) { "\($0) fsi \(f)" } }
            // a single .cs file: dotnet 10 and later, or Mono
            if let have = have, !have.contains("dotnet"), have.contains("mcs") { return .run("mcs -out:\(bin).exe \(f) && mono \(bin).exe") }
            return first(["dotnet"]) { "\($0) run \(f)" }
        case "fsx": return first(["dotnet"]) { "\($0) fsi \(f)" }
        case "sh", "bash": return first(["bash"]) { "\($0) \(f)" }
        case "zsh": return first(["zsh"]) { "\($0) \(f)" }
        case "fish": return first(["fish"]) { "\($0) \(f)" }
        case "ps1": return first(["pwsh"]) { "\($0) -File \(f)" }
        case "rb": return first(["ruby"]) { "\($0) \(f)" }
        case "php": return first(["php"]) { "\($0) \(f)" }
        case "pl": return first(["perl"]) { "\($0) \(f)" }
        case "lua": return first(["lua", "lua5.4", "lua5.3", "luajit"]) { "\($0) \(f)" }
        case "r": return first(["Rscript"]) { "\($0) \(f)" }
        case "jl": return first(["julia"]) { "\($0) \(f)" }
        case "hs": return first(["runghc"]) { "\($0) \(f)" }
        case "dart": return first(["dart"]) { "\($0) run \(f)" }
        case "ex", "exs": return first(["elixir"]) { "\($0) \(f)" }
        case "erl", "escript": return first(["escript"]) { "\($0) \(f)" }
        case "scala", "sc": return first(["scala-cli", "scala"]) { $0 == "scala-cli" ? "scala-cli run \(f)" : "scala \(f)" }
        case "zig": return first(["zig"]) { "\($0) run \(f)" }
        case "nim": return first(["nim"]) { "\($0) r --hints:off \(f)" }
        case "ml": return first(["ocaml"]) { "\($0) \(f)" }
        case "f", "for", "f90", "f95", "f03", "f08": return first(["gfortran"]) { "\($0) \(f) -o \(bin) && \(bin)" }
        case "pas", "pp": return first(["fpc"]) { "\($0) -v0 -o\(bin) \(f) && \(bin)" }
        case "d": return first(["rdmd"]) { "\($0) \(f)" }
        case "cr": return first(["crystal"]) { "\($0) run \(f)" }
        case "clj": return first(["clojure"]) { "\($0) -M \(f)" }
        case "groovy": return first(["groovy"]) { "\($0) \(f)" }
        case "rkt": return first(["racket"]) { "\($0) \(f)" }
        case "scm": return first(["guile"]) { "\($0) \(f)" }
        case "lisp", "lsp", "cl": return first(["sbcl"]) { "\($0) --script \(f)" }
        case "tcl": return first(["tclsh"]) { "\($0) \(f)" }
        case "awk": return .run("awk -f \(f)")
        case "sql": return first(["sqlite3"]) { "\($0) :memory: < \(f)" }
        default: return .unknown
        }
    }

    // is there a Run button for this file on a remote computer?
    static func canRun(_ path: String, language: String = "", custom: [String: String] = [:]) -> Bool {
        command(for: path, language: language, have: nil, custom: custom) != .unknown
    }
}
