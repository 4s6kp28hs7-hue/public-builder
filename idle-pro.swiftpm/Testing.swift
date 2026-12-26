import SwiftUI
import UIKit
import Combine

// MARK: - Testing like VS Code (phase 6: build A = the view, the runs, the margin; build B = Debug Test,
// coverage, continuous run, the API for the extensions, the ⌘; chords — see TestingMore.swift)
//
// • The tests of the folder: files test_*.py / *_test.py with functions test_…, classes Test… and
//   unittest.TestCase. A quick scan of the code (TestScanner) shows them at once in the Testing view and
//   in the margin of the editor; the runs add what only pytest knows (parametrized tests: test_x[1-2]).
// • They run inside the app, offline, in Python's kernel "__tests__": pytest (a package of Pyodide, saved on
//   the iPad after the first time) with a small plugin that reports every test; without pytest (offline, the
//   very first time) a built-in runner with unittest does the same for functions, classes and TestCase.
// • Where: the Testing view (beaker in the activity bar), the TEST RESULTS panel, the icons in the margin
//   (tap: run that test), the message of a failure at the end of its line, the Command Palette ("Test: …"),
//   and the tool "tests" for the AI. Every control has an id for the computer use (testing.*).

enum TestOutcome: String {
    case passed, failed, errored, skipped
}

// What a row shows; the order is the priority when a group mixes them (a failure wins)
enum TestState: Int, Comparable {
    case unset = 0, skipped, passed, queued, running, errored, failed
    static func < (a: TestState, b: TestState) -> Bool { a.rawValue < b.rawValue }

    var icon: CI {
        switch self {
        case .unset: return .circleLargeOutline
        case .skipped: return .circleSlash
        case .passed: return .pass
        case .queued: return .history
        case .running: return .loading
        case .errored, .failed: return .error
        }
    }
    var color: UInt32 {
        switch self {
        case .unset: return 0x848484
        case .skipped: return 0x848484
        case .passed: return 0x73C991
        case .queued: return 0xCCA700
        case .running: return 0xCCA700
        case .errored, .failed: return 0xF14C4C
        }
    }
    var word: String {
        switch self {
        case .unset: return "not run"
        case .skipped: return "skipped"
        case .passed: return "passed"
        case .queued: return "queued"
        case .running: return "running"
        case .errored: return "error"
        case .failed: return "failed"
        }
    }
}

struct TestResult: Equatable {
    var outcome: TestOutcome
    var duration: Double
    var message: String
    var details: String
    var output: String
    var errorLine: Int
    var errorFile: String
}

enum TestKind: String { case folder, file, suite, function, param }

struct TestNode: Identifiable, Equatable {
    let id: String            // like pytest: "tests/test_a.py::TestX::test_y[1]" (folders: "tests/")
    var name: String
    var file: String
    var line: Int             // 1-based, 0 = unknown
    var endLine: Int
    var kind: TestKind
    var children: [String] = []
    var parent: String?
}

struct TestSummary: Equatable {
    var passed = 0, failed = 0, errored = 0, skipped = 0
    var duration: Double = 0
    var total: Int { passed + failed + errored + skipped }
    var text: String {
        var parts = ["\(passed) passed"]
        if failed > 0 { parts.append("\(failed) failed") }
        if errored > 0 { parts.append("\(errored) error\(errored == 1 ? "" : "s")") }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        return "\(total) test\(total == 1 ? "" : "s"): " + parts.joined(separator: ", ") + " · " + TestStore.time(duration)
    }
}

// MARK: - Quick scan of the code (no Python needed)

enum TestScanner {
    struct Item {
        var kind: TestKind        // suite or function
        var name: String
        var cls: String?
        var line: Int
        var endLine: Int
    }

    static func isTestFile(_ path: String) -> Bool {
        guard Workspace.ext(path) == "py" else { return false }
        let n = Workspace.displayName(path)
        return n.hasPrefix("test_") || n.hasSuffix("_test.py")
    }

    private static let defRx = try! NSRegularExpression(pattern: #"^(async\s+)?def\s+(test\w*)\s*\("#)
    private static let classRx = try! NSRegularExpression(pattern: #"^class\s+(\w+)\s*(\(([^)]*)\))?\s*:"#)

    private static func match(_ rx: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = rx.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    static func parse(_ text: String) -> [Item] {
        var items: [Item] = []
        var cls: (name: String, indent: Int, index: Int?, member: Int?)?
        var fn: (indent: Int, index: Int)?
        var lastCode = 0
        let lines = text.components(separatedBy: "\n")
        for (i, raw) in lines.enumerated() {
            let n = i + 1
            let stripped = raw.trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty || stripped.hasPrefix("#") { continue }
            var indent = 0
            for ch in raw { if ch == " " { indent += 1 } else if ch == "\t" { indent += 4 } else { break } }
            // a block ends at the first line of code that isn't inside it
            if let f = fn, indent <= f.indent {
                items[f.index].endLine = lastCode
                fn = nil
            }
            if let c = cls, indent <= c.indent {
                if let k = c.index { items[k].endLine = lastCode }
                cls = nil
            }
            if var c = cls, c.member == nil { c.member = indent; cls = c }
            if indent == 0, let m = match(classRx, stripped) {
                let name = m[1], bases = m[3]
                let isTest = name.hasPrefix("Test") || bases.contains("TestCase")
                if isTest {
                    items.append(Item(kind: .suite, name: name, cls: nil, line: n, endLine: n))
                    cls = (name, 0, items.count - 1, nil)
                } else {
                    cls = (name, 0, nil, nil)
                }
            } else if let m = match(defRx, stripped) {
                let name = m[2]
                if indent == 0 {
                    items.append(Item(kind: .function, name: name, cls: nil, line: n, endLine: n))
                    fn = (0, items.count - 1)
                } else if let c = cls, c.index != nil, indent > c.indent, indent == (c.member ?? indent), fn == nil {
                    items.append(Item(kind: .function, name: name, cls: c.name, line: n, endLine: n))
                    fn = (indent, items.count - 1)
                }
            }
            lastCode = n
        }
        if let f = fn { items[f.index].endLine = lastCode }
        if let c = cls, let k = c.index { items[k].endLine = lastCode }
        return items
    }
}

// MARK: - The tests of a window

final class TestStore: ObservableObject {
    @Published private(set) var nodes: [String: TestNode] = [:]
    @Published private(set) var roots: [String] = []
    @Published private(set) var results: [String: TestResult] = [:]
    @Published private(set) var states: [String: TestState] = [:]
    @Published private(set) var isRunning = false
    @Published private(set) var output = ""            // what the last run printed (pytest's report)
    @Published private(set) var summary: TestSummary?
    @Published private(set) var engine = ""
    @Published private(set) var notice: String?        // why the last run didn't work (Python busy, stopped…)
    @Published private(set) var lastRunIDs: [String] = []   // the tests of the last run, in order (TEST RESULTS)
    @Published var collapsed: Set<String> = []
    @Published var filter = ""
    @Published var selected: String?                   // the test shown in TEST RESULTS / selected in the tree
    // build B
    @Published private(set) var runKind: TestRunKind = .run          // what the run going on (or the last one) is
    @Published private(set) var coverage: [String: FileCoverage] = [:]   // file → lines run / not run (last coverage run)
    @Published private(set) var coverageEngine = ""
    @Published var inlineCoverage: Bool = UserDefaults.standard.object(forKey: "testing.inlineCoverage") as? Bool ?? true {
        didSet { UserDefaults.standard.set(inlineCoverage, forKey: "testing.inlineCoverage") }
    }
    // Continuous Run: the tests run again by themselves when a Python file of the folder is saved
    @Published var continuousRun: Bool = UserDefaults.standard.bool(forKey: "testing.continuousRun") {
        didSet { UserDefaults.standard.set(continuousRun, forKey: "testing.continuousRun") }
    }
    @Published var chordKey = "⌘;"
    @Published var chordPending = false                // ⌘; was pressed: waiting for the second key
    private(set) var lastRequest: (ids: [String], kind: TestRunKind)?   // Rerun Last Run / Debug Last Run
    private var continuousWork: DispatchWorkItem?
    private var continuousAgain = false                // a file was saved during a run: one more run at the end
    private var pendingSaved: Set<String> = []
    private var debugWatch: AnyCancellable?

    weak var ws: Workspace?
    weak var py: PythonRunner?
    var onRunStart: (() -> Void)?                      // the window shows TEST RESULTS
    var onDebugStart: ((String) -> Void)?              // the window opens the test file and shows the terminal
    var onDebugPause: ((String, Int) -> Void)?         // the debugger paused: the editor goes to that line
    private var pauseWatch: AnyCancellable?

    private var scanned: [String: [TestScanner.Item]] = [:]   // file → what the scan found
    private var extra: [String: Int] = [:]                    // ids only pytest knows (parametrized…) → line
    private var scope: [String] = []                          // what the run going on asked (empty: all)
    private var scanWork: DispatchWorkItem?
    private var subs: Set<AnyCancellable> = []
    private var waiting: [(String) -> Void] = []              // the AI waits for the end of the run

    static let marker = "@@IDLE-TESTS@@"

    func attach(ws: Workspace, py: PythonRunner) {
        guard self.ws !== ws else { return }
        self.ws = ws
        self.py = py
        subs.removeAll()
        ws.$names
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.scan() }
            .store(in: &subs)
        // another folder: the results of the old one go
        ws.$rootPath
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, !self.isRunning else { return }
                self.results = [:]; self.extra = [:]; self.summary = nil; self.output = ""
                self.notice = nil; self.lastRunIDs = []; self.selected = nil
                self.scan()
            }
            .store(in: &subs)
        for name in [Notification.Name.workspaceSaved, .workspaceFilesWritten] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] n in
                    self?.scheduleScan()
                    if n.name == .workspaceSaved { self?.savedForContinuousRun(n.userInfo?["files"] as? [String] ?? []) }
                }
                .store(in: &subs)
        }
        scan()
    }

    // MARK: Scan

    func scheduleScan(delay: Double = 0.5) {
        scanWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.scan() }
        scanWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func scan() {
        guard let ws = ws else { return }
        let list = ws.names.filter(TestScanner.isTestFile)
        var texts: [String: String] = [:]
        var toRead: [String] = []
        for n in list {
            if let t = ws.cachedText(n) { texts[n] = t } else { toRead.append(n) }
        }
        let root = ws.rootURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var all = texts
            // never waits for iCloud: a file not on the iPad yet is scanned the next time
            for n in toRead { if let t = Workspace.quickRead(root.appendingPathComponent(n)) { all[n] = t } }
            var parsed: [String: [TestScanner.Item]] = [:]
            for (n, t) in all { parsed[n] = TestScanner.parse(t) }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.scanned = parsed.filter { list.contains($0.key) }
                self.rebuild()
            }
        }
    }

    // the tree: folders › files › classes › tests › parameters
    private func rebuild() {
        var out: [String: TestNode] = [:]
        var tops: [String] = []

        func add(_ node: TestNode) {
            if out[node.id] != nil { return }
            var n = node
            if let p = n.parent {
                if out[p] != nil, !(out[p]!.children.contains(n.id)) { out[p]!.children.append(n.id) }
            } else if !tops.contains(n.id) {
                tops.append(n.id)
            }
            n.children = []
            out[n.id] = n
        }
        func ensureFile(_ file: String) {
            guard out[file] == nil else { return }
            var parent: String? = nil
            var acc = ""
            for part in file.split(separator: "/").dropLast() {
                acc += part + "/"
                add(TestNode(id: acc, name: String(part), file: "", line: 0, endLine: 0, kind: .folder, parent: parent))
                parent = acc
            }
            add(TestNode(id: file, name: Workspace.displayName(file), file: file, line: 0, endLine: 0, kind: .file, parent: parent))
        }
        // an id of pytest ("f.py::A::test_x[1]"): its missing ancestors are created
        func insert(_ id: String, line: Int) {
            guard out[id] == nil else { return }
            let parts = id.components(separatedBy: "::")
            guard let file = parts.first, !file.isEmpty else { return }
            ensureFile(file)
            guard parts.count > 1 else { return }
            var parent = file
            for (k, p) in parts.dropFirst().enumerated() {
                let isLast = k == parts.count - 2
                if isLast, let b = p.firstIndex(of: "[") {
                    let base = parent + "::" + String(p[..<b])
                    if out[base] == nil {
                        add(TestNode(id: base, name: String(p[..<b]), file: file, line: line, endLine: line, kind: .function, parent: parent))
                    }
                    let fullID = base + String(p[b...])
                    let baseLine = out[base]?.line ?? line
                    add(TestNode(id: fullID, name: String(p[b...]), file: file, line: baseLine, endLine: baseLine, kind: .param, parent: base))
                    return
                }
                let nid = parent + "::" + p
                if out[nid] == nil {
                    add(TestNode(id: nid, name: p, file: file, line: line, endLine: line, kind: isLast ? .function : .suite, parent: parent))
                }
                parent = nid
            }
        }

        for file in scanned.keys.sorted() {
            let items = scanned[file] ?? []
            if items.isEmpty && results[file] == nil { continue }
            ensureFile(file)
            for it in items {
                let parent = it.cls.map { file + "::" + $0 } ?? file
                let id = parent + "::" + it.name
                add(TestNode(id: id, name: it.name, file: file, line: it.line, endLine: it.endLine,
                             kind: it.kind, parent: parent))
            }
        }
        // what only the runs know: parameters, tests the scan didn't see, files that failed to import
        let known = Set(scanned.keys)
        for (id, line) in extra.sorted(by: { $0.key < $1.key }) {
            let file = id.components(separatedBy: "::").first ?? ""
            guard known.contains(file) else { continue }       // a file gone from the folder
            insert(id, line: line)
        }
        for id in results.keys where out[id] == nil {
            let file = id.components(separatedBy: "::").first ?? ""
            if known.contains(file) { insert(id, line: results[id]?.errorLine ?? 0) }
        }
        // children in the order of the file, folders and files by name
        for (id, n) in out where !n.children.isEmpty {
            out[id]!.children = n.children.sorted { a, b in
                let x = out[a]!, y = out[b]!
                if (x.kind == .folder || x.kind == .file) && (y.kind == .folder || y.kind == .file) {
                    if x.kind != y.kind { return x.kind == .folder }
                    return x.name.localizedStandardCompare(y.name) == .orderedAscending
                }
                return x.line != y.line ? x.line < y.line : x.id < y.id
            }
        }
        tops.sort { a, b in
            let x = out[a]!, y = out[b]!
            if x.kind != y.kind { return x.kind == .folder }
            return x.name.localizedStandardCompare(y.name) == .orderedAscending
        }
        nodes = out
        roots = tops
        recompute()
    }

    // MARK: States

    private func inScope(_ id: String) -> Bool {
        guard isRunning else { return false }
        if scope.isEmpty { return true }
        for s in scope {
            if id == s { return true }
            if id.hasPrefix(s + "::") { return true }
            if id.hasPrefix(s + "[") { return true }
            if s.hasSuffix("/") && id.hasPrefix(s) { return true }
        }
        return false
    }

    private func recompute() {
        var st: [String: TestState] = [:]
        func walk(_ id: String) -> TestState {
            guard let n = nodes[id] else { return .unset }
            var s: TestState = .unset
            if let r = results[id] {
                switch r.outcome {
                case .passed: s = .passed
                case .failed: s = .failed
                case .errored: s = .errored
                case .skipped: s = .skipped
                }
            }
            if n.children.isEmpty {
                if results[id] == nil && inScope(id) { s = .running }
            } else {
                for c in n.children { s = max(s, walk(c)) }
            }
            st[id] = s
            return s
        }
        for r in roots { _ = walk(r) }
        states = st
    }

    func state(_ id: String) -> TestState { states[id] ?? .unset }

    // only the tests still in the folder (a result of another folder doesn't count)
    var failedCount: Int { failedIDs.count }
    var testCount: Int { nodes.values.filter { ($0.kind == .function && $0.children.isEmpty) || $0.kind == .param }.count }

    // MARK: For the editor

    // the icons of the margin: line → state (tests and classes of that file)
    func marks(for file: String) -> [Int: TestState] {
        guard TestScanner.isTestFile(file) else { return [:] }
        var out: [Int: TestState] = [:]
        for n in nodes.values where n.file == file && n.line > 0 && (n.kind == .function || n.kind == .suite) {
            out[n.line] = state(n.id)
        }
        return out
    }

    // the message of each failure at the end of the line where it failed
    func notes(for file: String) -> [Int: InlineNote] {
        var out: [Int: InlineNote] = [:]
        for (_, r) in results where (r.outcome == .failed || r.outcome == .errored) && r.errorFile == file && r.errorLine > 0 {
            let first = r.message.components(separatedBy: "\n").first ?? r.message
            out[r.errorLine] = InlineNote(text: "✗ " + String(first.prefix(160)), color: 0xF14C4C)
        }
        return out
    }

    // the test (or class) whose icon is on that line
    func testID(atLine line: Int, in file: String) -> String? {
        nodes.values.first { $0.file == file && $0.line == line && ($0.kind == .function || $0.kind == .suite) }?.id
    }

    // the innermost test around the cursor
    func testID(around line: Int, in file: String) -> String? {
        let inside = nodes.values.filter {
            $0.file == file && ($0.kind == .function || $0.kind == .suite) && $0.line <= line && line <= max($0.endLine, $0.line)
        }
        return inside.min { a, b in
            if a.kind != b.kind { return a.kind == .function }
            return (a.endLine - a.line) < (b.endLine - b.line)
        }?.id
    }

    // MARK: Run

    var failedIDs: [String] {
        results.filter { ($0.value.outcome == .failed || $0.value.outcome == .errored) && nodes[$0.key] != nil }.map(\.key).sorted()
    }

    // ids: tests, classes, files or folders ("tests/"); empty = every test of the folder
    // kind .coverage: also the lines of the folder's code that the tests ran (coverage.py, or a tracer of ours)
    func run(_ ids: [String], kind: TestRunKind = .run, done: ((String) -> Void)? = nil) {
        if kind == .debug { debug(ids, done: done); return }
        if let d = done { waiting.append(d) }
        guard !isRunning else { return }
        guard let py = py, let ws = ws else { finishWaiting("Testing isn't ready yet."); return }
        guard py.ready else {
            notice = "Python is still loading: run the tests again in a moment."
            finishWaiting(notice!)
            return
        }
        notice = nil
        scope = ids
        runKind = kind
        lastRequest = (ids, kind)
        isRunning = true
        // the old results of what runs again are cleared (the rows show "running")
        for k in results.keys where inScope(k) { results[k] = nil }
        selected = nil
        recompute()
        onRunStart?()
        let args = ids.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        // without "\/": the list goes into the Python code as it is (build-81 wrote prova\/test.py and no test matched)
        let argsJSON = (try? JSONSerialization.data(withJSONObject: args, options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        // "import coverage" in the code: Pyodide loads the package (saved on the iPad after the first time)
        let prefix = kind == .coverage ? "try:\n    import coverage\nexcept Exception:\n    pass\n" : ""
        let code = prefix + TestStore.runner + "\n_idle_tests_main(\"/home/pyodide/ws\", " + argsJSON + ", \"" + kind.rawValue + "\")\n"
        ws.loadTextFiles(forFile: nil) { [weak self] files in
            py.runCell(id: "tests-" + UUID().uuidString, notebook: "__tests__", code: code, files: files) { r in
                self?.finish(r)
            }
        }
    }

    func runAll(kind: TestRunKind = .run, done: ((String) -> Void)? = nil) { run([], kind: kind, done: done) }

    func runFailed(kind: TestRunKind = .run, done: ((String) -> Void)? = nil) {
        let f = failedIDs
        guard !f.isEmpty else { done?("No test failed in the last run."); return }
        run(f, kind: kind, done: done)
    }

    // Test: Rerun Last Run (⌘; L) / Debug Last Run (⌘; ⌘L)
    func rerunLast(debug: Bool = false, done: ((String) -> Void)? = nil) {
        guard let last = lastRequest else { done?("No test has run yet."); return }
        run(last.ids, kind: debug ? .debug : (last.kind == .debug ? .run : last.kind), done: done)
    }

    func stop() {
        guard isRunning else { return }
        // a paused debugger stops cleanly (the debug run ends); otherwise the kernel restarts: the run ends "stopped"
        py?.stop()
    }

    var isDebugging: Bool { isRunning && runKind == .debug }

    // MARK: Debug Test — the runner under the debugger of the app (breakpoints, steps, variables, WATCH)
    //
    // The debugger follows one file: the tests asked must be in the same file (Debug All: the open test file,
    // or the first one). With breakpoints in that file it stops there; without, at the first line of each test.
    func debug(_ ids: [String], done: ((String) -> Void)? = nil) {
        if let d = done { waiting.append(d) }
        guard !isRunning else { return }
        guard let py = py, let ws = ws else { finishWaiting("Testing isn't ready yet."); return }
        guard py.ready else {
            notice = "Python is still loading: debug the tests again in a moment."
            finishWaiting(notice!)
            return
        }
        guard !py.running else {
            notice = "Python is busy with another program: stop it first (⌘.)."
            finishWaiting(notice!)
            return
        }
        var wanted = ids
        if wanted.isEmpty {
            let files = nodes.values.filter { $0.kind == .file }.map(\.id).sorted()
            let pick = ws.activeName.flatMap { a in files.contains(a) ? a : nil } ?? files.first
            guard let f = pick else { notice = "No tests found to debug."; finishWaiting(notice!); return }
            wanted = [f]
        }
        let files = Set(wanted.map { fileOf($0) })
        guard files.count == 1, let file = files.first, !file.hasSuffix("/"), !file.isEmpty else {
            notice = "The debugger follows one file at a time: debug the tests of one file (or one test)."
            finishWaiting(notice!)
            return
        }
        let bps = Array(ws.bps(for: file)).sorted()
        // no breakpoints: stop at the first line of the tests asked (their functions' names)
        var entry: [String] = []
        if bps.isEmpty {
            for n in nodes.values where n.file == file && n.kind == .function {
                if TestStore.asked(n.id, by: wanted) { entry.append(n.name) }
            }
        }
        notice = nil
        scope = wanted
        runKind = .debug
        lastRequest = (wanted, .debug)
        isRunning = true
        for k in results.keys where inScope(k) { results[k] = nil }
        selected = nil
        recompute()
        onDebugStart?(file)
        // like VS Code: the editor follows the paused line of the test file
        pauseWatch = py.$debug.receive(on: RunLoop.main).sink { [weak self] d in
            guard let self = self, self.isDebugging, let d = d, py.debugFile == file else { return }
            self.onDebugPause?(file, d.line)
        }
        let args = wanted.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        let argsJSON = (try? JSONSerialization.data(withJSONObject: args, options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let code = TestStore.runner + "\n_idle_tests_main(\"/home/pyodide/ws\", " + argsJSON + ", \"debug\")\n"
        // the end of the debug run: Python stops running (done, Stop, or Python restarted)
        let started = TestOnce()
        debugWatch = py.$running.receive(on: RunLoop.main).sink { [weak self] on in
            if on { started.done = true; return }
            guard started.done else { return }
            self?.debugWatch = nil
            DispatchQueue.main.async { self?.finishDebug(ran: true) }
        }
        ws.loadTextFiles(forFile: file) { files in
            py.run(code, name: file, debugBreakpoints: bps, files: files,
                   traceFile: "/home/pyodide/ws/" + file, entry: Array(Set(entry)).sorted())
        }
        // it never started (a library being installed…): the run doesn't stay "running" for ever
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self = self, !started.done, self.isRunning, self.runKind == .debug, !py.running else { return }
            self.debugWatch = nil
            self.finishDebug(ran: false)
        }
    }

    private func finishDebug(ran: Bool) {
        guard isRunning, runKind == .debug else { return }
        pauseWatch = nil
        guard ran else {
            finish(NotebookCellResult(text: "", result: nil, images: [], error: "The debug run couldn't start (Python is busy).",
                                      ename: "Stopped", line: 0))
            return
        }
        let read = "(lambda p: open(p).read() if __import__('os').path.exists(p) else '')('/tmp/idle_tests_debug.json')"
        py?.evalPython(read) { [weak self] text in
            guard let self = self else { return }
            let t = text ?? ""
            if t.isEmpty || t.hasPrefix("ERR:") {
                self.finish(NotebookCellResult(text: "", result: nil, images: [], error: "The debug run was stopped.",
                                               ename: "Stopped", line: 0))
            } else {
                self.finish(NotebookCellResult(text: "The output of the debug run is in the TERMINAL.\n" + TestStore.marker + t,
                                               result: nil, images: [], error: nil, ename: "", line: 0))
            }
        }
    }

    // a test of the tree is part of what was asked (a file, a class, the test, or one of its parameters)
    static func asked(_ id: String, by wanted: [String]) -> Bool {
        for w in wanted {
            if id == w || id.hasPrefix(w + "::") || w.hasPrefix(id + "[") { return true }
            if w.hasSuffix("/") && id.hasPrefix(w) { return true }
        }
        return false
    }

    func fileOf(_ id: String) -> String {
        if id.hasSuffix("/") { return id }
        return id.components(separatedBy: "::").first ?? id
    }

    // MARK: Continuous Run (like the eye of VS Code): a saved Python file runs the tests again

    private func savedForContinuousRun(_ files: [String]) {
        guard continuousRun else { return }
        let py = files.filter { Workspace.ext($0) == "py" }
        guard !py.isEmpty else { return }
        pendingSaved.formUnion(py)
        if isRunning { continuousAgain = true; return }
        continuousWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.continuousFire() }
        continuousWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }

    private func continuousFire() {
        guard continuousRun, !isRunning else { return }
        let saved = pendingSaved
        pendingSaved = []
        guard !saved.isEmpty, !roots.isEmpty else { return }
        // only test files saved: their tests; code saved: every test (it may be used anywhere)
        let ids: [String] = saved.allSatisfy(TestScanner.isTestFile) ? saved.filter { nodes[$0] != nil }.sorted() : []
        if !saved.allSatisfy(TestScanner.isTestFile) || !ids.isEmpty {
            run(ids, kind: coverage.isEmpty ? .run : .coverage)
        }
    }

    // MARK: Coverage

    // the margin of a file: line → run (true) / not run (false)
    func coverageMarks(for file: String) -> [Int: Bool] {
        guard inlineCoverage, let c = coverage[file] else { return [:] }
        var out: [Int: Bool] = [:]
        for l in c.covered { out[l] = true }
        for l in c.missing { out[l] = false }
        return out
    }

    var coverageTotal: FileCoverage {
        var t = FileCoverage(covered: [], missing: [])
        var cov = 0, all = 0
        for c in coverage.values { cov += c.covered.count; all += c.covered.count + c.missing.count }
        t.coveredCount = cov
        t.totalCount = all
        return t
    }

    func clearCoverage() {
        coverage = [:]
        coverageEngine = ""
    }

    // a file changed in the editor: its coverage would mark the wrong lines
    func fileEdited(_ file: String) {
        if coverage[file] != nil { coverage[file] = nil }
    }

    func clearResults() {
        guard !isRunning else { return }
        results = [:]
        extra = [:]
        output = ""
        summary = nil
        notice = nil
        lastRunIDs = []
        selected = nil
        rebuild()
    }

    private func finish(_ r: NotebookCellResult) {
        isRunning = false
        defer {
            NotificationCenter.default.post(name: .testsFinished, object: self)
            if continuousAgain {
                continuousAgain = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.continuousFire() }
            }
        }
        let text = r.text
        guard let range = text.range(of: TestStore.marker, options: .backwards) else {
            // the run didn't get to the end: Python busy, kernel restarted (Stop), an error of ours
            let why: String
            switch r.ename {
            case "Busy", "NotReady": why = r.error ?? "Python is busy."
            case "KernelRestart": why = "The run was stopped (Python restarted)."
            case "Stopped": why = r.error ?? "The debug run was stopped."
            default: why = r.error ?? "The tests couldn't run."
            }
            notice = why
            output = text.isEmpty ? why : text + "\n" + why
            // TEST RESULTS shows this run (stopped), not the summary of the one before
            summary = nil
            lastRunIDs = []
            selected = nil
            scope = []
            recompute()
            finishWaiting(why)
            return
        }
        output = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let json = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            notice = "The results of the tests couldn't be read."
            scope = []
            recompute()
            finishWaiting(notice!)
            return
        }
        engine = o["engine"] as? String ?? ""
        var sum = TestSummary()
        sum.duration = o["duration"] as? Double ?? 0
        var order: [String] = []
        for c in o["collected"] as? [[String: Any]] ?? [] {
            if let id = c["id"] as? String { extra[id] = c["line"] as? Int ?? 0 }
        }
        for t in o["tests"] as? [[String: Any]] ?? [] {
            guard let id = t["id"] as? String, !id.isEmpty else { continue }
            let outcome: TestOutcome = TestOutcome(rawValue: t["outcome"] as? String ?? "") ?? .errored
            let duration: Double = t["duration"] as? Double ?? 0
            let message: String = t["message"] as? String ?? ""
            let details: String = t["details"] as? String ?? ""
            let captured: String = t["output"] as? String ?? ""
            let errorLine: Int = t["errorLine"] as? Int ?? 0
            let errorFile: String = t["errorFile"] as? String ?? ""
            results[id] = TestResult(outcome: outcome, duration: duration, message: message, details: details,
                                     output: captured, errorLine: errorLine, errorFile: errorFile)
            if id.contains("::") { extra[id] = extra[id] ?? (t["line"] as? Int ?? 0) }
            order.append(id)
            switch outcome {
            case .passed: sum.passed += 1
            case .failed: sum.failed += 1
            case .errored: sum.errored += 1
            case .skipped: sum.skipped += 1
            }
        }
        if let e = o["error"] as? String, !e.isEmpty { notice = "pytest stopped: " + e }
        if let c = o["coverage"] as? [String: Any] {
            coverageEngine = c["engine"] as? String ?? ""
            var files: [String: FileCoverage] = [:]
            for (f, v) in c["files"] as? [String: Any] ?? [:] {
                guard let pair = v as? [Any], pair.count == 2 else { continue }
                let run: [Int] = (pair[0] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                let miss: [Int] = (pair[1] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                files[f] = FileCoverage(covered: Set(run), missing: Set(miss))
            }
            coverage = files
        }
        if order.isEmpty && notice == nil {
            notice = scope.isEmpty ? "No tests found. Tests are files named test_*.py or *_test.py with functions test_…"
                                   : "No test matched what was asked."
        }
        summary = sum
        lastRunIDs = order
        selected = order.first { results[$0]?.outcome == .failed || results[$0]?.outcome == .errored }
        scope = []
        rebuild()
        finishWaiting(report(order))
    }

    private func finishWaiting(_ text: String) {
        let w = waiting
        waiting = []
        for d in w { d(text) }
    }

    // MARK: Text for the AI (tool "tests")

    static func time(_ s: Double) -> String {
        s < 1 ? "\(Int((s * 1000).rounded())) ms" : String(format: "%.2f s", s)
    }

    func report(_ ids: [String]) -> String {
        var lines: [String] = []
        if let s = summary { lines.append((engine.isEmpty ? "" : engine + " · ") + s.text) }
        if let n = notice { lines.append(n) }
        if runKind == .coverage && !coverage.isEmpty { lines.append(coverageReport()) }
        for id in ids {
            guard let r = results[id], r.outcome == .failed || r.outcome == .errored else { continue }
            let fileOfError: String = r.errorFile.isEmpty ? (id.components(separatedBy: "::").first ?? id) : r.errorFile
            let at: String = r.errorLine > 0 ? " (" + fileOfError + ":" + String(r.errorLine) + ")" : ""
            lines.append("")
            lines.append((r.outcome == .failed ? "FAILED " : "ERROR ") + id + at)
            lines.append("  " + r.message.replacingOccurrences(of: "\n", with: "\n  "))
            let d = r.details.components(separatedBy: "\n").suffix(30).joined(separator: "\n")
            if !d.isEmpty { lines.append(d) }
            if !r.output.isEmpty { lines.append("  captured output:\n  " + String(r.output.prefix(1500)).replacingOccurrences(of: "\n", with: "\n  ")) }
        }
        let skipped = ids.filter { results[$0]?.outcome == .skipped }
        if !skipped.isEmpty {
            lines.append("")
            var names: [String] = []
            for id in skipped {
                let why: String = results[id]?.message ?? ""
                names.append(why.isEmpty ? id : id + " (" + why + ")")
            }
            lines.append("Skipped: " + names.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    // the tree with the state of every row and the ids to tap
    func describe() -> String {
        if roots.isEmpty {
            return "No tests found in the folder. Tests are files named test_*.py or *_test.py with functions test_… (pytest style) or classes Test… / unittest.TestCase."
        }
        var out: [String] = []
        if let s = summary { out.append("Last run: " + (engine.isEmpty ? "" : engine + " · ") + s.text) }
        func walk(_ id: String, _ depth: Int) {
            guard let n = nodes[id] else { return }
            let s = state(id)
            var line = String(repeating: "  ", count: depth) + "[\(s.word)] " + n.name
            if n.kind != .folder { line += "   id: " + id }
            if n.line > 0, n.kind != .param { line += "  (line \(n.line))" }
            if let r = results[id], r.outcome == .failed || r.outcome == .errored {
                line += "  — " + (r.message.components(separatedBy: "\n").first ?? "")
            }
            out.append(line)
            for c in n.children { walk(c, depth + 1) }
        }
        for r in roots { walk(r, 0) }
        out.append("")
        out.append("Tap ids: testing.item:<id> (opens it), testing.item:<id>/run, testing.item:<id>/debug, testing.runAll, testing.debugAll, testing.coverageAll, testing.refresh; margin: editor.test:<file>:<line>.")
        if !coverage.isEmpty { out.append(coverageReport()) }
        if continuousRun { out.append("Continuous run is on (the tests run again when a Python file is saved).") }
        return out.joined(separator: "\n")
    }

    // MARK: The test files of the user's tests (sample)

    static let sample = """
    # A first test: run it with the ▶ in the margin or in the Testing view (the beaker).
    # pytest finds the functions that start with test_ in files named test_*.py.

    def add(a, b):
        return a + b


    def test_add():
        assert add(2, 3) == 5


    def test_add_negative():
        assert add(-1, -1) == -2


    class TestStrings:
        def test_upper(self):
            assert "idle".upper() == "IDLE"

        def test_split(self):
            assert "a,b,c".split(",") == ["a", "b", "c"]

    """
}

// MARK: - The Testing view (side bar)

struct TestingView: View {
    @ObservedObject var store: TestStore
    var onOpen: (String, Int) -> Void
    var onCreateSample: () -> Void
    var onShowResults: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            title
            filterBox
                .padding(.horizontal, 12).padding(.bottom, 6)
            status
            if store.roots.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows()) { r in row(r.id, r.depth) }
                    }
                    .padding(.bottom, 8)
                }
            }
            Spacer(minLength: 0)
            if !store.coverage.isEmpty {
                TestCoverageSection(store: store, onOpen: onOpen)
            }
        }
    }

    // "TESTING  ↻ ▷▷ ⊟ ···"
    private var title: some View {
        HStack(spacing: 2) {
            Text("TESTING").font(.system(size: 11)).foregroundStyle(VS.fg).lineLimit(1)
            Spacer(minLength: 4)
            ActionButton(icon: .refresh, help: "Refresh Tests", enabled: !store.isRunning, agentID: "testing.refresh") { store.scan() }
            if store.isRunning {
                ActionButton(icon: .debugStop, help: "Cancel Test Run", agentID: "testing.stop") { store.stop() }
            } else {
                ActionButton(icon: .runAll, help: "Run Tests", enabled: !store.roots.isEmpty, agentID: "testing.runAll") { store.runAll() }
                ActionButton(icon: .debugAlt, help: "Debug Tests", enabled: !store.roots.isEmpty, agentID: "testing.debugAll") { store.runAll(kind: .debug) }
                ActionButton(icon: .runAllCoverage, help: "Run Tests with Coverage", enabled: !store.roots.isEmpty, agentID: "testing.coverageAll") {
                    store.runAll(kind: .coverage)
                }
            }
            ActionButton(icon: .collapseAll, help: "Collapse All", agentID: "testing.collapseAll") {
                store.collapsed = Set(store.nodes.values.filter { !$0.children.isEmpty && $0.kind != .folder }.map(\.id))
            }
            MenuButton(id: "testing.more", alignRight: true, agentLabel: "More Testing actions", items: { moreMenu() }) { open in
                Codicon(.ellipsis, size: 16)
                    .frame(width: 22, height: 22)
                    .background(open ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
            }
            .help("More Actions…")
        }
        .padding(.leading, 20).padding(.trailing, 8)
        .frame(height: VS.titleBarHeight)
    }

    private func moreMenu() -> [VSMenuItem] {
        let idle: Bool = !store.isRunning
        let some: Bool = !store.roots.isEmpty
        var m: [VSMenuItem] = [
            .item("Run All Tests", enabled: idle && some) { store.runAll() },
            .item("Debug All Tests", enabled: idle && some) { store.runAll(kind: .debug) },
            .item("Run All Tests with Coverage", enabled: idle && some) { store.runAll(kind: .coverage) },
            .item("Rerun Failed Tests", enabled: idle && store.failedCount > 0) { store.runFailed() },
            .item("Rerun Last Run", enabled: idle && store.lastRequest != nil) { store.rerunLast() },
            .item("Debug Last Run", enabled: idle && store.lastRequest != nil) { store.rerunLast(debug: true) },
            .separator,
            .item("Continuous Run (run on save)", checked: store.continuousRun) { store.continuousRun.toggle() },
        ]
        if !store.coverage.isEmpty {
            m.append(.item("Show Inline Coverage", checked: store.inlineCoverage) { store.inlineCoverage.toggle() })
            m.append(.item("Close Coverage") { store.clearCoverage() })
        }
        m += [
            .separator,
            .item("Show Test Output") { onShowResults() },
            .item("Clear All Results", enabled: idle && (store.summary != nil || !store.results.isEmpty)) { store.clearResults() },
            .separator,
            .item("Expand All") { store.collapsed = [] },
        ]
        return m
    }

    private var filterBox: some View {
        HStack(spacing: 4) {
            Codicon(.filter, size: 14, color: VS.descFg)
                .padding(.leading, 6)
            TextField("", text: $store.filter,
                      prompt: Text("Filter (e.g. text, !exclude, @failed)").foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13))
                .foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .agentField("testing.filter", "Filter the tests (text, !exclude, @failed, @passed, @skipped)", text: $store.filter)
            if !store.filter.isEmpty {
                ActionButton(icon: .close, help: "Clear Filter", size: 20, iconSize: 14, agentID: "testing.filter.clear") { store.filter = "" }
            }
        }
        .frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
    }

    // "Running 6 tests…" or "✓ 5 ✗ 1 · 6 tests · 32 ms"
    @ViewBuilder private var status: some View {
        if store.continuousRun {
            continuousBadge
        }
        if store.isRunning {
            let what: String = store.isDebugging ? "Debugging tests…" : (store.runKind == .coverage ? "Running tests with coverage…" : "Running tests…")
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(what).font(.system(size: 12)).foregroundStyle(VS.descFg)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).frame(height: VS.rowHeight)
            .agentControl("testing.status", what, role: "text", enabled: false, action: nil)
        } else if let n = store.notice {
            Text(n).font(.system(size: 12)).foregroundStyle(Color(hex: 0xCCA700))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 3)
                .agentControl("testing.status", n, role: "text", enabled: false, action: nil)
        } else if let s = store.summary {
            Button(action: onShowResults) {
                HStack(spacing: 8) {
                    count(.passed, s.passed)
                    count(.failed, s.failed + s.errored)
                    if s.skipped > 0 { count(.skipped, s.skipped) }
                    Text("· " + TestStore.time(s.duration)).font(.system(size: 12)).foregroundStyle(VS.descFg)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20).frame(height: VS.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show Test Output")
            .agentControl("testing.status", "Last run: " + s.text + " — opens TEST RESULTS", role: "button", action: onShowResults)
        }
    }

    // "◉ Continuous run: tests run again when you save" (tap: turn it off)
    private var continuousBadge: some View {
        Button { store.continuousRun = false } label: {
            HStack(spacing: 5) {
                Codicon(.eye, size: 13, color: VS.accent)
                Text("Continuous run: tests run again when a file is saved").font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                Spacer(minLength: 0)
                Codicon(.close, size: 12, color: VS.descFg)
            }
            .padding(.horizontal, 20).frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Turn Off Continuous Run")
        .agentControl("testing.continuousRun", "Continuous run is on — tap to turn it off", role: "button", value: "on") {
            store.continuousRun = false
        }
    }

    private func count(_ s: TestState, _ n: Int) -> some View {
        HStack(spacing: 3) {
            Codicon(s.icon, size: 13, color: Color(hex: s.color))
            Text("\(n)").font(.system(size: 12)).foregroundStyle(VS.fg).monospacedDigit()
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No tests have been found in this folder yet.")
                .font(.system(size: 13)).foregroundStyle(VS.fg)
            Text("Tests are files named test_*.py or *_test.py with functions that start with test_ (pytest), or unittest.TestCase classes. They run inside Idle Pro, also offline.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
            VSButton(title: "Create a Sample Test") { onCreateSample() }
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    // MARK: Rows

    // the visible rows (filter, closed groups) with their depth
    struct Row: Identifiable { let id: String; let depth: Int }

    private func rows() -> [Row] {
        let f = store.filter.trimmingCharacters(in: .whitespaces).lowercased()
        var stateFilter: Set<TestState>? = nil
        var words: [String] = []
        var excluded: [String] = []
        for w in f.split(separator: " ").map(String.init) {
            switch w {
            case "@failed": stateFilter = (stateFilter ?? []).union([.failed, .errored])
            case "@passed": stateFilter = (stateFilter ?? []).union([.passed])
            case "@skipped": stateFilter = (stateFilter ?? []).union([.skipped])
            case "@notrun": stateFilter = (stateFilter ?? []).union([.unset])
            default:
                if w.hasPrefix("!") { if w.count > 1 { excluded.append(String(w.dropFirst())) } } else { words.append(w) }
            }
        }
        let filtering = stateFilter != nil || !words.isEmpty || !excluded.isEmpty
        func matches(_ id: String) -> Bool {
            guard let n = store.nodes[id] else { return false }
            if n.children.isEmpty {
                let hay = id.lowercased()
                if let sf = stateFilter, !sf.contains(store.state(id)) { return false }
                if excluded.contains(where: { hay.contains($0) }) { return false }
                return words.allSatisfy { hay.contains($0) }
            }
            return n.children.contains { matches($0) }
        }
        var out: [Row] = []
        func walk(_ id: String, _ depth: Int) {
            guard let n = store.nodes[id] else { return }
            if filtering && !matches(id) { return }
            out.append(Row(id: id, depth: depth))
            if filtering || !store.collapsed.contains(id) {
                for c in n.children { walk(c, depth + 1) }
            }
        }
        for r in store.roots { walk(r, 0) }
        return out
    }

    // split in small pieces: one long expression was too slow for the compiler (runner Intel)
    private func row(_ id: String, _ depth: Int) -> some View {
        let n: TestNode? = store.nodes[id]
        let s: TestState = store.state(id)
        let hasChildren: Bool = !(n?.children.isEmpty ?? true)
        let open: Bool = !store.collapsed.contains(id)
        let selected: Bool = store.selected == id
        let label: String = rowLabel(id, n, s)
        let value: String? = hasChildren ? (open ? "expanded" : "collapsed") : nil
        let tap: () -> Void = { tapRow(id) }
        let body: AnyView = AnyView(rowContent(id, n, s, hasChildren, open))
        return body
            .padding(.leading, CGFloat(12 + depth * 8))
            .padding(.trailing, 8)
            .frame(height: VS.rowHeight)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .listRow(selected: selected)
            .help(rowHelp(id, n, s))
            .vsContextMenu(agent: "testing.item:" + id) { menu(id, n) }
            .agentControl("testing.item:" + id, label, role: "treeitem", value: value, selected: selected, action: tap)
    }

    private func tapRow(_ id: String) {
        store.selected = id
        let n = store.nodes[id]
        if let n = n, !n.file.isEmpty, n.kind != .file, n.kind != .folder {
            onOpen(n.file, max(1, n.line))
        } else if !(n?.children.isEmpty ?? true) {
            toggle(id)
        }
    }

    private func rowLabel(_ id: String, _ n: TestNode?, _ s: TestState) -> String {
        var t: String = (n?.name ?? id) + " — " + s.word
        if let r = store.results[id], !r.message.isEmpty {
            t += ": " + (r.message.components(separatedBy: "\n").first ?? "")
        }
        return t
    }

    private func rowHelp(_ id: String, _ n: TestNode?, _ s: TestState) -> String {
        if let r = store.results[id] { return r.message.isEmpty ? s.word : r.message }
        return n?.id ?? id
    }

    @ViewBuilder private func chevron(_ id: String, _ n: TestNode?, _ hasChildren: Bool, _ open: Bool) -> some View {
        if hasChildren {
            let icon: CI = open ? .chevronDown : .chevronRight
            let label: String = (open ? "Collapse " : "Expand ") + (n?.name ?? id)
            Button { toggle(id) } label: {
                Codicon(icon, size: 14, color: VS.fg)
                    .frame(width: 16, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .agentControl("testing.item:" + id + "/toggle", label, action: { toggle(id) })
        } else {
            Color.clear
        }
    }

    private func rowContent(_ id: String, _ n: TestNode?, _ s: TestState, _ hasChildren: Bool, _ open: Bool) -> some View {
        let name: String = n?.name ?? id
        let kind: TestKind = n?.kind ?? .function
        let leaf: Bool = n?.children.isEmpty ?? true
        let time: String? = leaf ? store.results[id].map { TestStore.time($0.duration) } : nil
        let running: Bool = store.isRunning
        return HStack(spacing: 4) {
            chevron(id, n, hasChildren, open).frame(width: 16)
            stateIcon(s, kind)
            Text(name).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            if let t = time {
                Text(t).font(.system(size: 12)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !running {
                ActionButton(icon: .play, help: "Run Test", size: 20, iconSize: 14, agentID: "testing.item:" + id + "/run") {
                    store.run([id])
                }
                if kind != .folder {
                    ActionButton(icon: .debugAltSmall, help: "Debug Test", size: 20, iconSize: 14, agentID: "testing.item:" + id + "/debug") {
                        store.run([id], kind: .debug)
                    }
                }
            }
        }
    }

    @ViewBuilder private func stateIcon(_ s: TestState, _ kind: TestKind) -> some View {
        if kind == .folder && s == .unset {
            Codicon(.folder, size: 14, color: VS.descFg)
        } else if s == .running {
            ProgressView().controlSize(.mini).frame(width: 14, height: 14)
        } else {
            Codicon(s.icon, size: 14, color: Color(hex: s.color))
        }
    }

    private func toggle(_ id: String) {
        if store.collapsed.contains(id) { store.collapsed.remove(id) } else { store.collapsed.insert(id) }
    }

    private func menu(_ id: String, _ n: TestNode?) -> [VSMenuItem] {
        let folder: Bool = n?.kind == .folder
        var m: [VSMenuItem] = [.item("Run Test", enabled: !store.isRunning) { store.run([id]) }]
        if !folder { m.append(.item("Debug Test", enabled: !store.isRunning) { store.run([id], kind: .debug) }) }
        m.append(.item("Run Test with Coverage", enabled: !store.isRunning) { store.run([id], kind: .coverage) })
        if let n = n, !n.file.isEmpty, n.kind != .folder {
            m.append(.item("Go to Test") { onOpen(n.file, max(1, n.line)) })
        }
        if store.results[id] != nil {
            m.append(.item("Show Output") { store.selected = id; onShowResults() })
        }
        m.append(.separator)
        m.append(.item("Copy Test ID") { UIPasteboard.general.string = id })
        return m
    }
}

// MARK: - TEST RESULTS (panel)

struct TestResultsPanel: View {
    @ObservedObject var store: TestStore
    var fontSize: CGFloat = 12
    var onOpen: (String, Int) -> Void

    var body: some View {
        if store.summary == nil && !store.isRunning && store.notice == nil {
            Text("No test results yet. Run tests from the Testing view (the beaker), the ▶ in the margin of a test file, or the Command Palette (Test: Run All Tests).")
                .font(.system(size: 13)).foregroundStyle(VS.descFg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 20).padding(.top, 8).padding(.trailing, 12)
        } else {
            GeometryReader { g in
                HStack(spacing: 0) {
                    list
                        .frame(width: max(180, min(320, g.size.width * 0.36)))
                    VS.border.frame(width: 1)
                    detail
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                ForEach(store.lastRunIDs, id: \.self) { id in resultRow(id) }
            }
        }
    }

    private var header: some View {
        let none: Bool = (store.summary?.total ?? 0) == 0 && store.notice != nil
        let title: String = store.isRunning ? "Running tests…" : (none ? (store.notice ?? "") : (store.summary?.text ?? (store.notice ?? "")))
        let on: Bool = store.selected == nil
        let bad: Bool = store.failedCount > 0
        return Button { store.selected = nil } label: {
            HStack(spacing: 4) {
                headerIcon(bad)
                Text(title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 3)
            .contentShape(Rectangle())
            .listRow(selected: on)
        }
        .buttonStyle(.plain)
        .agentControl("testResults.run", "The whole run: " + title, role: "treeitem", selected: on) { store.selected = nil }
    }

    @ViewBuilder private func headerIcon(_ bad: Bool) -> some View {
        if store.isRunning {
            ProgressView().controlSize(.mini)
        } else {
            Codicon(bad ? .error : .pass, size: 14, color: Color(hex: bad ? 0xF14C4C : 0x73C991))
        }
    }

    static func shortName(_ id: String) -> String {
        let parts = id.components(separatedBy: "::")
        return parts.count > 1 ? parts.dropFirst().joined(separator: " › ") : id
    }

    private func resultRow(_ id: String) -> some View {
        let r = store.results[id]
        let s: TestState = {
            switch r?.outcome {
            case .passed?: return .passed
            case .failed?: return .failed
            case .errored?: return .errored
            case .skipped?: return .skipped
            case nil: return .unset
            }
        }()
        let on = store.selected == id
        return Button { store.selected = id } label: {
            HStack(spacing: 4) {
                Codicon(s.icon, size: 14, color: Color(hex: s.color))
                Text(TestResultsPanel.shortName(id))
                    .font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                Spacer(minLength: 0)
                if let r = r { Text(TestStore.time(r.duration)).font(.system(size: 11)).foregroundStyle(VS.descFg) }
            }
            .padding(.leading, 24).padding(.trailing, 8).frame(height: VS.rowHeight)
            .contentShape(Rectangle())
            .listRow(selected: on)
        }
        .buttonStyle(.plain)
        .help(id)
        .agentControl("testResults.item:\(id)", id + " — " + s.word, role: "treeitem", selected: on) { store.selected = id }
    }

    private var detail: some View {
        let label: String = "Output of " + (store.selected ?? "the last test run")
        return ScrollView {
            detailBody
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .agentControl("testResults.output", label, role: "text", enabled: false, action: nil)
    }

    private var detailBody: AnyView {
        if let id = store.selected, let r = store.results[id] {
            return AnyView(selectedDetail(id, r))
        }
        return AnyView(runDetail)
    }

    private var runDetail: some View {
        let text: String = store.output.isEmpty ? (store.isRunning ? "Running…" : "") : store.output
        return VStack(alignment: .leading, spacing: 6) {
            if !store.engine.isEmpty {
                Text(store.engine).font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
            Text(text).font(MonoFont.font(fontSize)).foregroundStyle(VS.fg).copyMenu { text }
        }
    }

    private func selectedDetail(_ id: String, _ r: TestResult) -> some View {
        let n: TestNode? = store.nodes[id]
        let file: String = n?.file ?? ""
        let line: Int = (r.errorLine > 0 && r.errorFile == file) ? r.errorLine : max(1, n?.line ?? 1)
        let messageColor: Color = Color(hex: r.outcome == .skipped ? 0xCCCCCC : 0xF14C4C)
        let nothing: Bool = r.message.isEmpty && r.details.isEmpty && r.output.isEmpty
        let plain: String = r.outcome == .passed ? "Passed in " + TestStore.time(r.duration) + "." : r.outcome.rawValue.capitalized + "."
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(id).font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg).copyMenu { id }
                if !file.isEmpty { goToButton(file, line, id) }
            }
            if !r.message.isEmpty {
                Text(r.message).font(MonoFont.font(fontSize)).foregroundStyle(messageColor).copyMenu { r.message }
            }
            if !r.details.isEmpty {
                Text(r.details).font(MonoFont.font(fontSize)).foregroundStyle(VS.fg).copyMenu { r.details }
            }
            if !r.output.isEmpty {
                Text("Captured output").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg).padding(.top, 4)
                Text(r.output).font(MonoFont.font(fontSize)).foregroundStyle(VS.fg).copyMenu { r.output }
            }
            if nothing {
                Text(plain).font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        }
    }

    private func goToButton(_ file: String, _ line: Int, _ id: String) -> some View {
        let label: String = "Go to the test " + id + " (line " + String(line) + ")"
        return Button("Go to Test") { onOpen(file, line) }
            .font(.system(size: 12))
            .foregroundStyle(VS.accent)
            .buttonStyle(.plain)
            .agentControl("testResults.goTo", label) { onOpen(file, line) }
    }
}

// MARK: - The icons of the tests in the margin of the editor: ids for the computer use

extension CodeTextView {
    func layoutTestAnchors() {
        let key = "\(textGeneration)-\(Int(bounds.width))-\(testMarks.count)-\(Highlighter.size)-\(lensFile)"
        guard key != testAnchorKey else { return }
        testAnchorKey = key
        for v in testAnchorViews { v.removeFromSuperview() }
        testAnchorViews = []
        let file = lensFile
        for (line, state) in testMarks {
            guard let rect = lineRect(line) else { continue }
            var info = AgentControlInfo(id: "editor.test:\(file):\(line)", role: "button",
                                        label: "Run the test at line \(line) of \(Workspace.displayName(file)) (\(state.word))")
            info.action = { [weak self] in self?.onGutterTap?(line) }
            let a = AgentAnchorView(info)
            a.frame = CGRect(x: 0, y: rect.minY + textContainerInset.top, width: GutterView.glyphMargin + 4, height: rect.height)
            addSubview(a)
            testAnchorViews.append(a)
        }
    }

    // drawn by the margin (GutterView), where a breakpoint would go
    static func drawTestMark(_ s: TestState, midY: CGFloat) {
        let font = CodiconFont.ctFont(13) as UIFont
        let icon: CI = s == .unset ? .play : s.icon
        let color = UIColor(hex: s == .unset ? 0x73C991 : s.color)
        let str = icon.char as NSString
        let a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let sz = str.size(withAttributes: a)
        str.draw(at: CGPoint(x: (GutterView.glyphMargin - sz.width) / 2 + 1, y: midY - sz.height / 2), withAttributes: a)
    }
}

final class TestOnce { var done = false }

// MARK: - The buttons of TEST RESULTS

struct TestResultsActions: View {
    @ObservedObject var store: TestStore

    var body: some View {
        HStack(spacing: 4) {
            if store.isRunning {
                ActionButton(icon: .debugStop, help: "Cancel Test Run", agentID: "testResults.stop") { store.stop() }
            } else {
                ActionButton(icon: .runAll, help: "Run All Tests", enabled: !store.roots.isEmpty, agentID: "testResults.runAll") { store.runAll() }
                ActionButton(icon: .debugRestart, help: "Rerun Failed Tests", enabled: store.failedCount > 0, agentID: "testResults.rerunFailed") { store.runFailed() }
            }
            ActionButton(icon: .debugAlt, help: "Debug Last Run", enabled: !store.isRunning && store.lastRequest != nil, agentID: "testResults.debugLast") {
                store.rerunLast(debug: true)
            }
            ActionButton(icon: .clearAll, help: "Clear All Results", enabled: !store.isRunning && store.summary != nil, agentID: "testResults.clear") {
                store.clearResults()
            }
        }
    }
}

// MARK: - The window: TEST RESULTS, the sample test, the tool "tests" for the AI

extension ContentView {
    func showTestResults() {
        panelTab = .testResults
        if !showPanel { withAnimation(.easeInOut(duration: 0.15)) { showPanel = true } }
    }

    // "Create a Sample Test" (Testing view with no tests): test_example.py, opened
    func createSampleTest() {
        var name = "test_example.py"
        var k = 2
        while ws.isListed(name) { name = "test_example_\(k).py"; k += 1 }
        ws.applyPythonWrites([name: TestStore.sample])
        ws.open(name)
        tests.scheduleScan(delay: 0.2)
    }

    // Test: Run Tests in Current File / Run Test at Cursor (Command Palette)
    func runTestsInCurrentFile() { runTestsInCurrentFile(kind: .run) }

    func runTestAtCursor() { runTestAtCursor(kind: .run) }

    // the AI: list, run (ids / path / failed), results, refresh, stop, clear
    func testsTool(_ action: String, _ input: [String: Any]) async -> AgentResult {
        switch action {
        case "list", "":
            tests.scan()
            try? await Task.sleep(nanoseconds: 350_000_000)
            return AgentTools.ok(tests.describe())
        case "refresh":
            tests.scan()
            try? await Task.sleep(nanoseconds: 350_000_000)
            return AgentTools.ok("Tests found again.\n" + tests.describe())
        case "results":
            if tests.isRunning { return AgentTools.ok("A test run is going on: call results again in a moment (or wait with run).") }
            guard tests.summary != nil || tests.notice != nil else { return AgentTools.ok("No test has run yet: use action run.") }
            var t = tests.report(tests.lastRunIDs)
            if input["output"] as? Bool == true { t += "\n\nOutput of the run:\n" + String(tests.output.suffix(8000)) }
            return AgentTools.ok(t)
        case "stop":
            guard tests.isRunning else { return AgentTools.ok("No test run is going on.") }
            // a paused debugger stops cleanly (the other tests finish); otherwise Python restarts
            let clean = tests.isDebugging && py.debug != nil
            tests.stop()
            return AgentTools.ok(clean ? "The debug run was stopped: the test that was paused is marked \"stopped in the debugger\", the others finish (tests results)."
                                       : "The test run was stopped (Python restarted).")
        case "clear":
            tests.clearResults()
            return AgentTools.ok("Results cleared.")
        case "coverage":
            if input["close"] as? Bool == true { tests.clearCoverage(); return AgentTools.ok("Coverage closed.") }
            if let on = input["inline"] as? Bool { tests.inlineCoverage = on }
            return AgentTools.ok(tests.coverageReport() + (tests.coverage.isEmpty ? "" : "\nInline coverage in the editor: " + (tests.inlineCoverage ? "on" : "off") + "."))
        case "continuous":
            let v = (input["value"] as? String ?? "").lowercased()
            if v == "on" || v == "true" { tests.continuousRun = true } else if v == "off" || v == "false" { tests.continuousRun = false }
            return AgentTools.ok("Continuous run (the tests run again when a Python file is saved): " + (tests.continuousRun ? "on" : "off") + ".")
        case "debug":
            if tests.isRunning { return AgentTools.fail("A test run is already going on: wait for it (results) or stop it.") }
            var ids: [String] = []
            if let s = input["ids"] as? String {
                ids = s.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            let path = AgentTools.cleanPath(input["path"] as? String ?? "")
            if !path.isEmpty { ids.append(path) }
            if ids.contains(where: { $0.hasPrefix("/") || $0.components(separatedBy: "::")[0].split(separator: "/").contains("..") }) {
                return AgentTools.fail("Test ids are inside the folder, like test_a.py::test_x (use list).")
            }
            if input["failed"] as? Bool == true {
                ids = tests.failedIDs
                if ids.isEmpty { return AgentTools.ok("No test failed in the last run.") }
            }
            tests.run(ids, kind: .debug)
            // it pauses at a breakpoint (or the first line of the test) or ends: up to 8 s
            for _ in 0..<32 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if py.debug != nil || !tests.isRunning { break }
            }
            if let d = py.debug {
                return AgentTools.ok("Debugging \(py.debugFile ?? "the test"): paused at line \(d.line) in \(d.function). Use the tool debug (state, step_over, step_into, step_out, continue, evaluate, stop) like for a program; when the run ends, tests results has the outcome.")
            }
            if !tests.isRunning { return AgentTools.ok("The debug run ended without pausing.\n" + tests.report(tests.lastRunIDs)) }
            return AgentTools.ok(tests.notice ?? "The debug run started: it hasn't paused yet (debug state, or tests results when it ends).")
        case "run":
            if tests.isRunning { return AgentTools.fail("A test run is already going on: wait for it (results) or stop it.") }
            var ids: [String] = []
            if let s = input["ids"] as? String {
                ids = s.split(whereSeparator: { $0 == "," || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else if let a = input["ids"] as? [String] {
                ids = a
            }
            let path = AgentTools.cleanPath(input["path"] as? String ?? "")
            if !path.isEmpty { ids.append(path) }
            if ids.contains(where: { $0.hasPrefix("/") || $0.components(separatedBy: "::")[0].split(separator: "/").contains("..") }) {
                return AgentTools.fail("Test ids are inside the folder, like test_a.py::test_x (use list).")
            }
            if input["failed"] as? Bool == true {
                ids = tests.failedIDs
                if ids.isEmpty { return AgentTools.ok("No test failed in the last run.") }
            }
            if !showSidebar || sideView != .testing { showView(.testing) }
            let store = tests
            let kind: TestRunKind = input["coverage"] as? Bool == true ? .coverage : .run
            let text: String = await withCheckedContinuation { c in
                let once = TestOnce()
                store.run(ids, kind: kind) { t in
                    guard !once.done else { return }
                    once.done = true
                    c.resume(returning: t)
                }
                // a test that never ends: the AI gets an answer anyway (the run goes on; stop ends it)
                DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
                    guard !once.done else { return }
                    once.done = true
                    c.resume(returning: "The tests are still running after 120 s (a test may never end): use action stop, or results later.")
                }
            }
            let failed = store.failedCount > 0 || store.notice != nil
            return AgentResult(text: text.isEmpty ? "Done." : text, isError: false,
                               detail: store.summary.map { "\($0.passed)/\($0.total) passed" } ?? (failed ? "not run" : ""))
        default:
            return AgentTools.fail("action must be list, run, debug, results, coverage, continuous, refresh, stop or clear.")
        }
    }
}
