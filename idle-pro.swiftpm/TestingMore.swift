import SwiftUI
import UIKit
import Combine

// MARK: - Testing, phase 6 build B
//
// • Debug Test: the runner of the tests under the debugger of the app (TestStore.debug, PythonRunner.run with
//   traceFile): breakpoints, steps, variables, WATCH and Step Back in the test file; with no breakpoints it stops
//   at the first line of the test. Row button testing.item:<id>/debug, title testing.debugAll, palette, ⌘; ⌘C…
// • Coverage: "Run with Coverage" measures the lines of the folder's code (not the tests) that the tests ran —
//   coverage.py when Pyodide has it, otherwise a tracer of ours with the same result. Green/red bars in the margin
//   and a tint on the lines (Show Inline Coverage), the TEST COVERAGE section of the Testing view, percentages in
//   the Explorer.
// • Continuous Run: a saved Python file runs the tests again (test files: their tests; code: all of them).
// • ⌘; chords like VS Code: ⌘; A run all, ⌘; F current file, ⌘; C at cursor, ⌘; E failed, ⌘; L last run —
//   with ⌘ on the second key the same with the debugger, with ⇧⌘ with coverage. While the debugger is paused ⌘;
//   is still Step Into.
// • Extensions: idle.python.run(code) and idle.tests (list, run, results, coverage, onDidFinishRun).

enum TestRunKind: String {
    case run, coverage, debug
}

struct FileCoverage: Equatable {
    var covered: Set<Int>
    var missing: Set<Int>
    var coveredCount: Int
    var totalCount: Int

    init(covered: Set<Int>, missing: Set<Int>) {
        self.covered = covered
        self.missing = missing
        coveredCount = covered.count
        totalCount = covered.count + missing.count
    }

    var percent: Double { totalCount == 0 ? 100 : Double(coveredCount) * 100 / Double(totalCount) }

    var percentText: String {
        let p = percent
        if p >= 99.95 || p == 0 { return "\(Int(p.rounded()))%" }
        return String(format: "%.1f%%", p)
    }

    // like the bars of VS Code's coverage view
    var color: UInt32 {
        let p = percent
        return p >= 80 ? 0x73C991 : (p >= 50 ? 0xCCA700 : 0xF14C4C)
    }
}

extension Notification.Name {
    static let testsFinished = Notification.Name("idle.testsFinished")
}

// MARK: - Text and data for the AI and the extensions

extension TestStore {
    func coverageReport() -> String {
        guard !coverage.isEmpty else { return "No coverage yet: run the tests with coverage." }
        var lines: [String] = []
        let t = coverageTotal
        lines.append("Coverage (\(coverageEngine)): \(t.percentText) of the lines of the folder's code (\(t.coveredCount)/\(t.totalCount))")
        for f in coverage.keys.sorted() {
            guard let c = coverage[f] else { continue }
            var line = "  " + f + "  " + c.percentText + "  (\(c.coveredCount)/\(c.totalCount))"
            if !c.missing.isEmpty { line += "  not run: " + TestStore.ranges(c.missing) }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    // 3, 4, 5, 9 → "3-5, 9"
    static func ranges(_ s: Set<Int>) -> String {
        let a = s.sorted()
        var out: [String] = []
        var i = 0
        while i < a.count {
            var j = i
            while j + 1 < a.count && a[j + 1] == a[j] + 1 { j += 1 }
            out.append(i == j ? "\(a[i])" : "\(a[i])-\(a[j])")
            i = j + 1
        }
        return out.joined(separator: ", ")
    }

    func apiTest(_ id: String) -> [String: Any] {
        let n = nodes[id]
        var d: [String: Any] = ["id": id, "name": n?.name ?? id, "file": n?.file ?? fileOf(id), "line": n?.line ?? 0,
                                "kind": n?.kind.rawValue ?? "function", "state": state(id).word]
        if let r = results[id] {
            d["outcome"] = r.outcome.rawValue
            d["duration"] = r.duration
            d["message"] = r.message
            d["errorLine"] = r.errorLine
            d["errorFile"] = r.errorFile
            d["output"] = String(r.output.prefix(4000))
        }
        return d
    }

    // every test (leaves: functions and parameters) of the tree
    func apiList() -> [[String: Any]] {
        var out: [[String: Any]] = []
        func walk(_ id: String) {
            guard let n = nodes[id] else { return }
            if n.children.isEmpty, n.kind == .function || n.kind == .param { out.append(apiTest(id)) }
            for c in n.children { walk(c) }
        }
        for r in roots { walk(r) }
        return out
    }

    func apiResults() -> [String: Any] {
        var d: [String: Any] = ["running": isRunning, "kind": runKind.rawValue, "engine": engine]
        if let s = summary {
            d["passed"] = s.passed
            d["failed"] = s.failed
            d["errored"] = s.errored
            d["skipped"] = s.skipped
            d["duration"] = s.duration
        }
        if let n = notice { d["notice"] = n }
        d["tests"] = lastRunIDs.map { apiTest($0) }
        return d
    }

    func apiCoverage() -> [String: Any] {
        var files: [String: Any] = [:]
        for (f, c) in coverage {
            files[f] = ["percent": (c.percent * 10).rounded() / 10, "covered": c.covered.sorted(), "missing": c.missing.sorted()]
        }
        let t = coverageTotal
        return ["engine": coverageEngine, "percent": coverage.isEmpty ? 0 : (t.percent * 10).rounded() / 10,
                "covered": t.coveredCount, "total": t.totalCount, "files": files]
    }
}

// MARK: - TEST COVERAGE (a section of the Testing view, like the Test Coverage view of VS Code)

struct TestCoverageSection: View {
    @ObservedObject var store: TestStore
    var onOpen: (String, Int) -> Void
    @State private var open = true

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(title: "TEST COVERAGE", open: $open, border: true, agentID: "section:test coverage") {
                ActionButton(icon: store.inlineCoverage ? .eye : .eyeClosed,
                             help: store.inlineCoverage ? "Hide Inline Coverage" : "Show Inline Coverage",
                             agentID: "testing.coverage.inline") { store.inlineCoverage.toggle() }
                ActionButton(icon: .close, help: "Close Coverage", agentID: "testing.coverage.close") { store.clearCoverage() }
            }
            if open {
                let height: CGFloat = min(240, CGFloat(store.coverage.count + 1) * 22 + 6)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        totalRow
                        ForEach(store.coverage.keys.sorted(), id: \.self) { f in fileRow(f) }
                    }
                    .padding(.bottom, 6)
                }
                .frame(height: height)
            }
        }
    }

    private var totalRow: some View {
        let t: FileCoverage = store.coverageTotal
        let label: String = "All files: " + t.percentText + " of the lines run by the tests (\(t.coveredCount)/\(t.totalCount))"
        return HStack(spacing: 6) {
            Codicon(.coverage, size: 14, color: VS.descFg)
            Text("All files").font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            Spacer(minLength: 4)
            bar(t)
            Text(t.percentText).font(.system(size: 12)).foregroundStyle(VS.fg).monospacedDigit().frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.leading, 20).padding(.trailing, 10)
        .frame(height: VS.rowHeight)
        .help(store.coverageEngine)
        .agentControl("testing.coverage.total", label, role: "text", enabled: false, action: nil)
    }

    private func fileRow(_ f: String) -> some View {
        let c: FileCoverage = store.coverage[f] ?? FileCoverage(covered: [], missing: [])
        let first: Int = c.missing.min() ?? 1
        let label: String = f + ": " + c.percentText + " (\(c.coveredCount)/\(c.totalCount) lines)" +
            (c.missing.isEmpty ? "" : ", not run: " + TestStore.ranges(c.missing))
        let tap: () -> Void = { onOpen(f, first) }
        return HStack(spacing: 6) {
            FileIcon(path: f)
            Text(Workspace.displayName(f)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
            if Workspace.parent(f) != "" {
                Text(Workspace.parent(f)).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 4)
            bar(c)
            Text(c.percentText).font(.system(size: 12)).foregroundStyle(VS.fg).monospacedDigit().frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.leading, 20).padding(.trailing, 10)
        .frame(height: VS.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        .help(c.missing.isEmpty ? "Every line was run" : "Not run: lines " + TestStore.ranges(c.missing))
        .agentControl("testing.coverage.file:" + f, label + " — opens it at the first line not run", role: "item", action: tap)
    }

    private func bar(_ c: FileCoverage) -> some View {
        let w: CGFloat = 44
        let fill: CGFloat = w * CGFloat(min(100, max(0, c.percent)) / 100)
        return ZStack(alignment: .leading) {
            Capsule().fill(VS.descFg.opacity(0.25)).frame(width: w, height: 5)
            Capsule().fill(Color(hex: c.color)).frame(width: fill, height: 5)
        }
    }
}

// MARK: - Coverage in the editor: a bar in the margin, a tint behind the line

extension IndentGuideView {
    func drawCoverage(_ tv: CodeTextView) {
        guard !tv.coverageLines.isEmpty else { return }
        let topInset = tv.textContainerInset.top
        let originY = tv.contentOffset.y
        let visible = CGRect(x: 0, y: originY - topInset - 2, width: max(tv.textContainer.size.width, 1), height: bounds.height + 4)
        let green = UIColor(hex: 0x2EA043).withAlphaComponent(0.08)
        let red = UIColor(hex: 0xF14C4C).withAlphaComponent(0.13)
        for v in tv.visibleLines(in: visible) {
            guard let run = tv.coverageLines[v.line] else { continue }
            (run ? green : red).setFill()
            UIRectFill(CGRect(x: 0, y: v.y + topInset - originY, width: bounds.width, height: v.height))
        }
    }
}

extension GutterView {
    // between the numbers and the folding arrows (the Source Control bar is a little to the right)
    static func drawCoverageBar(_ run: Bool, top: CGFloat, height: CGFloat, numbersRight: CGFloat) {
        UIColor(hex: run ? 0x2EA043 : 0xF14C4C).withAlphaComponent(run ? 0.75 : 0.9).setFill()
        UIBezierPath(rect: CGRect(x: numbersRight + 2, y: top, width: 3, height: height)).fill()
    }
}

// MARK: - ⌘; chords (Testing), like VS Code

enum TestChord {
    struct Key {
        let input: String
        let mods: UIKeyModifierFlags
        let id: String
        let title: String
        let label: String       // "⌘; A"
    }

    static let keys: [Key] = [
        Key(input: "a", mods: [], id: "runAll", title: "Run All Tests", label: "⌘; A"),
        Key(input: "a", mods: .command, id: "debugAll", title: "Debug All Tests", label: "⌘; ⌘A"),
        Key(input: "a", mods: [.command, .shift], id: "coverageAll", title: "Run All Tests with Coverage", label: "⌘; ⇧⌘A"),
        Key(input: "f", mods: [], id: "runFile", title: "Run Tests in Current File", label: "⌘; F"),
        Key(input: "f", mods: .command, id: "debugFile", title: "Debug Tests in Current File", label: "⌘; ⌘F"),
        Key(input: "f", mods: [.command, .shift], id: "coverageFile", title: "Run Tests in Current File with Coverage", label: "⌘; ⇧⌘F"),
        Key(input: "c", mods: [], id: "runCursor", title: "Run Test at Cursor", label: "⌘; C"),
        Key(input: "c", mods: .command, id: "debugCursor", title: "Debug Test at Cursor", label: "⌘; ⌘C"),
        Key(input: "c", mods: [.command, .shift], id: "coverageCursor", title: "Run Test at Cursor with Coverage", label: "⌘; ⇧⌘C"),
        Key(input: "e", mods: [], id: "rerunFailed", title: "Rerun Failed Tests", label: "⌘; E"),
        Key(input: "e", mods: .command, id: "debugFailed", title: "Debug Failed Tests", label: "⌘; ⌘E"),
        Key(input: "l", mods: [], id: "rerunLast", title: "Rerun Last Run", label: "⌘; L"),
        Key(input: "l", mods: .command, id: "debugLast", title: "Debug Last Run", label: "⌘; ⌘L"),
        Key(input: "o", mods: .command, id: "showOutput", title: "Show Output", label: "⌘; ⌘O"),
        Key(input: "i", mods: .command, id: "toggleContinuous", title: "Toggle Continuous Run", label: "⌘; ⌘I"),
    ]

    static func label(_ id: String) -> String? { keys.first { $0.id == id }?.label }

    private static var installed: [UIKeyCommand] = []
    private static weak var host: UIViewController?
    private static var timeout: DispatchWorkItem?
    private static var handler: ((String?) -> Void)?

    // the second keys are there only for a moment (plain letters would take the typing otherwise)
    static func begin(on vc: UIViewController, keys: [Key] = TestChord.keys, _ done: @escaping (String?) -> Void) {
        end(nil)
        handler = done
        host = vc
        for k in keys {
            let c = UIKeyCommand(title: k.title, action: #selector(UIViewController.idleTestChordKey(_:)),
                                 input: k.input, modifierFlags: k.mods, propertyList: k.id)
            c.wantsPriorityOverSystemBehavior = true
            vc.addKeyCommand(c)
            installed.append(c)
        }
        let w = DispatchWorkItem { TestChord.end(nil) }
        timeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    static func end(_ id: String?) {
        timeout?.cancel()
        timeout = nil
        if let vc = host { for c in installed { vc.removeKeyCommand(c) } }
        installed = []
        host = nil
        let h = handler
        handler = nil
        h?(id)
    }
}

extension UIViewController {
    @objc func idleTestChordKey(_ sender: UIKeyCommand) {
        TestChord.end(sender.propertyList as? String)
    }
}

// MARK: - The window: debug / coverage of the current file and the cursor, the chords

extension ContentView {
    func runTestsInCurrentFile(kind: TestRunKind) {
        guard let f = ws.activeName, TestScanner.isTestFile(f) else {
            ws.notice = "The open file isn't a test file (test_*.py or *_test.py)."
            return
        }
        tests.run([f], kind: kind)
    }

    func runTestAtCursor(kind: TestRunKind) {
        guard let f = ws.activeName, let id = tests.testID(around: editor.cursor.line, in: f) else {
            ws.notice = "There is no test where the cursor is."
            return
        }
        tests.run([id], kind: kind)
    }

    // Debug Test: the test file in the editor, the terminal shows the run, Run and Debug the variables (like VS Code)
    func showTestDebugging(_ file: String) {
        activate(file)
        revealTerminal()
    }

    func followTestDebugger(_ file: String, _ line: Int) {
        if ws.activeName != file || activeSpecial != nil { goTo(line: line, in: file) } else { editor.goTo(line: line) }
    }

    // ⌘K — like VS Code: it clears the terminal when the keyboard is in it, otherwise it is the first key of a chord
    static let layoutChord: [TestChord.Key] = [
        TestChord.Key(input: "z", mods: [], id: "zen", title: "Toggle Zen Mode", label: "⌘K Z"),
        TestChord.Key(input: "z", mods: .command, id: "zen", title: "Toggle Zen Mode", label: "⌘K Z"),
        TestChord.Key(input: "i", mods: .command, id: "hover", title: "Show Hover", label: "⌘K ⌘I"),
        TestChord.Key(input: "s", mods: .command, id: "keys", title: "Keyboard Shortcuts", label: "⌘K ⌘S"),
    ]

    func beginLayoutChord() {
        guard GlobalKeys.once("chord") else { return }
        if ShellPromptRow.typing { clearActiveTerminal(); return }
        guard let vc = windowRef.window?.rootViewController else { return }
        let t = tests
        let v = self
        t.chordKey = "⌘K"
        t.chordPending = true
        TestChord.begin(on: vc, keys: ContentView.layoutChord) { id in
            t.chordPending = false
            switch id {
            case "zen": v.toggleZen()
            case "hover": v.showHover()
            case "keys": v.openSpecial(.keybindings)
            default: break
            }
        }
    }

    // ⌘; — Step Into while the debugger is paused, otherwise the first key of a Testing chord
    func beginTestChord() {
        if py.debug != nil { py.debugCommand("into"); return }
        guard let vc = windowRef.window?.rootViewController else { return }
        let t = tests
        let v = self
        t.chordKey = "⌘;"
        t.chordPending = true
        TestChord.begin(on: vc) { id in
            t.chordPending = false
            if let id = id { v.performTestChord(id) }
        }
    }

    func performTestChord(_ id: String) {
        let t = tests
        switch id {
        case "runAll": t.runAll()
        case "debugAll": t.runAll(kind: .debug)
        case "coverageAll": t.runAll(kind: .coverage)
        case "runFile": runTestsInCurrentFile(kind: .run)
        case "debugFile": runTestsInCurrentFile(kind: .debug)
        case "coverageFile": runTestsInCurrentFile(kind: .coverage)
        case "runCursor": runTestAtCursor(kind: .run)
        case "debugCursor": runTestAtCursor(kind: .debug)
        case "coverageCursor": runTestAtCursor(kind: .coverage)
        case "rerunFailed": t.runFailed()
        case "debugFailed": t.runFailed(kind: .debug)
        case "rerunLast": t.rerunLast()
        case "debugLast": t.rerunLast(debug: true)
        case "showOutput": showTestResults()
        case "toggleContinuous": t.continuousRun.toggle()
        default: break
        }
    }
}

// MARK: - Extensions: idle.python.run and idle.tests

extension ExtensionHost {
    // "python": idle.python.run and idle.tests.run run the user's Python (it can change the folder's files)
    static func needPython(_ m: String) -> ExtFail {
        ExtFail(message: "\(m) needs “// @permission python” in the header of the extension (and the permission on in its page).")
    }

    func testsCall(_ ext: String, _ m: String, _ a: [Any]) -> (handled: Bool, value: Any?) {
        switch m {
        case "testsList":
            guard let t = tests else { return (true, []) }
            return (true, t.apiList())
        case "testsResults":
            guard let t = tests else { return (true, [:]) }
            return (true, t.apiResults())
        case "testsCoverage":
            guard let t = tests else { return (true, [:]) }
            return (true, t.apiCoverage())
        case "testsRun":
            guard has(ext, "python") else { return (true, ExtensionHost.needPython("idle.tests.run")) }
            return (true, ExtensionHost.later)
        case "pythonRun":
            guard has(ext, "python") else { return (true, ExtensionHost.needPython("idle.python.run")) }
            return (true, ExtensionHost.later)
        default:
            return mediaCall(ext, m, a)
        }
    }

    @MainActor func testsLater(_ ext: String, _ m: String, _ a: [Any]) async -> Any? {
        switch m {
        case "testsRun":
            guard let t = tests else { return ExtFail(message: "Testing isn't ready yet.") }
            guard !t.isRunning else { return ExtFail(message: "A test run is already going on: wait for onDidFinishRun.") }
            let ids: [String] = (a.first as? [Any] ?? []).compactMap { $0 as? String }
            if ids.contains(where: { $0.hasPrefix("/") || $0.components(separatedBy: "::")[0].split(separator: "/").contains("..") }) {
                return ExtFail(message: "Test ids are inside the folder, like test_a.py::test_x (see idle.tests.list()).")
            }
            let kind = TestRunKind(rawValue: a.count > 1 ? (a[1] as? String ?? "run") : "run") ?? .run
            let _: String = await withCheckedContinuation { c in
                t.run(ids, kind: kind) { text in c.resume(returning: text) }
            }
            guard running[ext] != nil else { return nil }
            return t.apiResults()
        case "pythonRun":
            guard let py = py, let ws = ws else { return ExtFail(message: "Python isn't ready yet.") }
            let code = a.first as? String ?? (a.first as? NSNumber)?.stringValue ?? ""
            guard code.utf8.count <= 1_000_000 else { return ExtFail(message: "idle.python.run: at most 1 MB of code.") }
            let r: NotebookCellResult = await withCheckedContinuation { c in
                ws.loadTextFiles(forFile: nil) { files in
                    // its own variables (kept between calls, like a notebook), apart from the user's programs
                    py.runCell(id: "ext-" + UUID().uuidString, notebook: "__ext__" + ext, code: code, files: files) { r in
                        c.resume(returning: r)
                    }
                }
            }
            guard running[ext] != nil else { return nil }
            if r.ename == "Busy" || r.ename == "NotReady" || r.ename == "KernelRestart" {
                return ExtFail(message: r.error ?? "Python is busy.")
            }
            var d: [String: Any] = ["output": r.text, "result": r.result.map { $0 as Any } ?? NSNull()]
            if let e = r.error { d["error"] = e; d["errorName"] = r.ename; d["line"] = r.line } else { d["error"] = NSNull() }
            return d
        default:
            return await mediaLater(ext, m, a)
        }
    }

    // idle.tests.onDidFinishRun(f(results))
    func watchTests() {
        testsSub = NotificationCenter.default.publisher(for: .testsFinished)
            .receive(on: RunLoop.main)
            .sink { [weak self] n in
                guard let self = self, let t = n.object as? TestStore, t === self.tests else { return }
                guard !(self.subscribers["testsFinished"] ?? []).isEmpty else { return }
                self.emit("testsFinished", t.apiResults())
            }
    }
}
