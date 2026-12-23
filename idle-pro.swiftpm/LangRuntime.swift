import SwiftUI
import WebKit
import CryptoKit

// MARK: - The other languages (Lua, Ruby…): one engine for all of them
//
// An interpreter compiled to WebAssembly runs in Python's page with runWasm (the same code of the C/C++ programs):
// same terminal, input, files of the folder, Stop. Its start-up script (boot.lua, boot.rb) runs the file, tells the app
// where an error is, and sends the state of every line to the debugger, which is in host.js and is the same for every
// language: breakpoints, steps, Step Back, WATCH, Debug Console. The sources are in tools/langs (pack.py puts them in the
// data sets of the app). A new language = a row here, its boot script and a few lines in runLang of host.js.

struct RunLanguage: Identifiable, Equatable {
    let id: String                      // the id of FileTypes.swift
    let name: String
    let version: String
    let exts: Set<String>
    let command: String                 // what you type in the terminal: lua file.lua
    var repl: String? = nil             // the command of the interactive mode (nil: `command` with no file)
    let about: String
    var download: LangDownload? = nil   // nil = it's in the app
}

struct LangDownload: Equatable {
    let package: String                 // the npm package with its version
    let path: String                    // the file in the package
    let file: String                    // its name in the app (and in pyapp://localhost/lang/<id>/)
    let bytes: Int64                    // on the iPad
    let sha256: String
    var transfer: String                // how much is downloaded, for the message
}

enum Languages {
    static let all: [RunLanguage] = [
        RunLanguage(id: "lua", name: "Lua", version: "5.4", exts: ["lua"], command: "lua",
                    about: "The official Lua, in the app: it works offline at once."),
        RunLanguage(id: "ruby", name: "Ruby", version: "3.4", exts: ["rb"], command: "ruby", repl: "irb",
                    about: "The official Ruby (ruby.wasm) with its standard library. No threads, processes or native gems.",
                    download: LangDownload(package: "@ruby/3.4-wasm-wasi@2.10.1", path: "dist/ruby+stdlib.wasm", file: "ruby.wasm",
                                           bytes: 30_635_497,
                                           sha256: "4b814fc9d13505ea5b4c1f3bd3a7cc7ccca137f551196b9b21f0a7caf9cc5878",
                                           transfer: "about 10 MB"))
    ]

    static func of(_ path: String) -> RunLanguage? {
        let e = Workspace.ext(path)
        return all.first { $0.exts.contains(e) }
    }
    static func isSource(_ path: String) -> Bool { of(path) != nil }
    // lua, ruby, irb: the language of a command of the terminal
    static func command(_ c: String) -> RunLanguage? { all.first { $0.command == c || $0.repl == c } }

    static func folder(_ l: RunLanguage) -> URL {
        WebAssets.root.appendingPathComponent("languages/" + l.id, isDirectory: true)
    }
    static func isInstalled(_ l: RunLanguage) -> Bool {
        guard let d = l.download else { return true }
        let u = folder(l).appendingPathComponent(d.file)
        return (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) == d.bytes
    }

    // pyapp://localhost/lang/<name>: a file of the app, or a downloaded one
    static func appFile(_ name: String) -> (Data, String)? {
        let sets = ["host.js": "LangHost", "boot.lua": "LangBootLua", "boot.rb": "LangBootRuby", "lua.wasm": "LangLua"]
        guard let set = sets[name], let d = NSDataAsset(name: set)?.data else { return nil }
        return (d, PyodideScheme.mime(name))
    }
    static func downloadedFile(_ name: String) -> URL? {
        let p = name.split(separator: "/").map(String.init)
        guard p.count == 2, let l = all.first(where: { $0.id == p[0] }), l.download?.file == p[1] else { return nil }
        return folder(l).appendingPathComponent(p[1])
    }
}

// The downloads: what is on the iPad, what is on its way
@MainActor
final class LangStore: ObservableObject {
    static let shared = LangStore()

    @Published private(set) var progress: [String: Double] = [:]        // language → 0…1 while it's downloaded
    @Published private(set) var problem: [String: String] = [:]

    var busy: Bool { !progress.isEmpty }

    // true when the language can run. log: the lines for the terminal
    func install(_ l: RunLanguage, log: @escaping (String, OutLine.Kind) -> Void) async -> Bool {
        if Languages.isInstalled(l) { return true }
        guard let d = l.download else { return true }
        guard progress[l.id] == nil else {
            log("\(l.name) is still being downloaded: run again in a moment.", .info)
            return false
        }
        progress[l.id] = 0
        problem[l.id] = nil
        log("Downloading \(l.name) \(l.version) (first time only: \(d.transfer))…", .info)
        let dest = Languages.folder(l).appendingPathComponent(d.file)
        let path = d.path.replacingOccurrences(of: "+", with: "%2B")
        var failure = "no connection"
        for base in ["https://cdn.jsdelivr.net/npm/", "https://unpkg.com/"] {
            guard let url = URL(string: base + d.package + "/" + path) else { continue }
            let loader = ClangDownloader()
            let id = l.id
            let total = Double(d.bytes)
            loader.onProgress = { n in
                let p = min(1, Double(n) / total)
                Task { @MainActor in
                    if LangStore.shared.progress[id] != nil { LangStore.shared.progress[id] = p }
                }
            }
            do {
                try await loader.fetch(url, to: dest)
                let good = await Task.detached(priority: .userInitiated) { LangStore.check(dest, d.sha256) }.value
                if good {
                    progress[l.id] = nil
                    log("\(l.name) \(l.version) is ready. From now on it works offline.", .info)
                    return true
                }
                try? FileManager.default.removeItem(at: dest)
                failure = "the file that arrived isn't the right one"
            } catch {
                failure = error.localizedDescription
            }
        }
        progress[l.id] = nil
        problem[l.id] = failure
        log("\(l.name) couldn't be downloaded: \(failure)", .err)
        return false
    }

    nonisolated static func check(_ file: URL, _ sha: String) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha
    }

    func remove(_ l: RunLanguage) {
        try? FileManager.default.removeItem(at: Languages.folder(l))
        objectWillChange.send()
    }
}

// MARK: - Python's page: the engine

extension PythonRunner {
    // A program of one of the languages. debug: the breakpoints of every file of that language ([:] = stop at the first
    // line), nil = just run. repl: the interactive mode (name is the folder's file it belongs to, or "")
    func runLanguage(_ l: RunLanguage, name: String, args: [String] = [], files: [String: String],
                     debug bps: [String: [Int]]? = nil, repl: Bool = false) {
        var o: [String: Any] = ["lang": l.id, "file": Workspace.displayName(name), "args": args, "repl": repl]
        if let b = bps { o["debug"] = ["bps": b, "first": !b.values.contains { !$0.isEmpty }] as [String: Any] }
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]),
              let j = String(data: d, encoding: .utf8) else { return }
        startPage(repl ? l.repl ?? l.command : name, files: files, script: "lang/host.js", loaded: "window.runLang",
                  debugging: bps != nil, call: "runLang(a[1], a[2], \(j));")
    }
}

// MARK: - Run, Debug and the terminal

extension ContentView {
    private func runnerFor(_ extra: TerminalSession?) -> PythonRunner { extra.map { terms.runner(for: $0) } ?? py }

    func runLanguageFile(_ n: String, _ l: RunLanguage, args: [String] = [], extra: TerminalSession? = nil,
                         echo: Bool = true, debugging: Bool = false) {
        if extra == nil { revealTerminal() }
        ws.flush()
        if echo {
            let cmd = "\(l.command) \(shellCwd)/\(n)"
            if let e = extra { e.write(localTerminalPrompt + cmd, .cmd) } else { echoCommand(cmd) }
        }
        if extra == nil { terminalTitle = l.command } else { extra?.runTitle = l.command }
        if debugging { CodingStats.shared.addDebug() } else { CodingStats.shared.addRun() }
        let runner = runnerFor(extra)
        let out = ShellOut(py: py, extra: extra)
        var bps: [String: [Int]]?
        if debugging {
            var all: [String: [Int]] = [:]
            for f in ws.names where Languages.of(f) == l {
                let lines = ws.bps(for: f)
                if !lines.isEmpty { all[f] = lines.sorted() }
            }
            bps = all
        }
        let breakpoints = bps
        Task { @MainActor in
            guard await LangStore.shared.install(l, log: { t, k in out.log(t, k) }) else {
                runner.compileFailed(file: n, line: 0, message: "\(l.name) isn't on this iPad yet")
                return
            }
            ws.loadTextFiles(forFile: n) { files in
                runner.runLanguage(l, name: n, args: args, files: files, debug: breakpoints)
            }
        }
    }

    // lua [file] [args] · ruby … · irb: with no file, the interactive mode
    func shellLanguage(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        if ["--version", "-v", "-V"].contains(args.first ?? "") {
            out.log("\(l.name) \(l.version) (WebAssembly, inside Idle Pro)", .out)
            return
        }
        if let a = args.first(where: { !$0.hasPrefix("-") }), cmd != l.repl {
            guard let rel = shellFile(cmd, a, out) else { return }
            let rest = args.firstIndex(of: a).map { Array(args[(args.index(after: $0))...]) } ?? []
            runLanguageFile(rel, l, args: rest, extra: extra, echo: false)
            return
        }
        if extra == nil { terminalTitle = cmd } else { extra?.runTitle = cmd }
        let runner = runnerFor(extra)
        Task { @MainActor in
            guard await LangStore.shared.install(l, log: { t, k in out.log(t, k) }) else { return }
            out.log(l.id == "lua" ? "os.exit() (or Stop) closes the interactive mode" : "exit (or Stop) closes the interactive mode", .info)
            ws.loadTextFiles(forFile: nil) { files in runner.runLanguage(l, name: "", files: files, repl: true) }
        }
    }
}

// MARK: - Settings › Languages › Other languages

struct LanguagesList: View {
    @ObservedObject private var store = LangStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Languages.all) { l in row(l) }
        }
    }

    private func row(_ l: RunLanguage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            FileIcon(path: "x." + (l.exts.sorted().first ?? "txt"), size: 18).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(l.name) \(l.version)").font(.system(size: 13)).foregroundStyle(VS.fg)
                Text(l.about).font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
                Text(status(l)).font(.system(size: 12)).foregroundStyle(store.problem[l.id] == nil ? VS.descFg : VS.errorFg)
            }
            Spacer(minLength: 6)
            button(l)
        }
    }

    private func status(_ l: RunLanguage) -> String {
        if let p = store.progress[l.id] { return "Downloading… \(Int(p * 100))%" }
        guard let d = l.download else { return "Included in the app" }
        let size = ByteCountFormatter.string(fromByteCount: d.bytes, countStyle: .file)
        if Languages.isInstalled(l) { return "Saved on this iPad (\(size))" }
        if let p = store.problem[l.id] { return "Not downloaded: \(p)" }
        return "Downloaded at the first Run (\(size) on the iPad)"
    }

    @ViewBuilder private func button(_ l: RunLanguage) -> some View {
        if l.download != nil {
            if store.progress[l.id] != nil {
                ProgressView().controlSize(.small)
            } else if Languages.isInstalled(l) {
                SettingsButton(title: "Remove", id: "settings.language:\(l.id)/remove", label: "Remove \(l.name) (it can be downloaded again)",
                               secondary: true) { store.remove(l) }
            } else {
                SettingsButton(title: "Download", id: "settings.language:\(l.id)/download", label: "Download \(l.name)") {
                    Task { @MainActor in _ = await store.install(l) { _, _ in } }
                }
            }
        }
    }
}

// MARK: - Suggestions while typing, for the languages other than Python
// Keywords and built-in names of the language, the members of its standard modules, the words of the file.

enum WordCompleter {
    // after a dot (or a colon in Lua): module → its functions; "" = the methods of any value
    private static let members: [String: [String: String]] = [
        "lua": [
            "string": "byte char dump find format gmatch gsub len lower match pack packsize rep reverse sub unpack upper",
            "table": "concat insert move pack remove sort unpack",
            "math": "abs acos asin atan ceil cos deg exp floor fmod huge log max maxinteger min mininteger modf pi rad random randomseed sin sqrt tan tointeger type ult",
            "io": "close input lines open output read stderr stdin stdout type write",
            "os": "clock date difftime getenv remove rename time tmpname",
            "coroutine": "close create isyieldable resume running status wrap yield",
            "utf8": "char charpattern codepoint codes len offset",
            "debug": "getinfo getlocal traceback",
            "": "byte close find flush format gmatch gsub len lines lower match read rep reverse seek sub upper write"
        ],
        "ruby": [
            "Math": "PI E sqrt cbrt sin cos tan atan atan2 exp log log2 log10 hypot",
            "File": "open read write readlines foreach exist? join basename dirname extname delete rename size",
            "Dir": "children glob mkdir exist? entries",
            "Time": "now at mktime",
            "JSON": "parse generate pretty_generate",
            "": "all? any? append capitalize ceil chars chomp class clear collect compact concat count delete delete_at delete_if detect downcase dup each each_char each_cons each_index each_key each_line each_pair each_slice each_value each_with_index each_with_object empty? even? fetch filter filter_map find find_all first flat_map flatten floor freeze group_by gsub has_key? include? index inject insert inspect is_a? join key? keys last length lines map match match? max max_by merge min min_by minmax negative? new nil? none? odd? partition pop positive? pred push reduce reject replace respond_to? reverse rjust ljust center rotate round sample scan select send shift shuffle size slice sort sort_by split squeeze start_with? end_with? step strip sub succ sum swapcase take tally tap then times to_a to_f to_h to_i to_s to_sym tr transpose truncate uniq unshift upcase upto downto values zip"
        ]
    ]
    private static let noWords: Set<String> = ["plaintext", "markdown", "csv", "tsv", "log", "json", "jsonl", "diff", "restructuredtext", "asciidoc"]

    static func lineComment(_ language: String) -> String {
        switch language {
        case "lua", "sql", "haskell": return "--"
        case "python", "ruby", "shellscript", "perl", "r", "julia", "yaml", "toml", "elixir", "makefile", "cmake",
             "dockerfile", "powershell", "ignore", "pip-requirements", "hcl", "graphql", "prisma": return "#"
        case "latex", "bibtex", "erlang": return "%"
        case "ini", "properties", "asm", "clojure": return ";"
        case "vb": return "'"
        case "fortran": return "!"
        default: return "//"
        }
    }

    static func complete(_ ns: NSString, _ cursor: Int, language: String) -> (NSRange, [Suggestion])? {
        guard cursor <= ns.length, !noWords.contains(language) else { return nil }
        if let n = AutoPair.char(ns, cursor), AutoPair.isWord(n) { return nil }
        var start = cursor
        while start > 0, let c = AutoPair.char(ns, start - 1), AutoPair.isWord(c) { start -= 1 }
        let range = NSRange(location: start, length: cursor - start)
        let prefix = ns.substring(with: range)
        if let f = prefix.first, f.isNumber { return nil }
        // not inside a comment or a string of this line
        let line = ns.lineRange(for: NSRange(location: start, length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: start - line.location))
        if before.contains(lineComment(language)) { return nil }
        for q: Character in ["\"", "'"] where before.filter({ $0 == q }).count % 2 == 1 { return nil }

        let lower = prefix.lowercased()
        func fits(_ n: String) -> Bool { n != prefix && (lower.isEmpty || n.lowercased().hasPrefix(lower)) }
        var list: [Suggestion] = []
        let last = before.last
        if last == "." || (last == ":" && language == "lua") {
            let receiver = String(before.dropLast().reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
            let table = members[language] ?? [:]
            let known = table[receiver]
            for n in (known ?? table[""] ?? "").split(separator: " ").map(String.init) where fits(n) {
                list.append(Suggestion(name: n, kind: known == nil ? .method : .function, badge: known == nil ? "method" : receiver,
                                       signature: nil, doc: nil, insertText: n))
            }
        } else {
            if prefix.isEmpty { return nil }
            if let spec = LanguageCatalog.specs[language] {
                for n in spec.builtins + spec.types where fits(n) {
                    list.append(Suggestion(name: n, kind: .function, badge: "builtin", signature: nil, doc: nil, insertText: n))
                }
                for n in spec.keywords + spec.constants where fits(n) {
                    list.append(Suggestion(name: n, kind: .keyword, badge: "keyword", signature: nil, doc: nil, insertText: n))
                }
            }
        }
        let seen = Set(list.map(\.name))
        for w in Completer.fileWords(ns, excluding: range) where fits(w) && !seen.contains(w) && !(prefix.isEmpty) {
            list.append(Suggestion(name: w, kind: .variable, badge: "in this file", signature: nil, doc: nil, insertText: w))
        }
        guard !list.isEmpty else { return nil }
        // the ones written exactly like the prefix first, then the short ones
        let exact = Dictionary(list.map { ($0.id, $0.name.hasPrefix(prefix) ? 0 : 1) }, uniquingKeysWith: { a, _ in a })
        list.sort { a, b in
            let x = exact[a.id] ?? 1
            let y = exact[b.id] ?? 1
            if x != y { return x < y }
            if a.name.count != b.name.count { return a.name.count < b.name.count }
            return a.name < b.name
        }
        return (range, Array(list.prefix(8)))
    }
}
