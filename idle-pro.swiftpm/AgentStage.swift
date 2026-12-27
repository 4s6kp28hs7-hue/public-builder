import UIKit

// MARK: - Full pointer: the actions that change a setting or the layout (26 Dec, asked by Tommaso)
// Before, a setting changed with nothing to see, or the pointer went on an icon that wasn't used. Now the window with
// that setting opens (Customize Layout, or Settings on its page), the pointer goes on the row, the tool makes its change
// and the window closes. The pointer really taps the icon that opens and the ✕ that closes; the row is changed by the tool,
// so there it has no ring. If another window is open, or the icon isn't in sight, nothing opens.

@MainActor
enum AgentStage {
    private static var close: String?            // the ✕ of the window opened here

    // MARK: What covers the workbench (26 Dec, asked by Tommaso)
    // Settings, About, a menu… left open by the user: the AI worked behind them and nothing could be seen. They close when
    // the AI starts something that shows in the workbench, whatever its pointer. Never the windows where something would be
    // lost or that wait for the user (questions, forms, the changes proposed), the AI panel (it has Stop), and not while the
    // user is typing in a field.

    private static let covers: Set<String> = ["settings.close", "about.close", "howto.close", "customizeLayout.close",
                                              "clipboard.close", "focus.close", "interpreter.close", "extension.close", "menu.close"]
    private static let inWorkbench: Set<String> = ["open_file", "write_file", "edit_file", "delete_file", "rename_file",
                                                   "create_folder", "folder", "local_history", "pdf", "run_file", "run_python", "terminal_run",
                                                   "terminals", "tests", "debug", "editor", "search_files", "git", "layout", "run_command",
                                                   "notebook_edit", "notebook_run", "browser_open", "browser_run_js",
                                                   "browser_manage", "browser_devtools", "live_preview", "visualize", "remote"]
    private static let reads: Set<String> = ["read_file", "notebook_read"]          // only Full shows them

    static func clear(_ name: String, _ input: [String: Any]) async {
        guard UIApplication.shared.applicationState == .active, let w = AgentUI.targetWindow(),
              w.rootViewController?.presentedViewController == nil else { return }
        let full = AICursor.current == .full
        var keep: Set<String> = []
        switch name {
        case "tap_element", "long_press", "type_text":
            // only for a control that is under the window
            let id = (input["element"] as? String ?? input["target"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, AgentUI.shared.isCovered(id, in: w) else { return }
        case "layout" where full && layoutRow(input["action"] as? String ?? "", input["value"] as? String ?? "") != nil:
            keep = ["customizeLayout.close"]
        default:
            guard inWorkbench.contains(name) || (full && reads.contains(name)) else { return }
        }
        for _ in 0..<3 {
            let open = AgentUI.shared.items(in: w).filter { covers.contains($0.info.id) && !keep.contains($0.info.id) && $0.info.enabled }
            // the ✕ if there is one, or the window itself
            guard let it = open.first(where: { $0.info.role != "window" }) ?? open.first, let act = it.info.action else { return }
            if AgentUI.firstResponder(in: w) is UITextField { return }
            if full, it.info.role != "window", it.info.id != "menu.close" {
                guard await press(it.info.id, w, { true }) else { return }
            } else {
                act()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    // MARK: Opening and closing

    // the next action, or an error: at once, without the pointer
    static func finish() async {
        guard let id = close else { return }
        close = nil
        guard let w = AgentUI.targetWindow(), let it = item(id, w) else { return }
        it.info.action?()
        try? await Task.sleep(nanoseconds: 250_000_000)
    }

    // a moment to see the change, then the pointer goes on ✕; current: no other action started in the meantime
    static func finishSlowly(_ current: @escaping @MainActor () -> Bool) {
        guard let id = close else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard current(), close == id, let w = AgentUI.targetWindow() else { return }
            _ = await press(id, w) { current() && close == id }
            if current() { close = nil }
        }
    }

    // MARK: What is shown

    // true: the pointer is on the control that changes
    static func show(_ name: String, _ input: [String: Any], _ w: UIWindow) async -> Bool {
        switch name {
        case "layout":
            guard let row = layoutRow(input["action"] as? String ?? "", input["value"] as? String ?? "") else { return false }
            return await inLayout([row], w)
        case "update_settings":
            var keys = input["settings"] as? [String: Any] ?? [:]
            if keys.isEmpty { keys = input.filter { $0.key.contains(".") } }
            let sorted = keys.keys.sorted()
            let rows = sorted.compactMap { settingRow($0, keys[$0]) }
            if !rows.isEmpty { return await inLayout(Array(rows.prefix(3)), w) }
            let places = sorted.compactMap { page($0, keys[$0]) }
            guard let first = places.first else { return false }
            return await inSettings(first.0, places.filter { $0.0 == first.0 }.prefix(3).map(\.1), w)
        default:
            return false
        }
    }

    private static func inLayout(_ rows: [String], _ w: UIWindow) async -> Bool {
        if item("customizeLayout." + rows[0], w) == nil {
            guard item("title.customizeLayout", w) != nil, await press("title.customizeLayout", w, { true }) else { return false }
            close = "customizeLayout.close"
        }
        var shown = false
        for r in rows { if await point("customizeLayout." + r, w) { shown = true } }
        return shown
    }

    private static func inSettings(_ section: SettingsSection, _ ids: [String], _ w: UIWindow) async -> Bool {
        let tab = "settings.section:" + section.rawValue
        if item(tab, w) == nil {
            guard item("activity.settings", w) != nil, await press("activity.settings", w, { true }) else { return false }
            close = "settings.close"
        }
        if let t = item(tab, w), !t.info.selected { _ = await press(tab, w) { true } }
        var shown = false
        for id in ids { if await point(id, w) { shown = true } }
        return shown
    }

    // MARK: The pointer

    private static func item(_ id: String, _ w: UIWindow) -> AgentUI.Item? {
        let all = AgentUI.shared.items(in: w).filter { $0.info.id == id }
        return all.first { $0.info.role != "window" } ?? all.first
    }

    // goes on a control and taps it; go: still wanted when the pointer has arrived
    private static func press(_ id: String, _ w: UIWindow, _ go: @MainActor () -> Bool) async -> Bool {
        guard let it = item(id, w), it.info.enabled, let act = it.info.action else { return false }
        let p = CGPoint(x: it.frame.width > 180 ? it.frame.minX + 90 : it.frame.midX, y: it.frame.midY)
        await AgentPointer.shared.move(to: p, in: w, on: it.view)
        guard go(), !ClaudeActivity.shared.halted else { return false }
        AgentPointer.shared.tap(at: p, in: w, on: it.view)
        act()
        try? await Task.sleep(nanoseconds: 300_000_000)
        return true
    }

    // scrolls to a control and goes on it
    private static func point(_ id: String, _ w: UIWindow) async -> Bool {
        AgentUI.shared.scrollInto(id, w)
        guard let it = await AgentShow.appears([id], w) else { return false }
        let f = it.frame
        await AgentPointer.shared.move(to: CGPoint(x: f.width > 120 ? f.minX + 90 : f.midX, y: f.midY), in: w, on: it.view)
        return true
    }

    // MARK: Which control

    private static func layoutRow(_ action: String, _ value: String) -> String? {
        switch action {
        case "side_bar_position": return "side:" + value
        case "panel_position": return "position:" + value
        case "align_panel": return "align:" + value
        case "centered": return "centered"
        default: return nil
        }
    }

    // the settings that are rows of Customize Layout
    private static func settingRow(_ key: String, _ value: Any?) -> String? {
        let v = value as? String ?? ""
        switch key {
        case "workbench.sideBar.location": return "side:" + v
        case "workbench.panel.defaultLocation": return "position:" + v
        case "idle.panel.alignment": return "align:" + v
        case "idle.quickInput.position": return "quickInput:" + v
        case "idle.centeredLayout.enabled": return "centered"
        case "window.density.editorTabHeight": return "compactTabs"
        case "idle.density.listsAndBars": return "compactBars"
        case "window.menuBarVisibility": return "menuBar"
        case "workbench.activityBar.visible": return "activityBar"
        case "workbench.statusBar.visible": return "statusBar"
        default: return nil
        }
    }

    private static func page(_ key: String, _ value: Any?) -> (SettingsSection, String)? {
        let v = value as? String ?? ""
        switch key {
        case "workbench.colorTheme": return (.appearance, "settings.theme:" + v)
        case "workbench.syntaxColors": return (.appearance, "settings.syntax:" + v)
        case "workbench.accentColor": return (.appearance, "settings.accentHex")
        case "idle.homeIcon.followsAccent": return (.appearance, "settings.homeIconFollows")
        case "workbench.layout.modern": return (.layout, "settings.modernLayout")
        case "idle.terminal.keyBar": return (.layout, "settings.terminalKeyBar")
        case "terminal.hideWhileTyping": return (.layout, "settings.hideTerminalWhileTyping")
        case "editor.fontSize": return (.editor, "settings.fontSize.increase")
        case "editor.minimap.enabled": return (.editor, "settings.minimap")
        case "editor.stickyScroll.enabled": return (.editor, "settings.stickyScroll")
        case "editor.bracketPairColorization.enabled": return (.editor, "settings.bracketColors")
        case "editor.guides.indentation": return (.editor, "settings.indentGuides")
        case "editor.quickSuggestions": return (.editor, "settings.autocompleteEnabled")
        case "idle.inlineProblems.enabled": return (.editor, "settings.inlineProblems")
        case "idle.explorer.sortOrder": return (.editor, "settings.explorerSort")
        case "idle.undoDelete.enabled": return (.editor, "settings.undoDelete")
        case "idle.undoDelete.seconds": return (.editor, "settings.undoSeconds")
        case "idle.clipboard.enabled": return (.editor, "settings.clipboardHistory")
        case "idle.clipboard.items": return (.editor, "settings.clipboardItems")
        case "idle.visualize.enabled": return (.editor, "settings.vizEnabled")
        case "idle.cheatSheet.enabled": return (.editor, "settings.cheatEnabled")
        case "editor.inlineSuggest.enabled": return (.ai, "settings.inlineSuggest")
        case "idle.inlineSuggest.model": return (.ai, "settings.inlineModel")
        case "idle.ai.cursor": return (.ai, "settings.aiCursor." + v)
        case "python.version": return (.languages, "settings.python:" + v + "/use")
        case "idle.icons.files": return (.icons, "settings.icons.pack." + v)
        case "idle.icons.folders": return (.icons, "settings.icons.folders")
        default: return nil
        }
    }
}

extension AgentUI {
    // a control that is drawn but scrolled away: in the middle of its scroll view
    func scrollInto(_ id: String, _ w: UIWindow) {
        guard let v = anchorView(id, in: w) else { return }
        var x = v.superview
        while let c = x, !(c is UIScrollView && (c as? UIScrollView)?.isScrollEnabled == true) { x = c.superview }
        guard let s = x as? UIScrollView else { return }
        let r = v.convert(v.bounds, to: s)
        if s.bounds.insetBy(dx: 0, dy: 20).contains(CGPoint(x: s.bounds.midX, y: r.midY)) { return }
        let least = -s.adjustedContentInset.top
        let most = max(least, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height)
        s.setContentOffset(CGPoint(x: s.contentOffset.x, y: min(max(least, r.midY - s.bounds.height / 2), most)), animated: true)
    }
}
