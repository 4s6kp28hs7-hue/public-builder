import SwiftUI
import UIKit

// MARK: - How visible the AI is at work (23 Dec, asked by Tommaso)
// Three levels of the pointer: off (never on screen), default (it moves when the AI taps, types or drags, as always),
// full (also the tools that work without touching the interface are shown: the pointer goes to the file, the line, the
// terminal they act on, with a glow; a file that isn't in sight is shown in Explorer first). The ring of a tap is drawn only where the AI really taps. What the tools do and answer is the
// same in the three levels: full only waits for the pointer to arrive (about half a second for each action).

enum AICursor: String, CaseIterable, Identifiable {
    case off, normal = "default", full
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .normal: return "Default"
        case .full: return "Full"
        }
    }

    var detail: String {
        switch self {
        case .off: return "The pointer of the AI is never shown."
        case .normal: return "The pointer appears when the AI taps, types or drags in the app."
        case .full: return "Every action is shown when possible: the pointer goes to the file, the line or the terminal the AI is working on. Explorer opens to show the file, Settings or Customize Layout to show what changes. Each action takes a little longer."
        }
    }

    static var current: AICursor { SettingsStore.shared.aiCursor }
}

@MainActor
enum AgentShow {
    private static var turn = 0          // an action that starts takes the pointer from the end of the one before

    // the tools that move the pointer by themselves
    private static let own: Set<String> = ["tap_element", "tap_point", "type_text", "press_key", "long_press", "drag", "scroll",
                                           "press_shortcut", "wait_for", "set_plan"]

    // MARK: Before the action: the pointer goes where it happens

    static func before(_ name: String, _ input: [String: Any], _ ws: Workspace?, _ editor: EditorController?) async {
        turn += 1
        await AgentStage.finish()
        await AgentStage.clear(name, input)
        guard AICursor.current == .full, !own.contains(name), let w = AgentUI.targetWindow(),
              UIApplication.shared.applicationState == .active else { return }
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        // a setting, the position of a bar: its window opens and the pointer goes on the row (AgentStage.swift)
        if await AgentStage.show(name, input, w) { return }
        // a command of the palette: its name for a moment, like the keys of press_shortcut
        if name == "run_command", let c = input["command"] as? String, !c.isEmpty { AgentOverlay.shared.showKeys(c, in: w) }
        // the code at a line: the pointer goes there after, when the line is in sight
        if name == "editor" || name == "open_file", input["line"] != nil, path.isEmpty || ws?.activeName == path { return }
        // a change in the file on screen: straight to the lines
        if name == "edit_file", let ws = ws, ws.activeName == path, let old = input["old_text"] as? String,
           let n = line(of: old, in: ws.content(of: path)), let r = codeRect(n...n, editor, w) {
            await AgentPointer.shared.move(to: CGPoint(x: r.minX + 8, y: r.midY), in: w, on: editor?.textView)
            return
        }
        // the changes and the commit are in Source Control: its view opens first (a hidden side bar stays hidden)
        if name == "git", ["commit", "stage", "unstage", "discard", "stash", "stash_apply", "stash_pop", "stash_drop", "undo_commit"].contains(input["action"] as? String ?? ""),
           ws?.showSide?(.scm, true) == true { _ = await open("activity.scm", .scm, ws, w) }
        if let it = visible(places(name, input, path, ws), w, anyTab: name == "layout") { await go(it, w); return }
        // what the AI works on isn't in sight: it is shown first, then the pointer goes there (24 Dec, chosen by Tommaso).
        // The pointer never stops on an icon that only stands for something: if nothing can be shown it leaves (26 Dec:
        // it stayed where it was, and seemed to work there)
        if fileTools.contains(name), let ws = ws, let place = row(of: path, ws) {
            await showFile(place, ws, w)
        } else if name == "app_screenshot" || name == "get_ui_tree" {
            return          // it only looks: the pointer stays where the last action was
        } else if name == "extensions", ["install", "uninstall", "enable", "disable"].contains(input["action"] as? String ?? "") {
            let id = "extension:" + (input["id"] as? String ?? "")
            guard ws?.showSide?(.extensions, true) == true, await open("activity.extensions", .extensions, ws, w) else { return }
            if let it = await appears([id], w) { await go(it, w) }
        } else {
            AgentPointer.shared.hide()
        }
    }

    private static let fileTools: Set<String> = ["read_file", "open_file", "write_file", "edit_file", "delete_file", "rename_file",
                                                 "create_folder", "folder", "local_history", "pdf", "run_file",
                                                 "notebook_read", "notebook_edit", "notebook_run"]

    private static func visible(_ ids: [String], _ w: UIWindow, anyTab: Bool = false) -> AgentUI.Item? {
        guard !ids.isEmpty else { return nil }
        let list = AgentUI.shared.items(in: w)
        for id in ids {
            // the tab of a panel stands for its content only when it is the one shown
            if let it = list.first(where: { $0.info.id == id && (anyTab || !id.hasPrefix("panel.tab:") || $0.info.selected) }) { return it }
        }
        return nil
    }

    // on a row or a field near its start, on a button in the middle; only moved there: no ring, because nothing is tapped
    private static func go(_ it: AgentUI.Item, _ w: UIWindow) async {
        let f = it.frame
        let p = CGPoint(x: f.width > 120 ? f.minX + min(90, f.width / 2) : f.midX, y: f.height > 80 ? f.minY + 40 : f.midY)
        await AgentPointer.shared.move(to: p, in: w, on: it.view)
    }

    // the row of Explorer for a path: itself, or the folder where it will be created
    private static func row(of path: String, _ ws: Workspace) -> String? {
        var p = path
        while !p.isEmpty {
            if ws.isListed(p) || ws.folders.contains(p) { return p }
            p = Workspace.parent(p)
        }
        return nil
    }

    // Explorer opens its folders up to the file and scrolls to it. From another view the pointer really taps the icon
    // of Explorer. A hidden side bar stays hidden, and so does Explorer while the debugger is in use.
    private static func showFile(_ path: String, _ ws: Workspace, _ w: UIWindow) async {
        guard ws.showSide?(.explorer, true) == true, await open("activity.explorer", .explorer, ws, w) else { return }
        _ = ws.showSide?(.explorer, false)          // also opens its section, if it was closed
        ws.reveal(path)
        ws.revealRow = Workspace.RevealRow(path: path)
        if let it = await appears(["explorer.file:" + path, "explorer.folder:" + path], w) { await go(it, w) }
    }

    // a view of the side bar: already there, or opened with a tap on its icon
    private static func open(_ icon: String, _ v: SideView, _ ws: Workspace?, _ w: UIWindow) async -> Bool {
        if AgentUI.shared.items(in: w).contains(where: { $0.info.id == icon && $0.info.selected }) { return true }
        guard let it = visible([icon], w) else { return false }        // under a window or a menu: nothing moves
        let p = CGPoint(x: it.frame.midX, y: it.frame.midY)
        await AgentPointer.shared.move(to: p, in: w, on: it.view)
        AgentPointer.shared.tap(at: p, in: w, on: it.view)
        _ = ws?.showSide?(v, false)
        try? await Task.sleep(nanoseconds: 200_000_000)
        return true
    }

    // a control that is about to be drawn: up to half a second, and until it stops moving
    static func appears(_ ids: [String], _ w: UIWindow) async -> AgentUI.Item? {
        var last: CGRect?
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard let it = visible(ids, w) else { last = nil; continue }
            if let l = last, abs(l.midY - it.frame.midY) < 1, abs(l.midX - it.frame.midX) < 1 { return it }
            last = it.frame
        }
        return last == nil ? nil : visible(ids, w)
    }

    // MARK: After the action: what changed (it doesn't hold the answer)

    static func after(_ name: String, _ input: [String: Any], _ ws: Workspace?, _ editor: EditorController?) {
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        let started = turn
        AgentStage.finishSlowly { started == turn }
        guard AICursor.current == .full, let w = AgentUI.targetWindow(), UIApplication.shared.applicationState == .active else { return }
        let mine = turn
        let lines = ClaudeActivity.shared.lines
        switch name {
        case "edit_file", "write_file":
            guard let lines = lines else { return }
            Task { @MainActor in
                // the editor opens the file and scrolls to the change first
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard mine == turn, ws?.activeName == path, let r = codeRect(lines, editor, w) else { return }
                await AgentPointer.shared.move(to: CGPoint(x: r.minX + 8, y: r.minY + min(10, r.height / 2)), in: w, on: editor?.textView)
                guard mine == turn, r.height > 30 else { return }
                await AgentPointer.shared.move(to: CGPoint(x: min(r.minX + 160, r.maxX - 20), y: r.maxY - 10), in: w, on: editor?.textView)
            }
        case "run_file", "run_python", "terminal_run", "tests":
            Task { @MainActor in
                guard let it = AgentUI.shared.items(in: w).first(where: {
                    $0.info.id == (name == "tests" ? "panel.tab:testResults" : "terminal.input")
                }) else { return }
                guard mine == turn else { return }
                await AgentPointer.shared.move(to: CGPoint(x: it.frame.minX + min(90, it.frame.width / 2), y: it.frame.midY), in: w, on: it.view)
            }
        case "editor", "open_file":
            guard let n = input["line"] as? Int, n > 0 else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard mine == turn, path.isEmpty || ws?.activeName == path, let r = codeRect(n...n, editor, w) else { return }
                await AgentPointer.shared.move(to: CGPoint(x: r.minX + 8, y: r.midY), in: w, on: editor?.textView)
            }
        case "layout":
            // where the tab or the group is now
            let ids: [String]
            switch input["action"] as? String ?? "" {
            case "split", "layout": ids = ["editor.tabs.4", "editor.tabs.3", "editor.tabs.2", "editor.tabs.1"]
            case "move_tab": ids = ["editor.tab:" + path]
            default: return
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard mine == turn, let it = visible(ids, w) else { return }
                await go(it, w)
            }
        case "app_screenshot":
            AgentPointer.shared.sweep(in: w)
        default:
            break
        }
    }

    // MARK: Where

    // where an action happens, the best first (the first on screen is used). Only what the action really uses:
    // a file, the code, the terminal, or the button that does the same thing
    private static func places(_ name: String, _ input: [String: Any], _ path: String, _ ws: Workspace?) -> [String] {
        let action = input["action"] as? String ?? ""
        let value = input["value"] as? String ?? ""
        switch name {
        case "read_file", "open_file", "write_file", "edit_file", "delete_file", "rename_file", "local_history", "pdf",
             "notebook_read", "notebook_edit", "notebook_run", "create_folder", "folder":
            return file(path)
        case "list_files": return ["explorer.section"]
        case "get_open_file", "editor":
            return (ws?.activeName).map { ["editor.code:" + $0, "editor.tab:" + $0] } ?? []
        case "run_file":
            return (path.isEmpty || ws?.activeName == path ? ["editor.run"] : []) + file(path)
        case "visualize": return ["editor.run"]
        case "run_python", "terminal_run", "get_terminal", "terminals": return ["terminal.input", "panel.tab:terminal"]
        case "get_output": return ["panel.tab:output"]
        case "get_problems": return ["panel.tab:problems"]
        case "search_files": return ["search.query"]
        case "git":
            switch action {
            case "commit": return ["scm.commitButton"]
            case "sync", "pull", "push": return ["scm.syncButton", "scm.sync", "status.sync"]
            case "checkout", "create_branch", "delete_branch", "merge", "branches": return ["status.branch"]
            case "stash", "stashes", "stash_apply", "stash_pop", "stash_drop", "undo_commit": return ["menu:scm.more"]
            case "stage", "unstage", "discard":
                let list = (input["paths"] as? String ?? "").split(separator: ",").map { AgentTools.cleanPath(String($0)) }
                let end = action == "discard" ? "" : "/" + action
                return list.map { "scm.change:" + $0 + end }
            case "status": return ["section:changes"]
            case "history", "commit_files": return ["section:graph"]
            default: return []
            }
        case "extensions": return (input["id"] as? String).map { ["extension:" + $0] } ?? []
        case "tests": return ["testing.runAll"]
        case "debug": return debugButton(action).map { [$0] } ?? []
        case "live_preview": return ["editor.preview"]
        case "pet": return ["pet"]
        case "layout":
            switch action {
            case "view": return ["activity." + value]
            case "hide_side_bar": return ["title.toggleSideBar"]
            case "panel": return ["panel.tab:" + value, "title.togglePanel"]
            case "hide_panel": return ["panel.hide"]
            case "maximize_panel": return ["panel.maximize"]
            case "right": return ["title.toggleSecondarySideBar"]
            case "close_tab": return ["editor.tab:" + path + "/close", "editor.tab:" + path]
            case "move_tab": return ["editor.tab:" + path]
            case "close_group": return (input["group"] as? Int).map { ["editor.tabs.\($0 + 1)"] } ?? []
            default: return []
            }
        default:
            return name.hasPrefix("browser_") ? ["browser.address"] : []
        }
    }

    // a file: its row in Explorer or its tab
    private static func file(_ path: String) -> [String] {
        path.isEmpty ? [] : ["explorer.file:" + path, "explorer.folder:" + path, "editor.tab:" + path]
    }

    private static func debugButton(_ action: String) -> String? {
        switch action {
        case "step_over": return "debug.stepOver"
        case "step_into": return "debug.stepInto"
        case "step_out": return "debug.stepOut"
        case "step_back": return "debug.stepBack"
        case "continue": return "debug.continue"
        case "stop": return "debug.stop"
        case "start": return "editor.run"
        default: return nil
        }
    }

    private static func line(of text: String, in all: String) -> Int? {
        guard !text.isEmpty, let r = all.range(of: text) else { return nil }
        return all[..<r.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    // some lines of the code on screen, in the window (nil: they aren't in sight)
    private static func codeRect(_ lines: ClosedRange<Int>, _ editor: EditorController?, _ w: UIWindow) -> CGRect? {
        guard let tv = editor?.textView as? CodeTextView, tv.window === w,
              let a = tv.lineRect(lines.lowerBound) else { return nil }
        let b = tv.lineRect(lines.upperBound) ?? a
        let all = a.union(b).offsetBy(dx: tv.textContainerInset.left, dy: tv.textContainerInset.top)
        let r = tv.convert(all, to: w).intersection(tv.convert(tv.bounds, to: w))
        return r.isNull || r.height < 6 || r.width < 20 ? nil : r
    }
}

// MARK: - The choice: Settings › AI, and the panel of the connector

struct AICursorPicker: View {
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                ForEach(AICursor.allCases) { c in option(c) }
            }
            .background(VS.input, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(VS.inputBorder, lineWidth: 1))
            Text(settings.aiCursor.detail).font(.system(size: 11)).foregroundStyle(VS.descFg)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func option(_ c: AICursor) -> some View {
        let on = settings.aiCursor == c
        return Button { settings.aiCursor = c } label: {
            Text(c.title).font(.system(size: 13)).foregroundStyle(on ? Color.white : VS.fg)
                .frame(maxWidth: .infinity).frame(height: 26)
                .background(on ? VS.accent : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("settings.aiCursor." + c.rawValue, "AI pointer: " + c.title, role: "option", selected: on) { settings.aiCursor = c }
    }
}
