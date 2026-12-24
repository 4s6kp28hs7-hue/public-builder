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
    var repl: String? = nil             // the command of the interactive mode (nil: `command` with no file, "": there isn't one)
    let about: String
    var download: LangDownload? = nil   // nil = it's in the app
}

struct LangDownload: Equatable {
    struct File: Equatable {
        let path: String                // in the package
        let name: String                // in the app (and in pyapp://localhost/lang/<id>/)
        let bytes: Int64                // on the iPad
        let sha256: String
        var urls: [String] = []         // where it is, when it isn't a file inside the package
    }
    let package: String                 // the npm package with its version
    let files: [File]
    var transfer: String                // how much is downloaded, for the message
    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

enum Languages {
    static let all: [RunLanguage] = [
        RunLanguage(id: "lua", name: "Lua", version: "5.4", exts: ["lua"], command: "lua",
                    about: "The official Lua, in the app: it works offline at once."),
        RunLanguage(id: "ruby", name: "Ruby", version: "3.4", exts: ["rb"], command: "ruby", repl: "irb",
                    about: "The official Ruby (ruby.wasm) with its standard library. No threads, processes or native gems.",
                    download: LangDownload(package: "@ruby/3.4-wasm-wasi@2.10.1", files: [
                        .init(path: "dist/ruby+stdlib.wasm", name: "ruby.wasm", bytes: 30_635_497,
                              sha256: "4b814fc9d13505ea5b4c1f3bd3a7cc7ccca137f551196b9b21f0a7caf9cc5878")
                    ], transfer: "about 10 MB")),
        RunLanguage(id: "java", name: "Java", version: "25", exts: ["java"], command: "java", repl: "",
                    about: "The compiler of OpenJDK (javac) with TeaVM. Most of java.lang, java.util, java.io, java.time and java.util.concurrent; no Swing, JavaFX or network.",
                    download: LangDownload(package: "@live-codes/java-wasm@0.1.0", files: [
                        .init(path: "dist/teavm/compiler.wasm", name: "compiler.wasm", bytes: 5_459_727, sha256: "bad2b9856e263d185d09bb377daa85f25a09598da8b2854111e3db5358dc3dc8"),
                        .init(path: "dist/teavm/compiler.wasm-runtime.js", name: "compiler.wasm-runtime.js", bytes: 16_781, sha256: "4709a64b0b979090bb14999720576d614f13127932109ea3c9638154c04887cc"),
                        .init(path: "dist/teavm/compile-classlib-teavm.bin", name: "compile-classlib-teavm.bin", bytes: 221_666, sha256: "2148f03d1ff554c8114d434cb826d4c4abad9d898df82f9115daa6ac1be16dba"),
                        .init(path: "dist/teavm/runtime-classlib-teavm.bin", name: "runtime-classlib-teavm.bin", bytes: 2_367_751, sha256: "f677a5f6a2e9daa94a1438982737e7778777cf23ec93eca303e49aa9dee45a16")
                    ], transfer: "about 5 MB")),
        RunLanguage(id: "go", name: "Go", version: "1.26", exts: ["go"], command: "go", repl: "",
                    about: "The official compiler with the whole standard library, goroutines, go test and gofmt. The packages of your folder (go.mod) work; it can't download modules, and there is no network or cgo.",
                    download: LangDownload(package: "@wasm-oj/toolchain-go@0.2.1", files: [
                        .init(path: "assets/go-1.26.5-wasip1.webc.gz.bin", name: "tools.gz.bin", bytes: 12_412_445,
                              sha256: "70a7e359884b09b2e1a622d6ac5cd6e31c334aab519e6dd80dff5e040a9e09e4"),
                        .init(path: "assets/go-1.26.5-wasip1.stdlib.gz.bin", name: "stdlib.gz.bin", bytes: 29_300_578,
                              sha256: "aeffc384fdc624544f174ba5fc3c22395717fdbc3c4387d677d20855b6be80d8")
                    ], transfer: "about 42 MB")),
        RunLanguage(id: "csharp", name: "C#", version: "14", exts: ["cs"], command: "dotnet", repl: "csi",
                    about: ".NET 10 with Roslyn, the official compiler: the whole standard library, async, projects (.csproj). No NuGet packages, network, windows (WinForms, WPF) or threads at the same time.",
                    download: LangDownload(package: "@live-codes/blazor-wasm@0.1.1", files: [
                        .init(path: "", name: "net.tgz", bytes: 23_020_231, sha256: "4b90174a671407f317734fd76161f12c26fb157973e699ae475d82330ec767e6",
                              urls: ["https://registry.npmjs.org/@live-codes/blazor-wasm/-/blazor-wasm-0.1.1.tgz",
                                     "https://registry.yarnpkg.com/@live-codes/blazor-wasm/-/blazor-wasm-0.1.1.tgz"])
                    ], transfer: "about 23 MB")),
        RunLanguage(id: "php", name: "PHP", version: "8.5", exts: ["php"], command: "php",
                    about: "The official PHP, in the app: it works offline at once. With SQLite (PDO), mbstring, JSON, dates, sessions; no web server, network, MySQL or fibers."),
        RunLanguage(id: "perl", name: "Perl", version: "5.42", exts: ["pl", "pm"], command: "perl",
                    about: "The official Perl, in the app: it works offline at once. With its library (List::Util, POSIX, Data::Dumper, JSON::PP, Storable, Encode, Time::Piece, Test::More…); no modules of CPAN, processes or network."),
        RunLanguage(id: "r", name: "R", version: "4.6", exts: ["r"], command: "Rscript", repl: "R",
                    about: "The official R (webR) with its standard packages: stats, graphics, utils, datasets, methods, grid. Plots open in the window of the plots. No packages of CRAN or network.",
                    download: LangDownload(package: "webr@0.6.1", files: rFiles, transfer: "about 11 MB")),
        RunLanguage(id: "zig", name: "Zig", version: "0.17", exts: ["zig"], command: "zig", repl: "",
                    about: "The official compiler with LLVM and the whole standard library, zig test and zig fmt. The other .zig files of the folder work; no packages, zig build, threads or network.",
                    download: LangDownload(package: "@ai-ecoverse/wasi-zig@0.17.1-2", files: [
                        .init(path: "", name: "zig.tgz", bytes: 36_731_999, sha256: "233344df093ebdd77b006c571ee55e1176d7e91164161b02a1ad00c9250e9e87",
                              urls: ["https://registry.npmjs.org/@ai-ecoverse/wasi-zig/-/wasi-zig-0.17.1-2.tgz",
                                     "https://registry.yarnpkg.com/@ai-ecoverse/wasi-zig/-/wasi-zig-0.17.1-2.tgz"])
                    ], transfer: "about 37 MB"))
    ]
    // what R needs of the webr package (the help pages and the maps stay out)
    private static let rFiles: [LangDownload.File] = [
        .init(path: "dist/R.js", name: "R.js", bytes: 785_875, sha256: "58859bae11bace1b95082d6de348b4501865df97fd48cf18c5eb66a9c665f44a"),
        .init(path: "dist/R.wasm", name: "R.wasm", bytes: 18_653_928, sha256: "8111f2043558ffccd1f5230786c34405b000936e02da4847373d15229449fdb6"),
        .init(path: "dist/libRblas.so", name: "libRblas.so", bytes: 384_530, sha256: "e1d923dc48c5161ed7fea282001d9f6ae9187776ea4adef9c5fb130eec271d9c"),
        .init(path: "dist/libRlapack.so", name: "libRlapack.so", bytes: 1_895_617, sha256: "3de3362ba5bacf43fd635e67c2fa5021177e7c77b0d609df4e2c29df6ce8e488"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/libs.data.gz", name: "libs.data.gz", bytes: 1_567_768, sha256: "c79f9d92b491c17b895895d56743caee77f9f1f46847eb5a9e248800ef427d0c"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/libs.js.metadata", name: "libs.json", bytes: 103, sha256: "f0c76b3d22c74e1d020879e1852d577a8ad5a2f6b10ace2e2af89356976be8e5"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/afm.data.gz", name: "afm.data.gz", bytes: 953_823, sha256: "18f04a01f874c083bd9c16709d01ef0fcc8efc0f55a56ce2d63d69d5b23e2e22"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/afm.js.metadata", name: "afm.json", bytes: 6_816, sha256: "3e88061dfecc14c6cd1386be85d4fef59fe1f964312db41903e471ed74e7cf02"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/enc.data.gz", name: "enc.data.gz", bytes: 4_263, sha256: "a3eb7426cb6735533b5458e760da523a22bc3afab9d26b4d3470294b24fb4d98"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/enc.js.metadata", name: "enc.json", bytes: 960, sha256: "fd6fb479b499da19fe442318ac147bdda2557a087ff19acda5a220fbe6686617"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/fonts.data.gz", name: "fonts.data.gz", bytes: 273_155, sha256: "78f25175726a7d4cd5d0d294f8d49f22b9a091f42b10dc023e3c249d73f72eee"),
        .init(path: "dist/vfs/usr/lib/R/library/grDevices/fonts.js.metadata", name: "fonts.json", bytes: 352, sha256: "a59f1e81fa5a21f6b6fb91b6a51ad9944cff3283d5891c9427a3702573b6d65c"),
        .init(path: "dist/vfs/usr/lib/R/share.data.gz", name: "share.data.gz", bytes: 380_353, sha256: "fa808a43bff18d8a959a4f61db5348d3dd84c2413382aa37b7b49068fb45735f"),
        .init(path: "dist/vfs/usr/lib/R/share.js.metadata", name: "share.json", bytes: 46_073, sha256: "3ccaab3b787ae8e377bb56fad19764772e6f1ddf90d47f10fbaef58921c7e9e2"),
        .init(path: "dist/vfs/usr/share/fonts/NotoSans-Regular.ttf", name: "NotoSans-Regular.ttf", bytes: 431_364, sha256: "f3961a9cde016d41a4879aecda1474d3a36d6bf54fa0e4643de029cc2248b0e8"),
        .init(path: "dist/vfs/usr/share/fonts/NotoSans-Bold.ttf", name: "NotoSans-Bold.ttf", bytes: 432_376, sha256: "87cb2d84472a7d66da659ee47b6cdb9552326e8c128245231f191b6ac72529d9"),
        .init(path: "dist/vfs/usr/share/fonts/NotoSans-Italic.ttf", name: "NotoSans-Italic.ttf", bytes: 446_880, sha256: "678288f868807d4d64a6f3b51466871d117d915780381ce9d0ed4b3bcbd06d37"),
        .init(path: "dist/vfs/usr/share/fonts/NotoSansMono-Regular.ttf", name: "NotoSansMono-Regular.ttf", bytes: 388_660, sha256: "87f8ce0522a6c99b743ee5fc75b4073cfdd575639119672828b7b9944b65b4f4")
    ]

    static func of(_ path: String) -> RunLanguage? {
        let e = Workspace.ext(path)
        return all.first { $0.exts.contains(e) }
    }
    static func isSource(_ path: String) -> Bool { of(path) != nil }
    static func isScript(_ path: String) -> Bool { ["js", "mjs", "cjs"].contains(Workspace.ext(path)) || TSHost.isTS(path) }
    // the files that the debugger can run
    static func canDebug(_ path: String) -> Bool { Workspace.isPython(path) || isSource(path) || isScript(path) || CBuild.isSource(path) }
    static let debugNames = "Python, JavaScript, TypeScript, C, C++, " + all.map(\.name).joined(separator: ", ")
    // lua, ruby, irb: the language of a command of the terminal
    static func command(_ c: String) -> RunLanguage? {
        all.first { $0.command == c || $0.repl == c || (c == "javac" && $0.id == "java") || (c == "gofmt" && $0.id == "go") || (c == "csc" && $0.id == "csharp") }
    }

    static func folder(_ l: RunLanguage) -> URL {
        WebAssets.root.appendingPathComponent("languages/" + l.id, isDirectory: true)
    }
    static func isInstalled(_ l: RunLanguage) -> Bool {
        guard let d = l.download else { return true }
        return d.files.allSatisfy { has($0, l) }
    }
    static func has(_ f: LangDownload.File, _ l: RunLanguage) -> Bool {
        let u = folder(l).appendingPathComponent(f.name)
        return (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) == f.bytes
    }

    // pyapp://localhost/lang/<name>: a file of the app, or a downloaded one
    static func appFile(_ name: String) -> (Data, String)? {
        let sets = ["host.js": "LangHost", "boot.lua": "LangBootLua", "boot.rb": "LangBootRuby", "lua.wasm": "LangLua", "java.bin": "LangJava", "go.bin": "LangGo",
                    "php.wasm.gz": "LangPHP", "cs.bin": "LangCSharp", "perl.bin": "LangPerl", "boot.pl": "LangBootPerl", "boot.R": "LangBootR", "zig.bin": "LangZig"]
        guard let set = sets[name], let d = NSDataAsset(name: set)?.data else { return nil }
        return (d, PyodideScheme.mime(name))
    }
    static func downloadedFile(_ name: String) -> URL? {
        let p = name.split(separator: "/").map(String.init)
        guard p.count == 2, let l = all.first(where: { $0.id == p[0] }), l.download?.files.contains(where: { $0.name == p[1] }) == true else { return nil }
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
        let total = Double(d.bytes)
        var before: Int64 = 0
        for f in d.files {
            if !Languages.has(f, l), let why = await fetch(f, of: l, package: d.package, before: before, total: total) {
                progress[l.id] = nil
                problem[l.id] = why
                log("\(l.name) couldn't be downloaded: \(why)", .err)
                return false
            }
            before += f.bytes
        }
        progress[l.id] = nil
        log("\(l.name) \(l.version) is ready. From now on it works offline.", .info)
        return true
    }

    // One file of a language; nil when it's in its place, or what went wrong
    private func fetch(_ f: LangDownload.File, of l: RunLanguage, package: String, before: Int64, total: Double) async -> String? {
        let dest = Languages.folder(l).appendingPathComponent(f.name)
        let path = f.path.replacingOccurrences(of: "+", with: "%2B")
        var failure = "no connection"
        let places = f.urls.isEmpty ? ["https://cdn.jsdelivr.net/npm/", "https://unpkg.com/"].map { $0 + package + "/" + path } : f.urls
        for place in places {
            guard let url = URL(string: place) else { continue }
            let loader = ClangDownloader()
            let id = l.id
            loader.onProgress = { n in
                let p = min(1, Double(before + n) / total)
                Task { @MainActor in
                    if LangStore.shared.progress[id] != nil { LangStore.shared.progress[id] = p }
                }
            }
            do {
                try await loader.fetch(url, to: dest)
                let good = await Task.detached(priority: .userInitiated) { LangStore.check(dest, f.sha256) }.value
                if good { return nil }
                try? FileManager.default.removeItem(at: dest)
                failure = "the file that arrived isn't the right one"
            } catch {
                failure = error.localizedDescription
            }
        }
        return failure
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
    // JavaScript and TypeScript in the debugger (tools/langs/js.part.js): bps of every .js and .ts file
    func debugScript(_ name: String, files: [String: String], bps: [String: [Int]]) {
        let o: [String: Any] = ["lang": "javascript", "file": Workspace.displayName(name),
                                "debug": ["bps": bps, "first": !bps.values.contains { !$0.isEmpty }] as [String: Any]]
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]),
              let j = String(data: d, encoding: .utf8) else { return }
        startPage(name, files: files, script: "lang/host.js", loaded: "window.runLang", debugging: true, call: "runLang(a[1], a[2], \(j));")
    }

    // A C or C++ program made by clang with the debugger's options (tools/langs/c.part.js)
    func debugWasm(_ wasm: Data, name: String, files: [String: String], bps: [String: [Int]]) {
        let conf: [String: Any] = ["bps": bps, "first": !bps.values.contains { !$0.isEmpty }]
        guard let d = try? JSONSerialization.data(withJSONObject: [Workspace.displayName(name), conf] as [Any], options: [.withoutEscapingSlashes]),
              let j = String(data: d, encoding: .utf8) else { return }
        startPage(name, files: files, script: "lang/host.js", loaded: "window.debugC", debugging: true,
                  call: "const n = \(j); debugC(\"\(wasm.base64EncodedString())\", a[1], a[2], n[0], [], n[1]);")
    }

    // A program of one of the languages. debug: the breakpoints of every file of that language ([:] = stop at the first
    // line), nil = just run. repl: the interactive mode (name is the folder's file it belongs to, or "")
    func runLanguage(_ l: RunLanguage, name: String, args: [String] = [], files: [String: String],
                     debug bps: [String: [Int]]? = nil, repl: Bool = false, check: Bool = false, more: [String: Any] = [:]) {
        var o: [String: Any] = ["lang": l.id, "file": Workspace.displayName(name), "args": args, "repl": repl, "check": check]
        o.merge(more) { _, new in new }
        if let b = bps { o["debug"] = ["bps": b, "first": !b.values.contains { !$0.isEmpty }] as [String: Any] }
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]),
              let j = String(data: d, encoding: .utf8) else { return }
        startPage(repl ? l.repl ?? l.command : name, files: files, script: "lang/host.js", loaded: "window.runLang",
                  debugging: bps != nil, call: "runLang(a[1], a[2], \(j));")
    }

    // gofmt and zig fmt for Format Document: the new text, or an error (for Go there is nothing to download, it's in the app)
    func formatCode(_ text: String, zig: Bool, done: @escaping (String?, String) -> Void) {
        if zig, let l = Languages.all.first(where: { $0.id == "zig" }), !Languages.isInstalled(l) {
            done(nil, "Zig isn't on this iPad yet: run a .zig file (or Settings › Languages), then format again.")
            return
        }
        guard ready, !running else { done(nil, "Python is busy or still loading: try again in a moment."); return }
        let js = """
        if (!window.zigFormatText) await new Promise(function (ok, no) {
          const s = document.createElement('script');
          s.src = 'pyapp://localhost/lang/host.js';
          s.onload = ok;
          s.onerror = no;
          document.head.appendChild(s);
        });
        return await (zig ? window.zigFormatText(text) : window.goFormatText(text));
        """
        webView.callAsyncJavaScript(js, arguments: ["text": text, "zig": zig], in: nil, in: .page) { r in
            var parts: [String] = []
            if case .success(let v) = r { parts = v as? [String] ?? [] }
            guard parts.count == 2 else { done(nil, "The file couldn't be formatted."); return }
            if parts[1].isEmpty { done(parts[0], "") } else { done(nil, (zig ? "zig fmt: " : "gofmt: ") + parts[1]) }
        }
    }
}

// MARK: - Run, Debug and the terminal

extension ContentView {
    private func runnerFor(_ extra: TerminalSession?) -> PythonRunner { extra.map { terms.runner(for: $0) } ?? py }

    // the breakpoints of every file of a kind: the debugger goes from one file to another
    func allBreakpoints(_ of: (String) -> Bool) -> [String: [Int]] {
        var all: [String: [Int]] = [:]
        for f in ws.names where of(f) {
            let lines = ws.bps(for: f)
            if !lines.isEmpty { all[f] = lines.sorted() }
        }
        return all
    }

    // Debug on a .js or .ts file
    func debugScriptFile(_ n: String) {
        revealTerminal()
        ws.flush()
        let ts = TSHost.isTS(n)
        echoCommand("node --inspect-brk \(ts ? "-r ts-node/register " : "")\(shellCwd)/\(n)")
        terminalTitle = ts ? "ts-node" : "node"
        CodingStats.shared.addDebug()
        let bps = allBreakpoints { Languages.isScript($0) }
        let p = py
        ws.loadTextFiles(forFile: n) { files in p.debugScript(n, files: files, bps: bps) }
    }

    func runLanguageFile(_ n: String, _ l: RunLanguage, args: [String] = [], extra: TerminalSession? = nil,
                         echo: Bool = true, debugging: Bool = false, check: Bool = false, more: [String: Any] = [:]) {
        if extra == nil { revealTerminal() }
        ws.flush()
        var args = args
        // a file of tests runs all the tests of its folder, like go test -v
        let goTest = l.id == "go" && n.hasSuffix("_test.go")
        if goTest && more.isEmpty && args.isEmpty { args = ["-v"] }
        let programArgs = args
        if echo {
            let verb = l.id == "go" ? (goTest ? "go test -v" : "go run") : l.id == "csharp" ? "dotnet run" : l.id == "zig" ? "zig run" : l.command
            let cmd = "\(verb) \(shellCwd)/\(n)"
            if let e = extra { e.write(localPrompt(e) + cmd, .cmd) } else { echoCommand(cmd) }
        }
        if extra == nil { terminalTitle = l.command } else { extra?.runTitle = l.command }
        if debugging { CodingStats.shared.addDebug() } else { CodingStats.shared.addRun() }
        let runner = runnerFor(extra)
        let out = ShellOut(py: py, extra: extra)
        let breakpoints: [String: [Int]]? = debugging ? allBreakpoints { Languages.of($0) == l } : nil
        Task { @MainActor in
            guard await LangStore.shared.install(l, log: { t, k in out.log(t, k) }) else {
                runner.compileFailed(file: n, line: 0, message: "\(l.name) isn't on this iPad yet")
                return
            }
            ws.loadTextFiles(forFile: l.id == "go" ? goModule(n) : ["csharp", "php", "perl", "r"].contains(l.id) ? wholeProject(n) : n) { files in
                runner.runLanguage(l, name: n, args: programArgs, files: files, debug: breakpoints, check: check, more: more)
            }
        }
    }

    // java File.java [args], java Class [args] (its file) · javac File.java: only the errors. The program is made in memory,
    // so there are no .class files
    private func shellJava(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        guard let i = args.firstIndex(where: { !$0.hasPrefix("-") }) else {
            out.log(cmd == "javac" ? "usage: javac File.java (shows the errors; java File.java runs it)" : "usage: java File.java [arguments]", .err)
            return
        }
        var name = args[i]
        if !name.hasSuffix(".java") { name = name.replacingOccurrences(of: ".", with: "/") + ".java" }
        guard let rel = shellFile(cmd, name, out) else { return }
        runLanguageFile(rel, l, args: cmd == "javac" ? [] : Array(args[(i + 1)...]), extra: extra, echo: false, check: cmd == "javac")
    }

    // The go.mod of a file (the packages it imports are in the folders next to it), or the file
    private func goModule(_ n: String) -> String {
        var d = Workspace.parent(n)
        while true {
            let m = d.isEmpty ? "go.mod" : d + "/go.mod"
            if ws.names.contains(m) { return m }
            if d.isEmpty { return n }
            d = Workspace.parent(d)
        }
    }

    // PHP, Perl, R and C#: a program uses folders above its own too (require __DIR__ . "/../src/x.php", the .csproj), so it gets the
    // whole first folder; not when there are too many files in it
    private func wholeProject(_ n: String) -> String {
        guard let top = n.split(separator: "/").first.map(String.init), top != n else { return n }
        return ws.names.filter { $0.hasPrefix(top + "/") }.count > 250 ? n : top + "/ "
    }

    // ".", "./x", "x" → the folder ("" = the open one)
    private func shellFolder(_ a: String) -> String {
        var d = a
        if d.hasPrefix(shellCwd) { d = String(d.dropFirst(shellCwd.count)) }
        while d.hasPrefix("./") { d = String(d.dropFirst(2)) }
        while d.hasPrefix("/") { d = String(d.dropFirst()) }
        while d.hasSuffix("/") { d = String(d.dropLast()) }
        return d == "." ? terms.here : d
    }
    // the folder where the terminal is, as the name of a file that isn't there ("" = the open folder)
    private var shellPlace: String { terms.here.isEmpty ? "" : terms.here + "/ " }

    // dotnet run [file.cs | --project folder] [args], dotnet build (only the errors), dotnet new console [-n Name], csc file.cs, csi
    private func shellDotnet(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        if cmd == "csc" {
            guard let a = args.first(where: { $0.hasSuffix(".cs") }) else {
                out.log("usage: csc file.cs (shows the errors; dotnet run file.cs runs it)", .err)
                return
            }
            guard let rel = shellFile(cmd, a, out) else { return }
            runLanguageFile(rel, l, extra: extra, echo: false, check: true)
            return
        }
        let sub = args.first ?? ""
        var rest = Array(args.dropFirst())
        switch sub {
        case "--version":
            out.log("10.0 (.NET 10.0.11 and C# \(l.version) in WebAssembly, inside Idle Pro)", .out)
        case "run", "build", _ where sub.hasSuffix(".cs"):
            if sub.hasSuffix(".cs") { rest.insert(sub, at: 0) }
            var target: String?
            var program: [String] = []
            let valued: Set<String> = ["-c", "--configuration", "-f", "--framework", "-r", "--runtime", "-o", "--output", "-v", "--verbosity", "--launch-profile"]
            var i = 0
            while i < rest.count {
                let a = rest[i]
                if a == "--" { program += rest[(i + 1)...]; break }
                if ["--project", "-p", "--file"].contains(a), i + 1 < rest.count {
                    i += 1
                    target = rest[i]
                } else if valued.contains(a) {
                    i += 1
                } else if target == nil, program.isEmpty, a.hasSuffix(".cs") || sub == "build" && !a.hasPrefix("-") {
                    target = a
                } else if !(program.isEmpty && a.hasPrefix("--no-")) {
                    program.append(a)
                }
                i += 1
            }
            let check = sub == "build"
            if let t = target, t.hasSuffix(".cs") {
                guard let rel = shellFile("dotnet", t, out) else { return }
                runLanguageFile(rel, l, args: check ? [] : program, extra: extra, echo: false, check: check)
                return
            }
            var d = shellFolder(target ?? ".")
            if d.hasSuffix(".csproj") { d = Workspace.parent(d) }
            guard ws.names.contains(where: { Workspace.parent($0) == d && ($0.hasSuffix(".csproj") || $0.hasSuffix(".cs")) }) else {
                out.log("dotnet: no C# project in \(d.isEmpty ? shellCwd : d). Give a file (dotnet run file.cs) or a folder (dotnet run --project folder), or make one: dotnet new console", .err)
                return
            }
            runLanguageFile((d.isEmpty ? "" : d + "/") + " ", l, args: check ? [] : program, extra: extra, echo: false, check: check, more: ["file": ""])
        case "new":
            guard rest.first == "console" else {
                out.log("usage: dotnet new console [-n Name] (the console app is the only template here)", rest.isEmpty ? .out : .err)
                return
            }
            let name = rest.firstIndex { $0 == "-n" || $0 == "--name" }.flatMap { $0 + 1 < rest.count ? rest[$0 + 1] : nil }
            langTool(l, extra, ["mode": "new", "name": name ?? "", "folder": name != nil])
        case "add", "restore", "test", "publish", "tool", "nuget", "watch":
            out.log("dotnet \(sub) isn't available: C# in Idle Pro has the standard library of .NET, but can't download NuGet packages or make apps.", .err)
        default:
            out.log("usage: dotnet run [file.cs | --project folder] [-- args], dotnet build (only the errors), dotnet new console [-n Name], dotnet --version, csc file.cs, csi (interactive)", sub.isEmpty || sub == "help" || sub == "--help" ? .out : .err)
        }
    }

    // php file.php [args], php -l file.php (only the errors), php -r "code", php -a or php (interactive). false: the interactive mode
    private func shellPHP(_ l: RunLanguage, _ args: [String], extra: TerminalSession?) -> Bool {
        let out = ShellOut(py: py, extra: extra)
        guard let first = args.first, first != "-a", first != "--interactive" else { return false }
        switch first {
        case "-r":
            var code = args.dropFirst().joined(separator: " ")
            if let q = code.first, q == "'" || q == "\"", code.count > 1, code.last == q { code = String(code.dropFirst().dropLast()) }
            guard !code.isEmpty else { out.log("usage: php -r \"echo 1 + 1;\"", .err); return true }
            langTool(l, extra, ["code": code])
        case "-l", "--syntax-check":
            guard args.count > 1, let rel = shellFile("php", args[1], out) else { return true }
            runLanguageFile(rel, l, extra: extra, echo: false, check: true)
        case "-S", "--server", "-t":
            out.log("php -S isn't available: there is no web server here. php file.php prints the page in the terminal.", .err)
        default:
            var rest = args
            while let a = rest.first, a.hasPrefix("-") { rest.removeFirst(a == "-d" ? min(2, rest.count) : 1) }
            guard let a = rest.first else {
                out.log("usage: php file.php [args], php -l file.php (only the errors), php -r \"code\", php -a (interactive), php -v", .err)
                return true
            }
            guard let rel = shellFile("php", a, out) else { return true }
            runLanguageFile(rel, l, args: Array(rest.dropFirst()), extra: extra, echo: false)
        }
        return true
    }

    // perl file.pl [args], perl -c file.pl (only the errors), perl -e "code", -w -n -p… before them. false: the interactive mode
    private func shellPerl(_ l: RunLanguage, _ args: [String], extra: TerminalSession?) -> Bool {
        let out = ShellOut(py: py, extra: extra)
        var flags: [String] = []
        var rest = args
        while let a = rest.first, a.hasPrefix("-"), a.count > 1 {
            rest.removeFirst()
            if a == "-c" {
                guard let f = rest.first, let rel = shellFile("perl", f, out) else { return true }
                runLanguageFile(rel, l, extra: extra, echo: false, check: true)
                return true
            }
            // -e "code", also after other letters (-ne, -lpe)
            if !a.hasPrefix("--"), a.last == "e" || a.last == "E" {
                guard let code = rest.first else { out.log("No code specified for \(a).", .err); return true }
                if a.count > 2 { flags.append(String(a.dropLast())) }
                langTool(l, extra, ["code": code, "flags": flags, "args": Array(rest.dropFirst())])
                return true
            }
            flags.append(a)
        }
        guard let a = rest.first else { return false }
        guard let rel = shellFile("perl", a, out) else { return true }
        runLanguageFile(rel, l, args: Array(rest.dropFirst()), extra: extra, echo: false, more: ["flags": flags])
        return true
    }

    // Rscript file.R [args], Rscript -e "code", R (interactive). false: the interactive mode
    private func shellR(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) -> Bool {
        let out = ShellOut(py: py, extra: extra)
        var rest = args
        while let a = rest.first, a.hasPrefix("-") {
            rest.removeFirst()
            if a == "-e" {
                guard let code = rest.first else { out.log("usage: Rscript -e \"mean(c(1, 2, 3))\"", .err); return true }
                installed(l, extra) { self.langTool(l, extra, ["code": code, "args": Array(rest.dropFirst())]) }
                return true
            }
            if a.hasPrefix("--file="), rest.isEmpty { rest = [String(a.dropFirst(7))] }
        }
        guard let a = rest.first else {
            if cmd == l.repl { return false }
            out.log("usage: Rscript file.R [args], Rscript -e \"code\", R (interactive)", .err)
            return true
        }
        guard let rel = shellFile(cmd, a, out) else { return true }
        runLanguageFile(rel, l, args: Array(rest.dropFirst()), extra: extra, echo: false)
        return true
    }

    // zig run file.zig [-O ReleaseFast] [-- args], zig build-exe file.zig (only the errors), zig test file.zig, zig fmt, zig init
    private func shellZig(_ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        let sub = args.first ?? ""
        let rest = Array(args.dropFirst())
        switch sub {
        case "version":
            out.log("0.17.1 (WebAssembly, inside Idle Pro)", .out)
        case "run", "test", "build-exe", "build-obj", "build-lib", "ast-check":
            var flags: [String] = []
            var program: [String] = []
            var file: String?
            var i = 0
            while i < rest.count {
                let a = rest[i]
                if a == "--" { program = Array(rest[(i + 1)...]); break }
                if a.hasPrefix("-") {
                    flags.append(a)
                    if ["-O", "--test-filter"].contains(a), i + 1 < rest.count { i += 1; flags.append(rest[i]) }
                } else if file == nil {
                    file = a
                }
                i += 1
            }
            guard let f = file else { out.log("usage: zig \(sub) file.zig" + (sub == "run" ? " [-O ReleaseFast] [-- args]" : ""), .err); return }
            guard let rel = shellFile("zig", f, out) else { return }
            let check = sub != "run" && sub != "test"
            // the options that say where the files go have no meaning here
            flags.removeAll { $0.hasPrefix("-femit") || $0.hasPrefix("--name") || $0.hasPrefix("-target") }
            runLanguageFile(rel, l, args: program, extra: extra, echo: false, check: check, more: ["mode": sub == "test" ? "test" : "run", "flags": flags])
        case "fmt":
            var files: [String] = []
            let names = rest.filter { !$0.hasPrefix("-") }
            for a in names.isEmpty ? ["."] : names {
                if a.hasSuffix(".zig") {
                    guard let rel = shellFile("zig", a, out) else { return }
                    files.append(rel)
                } else {
                    let d = shellFolder(a)
                    files += ws.names.filter { $0.hasSuffix(".zig") && (d.isEmpty || $0.hasPrefix(d + "/")) }
                }
            }
            guard !files.isEmpty else { out.log("no Zig files here", .err); return }
            installed(l, extra) { self.langTool(l, extra, ["mode": "fmt", "files": files, "write": !rest.contains("--check")]) }
        case "init":
            guard !ws.names.contains((terms.here.isEmpty ? "" : terms.here + "/") + "src/main.zig") else { out.log("src/main.zig is already there", .err); return }
            installed(l, extra) { self.langTool(l, extra, ["mode": "init"]) }
        case "build", "fetch", "cc", "c++", "translate-c":
            out.log("zig \(sub) isn't available: Zig in Idle Pro runs one program and the files it imports (zig run file.zig, zig test file.zig).", .err)
        default:
            out.log("usage: zig run file.zig [-O ReleaseFast] [-- args], zig test file.zig [--test-filter text], zig build-exe file.zig (only the errors), zig fmt [--check] [file.zig], zig init, zig version", sub.isEmpty || sub == "help" ? .out : .err)
        }
    }

    // downloads a language if it isn't there, then goes on
    private func installed(_ l: RunLanguage, _ extra: TerminalSession?, _ then: @escaping () -> Void) {
        let out = ShellOut(py: py, extra: extra)
        Task { @MainActor in
            if await LangStore.shared.install(l, log: { t, k in out.log(t, k) }) { then() }
        }
    }

    // go run / build / vet file or folder, go test [flags] [folder], gofmt, go mod init: what Go does with the files of the folder
    private func shellGo(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        let sub = cmd == "gofmt" ? "gofmt" : args.first ?? ""
        let rest = cmd == "gofmt" ? args : Array(args.dropFirst())
        // runs with a folder: its name is given with a file that isn't there
        func inFolder(_ a: String, _ args: [String], check: Bool = false, mode: String) {
            let d = shellFolder(a)
            guard ws.names.contains(where: { Workspace.parent($0) == d && $0.hasSuffix(".go") }) else {
                out.log(d.hasSuffix("...") ? "go: one folder at a time in Idle Pro: go \(sub) ./folder" : "no Go files in \(d.isEmpty ? shellCwd : d)", .err)
                return
            }
            runLanguageFile((d.isEmpty ? "" : d + "/") + " ", l, args: args, extra: extra, echo: false, check: check,
                            more: ["file": "", "mode": mode, "whole": true])
        }
        switch sub {
        case "version":
            out.log("go version go1.26.5 wasip1/wasm (inside Idle Pro)", .out)
        case "run", "build", "vet", "install":
            let first = rest.firstIndex { !$0.hasPrefix("-") }
            let target = first.map { rest[$0] } ?? "."
            var after = first.map { Array(rest[($0 + 1)...]) } ?? []
            let check = sub != "run"
            if target.hasSuffix(".go") {
                guard let rel = shellFile("go", target, out) else { return }
                while after.first?.hasSuffix(".go") == true { after.removeFirst() }      // the other files are found by themselves
                runLanguageFile(rel, l, args: check ? [] : after, extra: extra, echo: false, check: check, more: ["mode": "run"])
            } else {
                inFolder(target, check ? [] : after, check: check, mode: "run")
            }
        case "test":
            let valued: Set<String> = ["-run", "-bench", "-count", "-timeout", "-skip", "-benchtime", "-cpu", "-parallel", "-fuzz"]
            var flags: [String] = []
            var target = "."
            var i = 0
            while i < rest.count {
                if rest[i].hasPrefix("-") {
                    flags.append(rest[i])
                    if valued.contains(rest[i]), i + 1 < rest.count { i += 1; flags.append(rest[i]) }
                } else {
                    target = rest[i]
                }
                i += 1
            }
            if target.hasSuffix(".go") {
                guard let rel = shellFile("go", target, out) else { return }
                runLanguageFile(rel, l, args: flags, extra: extra, echo: false, more: ["mode": "test"])
            } else {
                inFolder(target, flags, mode: "test")
            }
        case "gofmt", "fmt":
            let names = rest.filter { !$0.hasPrefix("-") }
            var files: [String] = []
            for a in names.isEmpty ? ["."] : names {
                if a.hasSuffix(".go") {
                    guard let rel = shellFile(cmd, a, out) else { return }
                    files.append(rel)
                } else {
                    let d = shellFolder(a.hasSuffix("...") ? String(a.dropLast(3)) : a)
                    let deep = a.hasSuffix("...")
                    files += ws.names.filter { $0.hasSuffix(".go") && (Workspace.parent($0) == d || deep && (d.isEmpty || $0.hasPrefix(d + "/"))) }
                }
            }
            guard !files.isEmpty else { out.log("no Go files here", .err); return }
            let write = sub == "fmt" || rest.contains("-w")
            langTool(l, extra, ["mode": "fmt", "files": files, "write": write, "show": !write && !rest.contains("-l")])
        case "mod":
            guard rest.first == "init", rest.count > 1 else {
                out.log(rest.first == "tidy" ? "Nothing to do: Go in Idle Pro uses the standard library and the packages of the folder." : "usage: go mod init name", rest.first == "tidy" ? .info : .err)
                return
            }
            guard !ws.names.contains((terms.here.isEmpty ? "" : terms.here + "/") + "go.mod") else { out.log("go: go.mod already exists", .err); return }
            langTool(l, extra, ["mode": "modinit", "name": rest[1]])
        case "get", "work", "generate", "tool":
            out.log("go \(sub) isn't available: Go in Idle Pro can't download modules or start other programs. The source of a module can be put in a folder \"vendor\" of the project.", .err)
        default:
            out.log("usage: go run file.go [args] (or a folder: go run .), go build / go vet (only the errors), go test [-v] [-run Name] [folder], go fmt, gofmt [-w] file.go, go mod init name, go version", sub.isEmpty || sub == "help" ? .out : .err)
        }
    }

    // gofmt, go mod init, dotnet new, php -r: no file is run, and nothing has to be downloaded
    private func langTool(_ l: RunLanguage, _ extra: TerminalSession?, _ more: [String: Any]) {
        let runner = runnerFor(extra)
        ws.flush()
        let place = shellPlace
        let o = more.merging(["file": ""]) { mine, _ in mine }
        ws.loadTextFiles(forFile: nil) { files in runner.runLanguage(l, name: place, files: files, more: o) }
    }

    // lua [file] [args] · ruby … · irb: with no file, the interactive mode
    func shellLanguage(_ cmd: String, _ l: RunLanguage, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        if l.id == "go" { shellGo(cmd, l, args, extra: extra); return }
        if ["--version", "-v", "-V"].contains(args.first ?? "") {
            out.log("\(l.name) \(l.version) (WebAssembly, inside Idle Pro)", .out)
            return
        }
        if l.id == "java" { shellJava(cmd, l, args, extra: extra); return }
        if l.id == "csharp" && cmd != l.repl { shellDotnet(cmd, l, args, extra: extra); return }
        if l.id == "php" && shellPHP(l, args, extra: extra) { return }
        if l.id == "perl" && shellPerl(l, args, extra: extra) { return }
        if l.id == "zig" { shellZig(l, args, extra: extra); return }
        if l.id == "r" && shellR(cmd, l, args, extra: extra) { return }
        if let a = args.first(where: { !$0.hasPrefix("-") }), cmd != l.repl {
            guard let rel = shellFile(cmd, a, out) else { return }
            let rest = args.firstIndex(of: a).map { Array(args[(args.index(after: $0))...]) } ?? []
            runLanguageFile(rel, l, args: rest, extra: extra, echo: false)
            return
        }
        if extra == nil { terminalTitle = cmd } else { extra?.runTitle = cmd }
        let runner = runnerFor(extra)
        if runner.running {
            out.log("A program is still running in this terminal: stop it first (or open another terminal).", .info)
            return
        }
        Task { @MainActor in
            guard await LangStore.shared.install(l, log: { t, k in out.log(t, k) }) else { return }
            out.log((l.id == "lua" ? "os.exit()" : l.id == "csharp" ? "exit()" : l.id == "r" ? "q()" : "exit") + " (or Stop) closes the interactive mode", .info)
            let place = shellPlace
            ws.loadTextFiles(forFile: nil) { files in runner.runLanguage(l, name: place, files: files, repl: true, more: ["file": ""]) }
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
        ],
        "java": [
            "System": "out err in currentTimeMillis nanoTime exit arraycopy lineSeparator getProperty identityHashCode",
            "out": "println print printf format flush",
            "err": "println print printf format flush",
            "Math": "PI E abs max min pow sqrt cbrt sin cos tan asin acos atan atan2 exp log log10 floor ceil round random hypot signum floorMod floorDiv toRadians toDegrees",
            "Arrays": "toString sort fill copyOf copyOfRange asList equals stream deepToString binarySearch hashCode",
            "Collections": "sort reverse shuffle max min unmodifiableList emptyList addAll swap frequency reverseOrder nCopies",
            "Integer": "parseInt valueOf toString toBinaryString toHexString MAX_VALUE MIN_VALUE compare sum max min bitCount",
            "Long": "parseLong valueOf toString MAX_VALUE MIN_VALUE compare",
            "Double": "parseDouble valueOf toString MAX_VALUE MIN_VALUE compare isNaN POSITIVE_INFINITY",
            "Character": "isDigit isLetter isLetterOrDigit isWhitespace isUpperCase isLowerCase toUpperCase toLowerCase getNumericValue",
            "String": "format valueOf join copyValueOf",
            "List": "of copyOf", "Set": "of copyOf", "Map": "of entry ofEntries copyOf",
            "Collectors": "toList toSet toMap joining groupingBy counting partitioningBy averagingInt averagingDouble summingInt mapping",
            "Stream": "of iterate generate concat empty", "IntStream": "range rangeClosed of iterate generate",
            "Files": "readString writeString readAllLines lines exists write delete list createDirectories",
            "Path": "of", "Thread": "sleep currentThread", "Objects": "equals hash hashCode requireNonNull toString isNull nonNull",
            "Optional": "of empty ofNullable", "LocalDate": "now of parse", "LocalDateTime": "now of parse",
            "": "length charAt substring indexOf lastIndexOf contains startsWith endsWith equals equalsIgnoreCase compareTo toUpperCase toLowerCase trim strip isEmpty isBlank replace split toCharArray chars repeat matches add get set remove size clear addAll containsKey containsValue put getOrDefault putIfAbsent merge computeIfAbsent keySet values entrySet getKey getValue forEach iterator hasNext next nextLine nextInt nextDouble nextBoolean hasNextInt hasNextLine push pop peek poll offer addFirst addLast removeFirst removeLast getFirst getLast sort stream filter map mapToInt mapToObj boxed reduce collect sum average count limit skip distinct sorted anyMatch allMatch noneMatch findFirst toList toArray append insert reverse deleteCharAt setCharAt toString hashCode getClass getMessage printStackTrace name ordinal start join run close readLine"
        ],
        "go": [
            "fmt": "Println Printf Print Sprintf Sprint Sprintln Errorf Fprintf Fprintln Fprint Scan Scanln Scanf Sscanf Sscan Fscan Fscanln Stringer",
            "strings": "Contains HasPrefix HasSuffix Index LastIndex Split SplitSeq Fields Join Repeat Replace ReplaceAll ToUpper ToLower TrimSpace Trim TrimLeft TrimRight TrimPrefix TrimSuffix Count Cut EqualFold Map NewReader NewReplacer Builder ContainsRune IndexByte",
            "strconv": "Atoi Itoa ParseInt ParseFloat ParseBool FormatInt FormatFloat Quote Unquote",
            "math": "Pi E Inf MaxInt MinInt MaxInt64 MinInt64 MaxFloat64 Abs Max Min Pow Sqrt Cbrt Sin Cos Tan Asin Acos Atan Atan2 Exp Log Log2 Log10 Floor Ceil Round Trunc Mod Hypot NaN IsNaN IsInf",
            "os": "Args Stdin Stdout Stderr Exit ReadFile WriteFile Open Create OpenFile Remove RemoveAll Rename Mkdir MkdirAll ReadDir Stat Getenv Getwd",
            "bufio": "NewReader NewScanner NewWriter ScanWords ScanLines ScanRunes",
            "sort": "Ints Strings Float64s Slice SliceStable Sort Stable Search SearchInts Reverse",
            "slices": "Sort SortFunc Contains Index IndexFunc Max Min Reverse Equal BinarySearch Insert Delete Clone Compact Sorted Collect",
            "maps": "Keys Values Clone Copy DeleteFunc All",
            "errors": "New Is As Join Unwrap",
            "time": "Now Since Until Sleep After Tick NewTimer NewTicker Duration Date Parse Second Millisecond Microsecond Nanosecond Minute Hour RFC3339 UTC Local Month Weekday Time",
            "sync": "Mutex RWMutex WaitGroup Once OnceFunc Pool Map Cond",
            "atomic": "Int64 Int32 Bool Value AddInt64 LoadInt64 StoreInt64",
            "rand": "Intn IntN Int Float64 Perm Shuffle Seed New NewPCG N",
            "json": "Marshal MarshalIndent Unmarshal NewEncoder NewDecoder",
            "io": "EOF ReadAll Copy Reader Writer WriteString Pipe",
            "context": "Background WithCancel WithTimeout WithValue Context Canceled DeadlineExceeded",
            "regexp": "MustCompile Compile MatchString",
            "unicode": "IsLetter IsDigit IsSpace IsUpper IsLower IsPunct ToUpper ToLower",
            "bytes": "Buffer Contains Equal NewReader NewBuffer Split Join",
            "log": "Println Printf Print Fatal Fatalf Panic SetFlags SetPrefix",
            "testing": "T B F M Short",
            "t": "Error Errorf Fatal Fatalf Log Logf Run Helper Skip Parallel Cleanup TempDir",
            "": "String Error Len Cap Lock Unlock RLock RUnlock Add Done Wait Go Scan Text Err ReadString WriteString WriteByte WriteRune Write Read Close Flush Reset Buffer Split Format Unix Year Month Day Hour Minute Second Sub Before After Equal Seconds Milliseconds Push Pop Less Swap"
        ],
        "csharp": [
            "Console": "WriteLine Write ReadLine ReadKey Clear Read ForegroundColor BackgroundColor ResetColor Out Error In Title",
            "Math": "PI E Abs Max Min Pow Sqrt Cbrt Sin Cos Tan Asin Acos Atan Atan2 Exp Log Log2 Log10 Floor Ceiling Round Truncate Sign Clamp DivRem",
            "string": "Join Format IsNullOrEmpty IsNullOrWhiteSpace Concat Compare Equals Empty",
            "String": "Join Format IsNullOrEmpty IsNullOrWhiteSpace Concat Compare Equals Empty",
            "int": "Parse TryParse MaxValue MinValue", "long": "Parse TryParse MaxValue MinValue",
            "double": "Parse TryParse MaxValue MinValue NaN IsNaN PositiveInfinity NegativeInfinity Epsilon", "decimal": "Parse TryParse MaxValue MinValue Round",
            "char": "IsDigit IsLetter IsLetterOrDigit IsWhiteSpace IsUpper IsLower IsPunctuation ToUpper ToLower GetNumericValue",
            "bool": "Parse TryParse", "Convert": "ToInt32 ToDouble ToString ToBoolean ToChar ToDecimal ToInt64 ToByte ToBase64String FromBase64String",
            "Array": "Sort Reverse IndexOf Find FindAll FindIndex Fill Copy Empty Exists ForEach Resize ConvertAll",
            "Enumerable": "Range Repeat Empty", "Random": "Shared", "Environment": "NewLine Exit GetCommandLineArgs CurrentDirectory TickCount64 Version",
            "File": "ReadAllText WriteAllText AppendAllText ReadAllLines WriteAllLines ReadLines Exists Delete Copy Move Create OpenRead OpenWrite OpenText CreateText ReadAllBytes WriteAllBytes",
            "Directory": "GetFiles GetDirectories CreateDirectory Exists Delete GetCurrentDirectory EnumerateFiles",
            "Path": "Combine GetFileName GetFileNameWithoutExtension GetExtension GetDirectoryName GetFullPath GetTempPath ChangeExtension",
            "DateTime": "Now UtcNow Today Parse TryParse ParseExact MinValue MaxValue DaysInMonth IsLeapYear", "TimeSpan": "FromSeconds FromMinutes FromMilliseconds FromHours FromDays Zero Parse",
            "Task": "Run Delay WhenAll WhenAny FromResult CompletedTask", "Thread": "Sleep CurrentThread", "Stopwatch": "StartNew GetTimestamp GetElapsedTime",
            "JsonSerializer": "Serialize Deserialize", "Regex": "IsMatch Match Matches Replace Split Escape", "Guid": "NewGuid Empty Parse",
            "Enum": "GetValues GetNames Parse TryParse IsDefined", "BigInteger": "Pow Parse One Zero GreatestCommonDivisor ModPow",
            "": "Length Count Add AddRange Remove RemoveAt RemoveAll Insert Clear Contains ContainsKey ContainsValue TryGetValue TryAdd Keys Values Key Value ToString ToUpper ToLower Trim TrimStart TrimEnd Split Replace Substring IndexOf LastIndexOf StartsWith EndsWith PadLeft PadRight ToCharArray Equals CompareTo GetHashCode GetType Where Select SelectMany OrderBy OrderByDescending ThenBy ThenByDescending GroupBy Join First FirstOrDefault Last LastOrDefault Single SingleOrDefault Any All Sum Min Max Average MinBy MaxBy Aggregate Distinct DistinctBy Skip SkipWhile Take TakeWhile Reverse Concat Union Intersect Except Zip Chunk ToList ToArray ToDictionary ToHashSet Sort Find FindAll FindIndex Exists ForEach Push Pop Peek Enqueue Dequeue TryPop TryPeek TryDequeue AddFirst AddLast RemoveFirst RemoveLast Append AppendLine Next NextDouble Shuffle Invoke HasValue GetValueOrDefault Message StackTrace InnerException Year Month Day Hour Minute Second DayOfWeek AddDays AddMonths AddYears AddHours TotalSeconds TotalMilliseconds Elapsed ElapsedMilliseconds Start Stop Restart Result Wait ReadLine ReadToEnd WriteLine Write Flush Close Dispose"
        ],
        "zig": [
            "std": "debug mem fmt math heap ArrayList AutoHashMap StringHashMap HashMap array_hash_map testing process Io sort ascii unicode time Random json log enums meta crypto hash simd zig builtin",
            "debug": "print assert panic", "mem": "Allocator eql copyForwards zeroes indexOf indexOfScalar lastIndexOf startsWith endsWith splitScalar splitSequence tokenizeScalar tokenizeAny trim trimStart trimEnd sort swap reverse concat join count containsAtLeast replaceOwned bytesAsSlice asBytes span order lessThan readInt writeInt",
            "fmt": "allocPrint bufPrint parseInt parseFloat parseUnsigned comptimePrint", "math": "maxInt minInt inf nan pi e sqrt pow powi log log2 log10 exp sin cos tan atan2 clamp absCast divCeil divFloor divTrunc add sub mul gcd isNan isInf floatMax floatEps",
            "heap": "ArenaAllocator FixedBufferAllocator page_allocator DebugAllocator MemoryPool", "testing": "expect expectEqual expectEqualStrings expectEqualSlices expectError expectApproxEqAbs allocator",
            "process": "Init Args exit", "Io": "File Dir Writer Reader", "sort": "asc desc block heap insertion", "Random": "DefaultPrng init", "json": "parseFromSlice Stringify Value", "File": "stdout stdin stderr", "Dir": "cwd",
            "ascii": "isDigit isAlphabetic isWhitespace isUpper isLower toUpper toLower eqlIgnoreCase", "log": "info warn err debug scoped",
            "": "len ptr items append appendSlice pop deinit init put get getPtr contains remove count iterator next key_ptr value_ptr keys values print flush writeAll writeByte alloc free create destroy dupe realloc toOwnedSlice orderedRemove swapRemove insert clearRetainingCapacity ensureTotalCapacity capacity interface takeDelimiter random intRangeAtMost intRangeLessThan float boolean shuffle"
        ],
        "r": [
            "()": "abs all any anyNA aggregate apply append array as.character as.Date as.factor as.integer as.logical as.numeric as.vector attr attributes barplot boxplot by cat cbind ceiling character choose class coef colMeans colnames colSums complete.cases cor cos crossprod cummax cumprod cumsum curve cut data.frame Date density det diag diff difftime dim dimnames do.call duplicated exists exp expand.grid factor factorial file.exists Filter floor for format formatC function gsub grepl head hist identical ifelse integer interaction intersect is.character is.function is.list is.na is.null is.numeric lapply legend length letters levels LETTERS lines list lm log log10 log2 lower.tri ls Map mapply match match.arg matrix max mean median merge message min mode months names nchar ncol nrow numeric NROW NCOL on.exit optim optimize optimise order outer par paste paste0 pie plot points polygon predict print prod quantile rank rbind read.csv read.table readline readLines readRDS Recall Reduce regmatches rep replace return rev rexp rm rnorm round rowMeans rownames rowSums rpois runif rbinom sample sapply saveRDS scale scan sd segments seq seq_along seq_len set.seed setdiff setNames sign sin solve sort source split sprintf sqrt stop stopifnot str strsplit strtoi structure sub subset substr sum summary switch Sys.Date Sys.time Sys.sleep t t.test table tail tan tapply text tolower toupper trimws trunc try tryCatch typeof union unique unlist unsplit upper.tri UseMethod vapply var vector Vectorize warning weekdays which which.max which.min while with within write.csv write.table writeLines xor abline axis nls glm anova residuals fitted ecdf integrate uniroot polyroot mtcars iris",
            "": ""
        ],
        // "()": the functions, suggested everywhere; "": after ->
        "perl": [
            "()": "print printf say sprintf chomp chop chr ord lc uc lcfirst ucfirst length substr index rindex reverse join split push pop shift unshift splice sort map grep keys values each exists delete defined undef scalar wantarray ref bless die warn eval require open close binmode eof readline opendir readdir closedir mkdir rmdir unlink rename chdir stat sprintf abs int sqrt sin cos atan2 exp log hex oct rand srand time localtime gmtime sleep local our pack unpack sum sum0 max min first any all none uniq shuffle reduce floor ceil strftime Dumper encode_json decode_json",
            "": "new"
        ],
        "php": [
            "()": "strlen str_replace substr strpos strrpos str_contains str_starts_with str_ends_with strtoupper strtolower ucfirst ucwords lcfirst trim ltrim rtrim explode implode str_split str_repeat str_pad strrev strcmp sprintf printf print_r var_dump var_export number_format nl2br htmlspecialchars addslashes similar_text levenshtein soundex wordwrap str_word_count substr_count strstr strtr nl_langinfo mb_strlen mb_substr mb_strtoupper mb_strtolower mb_strpos mb_str_split mb_str_pad count array_push array_pop array_shift array_unshift array_merge array_map array_filter array_reduce array_keys array_values array_key_exists array_key_first array_key_last array_first array_last array_find array_any array_all in_array array_search array_slice array_splice array_sum array_product array_unique array_reverse array_flip array_fill array_fill_keys array_combine array_column array_chunk array_diff array_diff_key array_intersect array_intersect_key array_pad array_rand array_walk array_count_values range compact extract sort rsort usort uasort uksort asort arsort ksort krsort shuffle min max abs ceil floor round sqrt pow intdiv fmod pi rand mt_rand random_int mt_srand bindec decbin hexdec dechex base_convert log exp sin cos tan is_int is_string is_array is_bool is_float is_null is_numeric is_callable is_object is_nan intval floatval strval boolval settype gettype get_debug_type isset unset empty json_encode json_decode serialize unserialize date time mktime strtotime microtime hrtime checkdate date_default_timezone_set file_get_contents file_put_contents fopen fclose fgets fgetcsv fputcsv fread fwrite feof file file_exists is_file is_dir mkdir rmdir unlink rename copy scandir glob basename dirname pathinfo realpath readline fscanf sscanf preg_match preg_match_all preg_replace preg_replace_callback preg_split preg_quote md5 sha1 hash crc32 base64_encode base64_decode bin2hex urlencode rawurlencode http_build_query parse_url uniqid random_bytes password_hash password_verify call_user_func call_user_func_array func_get_args function_exists class_exists method_exists property_exists get_class get_object_vars spl_autoload_register iterator_to_array usleep sleep define defined constant error_log trigger_error set_error_handler set_exception_handler memory_get_usage phpversion filter_var ctype_digit ctype_alpha ctype_upper ctype_lower",
            "": "getMessage getCode getLine getFile getTrace getTraceAsString getPrevious format modify add sub diff getTimestamp setDate setTime prepare query exec execute fetch fetchAll fetchColumn bindValue bindParam lastInsertId rowCount beginTransaction commit rollBack current key next rewind valid send getReturn push pop shift unshift top isEmpty enqueue dequeue insert extract count toArray offsetGet offsetSet attach contains"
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
        // a name of R can have dots: read.csv
        let dots = language == "r"
        while dots, start > 0, let c = AutoPair.char(ns, start - 1), c == "." || AutoPair.isWord(c) { start -= 1 }
        let range = NSRange(location: start, length: cursor - start)
        let prefix = ns.substring(with: range)
        if let f = prefix.first, f.isNumber || f == "." { return nil }
        // not inside a comment or a string of this line
        let line = ns.lineRange(for: NSRange(location: start, length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: start - line.location))
        if before.contains(lineComment(language)) { return nil }
        for q: Character in ["\"", "'"] where before.filter({ $0 == q }).count % 2 == 1 { return nil }

        let lower = prefix.lowercased()
        func fits(_ n: String) -> Bool { n != prefix && (lower.isEmpty || n.lowercased().hasPrefix(lower)) }
        var list: [Suggestion] = []
        let last = before.last
        let php = language == "php"
        let dollar = (php || language == "perl") && (last == "$" || last == "@" && language == "perl")          // $na…: only the variables
        if php ? before.hasSuffix("->") : (last == "." || (last == ":" && language == "lua")) {
            let receiver = php ? "" : String(before.dropLast().reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
            let table = members[language] ?? [:]
            let known = table[receiver]
            for n in (known ?? table[""] ?? "").split(separator: " ").map(String.init) where fits(n) {
                list.append(Suggestion(name: n, kind: known == nil ? .method : .function, badge: known == nil ? "method" : receiver,
                                       signature: nil, doc: nil, insertText: n))
            }
        } else {
            if prefix.isEmpty { return nil }
            for n in (dollar ? "" : members[language]?["()"] ?? "").split(separator: " ").map(String.init) where fits(n) {
                list.append(Suggestion(name: n, kind: .function, badge: "function", signature: nil, doc: nil, insertText: n))
            }
            if !dollar, let spec = LanguageCatalog.specs[language] {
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
