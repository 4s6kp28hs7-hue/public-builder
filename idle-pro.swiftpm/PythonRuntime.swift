import SwiftUI
import WebKit
import UIKit

// MARK: - Terminal / debugger data

struct OutLine: Identifiable {
    // out / err: what the program prints · info: messages of the app · cmd: a command typed at the prompt
    enum Kind { case out, err, info, cmd }
    let id = UUID()
    let text: String
    let kind: Kind
    // true = the OUTPUT panel (the log of Python itself), false = the TERMINAL
    var output: Bool = false
    // written while Claude was using a tool (it typed the command, or its run printed it): drawn in orange
    var claude: Bool = ClaudeTerminal.active
    let date = Date()
    var color: Color {
        switch kind {
        case .out, .cmd: return Color(hex: 0xCCCCCC)
        case .err: return Color(hex: 0xF14C4C)
        case .info: return Color(hex: 0x8B8B8B)
        }
    }
}

// Output lives in a separate object: when Python prints, only the terminal updates
final class TerminalLog: ObservableObject {
    @Published var lines: [OutLine] = []
    // Set while the program waits for input(): the terminal shows the prompt with a text field
    @Published var inputPrompt: String?
    var submit: ((String) -> Void)?
}

// The DEBUG CONSOLE: expressions evaluated while the debugger is paused
struct ConsoleLine: Identifiable {
    enum Kind { case input, result, error }
    let id = UUID()
    let text: String
    let kind: Kind
}

final class DebugConsoleLog: ObservableObject {
    @Published var lines: [ConsoleLine] = []
}

struct DebugVar: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let value: String
}

struct DebugFrame: Identifiable {
    let id = UUID()
    let name: String
    let line: Int
}

struct DebugState {
    var line: Int
    var function: String
    var locals: [DebugVar]
    var globals: [DebugVar]
    var stack: [DebugFrame]
    var replay = false          // showing a step of the past (Step Back / Reverse Continue)
    var canStepBack = false
    var watch: [WatchValue] = []
}

// a line of WATCH: the expression and its value (or the error)
struct WatchValue: Identifiable {
    var id: String { expr }
    let expr: String
    let value: String
    let failed: Bool
}

// Weak bridge: WKUserContentController retains its handlers, this avoids a retain cycle
final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

// MARK: - Python versions and libraries (stored on the iPad)

struct PyVersion: Identifiable, Equatable {
    let id: String          // Pyodide release: also the folder name and the download path
    let python: String
    let note: String
    var cdn: String { "https://cdn.jsdelivr.net/pyodide/v\(id)/full/" }
    var title: String { "Python \(python)" }
}

struct PyPackage {
    let name: String
    let version: String
    let file: String
    let depends: [String]
}

struct FetchItem {
    let label: String
    let file: String
    let url: String
    let required: Bool
}

// A library installed from PyPI: its wheel files, plus the Pyodide libraries it needed
struct PipEntry: Codable, Identifiable, Equatable {
    var name: String
    var version: String
    var wheels: [String]
    var lock: [String]
    var id: String { name }
}

final class PythonStore: ObservableObject {
    static let shared = PythonStore()
    
    static let catalog: [PyVersion] = [
        PyVersion(id: "0.26.4", python: "3.12", note: "Default, tested with this app"),
        PyVersion(id: "0.27.7", python: "3.12", note: "Newer Pyodide, not tested yet"),
        PyVersion(id: "0.29.4", python: "3.13", note: "Not tested yet"),
        PyVersion(id: "314.0.0", python: "3.14", note: "Not tested yet")
    ]
    
    static let coreFiles = ["pyodide.js", "pyodide.mjs", "pyodide.asm.js", "pyodide.asm.mjs",
                            "pyodide.asm.wasm", "python_stdlib.zip", "pyodide-lock.json"]
    static let requiredFiles = ["pyodide.js", "pyodide.asm.wasm", "python_stdlib.zip", "pyodide-lock.json"]
    
    static let popular = ["numpy", "pandas", "matplotlib", "scipy", "sympy", "scikit-learn", "pillow",
                          "networkx", "statsmodels", "beautifulsoup4", "lxml", "requests", "regex",
                          "pyyaml", "pytz", "python-dateutil", "jinja2", "openpyxl", "pytest", "rich"]
    
    @Published var busy: Set<String> = []
    @Published var message: String?
    @Published private(set) var tick = 0
    
    // Libraries installed from PyPI
    @Published private(set) var pip: [PipEntry] = []
    @Published var pipBusy: String?
    @Published var pipMessage: String?
    let pipDir: URL
    
    private let base: URL
    private var lockCache: [String: [String: PyPackage]] = [:]
    private let pipKey = "py.pip.v1"
    
    private init() {
        base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        pipDir = base.appendingPathComponent("pypi-wheels", isDirectory: true)
        try? FileManager.default.createDirectory(at: pipDir, withIntermediateDirectories: true)
        if let d = UserDefaults.standard.data(forKey: pipKey),
           let e = try? JSONDecoder().decode([PipEntry].self, from: d) {
            pip = e
        }
    }
    
    static func fmt(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    
    var active: PyVersion {
        PythonStore.catalog.first { $0.id == SettingsStore.shared.pythonVersion } ?? PythonStore.catalog[0]
    }
    
    func dir(_ v: PyVersion) -> URL {
        var d = base.appendingPathComponent("pyodide-\(v.id)", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            var rv = URLResourceValues()
            rv.isExcludedFromBackup = true
            try? d.setResourceValues(rv)
        }
        return d
    }
    
    func isInstalled(_ v: PyVersion) -> Bool {
        let d = dir(v)
        return PythonStore.requiredFiles.allSatisfy {
            FileManager.default.fileExists(atPath: d.appendingPathComponent($0).path)
        }
    }
    
    private func fileSize(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
    
    func bytes(in d: URL, skipCore: Bool = false) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var total: Int64 = 0
        for f in files {
            if skipCore && PythonStore.coreFiles.contains(f.lastPathComponent) { continue }
            total += fileSize(f)
        }
        return total
    }
    
    // Downloads the files that aren't on the iPad yet. Returns an error message, or nil if all went well.
    private static func fetch(_ items: [FetchItem], to d: URL) async -> String? {
        for it in items {
            let local = d.appendingPathComponent(it.file)
            if FileManager.default.fileExists(atPath: local.path) { continue }
            guard let url = URL(string: it.url) else { continue }
            do {
                let (data, resp) = try await URLSession.shared.data(from: url)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 {
                    try data.write(to: local, options: .atomic)
                } else if it.required {
                    return "Couldn't download \(it.label) (server answered \(status))."
                }
            } catch {
                return "Couldn't download \(it.label). Check your internet connection."
            }
        }
        return nil
    }
    
    // MARK: Versions
    
    func downloadVersion(_ v: PyVersion) {
        let key = "v:" + v.id
        guard !busy.contains(key) else { return }
        busy.insert(key)
        message = nil
        let d = dir(v)
        let items = PythonStore.coreFiles.map {
            FetchItem(label: $0, file: $0, url: v.cdn + $0, required: PythonStore.requiredFiles.contains($0))
        }
        Task {
            let failure = await PythonStore.fetch(items, to: d)
            await MainActor.run {
                self.busy.remove(key)
                self.message = failure
                self.lockCache[v.id] = nil
                self.tick += 1
            }
        }
    }
    
    func deleteVersion(_ v: PyVersion) {
        guard v.id != active.id else { return }
        try? FileManager.default.removeItem(at: dir(v))
        lockCache[v.id] = nil
        tick += 1
    }
    
    // MARK: Libraries (the ones Pyodide already includes)
    
    func packages(for v: PyVersion) -> [String: PyPackage] {
        if let c = lockCache[v.id] { return c }
        let url = dir(v).appendingPathComponent("pyodide-lock.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pk = root["packages"] as? [String: Any] else { return [:] }
        var out: [String: PyPackage] = [:]
        for (k, any) in pk {
            guard let o = any as? [String: Any], let file = o["file_name"] as? String else { continue }
            out[k] = PyPackage(name: (o["name"] as? String) ?? k,
                               version: (o["version"] as? String) ?? "",
                               file: file,
                               depends: (o["depends"] as? [String]) ?? [])
        }
        if !out.isEmpty { lockCache[v.id] = out }
        return out
    }
    
    func closure(of name: String, in pk: [String: PyPackage]) -> [String] {
        var seen = Set<String>()
        var stack = [name]
        var out: [String] = []
        while let n = stack.popLast() {
            if seen.contains(n) { continue }
            seen.insert(n)
            out.append(n)
            for d in pk[n]?.depends ?? [] { stack.append(d) }
        }
        return out
    }
    
    func isDownloaded(_ name: String, _ pk: [String: PyPackage], _ d: URL) -> Bool {
        for n in closure(of: name, in: pk) {
            guard let p = pk[n] else { continue }
            if !FileManager.default.fileExists(atPath: d.appendingPathComponent(p.file).path) { return false }
        }
        return true
    }
    
    func closureBytes(_ name: String, _ pk: [String: PyPackage], _ d: URL) -> Int64 {
        var total: Int64 = 0
        for n in closure(of: name, in: pk) {
            guard let p = pk[n] else { continue }
            total += fileSize(d.appendingPathComponent(p.file))
        }
        return total
    }
    
    private func tops(_ v: PyVersion) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "py.tops.\(v.id)") ?? [])
    }
    
    private func saveTops(_ t: Set<String>, _ v: PyVersion) {
        UserDefaults.standard.set(Array(t), forKey: "py.tops.\(v.id)")
    }
    
    // done: nil = downloaded, otherwise the error (used by pip install for the libraries Python already includes)
    func downloadPackage(_ name: String, done: ((String?) -> Void)? = nil) {
        let v = active
        let key = "p:" + name
        let pk = packages(for: v)
        guard !busy.contains(key), pk[name] != nil else { done?(pk[name] == nil ? "Unknown library" : nil); return }
        busy.insert(key)
        message = nil
        let d = dir(v)
        let items: [FetchItem] = closure(of: name, in: pk).compactMap { n in
            guard let p = pk[n] else { return nil }
            return FetchItem(label: p.name, file: p.file, url: v.cdn + p.file, required: true)
        }
        Task {
            let failure = await PythonStore.fetch(items, to: d)
            await MainActor.run {
                if failure == nil {
                    var t = self.tops(v)
                    t.insert(name)
                    self.saveTops(t, v)
                }
                self.busy.remove(key)
                self.message = failure
                self.tick += 1
                done?(failure)
            }
        }
    }
    
    // Deletes the library and the libraries it needed, unless another downloaded library still uses them
    func deletePackage(_ name: String) {
        let v = active
        let pk = packages(for: v)
        let d = dir(v)
        var t = tops(v)
        t.remove(name)
        saveTops(t, v)
        var needed = Set<String>()
        for x in t { needed.formUnion(closure(of: x, in: pk)) }
        for n in closure(of: name, in: pk) where !needed.contains(n) {
            if let p = pk[n] { try? FileManager.default.removeItem(at: d.appendingPathComponent(p.file)) }
        }
        tick += 1
    }
    
    // Settings › Storage: every library of every version, except the ones the PyPI installs need
    func deleteAllPackages() {
        for v in PythonStore.catalog where isInstalled(v) {
            let pk = packages(for: v)
            let d = dir(v)
            let kept = Set(pip.flatMap { $0.lock }.compactMap { pk[$0]?.file } + PythonStore.coreFiles)
            for p in pk.values where !kept.contains(p.file) {
                try? FileManager.default.removeItem(at: d.appendingPathComponent(p.file))
            }
            saveTops([], v)
        }
        tick += 1
    }
    
    // MARK: Libraries installed from PyPI
    
    private func savePip() {
        if let d = try? JSONEncoder().encode(pip) { UserDefaults.standard.set(d, forKey: pipKey) }
    }
    
    func finishPip(name: String, version: String, wheels: [String], lock: [String]) {
        var unique: [String] = []
        for w in wheels where !unique.contains(w) { unique.append(w) }
        let entry = PipEntry(name: name, version: version, wheels: unique, lock: lock)
        if let i = pip.firstIndex(where: { $0.name == name }) {
            pip[i] = entry
        } else {
            pip.append(entry)
        }
        savePip()
        tick += 1
    }
    
    // Deletes wheel files that no installed library uses
    func removeUnreferenced(_ files: [String]) {
        let keep = Set(pip.flatMap { $0.wheels })
        for f in files where !keep.contains(f) {
            try? FileManager.default.removeItem(at: pipDir.appendingPathComponent(f))
        }
    }
    
    func deletePip(_ name: String) {
        guard let e = pip.first(where: { $0.name == name }) else { return }
        pip.removeAll { $0.name == name }
        savePip()
        removeUnreferenced(e.wheels)
        tick += 1
    }
    
    // Size on disk: the wheels from PyPI plus the Pyodide libraries it needed
    func pipBytes(_ e: PipEntry) -> Int64 {
        var total = e.wheels.reduce(Int64(0)) { $0 + fileSize(pipDir.appendingPathComponent($1)) }
        let v = active
        let pk = packages(for: v)
        let d = dir(v)
        for n in e.lock {
            if let p = pk[n] { total += fileSize(d.appendingPathComponent(p.file)) }
        }
        return total
    }
    
    func pipFileCount(_ e: PipEntry) -> Int { e.wheels.count + e.lock.count }
    
    // What Python has to reinstall at every start (from the iPad, without internet)
    func pipSpecJSON() -> String {
        var wheels: [String] = []
        var lock: [String] = []
        for e in pip {
            for w in e.wheels where !wheels.contains(w) {
                if FileManager.default.fileExists(atPath: pipDir.appendingPathComponent(w).path) { wheels.append(w) }
            }
            for l in e.lock where !lock.contains(l) { lock.append(l) }
        }
        let urls = wheels.map { "pyapp://localhost/pypi/" + ($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0) }
        let obj: [String: Any] = ["lock": lock, "wheels": urls]
        guard let d = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: d, encoding: .utf8) else { return "{\"lock\":[],\"wheels\":[]}" }
        return s
    }
}

// MARK: - Serves the Python engine to the web view from the iPad (pyapp://localhost/...)
// - /pyodide/...  Python itself and its libraries: from the iPad, downloaded once if missing
// - /pypi/...     libraries installed from PyPI: from the iPad only
// - /net/<url>    requests to pypi.org: made here by the app (no web view restrictions) and passed on to Python

final class PyodideScheme: NSObject, WKURLSchemeHandler {
    static let scheme = "pyapp"
    static let indexURL = URL(string: "pyapp://localhost/index.html")!
    
    private var active = Set<ObjectIdentifier>()
    private var announced = false
    var indexHTML = ""
    var onLog: ((String, OutLine.Kind) -> Void)?
    private(set) var downloaded = false
    
    // the open folder: /ws/<path> serves its files that aren't text to Python (PDFs, images…)
    var workspaceRoot: URL?

    // While a library is being installed, every .whl file passing through is saved on the iPad
    var captureWheels = false
    var captured: [String] = []
    
    static func mime(_ name: String) -> String {
        let n = name.lowercased()
        if n.hasSuffix(".js") || n.hasSuffix(".mjs") { return "text/javascript" }
        if n.hasSuffix(".wasm") { return "application/wasm" }
        if n.hasSuffix(".json") { return "application/json" }
        if n.hasSuffix(".zip") || n.hasSuffix(".whl") { return "application/zip" }
        return "application/octet-stream"
    }
    
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let task = urlSchemeTask
        active.insert(ObjectIdentifier(task as AnyObject))
        guard let url = task.request.url else { fail(task, URLError(.badURL)); return }
        let path = url.path
        
        if path == "/index.html" || path == "/" {
            let page = indexHTML.replacingOccurrences(of: "__PIPSPEC__", with: PythonStore.shared.pipSpecJSON())
            respond(task, url, Data(page.utf8), "text/html; charset=utf-8")
            return
        }
        
        // Requests to PyPI, made by the app
        if path.hasPrefix("/net/") {
            let prefix = "pyapp://localhost/net/"
            let abs = url.absoluteString
            guard abs.hasPrefix(prefix),
                  let target = String(abs.dropFirst(prefix.count)).removingPercentEncoding,
                  let remote = URL(string: target),
                  let host = remote.host,
                  host == "pypi.org" || host == "files.pythonhosted.org" else {
                fail(task, URLError(.badURL))
                return
            }
            proxy(task, url, remote)
            return
        }
        
        // A file of the folder that isn't text, for Python (only inside the folder, at most 50 MB)
        if path.hasPrefix("/ws/") {
            let rel = String(path.dropFirst("/ws/".count))
            guard let root = workspaceRoot, !rel.isEmpty, ExtensionHost.insideFolder(rel) != nil else {
                fail(task, URLError(.badURL))
                return
            }
            let local = root.appendingPathComponent(rel)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                let size = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size <= Workspace.pythonBinaryLimit, let data = Workspace.coordReadData(local) {
                    DispatchQueue.main.async { self.respond(task, url, data, "application/octet-stream") }
                } else {
                    DispatchQueue.main.async { self.fail(task, URLError(.fileDoesNotExist)) }
                }
            }
            return
        }

        // TypeScript: the compiler in the app and the page code (TSRuntime.swift)
        if path.hasPrefix("/ts/") {
            if let (data, mime) = TSHost.file(String(path.dropFirst("/ts/".count))) {
                respond(task, url, data, mime)
            } else {
                fail(task, URLError(.fileDoesNotExist))
            }
            return
        }

        // Libraries installed from PyPI: served from the iPad only
        if path.hasPrefix("/pypi/") {
            let name = String(path.dropFirst("/pypi/".count))
            guard !name.isEmpty, !name.contains("..") else { fail(task, URLError(.badURL)); return }
            let local = PythonStore.shared.pipDir.appendingPathComponent(name)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                if let data = try? Data(contentsOf: local) {
                    DispatchQueue.main.async { self.respond(task, url, data, "application/zip") }
                } else {
                    DispatchQueue.main.async { self.fail(task, URLError(.fileDoesNotExist)) }
                }
            }
            return
        }
        
        guard path.hasPrefix("/pyodide/") else { fail(task, URLError(.fileDoesNotExist)); return }
        let name = String(path.dropFirst("/pyodide/".count))
        guard !name.isEmpty, !name.contains("..") else { fail(task, URLError(.badURL)); return }
        
        let version = PythonStore.shared.active
        let local = PythonStore.shared.dir(version).appendingPathComponent(name)
        let cdn = version.cdn
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            if let data = try? Data(contentsOf: local) {
                DispatchQueue.main.async { self.respond(task, url, data, PyodideScheme.mime(name)) }
            } else {
                self.download(name, cdn, url, task, local)
            }
        }
    }
    
    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        active.remove(ObjectIdentifier(urlSchemeTask as AnyObject))
    }
    
    private func proxy(_ task: WKURLSchemeTask, _ url: URL, _ remote: URL) {
        let name = remote.lastPathComponent
        let isWheel = name.lowercased().hasSuffix(".whl") && !name.contains("..")
        let capture = captureWheels && isWheel
        let local = PythonStore.shared.pipDir.appendingPathComponent(name)
        var req = URLRequest(url: remote)
        req.timeoutInterval = 90
        if let accept = task.request.value(forHTTPHeaderField: "Accept") {
            req.setValue(accept, forHTTPHeaderField: "Accept")
        }
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            guard let self = self else { return }
            let http = resp as? HTTPURLResponse
            if capture, let data = data, http?.statusCode == 200 {
                try? data.write(to: local, options: .atomic)
            }
            DispatchQueue.main.async {
                guard let data = data, err == nil, let http = http else {
                    self.onLog?("Couldn't reach \(remote.host ?? "PyPI"). Check your internet connection.", .err)
                    self.fail(task, err ?? URLError(.badServerResponse))
                    return
                }
                if capture, http.statusCode == 200, !self.captured.contains(name) {
                    self.captured.append(name)
                }
                if http.statusCode != 200 {
                    self.onLog?("\(remote.host ?? "PyPI") answered \(http.statusCode) for \(remote.path)", .err)
                }
                let type = http.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
                self.respond(task, url, data, type, status: http.statusCode)
            }
        }.resume()
    }
    
    private func download(_ name: String, _ cdn: String, _ url: URL, _ task: WKURLSchemeTask, _ local: URL) {
        guard let remote = URL(string: cdn + name) else {
            DispatchQueue.main.async { self.fail(task, URLError(.badURL)) }
            return
        }
        DispatchQueue.main.async {
            if !self.announced {
                self.announced = true
                self.onLog?("Downloading Python (first time only)…", .info)
            }
        }
        URLSession.shared.dataTask(with: remote) { [weak self] data, resp, err in
            guard let self = self else { return }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let data = data, err == nil, status == 200 {
                try? data.write(to: local, options: .atomic)
                DispatchQueue.main.async {
                    self.downloaded = true
                    self.respond(task, url, data, PyodideScheme.mime(name))
                }
            } else {
                DispatchQueue.main.async {
                    self.onLog?("Couldn't get \(name). If it's a library, download it in Settings > Libraries while online. For Python itself, connect to the internet once.", .err)
                    self.fail(task, err ?? URLError(.badServerResponse))
                }
            }
        }.resume()
    }
    
    private func respond(_ task: WKURLSchemeTask, _ url: URL, _ data: Data, _ mime: String, status: Int = 200) {
        let id = ObjectIdentifier(task as AnyObject)
        guard active.contains(id) else { return }
        active.remove(id)
        let headers = [
            "Content-Type": mime,
            "Content-Length": String(data.count),
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store"
        ]
        if let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) {
            task.didReceive(resp)
            task.didReceive(data)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.cannotParseResponse))
        }
    }
    
    private func fail(_ task: WKURLSchemeTask, _ error: Error) {
        let id = ObjectIdentifier(task as AnyObject)
        guard active.contains(id) else { return }
        active.remove(id)
        task.didFailWithError(error)
    }
}

// MARK: - Python runner

final class PythonRunner: NSObject, ObservableObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    // The settings screen talks to the running interpreter through this
    static weak var current: PythonRunner?
    
    @Published var ready = false
    @Published var running = false
    var onFilesWritten: (([String: String]) -> Void)?     // the workspace saves what the program wrote
    // the folder and its files that aren't text (path → "size:date"): Python copies the new or changed ones
    // before each run, from pyapp://localhost/ws/… (served by PyodideScheme from the folder)
    var workspace: (() -> (URL, [String: String])?)?
    // Notebooks: the cell that is running, and who waits for each result
    @Published private(set) var cellBusy: String?
    private var cellReplies: [String: (NotebookCellResult) -> Void] = [:]
    @Published var installing = false
    @Published var waitingInput = false
    @Published var loadFailed = false
    @Published var debug: DebugState?
    @Published var debugFile: String?
    @Published private(set) var webView: WKWebView
    // The last error of a run: file, line and message (red line + banner in the editor)
    @Published private(set) var errorLine: Int?
    @Published private(set) var errorFile: String?
    @Published private(set) var errorMessage: String?
    private var runName: String?
    // Step-by-step visualizer: the recorded run, shown by VisualizerOverlay
    @Published var viz: VizTrace?
    @Published var vizLoading = false
    private var runErrored = false                // an error was printed during this run (for the extensions)
    private var runStarted: Date?                 // for the [perf] line in OUTPUT             // Visualize pressed: the window shows "Recording…" until the steps arrive
    private var vizParsing = false
    @Published var vizFile: String?
    private var vizCode = ""
    @Published private(set) var vizSteps = 0      // recorded so far (the bar of the window)
    static let vizLimit = 5000                    // the same number is in runViz (the page of Python)
    private var vizBuilder = VizBuilder()
    private let vizQueue = DispatchQueue(label: "idle.viz", qos: .userInitiated)
    // Interactive mode (python3 at the prompt): >>> or ... while a block is open
    @Published var replActive = false
    @Published var replMore = false
    let term: TerminalLog
    // false: the Python of an extra terminal (split terminal, phase 3): its own process, not the one of
    // Run, the debugger, notebooks and Settings (PythonRunner.current)
    let primary: Bool
    let console = DebugConsoleLog()
    let scheme: PyodideScheme
    private var pendingReply: ((String?) -> Void)?
    private var inputReply: ((String?) -> Void)?
    private var buffer: [OutLine] = []
    private var flushScheduled = false
    
    private let html = """
    <html><head><meta charset="utf-8"></head><body>
    <script src="pyapp://localhost/pyodide/pyodide.js"></script>
    <script>
    let pyodide;
    const PIPSPEC = __PIPSPEC__;
    function post(t, s) { window.webkit.messageHandlers.py.postMessage({type: t, text: s}); }
    
    // Requests to PyPI go through the app (pyapp://localhost/net/...), which makes them outside the web view
    const origFetch = window.fetch.bind(window);
    window.fetch = function(input, init) {
      try {
        const url = (typeof input === "string") ? input : ((input && input.url) ? input.url : String(input));
        if (url.startsWith("https://pypi.org/") || url.startsWith("https://files.pythonhosted.org/")) {
          const headers = (init && init.headers) ? init.headers : ((input && input.headers) ? input.headers : undefined);
          return origFetch("pyapp://localhost/net/" + encodeURIComponent(url), {headers: headers});
        }
      } catch (e) {}
      return origFetch(input, init);
    };
    
    function report(e) {
      const m = String(e.message || e);
      post('err', m);
      if (/Couldn't load package|Failed to fetch|Load failed/i.test(m)) {
        post('err', "Tip: if this is a library, download it first in Settings > Libraries (internet needed once).");
      }
    }
    
    async function restorePip(spec) {
      if (!spec) return;
      const lock = spec.lock || [];
      const wheels = spec.wheels || [];
      if (lock.length === 0 && wheels.length === 0) return;
      try {
        if (lock.length > 0) await pyodide.loadPackage(lock);
        if (wheels.length > 0) {
          await pyodide.loadPackage("micropip");
          pyodide.globals.set("_pip_urls", pyodide.toPy(wheels));
          await pyodide.runPythonAsync(`
    import micropip
    await micropip.install(list(_pip_urls), deps=False)
    `);
        }
      } catch (e) {
        post('err', "Couldn't restore the installed libraries: " + String(e.message || e));
      }
    }
    
    // A library of Pyodide (numpy, pandas, matplotlib…) by its name; true = it's loaded
    async function loadIfPyodide(n) {
      const key = n.toLowerCase().split("_").join("-");
      const has = () => Object.keys(pyodide.loadedPackages).some(k => k.toLowerCase().split("_").join("-") === key);
      if (has()) return true;
      try { await pyodide.loadPackage(n, {messageCallback: () => {}, errorCallback: () => {}}); } catch (e) {}
      return has();
    }

    // When the normal install fails because a dependency asks for a version of a compiled library
    // (numpy, pandas…) that isn't on PyPI as pure Python: the library is installed alone, and each
    // dependency comes from Pyodide's own builds (whatever their version) or from PyPI the same way.
    async function pipRelaxed(name, depth, seen) {
      const key = name.toLowerCase().split("_").join("-");
      if (depth > 8 || seen.has(key)) return;
      seen.add(key);
      if (await loadIfPyodide(name)) return;
      pyodide.globals.set("_pip_one", name);
      await pyodide.runPythonAsync(`
    import micropip
    await micropip.install(_pip_one, deps=False)
    `);
      const reqs = JSON.parse(String(pyodide.runPython("_pip_requirements(_pip_one)")));
      for (const r of reqs) {
        try { await pipRelaxed(r, depth + 1, seen); } catch (e) {
          post('err', "Skipped the dependency " + r + ": " + String(e.message || e).split(String.fromCharCode(10))[0]);
        }
      }
    }

    async function pipInstall(name) {
      try {
        await pyodide.loadPackage(["micropip", "packaging"]);
      } catch (e) {
        post('piperr', String(e.message || e));
        return;
      }
      const before = new Set(Object.keys(pyodide.loadedPackages));
      pyodide.globals.set("_pip_name", name);
      let relaxed = false;
      try {
        await pyodide.runPythonAsync(`
    import micropip
    await micropip.install(_pip_name, keep_going=True)
    `);
      } catch (e) {
        const m = String(e.message || e);
        if (!/pure Python 3 wheel/i.test(m)) { post('piperr', m); return; }
        try {
          relaxed = true;
          await pipRelaxed(name, 0, new Set());
        } catch (e2) {
          post('piperr', String(e2.message || e2));
          return;
        }
      }
      const lock = Object.keys(pyodide.loadedPackages).filter(k => !before.has(k));
      let ver = "";
      try {
        ver = String(await pyodide.runPythonAsync(`
    import importlib.metadata as _im
    _im.version(_pip_name)
    `));
      } catch (e) {}
      post('pipdone', JSON.stringify({name: name, lock: lock, version: ver, relaxed: relaxed}));
    }

    async function init() {
      try {
        pyodide = await loadPyodide({indexURL: "pyapp://localhost/pyodide/"});
        pyodide.setStdout({batched: s => post('out', s)});
        pyodide.setStderr({batched: s => post('err', s)});
        pyodide.runPython(`
    import builtins, js, sys, json, types
    
    def _input(prompt=""):
        try:
            sys.stdout.flush()
        except Exception:
            pass
        r = js.prompt(str(prompt))
        r = "" if r is None else str(r)
        print(str(prompt) + r)
        return r
    builtins.input = _input
    
    class _DebugStop(BaseException):
        pass
    
    def _fmt(v):
        try:
            r = repr(v)
        except Exception:
            r = "<repr unavailable>"
        return r if len(r) <= 120 else r[:117] + "..."
    
    def _vars(d):
        out = []
        for k, v in list(d.items()):
            if k.startswith("_"):
                continue
            if isinstance(v, (types.ModuleType, types.FunctionType, types.BuiltinFunctionType, type)):
                continue
            out.append([k, type(v).__name__, _fmt(v)])
        return out
    
    # Time travel: every line the debugger sees is recorded (position, variables, call stack), so
    # Step Back and Reverse Continue can go back through what already happened. Going forward again
    # replays the recording up to the present, then the program runs for real.
    _DBG_HISTORY = 5000

    class _Dbg:
        def __init__(self, bps, first):
            self.watches = []
            self.bps = set(bps)
            self.mode = "into" if first else "continue"
            self.depth = 0
            self.target = 0
            self.hist = []
            # the file followed: the program of Run ("<main>") or, for Debug Test, the test file run by pytest
            self.fname = "<main>"
            self.entry = set()        # Debug Test with no breakpoints: it stops at the first line of these functions
            self.stopped = False

        def trace(self, frame, event, arg):
            if self.stopped or frame.f_code.co_filename != self.fname:
                return None
            if event == "call":
                self.depth += 1
                if frame.f_code.co_name in self.entry:
                    self.mode = "into"
            elif event == "return":
                self.depth -= 1
            elif event == "line":
                self.check(frame)
            return self.trace

        def snap(self, frame):
            stack = []
            f = frame
            while f is not None:
                if f.f_code.co_filename == self.fname:
                    stack.append([f.f_code.co_name, f.f_lineno])
                f = f.f_back
            at_module = frame.f_locals is frame.f_globals
            return {
                "line": frame.f_lineno,
                "func": frame.f_code.co_name,
                "locals": [] if at_module else _vars(frame.f_locals),
                "globals": _vars(frame.f_globals),
                "stack": stack,
                "depth": self.depth,
            }

        def check(self, frame):
            self.hist.append(self.snap(frame))
            if len(self.hist) > _DBG_HISTORY:
                del self.hist[0:500]
            ln = frame.f_lineno
            stop = ln in self.bps
            if self.mode == "into":
                stop = True
            elif self.mode == "over" and self.depth <= self.target:
                stop = True
            elif self.mode == "out" and self.depth < self.target:
                stop = True
            if stop:
                self.pause(frame)

        # the next recorded step for a forward command while looking at the past (None = the present)
        def forward(self, pos, live, mode, d0):
            for j in range(pos + 1, live + 1):
                h = self.hist[j]
                if mode == "into" or h["line"] in self.bps:
                    return j
                if mode == "over" and h["depth"] <= d0:
                    return j
                if mode == "out" and h["depth"] < d0:
                    return j
            return None

        def pause(self, frame):
            live = len(self.hist) - 1
            pos = live
            ev = None
            while True:
                payload = dict(self.hist[pos])
                payload["replay"] = pos < live
                payload["back"] = pos > 0
                if ev is not None:
                    payload["eval"] = ev
                    ev = None
                # WATCH: the expressions of the user, worked out in the paused frame (only for the present step)
                wl = []
                for w in self.watches:
                    if pos < live:
                        wl.append([w, "not available while stepping back", True])
                        continue
                    try:
                        wl.append([w, _fmt(eval(compile(w, "<watch>", "eval"), frame.f_globals, frame.f_locals)), False])
                    except BaseException as e:
                        wl.append([w, type(e).__name__ + ": " + str(e), True])
                payload["watch"] = wl
                cmd = js.prompt("@@DBG@@" + json.dumps(payload))
                cmd = "continue" if cmd is None else str(cmd)
                if cmd.startswith("watches:"):
                    try:
                        self.watches = [str(x) for x in json.loads(cmd[8:])]
                    except Exception:
                        pass
                    continue
                if cmd.startswith("eval:"):
                    src = cmd[5:]
                    if pos < live:
                        ev = [src, "Not available while stepping back: go forward to the present step first.", True]
                        continue
                    # Debug Console: an expression (its value is shown) or a statement (it is run)
                    try:
                        try:
                            code = compile(src, "<debug>", "eval")
                            ev = [src, _fmt(eval(code, frame.f_globals, frame.f_locals)), False]
                        except SyntaxError:
                            exec(compile(src, "<debug>", "exec"), frame.f_globals, frame.f_locals)
                            ev = [src, "", False]
                            # the variables may have changed: the present step is recorded again
                            self.hist[live] = self.snap(frame)
                    except BaseException as e:
                        ev = [src, type(e).__name__ + ": " + str(e), True]
                    continue
                if cmd == "stop":
                    self.stopped = True
                    raise _DebugStop()
                if cmd == "back":
                    if pos > 0:
                        pos -= 1
                    continue
                if cmd == "rcontinue":
                    j = pos - 1
                    while j > 0 and self.hist[j]["line"] not in self.bps:
                        j -= 1
                    pos = max(j, 0)
                    continue
                mode = cmd if cmd in ("into", "over", "out") else "continue"
                d0 = self.hist[pos]["depth"]
                if pos < live:
                    j = self.forward(pos, live, mode, d0)
                    if j is not None:
                        pos = j
                        continue
                self.mode = mode
                self.target = d0
                return

    # Every run starts from a clean namespace, like a new python3 process: a program that does
    # list = [...] can't break the next run (or the helpers of Idle, which live in another namespace)
    # plt.show() in a file: the figures go to the app (a window with the plot, like matplotlib's)
    def _idle_show(*a, **k):
        import io, base64
        plt = sys.modules.get("matplotlib.pyplot")
        if plt is None:
            return
        for n in plt.get_fignums():
            buf = io.BytesIO()
            plt.figure(n).savefig(buf, format="png", dpi=110, bbox_inches="tight")
            js.post("plot", base64.b64encode(buf.getvalue()).decode())
        plt.close("all")
    
    def _prep_plots(code):
        if "matplotlib" not in code and "pyplot" not in code:
            return
        import os
        os.environ["MPLBACKEND"] = "AGG"
        try:
            import matplotlib
            matplotlib.use("agg")
            import matplotlib.pyplot as plt
            plt.show = _idle_show
        except Exception:
            pass
    
    def _run_user(code):
        g = {"__name__": "__main__", "__builtins__": builtins}
        # the text of the program, so a traceback shows the line of the error (like python3)
        import linecache
        linecache.cache["<main>"] = (len(code), None, code.splitlines(True), "<main>")
        _prep_plots(code)
        try:
            exec(compile(code, "<main>", "exec"), g)
        except SystemExit as e:
            if e.code not in (None, 0):
                print(e.code, file=sys.stderr)
    
    def _run_debug(code, bps_json, first):
        d = _Dbg(json.loads(bps_json), first)
        g = {"__name__": "__main__"}
        _prep_plots(code)
        sys.settrace(d.trace)
        try:
            exec(compile(code, "<main>", "exec"), g)
        except _DebugStop:
            pass
        finally:
            sys.settrace(None)
    
    # Debug Test: the runner of the Testing view (pytest) runs under the debugger, which follows the test file
    def _run_debug_file(code, bps_json, first, fname, entry_json):
        d = _Dbg(json.loads(bps_json), first)
        d.fname = fname
        d.entry = set(json.loads(entry_json or "[]"))
        g = {"__name__": "__idle_tests__", "__builtins__": builtins}
        sys.settrace(d.trace)
        try:
            exec(compile(code, "<idle-tests>", "exec"), g)
        except _DebugStop:
            pass
        finally:
            sys.settrace(None)

    # --- Interactive mode (python3 with no file): the >>> prompt of the terminal
    import codeop, traceback
    _repl_state = {"ns": None, "buf": []}
    
    def _repl_reset():
        _repl_state["ns"] = {"__name__": "__main__", "__builtins__": builtins}
        _repl_state["buf"] = []
        banner = "Python " + sys.version + " on " + sys.platform + chr(10)
        banner += 'Type "help", "copyright", "credits" or "license" for more information.'
        return json.dumps({"banner": banner})
    
    def _repl_push(line):
        st = _repl_state
        if st["ns"] is None:
            _repl_reset()
        if not st["buf"] and line.strip() in ("exit", "quit", "exit()", "quit()"):
            return json.dumps({"exit": True})
        st["buf"].append(line)
        src = chr(10).join(st["buf"])
        try:
            code = codeop.compile_command(src, "<stdin>", "single")
        except (SyntaxError, OverflowError, ValueError) as e:
            st["buf"] = []
            return json.dumps({"err": "".join(traceback.format_exception_only(type(e), e))})
        if code is None:
            return json.dumps({"more": True})
        st["buf"] = []
        result = {}
        try:
            exec(code, st["ns"])
        except SystemExit:
            result = {"exit": True}
        except BaseException as e:
            tb = e.__traceback__.tb_next if e.__traceback__ is not None else None
            result = {"err": "".join(traceback.format_exception(type(e), e, tb))}
        try:
            sys.stdout.flush()
        except Exception:
            pass
        return json.dumps(result)
    
    # --- Files of the workspace folder: open("data.csv") and "import mymodule" work like on a computer
    import os, importlib
    
    _ws_snapshot = {}
    
    # --- SQL files (.sql): run on a new in-memory SQLite database, results as tables like sqlite3 ".mode table"
    def _sql_table(cols, rows):
        def cell(v):
            if v is None:
                return "NULL"
            if isinstance(v, bytes):
                return "x'" + v.hex() + "'"
            return str(v)
        data = [[cell(v) for v in r] for r in rows]
        w = [len(str(c)) for c in cols]
        for r in data:
            for i, v in enumerate(r):
                w[i] = max(w[i], len(v))
        sep = "+" + "+".join("-" * (x + 2) for x in w) + "+"
        print(sep)
        print("| " + " | ".join(str(c).ljust(w[i]) for i, c in enumerate(cols)) + " |")
        print(sep)
        for r, raw in zip(data, rows):
            parts = []
            for i, v in enumerate(r):
                num = isinstance(raw[i], (int, float)) and not isinstance(raw[i], bool)
                parts.append(v.rjust(w[i]) if num else v.ljust(w[i]))
            print("| " + " | ".join(parts) + " |")
        print(sep)

    def _run_sql(code):
        import sqlite3
        stmts = []
        cur = ""
        line = 1
        start = 1
        for ch in code:
            if not cur.strip() and not ch.isspace():
                start = line
            cur += ch
            if ch == chr(10):
                line += 1
            if ch == ";" and sqlite3.complete_statement(cur):
                stmts.append((start, cur))
                cur = ""
        if cur.strip():
            stmts.append((start, cur))
        con = sqlite3.connect(":memory:")
        try:
            for start, sql in stmts:
                try:
                    c = con.execute(sql)
                except sqlite3.OperationalError as e:
                    print("Parse error near line " + str(start) + ": " + str(e), file=sys.stderr)
                    return json.dumps([start, str(e)])
                except sqlite3.Error as e:
                    print("Runtime error near line " + str(start) + ": " + str(e), file=sys.stderr)
                    return json.dumps([start, str(e)])
                if c.description:
                    rows = c.fetchall()
                    if rows:
                        _sql_table([d[0] for d in c.description], rows)
            con.commit()
        finally:
            con.close()
        return json.dumps([0, ""])

    # The dependencies of an installed library (only those that apply here), for pipRelaxed
    def _pip_requirements(name):
        import importlib.metadata as im
        try:
            reqs = im.requires(name) or []
        except Exception:
            return json.dumps([])
        try:
            from packaging.requirements import Requirement
        except Exception:
            Requirement = None
        out = []
        for r in reqs:
            if Requirement is None:
                if "extra" in r:
                    continue
                n = r.split(";")[0].strip()
                for ch in "<>=!~[( ":
                    n = n.split(ch)[0]
                if n:
                    out.append(n)
                continue
            try:
                q = Requirement(r)
            except Exception:
                continue
            if q.marker is not None:
                try:
                    if not q.marker.evaluate({"extra": ""}):
                        continue
                except Exception:
                    continue
            out.append(q.name)
        return json.dumps(out)

    # the files that aren't text (PDFs, images…) copied by the page (syncBinaries): they stay between runs
    _ws_bins = "{}"
    _ws_bin_snap = {}

    def _ws_stamp(full):
        st = os.stat(full)
        return (st.st_size, st.st_mtime_ns)

    def _sync_ws(files_json, rel):
        global _ws_snapshot, _ws_bin_snap
        base = "/home/pyodide/ws"
        keep = set(json.loads(_ws_bins or "{}"))
        # everything else goes away (like before), the binary files of the folder stay
        if os.path.isdir(base):
            for root, dirs, names in os.walk(base, topdown=False):
                for f in names:
                    full = os.path.join(root, f)
                    if os.path.relpath(full, base) not in keep:
                        try:
                            os.remove(full)
                        except Exception:
                            pass
                for x in dirs:
                    try:
                        os.rmdir(os.path.join(root, x))
                    except Exception:
                        pass
        os.makedirs(base, exist_ok=True)
        _ws_bin_snap = {}
        for p in keep:
            try:
                _ws_bin_snap[p] = _ws_stamp(os.path.join(base, p))
            except Exception:
                pass
        files = json.loads(files_json)
        _ws_snapshot = dict(files)
        for p, text in files.items():
            full = os.path.join(base, p)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            with open(full, "w", encoding="utf-8") as fh:
                fh.write(text)
        d = os.path.join(base, rel) if rel else base
        os.makedirs(d, exist_ok=True)
        for k in list(sys.modules):
            f = getattr(sys.modules.get(k), "__file__", None) or ""
            if f.startswith(base):
                del sys.modules[k]
        sys.path[:] = [x for x in sys.path if not x.startswith(base)]
        sys.path.insert(0, d)
        os.chdir(d)
        importlib.invalidate_caches()
    
    # Files the program created or changed (open(..., "w") / "a" / "wb"): they go back to the folder.
    # Text as text; anything else (a PNG, a PDF, a zip…) as chr(0) + "idle-bin:" + base64 (GitHash.binPrefix).
    # No backslashes here: this Python is inside a JavaScript template string (a backslash-zero became a real NUL)
    def _ws_changes():
        import base64
        base = "/home/pyodide/ws"
        out = {}
        for root, dirs, names in os.walk(base):
            dirs[:] = [x for x in dirs if x != "__pycache__" and not x.startswith(".")]
            for f in names:
                full = os.path.join(root, f)
                rel = os.path.relpath(full, base)
                try:
                    stamp = _ws_stamp(full)
                    known_bin = rel in _ws_bin_snap
                    if known_bin and _ws_bin_snap[rel] == stamp:
                        continue
                    size = stamp[0]
                    if size > 50000000:
                        continue
                    with open(full, "rb") as fh:
                        data = fh.read()
                    text = None
                    if not known_bin and bytes([0]) not in data:
                        try:
                            text = data.decode("utf-8")
                        except UnicodeDecodeError:
                            text = None
                    if text is not None:
                        if size <= 2000000 and _ws_snapshot.get(rel) != text:
                            out[rel] = text
                            _ws_snapshot[rel] = text
                    else:
                        _ws_bin_snap[rel] = stamp
                        out[rel] = chr(0) + "idle-bin:" + base64.b64encode(data).decode("ascii")
                except Exception:
                    continue
        return json.dumps(out)
    
    # --- Step-by-step visualizer: records every step (frames, objects, output) like Python Tutor
    import inspect, time
    
    class _VizStop(BaseException):
        pass
    
    class _VizTee:
        def __init__(self, viz, real):
            self.viz = viz
            self.real = real
        def write(self, s):
            self.viz.out.append(s)
            self.viz.outlen += len(s)
            return self.real.write(s)
        def flush(self):
            try:
                self.real.flush()
            except Exception:
                pass
        def __getattr__(self, n):
            return getattr(self.real, n)
    
    def _short(r, n=60):
        return r if len(r) <= n else r[:n - 3] + "..."
    
    # The steps go to the app while the program runs, in pieces: Python keeps only what is needed to say what
    # changed. An object or a frame that is the same as in the step before isn't sent again (5000 steps of a
    # program with a few lists would be hundreds of MB).
    class _Viz:
        def __init__(self, limit, send, room=80000000):
            self.limit = limit
            self.send = send
            self.room = room            # characters sent at most
            self.n = 0
            self.buf = []
            self.size = 0
            self.when = time.time()
            self.last = {}              # object id -> its JSON, as sent the last time
            self.keys = None
            self.lastframes = []
            self.outsent = 0
            self.ids = {}
            self.keep = []
            self.out = []
            self.outlen = 0
            self.truncated = False
            self.sigs = {}
    
        def ref(self, o):
            k = id(o)
            if k not in self.ids:
                self.ids[k] = len(self.ids) + 1
                self.keep.append(o)
            return self.ids[k]
    
        def val(self, v, heap, depth):
            if v is None or isinstance(v, (bool, int, float, complex)):
                return ["p", _short(repr(v)), type(v).__name__]
            if isinstance(v, str):
                return ["p", _short(repr(v)), "str"]
            i = self.ref(v)
            key = str(i)
            if key not in heap and depth < 6 and len(heap) < 80:
                heap[key] = {"t": "other", "name": type(v).__name__, "repr": "..."}
                heap[key] = self.obj(v, heap, depth + 1)
            return ["r", i]
    
        def obj(self, v, heap, depth):
            if isinstance(v, (list, tuple)):
                t = "list" if isinstance(v, list) else "tuple"
                return {"t": t, "items": [self.val(x, heap, depth) for x in v[:30]], "more": max(0, len(v) - 30)}
            if isinstance(v, (set, frozenset)):
                items = list(v)
                try:
                    items.sort()
                except Exception:
                    pass
                return {"t": "set", "items": [self.val(x, heap, depth) for x in items[:30]], "more": max(0, len(items) - 30)}
            if isinstance(v, dict):
                pairs = list(v.items())
                return {"t": "dict", "pairs": [[self.val(k, heap, depth), self.val(x, heap, depth)] for k, x in pairs[:30]], "more": max(0, len(pairs) - 30)}
            if inspect.isfunction(v) or inspect.ismethod(v):
                # inspect.signature is slow and functions appear at every step: computed once each
                k = id(v)
                sig = self.sigs.get(k)
                if sig is None:
                    try:
                        sig = str(inspect.signature(v))
                    except Exception:
                        sig = "(...)"
                    self.sigs[k] = sig
                return {"t": "func", "name": v.__name__ + sig}
            if isinstance(v, type):
                return {"t": "class", "name": v.__name__}
            d = getattr(v, "__dict__", None)
            if isinstance(d, dict) and not callable(v):
                fields = [[k, self.val(x, heap, depth)] for k, x in list(d.items())[:30] if not k.startswith("__")]
                return {"t": "instance", "name": type(v).__name__, "fields": fields}
            try:
                r = repr(v)
            except Exception:
                r = "?"
            return {"t": "other", "name": type(v).__name__, "repr": _short(r, 80)}
    
        def flush(self):
            out = "".join(self.out[self.outsent:])
            self.outsent = len(self.out)
            if self.buf or out:
                self.send('{"n":' + str(self.n) + ',"out":' + json.dumps(out) + ',"steps":[' + ",".join(self.buf) + "]}")
            self.buf = []
            self.size = 0
            self.when = time.time()
    
        def add(self, line, event, frames, heap, exc):
            parts = []
            for i, f in enumerate(frames):
                s = json.dumps(f, default=str)
                if i < len(self.lastframes) and self.lastframes[i] == s:
                    parts.append("0")
                else:
                    parts.append(s)
                frames[i] = s
            self.lastframes = frames
            changed = []
            for k, o in heap.items():
                s = json.dumps(o, default=str)
                if self.last.get(k) != s:
                    self.last[k] = s
                    changed.append('"' + k + '":' + s)
            row = '{"line":' + str(line) + ',"event":"' + event + '","out":' + str(self.outlen)
            row += ',"frames":[' + ",".join(parts) + "]"
            if changed:
                row += ',"heap":{' + ",".join(changed) + "}"
            keys = list(heap)
            if keys != self.keys:
                self.keys = keys
                row += ',"keys":[' + ",".join(keys) + "]"
            if exc is not None:
                row += ',"exc":' + json.dumps(exc)
            row += "}"
            self.n += 1
            self.buf.append(row)
            self.size += len(row)
            self.room -= len(row)
            if self.size > 400000 or time.time() - self.when > 0.2:
                self.flush()
    
        def record(self, frame, event, arg):
            if self.n >= self.limit or self.room <= 0:
                self.truncated = True
                raise _VizStop()
            chain = []
            f = frame
            while f is not None:
                if f.f_code.co_filename == "<viz>":
                    chain.append(f)
                f = f.f_back
            chain.reverse()
            heap = {}
            frames = []
            for fr in chain:
                at_module = fr.f_code.co_name == "<module>"
                items = list(fr.f_globals.items()) if at_module else list(fr.f_locals.items())
                vs = []
                for k, x in items:
                    if k.startswith("__") or isinstance(x, types.ModuleType):
                        continue
                    vs.append([k, self.val(x, heap, 0)])
                entry = {"name": "Global frame" if at_module else fr.f_code.co_name, "vars": vs}
                if fr is frame and event == "return" and not at_module:
                    entry["ret"] = self.val(arg, heap, 0)
                frames.append(entry)
            exc = None
            if event == "exception":
                exc = arg[0].__name__ + ": " + str(arg[1])
            self.add(frame.f_lineno, event, frames, heap, exc)
    
        def trace(self, frame, event, arg):
            if frame.f_code.co_filename != "<viz>":
                return None
            if event in ("line", "return", "exception"):
                self.record(frame, event, arg)
            elif event == "call" and frame.f_code.co_name != "<module>":
                self.record(frame, event, arg)
            return self.trace
    
    def _run_viz(code, limit, send=None):
        v = _Viz(limit, send or (lambda s: js.post("vizpart", s)))
        try:
            c = compile(code, "<viz>", "exec")
        except SyntaxError as e:
            line = e.lineno or 0
            return json.dumps({"error": "SyntaxError: " + str(e.msg) + " (line " + str(line) + ")", "errline": line, "truncated": False})
        g = {"__name__": "__main__"}
        real = sys.stdout
        sys.stdout = _VizTee(v, real)
        err = None
        sys.settrace(v.trace)
        try:
            exec(c, g)
        except _VizStop:
            pass
        except BaseException as e:
            err = type(e).__name__ + ": " + str(e)
        finally:
            sys.settrace(None)
            sys.stdout = real
        v.flush()
        return json.dumps({"error": err, "errline": 0, "truncated": v.truncated}, default=str)

    # --- Notebooks (.ipynb): every notebook keeps its variables from one cell to the next (its "kernel")
    _NB = {}

    def _nb_reset(key):
        _NB.pop(key, None)
        return "{}"

    # async: a cell can use await at the top (like Jupyter), e.g. await micropip.install("art")
    async def _nb_run(key, code):
        import io, ast, base64, traceback, warnings, os, inspect
        os.environ.setdefault("MPLBACKEND", "AGG")
        ns = _NB.get(key)
        if ns is None:
            ns = {"__name__": "__main__", "__builtins__": builtins}
            _NB[key] = ns
        out = io.StringIO()
        old = (sys.stdout, sys.stderr)
        sys.stdout = out
        sys.stderr = out
        res = {"text": "", "result": None, "images": [], "error": None, "ename": "", "line": 0}
        if "matplotlib.pyplot" in sys.modules:
            try:
                sys.modules["matplotlib.pyplot"].switch_backend("agg")
            except Exception:
                pass
        src = code.split(chr(10))
        try:
            with warnings.catch_warnings():
                warnings.filterwarnings("ignore", message=".*non-interactive.*")
                tree = ast.parse(code, "<cell>", "exec")
                last = None
                if tree.body and isinstance(tree.body[-1], ast.Expr):
                    last = ast.Expression(tree.body.pop().value)
                aw = ast.PyCF_ALLOW_TOP_LEVEL_AWAIT
                r0 = eval(compile(tree, "<cell>", "exec", flags=aw), ns)
                if inspect.iscoroutine(r0):
                    await r0
                if last is not None:
                    v = eval(compile(last, "<cell>", "eval", flags=aw), ns)
                    if inspect.iscoroutine(v):
                        v = await v
                    if v is not None:
                        ns["_"] = v
                        r = repr(v)
                        res["result"] = r if len(r) < 20000 else r[:20000] + " ..."
        except SystemExit:
            pass
        except BaseException as e:
            tb = [f for f in traceback.extract_tb(e.__traceback__) if f.filename == "<cell>"]
            line = tb[-1].lineno if tb else (getattr(e, "lineno", 0) or 0)
            lines = []
            for f in tb:
                where = "" if f.name == "<module>" else ", in " + f.name
                lines.append("  Line " + str(f.lineno) + where)
                if 0 < f.lineno <= len(src):
                    lines.append("    " + src[f.lineno - 1].strip())
            msg = "".join(traceback.format_exception_only(type(e), e)).strip()
            res["error"] = chr(10).join(lines + [msg])
            res["ename"] = type(e).__name__
            res["line"] = line or 0
        finally:
            sys.stdout, sys.stderr = old
        if "matplotlib.pyplot" in sys.modules:
            plt = sys.modules["matplotlib.pyplot"]
            try:
                for n in plt.get_fignums():
                    buf = io.BytesIO()
                    plt.figure(n).savefig(buf, format="png", dpi=100, bbox_inches="tight")
                    res["images"].append(base64.b64encode(buf.getvalue()).decode())
                plt.close("all")
            except Exception as e:
                out.write("(the figure couldn't be drawn: " + str(e) + ")")
        res["text"] = out.getvalue()
        return json.dumps(res)
    `);
        await restorePip(PIPSPEC);
        post('ready', '');
      } catch (e) { post('err', 'Loading error: ' + String(e)); }
    }
    // the files of the folder that aren't text (PDFs, images…): Swift says which ones there are (setBins, before
    // each run), the new or changed ones are fetched from the app (pyapp://localhost/ws/…) and kept in Python's folder
    let pendingBins = null;
    const binStamps = {};
    function setBins(b) { pendingBins = b || {}; }
    async function syncBinaries() {
      if (!pendingBins) return;
      const want = pendingBins;
      pendingBins = null;
      const FS = pyodide.FS, base = "/home/pyodide/ws/";
      for (const p of Object.keys(binStamps)) {
        if (!(p in want)) { try { FS.unlink(base + p); } catch (e) {} delete binStamps[p]; }
      }
      // a fetch can fail the first time after the app was in the background for long (iOS closes WebKit's
      // network process, like the blobs of the extensions): up to 3 tries before giving up for this run
      async function getBytes(p) {
        const u = "pyapp://localhost/ws/" + p.split("/").map(encodeURIComponent).join("/");
        for (let k = 0; k < 3; k++) {
          try {
            const r = await fetch(u, { cache: "no-store" });
            if (r.ok) return new Uint8Array(await r.arrayBuffer());
          } catch (e) {}
          await new Promise(res => setTimeout(res, 150 + 350 * k));
        }
        return null;
      }
      for (const p of Object.keys(want)) {
        if (binStamps[p] === want[p]) continue;
        try {
          const data = await getBytes(p);
          if (!data) continue;
          let d = base.slice(0, -1);
          for (const part of p.split("/").slice(0, -1)) { d += "/" + part; try { FS.mkdir(d); } catch (e) {} }
          FS.writeFile(base + p, data);
          binStamps[p] = want[p];
        } catch (e) {}
      }
      pyodide.globals.set("_ws_bins", JSON.stringify(binStamps));
    }
    async function syncFiles(files, dir) {
      try { await syncBinaries(); } catch (e) {}
      try {
        pyodide.globals.set("_ws_files", files);
        pyodide.globals.set("_ws_dir", dir);
        pyodide.runPython("_sync_ws(_ws_files, _ws_dir)");
      } catch (e) { post('err', "Couldn't copy the folder's files for Python: " + String(e.message || e)); }
    }
    function collectFiles() {
      try {
        const j = String(pyodide.runPython("_ws_changes()"));
        if (j !== "{}") post('files', j);
      } catch (e) {}
    }
    async function run(code, files, dir) {
      try {
        await syncFiles(files, dir);
        await pyodide.loadPackagesFromImports(code);
        pyodide.globals.set("_user_code", code);
        pyodide.runPython("_run_user(_user_code)");
      } catch (e) { report(e); }
      collectFiles();
      post('done', '');
    }
    // --- C/C++ programs (CRuntime.swift): clang makes a WebAssembly module with WASI; it runs here, so the terminal,
    // input (cin, scanf: the same prompt as input()) and the folder's files (fopen, ifstream) are the same as Python's
    function runWasm(b64, files, dir, name, args) {
      (async function () {
        const NL = String.fromCharCode(10);
        let code = 0;
        const fds = new Map();
        try {
          await syncFiles(files, dir);
          const FS = pyodide.FS;
          const bin = atob(b64);
          const bytes = new Uint8Array(bin.length);
          for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
          let mem = null;
          const decs = [null, new TextDecoder(), new TextDecoder()];
          const pend = ['', '', ''];
          const enc = new TextEncoder();
          let inBuf = new Uint8Array(0);
          let stdinEOF = false;
          const argv = [name].concat(args || []);
          const dv = function () { return new DataView(mem.buffer); };
          const u8 = function () { return new Uint8Array(mem.buffer); };
          const str = function (p, l) { return new TextDecoder().decode(u8().slice(p, p + l)); };
          let uncaught = false;
          const emit = function (fd, text) {
            if (fd === 2 && text.indexOf('terminate called after throwing') >= 0) uncaught = true;
            pend[fd] += text;
            let i;
            while ((i = pend[fd].indexOf(NL)) >= 0) {
              post(fd === 2 ? 'err' : 'out', pend[fd].slice(0, i));
              pend[fd] = pend[fd].slice(i + 1);
            }
          };
          const flushOut = function () {
            for (const fd of [1, 2]) { if (pend[fd]) { post(fd === 2 ? 'err' : 'out', pend[fd]); pend[fd] = ''; } }
          };
          const readStdin = function (max) {
            if (inBuf.length === 0) {
              if (stdinEOF) return new Uint8Array(0);
              if (pend[2]) { post('err', pend[2]); pend[2] = ''; }
              const shown = pend[1];
              pend[1] = '';
              const r = prompt(shown);
              if (r === null || r === undefined) {
                if (shown) post('out', shown);
                stdinEOF = true;
                return new Uint8Array(0);
              }
              post('out', shown + r);
              inBuf = enc.encode(r + NL);
            }
            const n = Math.min(max, inBuf.length);
            const c = inBuf.slice(0, n);
            inBuf = inBuf.slice(n);
            return c;
          };
          // the C library resolves every path from "/": "/" of the program is the folder of the file (like Python's cwd)
          fds.set(3, { kind: 'dir', path: FS.cwd(), pre: '/' });
          let nextFd = 4;
          const resolve = function (dirfd, p) {
            const d = fds.get(dirfd);
            if (!d || d.kind !== 'dir') return null;
            while (p.charAt(0) === '/') p = p.slice(1);
            if (p === '.' || p === '') return d.path;
            return (d.path === '/' ? '' : d.path) + '/' + p;
          };
          const errOf = function (e) { return (e && typeof e.errno === 'number') ? e.errno : 29; };
          const ns = function (t) {
            const ms = (t && t.getTime) ? t.getTime() : (Number(t) || 0);
            return BigInt(Math.round(ms)) * 1000000n;
          };
          const putStat = function (p, st, type) {
            const d = dv();
            d.setBigUint64(p, BigInt(st.dev || 0), true);
            d.setBigUint64(p + 8, BigInt(st.ino || 0), true);
            d.setUint8(p + 16, type);
            d.setBigUint64(p + 24, BigInt(st.nlink || 1), true);
            d.setBigUint64(p + 32, BigInt(st.size || 0), true);
            d.setBigUint64(p + 40, ns(st.atime), true);
            d.setBigUint64(p + 48, ns(st.mtime), true);
            d.setBigUint64(p + 56, ns(st.ctime), true);
          };
          const typeOf = function (mode) { return FS.isDir(mode) ? 3 : 4; };
          const ALL = 0x1FFFFFFFn;
          const wasi = {
            args_sizes_get: function (c, s) {
              dv().setUint32(c, argv.length, true);
              dv().setUint32(s, argv.reduce(function (n, a) { return n + enc.encode(a).length + 1; }, 0), true);
              return 0;
            },
            args_get: function (av, buf) {
              let p = buf;
              argv.forEach(function (a, i) {
                const b = enc.encode(a);
                dv().setUint32(av + i * 4, p, true);
                u8().set(b, p);
                u8()[p + b.length] = 0;
                p += b.length + 1;
              });
              return 0;
            },
            environ_sizes_get: function (c, s) { dv().setUint32(c, 0, true); dv().setUint32(s, 0, true); return 0; },
            environ_get: function () { return 0; },
            clock_res_get: function (id, p) { dv().setBigUint64(p, 1000n, true); return 0; },
            clock_time_get: function (id, prec, p) {
              const ms = id === 0 ? Date.now() : performance.now();
              dv().setBigUint64(p, BigInt(Math.round(ms * 1000)) * 1000n, true);
              return 0;
            },
            random_get: function (p, l) {
              for (let o = 0; o < l; o += 65536) crypto.getRandomValues(new Uint8Array(mem.buffer, p + o, Math.min(65536, l - o)));
              return 0;
            },
            fd_write: function (fd, iovs, n, nw) {
              let w = 0;
              try {
                for (let i = 0; i < n; i++) {
                  const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
                  if (fd === 1 || fd === 2) {
                    emit(fd, decs[fd].decode(u8().slice(p, p + l), { stream: true }));
                    w += l;
                  } else {
                    const f = fds.get(fd);
                    if (!f || f.kind !== 'file') return 8;
                    w += FS.write(f.stream, u8(), p, l);
                  }
                }
              } catch (e) { return errOf(e); }
              dv().setUint32(nw, w, true);
              return 0;
            },
            fd_read: function (fd, iovs, n, nr) {
              let r = 0;
              try {
                for (let i = 0; i < n; i++) {
                  const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
                  if (fd === 0) {
                    const c = readStdin(l);
                    u8().set(c, p);
                    r += c.length;
                    break;
                  }
                  const f = fds.get(fd);
                  if (!f || f.kind !== 'file') return 8;
                  const k = FS.read(f.stream, u8(), p, l);
                  r += k;
                  if (k < l) break;
                }
              } catch (e) { return errOf(e); }
              dv().setUint32(nr, r, true);
              return 0;
            },
            fd_pread: function (fd, iovs, n, off, nr) {
              const f = fds.get(fd);
              if (!f || f.kind !== 'file') return 8;
              let r = 0, pos = Number(off);
              try {
                for (let i = 0; i < n; i++) {
                  const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
                  const k = FS.read(f.stream, u8(), p, l, pos);
                  r += k; pos += k;
                  if (k < l) break;
                }
              } catch (e) { return errOf(e); }
              dv().setUint32(nr, r, true);
              return 0;
            },
            fd_pwrite: function (fd, iovs, n, off, nw) {
              const f = fds.get(fd);
              if (!f || f.kind !== 'file') return 8;
              let w = 0, pos = Number(off);
              try {
                for (let i = 0; i < n; i++) {
                  const p = dv().getUint32(iovs + i * 8, true), l = dv().getUint32(iovs + i * 8 + 4, true);
                  const k = FS.write(f.stream, u8(), p, l, pos);
                  w += k; pos += k;
                }
              } catch (e) { return errOf(e); }
              dv().setUint32(nw, w, true);
              return 0;
            },
            fd_seek: function (fd, off, whence, np) {
              if (fd < 3) return 70;
              const f = fds.get(fd);
              if (!f || f.kind !== 'file') return 8;
              try {
                const pos = FS.llseek(f.stream, Number(off), whence);
                dv().setBigUint64(np, BigInt(pos), true);
              } catch (e) { return errOf(e); }
              return 0;
            },
            fd_tell: function (fd, p) {
              const f = fds.get(fd);
              if (!f || f.kind !== 'file') return fd < 3 ? 70 : 8;
              dv().setBigUint64(p, BigInt(f.stream.position || 0), true);
              return 0;
            },
            fd_close: function (fd) {
              const f = fds.get(fd);
              if (!f) return fd < 3 ? 0 : 8;
              try { if (f.kind === 'file') FS.close(f.stream); } catch (e) {}
              fds.delete(fd);
              return 0;
            },
            fd_sync: function () { return 0; },
            fd_datasync: function () { return 0; },
            fd_advise: function () { return 0; },
            fd_allocate: function () { return 0; },
            fd_fdstat_set_flags: function () { return 0; },
            fd_fdstat_get: function (fd, p) {
              const d = dv();
              if (fd < 3) {
                d.setUint8(p, 2); d.setUint16(p + 2, 0, true);
                d.setBigUint64(p + 8, 66n, true); d.setBigUint64(p + 16, 0n, true);
                return 0;
              }
              const f = fds.get(fd);
              if (!f) return 8;
              d.setUint8(p, f.kind === 'dir' ? 3 : 4); d.setUint16(p + 2, 0, true);
              d.setBigUint64(p + 8, ALL, true); d.setBigUint64(p + 16, ALL, true);
              return 0;
            },
            fd_filestat_get: function (fd, p) {
              if (fd < 3) { putStat(p, {}, 2); return 0; }
              const f = fds.get(fd);
              if (!f) return 8;
              try {
                const st = FS.stat(f.path);
                putStat(p, st, typeOf(st.mode));
              } catch (e) { return errOf(e); }
              return 0;
            },
            fd_filestat_set_size: function (fd, size) {
              const f = fds.get(fd);
              if (!f || f.kind !== 'file') return 8;
              try { FS.truncate(f.path, Number(size)); } catch (e) { return errOf(e); }
              return 0;
            },
            fd_filestat_set_times: function () { return 0; },
            fd_prestat_get: function (fd, p) {
              const f = fds.get(fd);
              if (!f || !f.pre) return 8;
              dv().setUint8(p, 0);
              dv().setUint32(p + 4, enc.encode(f.pre).length, true);
              return 0;
            },
            fd_prestat_dir_name: function (fd, p, l) {
              const f = fds.get(fd);
              if (!f || !f.pre) return 8;
              u8().set(enc.encode(f.pre).slice(0, l), p);
              return 0;
            },
            fd_readdir: function (fd, buf, len, cookie, used) {
              const f = fds.get(fd);
              if (!f || f.kind !== 'dir') return 8;
              let names;
              try { names = FS.readdir(f.path); } catch (e) { return errOf(e); }
              let p = buf, end = buf + len;
              for (let i = Number(cookie); i < names.length && p < end; i++) {
                const nb = enc.encode(names[i]);
                let type = 4;
                try { type = typeOf(FS.stat((f.path === '/' ? '' : f.path) + '/' + names[i]).mode); } catch (e) {}
                const head = new Uint8Array(24);
                const hv = new DataView(head.buffer);
                hv.setBigUint64(0, BigInt(i + 1), true);
                hv.setBigUint64(8, BigInt(i + 1), true);
                hv.setUint32(16, nb.length, true);
                hv.setUint8(20, type);
                const all = new Uint8Array(24 + nb.length);
                all.set(head, 0); all.set(nb, 24);
                const k = Math.min(all.length, end - p);
                u8().set(all.subarray(0, k), p);
                p += k;
              }
              dv().setUint32(used, p - buf, true);
              return 0;
            },
            path_open: function (dirfd, dirflags, pp, pl, oflags, rb, ri, fdflags, out) {
              const path = resolve(dirfd, str(pp, pl));
              if (path === null) return 8;
              try {
                let isDir = false;
                try { isDir = FS.isDir(FS.stat(path).mode); } catch (e) { if (!(oflags & 1)) return errOf(e); }
                const write = (rb & 64n) !== 0n;
                const read = (rb & 2n) !== 0n;
                if (isDir || (oflags & 2)) {
                  if (!isDir) return 54;
                  const fd = nextFd++;
                  fds.set(fd, { kind: 'dir', path: path });
                  dv().setUint32(out, fd, true);
                  return 0;
                }
                let flags = (read && write) ? 2 : (write ? 1 : 0);
                if (oflags & 1) flags |= 64;
                if (oflags & 4) flags |= 128;
                if (oflags & 8) flags |= 512;
                if (fdflags & 1) flags |= 1024;
                const stream = FS.open(path, flags, 438);
                const fd = nextFd++;
                fds.set(fd, { kind: 'file', path: path, stream: stream });
                dv().setUint32(out, fd, true);
                return 0;
              } catch (e) { return errOf(e); }
            },
            path_filestat_get: function (fd, flags, pp, pl, buf) {
              const path = resolve(fd, str(pp, pl));
              if (path === null) return 8;
              try {
                const st = FS.stat(path);
                putStat(buf, st, typeOf(st.mode));
              } catch (e) { return errOf(e); }
              return 0;
            },
            path_filestat_set_times: function () { return 0; },
            path_create_directory: function (fd, pp, pl) {
              const path = resolve(fd, str(pp, pl));
              if (path === null) return 8;
              try { FS.mkdir(path); } catch (e) { return errOf(e); }
              return 0;
            },
            path_remove_directory: function (fd, pp, pl) {
              const path = resolve(fd, str(pp, pl));
              if (path === null) return 8;
              try { FS.rmdir(path); } catch (e) { return errOf(e); }
              return 0;
            },
            path_unlink_file: function (fd, pp, pl) {
              const path = resolve(fd, str(pp, pl));
              if (path === null) return 8;
              try { FS.unlink(path); } catch (e) { return errOf(e); }
              return 0;
            },
            path_rename: function (fd, pp, pl, fd2, pp2, pl2) {
              const a = resolve(fd, str(pp, pl)), b = resolve(fd2, str(pp2, pl2));
              if (a === null || b === null) return 8;
              try { FS.rename(a, b); } catch (e) { return errOf(e); }
              return 0;
            },
            poll_oneoff: function (inp, outp, nsubs, nev) {
              const d = dv();
              let events = 0;
              let wait = 0;
              for (let i = 0; i < nsubs; i++) {
                const s = inp + i * 48;
                const tag = d.getUint8(s + 8);
                if (tag === 0) {
                  const t = Number(d.getBigUint64(s + 24, true)) / 1000000;
                  const abs = (d.getUint16(s + 40, true) & 1) !== 0;
                  wait = Math.max(wait, abs ? t - Date.now() : t);
                }
                const e = outp + events * 32;
                d.setBigUint64(e, d.getBigUint64(s, true), true);
                d.setUint16(e + 8, 0, true);
                d.setUint8(e + 10, tag);
                events++;
              }
              // sleep_for / usleep: there is no other way to wait in WebAssembly without threads
              const until = performance.now() + Math.min(Math.max(wait, 0), 30000);
              while (performance.now() < until) {}
              dv().setUint32(nev, events, true);
              return 0;
            },
            sched_yield: function () { return 0; },
            proc_raise: function () { return 52; },
            proc_exit: function (c) { throw { idleExit: c }; },
            sock_accept: function () { return 52; }, sock_recv: function () { return 52; },
            sock_send: function () { return 52; }, sock_shutdown: function () { return 52; }
          };
          const imports = { wasi_snapshot_preview1: new Proxy(wasi, { get: function (t, k) { return (k in t) ? t[k] : function () { return 52; }; } }) };
          const inst = await WebAssembly.instantiate(await WebAssembly.compile(bytes), imports);
          mem = inst.exports.memory;
          try {
            inst.exports._start();
          } catch (e) {
            if (e && e.idleExit !== undefined) { code = e.idleExit; } else { flushOut(); throw e; }
          }
          flushOut();
          if (code === 134 && uncaught) post('info', 'The program stopped: an exception was thrown and no catch handled it (exit code 134)');
          else if (code !== 0) post('info', 'The program exited with code ' + code);
        } catch (e) {
          const m = String((e && e.message) || e).replace(/ [(]evaluating '[^']*'[)]/, '');
          let why = '';
          if (m.indexOf('nreachable') >= 0) why = ' (abort() was called, an assert failed or an exception was not caught)';
          else if (m.indexOf('ut of bounds') >= 0) why = ' (a pointer or an index outside the memory of the program)';
          else if (m.indexOf('ivision by zero') >= 0 || m.indexOf('ivide by zero') >= 0) why = ' (an integer was divided by zero)';
          else if (m.indexOf('call stack') >= 0 || m.indexOf('stack size') >= 0) why = ' (too much recursion)';
          post('err', 'Runtime error: ' + m + why);
        }
        fds.forEach(function (f) { try { if (f.kind === 'file') pyodide.FS.close(f.stream); } catch (e) {} });
        collectFiles();
        post('done', '');
      })();
    }
    // --- JavaScript files (.js): run in a fresh frame each time, console.log in the terminal (like node)
    let jsFrame = null;
    // mods (TypeScript, TSRuntime.swift): {modules: {path: js}, maps: {path: [ts line of each js line]}, entry: path}.
    // require('./x') loads the other files of the folder (.ts compiled, .js, .json) like node's CommonJS.
    function runJS(code, files, dir, name, mods) {
      if (jsFrame) { jsFrame.remove(); jsFrame = null; }
      const f = document.createElement('iframe');
      f.style.display = 'none';
      document.body.appendChild(f);
      jsFrame = f;
      const w = f.contentWindow;
      const NL = String.fromCharCode(10);
      let finished = false;
      const timeouts = new Set();
      const intervals = new Set();
      function inspect(v, depth, top) {
        if (typeof v === 'string') return top ? v : "'" + v + "'";
        if (v === null) return 'null';
        if (v === undefined) return 'undefined';
        if (typeof v === 'function') return '[Function: ' + (v.name || '(anonymous)') + ']';
        if (typeof v === 'bigint') return String(v) + 'n';
        if (typeof v === 'symbol') return v.toString();
        if (typeof v !== 'object') return String(v);
        if (v instanceof w.Error || v instanceof Error) return v.name + ': ' + v.message;
        if (depth > 2) return Array.isArray(v) ? '[Array]' : '[Object]';
        if (Array.isArray(v)) {
          if (v.length === 0) return '[]';
          return '[ ' + v.map(function (x) { return inspect(x, depth + 1, false); }).join(', ') + ' ]';
        }
        if (v instanceof w.Map) {
          return 'Map(' + v.size + ') { ' + Array.from(v).map(function (p) {
            return inspect(p[0], depth + 1, false) + ' => ' + inspect(p[1], depth + 1, false);
          }).join(', ') + ' }';
        }
        if (v instanceof w.Set) {
          return 'Set(' + v.size + ') { ' + Array.from(v).map(function (x) { return inspect(x, depth + 1, false); }).join(', ') + ' }';
        }
        if (v instanceof w.Date) return v.toISOString();
        const keys = Object.keys(v);
        if (keys.length === 0) return '{}';
        return '{ ' + keys.map(function (k) { return k + ': ' + inspect(v[k], depth + 1, false); }).join(', ') + ' }';
      }
      function text(args) { return Array.prototype.map.call(args, function (a) { return inspect(a, 0, true); }).join(' '); }
      const entry = (mods && mods.entry) || (dir ? dir + '/' + name : name);
      const modSrc = Object.assign({}, (mods && mods.modules) || {});
      const modMaps = (mods && mods.maps) || {};
      let folderFiles = null;
      function fileText(p) {
        if (folderFiles === null) {
          try { folderFiles = (typeof files === 'string') ? JSON.parse(files) : (files || {}); } catch (e) { folderFiles = {}; }
        }
        return folderFiles[p];
      }
      const modCache = {};
      const modOrder = [];
      const MOD_STRIDE = 10000;
      // where an error happened: the first frame of the stack in a file of the folder (TS: the line of the .ts)
      function frameOf(e) {
        const st = String((e && e.stack) || '').split(NL);
        for (let k = 0; k < st.length; k++) {
          // Safari: fn@file:line:col · Chrome: at fn (file:line:col)
          let fr = st[k].trim();
          const at = fr.lastIndexOf('@');
          const par = fr.lastIndexOf('(');
          if (at >= 0) fr = fr.slice(at + 1);
          else if (par >= 0 && fr.endsWith(')')) fr = fr.slice(par + 1, -1);
          else if (fr.startsWith('at ')) fr = fr.slice(3);
          const c2 = fr.lastIndexOf(':');
          const c1 = c2 > 0 ? fr.lastIndexOf(':', c2 - 1) : -1;
          if (c1 <= 0) continue;
          const file = fr.slice(0, c1);
          let ln = parseInt(fr.slice(c1 + 1, c2), 10) || 0;
          if (ln <= 0) continue;
          let mf = (modCache[file] || file === entry) ? file : null;
          if (mf) {
            const k0 = modOrder.indexOf(mf);
            if (k0 > 0 && ln > k0 * MOD_STRIDE) ln -= k0 * MOD_STRIDE;
          } else if (file === 'about:blank' && modOrder.length) {
            const k = Math.floor((ln - 1) / MOD_STRIDE);
            if (k < modOrder.length) { mf = modOrder[k]; ln -= k * MOD_STRIDE; }
          }
          if (mf) {
            const m = modMaps[mf];
            if (m) ln = m[ln] || ln;
            return { file: mf, line: ln };
          }
        }
        // a syntax error has no stack: its line (WebKit: e.line) tells the module, like the frames above
        if (e && typeof e.line === 'number' && e.line > 0 && modOrder.length) {
          const k = Math.min(modOrder.length - 1, Math.floor((e.line - 1) / MOD_STRIDE));
          const f = modOrder[k];
          let ln = e.line - k * MOD_STRIDE;
          if (modMaps[f]) ln = modMaps[f][ln] || ln;
          return { file: f, line: ln };
        }
        return null;
      }
      function lineOf(e) { const f = frameOf(e); return f ? f.line : 0; }
      function fail(e) {
        if (e && e.idleReported) return;
        const msg = (e && e.name && e.message !== undefined) ? e.name + ': ' + e.message : 'Uncaught ' + inspect(e, 0, false);
        const fr = frameOf(e);
        if (fr) {
          const t = fr.file === entry && !mods ? code : fileText(fr.file);
          // the text shown is the one of the .ts (mods) or of the file
          const lines = (t || '').split(NL);
          if (fr.line <= lines.length) post('err', fr.file + ':' + fr.line + NL + lines[fr.line - 1] + NL);
          post('err', msg);
          post('errat', JSON.stringify([fr.file, fr.line, msg]));
        } else {
          post('err', msg);
        }
      }
      function normPath(base, rel) {
        const parts = base ? base.split('/') : [];
        rel.split('/').forEach(function (x) { if (x === '..') parts.pop(); else if (x !== '.' && x !== '') parts.push(x); });
        return parts.join('/');
      }
      function dirOf(p) { const i = p.lastIndexOf('/'); return i < 0 ? '' : p.slice(0, i); }
      function has(p) { return modSrc[p] !== undefined || fileText(p) !== undefined; }
      function findModule(from, id) {
        const base = id.startsWith('/') ? normPath('', id) : normPath(dirOf(from), id);
        const tries = [base];
        // "./util.js" written in TypeScript means util.ts
        ['.js', '.mjs', '.cjs'].forEach(function (x) {
          if (base.endsWith(x)) tries.push(base.slice(0, -x.length) + x.replace('j', 't'));
        });
        // from a .js file the .js next to a .ts wins (the output of tsc), from a .ts the .ts
        const fromJS = /[.](m|c)?js$/.test(from);
        (fromJS ? ['.js', '.mjs', '.cjs', '.json', '/index.js', '.ts', '.mts', '.cts', '/index.ts']
                : ['.ts', '.mts', '.cts', '.js', '.mjs', '.cjs', '.json', '/index.ts', '/index.js']).forEach(function (x) { tries.push(base + x); });
        for (let k = 0; k < tries.length; k++) if (has(tries[k])) return tries[k];
        return null;
      }
      function loadModule(p) {
        if (modCache[p]) return modCache[p].exports;
        const module = { exports: {} };
        modCache[p] = module;
        if (p.endsWith('.json')) { module.exports = JSON.parse(fileText(p)); return module.exports; }
        let src = modSrc[p];
        if (src === undefined) {
          src = fileText(p);
          if (/[.](m|c)?ts$/.test(p)) throw new w.Error("Cannot run " + p + " here: run a .ts file to compile its imports");
        }
        // a script element, not eval: in eval code WebKit's stack has no lines. It ignores the sourceURL (the frames
        // say about:blank) but the lines are right: module k starts at line k * MOD_STRIDE + 1, so the line tells the file
        const k = modOrder.length;
        modOrder.push(p);
        w.__idleMod = null;
        // a syntax error comes as an error event while the script is added: its line tells file and line
        let syntax = null;
        const onSyntax = function (ev) {
          syntax = ev;
          ev.stopImmediatePropagation();
          ev.preventDefault();
        };
        w.addEventListener('error', onSyntax, true);
        const sc = w.document.createElement('script');
        sc.text = NL.repeat(k * MOD_STRIDE) + 'window.__idleMod = function (exports, require, module, __filename, __dirname) {' + src + NL + '};' + NL + '//# sourceURL=' + p;
        try { w.document.head.appendChild(sc); } catch (e) { if (!syntax) syntax = { error: e, message: String(e.message || e) }; }
        w.removeEventListener('error', onSyntax, true);
        const fn = w.__idleMod;
        w.__idleMod = null;
        if (typeof fn !== 'function') {
          let er = syntax && syntax.error;
          let ln = (syntax && syntax.lineno) || 0;
          if (ln > k * MOD_STRIDE) ln -= k * MOD_STRIDE;
          // WebKit hides the details of a script's syntax error ("Script error."): the Function constructor gives them
          // (its line counts the 2 lines of the wrapper it adds, measured once)
          if (!er || !er.name || ln <= 0) {
            try { new w.Function('exports', 'require', 'module', '__filename', '__dirname', src); } catch (e2) {
              er = e2;
              if (typeof e2.line === 'number' && e2.line > 0) {
                let off = 0;
                try { new w.Function('a b'); } catch (e3) { off = (typeof e3.line === 'number' ? e3.line : 1) - 1; }
                ln = e2.line - off;
              }
            }
          }
          let msg = (er && er.name) ? er.name + ': ' + er.message : String((syntax && syntax.message) || 'SyntaxError');
          if (msg.indexOf('Uncaught ') === 0) msg = msg.slice(9);
          if (ln > 0) {
            const lines = (fileText(p) || src).split(NL);
            post('err', p + ':' + ln + NL + (lines[ln - 1] || '') + NL);
          }
          post('err', msg);
          if (ln > 0) post('errat', JSON.stringify([p, ln, msg]));
          throw { idleReported: true };
        }
        fn.call(module.exports, module.exports, makeRequire(p), module, p, dirOf(p));
        return module.exports;
      }
      function makeRequire(from) {
        return function (id) {
          id = String(id);
          if (id.startsWith('.') || id.startsWith('/')) {
            const p = findModule(from, id);
            if (p) return loadModule(p);
            throw new w.Error("Cannot find module '" + id + "' from " + from);
          }
          throw new w.Error("Cannot find module '" + id + "': this is JavaScript without Node.js, only the language, the browser APIs and the files of the folder");
        };
      }
      function check() {
        if (!finished && timeouts.size === 0 && intervals.size === 0) {
          finished = true;
          post('done', '');
        }
      }
      const realSet = w.setTimeout.bind(w), realClear = w.clearTimeout.bind(w);
      const realInterval = w.setInterval.bind(w), realClearInterval = w.clearInterval.bind(w);
      w.setTimeout = function (fn, ms) {
        const args = Array.prototype.slice.call(arguments, 2);
        const id = realSet(function () {
          timeouts.delete(id);
          try { if (typeof fn === 'function') fn.apply(null, args); } catch (e) { fail(e); }
          check();
        }, ms);
        timeouts.add(id);
        return id;
      };
      w.clearTimeout = function (id) { timeouts.delete(id); realClear(id); realSet(check, 0); };
      w.setInterval = function (fn, ms) {
        const args = Array.prototype.slice.call(arguments, 2);
        const id = realInterval(function () {
          try { if (typeof fn === 'function') fn.apply(null, args); } catch (e) { fail(e); }
        }, ms);
        intervals.add(id);
        return id;
      };
      w.clearInterval = function (id) { intervals.delete(id); realClearInterval(id); realSet(check, 0); };
      const out = function () { post('out', text(arguments)); };
      const err = function () { post('err', text(arguments)); };
      w.console.log = out; w.console.info = out; w.console.debug = out; w.console.table = out;
      w.console.warn = err; w.console.error = err;
      w.alert = function (m) { post('out', String(m)); };
      w.require = makeRequire(entry);
      w.process = { argv: ['node', name], env: {}, platform: 'ios',
                    stdout: { write: function (s) { post('out', String(s)); return true; } },
                    exit: function () { throw new w.Error('process.exit() is not available here'); } };
      w.addEventListener('unhandledrejection', function (e) { fail(e.reason); });
      w.addEventListener('error', function (e) { if (e.error) fail(e.error); });
      try {
        // like node, the file is a CommonJS module too (exports, module, require: the output of tsc runs)
        if (!mods) modSrc[entry] = code;
        loadModule(entry);
      } catch (e) { fail(e); }
      // promises (then, await) run before the check
      realSet(check, 0);
    }

    // --- SQL files (.sql)
    async function runSQL(code, files, dir, name) {
      try {
        await syncFiles(files, dir);
        await pyodide.loadPackage("sqlite3");
        pyodide.globals.set("_sql_code", code);
        const r = JSON.parse(String(pyodide.runPython("_run_sql(_sql_code)")));
        if (r[0] > 0) post('errline', JSON.stringify(r));
      } catch (e) { report(e); }
      post('done', '');
    }

    async function runDebug(code, bps, first, files, dir, fname, entry) {
      try {
        await syncFiles(files, dir);
        await pyodide.loadPackagesFromImports(code);
        pyodide.globals.set("_dbg_code", code);
        pyodide.globals.set("_dbg_bps", JSON.stringify(bps));
        pyodide.globals.set("_dbg_first", first);
        if (fname) {
          pyodide.globals.set("_dbg_fname", fname);
          pyodide.globals.set("_dbg_entry", JSON.stringify(entry || []));
          await pyodide.runPythonAsync("_run_debug_file(_dbg_code, _dbg_bps, _dbg_first, _dbg_fname, _dbg_entry)");
        } else {
          await pyodide.runPythonAsync("_run_debug(_dbg_code, _dbg_bps, _dbg_first)");
        }
      } catch (e) { report(e); }
      collectFiles();
      post('done', '');
    }
    async function replStart(files, dir) {
      try {
        await syncFiles(files, dir);
        post('repl', String(pyodide.runPython("_repl_reset()")));
      } catch (e) { report(e); post('repl', '{}'); }
    }
    async function replPush(line) {
      try {
        try { await pyodide.loadPackagesFromImports(line); } catch (e) {}
        pyodide.globals.set("_repl_line", line);
        post('repl', String(pyodide.runPython("_repl_push(_repl_line)")));
        collectFiles();
      } catch (e) { report(e); post('repl', '{}'); }
    }
    async function runViz(code, files, dir) {
      try {
        await syncFiles(files, dir);
        await pyodide.loadPackagesFromImports(code);
        pyodide.globals.set("_viz_code", code);
        const r = await pyodide.runPythonAsync("_run_viz(_viz_code, 5000)");
        post('viz', String(r));
      } catch (e) { report(e); }
      post('done', '');
    }
    // --- Notebook cells: run in the notebook's own variables; the result goes back as JSON
    async function runCell(id, key, code, files, dir) {
      let r = '';
      try {
        await syncFiles(files, dir);
        try { await pyodide.loadPackagesFromImports(code); } catch (e) {}
        pyodide.globals.set("_nb_key", key);
        pyodide.globals.set("_nb_code", code);
        r = String(await pyodide.runPythonAsync("await _nb_run(_nb_key, _nb_code)"));
      } catch (e) {
        r = JSON.stringify({text: '', result: null, images: [], error: String(e.message || e), ename: 'Error', line: 0});
      }
      collectFiles();
      post('cell', JSON.stringify({id: id, r: r}));
    }
    function resetCells(key) {
      try { pyodide.globals.set("_nb_key", key); pyodide.runPython("_nb_reset(_nb_key)"); } catch (e) {}
    }
    init();
    </script></body></html>
    """
    
    private static func build(_ handler: WeakHandler, _ scheme: PyodideScheme) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        let uc = WKUserContentController()
        uc.add(handler, name: "py")
        cfg.userContentController = uc
        cfg.setURLSchemeHandler(scheme, forURLScheme: PyodideScheme.scheme)
        return WKWebView(frame: .zero, configuration: cfg)
    }
    
    init(term t: TerminalLog = TerminalLog(), primary p: Bool = true) {
        LaunchGuard.mark("Python")
        term = t
        primary = p
        let h = WeakHandler()
        let sch = PyodideScheme()
        scheme = sch
        webView = PythonRunner.build(h, sch)
        super.init()
        if p { PythonRunner.current = self }
        h.target = self
        sch.indexHTML = html
        sch.onLog = { [weak self] s, k in self?.log(s, k, output: true) }
        term.submit = { [weak self] text in self?.submitInput(text) }
        webView.uiDelegate = self
        webView.navigationDelegate = self
        log("Loading Python \(PythonStore.shared.active.python) (Pyodide \(PythonStore.shared.active.id))…", .info, output: true)
        // Python starts loading right after the first screen is drawn, not before it
        DispatchQueue.main.async { [weak self] in
            self?.webView.load(URLRequest(url: PyodideScheme.indexURL))
        }
    }
    
    // Output lines are grouped every 50 ms
    func log(_ s: String, _ k: OutLine.Kind, output: Bool = false) {
        buffer.append(OutLine(text: s, kind: k, output: output))
        if !flushScheduled {
            flushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.flushLog() }
        }
    }
    
    private func flushLog() {
        flushScheduled = false
        guard !buffer.isEmpty else { return }
        term.lines.append(contentsOf: buffer)
        buffer.removeAll()
        if term.lines.count > 3000 { term.lines.removeFirst(term.lines.count - 3000) }
    }
    
    // Clears the TERMINAL (the OUTPUT log stays, like in VS Code)
    func clear() {
        buffer.removeAll { !$0.output }
        term.lines.removeAll { !$0.output }
    }
    
    func clearOutput() {
        buffer.removeAll { $0.output }
        term.lines.removeAll { $0.output }
    }
    
    // Code, files of the folder (JSON) and folder of the file, ready for JavaScript
    private func payload(_ code: String, _ name: String, _ files: [String: String]) -> String? {
        pushBinaries()
        let filesJSON = (try? JSONSerialization.data(withJSONObject: files))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        guard let data = try? JSONSerialization.data(withJSONObject: [code, filesJSON, Workspace.parent(name)]),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return json
    }
    
    // Tells the page which binary files the folder has (before the run that syncs the files): the page fetches
    // the new or changed ones from the scheme handler and puts them in Python's folder
    private func pushBinaries() {
        guard let (root, bins) = workspace?() else { return }
        scheme.workspaceRoot = root
        guard let d = try? JSONSerialization.data(withJSONObject: bins),
              let j = String(data: d, encoding: .utf8) else { return }
        webView.evaluateJavaScript("setBins(\(j))", completionHandler: nil)
    }

    // A Run pressed while Python is still loading isn't lost any more: it waits here and starts by itself
    // as soon as Python is ready (before, the first tap after opening the app did nothing).
    private var pendingRun: (() -> Void)?
    @Published private(set) var waitingToRun = false
    
    private func queueUntilReady(_ name: String, _ start: @escaping () -> Void) {
        pendingRun = start
        waitingToRun = true
        log("Python is still loading: \(Workspace.displayName(name)) will start by itself as soon as it's ready.", .info)
    }
    
    func cancelPendingRun() {
        guard pendingRun != nil else { return }
        pendingRun = nil
        waitingToRun = false
        log("Run cancelled.", .info)
    }
    
    // traceFile / entry: Debug Test (Testing.swift) — the debugger follows that file (the absolute path in Python)
    // instead of the program, and with no breakpoints it stops at the first line of the functions in `entry`
    func run(_ code: String, name: String, debugBreakpoints: [Int]? = nil, files: [String: String] = [:],
             traceFile: String? = nil, entry: [String] = []) {
        guard !running else { return }
        guard ready else {
            if !loadFailed {
                queueUntilReady(name) { [weak self] in
                    self?.run(code, name: name, debugBreakpoints: debugBreakpoints, files: files, traceFile: traceFile, entry: entry)
                }
            }
            return
        }
        if installing {
            log("A library is being installed: wait until it finishes, then run again.", .info, output: true)
            return
        }
        runName = name
        clearError()
        guard let json = payload(code, name, files) else { return }
        replActive = false
        replMore = false
        running = true
        runStarted = debugBreakpoints == nil ? Date() : nil     // the debugger waits for you: not timed
        if let bps = debugBreakpoints {
            debugFile = name
            let sorted = bps.sorted()
            let list = "[" + sorted.map { String($0) }.joined(separator: ",") + "]"
            let first = sorted.isEmpty && traceFile == nil ? "true" : "false"
            console.lines.append(ConsoleLine(text: "Debugging \(name)", kind: .result))
            if let tf = traceFile,
               let td = try? JSONSerialization.data(withJSONObject: [tf, entry], options: [.withoutEscapingSlashes]),
               let tj = String(data: td, encoding: .utf8) {
                webView.evaluateJavaScript("(function(a, t){ runDebug(a[0], \(list), \(first), a[1], a[2], t[0], t[1]); })(\(json), \(tj))",
                                           completionHandler: nil)
            } else {
                webView.evaluateJavaScript("(function(a){ runDebug(a[0], \(list), \(first), a[1], a[2]); })(\(json))",
                                           completionHandler: nil)
            }
        } else {
            webView.evaluateJavaScript("(function(a){ run(a[0], a[1], a[2]); })(\(json))", completionHandler: nil)
        }
    }
    
    // A cell of a notebook: it runs in the notebook's own variables (kept until the kernel restarts)
    func runCell(id: String, notebook: String, code: String, files: [String: String],
                 done: @escaping (NotebookCellResult) -> Void) {
        guard ready else {
            done(NotebookCellResult(text: "", result: nil, images: [], error: "Python is still loading: try again in a moment.", ename: "NotReady", line: 0))
            return
        }
        guard !running, cellBusy == nil else {
            let why = debug != nil
                ? "Python is paused in the debugger on \(debugFile.map(Workspace.displayName) ?? "another file"): stop debugging (⇧F5) or press Restart."
                : "Python is busy with another program: wait for it, stop it (⌘.) or press Restart."
            done(NotebookCellResult(text: "", result: nil, images: [], error: why, ename: "Busy", line: 0))
            return
        }
        guard let json = payload(code, notebook, files),
              let kd = try? JSONSerialization.data(withJSONObject: [id, notebook]),
              let ids = String(data: kd, encoding: .utf8) else { return }
        runName = notebook
        cellBusy = id
        cellReplies[id] = done
        webView.evaluateJavaScript("(function(a, k){ runCell(k[0], k[1], a[0], a[1], a[2]); })(\(json), \(ids))",
                                   completionHandler: nil)
    }

    // A bit of Python run at once, outside the user's programs (the linter, Format Document):
    // the value of its last line as text, nil when Python is busy or not ready
    func evalPython(_ code: String, done: @escaping (String?) -> Void) {
        guard ready, !running, cellBusy == nil, debug == nil,
              let d = try? JSONSerialization.data(withJSONObject: [code]),
              let a = String(data: d, encoding: .utf8) else { done(nil); return }
        let js = "(function(a){ try { return String(pyodide.runPython(a[0])); } catch (e) { return 'ERR:' + String(e && e.message ? e.message : e); } })(" + a + ")"
        webView.evaluateJavaScript(js) { r, _ in done(r as? String) }
    }

    // Restart Kernel: the variables of the notebook are forgotten
    func resetNotebook(_ key: String) {
        guard ready, let kd = try? JSONSerialization.data(withJSONObject: [key]),
              let k = String(data: kd, encoding: .utf8) else { return }
        webView.evaluateJavaScript("(function(k){ resetCells(k[0]); })(\(k))", completionHandler: nil)
    }

    // Other languages: JavaScript (like node) and SQL (an in-memory SQLite database), in the same engine
    func runScript(_ code: String, name: String, language: SyntaxLanguage, files: [String: String] = [:]) {
        guard !running else { return }
        guard ready else {
            if !loadFailed {
                queueUntilReady(name) { [weak self] in
                    self?.runScript(code, name: name, language: language, files: files)
                }
            }
            return
        }
        if installing {
            log("A library is being installed: wait until it finishes, then run again.", .info, output: true)
            return
        }
        runName = name
        clearError()
        guard let json = payload(code, name, files),
              let nd = try? JSONSerialization.data(withJSONObject: Workspace.displayName(name), options: .fragmentsAllowed),
              let nameJSON = String(data: nd, encoding: .utf8) else { return }
        replActive = false
        replMore = false
        running = true
        runStarted = Date()
        let fn = language == .sql ? "runSQL" : "runJS"
        webView.evaluateJavaScript("(function(a){ \(fn)(a[0], a[1], a[2], \(nameJSON)); })(\(json))", completionHandler: nil)
    }
    
    // TypeScript (TSRuntime.swift): types checked like tsc, then the JS runs like a .js file. The page code
    // (pyapp://localhost/ts/host.js) and the compiler are loaded the first time.
    func runTS(name: String, files: [String: String]) {
        guard let nd = try? JSONSerialization.data(withJSONObject: [name, Workspace.displayName(name)], options: [.withoutEscapingSlashes]),
              let n = String(data: nd, encoding: .utf8) else { return }
        startTS(name, files: files, call: "const n = \(n); runTS(a[1], a[2], n[0], n[1]);")
    }

    // tsc in the terminal: entries = the .ts given (none = every .ts of the folder)
    func runTSC(entries: [String], noEmit: Bool, files: [String: String]) {
        guard let d = try? JSONSerialization.data(withJSONObject: entries, options: [.withoutEscapingSlashes]),
              let e = String(data: d, encoding: .utf8) else { return }
        startTS("tsc", files: files, call: "runTSC(a[1], \(e), \(noEmit ? "true" : "false"));")
    }

    private func startTS(_ name: String, files: [String: String], call body: String) {
        guard !running else { return }
        guard ready else {
            if !loadFailed {
                queueUntilReady(name) { [weak self] in self?.startTS(name, files: files, call: body) }
            }
            return
        }
        if installing {
            log("A library is being installed: wait until it finishes, then run again.", .info, output: true)
            return
        }
        runName = name
        clearError()
        guard let json = payload("", name, files) else { return }
        replActive = false
        replMore = false
        running = true
        runStarted = Date()
        let js = """
        (function (a) {
          const go = function () { \(body) };
          if (window.runTS) { go(); return; }
          const s = document.createElement('script');
          s.src = 'pyapp://localhost/ts/host.js';
          s.onload = go;
          s.onerror = function () { post('err', "TypeScript: the compiler couldn't be loaded"); post('done', ''); };
          document.head.appendChild(s);
        })(\(json));
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // A C/C++ program compiled by clang (CRuntime.swift): it runs in this page with WASI, like a Python program
    // (terminal, input, the folder's files). args: argv[1...]
    func runWasm(_ wasm: Data, name: String, args: [String] = [], files: [String: String] = [:]) {
        guard !running else { return }
        guard ready else {
            if !loadFailed {
                queueUntilReady(name) { [weak self] in
                    self?.runWasm(wasm, name: name, args: args, files: files)
                }
            }
            return
        }
        if installing {
            log("A library is being installed: wait until it finishes, then run again.", .info, output: true)
            return
        }
        runName = name
        clearError()
        guard let json = payload("", name, files),
              let ad = try? JSONSerialization.data(withJSONObject: [Workspace.displayName(name), args], options: [.withoutEscapingSlashes]),
              let argsJSON = String(data: ad, encoding: .utf8) else { return }
        replActive = false
        replMore = false
        running = true
        runStarted = Date()
        let b64 = wasm.base64EncodedString()
        webView.evaluateJavaScript("(function(a, n){ runWasm(\"\(b64)\", a[1], a[2], n[0], n[1]); })(\(json), \(argsJSON))",
                                   completionHandler: nil)
    }

    // clang found errors: the first one is marked in the editor (like a Python error), and the run is over
    // (the AI's run_file and the extensions hear it)
    func compileFailed(file: String, line: Int, message: String) {
        if line > 0 {
            errorLine = line
            errorFile = file
            errorMessage = message
        }
        NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
            "file": file, "success": false, "error": message, "line": line])
    }

    // Runs the whole program once recording every step; then the visualizer lets you move through them
    func visualize(_ code: String, name: String, files: [String: String] = [:]) {
        guard ready, !running else { return }
        if installing {
            log("A library is being installed: wait until it finishes, then try again.", .info, output: true)
            return
        }
        runName = name
        clearError()
        replActive = false
        replMore = false
        vizCode = code
        guard let json = payload(code, name, files) else { return }
        running = true
        runStarted = Date()
        vizParsing = false
        vizBuilder = VizBuilder()
        vizSteps = 0
        vizLoading = true
        log("Visualize \(name): recording the steps…", .info, output: true)
        webView.evaluateJavaScript("(function(a){ runViz(a[0], a[1], a[2]); })(\(json))", completionHandler: nil)
    }
    
    // MARK: Interactive mode
    
    func startREPL(files: [String: String]) {
        guard ready, !running, !replActive else { return }
        guard let json = payload("", "", files) else { return }
        replActive = true
        replMore = false
        running = true
        webView.evaluateJavaScript("(function(a){ replStart(a[1], a[2]); })(\(json))", completionHandler: nil)
    }
    
    static func isWarning(_ t: String) -> Bool {
        guard !t.contains("Traceback (most recent call last)") else { return false }
        let first = t.split(separator: "\n").first.map(String.init) ?? t
        return first.range(of: #"\w*Warning:"#, options: .regularExpression) != nil
            || t.hasPrefix("  warnings.warn(") || t.trimmingCharacters(in: .whitespaces).hasPrefix("warnings.warn(")
    }
    
    // Lines typed while Python is still starting the interactive mode (or running the line before)
    // wait their turn: before, they were silently lost
    private var replQueue: [String] = []
    
    func replPush(_ line: String) {
        guard replActive else { return }
        log((replMore ? "... " : ">>> ") + line, .out)
        replQueue.append(line)
        if running || !ready, replQueue.count == 1 {
            log("Starting Python… (the line runs as soon as it's ready)", .info)
        }
        pumpREPL()
    }
    
    private func pumpREPL() {
        guard replActive, ready, !running, !replQueue.isEmpty else { return }
        let line = replQueue.removeFirst()
        guard let d = try? JSONSerialization.data(withJSONObject: [line]),
              let j = String(data: d, encoding: .utf8) else { return }
        running = true
        webView.evaluateJavaScript("replPush(\(j)[0])", completionHandler: nil)
    }
    
    func endREPL() {
        replActive = false
        replMore = false
        replQueue.removeAll()
    }
    
    // Installs a library from PyPI (needs internet). It is saved on the iPad and reinstalled offline at every start.
    // fromTerminal: pip install typed in the TERMINAL, which answers there like pip on a computer
    // (before, every message went only to Settings and the terminal seemed to do nothing).
    private var pipFromTerminal = false
    
    func pipInstall(_ raw: String, fromTerminal: Bool = false) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let store = PythonStore.shared
        guard !name.isEmpty else { return }
        func say(_ text: String, error: Bool = false) {
            store.pipMessage = error ? text : nil
            if fromTerminal { log(text, error ? .err : .out) }
        }
        guard ready else { say("Python is still loading. Try again in a moment.", error: true); return }
        guard !running, !installing else { say("Wait until the current run or install finishes.", error: true); return }
        
        // A library that Python already includes (rich, numpy, pandas…): it is downloaded from the
        // Libraries list, the same thing the Download button does, and then `import` works
        let key = name.lowercased().replacingOccurrences(of: "_", with: "-")
        let pk = store.packages(for: store.active)
        if let p = pk[key] {
            if store.isDownloaded(key, pk, store.dir(store.active)) {
                store.pipMessage = nil
                if fromTerminal { log("Requirement already satisfied: \(p.name) \(p.version) (included with Python)", .out) }
                log("\(p.name) \(p.version) is included with Python and already on this iPad", .info, output: true)
                return
            }
            if fromTerminal { log("Downloading \(p.name) \(p.version) (included with Python)…", .out) }
            log("Downloading \(p.name) \(p.version), included with Python…", .info, output: true)
            store.pipBusy = p.name
            store.pipMessage = nil
            store.downloadPackage(key) { [weak self] failure in
                store.pipBusy = nil
                guard let self = self else { return }
                if let f = failure {
                    store.pipMessage = "Couldn't download \(p.name): \(f)"
                    self.log("ERROR: Couldn't download \(p.name): \(f)", .err, output: !fromTerminal)
                } else {
                    store.pipMessage = nil
                    if fromTerminal { self.log("Successfully installed \(p.name)-\(p.version)", .out) }
                    self.log("\(p.name) \(p.version) downloaded: it works offline, just import it", .info, output: true)
                }
            }
            return
        }
        
        guard let data = try? JSONSerialization.data(withJSONObject: [name]),
              let json = String(data: data, encoding: .utf8) else { return }
        installing = true
        pipFromTerminal = fromTerminal
        scheme.captured = []
        scheme.captureWheels = true
        store.pipBusy = name
        store.pipMessage = nil
        log("Installing \(name) with micropip (and its dependencies)…", .info, output: true)
        webView.evaluateJavaScript("pipInstall(\(json)[0])", completionHandler: nil)
    }
    
    // MARK: input() inside the terminal
    
    private func askInput(_ prompt: String, _ reply: @escaping (String?) -> Void) {
        if let old = inputReply { old("") }
        inputReply = reply
        term.inputPrompt = prompt
        waitingInput = true
    }
    
    func submitInput(_ text: String) {
        guard let r = inputReply else { return }
        inputReply = nil
        term.inputPrompt = nil
        waitingInput = false
        r(text)
    }
    
    private func cancelInput() {
        guard let r = inputReply else { return }
        inputReply = nil
        term.inputPrompt = nil
        waitingInput = false
        r(nil)
    }
    
    // A paused debugger stops cleanly; otherwise the engine is restarted
    // (Python runs inside a web view, so a running script can only be interrupted by restarting it)
    func stop() {
        if pendingRun != nil { cancelPendingRun(); return }
        if pendingReply != nil { debugCommand("stop"); return }
        if cellBusy != nil {
            restartWebView("Execution stopped: the notebook's kernel restarted")
            return
        }
        guard running else { return }
        if !vizParsing { vizLoading = false }
        // like Ctrl+C in a real terminal
        log("^C", .out)
        restartWebView("Execution stopped: Python restarted")
    }
    
    // Used after a failed first load, when the Python version changes and after removing a library
    func reload() {
        loadFailed = false
        restartWebView("Reloading Python \(PythonStore.shared.active.python) (Pyodide \(PythonStore.shared.active.id))…")
    }
    
    private func restartWebView(_ message: String) {
        cancelInput()
        // the cells waiting for a result: the kernel is gone
        let waiting = cellReplies
        cellReplies = [:]
        cellBusy = nil
        for (_, r) in waiting {
            r(NotebookCellResult(text: "", result: nil, images: [], error: "The kernel restarted", ename: "KernelRestart", line: 0))
        }
        NotificationCenter.default.post(name: .notebookKernelRestarted, object: nil)
        if let r = pendingReply { pendingReply = nil; r("stop") }
        let old = webView
        old.configuration.userContentController.removeScriptMessageHandler(forName: "py")
        old.uiDelegate = nil
        old.navigationDelegate = nil
        old.stopLoading()
        ready = false
        running = false
        // Python went away in the middle of a recording (memory): the steps that arrived are shown
        if vizLoading { finishRecording(nil) }
        if installing {
            installing = false
            scheme.captureWheels = false
            PythonStore.shared.pipBusy = nil
            PythonStore.shared.removeUnreferenced(scheme.captured)
            scheme.captured = []
        }
        debug = nil
        debugFile = nil
        if replActive {
            log("KeyboardInterrupt", .err)
            replActive = false
            replMore = false
        }
        log(message, .info, output: true)
        let h = WeakHandler()
        h.target = self
        let wv = PythonRunner.build(h, scheme)
        wv.uiDelegate = self
        wv.navigationDelegate = self
        webView = wv
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak wv] in
            wv?.load(URLRequest(url: PyodideScheme.indexURL))
        }
    }
    
    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) {
        guard wv === webView else { return }
        restartWebView("Python process ended unexpectedly")
    }
    
    func debugCommand(_ c: String) {
        guard let r = pendingReply else { return }
        pendingReply = nil
        debug = nil
        r(c)
    }
    
    // DEBUG CONSOLE: evaluates an expression in the paused frame (the debugger stays paused)
    func debugEval(_ expr: String) {
        let e = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !e.isEmpty else { return }
        console.lines.append(ConsoleLine(text: e, kind: .input))
        guard let r = pendingReply else {
            console.lines.append(ConsoleLine(text: "Expressions can be evaluated only while the debugger is paused.",
                                             kind: .error))
            return
        }
        pendingReply = nil
        r("eval:" + e)
    }
    
    // MARK: Errors on the line
    
    // Traceback lines of the user's code: File "<exec>", line 3 (Run) or File "<main>", line 3 (Debug)
    // Only "<main>" is the user's code ("<exec>" is Pyodide / Idle)
    private static let tracebackRx = try! NSRegularExpression(pattern: #"File "<main>", line (\d+)"#)
    
    // The line of the error in the user's code (the last one in the traceback is where it happened)
    static func tracebackLine(in s: String) -> Int? {
        let ns = s as NSString
        guard let m = tracebackRx.matches(in: s, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }
    
    func clearError() {
        if errorLine != nil { errorLine = nil }
        if errorFile != nil { errorFile = nil }
        if errorMessage != nil { errorMessage = nil }
    }
    
    private func captureError(_ text: String) {
        guard let line = PythonRunner.tracebackLine(in: text) else { return }
        let msg = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty && !$0.hasPrefix("Tip:") && !$0.hasPrefix("^") })
        errorLine = line
        errorFile = runName
        errorMessage = msg ?? "Error"
    }
    
    // The useful line of an error message (the full text stays in the terminal)
    private func shortError(_ s: String) -> String {
        let lines = s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if let l = lines.first(where: { $0.contains("find a pure Python 3 wheel") }) {
            let cleaned = l.replacingOccurrences(of: "ValueError: ", with: "")
            return cleaned + " — these libraries need compiled code and aren't available for this Python."
        }
        let useful = lines.filter { !$0.isEmpty && !$0.hasPrefix("See:") && !$0.hasPrefix("You can use") }
        return useful.last ?? lines.last ?? s
    }
    
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let b = message.body as? [String: String], let t = b["type"] else { return }
        let text = b["text"] ?? ""
        switch t {
        case "ready":
            ready = true
            loadFailed = false
            log("Python \(PythonStore.shared.active.python) ready", .info, output: true)
            Perf.note("Python ready \(Perf.sinceLaunch())")
            if let start = pendingRun {
                pendingRun = nil
                waitingToRun = false
                DispatchQueue.main.async(execute: start)
            }
            if scheme.downloaded {
                log("Python saved on this iPad: it now works offline", .info, output: true)
                PythonStore.shared.objectWillChange.send()
            }
        case "out": log(text, .out)
        case "info": log(text, .info)
        case "cell":
            // {id, r}: r is the JSON of the result of the cell
            guard let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  let id = o["id"] as? String, let r = o["r"] as? String else { break }
            let result = (try? JSONDecoder().decode(NotebookCellResult.self, from: Data(r.utf8)))
                ?? NotebookCellResult(text: "", result: nil, images: [], error: "The result couldn't be read", ename: "Error", line: 0)
            cellBusy = nil
            if let reply = cellReplies.removeValue(forKey: id) { reply(result) }
            if result.error != nil, result.ename != "KernelRestart" {
                NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
                    "file": runName ?? "", "success": false, "error": result.error ?? "", "line": result.line])
            } else {
                NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
                    "file": runName ?? "", "success": true, "error": "", "line": 0])
            }
        case "errat":
            // the file and line of a JavaScript / TypeScript error: [file, line, message]
            if let a = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any], a.count == 3,
               let file = a[0] as? String, let line = a[1] as? Int, line > 0 {
                errorLine = line
                errorFile = file
                errorMessage = a[2] as? String ?? "Error"
            }
        case "errline":
            // the line of an error of JavaScript or SQL: [line, message]
            if let a = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any], a.count == 2,
               let line = a[0] as? Int, line > 0 {
                errorLine = line
                errorFile = runName
                errorMessage = a[1] as? String ?? "Error"
            }
        case "err":
            // a warning (DeprecationWarning, UserWarning…) isn't an error: not red, the run didn't fail.
            // pandas' note about pyarrow can't be fixed in Pyodide: it's left out.
            if PythonRunner.isWarning(text) {
                if !text.contains("pyarrow") { log(text.trimmingCharacters(in: .newlines), .info, output: !running) }
                break
            }
            // errors of a program go to the terminal; errors of Python itself to OUTPUT
            log(text, .err, output: !running)
            if running {
                captureError(text)
                runErrored = true
            }
            if text.hasPrefix("Loading error") {
                loadFailed = true
                // often the network or a slow first start: one more try by itself, a few seconds later
                if !autoRetried {
                    autoRetried = true
                    log("Python didn't load (\(text.dropFirst(15).prefix(120))): trying again…", .info, output: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                        if self?.loadFailed == true { self?.reload() }
                    }
                }
            }
        case "plot":
            if let d = Data(base64Encoded: text), let img = UIImage(data: d) {
                plots.append(img)
                if plots.count > 12 { plots.removeFirst(plots.count - 12) }
                plotIndex = plots.count - 1
            }
        case "repl":
            running = false
            let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
            if let b = o["banner"] as? String {
                for l in b.components(separatedBy: "\n") { log(l, .out) }
            }
            if let e = o["err"] as? String {
                log(e.trimmingCharacters(in: .newlines), .err)
            }
            replMore = o["more"] as? Bool ?? false
            if o["exit"] as? Bool == true { endREPL() } else { pumpREPL() }
        case "pipdone":
            let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
            let name = obj?["name"] as? String ?? ""
            let lock = obj?["lock"] as? [String] ?? []
            let version = obj?["version"] as? String ?? ""
            scheme.captureWheels = false
            PythonStore.shared.finishPip(name: name, version: version, wheels: scheme.captured, lock: lock)
            scheme.captured = []
            PythonStore.shared.pipBusy = nil
            installing = false
            log("\(name) \(version) installed and saved on this iPad", .info, output: true)
            if pipFromTerminal { log("Successfully installed \(name)-\(version)", .out) }
            pipFromTerminal = false
            if obj?["relaxed"] as? Bool == true {
                log("Some dependencies of \(name) use the versions included in this Python (numpy, pandas…), not the exact ones it asks for: if something doesn't work, that's the reason.", .info, output: true)
            }
        case "piperr":
            scheme.captureWheels = false
            PythonStore.shared.pipMessage = shortError(text)
            PythonStore.shared.pipBusy = nil
            PythonStore.shared.removeUnreferenced(scheme.captured)
            scheme.captured = []
            installing = false
            log("Couldn't install the library:\n\(text)", .err, output: true)
            if pipFromTerminal { log("ERROR: " + shortError(text), .err) }
            pipFromTerminal = false
        case "viz":
            finishRecording(text)
        case "vizpart":
            // the steps arrive while the program runs: read away from the interface, in order
            let b = vizBuilder
            vizQueue.async { [weak self] in
                let n = b.add(text)
                DispatchQueue.main.async {
                    guard let self = self, self.vizBuilder === b, self.vizLoading else { return }
                    self.vizSteps = n
                }
            }
        case "files":
            // files written by the program are saved in the folder (and appear in the Explorer)
            guard let d = text.data(using: .utf8),
                  let files = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { break }
            for name in files.keys.sorted() {
                log("[file] \(name) saved in the folder", .info, output: true)
            }
            onFilesWritten?(files)
        case "done":
            if let s = runStarted {
                let ms = Int(Date().timeIntervalSince(s) * 1000)
                if ms > 1000 { Perf.note("Python ran \(runName ?? "the program") in \(ms) ms") }
                runStarted = nil
            }
            Perf.phase = "Python finished"
            if vizLoading && !vizParsing { vizLoading = false }   // the recording failed: no steps are coming
            if running {
                // the extensions hear it (Error Lens, sounds, confetti…)
                NotificationCenter.default.post(name: .programFinished, object: nil, userInfo: [
                    "file": runName ?? "", "success": !runErrored,
                    "error": errorMessage ?? (runErrored ? "Error" : ""), "line": errorLine ?? 0])
            }
            runErrored = false
            running = false
            debug = nil
            debugFile = nil
            pendingReply = nil
        default: break
        }
    }
    
    // The recording is over (text: how it ended), or it was stopped (nil: the steps recorded so far are shown)
    private func finishRecording(_ text: String?) {
        guard vizLoading, !vizParsing else { return }
        vizParsing = true
        let b = vizBuilder
        let code = vizCode
        let file = runName
        vizQueue.async {
            let t = b.trace(code: code, end: text)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.vizBuilder === b else { return }
                self.finishViz(t, file: file)
            }
        }
    }

    // Stop in the window of the recording: Python stops, and the steps already there are shown
    func stopVisualizing() {
        guard vizLoading else { return }
        finishRecording(nil)
        stop()
    }

    // the window closed while recording: nothing is shown
    func cancelVisualizing() {
        vizBuilder = VizBuilder()
        vizParsing = false
        vizLoading = false
        stop()
    }

    private func finishViz(_ trace: VizTrace?, file: String?) {
        vizParsing = false
        vizLoading = false
        guard let t = trace else {
            log("The visualizer couldn't read the recorded steps.", .err, output: true)
            return
        }
        if let e = t.error {
            log("Visualize: " + e, .err, output: true)
            if t.errorLine > 0 {
                errorLine = t.errorLine
                errorFile = file
                errorMessage = e
            }
        }
        log("Visualize: \(t.steps.count) steps recorded", .info, output: true)
        if t.truncated { log("The visualizer recorded only the first \(t.steps.count) steps.", .info, output: true) }
        if !t.steps.isEmpty {
            vizFile = file
            viz = t
        }
    }
    
    private func handlePause(_ json: String, _ reply: @escaping (String?) -> Void) {
        guard let d = json.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            reply("continue"); return
        }
        func vars(_ k: String) -> [DebugVar] {
            (o[k] as? [[String]] ?? []).compactMap {
                $0.count == 3 ? DebugVar(name: $0[0], type: $0[1], value: $0[2]) : nil
            }
        }
        let stack: [DebugFrame] = (o["stack"] as? [[Any]] ?? []).compactMap { a in
            guard a.count == 2, let n = a[0] as? String, let l = a[1] as? Int else { return nil }
            return DebugFrame(name: n, line: l)
        }
        if let ev = o["eval"] as? [Any], ev.count == 3 {
            let value = ev[1] as? String ?? ""
            let failed = ev[2] as? Bool ?? false
            if failed || !value.isEmpty {
                console.lines.append(ConsoleLine(text: value, kind: failed ? .error : .result))
            }
        }
        let watch: [WatchValue] = (o["watch"] as? [[Any]] ?? []).compactMap { a in
            guard a.count == 3, let e = a[0] as? String else { return nil }
            return WatchValue(expr: e, value: a[1] as? String ?? "", failed: a[2] as? Bool ?? false)
        }
        // the debugger doesn't know the watch expressions yet (a new session, or they changed): it's told, and pauses again
        if watch.map(\.expr) != watches {
            pendingReply = nil
            if let d = try? JSONSerialization.data(withJSONObject: watches), let j = String(data: d, encoding: .utf8) {
                reply("watches:" + j)
                return
            }
        }
        pendingReply = reply
        debug = DebugState(line: o["line"] as? Int ?? 0,
                           function: o["func"] as? String ?? "",
                           locals: vars("locals"), globals: vars("globals"), stack: stack,
                           replay: o["replay"] as? Bool ?? false, canStepBack: o["back"] as? Bool ?? false,
                           watch: watch)
    }
    
    private var autoRetried = false
    
    // MARK: Plots (plt.show() of a file)
    @Published var plots: [UIImage] = []
    @Published var plotIndex = 0
    
    // MARK: WATCH (Run and Debug)
    
    @Published private(set) var watches: [String] = UserDefaults.standard.stringArray(forKey: "debug.watches") ?? []
    
    func setWatches(_ list: [String]) {
        watches = list
        UserDefaults.standard.set(list, forKey: "debug.watches")
        // paused: the values are worked out again at once
        if let r = pendingReply, let d = try? JSONSerialization.data(withJSONObject: list),
           let j = String(data: d, encoding: .utf8) {
            pendingReply = nil
            r("watches:" + j)
        }
    }
    func addWatch(_ e: String) {
        let t = e.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !watches.contains(t) else { return }
        setWatches(watches + [t])
    }
    func removeWatch(_ e: String) { setWatches(watches.filter { $0 != e }) }
    
    // input() -> the terminal shows the prompt with a text field; special prefix -> debugger pause
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        if prompt.hasPrefix("@@DBG@@") {
            handlePause(String(prompt.dropFirst(7)), completionHandler)
            return
        }
        askInput(prompt, completionHandler)
    }
}

struct WebHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView {
        webView.isUserInteractionEnabled = false
        webView.isAccessibilityElement = false
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
