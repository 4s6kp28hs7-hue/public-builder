import SwiftUI
import UIKit

// MARK: - What Claude can do in Idle: read and change the files of the folder, run code, look at
// the editor and the terminal. Used by the Chat (API key) and by the Claude app connector (MCP bridge).

typealias JSResult = (String, Bool)

struct AgentResult {
    var text: String
    var isError = false
    var detail = ""                  // a few words for the activity row ("12 lines", "+3 −1")
    var undo: ChatUndo?
    var images: [String] = []        // PNG in base64 (the figures of run_python)
}

@MainActor
final class AgentTools {
    weak var ws: Workspace?
    weak var py: PythonRunner?
    weak var editor: EditorController?
    // runs a file like the Run button and gives back what it printed (set by the window)
    var runFile: ((String, @escaping (String) -> Void) -> Void)?
    // opens a file (at a line) in the editor
    var openFile: ((String, Int?) -> Void)?
    // opens a page in the integrated browser
    var openBrowser: ((URL) -> Void)?
    // full access (set by the window): the commands of the Command Palette, the menu commands,
    // a line typed in the terminal, and a description of what the window shows
    var commands: (() -> [PaletteItem])?
    var performCommand: ((AppCommand) -> Void)?
    var terminalCommand: ((String) -> Void)?
    var windowState: (() -> String)?
    // the tools that act on the window (layout, Git, Live Preview, Visualizer, PDF, Live Share, Remote)
    var windowTool: ((String, [String: Any]) async -> AgentResult?)?

    static let writeTools: Set<String> = ["write_file", "edit_file", "delete_file", "run_file", "run_python", "browser_run_js", "browser_devtools"]

    // "./src/a.py", "/a.py" → "src/a.py", "a.py"
    // The first path of a tool call that would leave the open folder (nil: all inside).
    // Keys that hold paths or names of files; ids of controls ("file:a/b.py") are checked too
    static let pathKeys = ["path", "new_path", "folder", "paths", "new_name", "name", "from", "to", "source", "target", "pdf"]
    static func pathOutsideFolder(_ input: [String: Any]) -> String? {
        for k in pathKeys {
            var values: [String] = []
            if let v = input[k] as? String { values = [v] }
            else if let a = input[k] as? [String] { values = a }
            for v in values {
                // a list like "a.py, b.py" (git paths) and ids like "file:x" or "explorer.file:x"
                for part in v.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
                    var t = part.trimmingCharacters(in: .whitespaces)
                    if let c = t.lastIndex(of: ":"), !t.hasPrefix("http") { t = String(t[t.index(after: c)...]) }
                    let comps = t.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
                    if comps.contains("..") || t.contains("\0") || t.hasPrefix("~") { return String(part) }
                }
            }
        }
        return nil
    }

    static func cleanPath(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasPrefix("./") { t.removeFirst(2) }
        while t.hasPrefix("/") { t.removeFirst() }
        return t
    }

    static func title(_ name: String, _ input: [String: Any]) -> String {
        let p = input["path"] as? String ?? ""
        switch name {
        case "list_files": return "Listed the files"
        case "read_file": return p.isEmpty ? "Reading…" : "Read \(p)"
        case "get_open_file": return "Looked at the open file"
        case "get_problems": return "Checked the problems"
        case "get_terminal": return "Read the terminal"
        case "open_file": return p.isEmpty ? "Opening…" : "Opened \(p)"
        case "write_file": return p.isEmpty ? "Writing…" : "Wrote \(p)"
        case "edit_file": return p.isEmpty ? "Editing…" : "Edited \(p)"
        case "delete_file": return p.isEmpty ? "Deleting…" : "Deleted \(p)"
        case "run_file": return p.isEmpty ? "Running…" : "Ran \(p)"
        case "run_python": return "Ran Python"
        case "browser_open": return "Opened " + (input["url"] as? String ?? "a page") + " in the browser"
        case "browser_read": return "Read the browser page"
        case "browser_screenshot": return "Took a screenshot of the browser"
        case "browser_run_js": return "Ran JavaScript in the browser page"
        case "browser_devtools": return "Used the DevTools on the browser page"
        default: return moreTitle(name, input) ?? restTitle(name, input) ?? uiTitle(name, input) ?? skillTitle(name, input) ?? MCPStore.shared.title(name) ?? name
        }
    }

    // The tools for the Messages API of the Chat ("input_schema")
    static func apiTools(access: AgentAccess) -> [[String: Any]] {
        allSpecs.filter { access.allows($0.name) }.map {
            ["name": $0.name, "description": $0.description, "input_schema": $0.schema]
        }
    }

    // The tools for the Claude app (MCP "inputSchema", with hints for the app's permission prompts)
    static func mcpTools() -> [[String: Any]] {
        allSpecs.map { s in
            let level = AgentAccess.level(of: s.name)
            let ann: [String: Any] = ["readOnlyHint": level == .read,
                                      "destructiveHint": s.name == "delete_file",
                                      "openWorldHint": s.name.hasPrefix("browser_")]
            return ["name": s.name, "description": s.description, "inputSchema": s.schema, "annotations": ann]
        }
    }

    static var allSpecs: [Spec] { specs + moreSpecs + restSpecs + uiSpecs + skillSpecs }

    // the kind of a picture in base64 (screenshots of the app are JPEG, figures PNG)
    static func mime(_ b64: String) -> String {
        if b64.hasPrefix("/9j/") { return "image/jpeg" }
        if b64.hasPrefix("UklGR") { return "image/webp" }
        return b64.hasPrefix("R0lGOD") ? "image/gif" : "image/png"
    }
    // one of the kinds the AIs can look at (the pictures of the MCP servers can be anything)
    static func isPicture(_ b64: String) -> Bool { ["/9j/", "UklGR", "R0lGOD", "iVBORw0KGgo"].contains { b64.hasPrefix($0) } }

    struct Spec {
        let name: String
        let description: String
        let schema: [String: Any]
    }

    private static func obj(_ props: [String: [String: String]], _ req: [String]) -> [String: Any] {
        ["type": "object", "properties": props, "required": req]
    }

    static let specs: [Spec] = [
        Spec(name: "list_files", description: "List every file of the folder open in Idle Pro (also PDFs, images and other files that aren't text, marked with their type and size).", schema: obj([:], [])),
        Spec(name: "read_file", description: "Read a text file of the folder.",
             schema: obj(["path": ["type": "string", "description": "Path in the folder, like main.py or src/app.py"]], ["path"])),
        Spec(name: "get_open_file", description: "The file open in the editor: its path, its text, the cursor line and the selected text.",
             schema: obj([:], [])),
        Spec(name: "get_problems", description: "The last error of a run: file, line and message.", schema: obj([:], [])),
        Spec(name: "get_terminal", description: "The last lines printed in the terminal.",
             schema: obj(["lines": ["type": "integer", "description": "How many lines (default 80)"]], [])),
        Spec(name: "open_file", description: "Show a file in the editor of Idle Pro, optionally at a line.",
             schema: obj(["path": ["type": "string"], "line": ["type": "integer"]], ["path"])),
        Spec(name: "write_file", description: "Create a file or replace all its text.",
             schema: obj(["path": ["type": "string"], "content": ["type": "string", "description": "The whole new text"]], ["path", "content"])),
        Spec(name: "edit_file", description: "Replace one exact piece of text of a file (it must appear exactly once). Prefer this for small changes.",
             schema: obj(["path": ["type": "string"], "old_text": ["type": "string"], "new_text": ["type": "string"]],
                         ["path", "old_text", "new_text"])),
        Spec(name: "delete_file", description: "Delete a file of the folder.", schema: obj(["path": ["type": "string"]], ["path"])),
        Spec(name: "run_file", description: "Run a .py, .js, .ts, .sql, .c, .cpp, .java, .cs, .go, .php, .pl, .R, .zig, .lua or .rb file of the folder like the Run button, and get what it printed (for C/C++: clang's errors and warnings first, then the program; the first time the compiler is downloaded, about 100 MB; for TypeScript: tsc's type errors first — with errors it doesn't run — then the program). Programs that wait for input() / cin are stopped after 60 seconds.",
             schema: obj(["path": ["type": "string"]], ["path"])),
        Spec(name: "run_python", description: "Run a piece of Python in a scratch kernel (variables are kept between calls). Returns the output, the value of the last line, and any matplotlib figures as images.",
             schema: obj(["code": ["type": "string"]], ["code"])),
        Spec(name: "browser_open", description: "Open a web page in the integrated browser of Idle Pro (an http(s) address, or a file of the folder like index.html) and wait for it to load.",
             schema: obj(["url": ["type": "string", "description": "https://… or a path of the folder, like site/index.html"]], ["url"])),
        Spec(name: "browser_read", description: "The page open in the integrated browser: title, address, console errors and the text of the page.",
             schema: obj([:], [])),
        Spec(name: "browser_screenshot", description: "A screenshot of the page open in the integrated browser.", schema: obj([:], [])),
        Spec(name: "browser_run_js", description: "Run JavaScript in the page open in the integrated browser (click buttons, fill forms, read the DOM) and get its result.",
             schema: obj(["code": ["type": "string", "description": "JavaScript; the value of the last expression is returned"]], ["code"])),
        Spec(name: "browser_devtools", description: "Send a Chrome DevTools Protocol command to the page open in the integrated browser (like the Inspect panel does), e.g. DOM.getDocument {depth: 3}, DOM.querySelector {nodeId, selector}, CSS.getComputedStyleForNode {nodeId}, CSS.getMatchedStylesForNode, DOM.setAttributeValue, DOM.getOuterHTML, Runtime.evaluate {expression}, Page.getResourceTree, Storage/DOMStorage commands. Returns the raw JSON answer. Idle.frontendErrors (not CDP) lists the JavaScript errors of the DevTools panel, if a panel stays empty. Idle.frontendEval {code} (not CDP) runs JavaScript in the DevTools panel itself (body of an async function, use return), to find out why something in the panel doesn't work. The user sees the page live; open Inspect (inspect.toggle) if they should see the DevTools too.",
             schema: obj(["method": ["type": "string", "description": "CDP method, e.g. DOM.getDocument"],
                          "params": ["type": "object", "description": "parameters of the method (optional)"]], ["method"])),
    ]

    // MARK: Running a tool

    // Every tool goes through here: the status bar and the editor show what Claude is doing
    // A true/false or a number that arrives as text ("true", "12": a chat that knows an older list of the tools sends
    // the parameters it doesn't know like that) becomes what the tool expects; otherwise it was ignored
    static func typed(_ name: String, _ input: [String: Any]) -> [String: Any] {
        guard let spec = allSpecs.first(where: { $0.name == name }),
              let props = spec.schema["properties"] as? [String: Any] else { return input }
        var out = input
        for (k, v) in input {
            guard let t = (v as? String)?.trimmingCharacters(in: .whitespaces),
                  let kind = (props[k] as? [String: Any])?["type"] as? String else { continue }
            switch kind {
            case "boolean":
                if t.lowercased() == "true" { out[k] = true } else if t.lowercased() == "false" { out[k] = false }
            case "integer":
                if let i = Int(t) { out[k] = i }
            case "number":
                if let d = Double(t) { out[k] = d }
            default: break
            }
        }
        return out
    }

    func call(_ name: String, _ sent: [String: Any], access: AgentAccess) async -> AgentResult {
        let input = AgentTools.typed(name, sent)
        if !access.allows(name) {
            let need = AgentAccess.level(of: name)
            return AgentResult(text: "Not allowed: \(name) needs \"\(need.title)\" access, and Idle Pro is set to \"\(access.title)\" (the user can change it in Idle Pro, in the AI panel).",
                               isError: true)
        }
        // only the folder open in Idle Pro: a path that climbs out of it ("../x", "a/../../x") is refused
        // (found in the final exam of the computer use: write_file "../fuori.py" wrote next to the folder)
        if let bad = AgentTools.pathOutsideFolder(input) {
            return AgentResult(text: "Not allowed: \"\(bad)\" is outside the folder open in Idle Pro. "
                               + "Use paths inside the folder, like main.py or src/app.py.", isError: true)
        }
        let activity = ClaudeActivity.shared
        // the user pressed Stop: nothing runs until Resume (or 20 s without calls)
        if activity.halted {
            activity.refused()
            return AgentResult(text: AgentTools.stoppedText, isError: true)
        }
        // something that can't be undone easily: Idle Pro asks the user first
        if let what = AgentTools.confirmation(name, input) {
            let ok = await AgentConfirm.ask(AIAgent.current.name + " wants to " + what, AgentTools.goesToTrash(name, input) ? AgentTools.trashText : "Idle Pro asks before anything that can't be undone easily.")
            if !ok {
                return AgentResult(text: "The user said no in Idle Pro: " + AIAgent.current.name + " may not " + what + ". Don't try again unless the user asks.",
                                   isError: true)
            }
        }
        var doing = ClaudeActivity.describe(name, AgentTools.cleanPath(input["path"] as? String ?? ""))
        if name == "tap_element", let e = input["element"] as? String { doing = "Tapping " + e }
        activity.begin(doing)
        // the pointer shows where it works (Settings › AI, "Full"): the action itself doesn't change
        await AgentShow.before(name, input, ws, editor)
        if activity.halted { await AgentStage.finish(); return AgentResult(text: AgentTools.stoppedText, isError: true) }
        // an extension written while this tool runs is stamped with the AI at work
        ExtMakers.working = AIAgent.current
        let r = await perform(name, input)
        ExtMakers.working = nil
        if !r.isError { AgentShow.after(name, input, ws, editor) } else { await AgentStage.finish() }
        activity.end()
        return r
    }

    // A file changed by Claude: its lines are marked, and with Follow on the editor shows them
    func showChange(_ path: String, before: String?, after: String) {
        let r = ClaudeActivity.changedLines(before ?? "", after)
        ClaudeActivity.shared.changed(path, r)
        if ClaudeActivity.shared.follow { openFile?(path, r?.lowerBound) }
    }

    // The same function asked by the user with a shortcut (ShortcutActions.swift): no AI is working, so no level of access,
    // no pointer and no orange lines; the paths stay inside the folder
    func forShortcut(_ name: String, _ input: [String: Any]) async -> AgentResult {
        if let bad = AgentTools.pathOutsideFolder(input) {
            return AgentResult(text: "\"\(bad)\" is outside the folder open in Idle Pro.", isError: true)
        }
        return await perform(name, input)
    }

    private func perform(_ name: String, _ input: [String: Any]) async -> AgentResult {
        guard let ws = ws else { return AgentResult(text: "No folder is open in Idle Pro.", isError: true) }
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        if !path.isEmpty { await ws.bringHere(path) }
        switch name {
        case "list_files":
            // every file, like the Explorer: text files as they are, the others (PDFs, images, archives…)
            // with their type and size, since read_file can't read them as text
            let docs = Set(ws.documents)
            let all = (ws.names + ws.documents).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            let list = all.map { p -> String in
                guard docs.contains(p) else { return p }
                var size = ""
                if let v = try? ws.absoluteURL(p).resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey]),
                   let n = v.totalFileSize ?? v.fileSize {
                    size = ", " + ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
                }
                return p + "  (" + FileTypes.displayName(p) + size + ", not text)"
            }
            return AgentResult(text: list.isEmpty ? "(the folder is empty)" : list.joined(separator: "\n"),
                               detail: "\(list.count) files")

        case "read_file":
            if ws.documents.contains(path) {
                return AgentResult(text: "\(path) isn't a text file (\(FileTypes.displayName(path))). Python sees it in the folder (open(path, \"rb\"), up to 50 MB); open_file shows it in a tab; extensions read it with idle.workspace.readBinary.", isError: true)
            }
            guard ws.names.contains(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            let t = ws.readText(path)
            return AgentResult(text: t.count > 120_000 ? String(t.prefix(120_000)) + "\n… (cut)" : t,
                               detail: "\(t.components(separatedBy: "\n").count) lines")

        case "get_open_file":
            guard let n = ws.activeName else { return AgentResult(text: "No file is open in the editor.") }
            var out = "path: \(n)\n"
            if let ed = editor { out += "cursor line: \(ed.cursor.line)\n" }
            if let tv = editor?.textView, let r = tv.selectedTextRange, !r.isEmpty, let sel = tv.text(in: r) {
                out += "selection:\n\(sel.prefix(8000))\n"
            }
            out += "text:\n" + String(ws.content(of: n).prefix(120_000))
            return AgentResult(text: out, detail: Workspace.displayName(n))

        case "get_problems":
            var out: [String] = []
            if let py = py, let e = py.errorMessage { out.append("Last run: file \(py.errorFile ?? "?"), line \(py.errorLine ?? 0): \(e)") }
            for n in ws.names {
                for i in LintStore.shared.list(ws.fileKey(n)) {
                    out.append((i.error ? "Error" : "Warning") + " (linter): \(n), line \(i.line): " + i.message)
                }
            }
            return AgentResult(text: out.isEmpty ? "No problems: the last run had no errors and the linter found nothing." : out.joined(separator: "\n"))

        case "get_terminal":
            let n = max(1, min(400, (input["lines"] as? Int) ?? 80))
            var file = "main.py"
            let lines: [String] = (py?.term.lines ?? []).filter { !$0.output }.suffix(n).map { l in
                if l.kind == .cmd { file = Traceback.fileOfCommand(l.text) }
                return l.kind == .err ? Traceback.plain(l.text, file: l.file ?? file) : l.text
            }
            return AgentResult(text: lines.isEmpty ? "(the terminal is empty)" : lines.joined(separator: "\n"),
                               detail: "\(lines.count) lines")

        case "open_file":
            if ws.documents.contains(path) {
                // a PDF, an image, a video…: its own tab with the viewer
                openFile?(path, nil)
                return AgentResult(text: "Opened \(path) (\(FileTypes.displayName(path))) in its tab.")
            }
            guard ws.names.contains(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            openFile?(path, input["line"] as? Int)
            return AgentResult(text: "Opened \(path).")

        case "write_file":
            guard !path.isEmpty, Workspace.isText(path) else {
                return AgentResult(text: "Only text files can be written (.py, .txt, .md, .json…).", isError: true)
            }
            let before: String? = ws.names.contains(path) ? ws.readText(path) : nil
            let content = input["content"] as? String ?? ""
            ws.agentWrite(path, content)
            showChange(path, before: before, after: ws.readText(path))
            let lines = content.components(separatedBy: "\n").count
            return AgentResult(text: "Saved \(path).", detail: before == nil ? "new file, \(lines) lines" : "\(lines) lines",
                               undo: ChatUndo(path: path, before: before))

        case "edit_file":
            guard ws.names.contains(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            let old = input["old_text"] as? String ?? ""
            let new = input["new_text"] as? String ?? ""
            let text = ws.readText(path)
            let n = old.isEmpty ? 0 : text.components(separatedBy: old).count - 1
            guard n == 1 else {
                return AgentResult(text: n == 0 ? "old_text was not found in \(path)."
                                                : "old_text appears \(n) times in \(path): make it longer so it's unique.",
                                   isError: true)
            }
            let edited = text.replacingOccurrences(of: old, with: new)
            ws.agentWrite(path, edited)
            showChange(path, before: text, after: ws.readText(path))
            return AgentResult(text: "Edited \(path).",
                               detail: "+\(new.components(separatedBy: "\n").count) −\(old.components(separatedBy: "\n").count)",
                               undo: ChatUndo(path: path, before: text))

        case "delete_file":
            if ws.documents.contains(path) {         // an image, a PDF…: nothing to show in the chat's Undo
                return ws.trashItem(path) ? AgentResult(text: "Deleted \(path)." + AgentTools.undoHint) : AgentResult(text: AgentTools.notTrashed(path), isError: true)
            }
            guard ws.names.contains(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            let before = ws.readText(path)
            guard ws.trashItem(path) else { return AgentResult(text: AgentTools.notTrashed(path), isError: true) }
            return AgentResult(text: "Deleted \(path)." + AgentTools.undoHint, undo: ChatUndo(path: path, before: before))

        case "run_file":
            guard let run = runFile else { return AgentResult(text: "Running isn't available.", isError: true) }
            let out: String = await withCheckedContinuation { c in run(path) { c.resume(returning: $0) } }
            let cut = out.count > 12_000 ? "… " + String(out.suffix(12_000)) : out
            let failed = out.contains("Traceback") || out.contains("Error:") || out.contains(": error: ") || out.contains("Runtime error:")
            return AgentResult(text: cut.isEmpty ? "(no output)" : cut, detail: failed ? "with errors" : "")

        case "run_python":
            guard let py = py else { return AgentResult(text: "Python isn't available.", isError: true) }
            let code = input["code"] as? String ?? ""
            let r: NotebookCellResult = await withCheckedContinuation { c in
                ws.loadTextFiles(forFile: nil) { files in
                    py.runCell(id: "claude-" + UUID().uuidString, notebook: "__claude__", code: code, files: files) {
                        c.resume(returning: $0)
                    }
                }
            }
            var out = r.text
            if let v = r.result { out += (out.isEmpty ? "" : "\n") + v }
            if let e = r.error { out += (out.isEmpty ? "" : "\n") + e }
            if !r.images.isEmpty { out += "\n(\(r.images.count) figure\(r.images.count == 1 ? "" : "s") drawn)" }
            return AgentResult(text: out.isEmpty ? "(no output)" : String(out.prefix(12_000)),
                               isError: r.ename == "Busy" || r.ename == "NotReady",
                               detail: r.error != nil ? r.ename : "", images: r.images)

        case "browser_open":
            let raw = (input["url"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let b = BrowserStore.shared
            let u: URL?
            if ws.names.contains(AgentTools.cleanPath(raw)) {
                LivePreview.shared.ws = LivePreview.shared.ws ?? ws
                u = PreviewScheme.url(for: AgentTools.cleanPath(raw))
            } else {
                u = b.resolve(raw)
            }
            guard let url = u, let opener = openBrowser else { return AgentResult(text: "Can't open \(raw).", isError: true) }
            opener(url)
            // waits for the page (up to 15 seconds)
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let p = b.active, !p.loading, p.progress >= 1 { break }
            }
            let page = b.active
            let shown = page?.url ?? url.absoluteString
            let title = page?.title ?? ""
            return AgentResult(text: "Opened " + shown + " — title: " + title, detail: title)

        case "browser_read":
            let t: String = await withCheckedContinuation { c in BrowserStore.shared.readActive { c.resume(returning: $0) } }
            return AgentResult(text: t, detail: BrowserStore.shared.active?.displayTitle ?? "")

        case "browser_screenshot":
            let img: String? = await withCheckedContinuation { c in BrowserStore.shared.screenshot { c.resume(returning: $0) } }
            guard let i = img else { return AgentResult(text: "No page is open in the integrated browser.", isError: true) }
            let pageURL = BrowserStore.shared.active?.url ?? "the page"
            return AgentResult(text: "Screenshot of " + pageURL + ".", images: [i])

        case "browser_devtools":
            guard let p = BrowserStore.shared.active, !p.url.isEmpty else {
                return AgentResult(text: "No page is open in the integrated browser.", isError: true)
            }
            let method = input["method"] as? String ?? ""
            guard !method.isEmpty else { return AgentResult(text: "Missing method.", isError: true) }
            let answer = await DevTools.shared.command(p, method: method, params: input["params"] as? [String: Any] ?? [:])
            return AgentResult(text: String(answer.prefix(30_000)), isError: answer.contains("\"error\""),
                               detail: method)

        case "browser_run_js":
            guard let p = BrowserStore.shared.active, !p.url.isEmpty else {
                return AgentResult(text: "No page is open in the integrated browser.", isError: true)
            }
            let code = input["code"] as? String ?? ""
            let out: JSResult = await withCheckedContinuation { c in
                p.webView.evaluateJavaScript(code) { r, e in
                    if let e = e {
                        let m = (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription
                        c.resume(returning: (m, true))
                    } else {
                        c.resume(returning: (r.map { "\($0)" } ?? "undefined", false))
                    }
                }
            }
            return AgentResult(text: String(out.0.prefix(20_000)), isError: out.1)

        default:
            if let r = await performUI(name, input) { return r }
            if let r = await performSkills(name, input) { return r }
            if let r = await performMore(name, input, ws: ws) { return r }
            return AgentResult(text: "Unknown tool \(name).", isError: true)
        }
    }

    // puts a file back as it was before Claude changed it
    // false: the same lines were changed again after it (by the user or an AI): nothing is touched
    func undo(_ u: ChatUndo) -> Bool {
        guard let ws = ws else { return false }
        let now: String? = ws.names.contains(u.path) ? ws.readText(u.path) : nil
        guard let before = u.before else {
            // a file it created: deleted only if nobody wrote in it since
            guard let n = now else { return true }
            guard n == u.after else { return false }
            ws.delete(u.path)
            return true
        }
        guard let after = u.after, let n = now else {
            // a file it deleted comes back, unless there is a new one with that name; one deleted later stays deleted
            guard u.after == nil, now == nil else { return false }
            ws.agentWrite(u.path, before)
            return true
        }
        guard let text = TextUndo.text(before: before, after: after, now: n) else { return false }
        ws.agentWrite(u.path, text)
        return true
    }

    // the change was just made: how it left the file
    func noted(_ u: ChatUndo?) -> ChatUndo? {
        guard var v = u, let ws = ws else { return u }
        v.after = ws.names.contains(v.path) ? ws.readText(v.path) : nil
        return v
    }
}

// MARK: - The orange mark of Claude (a hand-drawn burst, in the color of Claude)

struct ClaudeMark: View {
    var size: CGFloat = 16
    static let orange = Color(hex: 0xD87857)

    // the logo of Claude (Assets: ClaudeLogo)
    var body: some View {
        Image("ClaudeLogo")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
    }
}

