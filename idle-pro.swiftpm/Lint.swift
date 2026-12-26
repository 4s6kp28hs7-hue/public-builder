import SwiftUI
import UIKit

// MARK: - Linter and formatter for Python, offline.
// While you write, the open Python file is checked a moment after you stop typing (in Pyodide, with
// Python's own parser): syntax errors, names that aren't defined (often a typo), imports never used.
// They show at the end of their line (red = error, yellow = warning) and in PROBLEMS.
// Format Document (⇧⌥F): black when it is installed (pip install black, once, with internet),
// otherwise a basic tidy-up (spaces at the end of lines, tabs, blank lines between functions).

struct LintIssue: Identifiable, Equatable {
    let id = UUID()
    let line: Int
    let col: Int
    let message: String
    let error: Bool
}

@MainActor
final class LintStore: ObservableObject {
    static let shared = LintStore()

    @Published private(set) var issues: [String: [LintIssue]] = [:]      // by file key
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "lint.enabled")
            if !enabled { issues = [:] }
        }
    }
    private var work: [String: DispatchWorkItem] = [:]

    private init() {
        enabled = UserDefaults.standard.object(forKey: "lint.enabled") as? Bool ?? true
    }

    func list(_ key: String) -> [LintIssue] { issues[key] ?? [] }

    // only the files that are in the open folder: the ones of another folder, or deleted, stayed in the count
    private func listed(_ ws: Workspace) -> [LintIssue] {
        let folder = ws.fileKey("")
        return issues.filter { $0.key.hasPrefix(folder) && !$0.value.isEmpty && ws.names.contains(String($0.key.dropFirst(folder.count))) }
            .flatMap(\.value)
    }
    func errorCount(_ ws: Workspace) -> Int { listed(ws).filter(\.error).count }
    func warningCount(_ ws: Workspace) -> Int { listed(ws).filter { !$0.error }.count }

    // a moment after the last change
    func schedule(_ key: String, _ text: String, _ py: PythonRunner, delay: Double = 1.0) {
        guard enabled else { return }
        work[key]?.cancel()
        let w = DispatchWorkItem { [weak self, weak py] in
            guard let self = self, let py = py else { return }
            self.run(key, text, py)
        }
        work[key] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func forget(_ key: String) { issues[key] = nil }

    private func run(_ key: String, _ text: String, _ py: PythonRunner) {
        guard text.utf8.count < 300_000 else { return }
        let b64 = Data(text.utf8).base64EncodedString()
        py.evalPython(LintStore.lintSource + "\n_idle_lint('" + b64 + "')") { [weak self] out in
            guard let self = self, let out = out, !out.hasPrefix("ERR:"),
                  let d = out.data(using: .utf8),
                  let list = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] else { return }
            let found = list.map { o in
                LintIssue(line: o["line"] as? Int ?? 1, col: o["col"] as? Int ?? 1,
                          message: o["msg"] as? String ?? "", error: (o["sev"] as? String) == "error")
            }
            if self.issues[key] != found { self.issues[key] = found }
        }
    }

    // the notes at the end of the lines (under the ones of the extensions and Claude)
    func notes(_ key: String) -> [Int: InlineNote] {
        var out: [Int: InlineNote] = [:]
        for i in list(key) where out[i.line] == nil || i.error {
            out[i.line] = InlineNote(text: "● " + i.message, color: i.error ? 0xF14C4C : 0xCCA700)
        }
        return out
    }

    // Format Document: the new text (or an error to show)
    func format(_ text: String, _ py: PythonRunner, done: @escaping (String?, String) -> Void) {
        let b64 = Data(text.utf8).base64EncodedString()
        py.evalPython(LintStore.formatSource + "\n_idle_format('" + b64 + "')") { out in
            guard let out = out, !out.hasPrefix("ERR:"), let d = out.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
                done(nil, "Python is busy or still loading: try again in a moment.")
                return
            }
            if let t = o["text"] as? String {
                done(t, o["msg"] as? String ?? "")
            } else {
                done(nil, o["msg"] as? String ?? "The file couldn't be formatted.")
            }
        }
    }

    static let lintSource = #"""
def _idle_lint(b64):
    import ast, json, base64, builtins
    src = base64.b64decode(b64).decode("utf-8")
    try:
        tree = ast.parse(src)
    except SyntaxError as e:
        # a block just opened and still empty ("def f(x):" + Enter) is code being written, not an error
        lines = src.split("\n")
        n = e.lineno or 1
        if str(e.msg).startswith("expected an indented block") and all(not l.strip() for l in lines[n - 1:]):
            return "[]"
        return json.dumps([{"line": e.lineno or 1, "col": e.offset or 1, "msg": "SyntaxError: " + str(e.msg), "sev": "error"}])
    defined = set(dir(builtins)) | {"__name__", "__file__", "__doc__", "__builtins__", "__spec__", "__loader__", "__package__", "__annotations__"}
    imported = {}
    loads = []
    star = False
    def args_of(a):
        out = [x.arg for x in a.posonlyargs + a.args + a.kwonlyargs]
        if a.vararg: out.append(a.vararg.arg)
        if a.kwarg: out.append(a.kwarg.arg)
        return out
    for node in ast.walk(tree):
        if isinstance(node, ast.Name):
            if isinstance(node.ctx, ast.Load):
                loads.append((node.id, node.lineno, node.col_offset + 1))
            else:
                defined.add(node.id)
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            defined.add(node.name)
            defined.update(args_of(node.args))
        elif isinstance(node, ast.Lambda):
            defined.update(args_of(node.args))
        elif isinstance(node, ast.ClassDef):
            defined.add(node.name)
        elif isinstance(node, (ast.Import, ast.ImportFrom)):
            for al in node.names:
                if al.name == "*":
                    star = True
                    continue
                n = al.asname or al.name.split(".")[0]
                defined.add(n)
                imported.setdefault(n, node.lineno)
        elif isinstance(node, ast.ExceptHandler) and node.name:
            defined.add(node.name)
        elif isinstance(node, (ast.Global, ast.Nonlocal)):
            defined.update(node.names)
        else:
            n = getattr(node, "name", None)
            if isinstance(n, str) and type(node).__name__ in ("MatchAs", "MatchStar"):
                defined.add(n)
            rest = getattr(node, "rest", None)
            if isinstance(rest, str):
                defined.add(rest)
    out = []
    seen = set()
    if not star:
        for name, line, col in loads:
            if name not in defined and (name, line) not in seen:
                seen.add((name, line))
                out.append({"line": line, "col": col, "msg": "'" + name + "' is not defined", "sev": "error"})
    used = set(n for n, _, _ in loads)
    for n, line in imported.items():
        if n not in used and n != "__future__":
            out.append({"line": line, "col": 1, "msg": "'" + n + "' imported but unused", "sev": "warning"})
    out.sort(key=lambda d: (d["line"], d["col"]))
    return json.dumps(out[:60])
"""#

    static let formatSource = #"""
def _idle_format(b64):
    import json, base64
    src = base64.b64decode(b64).decode("utf-8")
    try:
        compile(src, "<file>", "exec")
    except SyntaxError as e:
        return json.dumps({"msg": "Fix the syntax error first (line " + str(e.lineno) + ")."})
    try:
        import black
        return json.dumps({"text": black.format_str(src, mode=black.Mode()), "msg": "Formatted with black."})
    except ImportError:
        pass
    except Exception as e:
        return json.dumps({"msg": "black: " + str(e)})
    lines = [l.replace("\t", "    ").rstrip() for l in src.split("\n")]
    out = []
    for l in lines:
        top = l.startswith(("def ", "class ", "async def ", "@"))
        if top and out and not (out[-1].startswith("@")):
            while out and out[-1] == "":
                out.pop()
            if out:
                out.extend(["", ""])
        elif l == "" and len(out) >= 2 and out[-1] == "" and out[-2] == "":
            continue
        out.append(l)
    while out and out[-1] == "":
        out.pop()
    return json.dumps({"text": "\n".join(out) + "\n", "msg": "Tidied up (for full formatting: pip install black in the terminal, once)."})
"""#
}
