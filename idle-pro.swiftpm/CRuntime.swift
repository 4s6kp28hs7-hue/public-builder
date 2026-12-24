import SwiftUI
import WebKit
import Combine

// MARK: - C and C++ offline (phase 7, build A)
//
// The compiler is YoWASP Clang (clang + lld of LLVM 22 built for WebAssembly, with wasi-libc and libc++; Apache 2.0
// with LLVM exception): it runs in a hidden web view of its own (ClangHost), so its memory (~600 MB while it compiles)
// doesn't weigh on Python's page. Its files (~100 MB, ~27 MB compressed) are downloaded from jsDelivr the first time
// (like Python and the DevTools) and kept in Application Support/WebAssets; then everything works offline.
// The program made by clang (a WebAssembly module with WASI) runs in Python's page (runWasm in PythonRuntime.swift):
// same terminal, cin/scanf with the same prompt as input(), the folder's files (fopen, ifstream, written files are
// saved in the folder), Stop like for Python.
// Run (▶) on .c / .cpp / .cc / .cxx: the file + the other sources of its folder that have no main() + every header
// of the folder; flags of Settings › C/C++ (cpp.cFlags / cpp.cppFlags). Terminal: gcc / g++ / clang / clang++ / cc /
// c++ [-o name] files… → keeps the program; ./name runs it. C++ exceptions (try / catch / throw, build B): libc++ of
// wasi-sdk 34 with exceptions, in the app (Assets › ClangEH, ~5 MB); -fno-exceptions turns them off.

enum CBuild {
    static let cExts: Set<String> = ["c"]
    static let cppExts: Set<String> = ["cc", "cpp", "cxx", "c++"]
    static let headerExts: Set<String> = ["h", "hh", "hpp", "hxx", "h++", "inc", "ipp", "tpp", "inl"]

    static func isC(_ n: String) -> Bool { cExts.contains(Workspace.ext(n)) }
    static func isCpp(_ n: String) -> Bool { cppExts.contains(Workspace.ext(n)) }
    static func isSource(_ n: String) -> Bool { isC(n) || isCpp(n) }

    static let defaultCFlags = "-std=c17 -O1 -Wall"
    static let defaultCppFlags = "-std=c++20 -O1 -Wall"
    static let ehCompileFlags = ["-fwasm-exceptions", "-mllvm", "-wasm-use-legacy-eh=false", "-nostdinc++",
                                 "-isystem", "__idle_eh/site"]
    static let ehLinkFlags = ["-L__idle_eh/lib", "-lunwind", "__idle_eh/lib/idle_catch.o", "-Wl,--wrap=__main_void"]

    static var cFlags: String {
        get { UserDefaults.standard.string(forKey: "cpp.cFlags") ?? defaultCFlags }
        set { UserDefaults.standard.set(newValue, forKey: "cpp.cFlags") }
    }
    static var cppFlags: String {
        get { UserDefaults.standard.string(forKey: "cpp.cppFlags") ?? defaultCppFlags }
        set { UserDefaults.standard.set(newValue, forKey: "cpp.cppFlags") }
    }

    static func split(_ flags: String) -> [String] {
        flags.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
    }

    // Programs compiled in the terminal (g++ … -o name): ./name runs them. Kept in memory only.
    static var programs: [String: (wasm: Data, source: String)] = [:]
    // gcc / g++ typed in the terminal still compiling (terminal_run waits for them)
    @MainActor static var shellBusy = 0
    // the last builds, so Run again without changes doesn't compile again
    private static var cache: [String: Data] = [:]
    private static var cacheOrder: [String] = []

    private static let mainRegex = try? NSRegularExpression(pattern: #"(^|[\s;}])(int|void)\s+main\s*\("#, options: [])

    static func hasMain(_ text: String) -> Bool {
        let r = NSRange(text.startIndex..., in: text)
        return mainRegex?.firstMatch(in: text, options: [], range: r) != nil
    }

    // the sources to compile for Run on `main`: it + the other sources of its folder without main()
    static func sources(for main: String, files: [String: String]) -> [String] {
        let dir = Workspace.parent(main)
        let others = files.keys.filter { $0 != main && Workspace.parent($0) == dir && isSource($0) }
            .filter { !hasMain(files[$0] ?? "") }
            .filter { isCpp(main) || isC($0) }          // a C program doesn't link C++ files
        return [main] + others.sorted()
    }

    // the files given to clang: the sources and every header of the folder, as a tree of folders
    static func tree(_ files: [String: String], sources: [String]) -> [String: Any] {
        var root: [String: Any] = [:]
        func put(_ path: String, _ text: String) {
            let parts = path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { return }
            func insert(_ node: [String: Any], _ i: Int) -> [String: Any] {
                var n = node
                if i == parts.count - 1 { n[parts[i]] = text; return n }
                let child = n[parts[i]] as? [String: Any] ?? [:]
                n[parts[i]] = insert(child, i + 1)
                return n
            }
            root = insert(root, 0)
        }
        for (p, t) in files where sources.contains(p) || headerExts.contains(Workspace.ext(p)) { put(p, t) }
        return root
    }

    // like bits/stdc++.h of g++ (tools/langs/c/stdc++.h)
    static let everyHeader: String = {
        let names = """
        algorithm any array atomic barrier bit bitset cassert cctype cerrno cfenv cfloat
        charconv chrono cinttypes climits clocale cmath codecvt compare complex concepts condition_variable coroutine
        cstdarg cstddef cstdint cstdio cstdlib cstring ctime cuchar cwchar cwctype deque exception
        execution expected filesystem format forward_list fstream functional future initializer_list iomanip ios iosfwd
        iostream istream iterator latch limits list locale map memory memory_resource mutex new
        numbers numeric optional ostream print queue random ranges ratio regex scoped_allocator semaphore
        set shared_mutex source_location span sstream stack stdexcept stop_token streambuf string string_view syncstream
        system_error thread tuple type_traits typeindex typeinfo unordered_map unordered_set utility valarray variant vector
        version
        """
        return "#pragma once\n" + CBuild.split(names).map { "#if __has_include(<\($0)>)\n#include <\($0)>\n#endif\n" }.joined()
    }()

    // tools/langs/c/dbg.c
    static let debugHook = """
    #ifdef __cplusplus
    extern "C" {
    #endif
    __attribute__((import_module("idle"), import_name("line"))) void __idle_line(int id, int frame);
    __attribute__((import_module("idle"), import_name("enter"))) void __idle_enter(int f, int sp);
    __attribute__((import_module("idle"), import_name("leave"))) void __idle_leave(int f);
    __attribute__((export_name("__idle_keep"), used)) void __idle_keep(void) { __idle_line(0, 0); __idle_enter(0, 0); __idle_leave(0); }
    #ifdef __cplusplus
    }
    #endif
    """

    struct Diagnostic {
        let file: String
        let line: Int
        let column: Int
        let severity: String      // error, warning, note, fatal error
        let message: String
    }

    // file:line:col: error: message
    static func diagnostics(_ text: String) -> [Diagnostic] {
        var out: [Diagnostic] = []
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            let parts = line.components(separatedBy: ": ")
            guard parts.count >= 3 else { continue }
            let loc = parts[0].split(separator: ":").map(String.init)
            guard loc.count >= 3, let l = Int(loc[loc.count - 2]), let c = Int(loc[loc.count - 1]) else { continue }
            let file = loc[0..<(loc.count - 2)].joined(separator: ":")
            let sev = parts[1]
            guard ["error", "warning", "note", "fatal error"].contains(sev) else { continue }
            out.append(Diagnostic(file: file, line: l, column: c, severity: sev,
                                  message: parts[2...].joined(separator: ": ")))
        }
        return out
    }

    // the same arguments, sources and headers = the same program
    private static func cacheKey(args: [String], sources: [String], files: [String: String]) -> String {
        var parts: [String] = []
        parts.append(args.joined(separator: " "))
        for src in sources {
            parts.append(src)
            parts.append(files[src] ?? "")
        }
        let headers: [String] = files.keys.filter { headerExts.contains(Workspace.ext($0)) }.sorted()
        for h in headers {
            parts.append(h)
            parts.append(files[h] ?? "")
        }
        return parts.joined(separator: "\u{1}")
    }

    // Compiles: nil if clang found errors (they're printed). log: lines for the terminal (kind .err / .info / .out)
    @MainActor
    static func build(sources: [String], files: [String: String], cpp: Bool, flags: [String], debug: Bool = false,
                      log: @escaping (String, OutLine.Kind) -> Void) async -> (wasm: Data?, firstError: Diagnostic?) {
        var args: [String] = [cpp ? "clang++" : "clang"] + flags
        // C++: try / catch / throw with WebAssembly exceptions (exnref) and the libc++ of wasi-sdk 34 built with
        // exceptions (headers + libraries in Assets › ClangEH, given to clang as the folder __idle_eh).
        // An exception that leaves main() prints "terminate called after throwing…" like g++ (idle_catch.o).
        let eh = cpp && !flags.contains("-fno-exceptions")
        if eh { args += ehCompileFlags }
        // #include <bits/stdc++.h>, the header of g++ with the whole library: clang doesn't have it
        var everything = false
        if cpp {
            for (p, text) in files where sources.contains(p) || headerExts.contains(Workspace.ext(p)) {
                if text.contains("bits/stdc++.h") { everything = true }
            }
        }
        if everything { args += ["-isystem", "__idle_inc"] }
        // the debugger (tools/langs/c.part.js) needs the lines and the types, and the three functions of dbg.c
        let hook = cpp ? "__idle_dbg.cpp" : "__idle_dbg.c"
        if debug { args += ["-O0", "-gdwarf-4", "-fstandalone-debug"] }
        args += sources
        if debug { args.append(hook) }
        if eh { args += ehLinkFlags }
        // printf without a newline is shown before scanf waits: the page calls fflush(NULL) (tools/langs/wasi.part.js)
        args.append("-Wl,--export=fflush")
        args += ["-o", "__idle_program.wasm"]
        var t = tree(files, sources: sources)
        if everything { t["__idle_inc"] = ["bits": ["stdc++.h": everyHeader]] as [String: Any] }
        if debug { t[hook] = debugHook }
        let key = cacheKey(args: args, sources: sources, files: files)
        if let hit = cache[key] { return (hit, nil) }
        let r = await ClangHost.shared.compile(args: args, tree: t, output: "__idle_program.wasm", eh: eh, log: log)
        let diags = diagnostics(r.diagnostics)
        // clang's own text, like a real terminal (errors red, warnings normal)
        for l in r.diagnostics.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) where !l.isEmpty {
            if debug && l.contains("__idle_dbg") { continue }
            let isErr = l.contains(": error: ") || l.contains(": fatal error: ") || l.hasPrefix("wasm-ld: error")
                || l.hasPrefix("clang++: error") || l.hasPrefix("clang: error")
            log(l, isErr ? .err : .out)
        }
        guard let w = r.wasm else {
            return (nil, diags.first { $0.severity == "error" || $0.severity == "fatal error" })
        }
        cache[key] = w
        cacheOrder.append(key)
        if cacheOrder.count > 8 { cache[cacheOrder.removeFirst()] = nil }
        return (w, nil)
    }
}

// MARK: - The compiler's web view

@MainActor
final class ClangHost: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = ClangHost()
    nonisolated static let version = "22.0.0-git20695-13"
    nonisolated static let package = "@yowasp/clang@22.0.0-git20695-13"
    nonisolated static let files = ["bundle.js", "llvm.core.wasm", "llvm.core2.wasm", "llvm.core3.wasm", "llvm.core4.wasm", "llvm-resources.tar"]
    nonisolated static let approxBytes: Int64 = 104_400_000

    enum State: Equatable {
        case idle
        case downloading(Double)
        case compiling
    }
    @Published private(set) var state: State = .idle

    nonisolated static var dir: URL { WebAssets.local(package, "gen") }
    nonisolated static var isDownloaded: Bool {
        files.allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }
    nonisolated static var downloadedSize: Int64 {
        files.reduce(Int64(0)) { s, f in
            let a = try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(f).path)
            return s + ((a?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    weak var container: UIView? { didSet { attach() } }
    private var webView: WKWebView?
    private var pageReady = false
    private var readyWaiters: [(Bool) -> Void] = []
    private var replies: [Int: ([String: Any]) -> Void] = [:]
    private var nextID = 1
    private var memoryObserver: NSObjectProtocol?
    private var lastStep = -1                  // download progress written every 25%

    private override init() {
        super.init()
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.releaseIfIdle() }
        }
    }

    // MARK: Download (first time only)

    func download(log: @escaping (String, OutLine.Kind) -> Void) async -> Bool {
        if ClangHost.isDownloaded { return true }
        log("Downloading the C/C++ compiler (clang \(ClangHost.version.split(separator: "-").first ?? "22"), first time only: about 100 MB)…", .info)
        state = .downloading(0)
        var done: Int64 = 0
        lastStep = -1
        for f in ClangHost.files {
            let dest = ClangHost.dir.appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: dest.path) {
                done += (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
                continue
            }
            var ok = false
            for base in ["https://cdn.jsdelivr.net/npm/", "https://unpkg.com/"] {
                guard let url = URL(string: base + ClangHost.package + "/gen/" + f) else { continue }
                let d = ClangDownloader()
                let start = done
                d.onProgress = { [weak self] written in
                    Task { @MainActor in
                        guard let self = self else { return }
                        let p = min(1, Double(start + written) / Double(ClangHost.approxBytes))
                        self.state = .downloading(p)
                        let step = Int(p * 4)
                        if step > self.lastStep && step < 4 {
                            self.lastStep = step
                            if step > 0 { log("  \(step * 25)%", .info) }
                        }
                    }
                }
                do {
                    try await d.fetch(url, to: dest)
                    ok = true
                    break
                } catch {
                    continue
                }
            }
            guard ok else {
                state = .idle
                log("Couldn't download the compiler: check the connection and run again.", .err)
                return false
            }
            done += (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        state = .idle
        log("The C/C++ compiler is saved on this iPad: it now works offline.", .info)
        return true
    }

    // Settings › C/C++ › Remove: the files go away (they come back at the next Run)
    func removeDownload() {
        releaseIfIdle()
        try? FileManager.default.removeItem(at: WebAssets.root.appendingPathComponent(ClangHost.package))
        objectWillChange.send()
    }

    // MARK: The page

    private func attach() {
        guard let c = container, let wv = webView, wv.superview !== c else { return }
        wv.removeFromSuperview()
        wv.frame = c.bounds
        c.addSubview(wv)
    }

    private func makeWebView() -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(ClangScheme(), forURLScheme: ClangScheme.name)
        cfg.userContentController.add(WeakClangHandler(self), name: "clang")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: cfg)
        wv.navigationDelegate = self
        wv.isUserInteractionEnabled = false
        wv.isAccessibilityElement = false
        wv.accessibilityElementsHidden = true
        return wv
    }

    private func ensurePage() async -> Bool {
        if webView != nil && pageReady { return true }
        if webView == nil {
            pageReady = false
            let wv = makeWebView()
            webView = wv
            attach()
            wv.load(URLRequest(url: URL(string: ClangScheme.name + "://host/index.html")!))
        }
        let finished = ClangFlag()
        return await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            readyWaiters.append { ok in
                guard !finished.on else { return }
                finished.on = true
                c.resume(returning: ok)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard !finished.on else { return }
                finished.on = true
                MainActor.assumeIsolated { self?.readyWaiters.removeAll() }
                c.resume(returning: false)
            }
        }
    }

    private func releaseIfIdle() {
        guard state == .idle, replies.isEmpty, let wv = webView else { return }
        wv.removeFromSuperview()
        webView = nil
        pageReady = false
    }

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any] else { return }
        if m["ready"] as? Bool == true {
            pageReady = true
            let w = readyWaiters
            readyWaiters.removeAll()
            w.forEach { $0(true) }
            return
        }
        guard let id = (m["id"] as? NSNumber)?.intValue, let reply = replies.removeValue(forKey: id) else { return }
        reply(m)
    }

    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        webView = nil
        pageReady = false
        let r = replies
        replies.removeAll()
        for (_, f) in r { f(["ok": false, "diag": "The compiler stopped: iPadOS closed it (probably too little free memory). Close other apps and run again."]) }
        let w = readyWaiters
        readyWaiters.removeAll()
        w.forEach { $0(false) }
    }

    // MARK: Compile

    struct Output {
        let wasm: Data?
        let diagnostics: String
    }

    func compile(args: [String], tree: [String: Any], output: String, eh: Bool = false,
                 log: @escaping (String, OutLine.Kind) -> Void) async -> Output {
        guard state == .idle else { return Output(wasm: nil, diagnostics: "clang: error: the compiler is busy with another file") }
        guard await download(log: log) else { return Output(wasm: nil, diagnostics: "") }
        state = .compiling
        defer { state = .idle }
        guard await ensurePage() else {
            return Output(wasm: nil, diagnostics: "clang: error: the compiler couldn't start (run again)")
        }
        let id = nextID
        nextID += 1
        let req: [String: Any] = ["args": args, "files": tree, "output": output, "eh": eh]
        guard let d = try? JSONSerialization.data(withJSONObject: req, options: [.withoutEscapingSlashes]),
              let json = String(data: d, encoding: .utf8) else {
            return Output(wasm: nil, diagnostics: "clang: error: the files couldn't be passed to the compiler")
        }
        let finished = ClangFlag()
        let m: [String: Any] = await withCheckedContinuation { c in
            replies[id] = { m in
                guard !finished.on else { return }
                finished.on = true
                c.resume(returning: m)
            }
            webView?.evaluateJavaScript("compile(\(id), \(json))", completionHandler: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
                guard !finished.on else { return }
                finished.on = true
                MainActor.assumeIsolated { self?.replies[id] = nil }
                c.resume(returning: ["ok": false, "diag": "clang: error: the compiler took more than 3 minutes"])
            }
        }
        let diag = m["diag"] as? String ?? ""
        if m["ok"] as? Bool == true, let b = m["wasm"] as? String, let w = Data(base64Encoded: b) {
            return Output(wasm: w, diagnostics: diag)
        }
        return Output(wasm: nil, diagnostics: diag.isEmpty ? "clang: error: compilation failed" : diag)
    }

    nonisolated static let page = #"""
    <!doctype html>
    <html><head><meta charset="utf-8"></head><body>
    <script type="module">
    let mod = null;
    function post(m) { window.webkit.messageHandlers.clang.postMessage(m); }
    function b64(u8) {
      let s = '';
      for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000));
      return btoa(s);
    }
    // the C++ library with exceptions: a .tar.gz of the app, unpacked once into a tree for runClang
    let ehTree = null;
    async function loadEH() {
      if (ehTree) return ehTree;
      const res = await fetch('./clang-eh.tar.gz');
      if (!res.ok) throw new Error('the C++ library with exceptions is missing');
      const tar = new Uint8Array(await new Response(res.body.pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());
      const dec = new TextDecoder();
      const field = function (o, n) { let e = o; while (e < o + n && tar[e] !== 0) e++; return dec.decode(tar.subarray(o, e)); };
      const root = {};
      let p = 0;
      while (p + 512 <= tar.length && tar[p] !== 0) {
        let name = field(p, 100);
        const prefix = field(p + 345, 155);
        if (prefix) name = prefix + '/' + name;
        const size = parseInt(field(p + 124, 12).trim() || '0', 8);
        const type = String.fromCharCode(tar[p + 156] || 48);
        p += 512;
        if (type === '0') {
          const parts = name.split('/');
          let d = root;
          for (let i = 0; i < parts.length - 1; i++) { if (!d[parts[i]]) d[parts[i]] = {}; d = d[parts[i]]; }
          d[parts[parts.length - 1]] = tar.slice(p, p + size);
        }
        p += Math.ceil(size / 512) * 512;
      }
      ehTree = root['__idle_eh'];
      return ehTree;
    }
    window.compile = async function (id, req) {
      let diag = '';
      const dec = new TextDecoder();
      const sink = (b) => { if (b) diag += dec.decode(b, { stream: true }); };
      try {
        if (!mod) mod = await import('./bundle.js');
        if (req.eh) req.files['__idle_eh'] = await loadEH();
        const out = await mod.runClang(req.args, req.files, { stdout: sink, stderr: sink });
        const w = out && out[req.output];
        if (!(w instanceof Uint8Array)) { post({ id, ok: false, diag: diag || 'clang: error: no program was made' }); return; }
        post({ id, ok: true, wasm: b64(w), diag });
      } catch (e) {
        if (e && typeof e.code === 'number') post({ id, ok: false, diag });
        else post({ id, ok: false, diag: diag + 'clang: error: ' + String((e && e.message) || e) });
      }
    };
    post({ ready: true });
    </script>
    </body></html>
    """#
}

final class ClangFlag: @unchecked Sendable { var on = false }

private final class WeakClangHandler: NSObject, WKScriptMessageHandler {
    weak var host: ClangHost?
    init(_ h: ClangHost) { host = h }
    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { host?.userContentController(uc, didReceive: message) }
    }
}

// idle-clang://host/index.html and the files of the compiler (served from the disk, in pieces)
final class ClangScheme: NSObject, WKURLSchemeHandler {
    static let name = "idle-clang"
    private var stopped = Set<ObjectIdentifier>()
    private let queue = DispatchQueue(label: "idle.clang.scheme")

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }
        let key = ObjectIdentifier(task as AnyObject)
        if path == "index.html" {
            let d = Data(ClangHost.page.utf8)
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                            headerFields: ["Content-Type": "text/html; charset=utf-8"])!)
            task.didReceive(d)
            task.didFinish()
            return
        }
        if path == "clang-eh.tar.gz" {
            // the C++ library with exceptions is in the app (Assets › ClangEH)
            guard let d = NSDataAsset(name: "ClangEH")?.data else {
                task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
                task.didFinish()
                return
            }
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                            headerFields: ["Content-Type": "application/octet-stream",
                                                           "Content-Length": String(d.count)])!)
            task.didReceive(d)
            task.didFinish()
            return
        }
        let file = ClangHost.dir.appendingPathComponent(path)
        guard ClangHost.files.contains(path), let h = try? FileHandle(forReadingFrom: file) else {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: [:])!)
            task.didFinish()
            return
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? NSNumber)?.intValue ?? 0
        let mime = path.hasSuffix(".tar") ? "application/x-tar" : WebAssets.mime(path)
        queue.async { [weak self] in
            defer { try? h.close() }
            let head = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": String(size)])!
            DispatchQueue.main.sync {
                guard self?.stopped.contains(key) == false else { return }
                task.didReceive(head)
            }
            while true {
                let chunk = h.readData(ofLength: 4 << 20)
                if chunk.isEmpty { break }
                var gone = false
                DispatchQueue.main.sync {
                    if self?.stopped.contains(key) != false { gone = true; return }
                    task.didReceive(chunk)
                }
                if gone { return }
            }
            DispatchQueue.main.sync {
                guard self?.stopped.contains(key) == false else { return }
                task.didFinish()
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        stopped.insert(ObjectIdentifier(task as AnyObject))
    }
}

// One file of the compiler, with progress (written to a temporary name, then moved)
final class ClangDownloader: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Int64) -> Void)?
    private var cont: CheckedContinuation<Void, Error>?
    private var dest: URL?

    func fetch(_ url: URL, to dest: URL) async throws {
        self.dest = dest
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.cont = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite _: Int64) {
        onProgress?(written)
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = dest else { return }
        if let r = downloadTask.response as? HTTPURLResponse, r.statusCode != 200 {
            cont?.resume(throwing: URLError(.badServerResponse))
            cont = nil
            return
        }
        do {
            let fm = FileManager.default
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let tmp = dest.appendingPathExtension("part")
            try? fm.removeItem(at: tmp)
            try fm.moveItem(at: location, to: tmp)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: tmp, to: dest)
            cont?.resume()
        } catch {
            cont?.resume(throwing: error)
        }
        cont = nil
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error {
            cont?.resume(throwing: e)
            cont = nil
        }
    }
}

// The hidden place of the compiler's web view (next to Python's and the extensions')
struct ClangHostView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.isUserInteractionEnabled = false
        v.isAccessibilityElement = false
        v.accessibilityElementsHidden = true
        ClangHost.shared.container = v
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {}
}

// MARK: - Run, and the terminal commands

extension ContentView {
    // ▶ Run on a C / C++ file: what VS Code's Code Runner types (g++ file -o name && ./name)
    func runCProgram(_ n: String, extra: TerminalSession? = nil, echo: Bool = true, debugging: Bool = false) {
        if extra == nil { revealTerminal() }
        ws.flush()
        let cpp = CBuild.isCpp(n)
        var flags = CBuild.split(cpp ? CBuild.cppFlags : CBuild.cFlags)
        if debugging { flags = flags.filter { !$0.hasPrefix("-O") && !$0.hasPrefix("-g") } + ["-g"] }
        let bps = debugging ? allBreakpoints { CBuild.isSource($0) || CBuild.headerExts.contains(Workspace.ext($0)) } : [:]
        let base = Workspace.displayName(n).components(separatedBy: ".").first ?? "program"
        let out = ShellOut(py: py, extra: extra)
        if extra == nil { terminalTitle = base } else { extra?.runTitle = base }
        if debugging { CodingStats.shared.addDebug() } else { CodingStats.shared.addRun() }
        let runner: PythonRunner = extra.map { terms.runner(for: $0) } ?? py
        ws.loadTextFiles(forFile: n) { files in
            Task { @MainActor in
                let sources = CBuild.sources(for: n, files: files)
                if echo {
                    // every source that is linked (the file + the others of its folder without main)
                    let cmd = (cpp ? "g++ " : "gcc ") + (flags + sources + ["-o", base]).joined(separator: " ")
                        + " && ./" + base
                    if let e = extra { e.write(localPrompt(e) + cmd, .cmd) } else { echoCommand(cmd) }
                }
                let r = await CBuild.build(sources: sources, files: files, cpp: cpp, flags: flags, debug: debugging) { t, k in out.log(t, k) }
                guard let wasm = r.wasm else {
                    runner.compileFailed(file: r.firstError?.file ?? n, line: r.firstError?.line ?? 0,
                                         message: r.firstError?.message ?? "compilation failed")
                    return
                }
                if debugging { runner.debugWasm(wasm, name: n, files: files, bps: bps) } else { runner.runWasm(wasm, name: n, files: files) }
            }
        }
    }

    // gcc / g++ / clang / clang++ / cc / c++ in the terminal: compiles; the program stays in memory as a.out or -o name
    // done(true) when the program was built (the next command of "g++ … && ./name" runs only then)
    func shellCompile(_ cmd: String, _ args: [String], extra: TerminalSession?, done: @escaping (Bool) -> Void = { _ in }) {
        let out = ShellOut(py: py, extra: extra)
        if args.contains("--version") || args.contains("-v") && args.count == 1 {
            out.log("clang version \(ClangHost.version.split(separator: "-").first ?? "22") (YoWASP, WebAssembly)", .out)
            out.log("Target: wasm32-unknown-wasip1 · runs inside Idle Pro, offline after the first download", .out)
            done(true)
            return
        }
        var sources: [String] = []
        var flags: [String] = []
        var output = "a.out"
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "-o", i + 1 < args.count { output = args[i + 1]; i += 2; continue }
            if a.hasPrefix("-") { flags.append(a); i += 1; continue }
            var rel = a
            if rel.hasPrefix(shellCwd + "/") { rel = String(rel.dropFirst(shellCwd.count + 1)) }
            while rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
            guard ws.names.contains(rel) else {
                out.log("\(cmd): error: no such file or directory: '\(a)'", .err)
                done(false)
                return
            }
            if CBuild.isSource(rel) { sources.append(rel) }
            i += 1
        }
        guard !sources.isEmpty else {
            out.log("\(cmd): error: no input files", .err)
            done(false)
            return
        }
        if flags.contains("-c") || flags.contains("-S") || flags.contains("-E") {
            out.log("\(cmd): only whole programs can be built here (without -c / -S / -E).", .err)
            done(false)
            return
        }
        while output.hasPrefix("./") { output = String(output.dropFirst(2)) }
        let cpp = cmd.contains("++") || sources.contains(where: CBuild.isCpp)
        ws.flush()
        CBuild.shellBusy += 1
        ws.loadTextFiles(forFile: sources[0]) { files in
            Task { @MainActor in
                let r = await CBuild.build(sources: sources, files: files, cpp: cpp, flags: flags) { t, k in out.log(t, k) }
                CBuild.shellBusy = max(0, CBuild.shellBusy - 1)
                if let w = r.wasm {
                    CBuild.programs[output] = (w, sources[0])
                    done(true)
                } else {
                    if let e = r.firstError {
                        (extra.map { self.terms.runner(for: $0) } ?? self.py).compileFailed(file: e.file, line: e.line, message: e.message)
                    }
                    done(false)
                }
            }
        }
    }

    // ./name args… — a program compiled in the terminal
    func shellRunProgram(_ first: String, _ args: [String], extra: TerminalSession?) {
        let out = ShellOut(py: py, extra: extra)
        var name = first
        while name.hasPrefix("./") { name = String(name.dropFirst(2)) }
        guard let p = CBuild.programs[name] else {
            if CBuild.isSource(name) || Workspace.ext(name) == "py" {
                out.log("zsh: permission denied: \(first)", .out)
            } else {
                out.log("zsh: no such file or directory: \(first)", .out)
            }
            return
        }
        let runner: PythonRunner = extra.map { terms.runner(for: $0) } ?? py
        if extra == nil { terminalTitle = name } else { extra?.runTitle = name }
        ws.loadTextFiles(forFile: p.source) { files in
            runner.runWasm(p.wasm, name: p.source, args: args, files: files)
        }
    }
}

// MARK: - Settings › C/C++

struct CppSettingsSection: View {
    @ObservedObject private var host = ClangHost.shared
    @State private var cFlags = CBuild.cFlags
    @State private var cppFlags = CBuild.cppFlags

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("clang \(ClangHost.version.split(separator: "-").first ?? "22") compiled for WebAssembly runs inside Idle Pro: ▶ Run on a .c or .cpp file, or gcc / g++ in the terminal. It's downloaded the first time (about 100 MB), then it works offline.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            flagRow("C flags", text: $cFlags, id: "settings.cpp.cFlags") { CBuild.cFlags = $0 }
            flagRow("C++ flags", text: $cppFlags, id: "settings.cpp.cppFlags") { CBuild.cppFlags = $0 }
            HStack(spacing: 8) {
                Text(status).font(.system(size: 12)).foregroundStyle(VS.descFg)
                Spacer(minLength: 0)
                if ClangHost.isDownloaded {
                    VSButton(title: "Remove", secondary: true) { host.removeDownload() }
                } else if case .downloading = host.state {
                    EmptyView()
                } else {
                    VSButton(title: "Download Now") {
                        Task { @MainActor in _ = await host.download { _, _ in } }
                    }
                }
                VSButton(title: "Reset Flags", secondary: true) {
                    cFlags = CBuild.defaultCFlags
                    cppFlags = CBuild.defaultCppFlags
                    CBuild.cFlags = cFlags
                    CBuild.cppFlags = cppFlags
                }
            }
        }
    }

    private var status: String {
        switch host.state {
        case .downloading(let p): return "Downloading… \(Int(p * 100))%"
        case .compiling: return "Compiling…"
        case .idle:
            if ClangHost.isDownloaded {
                return "Saved on this iPad (\(ByteCountFormatter.string(fromByteCount: ClangHost.downloadedSize, countStyle: .file)))"
            }
            return "Not downloaded yet"
        }
    }

    private func flagRow(_ title: String, text: Binding<String>, id: String, save: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(VS.fg).frame(width: 74, alignment: .leading)
            TextField("", text: text)
                .font(.system(size: 12, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 6).frame(height: 24)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                .onSubmit { save(text.wrappedValue) }
                .onChange(of: text.wrappedValue) { _, v in save(v) }
                .agentField(id, title + " of clang", text: text)
        }
    }
}
