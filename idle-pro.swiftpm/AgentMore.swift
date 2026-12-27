import SwiftUI
import UIKit

// MARK: - The rest of Idle Pro for Claude: themes, Focus, profiles, notifications, extensions, pets,
// keyboard shortcuts, browser, Python versions and libraries, local history (this file), and the parts
// that live in a window — layout, editor, Git, Live Preview, Visualizer, PDF, Live Share, Remote — in
// AgentWindow.swift. See "Idle Pro – mappa dell'accesso completo di Claude".

extension AgentTools {
    static let restSpecs: [Spec] = [
        Spec(name: "folder",
             description: "Folders of the project: rename (path, new_name), delete (path; ask the user first: it can't be undone), use_local (go back to the Local folder).",
             schema: schema(["action": choice(["rename", "delete", "use_local"]), "path": str(), "new_name": str()], ["action"])),
        Spec(name: "editor",
             description: "Act in the code editor like the user: select (path, line, column, end_line, end_column) to show code, cursor (path, line, column), undo, redo, comment, indent, outdent, move_up, move_down, duplicate (on the selected lines, or line..end_line), format (Format Document of a Python, Go or Zig file).",
             schema: schema(["action": choice(["select", "cursor", "undo", "redo", "comment", "indent", "outdent", "move_up", "move_down", "duplicate", "format"]),
                             "path": str("The file (default: the active one)"), "line": int(), "column": int(),
                             "end_line": int(), "end_column": int()], ["action"])),
        Spec(name: "layout",
             description: "The window: view (value: explorer, search, scm, debug, extensions, liveShare), hide_side_bar, panel (value: problems, output, debugConsole, terminal, ports), hide_panel, maximize_panel, side_bar_position (value: left, right; the chats go to the other side), panel_position (value: bottom, left, right, top), align_panel (value: left, right, center, justify), centered (value: on, off: the only editor with margins at its sides), split (split the editor), layout (value: single, twoColumns, threeColumns, twoRows, grid), close_group (group from 0), tabs (list the tabs of every group), close_tab (path), move_tab (path, group), right (the secondary side bar; value: chat, local_ai, preview, close), new_window, simulate (value: a width like 585, or 820x700, or off: the window behaves as if it were that size, to test the layout).",
             schema: schema(["action": choice(["view", "hide_side_bar", "panel", "hide_panel", "maximize_panel", "side_bar_position", "panel_position", "align_panel", "centered", "split", "layout", "close_group", "tabs", "close_tab", "move_tab", "right", "new_window", "simulate"]),
                             "value": str(), "group": int(), "path": str()], ["action"])),
        Spec(name: "theme",
             description: "Color themes. list; create_workbench / create_syntax (name, colors: {region: \"#RRGGBB\"}, accent for workbench) — a theme with the same name is updated, missing colors come from the current theme; apply (name); delete (name). Workbench regions: titleBar, activityBar, sideBar, tabsBar, tabActive, editor, lineNumbers, currentLine, selection, panel, statusBar, menus, borders, text; follow_accent (create_workbench): comma-separated regions that always take the accent color (\"none\" = no one). Syntax: text, keyword, builtin, function, string, number, comment, constant, className.",
             schema: schema(["action": choice(["list", "create_workbench", "create_syntax", "apply", "delete"]), "name": str(),
                             "colors": object("Region → \"#RRGGBB\""), "accent": str("\"#RRGGBB\""), "follow_accent": str("Regions, like statusBar,activityBar")], ["action"])),
        Spec(name: "keybindings",
             description: "Keyboard shortcuts: get (the user's keybindings.json and every command with its key), set (json: the whole new keybindings.json).",
             schema: schema(["action": choice(["get", "set"]), "json": str()], ["action"])),
        Spec(name: "browser_manage",
             description: "The integrated browser: tabs, switch (index), close (index), close_all, new (url optional), back, forward, reload, zoom (value: 0.5…3), favorites, add_favorite, remove_favorite (url), history, clear_history, clear_site_data, search_engine (value: DuckDuckGo, Google, Bing, Ecosia, Brave Search, Startpage, Yahoo, None).",
             schema: schema(["action": choice(["tabs", "switch", "close", "close_all", "new", "back", "forward", "reload", "zoom", "favorites", "add_favorite", "remove_favorite", "history", "clear_history", "clear_site_data", "search_engine"]),
                             "index": int(), "url": str(), "value": str()], ["action"])),
        Spec(name: "focus",
             description: "Focus modes (like iOS): list, on (name), off, create / update (name, symbol: an SF Symbol, color \"#RRGGBB\", silence true/false, theme: a theme name or \"\" to keep, font_size, extensions: comma-separated ids, \"none\", or \"\" to keep), delete (name).",
             schema: schema(["action": choice(["list", "on", "off", "create", "update", "delete"]), "name": str(), "symbol": str(), "color": str(),
                             "silence": bool("Silence notifications while it's on"), "theme": str(), "font_size": int(), "extensions": str()], ["action"])),
        Spec(name: "profiles",
             description: "Profiles of Idle Pro: list, switch (name), create (name), rename (new name of the active profile), sync (sync now with the chosen folder), stats (coding time, runs and errors of the last 7 days).",
             schema: schema(["action": choice(["list", "switch", "create", "rename", "sync", "stats"]), "name": str()], ["action"])),
        Spec(name: "notifications",
             description: "Notifications of Idle Pro: list, clear, dnd_on / dnd_off (Do Not Disturb), post (message: tell the user something, like when a long job is done).",
             schema: schema(["action": choice(["list", "clear", "dnd_on", "dnd_off", "post"]), "message": str()], ["action"])),
        Spec(name: "extensions",
             description: "Extensions. To WRITE one: first docs (topic: \"\" = index, overview, example, types, views, languages, workspace, network, testing… or all) — the API reference with types and examples; then create (name, source: one JavaScript file with the // @name, // @id header and function activate(idle, context); // @permission network <domain> for fetch, // @permission files.write to write files): it writes extensions/<name>.js, waits for it to start and returns the report (running, errors with line, commands, views with their tap ids, problems). Editing extensions/*.js with write_file / edit_file restarts that extension by itself about 1 s later (auto reload). test (id; command and args to run one of its commands first; wait seconds): the report at any time. errors (id optional; clear: true empties them), reload (id: only that one; no id: all), output (name: the last lines of an OUTPUT channel), status (the engine). Also: list, info (id), install / uninstall / enable / disable (id), set_setting (id, key, value), auto_reload (value on / off). Views: tap activity.ext:<view> or panel.tab:ext:<view>; inside a web panel extWeb:<view>:<control> (get_ui_tree scope extWeb:<view>), trees extTree:<view>:<item>; buttons editor.ext:<ext>:<id>, extView:<view>.<id>; PROBLEMS rows problems.ext:<file>:<line>, Quick Fix problems.fix:<file>:<line>. Every extension runs in its own Web Worker (a loop that never ends stops only it); it sees only the open folder; the user must trust the folder the first time.",
             schema: schema(["action": choice(["docs", "create", "test", "errors", "reload", "output", "status", "list", "info", "install", "uninstall", "enable", "disable", "set_setting", "auto_reload"]),
                             "topic": str(), "id": str(), "key": str(), "value": str(), "name": str(), "source": str(),
                             "command": str(), "args": str(), "wait": int(), "clear": bool("errors: empty them")], ["action"])),
        Spec(name: "pet",
             description: "The pet over the status bar (Pets extension): say (text), jump, react (mood: happy, sad, sleep, wake, love), ball (throw it the ball), treat (give it a bone biscuit).",
             schema: schema(["action": choice(["say", "jump", "react", "ball", "treat"]), "text": str(), "mood": str()], ["action"])),
        Spec(name: "python_env",
             description: "Python on the iPad: list (versions and which are downloaded), download_version / delete_version (version: like 0.27.7), libraries (the catalog of the active version: popular ones and which are downloaded for offline use), download_library / delete_library (name), pip (packages installed with pip), delete_pip (name).",
             schema: schema(["action": choice(["list", "download_version", "delete_version", "libraries", "download_library", "delete_library", "pip", "delete_pip"]),
                             "version": str(), "name": str()], ["action"])),
        Spec(name: "local_history",
             description: "The local history of a file (Timeline): list (path), read (path, index from list), restore (path, index: the file goes back to that version; can be undone).",
             schema: schema(["action": choice(["list", "read", "restore"]), "path": str(), "index": int()], ["action", "path"])),
        Spec(name: "git",
             description: "Git and GitHub of the folder: status, stage / unstage / discard (paths: comma-separated), commit (message, amend), pull, push, sync, undo_commit, branches, create_branch / checkout / delete_branch / merge (name), stash (message), stashes, stash_apply / stash_pop / stash_drop (index), history, commit_files (sha), pull_request (title, body), publish (name, private), gist (path), repos (the user's GitHub repositories), clone (repo: owner/name).",
             schema: schema(["action": choice(["status", "stage", "unstage", "discard", "commit", "pull", "push", "sync", "undo_commit", "branches", "create_branch", "checkout", "delete_branch", "merge", "stash", "stashes", "stash_apply", "stash_pop", "stash_drop", "history", "commit_files", "pull_request", "publish", "gist", "repos", "clone"]),
                             "message": str(), "amend": bool("Amend the last commit"), "paths": str(), "name": str(), "index": int(), "sha": str(),
                             "title": str(), "body": str(), "private": bool("A private repository"), "path": str(), "repo": str()], ["action"])),
        Spec(name: "live_preview",
             description: "Live Preview of web pages in the side bar: open (path of an .html file), reload, close. Its console goes to OUTPUT (get_output).",
             schema: schema(["action": choice(["open", "reload", "close"]), "path": str()], ["action"])),
        Spec(name: "visualize",
             description: "The step-by-step Visualizer (like Python Tutor): run (path: records the run of a program, up to 5000 steps; big ones take a while, at most 2 minutes here) then step (index from 0: the line, the variables of each frame and the objects) — the user sees it drawn.",
             schema: schema(["action": choice(["run", "step", "close"]), "path": str(), "index": int()], ["action"])),
        Spec(name: "pdf",
             description: "PDFs of the folder, each in its own tab like any file: open (path: a .pdf of the folder; to read it next to the code, layout split or drag its tab), page (path, page from 1: turns to that page), info (path: the page shown and how many there are). The text of a PDF: read it with Python (open(path, \"rb\")) or an extension (idle.workspace.readBinary).",
             schema: schema(["action": choice(["open", "page", "info"]), "path": str(), "page": int()], ["action"])),
        Spec(name: "live_share",
             description: "Live Share (Aula live, on the same Wi-Fi): status (who is in, which file and line), host (start sharing this folder: returns address and code), stop, join (address, code), follow (name) / unfollow.",
             schema: schema(["action": choice(["status", "host", "stop", "join", "follow", "unfollow"]), "address": str(), "code": str(), "name": str()], ["action"])),
        Spec(name: "terminals",
             description: "The terminals of the TERMINAL panel (like VS Code, with split terminals). list (number, name, state of each; the active one); new (a new terminal); split (a terminal next to the active one, or next to terminal N); focus (terminal: N); kill (terminal N; terminal 1 is only stopped and cleared, Run writes there); clear; read (the last lines of terminal N); run (command in terminal N, like typing it: waits until it's done, up to 60 s, and gives back what it printed; if the program waits for input(), run again with the answer). While connected with SSH there are also SSH terminals: a real screen on that computer, for vim, htop, tmux, Claude Code. new with kind ssh opens one; for them read gives the screen as it is now, run types a line and Enter, keys sends single keys (keys: \"escape : w q enter\", \"ctrl+c\", \"up up enter\", separated by spaces) and both give back the screen when it stops moving. Terminal 1 is the Python of Run, the debugger and Remote - SSH; every other terminal has its own Python (own variables, python3, programs that run at the same time).",
             schema: schema(["action": choice(["list", "new", "split", "focus", "kill", "clear", "read", "run", "keys"]),
                             "kind": choice(["python", "ssh"]), "keys": str("For keys: the keys, separated by spaces"),
                             "terminal": int("The number of the terminal (from list; default: the active one)"),
                             "command": str("For run: the line to type"), "lines": int("For read: how many lines (default 80)")], ["action"])),
        Spec(name: "tests",
             description: "Testing, like VS Code (pytest inside Idle Pro, also offline; unittest classes too). Tests are files test_*.py / *_test.py with functions test_… and classes Test… or unittest.TestCase. list: the tree of the tests with the state of each (not run / passed / failed / skipped) and their ids (like pytest: file.py::Class::test_x[param]); run: ids (comma-separated tests, classes, files or folders like tests/; empty = all), or path (every test of that file), or failed: true (the ones that failed last time) — waits for the end (up to 120 s) and returns the summary, every failure with its message, line and traceback, and the captured output; results (output: true adds pytest's report); refresh; stop (a run that never ends, or a debug run); clear. run with coverage: true also measures which lines of the folder's code (not the tests) the tests ran: the report gives the percentage of each file and the lines not run; coverage shows it again (close: true removes it, inline: false hides the green/red marks in the editor). debug: the tests (ids / path / failed: true, all in ONE file) run under the debugger of the app — it pauses at the breakpoints of that file or, without breakpoints, at the first line of each test; then use the tool debug (step_over, evaluate…) like for a program. continuous: value on/off — the tests run again by themselves when a Python file is saved. The user sees the Testing view, ✓/✗ in the margin, TEST COVERAGE and TEST RESULTS. To make code pass: write the tests, run, read the failures, fix the code (edit_file), run failed: true again.",
             schema: schema(["action": choice(["list", "run", "debug", "results", "coverage", "continuous", "refresh", "stop", "clear"]),
                             "ids": str("For run: comma-separated test ids, classes, files or folders (from list); empty = all"),
                             "path": str("For run: a test file (all its tests)"),
                             "failed": bool("For run / debug: only the tests that failed in the last run"),
                             "coverage": bool("For run: also measure the coverage of the folder's code"),
                             "close": bool("For coverage: remove the coverage"),
                             "inline": bool("For coverage: show (true) or hide (false) the coverage marks in the editor"),
                             "value": str("For continuous: on or off"),
                             "output": bool("For results: add the whole report of pytest")], ["action"])),
        Spec(name: "remote",
             description: "Remote - SSH: hosts (the saved computers), connect (host: user@host; works if the password is saved, otherwise the user types it), run (command, in the shell of the remote terminal, which stays open: cd, export and venvs stay), input (text: answers a program that waits), interrupt (Ctrl-C), eof (Ctrl-D), languages (the compilers and interpreters installed there, with their versions; refresh true looks again), refresh (what changed there comes to the folder), open_folder (path), status, disconnect. While connected run_file, terminal_run and the file tools work on that computer.",
             schema: schema(["action": choice(["hosts", "connect", "run", "input", "interrupt", "eof", "languages", "refresh", "open_folder", "status", "disconnect"]), "host": str(), "command": str(), "text": str(), "path": str(), "refresh": ["type": "boolean"]], ["action"])),
    ]

    static func restTitle(_ name: String, _ input: [String: Any]) -> String? {
        let a = input["action"] as? String ?? ""
        switch name {
        case "folder", "editor", "layout", "theme", "keybindings", "browser_manage", "focus", "profiles", "notifications",
             "extensions", "pet", "python_env", "local_history", "git", "live_preview", "visualize", "pdf", "live_share", "remote", "terminals", "tests":
            return name.replacingOccurrences(of: "_", with: " ").capitalized + (a.isEmpty ? "" : ": " + a.replacingOccurrences(of: "_", with: " "))
        default:
            return nil
        }
    }

    // MARK: Tools that don't need the window

    func performRest(_ name: String, _ input: [String: Any], ws: Workspace) async -> AgentResult? {
        let action = input["action"] as? String ?? ""
        switch name {
        case "theme": return themeTool(action, input)
        case "keybindings": return keybindingsTool(action, input)
        case "browser_manage": return browserTool(action, input)
        case "focus": return focusTool(action, input)
        case "profiles": return profilesTool(action, input)
        case "notifications": return notificationsTool(action, input)
        case "extensions": return await extensionsTool(action, input, ws: ws)
        case "pet": return petTool(action, input)
        case "python_env": return pythonTool(action, input)
        case "local_history": return historyTool(action, input, ws: ws)
        case "folder": return folderTool(action, input, ws: ws)
        case "editor": return await editorTool(action, input, ws: ws)
        default: return nil
        }
    }

    static func ok(_ t: String, _ detail: String = "") -> AgentResult { AgentResult(text: t, detail: detail) }
    static func fail(_ t: String) -> AgentResult { AgentResult(text: t, isError: true) }

    // MARK: Folder

    private func folderTool(_ action: String, _ input: [String: Any], ws: Workspace) -> AgentResult {
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        switch action {
        case "rename":
            let n = input["new_name"] as? String ?? ""
            guard ws.folders.contains(path), !n.isEmpty else { return AgentTools.fail("Give an existing folder (path) and new_name.") }
            ws.renameFolder(path, to: n)
            return AgentTools.ok("Renamed the folder \(path) to \(n).")
        case "delete":
            guard ws.folders.contains(path) else { return AgentTools.fail("There is no folder \(path).") }
            guard ws.trashItem(path) else { return AgentTools.fail(AgentTools.notTrashed(path)) }
            return AgentTools.ok("Deleted the folder \(path)." + AgentTools.undoHint)
        case "use_local":
            ws.useLocal()
            return AgentTools.ok("Idle Pro is now on the Local folder.")
        default:
            return AgentTools.fail("action must be rename, delete or use_local.")
        }
    }

    // MARK: Editor

    private func editorTool(_ action: String, _ input: [String: Any], ws: Workspace) async -> AgentResult {
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        if !path.isEmpty && path != ws.activeName {
            guard ws.names.contains(path) else { return AgentTools.fail("There is no file \(path).") }
            openFile?(path, nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        guard let ed = editor, let tv = ed.textView as? CodeTextView else { return AgentTools.fail("No file is open in the editor.") }
        let ns = tv.text as NSString
        let starts = tv.lineStarts
        func offset(_ line: Int, _ col: Int) -> Int {
            guard !starts.isEmpty else { return 0 }
            let l = min(max(1, line), starts.count)
            let s = starts[l - 1]
            let e = l < starts.count ? starts[l] - 1 : ns.length
            return min(s + max(0, col - 1), max(s, e))
        }
        // the lines to act on (when given)
        if let l = input["line"] as? Int, ["comment", "indent", "outdent", "move_up", "move_down", "duplicate"].contains(action) {
            let end = input["end_line"] as? Int ?? l
            let a = offset(l, 1)
            let b = offset(end, 10_000)
            tv.selectedRange = NSRange(location: a, length: max(0, b - a))
        }
        switch action {
        case "select", "cursor":
            guard let l = input["line"] as? Int else { return AgentTools.fail("Give the line.") }
            let a = offset(l, input["column"] as? Int ?? 1)
            if action == "select" {
                let el = input["end_line"] as? Int ?? l
                let b = offset(el, input["end_column"] as? Int ?? 10_000)
                tv.selectedRange = NSRange(location: a, length: max(0, b - a))
            } else {
                tv.selectedRange = NSRange(location: a, length: 0)
                // type_text writes where the keyboard is: after the terminal it was still there, or nowhere
                if !tv.isFirstResponder { tv.becomeFirstResponder() }
            }
            tv.scrollRangeToVisible(tv.selectedRange)
            return AgentTools.ok(action == "select" ? "Selected in \(ws.activeName ?? "the editor")." : "Cursor moved.")
        case "undo": ed.undo()
        case "redo": ed.redo()
        case "comment": ed.toggleComment()
        case "indent": ed.indent()
        case "outdent": ed.outdent()
        case "move_up": tv.moveLines(down: false)
        case "move_down": tv.moveLines(down: true)
        case "duplicate": tv.duplicateLines(down: true)
        case "format":
            guard let py = py, let all = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument) else { return AgentTools.fail("Python isn't ready.") }
            let text = tv.text ?? ""
            let name = ws.activeName ?? ""
            let ext = Workspace.ext(name)
            guard Workspace.isPython(name) || ext == "go" || ext == "zig" else { return AgentTools.fail("Format works on Python, Go and Zig files.") }
            let r: (String?, String) = await withCheckedContinuation { c in
                if ext == "go" || ext == "zig" {
                    py.formatCode(text, zig: ext == "zig") { c.resume(returning: ($0, $1)) }
                } else {
                    LintStore.shared.format(text, py) { c.resume(returning: ($0, $1)) }
                }
            }
            guard let t = r.0 else { return AgentTools.fail(r.1) }
            if t != text { tv.replace(all, withText: t) }
            return AgentTools.ok(r.1.isEmpty ? "Formatted." : r.1)
        default: return AgentTools.fail("Unknown action \(action).")
        }
        return AgentTools.ok("Done: \(action) in \(ws.activeName ?? "the editor").")
    }

    // MARK: Themes

    private func themeTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let s = SettingsStore.shared
        let custom = CustomThemes.shared
        let name = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        func colors() -> [String: UInt32] {
            var out: [String: UInt32] = [:]
            for (k, v) in input["colors"] as? [String: Any] ?? [:] {
                if let t = v as? String, let c = Hex.parse(t) { out[k] = c }
            }
            if let t = input["colors"] as? String, let d = t.data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: String] {
                for (k, v) in o { if let c = Hex.parse(v) { out[k] = c } }
            }
            return out
        }
        func slug(_ n: String) -> String {
            "custom." + n.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        }
        switch action {
        case "list":
            let wb = AppBackground.all.map { t in (t.id == s.backgroundID ? "• " : "  ") + t.name + (AppBackground.builtIn.contains { $0.id == t.id } ? "" : " (custom)") }
            let sx = SyntaxTheme.all.map { t in (t.id == s.syntaxThemeID ? "• " : "  ") + t.name + (SyntaxTheme.builtIn.contains { $0.id == t.id } ? "" : " (custom)") }
            return AgentTools.ok("Workbench themes (• = in use):\n" + wb.joined(separator: "\n") + "\n\nSyntax colors:\n" + sx.joined(separator: "\n"))
        case "create_workbench":
            guard !name.isEmpty else { return AgentTools.fail("Give the name of the theme.") }
            let existing = custom.workbench.first { $0.name.lowercased() == name.lowercased() }
            let base = existing ?? AppBackground.all.first { $0.id == s.backgroundID } ?? AppBackground.builtIn[0]
            let given = colors()
            var c: [ThemeRegion: UInt32] = [:]
            for r in ThemeRegion.allCases { c[r] = given[r.rawValue] ?? r.value(base) }
            let accent = (input["accent"] as? String).flatMap { Hex.parse($0) } ?? s.accentHex
            var t = AppBackground.custom(id: existing?.id ?? slug(name), name: name, c, accent: accent)
            // the parts that follow the accent: the ones given, else the ones the theme had (a new color unlinks its part)
            if let l = input["follow_accent"] as? String {
                t.linked = ThemeRegion.allCases.map(\.rawValue).filter { r in
                    l.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == r.lowercased() }
                }
            } else {
                t.linked = base.linked?.filter { given[$0] == nil }
            }
            custom.save(t)
            if input["accent"] != nil { s.accentHex = accent }
            return AgentTools.ok((existing == nil ? "Created" : "Updated") + " the theme \(name), now in use.")
        case "create_syntax":
            guard !name.isEmpty else { return AgentTools.fail("Give the name of the theme.") }
            let existing = custom.syntax.first { $0.name.lowercased() == name.lowercased() }
            let b = existing ?? SyntaxTheme.all.first { $0.id == s.syntaxThemeID } ?? SyntaxTheme.builtIn[0]
            let g = colors()
            let t = SyntaxTheme(id: existing?.id ?? slug(name) + ".syntax", name: name,
                                text: g["text"] ?? b.text, keyword: g["keyword"] ?? b.keyword, builtin: g["builtin"] ?? b.builtin,
                                function: g["function"] ?? b.function, string: g["string"] ?? b.string, number: g["number"] ?? b.number,
                                comment: g["comment"] ?? b.comment, constant: g["constant"] ?? b.constant, className: g["className"] ?? b.className)
            custom.save(t)
            s.syntaxThemeID = t.id
            return AgentTools.ok((existing == nil ? "Created" : "Updated") + " the syntax colors \(name), now in use.")
        case "apply":
            if let t = AppBackground.all.first(where: { $0.name.lowercased() == name.lowercased() || $0.id == name }) {
                s.backgroundID = t.id
                return AgentTools.ok("Theme: \(t.name).")
            }
            if let t = SyntaxTheme.all.first(where: { $0.name.lowercased() == name.lowercased() || $0.id == name }) {
                s.syntaxThemeID = t.id
                return AgentTools.ok("Syntax colors: \(t.name).")
            }
            return AgentTools.fail("There is no theme \(name): see theme list.")
        case "delete":
            if let t = custom.workbench.first(where: { $0.name.lowercased() == name.lowercased() }) {
                custom.deleteWorkbench(t.id)
                return AgentTools.ok("Deleted the theme \(t.name).")
            }
            if let t = custom.syntax.first(where: { $0.name.lowercased() == name.lowercased() }) {
                custom.deleteSyntax(t.id)
                return AgentTools.ok("Deleted the syntax colors \(t.name).")
            }
            return AgentTools.fail("Only themes created by the user can be deleted; there is none called \(name).")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Keyboard shortcuts

    private func keybindingsTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let k = Keybindings.shared
        if action == "set" {
            guard let j = input["json"] as? String, !j.isEmpty else { return AgentTools.fail("Give the whole keybindings.json.") }
            if let p = k.apply(json: j) { return AgentTools.fail("Not applied: " + p) }
            return AgentTools.ok("Keyboard shortcuts changed.")
        }
        let list = EditorCommand.all.map { c in c.title + " (" + c.id + "): " + (k.key(for: c)?.label ?? "none") }
        return AgentTools.ok("keybindings.json:\n" + k.json() + "\n\nCommands:\n" + list.joined(separator: "\n"))
    }

    // MARK: Browser

    private func browserTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let b = BrowserStore.shared
        let i = input["index"] as? Int
        func page(_ i: Int?) -> BrowserPage? {
            guard let i = i else { return b.active }
            return b.pages.indices.contains(i) ? b.pages[i] : nil
        }
        switch action {
        case "tabs":
            let list = b.pages.enumerated().map { n, p in "[\(n)] " + (p.id == b.active?.id ? "• " : "") + p.displayTitle + " — " + p.url }
            return AgentTools.ok(list.isEmpty ? "No browser tabs." : list.joined(separator: "\n"))
        case "switch":
            guard let p = page(i) else { return AgentTools.fail("There is no tab \(i ?? -1).") }
            b.activeID = p.id
            b.onShow?()
            return AgentTools.ok("Showing " + p.displayTitle + ".")
        case "close":
            guard let p = page(i) else { return AgentTools.fail("There is no tab \(i ?? -1).") }
            b.close(p.id)
            return AgentTools.ok("Closed " + p.displayTitle + ".")
        case "close_all":
            b.closeAll()
            return AgentTools.ok("Closed every browser tab.")
        case "new":
            let u = (input["url"] as? String).flatMap { b.resolve($0) }
            if let u = u, let opener = openBrowser { opener(u) } else { _ = b.newPage(u); b.onShow?() }
            return AgentTools.ok("New browser tab.")
        case "back": page(nil)?.webView.goBack(); return AgentTools.ok("Back.")
        case "forward": page(nil)?.webView.goForward(); return AgentTools.ok("Forward.")
        case "reload": page(nil)?.webView.reload(); return AgentTools.ok("Reloaded.")
        case "zoom":
            guard let p = page(nil), let v = Double(input["value"] as? String ?? "") else { return AgentTools.fail("Give value, like 1.25.") }
            p.zoom = CGFloat(min(3, max(0.5, v)))
            return AgentTools.ok("Zoom \(Int(p.zoom * 100))%.")
        case "favorites":
            let f = b.favorites.map { $0.title + " — " + $0.url }
            return AgentTools.ok(f.isEmpty ? "No favorites." : f.joined(separator: "\n"))
        case "add_favorite":
            guard let p = page(nil) else { return AgentTools.fail("No page is open.") }
            if !b.isFavorite(p.url) { b.toggleFavorite(p) }
            return AgentTools.ok("Added " + p.displayTitle + " to the favorites.")
        case "remove_favorite":
            let u = input["url"] as? String ?? page(nil)?.url ?? ""
            if let p = b.pages.first(where: { $0.url == u }), b.isFavorite(u) {
                b.toggleFavorite(p)
                return AgentTools.ok("Removed from the favorites.")
            }
            return AgentTools.fail("Open that page first, then remove it (or it isn't a favorite).")
        case "history":
            let h = b.history.prefix(60).map { $0.title + " — " + $0.url }
            return AgentTools.ok(h.isEmpty ? "The history is empty." : h.joined(separator: "\n"))
        case "clear_history": b.clearHistory(); return AgentTools.ok("History cleared.")
        case "clear_site_data": b.clearStorage(); return AgentTools.ok("Cookies and site data cleared.")
        case "search_engine":
            let v = (input["value"] as? String ?? "").lowercased()
            guard let e = SearchEngine.allCases.first(where: { $0.rawValue.lowercased() == v }) else {
                return AgentTools.fail("value must be one of: " + SearchEngine.allCases.map(\.rawValue).joined(separator: ", "))
            }
            b.searchEngine = e
            return AgentTools.ok("Search engine: \(e.rawValue).")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Focus

    private func focusTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let f = FocusStore.shared
        let name = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        let found = f.modes.first { $0.name.lowercased() == name.lowercased() }
        switch action {
        case "list":
            let list = f.modes.map { m in (m.id == f.activeID ? "• " : "  ") + m.displayName + " — " + m.summary }
            return AgentTools.ok(list.isEmpty ? "No Focus yet." : "Focus (• = on):\n" + list.joined(separator: "\n"))
        case "on":
            guard let m = found else { return AgentTools.fail("There is no Focus \(name).") }
            f.turnOn(m.id)
            return AgentTools.ok("Focus on: \(m.displayName).")
        case "off":
            f.turnOff()
            return AgentTools.ok("Focus off.")
        case "create", "update":
            guard !name.isEmpty else { return AgentTools.fail("Give the name.") }
            if action == "update" && found == nil { return AgentTools.fail("There is no Focus \(name).") }
            var m = found ?? FocusMode(name: name, symbol: "moon.fill", color: 0x5E5CE6)
            if let s = input["symbol"] as? String, !s.isEmpty { m.symbol = s }
            if let c = (input["color"] as? String).flatMap({ Hex.parse($0) }) { m.color = c }
            if let s = input["silence"] as? Bool { m.silence = s }
            if let t = input["theme"] as? String {
                m.theme = t.isEmpty ? nil : (AppBackground.all.first { $0.name.lowercased() == t.lowercased() || $0.id == t }?.id ?? m.theme)
            }
            if let fs = input["font_size"] as? Int { m.fontSize = Double(fs) }
            if let e = input["extensions"] as? String {
                let t = e.trimmingCharacters(in: .whitespaces)
                m.extensionsOn = t.isEmpty ? nil : (t.lowercased() == "none" ? [] : t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            }
            f.update(m)
            return AgentTools.ok((found == nil ? "Created" : "Updated") + " the Focus \(m.displayName): " + m.summary)
        case "delete":
            guard let m = found else { return AgentTools.fail("There is no Focus \(name).") }
            f.delete(m.id)
            return AgentTools.ok("Deleted the Focus \(m.displayName).")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Profiles

    private func profilesTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let a = AccountStore.shared
        let name = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        switch action {
        case "list":
            let list = a.profiles.map { p in (p.id == a.activeID ? "• " : "  ") + p.displayName }
            return AgentTools.ok("Profiles (• = active):\n" + list.joined(separator: "\n"))
        case "switch":
            guard let p = a.profiles.first(where: { $0.displayName.lowercased() == name.lowercased() }) else {
                return AgentTools.fail("There is no profile \(name).")
            }
            a.switchTo(p.id)
            return AgentTools.ok("Profile: \(p.displayName).")
        case "create":
            a.addProfile()
            if !name.isEmpty { a.rename(name) }
            return AgentTools.ok("Created the profile \(a.active.displayName) (now active).")
        case "rename":
            guard !name.isEmpty else { return AgentTools.fail("Give the new name.") }
            a.rename(name)
            return AgentTools.ok("The active profile is now called \(name).")
        case "sync":
            a.syncNow()
            return AgentTools.ok(a.syncMessage ?? "Sync started.")
        case "stats":
            let week = CodingStats.shared.week()
            let lines = week.map { d -> String in
                let m = Int(d.stats.seconds / 60)
                let errs = d.stats.errors.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
                return d.label + ": \(m) min, \(d.stats.runs) runs, \(d.stats.debugs) debug" + (errs.isEmpty ? "" : ", errors: " + errs)
            }
            return AgentTools.ok("The last 7 days:\n" + lines.joined(separator: "\n"))
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Notifications

    private func notificationsTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let n = AppNotifications.shared
        switch action {
        case "list":
            let f = DateFormatter()
            f.timeStyle = .short
            let list = n.items.prefix(40).map { f.string(from: $0.date) + "  " + $0.message }
            return AgentTools.ok(list.isEmpty ? "No notifications." : list.joined(separator: "\n"))
        case "clear": n.clearAll(); return AgentTools.ok("Notifications cleared.")
        case "dnd_on": n.doNotDisturb = true; return AgentTools.ok("Do Not Disturb on.")
        case "dnd_off": n.doNotDisturb = false; return AgentTools.ok("Do Not Disturb off.")
        case "post":
            let m = input["message"] as? String ?? ""
            guard !m.isEmpty else { return AgentTools.fail("Give the message.") }
            n.post(AIAgent.current.name + ": " + m)
            return AgentTools.ok("Notification shown.")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Extensions

    private func extensionsTool(_ action: String, _ input: [String: Any], ws: Workspace) async -> AgentResult {
        let h = ExtensionHost.shared
        let id = (input["id"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        func manifest(_ id: String) -> ExtensionManifest? {
            h.manifest(id) ?? ExtensionGallery.all.first { $0.id == id || $0.name.lowercased() == id.lowercased() }
        }
        switch action {
        case "list":
            let installed = Set(h.installed.map(\.id))
            var out = ["Installed (✓ = enabled):"]
            for m in h.installed { out.append((h.isEnabled(m.id) ? "✓ " : "  ") + m.name + " (" + m.id + ")") }
            out.append("")
            out.append("Gallery, not installed:")
            for m in ExtensionGallery.all where !installed.contains(m.id) { out.append("  " + m.name + " (" + m.id + ") — " + m.description) }
            return AgentTools.ok(out.joined(separator: "\n"))
        case "info":
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id).") }
            var out = [m.name + " (" + m.id + ") " + m.version, m.description,
                       h.isInstalled(m.id) ? (h.isEnabled(m.id) ? "Installed, enabled" : "Installed, disabled") : "Not installed"]
            if let who = ExtMakers.text(m) { out.append(who) }
            if !m.settings.isEmpty {
                out.append("Settings:")
                for s in m.settings { out.append("  " + s.key + " = " + h.configValue(m.id, s) + " — " + s.title + " (\(s.kind))") }
            }
            if !m.permissions.isEmpty {
                let off = h.revoked(m.id)
                out.append("Permissions (only the user changes them):")
                for p in m.permissions { out.append("  " + p + (off.contains(p) ? " — turned off by the user" : " — on")) }
            }
            if h.isRestricted(m.id) { out.append("Restricted: the folder isn't trusted, so it doesn't run.") }
            if let n = h.errors[m.id]?.count, n > 0 { out.append("\(n) errors: extensions errors id \(m.id)") }
            return AgentTools.ok(out.joined(separator: "\n"))
        case "install":
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id) in the gallery.") }
            h.install(m)
            return AgentTools.ok("Installed \(m.name).")
        case "uninstall":
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id).") }
            h.uninstall(m.id)
            return AgentTools.ok("Uninstalled \(m.name).")
        case "enable", "disable":
            guard let m = manifest(id), h.isInstalled(m.id) else { return AgentTools.fail("\(id) isn't installed.") }
            h.setEnabled(m.id, action == "enable")
            return AgentTools.ok((action == "enable" ? "Enabled " : "Disabled ") + m.name + ".")
        case "set_setting":
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id).") }
            let key = input["key"] as? String ?? ""
            guard m.settings.contains(where: { $0.key == key }) else {
                return AgentTools.fail("\(m.name) has no setting \(key): " + m.settings.map(\.key).joined(separator: ", "))
            }
            if m.id == "idle.pets", key == "pet", input["value"] as? String == "claude", !ClaudePresence.shared.on {
                return AgentTools.fail("The pet of Claude is there only while Claude is connected (its app, or an API key).")
            }
            h.setConfig(m.id, key, input["value"] as? String ?? "")
            return AgentTools.ok("\(m.name): \(key) = " + (input["value"] as? String ?? ""))
        case "docs":
            let topic = input["topic"] as? String ?? ""
            guard let text = ExtensionDocs.text(topic) else {
                return AgentTools.fail("There is no topic \(topic). Topics: " + ExtensionDocs.topicIDs + ", all.")
            }
            return AgentTools.ok(text)
        case "create":
            let n = (input["name"] as? String ?? "my-extension").lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            let src = input["source"] as? String ?? ""
            guard src.contains("@name"), src.contains("@id") else { return AgentTools.fail("The source needs the header: // @name … and // @id … (see extensions docs topic overview).") }
            let newID = ExtensionManifest.parse(src, fallbackID: "local." + n).id
            guard ExtensionHost.validID(newID) else { return AgentTools.fail("The id \(newID) isn't valid: letters, digits, . - _ only.") }
            if ExtensionGallery.byID[newID] != nil { return AgentTools.fail("\(newID) is the id of a gallery extension: choose another (like user.\(n)).") }
            let path = "extensions/" + n + ".js"
            if let other = h.local.first(where: { $0.id == newID }), let p = h.path(of: other.id), p != path {
                return AgentTools.fail("\(p) already has the id \(newID): choose another id, or edit that file.")
            }
            let before: String? = ws.names.contains(path) ? ws.readText(path) : nil
            if before != nil { ws.agentWrite(path, src) } else { ws.applyPythonWrites([path: src]) }
            showChange(path, before: before, after: ws.readText(path))
            let undo = ChatUndo(path: path, before: before)
            guard h.folderTrusted else {
                return AgentResult(text: "Wrote \(path). The folder isn't trusted yet: Idle Pro asks the user (only they can say yes) before its extensions run. When they do, read the report with extensions test id \(newID).", undo: undo)
            }
            // it starts by itself (a new file: the folder is read again; a changed one: auto reload); wait for it
            if before != nil { h.reloadOne(newID) { _ in } }
            let report = await waitForStart(newID, seconds: 4)
            return AgentResult(text: "Wrote \(path).\n" + report, undo: undo)
        case "test":
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id). Installed: " + h.installed.map(\.id).joined(separator: ", ")) }
            let cmd = (input["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !cmd.isEmpty else { return AgentTools.ok(h.testReport(m.id)) }
            guard h.commands.contains(where: { $0.id == cmd && $0.ext == m.id }) else {
                let mine = h.commands.filter { $0.ext == m.id }.map(\.id)
                return AgentTools.fail("\(m.name) has no command \(cmd)." + (mine.isEmpty ? " It registered none." : " Its commands: " + mine.joined(separator: ", ")))
            }
            let errorsBefore = h.errors[m.id]?.count ?? 0
            let rawArgs = (input["args"] as? String ?? "")
            let args: [Any] = rawArgs.isEmpty ? [] : rawArgs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            h.run(command: cmd, args: args)
            // a number, or text ("6"): some clients send what isn't in their copy of the schema as text
            let raw = input["wait"]
            let w: Double = (raw as? NSNumber)?.doubleValue ?? Double((raw as? String ?? "").trimmingCharacters(in: .whitespaces)) ?? 0
            let secs: Double = w > 0 ? min(10, w) : 1.5
            try? await Task.sleep(nanoseconds: UInt64(secs * 1_000_000_000))
            let errs = h.errors[m.id] ?? []
            let new = max(0, errs.count - errorsBefore)
            return AgentTools.ok("Ran \(cmd) and waited \(String(format: "%.1f", secs)) s: " + (new == 0 ? "no new errors." : "\(new) new errors.") + "\n" + h.testReport(m.id))
        case "reload":
            if id.isEmpty {
                h.reload()
                return AgentTools.ok("Extensions reloaded." + (h.folderTrusted || h.local.isEmpty ? "" : " The folder isn't trusted: its extensions wait for the user."))
            }
            guard let m = manifest(id) else { return AgentTools.fail("There is no extension \(id).") }
            h.reloadOne(m.id) { _ in }
            return AgentTools.ok(await waitForStart(m.id, seconds: 4))
        case "auto_reload":
            let v = (input["value"] as? String ?? "").lowercased()
            if v == "on" || v == "true" { h.autoReload = true } else if v == "off" || v == "false" { h.autoReload = false }
            return AgentTools.ok("Auto reload of the folder's extensions: " + (h.autoReload ? "on" : "off") + ".")
        case "errors":
            let target = id.isEmpty ? nil : (manifest(id)?.id ?? id)
            if input["clear"] as? Bool == true {
                h.clearErrors(target)
                return AgentTools.ok("Errors cleared.")
            }
            let list = h.errors.filter { target == nil || $0.key == target }.flatMap { $0.value }.sorted { $0.time < $1.time }
            if list.isEmpty { return AgentTools.ok(target == nil ? "No extension has errors." : "No errors for \(id).") }
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            let out = list.suffix(40).map { e -> String in
                var line = f.string(from: e.time) + " " + (h.manifest(e.ext)?.name ?? e.ext) + " (" + e.ext + ")"
                    + (e.line > 0 ? " line \(e.line)" : "") + ": " + e.text
                if !e.stack.isEmpty { line += "\n    " + e.stack.split(separator: "\n").prefix(4).joined(separator: "\n    ") }
                return line
            }
            return AgentTools.ok(out.joined(separator: "\n"))
        case "status":
            return AgentTools.ok(h.engineReport() + "\nAuto reload of the folder's extensions: " + (h.autoReload ? "on" : "off") + ".")
        case "output":
            let n = input["name"] as? String ?? ""
            guard let text = h.outputText(n) else {
                return AgentTools.fail(h.outputNames.isEmpty ? "No extension has an OUTPUT channel." :
                                       "No channel \"\(n)\". Channels: " + h.outputNames.joined(separator: ", "))
            }
            return AgentTools.ok(text.isEmpty ? "(the channel is empty)" : text)
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // waits (at most `seconds`) until the extension runs and had a moment to activate, then its report
    private func waitForStart(_ id: String, seconds: Double) async -> String {
        let h = ExtensionHost.shared
        let start = Date()
        var seenRunning: Date?
        while Date().timeIntervalSince(start) < seconds {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if h.isRunning(id) {
                if seenRunning == nil { seenRunning = Date() }
                // activate() had 0.8 s to create its views, commands and problems
                if Date().timeIntervalSince(seenRunning!) > 0.8 { break }
            } else if seenRunning != nil || (!(h.errors[id] ?? []).isEmpty && Date().timeIntervalSince(start) > 1.5) {
                break
            }
        }
        return h.testReport(id)
    }

    // MARK: Pet

    private func petTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let h = ExtensionHost.shared
        guard h.pet != nil else { return AgentTools.fail("No pet is shown: install and enable the Pets extension (extensions install idle.pets).") }
        switch action {
        case "say": h.petSay(input["text"] as? String ?? "Hi!")
        case "jump": h.petJumpNow()
        case "react": h.petReact(input["mood"] as? String ?? "happy")
        case "ball": h.petReact("ball")
        case "treat": h.petReact("treat")
        default: return AgentTools.fail("Unknown action \(action).")
        }
        return AgentTools.ok("The pet: \(action).")
    }

    // MARK: Python versions and libraries

    private func pythonTool(_ action: String, _ input: [String: Any]) -> AgentResult {
        let p = PythonStore.shared
        let current = PythonStore.catalog.first { $0.id == SettingsStore.shared.pythonVersion } ?? PythonStore.catalog[0]
        let version = input["version"] as? String ?? ""
        let name = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        switch action {
        case "list":
            let list = PythonStore.catalog.map { v in
                (v.id == current.id ? "• " : "  ") + v.title + " (" + v.id + ") — " + v.note + (p.isInstalled(v) ? ", downloaded" : "")
            }
            return AgentTools.ok("Python versions (• = in use; change it with update_settings python.version):\n" + list.joined(separator: "\n"))
        case "download_version", "delete_version":
            guard let v = PythonStore.catalog.first(where: { $0.id == version }) else { return AgentTools.fail("There is no version \(version).") }
            if action == "download_version" { p.downloadVersion(v) } else { p.deleteVersion(v) }
            return AgentTools.ok((action == "download_version" ? "Downloading " : "Deleted ") + v.title + " (" + v.id + ").")
        case "libraries":
            let pk = p.packages(for: current)
            let d = p.dir(current)
            let shown = PythonStore.popular.filter { pk[$0] != nil }.map { n in "  " + n + (p.isDownloaded(n, pk, d) ? " (downloaded)" : "") }
            return AgentTools.ok("\(pk.count) libraries in the catalog of \(current.title). Popular:\n" + shown.joined(separator: "\n"))
        case "download_library":
            guard !name.isEmpty else { return AgentTools.fail("Give the name.") }
            p.downloadPackage(name)
            return AgentTools.ok("Downloading \(name) for offline use.")
        case "delete_library":
            p.deletePackage(name)
            return AgentTools.ok("Deleted \(name).")
        case "pip":
            let l = p.pip.map { $0.name + " " + $0.version }
            return AgentTools.ok(l.isEmpty ? "No pip packages." : l.joined(separator: "\n"))
        case "delete_pip":
            p.deletePip(name)
            return AgentTools.ok("Deleted \(name).")
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }

    // MARK: Local history

    private func historyTool(_ action: String, _ input: [String: Any], ws: Workspace) -> AgentResult {
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        guard ws.names.contains(path) else { return AgentTools.fail("There is no file \(path).") }
        let list = LocalHistory.shared.entries(ws.fileKey(path))
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        switch action {
        case "list":
            let l = list.enumerated().map { i, e in "[\(i)] " + f.string(from: e.date) + " — " + e.source + " (\(e.text.components(separatedBy: "\n").count) lines)" }
            return AgentTools.ok(l.isEmpty ? "No local history for \(path)." : l.joined(separator: "\n"))
        case "read", "restore":
            guard let i = input["index"] as? Int, list.indices.contains(i) else { return AgentTools.fail("Give an index from local_history list.") }
            let e = list[i]
            if action == "read" { return AgentTools.ok(String(e.text.prefix(120_000))) }
            let before = ws.readText(path)
            ws.agentWrite(path, e.text)
            showChange(path, before: before, after: e.text)
            return AgentResult(text: "Restored \(path) to the version of " + f.string(from: e.date) + ".", undo: ChatUndo(path: path, before: before))
        default:
            return AgentTools.fail("Unknown action \(action).")
        }
    }
}
