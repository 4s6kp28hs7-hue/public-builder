import SwiftUI
import UIKit

// MARK: - How visible the AI is at work (23 Dec, asked by Tommaso)
// Three levels of the pointer: off (never on screen), default (it moves when the AI taps, types or drags, as always),
// full (also the tools that work without touching the interface are shown: the pointer goes to the file, the line, the
// terminal, the view they act on, with a trail, a glow and what the AI is doing). What the tools do and answer is the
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
        case .full: return "Every action is shown when possible: the pointer goes to the file, the line, the terminal or the view the AI is working on. Each action takes about half a second more."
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
        guard AICursor.current == .full, !own.contains(name), let w = AgentUI.targetWindow(),
              UIApplication.shared.applicationState == .active else { return }
        let path = AgentTools.cleanPath(input["path"] as? String ?? "")
        // a change in the file on screen: straight to the lines
        if name == "edit_file", let ws = ws, ws.activeName == path, let old = input["old_text"] as? String,
           let n = line(of: old, in: ws.content(of: path)), let r = codeRect(n...n, editor, w) {
            await go(to: CGPoint(x: r.minX + 8, y: r.midY), r, w)
            return
        }
        let list = AgentUI.shared.items(in: w)
        for id in places(name, input, path, ws) {
            guard let it = list.first(where: { $0.info.id == id }) else { continue }
            let f = it.frame
            // on a row or a field near its start, on a button in the middle
            let p = CGPoint(x: f.width > 120 ? f.minX + min(90, f.width / 2) : f.midX, y: f.height > 80 ? f.minY + 40 : f.midY)
            await go(to: p, f.height > 200 ? nil : f, w)
            return
        }
    }

    private static func go(to p: CGPoint, _ around: CGRect?, _ w: UIWindow) async {
        await AgentPointer.shared.move(to: p, in: w)
        if let r = around { AgentPointer.shared.spotlight(r, in: w) }
        AgentPointer.shared.tap(at: p, in: w)
    }

    // MARK: After the action: what changed (it doesn't hold the answer)

    static func after(_ name: String, _ path: String, _ ws: Workspace?, _ editor: EditorController?) {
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
                AgentPointer.shared.spotlight(r, in: w)
                await AgentPointer.shared.move(to: CGPoint(x: r.minX + 8, y: r.minY + min(10, r.height / 2)), in: w)
                guard mine == turn, r.height > 30 else { return }
                await AgentPointer.shared.move(to: CGPoint(x: min(r.minX + 160, r.maxX - 20), y: r.maxY - 10), in: w)
            }
        case "run_file", "run_python", "terminal_run", "tests":
            Task { @MainActor in
                guard let it = AgentUI.shared.items(in: w).first(where: {
                    $0.info.id == (name == "tests" ? "panel.tab:testResults" : "terminal.input")
                }) else { return }
                guard mine == turn else { return }
                await AgentPointer.shared.move(to: CGPoint(x: it.frame.minX + min(90, it.frame.width / 2), y: it.frame.midY), in: w)
            }
        case "app_screenshot":
            AgentPointer.shared.sweep(in: w)
        default:
            break
        }
    }

    // MARK: Where

    // the controls that stand for an action, the best first (the first on screen is used)
    private static func places(_ name: String, _ input: [String: Any], _ path: String, _ ws: Workspace?) -> [String] {
        let action = input["action"] as? String ?? ""
        let value = input["value"] as? String ?? ""
        switch name {
        case "read_file", "open_file", "write_file", "edit_file", "delete_file", "rename_file", "local_history", "pdf",
             "notebook_read", "notebook_edit", "notebook_run":
            return file(path, ws)
        case "create_folder", "folder", "list_files":
            return file(path, ws) + ["explorer.section", "activity.explorer"]
        case "get_open_file", "editor":
            return (ws?.activeName).map { ["editor.code:" + $0, "editor.tab:" + $0] } ?? []
        case "run_file":
            return (path.isEmpty || ws?.activeName == path ? ["editor.run"] : []) + file(path, ws)
        case "visualize": return ["editor.run"]
        case "run_python", "terminal_run", "get_terminal", "terminals": return ["terminal.input", "panel.tab:terminal", "title.togglePanel"]
        case "get_output": return ["panel.tab:output", "title.togglePanel"]
        case "get_problems": return ["panel.tab:problems", "status.problems"]
        case "search_files": return ["search.query", "activity.search"]
        case "git": return ["scm.commit", "activity.scm", "status.branch"]
        case "extensions": return ["activity.extensions"]
        case "tests": return ["testing.runAll", "activity.testing"]
        case "debug": return [debugButton(action), "activity.debug"]
        case "live_share": return ["activity.liveShare"]
        case "remote": return ["status.remote"]
        case "live_preview": return ["editor.preview"]
        case "python_env": return ["status.interpreter"]
        case "profiles": return ["activity.accounts"]
        case "notifications": return ["status.notifications"]
        case "focus": return ["title.focus"]
        case "pet": return ["pet"]
        case "get_settings", "update_settings", "keybindings", "theme": return ["activity.settings"]
        case "run_command", "list_commands": return ["title.commandCenter"]
        case "layout":
            switch action {
            case "view": return ["activity." + value]
            case "hide_side_bar": return ["title.toggleSideBar"]
            case "panel": return ["panel.tab:" + value, "title.togglePanel"]
            case "hide_panel", "maximize_panel": return ["panel.hide", "title.togglePanel"]
            case "right": return ["title.toggleSecondarySideBar"]
            default: return ["title.customizeLayout"]
            }
        default:
            return name.hasPrefix("browser_") ? ["browser.address", "title.browser"] : []
        }
    }

    // a file: its row in Explorer, its tab, or the closed folder it is in
    private static func file(_ path: String, _ ws: Workspace?) -> [String] {
        guard !path.isEmpty else { return ["activity.explorer"] }
        var out = ["explorer.file:" + path, "explorer.folder:" + path, "editor.tab:" + path]
        var up = Workspace.parent(path)
        while !up.isEmpty {
            out.append("explorer.folder:" + up)
            up = Workspace.parent(up)
        }
        return out + ["activity.explorer"]
    }

    private static func debugButton(_ action: String) -> String {
        switch action {
        case "step_over": return "debug.stepOver"
        case "step_into": return "debug.stepInto"
        case "step_out": return "debug.stepOut"
        case "step_back": return "debug.stepBack"
        case "continue": return "debug.continue"
        case "stop": return "debug.stop"
        default: return "editor.run"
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
