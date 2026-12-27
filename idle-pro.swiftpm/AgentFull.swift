import SwiftUI
import UIKit

// MARK: - How much Claude can do in Idle Pro (the Chat in Agent mode and the Claude app connector).
// Read only: look at everything. Files and code: change files and notebooks, run code.
// Full access: also every command of the Command Palette, the settings, the terminal and the debugger.

enum AgentAccess: String, CaseIterable, Identifiable {
    case read, normal, full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .read: return "Read only"
        case .normal: return "Files and code"
        case .full: return "Full access"
        }
    }

    var detail: String {
        switch self {
        case .read: return "The AI looks at your files, the editor, the terminal and the app, and changes nothing"
        case .normal: return "Also changes files and notebooks and runs code (every change can be undone)"
        case .full: return "Also uses the whole app like you (taps, types), runs any command, changes settings and uses the debugger"
        }
    }

    // the level the user chose (Claude › access); the first time it comes from the old switch
    static var current: AgentAccess {
        get {
            let d = UserDefaults.standard
            if let s = d.string(forKey: "agent.access"), let a = AgentAccess(rawValue: s) { return a }
            if let w = d.object(forKey: "bridge.allowWrite") as? Bool, !w { return .read }
            return .full
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "agent.access") }
    }

    private var rank: Int {
        switch self {
        case .read: return 0
        case .normal: return 1
        case .full: return 2
        }
    }

    static let normalTools: Set<String> = ["write_file", "edit_file", "delete_file", "run_file", "run_python", "browser_run_js", "browser_devtools",
                                           "rename_file", "create_folder", "notebook_edit", "notebook_run",
                                           "folder", "editor", "live_preview", "pet", "visualize", "local_history", "pdf", "scroll", "tests", "save_skill"]
    static let fullTools: Set<String> = ["tap_element", "tap_point", "type_text", "press_key", "long_press", "drag", "press_shortcut",
                                         "run_command", "update_settings", "terminal_run", "debug",
                                         "theme", "keybindings", "browser_manage", "focus", "profiles", "notifications",
                                         "extensions", "git", "python_env", "live_share", "remote", "terminals"]

    // the level a tool needs
    static func level(of tool: String) -> AgentAccess {
        if fullTools.contains(tool) { return .full }
        if normalTools.contains(tool) { return .normal }
        return .read
    }

    func allows(_ tool: String) -> Bool { rank >= AgentAccess.level(of: tool).rank }
}

// MARK: - The tools of full access

extension AgentTools {
    static func schema(_ props: [String: [String: Any]], _ req: [String]) -> [String: Any] {
        var d: [String: Any] = [:]
        d["type"] = "object"
        d["properties"] = props
        d["required"] = req
        return d
    }
    static func bool(_ d: String) -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "boolean"
        p["description"] = d
        return p
    }
    static func choice(_ values: [String], _ d: String = "") -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "string"
        p["enum"] = values
        if !d.isEmpty { p["description"] = d }
        return p
    }
    static func ints(_ d: String) -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "array"
        p["items"] = ["type": "integer"]
        p["description"] = d
        return p
    }
    static func object(_ d: String) -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "object"
        p["description"] = d
        return p
    }
    static func str(_ d: String = "") -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "string"
        if !d.isEmpty { p["description"] = d }
        return p
    }
    static func int(_ d: String = "") -> [String: Any] {
        var p: [String: Any] = [:]
        p["type"] = "integer"
        if !d.isEmpty { p["description"] = d }
        return p
    }

    static let moreSpecs: [Spec] = [
        Spec(name: "get_state",
             description: "The version and build of Idle Pro in use, and what it shows now: the folder, the open tabs and the active one, the cursor, the side bar and the panel, the theme, the Python version, Git, the debugger, the browser tabs, the Focus. Start here to see where the user is.",
             schema: schema([:], [])),
        Spec(name: "app_screenshot",
             description: "A screenshot of the whole Idle Pro window, to see the interface exactly as the user sees it. marks true: an orange number on every control Claude can use (tap_element takes the number); tap_point and scroll use the pixels of the last screenshot.",
             schema: schema(["marks": bool("Number the controls (computer use)")], [])),
        Spec(name: "search_files",
             description: "Search text in every file of the folder (like the Search view). Returns path:line: text for each match.",
             schema: schema(["query": str("The text to find"),
                             "regex": bool("true = the query is a regular expression"),
                             "folder": str("Only in this folder of the project (optional)")], ["query"])),
        Spec(name: "rename_file",
             description: "Rename or move a file of the folder (new_path can be in another folder).",
             schema: schema(["path": str(), "new_path": str()], ["path", "new_path"])),
        Spec(name: "create_folder",
             description: "Create a folder in the project, like src or data/raw.",
             schema: schema(["path": str()], ["path"])),
        Spec(name: "notebook_read",
             description: "Read a Jupyter notebook (.ipynb) as cells: index, kind, source and outputs.",
             schema: schema(["path": str()], ["path"])),
        Spec(name: "notebook_edit",
             description: "Change a cell of a notebook: action replace (new source of cell index), insert (a new cell at index, or at the end), delete (cell index).",
             schema: schema(["path": str(),
                             "action": choice(["replace", "insert", "delete"]),
                             "index": int("The cell, from 0"),
                             "source": str("The text of the cell"),
                             "cell_type": choice(["code", "markdown"])], ["path", "action"])),
        Spec(name: "notebook_run",
             description: "Run a notebook in Idle Pro (it opens in the editor): action run (one cell: index, or all), run_above / run_below (index), clear_outputs, restart_kernel. Returns the outputs; the user sees them under the cells.",
             schema: schema(["path": str(), "index": int("The cell, from 0 (omit to run all)"),
                             "action": choice(["run", "run_above", "run_below", "clear_outputs", "restart_kernel"])], ["path"])),
        Spec(name: "get_output",
             description: "The last lines of the OUTPUT panel (messages of Python and of Idle itself, like loading errors).",
             schema: schema(["lines": int("How many lines (default 60)")], [])),
        Spec(name: "list_commands",
             description: "The commands of the Command Palette (⇧⌘P) with their shortcuts. Run one with run_command.",
             schema: schema(["filter": str("Only the commands containing these words (optional)")], [])),
        Spec(name: "run_command",
             description: "Run a command of the Command Palette by its title, like the user would: open views and panels, split the editor, change theme, zoom, Git commit and sync, Focus, extensions, browser… Use list_commands to see them.",
             schema: schema(["command": str("The title of the command, like \"View: Toggle Terminal\"")], ["command"])),
        Spec(name: "get_settings",
             description: "The settings of Idle Pro, as the user's settings.json.",
             schema: schema([:], [])),
        Spec(name: "update_settings",
             description: "Change settings: give only the keys to change, with the names of settings.json (see get_settings), like {\"editor.fontSize\": 16}.",
             schema: schema(["settings": object("The keys to change and their new values")], ["settings"])),
        Spec(name: "terminal_run",
             description: "Type a line in the terminal of Idle Pro and press Return, like the user: python3 file.py, pip install x, ls, cd, clear, or a line for python3 interactive mode. Paths start from the folder where the terminal is (the open folder, until cd). Returns what it printed.",
             schema: schema(["command": str()], ["command"])),
        Spec(name: "debug",
             description: "Use the debugger of Idle Pro (Python, JavaScript, TypeScript, C, C++, Java, C#, Go, PHP, Perl, R, Zig, Lua, Ruby). action start (path, breakpoints: line numbers) runs the file and stops at the first breakpoint; continue, step_over, step_into, step_out, step_back, reverse_continue move; stop ends it; state tells the line, the variables and the call stack; eval (expression) evaluates an expression of the language while paused; console reads the Debug Console.",
             schema: schema(["action": choice(["start", "continue", "step_over", "step_into", "step_out", "step_back", "reverse_continue", "stop", "state", "eval", "console"]),
                             "path": str("The file to debug (start)"), "expression": str("Python to evaluate (eval)"),
                             "breakpoints": ints("Lines where to stop (start)")],
                            ["action"])),
    ]

    static func moreTitle(_ name: String, _ input: [String: Any]) -> String? {
        let p = input["path"] as? String ?? ""
        switch name {
        case "get_state": return "Looked at Idle Pro"
        case "app_screenshot": return "Took a screenshot of Idle Pro"
        case "search_files": return "Searched \"" + (input["query"] as? String ?? "") + "\""
        case "rename_file": return "Renamed \(p) to " + (input["new_path"] as? String ?? "")
        case "create_folder": return "Created the folder \(p)"
        case "notebook_read": return "Read the notebook \(p)"
        case "notebook_edit": return "Changed a cell of \(p)"
        case "notebook_run": return "Ran the notebook \(p)"
        case "get_output": return "Read OUTPUT"
        case "list_commands": return "Looked at the commands"
        case "run_command": return "Ran " + (input["command"] as? String ?? "a command")
        case "get_settings": return "Read the settings"
        case "update_settings": return "Changed the settings"
        case "terminal_run": return "Typed in the terminal: " + (input["command"] as? String ?? "")
        case "debug": return "Debugger: " + (input["action"] as? String ?? "")
        default: return nil
        }
    }

    // MARK: Running them

    func performMore(_ name: String, _ input: [String: Any], ws: Workspace) async -> AgentResult? {
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        switch name {
        case "get_state":
            return AgentResult(text: windowState?() ?? "\(AppInfo.forAI) is open on the folder \(ws.folderTitle).")

        case "app_screenshot":
            return await AgentUI.shared.screenshot(marks: input["marks"] as? Bool ?? false)

        case "search_files":
            return searchFiles(input, ws: ws)

        case "rename_file":
            let to = AgentTools.cleanPath(input["new_path"] as? String ?? "")
            guard ws.isListed(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            guard !to.isEmpty, !ws.isListed(to) else { return AgentResult(text: "\(to) already exists or is empty.", isError: true) }
            let folder = Workspace.parent(to)
            if folder != Workspace.parent(path) {
                // a new folder is made on the way (it said only that it couldn't)
                var made = ""
                for part in folder.split(separator: "/").map(String.init) {
                    let next = Workspace.join(made, part)
                    if !ws.folders.contains(next) { ws.newFolder(named: part, in: made) }
                    made = next
                }
                ws.move(path, to: folder)
            }
            let moved = Workspace.join(folder, Workspace.displayName(path))
            if Workspace.displayName(to) != Workspace.displayName(path) { ws.rename(moved, to: Workspace.displayName(to)) }
            let ok = ws.isListed(to)
            return AgentResult(text: ok ? "Renamed \(path) to \(to)." : "Couldn't rename \(path) to \(to).", isError: !ok)

        case "create_folder":
            guard !path.isEmpty else { return AgentResult(text: "Give the path of the folder.", isError: true) }
            ws.newFolder(named: Workspace.displayName(path), in: Workspace.parent(path))
            return AgentResult(text: "Created the folder \(path).")

        case "notebook_read":
            guard ws.names.contains(path) else { return AgentResult(text: "There is no file \(path).", isError: true) }
            if !NotebookFile.readable(ws.readText(path)) { return AgentResult(text: AgentTools.brokenNotebook(path), isError: true) }
            let cells = NotebookModel.opened(path)?.cells ?? NotebookFile.parse(ws.readText(path)).cells
            return AgentResult(text: AgentTools.describe(cells), detail: "\(cells.count) cells")

        case "notebook_edit":
            return notebookEdit(input, path: path, ws: ws)

        case "notebook_run":
            return await notebookRun(input, path: path, ws: ws)

        case "get_output":
            let n = max(1, min(400, (input["lines"] as? Int) ?? 60))
            let lines = (py?.term.lines ?? []).filter { $0.output }.suffix(n).map(\.text)
            return AgentResult(text: lines.isEmpty ? "(OUTPUT is empty)" : lines.joined(separator: "\n"))

        case "list_commands":
            let f = (input["filter"] as? String ?? "").lowercased()
            let words = f.split(separator: " ").map(String.init)
            let list = (commands?() ?? []).filter { c in
                words.allSatisfy { c.title.lowercased().contains($0) }
            }
            let text = list.map { c in c.title + ((c.shortcut ?? "").isEmpty ? "" : "   [" + (c.shortcut ?? "") + "]") }
            return AgentResult(text: text.isEmpty ? "No command matches." : text.joined(separator: "\n"),
                               detail: "\(text.count) commands")

        case "run_command":
            let want = (input["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let all = commands?() ?? []
            let lower = want.lowercased()
            let found = all.first { $0.title.lowercased() == lower }
                ?? all.first { $0.title.lowercased().hasSuffix(": " + lower) }
                ?? CommandPaletteOverlay.filter(all, want).first
            guard let c = found else { return AgentResult(text: "There is no command \"\(want)\". Use list_commands.", isError: true) }
            c.action()
            try? await Task.sleep(nanoseconds: 400_000_000)
            return AgentResult(text: "Ran \"\(c.title)\".", detail: c.title)

        case "get_settings":
            return AgentResult(text: SettingsJSON.export())

        case "update_settings":
            return updateSettings(input)

        case "terminal_run":
            return await terminalRun(input["command"] as? String ?? "")

        case "debug":
            return await debug(input, path: path, ws: ws)

        default:
            if let r = await performRest(name, input, ws: ws) { return r }
            if let w = windowTool, let r = await w(name, input) { return r }
            return nil
        }
    }

    // MARK: The window as a picture (JPEG: small enough for the bridge)

    static func windowSnapshot() -> String? {
        guard let w = AgentUI.targetWindow(), w.bounds.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(1.5, max(1, 1600 / w.bounds.width))
        let img = UIGraphicsImageRenderer(bounds: w.bounds, format: format).image { _ in
            _ = w.drawHierarchy(in: w.bounds, afterScreenUpdates: false)
        }
        return img.jpegData(compressionQuality: 0.72)?.base64EncodedString()
    }

    // MARK: Search

    private func searchFiles(_ input: [String: Any], ws: Workspace) -> AgentResult {
        let q = input["query"] as? String ?? ""
        guard !q.isEmpty else { return AgentResult(text: "Give the text to find.", isError: true) }
        let folder = AgentTools.cleanPath(input["folder"] as? String ?? "")
        var rx: NSRegularExpression?
        if input["regex"] as? Bool == true {
            guard let r = try? NSRegularExpression(pattern: q) else { return AgentResult(text: "The regular expression isn't valid.", isError: true) }
            rx = r
        }
        var out: [String] = []
        var files = 0
        for name in ws.names where Workspace.isText(name) && (folder.isEmpty || name.hasPrefix(folder + "/")) {
            if name.hasSuffix(".ipynb") { continue }
            let lines = ws.readText(name).components(separatedBy: "\n")
            var hit = false
            for (i, l) in lines.enumerated() {
                let match: Bool
                if let r = rx {
                    match = r.firstMatch(in: l, range: NSRange(location: 0, length: (l as NSString).length)) != nil
                } else {
                    match = l.range(of: q, options: .caseInsensitive) != nil
                }
                if match {
                    hit = true
                    out.append("\(name):\(i + 1): " + String(l.trimmingCharacters(in: .whitespaces).prefix(200)))
                    if out.count >= 200 { break }
                }
            }
            if hit { files += 1 }
            if out.count >= 200 { out.append("… (more than 200 matches: search something more precise)"); break }
        }
        return AgentResult(text: out.isEmpty ? "No matches." : out.joined(separator: "\n"),
                           detail: "\(out.count) matches in \(files) files")
    }

    // MARK: Notebooks

    static func describe(_ cells: [NBCell]) -> String {
        var out: [String] = []
        for (i, c) in cells.enumerated() {
            let head = "[\(i)] " + (c.markdown ? "markdown" : "code") + (c.count.map { " (run \($0))" } ?? "")
            out.append(head)
            out.append(c.source)
            for o in c.outputs {
                switch o {
                case .stream(let t): out.append("→ " + String(t.prefix(3000)))
                case .result(let t): out.append("→ " + String(t.prefix(3000)))
                case .image: out.append("→ (a figure)")
                case .error(let n, let t): out.append("→ " + n + ": " + String(t.prefix(3000)))
                }
            }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    private static func brokenNotebook(_ path: String) -> String {
        "\(path) isn't a notebook the app can read (broken JSON, or a format older than nbformat 4). It wasn't changed: " +
        "read_file shows its text, and edit_file can fix it."
    }

    private func notebookEdit(_ input: [String: Any], path: String, ws: Workspace) -> AgentResult {
        guard ws.names.contains(path), path.hasSuffix(".ipynb") else { return AgentResult(text: "There is no notebook \(path).", isError: true) }
        guard NotebookFile.readable(ws.readText(path)) else { return AgentResult(text: AgentTools.brokenNotebook(path), isError: true) }
        let action = input["action"] as? String ?? ""
        let source = input["source"] as? String ?? ""
        let markdown = (input["cell_type"] as? String) == "markdown"
        let index = input["index"] as? Int
        // open in the editor: the notebook changes there, live
        if let m = NotebookModel.opened(path) {
            let ok = m.agentEdit(action: action, index: index, source: source, markdown: markdown)
            return AgentResult(text: ok ? "Done: \(action) in \(path)." : "That cell doesn't exist (the notebook has \(m.cells.count) cells).",
                               isError: !ok)
        }
        let before = ws.readText(path)
        let parsed = NotebookFile.parse(before)
        var cells = parsed.cells
        switch action {
        case "replace":
            guard let i = index, cells.indices.contains(i) else { return AgentResult(text: "There is no cell \(index ?? -1).", isError: true) }
            cells[i].source = source
            if input["cell_type"] != nil { cells[i].markdown = markdown }
            cells[i].setOutputs([])
        case "insert":
            var c = NBCell()
            c.markdown = markdown
            c.source = source
            if let i = index, i >= 0, i <= cells.count { cells.insert(c, at: i) } else { cells.append(c) }
        case "delete":
            guard let i = index, cells.indices.contains(i) else { return AgentResult(text: "There is no cell \(index ?? -1).", isError: true) }
            cells.remove(at: i)
        default:
            return AgentResult(text: "action must be replace, insert or delete.", isError: true)
        }
        let after = NotebookFile.serialize(cells, meta: parsed.meta)
        ws.agentWrite(path, after)
        return AgentResult(text: "Done: \(action) in \(path).", undo: ChatUndo(path: path, before: before))
    }

    private func notebookRun(_ input: [String: Any], path: String, ws: Workspace) async -> AgentResult {
        guard ws.names.contains(path), path.hasSuffix(".ipynb") else { return AgentResult(text: "There is no notebook \(path).", isError: true) }
        guard NotebookFile.readable(ws.readText(path)) else { return AgentResult(text: AgentTools.brokenNotebook(path), isError: true) }
        // the notebook runs where the user sees it
        if NotebookModel.opened(path) == nil { openFile?(path, nil) }
        var model: NotebookModel?
        for _ in 0..<40 {
            model = NotebookModel.opened(path)
            if model != nil { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard let m = model else { return AgentResult(text: "The notebook couldn't be opened.", isError: true) }
        let action = input["action"] as? String ?? "run"
        if action == "clear_outputs" {
            m.clearOutputs()
            return AgentResult(text: "Outputs cleared.")
        }
        if action == "restart_kernel" {
            py?.resetNotebook(path)
            NotificationCenter.default.post(name: .notebookKernelRestarted, object: nil)
            return AgentResult(text: "Kernel restarted: the variables of the notebook are gone.")
        }
        let ran: [String]
        if action == "run_above" || action == "run_below" {
            guard let i = input["index"] as? Int, m.cells.indices.contains(i) else { return AgentResult(text: "Give the cell (index).", isError: true) }
            let id = m.cells[i].id
            ran = (action == "run_above" ? Array(m.cells[..<i]) : Array(m.cells[i...])).filter { !$0.markdown }.map(\.id)
            if action == "run_above" { m.runAbove(id) } else { m.runBelow(id) }
        } else if let i = input["index"] as? Int {
            guard m.cells.indices.contains(i) else { return AgentResult(text: "There is no cell \(i).", isError: true) }
            ran = [m.cells[i].id]
            m.run(m.cells[i].id, advance: false)
        } else {
            ran = m.cells.filter { !$0.markdown }.map(\.id)
            m.runAll()
        }
        // waits for the cells (up to 2 minutes)
        for _ in 0..<1200 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !m.isBusy { break }
        }
        let done = m.cells.filter { ran.contains($0.id) }
        var images: [String] = []
        for c in done {
            for o in c.outputs { if case .image(let b) = o { images.append(b) } }
        }
        var failed = false
        for c in done {
            for o in c.outputs { if case .error = o { failed = true } }
        }
        let text = AgentTools.describe(done) + (m.isBusy ? "\n(still running after 2 minutes)" : "")
        return AgentResult(text: text, detail: failed ? "with errors" : "\(done.count) cells", images: Array(images.prefix(4)))
    }

    // MARK: Settings

    private func updateSettings(_ input: [String: Any]) -> AgentResult {
        var changes: [String: Any] = [:]
        if let o = input["settings"] as? [String: Any] {
            changes = o
        } else if let s = input["settings"] as? String, let d = JSONText.clean(s).data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            changes = o
        }
        guard !changes.isEmpty else { return AgentResult(text: "Give the settings to change, like {\"editor.fontSize\": 16}.", isError: true) }
        guard let d = JSONText.clean(SettingsJSON.export()).data(using: .utf8),
              var all = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            return AgentResult(text: "The settings couldn't be read.", isError: true)
        }
        for (k, v) in changes { all[k] = v }
        guard let out = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: out, encoding: .utf8) else {
            return AgentResult(text: "The settings couldn't be written.", isError: true)
        }
        if let problems = SettingsJSON.apply(text) {
            return AgentResult(text: "Some settings weren't applied: " + problems, isError: true)
        }
        return AgentResult(text: "Changed: " + changes.keys.sorted().joined(separator: ", "), detail: changes.keys.sorted().joined(separator: ", "))
    }

    // MARK: Terminal

    private func terminalRun(_ line: String) async -> AgentResult {
        guard let py = py, let typeLine = terminalCommand else { return AgentResult(text: "The terminal isn't available.", isError: true) }
        let startID = py.term.lines.last?.id
        let ssh = RemoteSession.shared
        // the answer to a program that waits for input (input(), irb, lua…), otherwise a command of the shell
        if !ssh.running, py.term.inputPrompt != nil { py.submitInput(line) } else { typeLine(line) }
        // waits until the command is done and nothing new is printed for a moment (up to 60 seconds)
        var lastCount = -1
        var still = 0
        var asked = 0
        for _ in 0..<240 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let n = py.term.lines.count
            if n == lastCount && (!py.terminalBusy || (py.replActive && !py.running)) && !ssh.running { still += 1 } else { still = 0 }
            lastCount = n
            if still >= 3 { break }
            if py.debug != nil { break }
            // it waits for input() (on a remote computer the field is always there: a question is text without a newline)
            if let q = py.term.inputPrompt {
                if !ssh.running { break }
                asked = q.isEmpty ? 0 : asked + 1
                if asked >= 4 { break }
            }
        }
        let lines = py.term.lines
        let from = startID.flatMap { id in lines.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        var file = "main.py"
        let out: [String] = lines[min(from, lines.count)...].filter { !$0.output }.map { l in
            if l.kind == .cmd { file = Traceback.fileOfCommand(l.text) }
            return l.kind == .err ? Traceback.plain(l.text, file: l.file ?? file) : l.text
        }
        var text = out.joined(separator: "\n")
        if ssh.running {
            let q = py.term.inputPrompt ?? ""
            text += q.isEmpty ? "\n(still running after 60 seconds: remote interrupt stops it)"
                              : "\n\(q)\n(the program is waiting for input: send the answer with terminal_run)"
        } else if let q = py.term.inputPrompt { text += (q.isEmpty ? "" : "\n" + q) + "\n(the program is waiting for input: send the answer with terminal_run)" }
        if let d = py.debug { text += "\n(the debugger stopped at line \(d.line): go on with the tool debug)" }
        else if py.terminalBusy && !py.replActive && py.term.inputPrompt == nil { text += "\n(still running after 60 seconds)" }
        return AgentResult(text: String(text.suffix(12_000)).isEmpty ? "(no output)" : String(text.suffix(12_000)))
    }

    // MARK: Debugger

    private func debug(_ input: [String: Any], path: String, ws: Workspace) async -> AgentResult {
        guard let py = py, let cmd = performCommand else { return AgentResult(text: "The debugger isn't available.", isError: true) }
        let action = input["action"] as? String ?? "state"
        switch action {
        case "start":
            guard ws.names.contains(path), Languages.canDebug(path) else { return AgentResult(text: "Give a file of the folder to debug (\(Languages.debugNames)).", isError: true) }
            if py.running { return AgentResult(text: "A program is already running: stop it first.", isError: true) }
            if let lines = input["breakpoints"] as? [Int] {
                // only the breakpoints asked for
                for l in ws.bps(for: path) where !lines.contains(l) { ws.toggleBreakpoint(path, line: l) }
                for l in lines where !ws.bps(for: path).contains(l) { ws.toggleBreakpoint(path, line: l) }
            }
            openFile?(path, nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            cmd(.debug)
            await waitDebug(py, from: nil, seconds: CBuild.isSource(path) ? 120 : 30)      // clang has to compile (the first time it is downloaded)
        case "eval":
            guard py.debug != nil else { return AgentResult(text: "Expressions can be evaluated only while the debugger is paused.", isError: true) }
            let n = py.console.lines.count
            py.debugEval(input["expression"] as? String ?? "")
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if py.console.lines.count > n + 1 { break }
            }
            return AgentResult(text: py.console.lines.dropFirst(n).map(\.text).joined(separator: "\n"))
        case "console":
            let l = py.console.lines.suffix(60).map { ($0.kind == .input ? "> " : "") + $0.text }
            return AgentResult(text: l.isEmpty ? "The Debug Console is empty." : l.joined(separator: "\n"))
        case "step_back", "reverse_continue":
            guard py.debug != nil else { return AgentResult(text: "The debugger isn't stopped anywhere: start it first.", isError: true) }
            let from = py.debug?.line
            cmd(action == "step_back" ? .stepBack : .reverseContinue)
            await waitDebug(py, from: from, seconds: 20)
        case "continue", "step_over", "step_into", "step_out":
            guard py.debug != nil else { return AgentResult(text: "The debugger isn't stopped anywhere: start it first.", isError: true) }
            let from = py.debug?.line
            switch action {
            case "continue": cmd(.debugContinue)
            case "step_over": cmd(.stepOver)
            case "step_into": cmd(.stepInto)
            default: cmd(.stepOut)
            }
            await waitDebug(py, from: from, seconds: 20)
        case "stop":
            cmd(.stop)
            try? await Task.sleep(nanoseconds: 500_000_000)
            return AgentResult(text: "Stopped.")
        default:
            break
        }
        return AgentResult(text: debugState(py), detail: py.debug.map { "line \($0.line)" } ?? "")
    }

    // waits for the debugger to stop at a (new) line, or for the program to end
    private func waitDebug(_ py: PythonRunner, from: Int?, seconds: Int) async {
        let startCount = py.term.lines.count
        var ran = from != nil
        for i in 0..<(seconds * 10) {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if let d = py.debug, d.line != from || py.term.lines.count != startCount { return }
            if py.running { ran = true }
            if py.debug == nil && py.term.inputPrompt != nil && py.running { return }
            // a program just asked for takes a moment to start (from is nil)
            if py.debug == nil && !py.running && (ran || i > 30) && ClangHost.shared.state == .idle && !LangStore.shared.busy { return }
        }
    }

    private func debugState(_ py: PythonRunner) -> String {
        guard let d = py.debug else {
            let tail = py.term.lines.filter { !$0.output }.suffix(15).map(\.text).joined(separator: "\n")
            if py.running, let q = py.term.inputPrompt {
                return "Running: the program is waiting for input, send the answer with terminal_run.\nTerminal:\n" + tail + "\n" + q
            }
            return (py.running ? "Running, not stopped anywhere." : "Not stopped: the program ended (or wasn't started).") + "\nTerminal:\n" + tail
        }
        var out = "Stopped in \(py.debugFile ?? "?") at line \(d.line), in \(d.function)"
        if let src = py.debugFile.flatMap({ f -> String? in
            let lines = (ws?.readText(f) ?? "").components(separatedBy: "\n")
            return lines.indices.contains(d.line - 1) ? lines[d.line - 1].trimmingCharacters(in: .whitespaces) : nil
        }) { out += ":  " + src }
        func vars(_ v: [DebugVar]) -> String {
            v.prefix(60).map { "  \($0.name)\($0.type.isEmpty ? "" : " (\($0.type))") = " + String($0.value.prefix(300)) }.joined(separator: "\n")
        }
        if !d.locals.isEmpty { out += "\nLocals:\n" + vars(d.locals) }
        if !d.globals.isEmpty { out += "\nGlobals:\n" + vars(d.globals) }
        if !d.stack.isEmpty { out += "\nCall stack:\n" + d.stack.map { "  \($0.name) — line \($0.line)" }.joined(separator: "\n") }
        let tail = py.term.lines.filter { !$0.output }.suffix(8).map(\.text).joined(separator: "\n")
        if !tail.isEmpty { out += "\nTerminal (last lines):\n" + tail }
        return out
    }
}
