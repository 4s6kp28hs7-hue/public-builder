import SwiftUI

// MARK: - settings.json (Preferences: Open User Settings (JSON))
// The settings as text, with VS Code's names where they exist. Saving applies them.

enum SettingsJSON {

    private static func themeName(_ id: String) -> String { AppBackground.all.first { $0.id == id }?.name ?? id }
    private static func themeID(_ name: String) -> String? {
        AppBackground.all.first { $0.name.lowercased() == name.lowercased() || $0.id == name }?.id
    }
    private static func syntaxName(_ id: String) -> String { SyntaxTheme.all.first { $0.id == id }?.name ?? id }
    private static func syntaxID(_ name: String) -> String? {
        SyntaxTheme.all.first { $0.name.lowercased() == name.lowercased() || $0.id == name }?.id
    }

    static func export() -> String {
        let s = SettingsStore.shared
        func q(_ v: String) -> String { "\"\(v.replacingOccurrences(of: "\"", with: "\\\""))\"" }
        func b(_ v: Bool) -> String { v ? "true" : "false" }
        let rows: [(String, String)] = [
            ("workbench.colorTheme", q(themeName(s.backgroundID))),
            ("workbench.syntaxColors", q(syntaxName(s.syntaxThemeID))),
            ("workbench.accentColor", q(Hex.string(s.accentHex))),
            ("idle.homeIcon.followsAccent", b(s.homeIconFollows)),
            ("workbench.layout.modern", b(s.modernLayout)),
            ("editor.fontSize", String(Int(s.editorFontSize))),
            ("editor.minimap.enabled", b(s.minimap)),
            ("editor.stickyScroll.enabled", b(s.stickyScroll)),
            ("editor.bracketPairColorization.enabled", b(s.bracketColors)),
            ("idle.inlineProblems.enabled", b(s.inlineProblems)),
            ("editor.inlineSuggest.enabled", b(s.inlineSuggest)),
            ("idle.inlineSuggest.model", q(s.inlineModel.isEmpty ? "auto" : s.inlineModel)),
            ("idle.explorer.sortOrder", q(s.explorerSort.rawValue)),
            ("idle.undoDelete.enabled", b(s.undoDelete)),
            ("idle.undoDelete.seconds", String(s.undoSeconds)),
            ("idle.clipboard.enabled", b(s.clipboardHistory)),
            ("idle.clipboard.items", String(s.clipboardItems)),
            ("window.menuBarVisibility", s.showMenuBar ? "\"classic\"" : "\"compact\""),
            ("workbench.activityBar.visible", b(s.showActivityBar)),
            ("workbench.statusBar.visible", b(s.showStatusBar)),
            ("workbench.sideBar.location", s.sideBarRight ? "\"right\"" : "\"left\""),
            ("workbench.panel.defaultLocation", q(s.panelPosition.rawValue)),
            ("idle.panel.alignment", q(s.panelAlignment.rawValue)),
            ("idle.centeredLayout.enabled", b(s.centeredLayout)),
            ("window.density.editorTabHeight", s.compactTabs ? "\"compact\"" : "\"default\""),
            ("idle.density.listsAndBars", s.compactBars ? "\"compact\"" : "\"default\""),
            ("idle.quickInput.position", s.quickInputCenter ? "\"center\"" : "\"top\""),
            ("editor.guides.indentation", b(s.indentGuides)),
            ("editor.quickSuggestions", b(s.autocompleteEnabled)),
            ("terminal.hideWhileTyping", b(s.hideTerminalWhileTyping)),
            ("idle.terminal.keyBar", q(s.terminalKeyBar.rawValue)),
            ("python.version", q(s.pythonVersion)),
            ("idle.visualize.enabled", b(s.vizEnabled)),
            ("idle.ai.cursor", q(s.aiCursor.rawValue)),
            ("idle.cheatSheet.enabled", b(s.cheatEnabled))
        ]
        // the icons of the files: "custom" = the picture chosen by the user in Settings › Icons
        let icons = s.fileIcons
        let ownLines: [String] = icons.types.keys.sorted().map { k in "        " + q(k) + ": " + q(icons.types[k] ?? "") }
        let own: String = ownLines.isEmpty ? "{}" : "{\n" + ownLines.joined(separator: ",\n") + "\n    }"
        let folderColor: String = icons.folderColor.map { q(Hex.string($0)) } ?? q("theme")
        let iconRows: [(String, String)] = [
            ("idle.icons.files", q(icons.packStyle.rawValue)),
            ("idle.icons.types", own),
            ("idle.icons.folders", b(icons.folders)),
            ("idle.icons.folderColor", folderColor)
        ]
        // what Run types on a remote computer, by extension or language (like the Code Runner extension)
        let map = RemoteSession.executorMap
        let runs = map.isEmpty ? "{}" : "{\n" + map.sorted { $0.key < $1.key }.map { "        \(q($0.key)): \(q($0.value.replacingOccurrences(of: "\\", with: "\\\\")))" }.joined(separator: ",\n") + "\n    }"
        let all = rows + iconRows + [("code-runner.executorMap", runs)]
        var out = "// Your settings: change a value and save (⌘S or the Save button) to apply it.\n"
        out += "// code-runner.executorMap: how Run starts a file on a remote computer (SSH), like {\"py\": \"python3 -u $fileName\"}.\n"
        out += "// workbench.colorTheme and workbench.syntaxColors take the name shown in Settings.\n"
        out += "// idle.icons.files: default, original or classic. idle.icons.types: one type at a time, like {\"python\": \"original\"} (also material, custom).\n{\n"
        out += all.enumerated().map { pair in
            "    \"\(pair.element.0)\": \(pair.element.1)" + (pair.offset < all.count - 1 ? "," : "")
        }.joined(separator: "\n")
        out += "\n}\n"
        return out
    }

    // nil = all applied; otherwise what wasn't
    static func apply(_ text: String) -> String? {
        guard let data = JSONText.clean(text).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return "settings.json isn't valid JSON: check commas, quotes and braces."
        }
        let s = SettingsStore.shared
        var problems: [String] = []
        func bool(_ k: String, _ set: (Bool) -> Void) {
            guard let v = obj[k] else { return }
            if let b = v as? Bool { set(b) } else { problems.append("\(k) must be true or false") }
        }
        if let v = obj["workbench.colorTheme"] {
            if let n = v as? String, let id = themeID(n) { s.backgroundID = id } else { problems.append("unknown workbench.colorTheme") }
        }
        if let v = obj["workbench.syntaxColors"] {
            if let n = v as? String, let id = syntaxID(n) { s.syntaxThemeID = id } else { problems.append("unknown workbench.syntaxColors") }
        }
        if let v = obj["workbench.accentColor"] {
            if let h = v as? String, let c = Hex.parse(h) { s.accentHex = c } else { problems.append("workbench.accentColor must be like \"#0078D4\"") }
        }
        if let v = obj["editor.fontSize"] {
            if let n = v as? NSNumber, (8...40).contains(n.doubleValue) { s.editorFontSize = n.doubleValue.rounded() }
            else { problems.append("editor.fontSize must be a number from 8 to 40") }
        }
        if let v = obj["python.version"] {
            if let p = v as? String { s.pythonVersion = p } else { problems.append("python.version must be text") }
        }
        bool("workbench.layout.modern") { s.modernLayout = $0 }
        bool("editor.minimap.enabled") { s.minimap = $0 }
        bool("editor.stickyScroll.enabled") { s.stickyScroll = $0 }
        bool("editor.bracketPairColorization.enabled") { s.bracketColors = $0 }
        bool("idle.inlineProblems.enabled") { s.inlineProblems = $0 }
        bool("editor.inlineSuggest.enabled") { s.inlineSuggest = $0 }
        if let v = obj["idle.inlineSuggest.model"] {
            let id = v as? String ?? ""
            if id == "auto" || id == "" { s.inlineModel = "" }
            else if LocalModel.find(id) != nil { s.inlineModel = id }
            else { problems.append("idle.inlineSuggest.model must be \"auto\" or a local model: " + LocalModel.all.map(\.id).joined(separator: ", ")) }
        }
        // for the tests: how the code is given to the model
        if let v = obj["idle.localModels.pictureDetail"] as? Int, v == 0 || (128...2048).contains(v) { UserDefaults.standard.set(v, forKey: "localModels.detail") }
        if let v = obj["idle.inlineSuggest.style"] as? String, ["auto", "fim", "chat"].contains(v) { UserDefaults.standard.set(v, forKey: "set.inlineStyle") }
        bool("idle.clipboard.enabled") { s.clipboardHistory = $0 }
        if let v = obj["idle.clipboard.items"] {
            if let n = v as? Int, (5...500).contains(n) { s.clipboardItems = n; Clips.shared.limitChanged() }
            else { problems.append("idle.clipboard.items must be a number from 5 to 500") }
        }
        if let v = obj["idle.explorer.sortOrder"] {
            if let o = (v as? String).flatMap({ ExplorerSort(rawValue: $0) }) { s.explorerSort = o }
            else { problems.append("idle.explorer.sortOrder must be " + ExplorerSort.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        bool("idle.homeIcon.followsAccent") { s.homeIconFollows = $0 }
        bool("idle.undoDelete.enabled") { s.undoDelete = $0 }
        if let v = obj["idle.undoDelete.seconds"] {
            if let n = v as? Int, (0...600).contains(n) { s.undoSeconds = n }
            else { problems.append("idle.undoDelete.seconds must be a number from 0 (until you close it) to 600") }
        }
        bool("workbench.activityBar.visible") { s.showActivityBar = $0 }
        if let v = obj["window.menuBarVisibility"] {
            if let m = v as? String, ["classic", "compact"].contains(m) { s.showMenuBar = m == "classic" }
            else { problems.append("window.menuBarVisibility must be \"classic\" or \"compact\"") }
        }
        bool("workbench.statusBar.visible") { s.showStatusBar = $0 }
        // one of two words
        func pick(_ k: String, _ off: String, _ on: String, _ set: (Bool) -> Void) {
            guard let v = obj[k] else { return }
            if let t = v as? String, t == off || t == on { set(t == on) } else { problems.append("\(k) must be \"\(off)\" or \"\(on)\"") }
        }
        pick("workbench.sideBar.location", "left", "right") { s.sideBarRight = $0 }
        if let v = obj["workbench.panel.defaultLocation"] {
            if let p = (v as? String).flatMap({ PanelPosition(rawValue: $0) }) { s.panelPosition = p }
            else { problems.append("workbench.panel.defaultLocation must be " + PanelPosition.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        if let v = obj["idle.panel.alignment"] {
            if let a = (v as? String).flatMap({ PanelAlignment(rawValue: $0) }) { s.panelAlignment = a }
            else { problems.append("idle.panel.alignment must be " + PanelAlignment.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        bool("idle.centeredLayout.enabled") { s.centeredLayout = $0 }
        pick("window.density.editorTabHeight", "default", "compact") { s.compactTabs = $0 }
        pick("idle.density.listsAndBars", "default", "compact") { s.compactBars = $0 }
        pick("idle.quickInput.position", "top", "center") { s.quickInputCenter = $0 }
        bool("editor.guides.indentation") { s.indentGuides = $0 }
        bool("editor.quickSuggestions") { s.autocompleteEnabled = $0 }
        bool("terminal.hideWhileTyping") { s.hideTerminalWhileTyping = $0 }
        if let v = obj["idle.terminal.keyBar"] {
            if let k = (v as? String).flatMap({ TerminalKeyBar(rawValue: $0) }) { s.terminalKeyBar = k }
            else { problems.append("idle.terminal.keyBar must be " + TerminalKeyBar.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        if let v = obj["idle.ai.cursor"] {
            if let c = (v as? String).flatMap({ AICursor(rawValue: $0) }) { s.aiCursor = c }
            else { problems.append("idle.ai.cursor must be \"off\", \"default\" or \"full\"") }
        }
        applyIcons(obj, s, &problems)
        bool("idle.visualize.enabled") { s.vizEnabled = $0 }
        bool("idle.cheatSheet.enabled") { s.cheatEnabled = $0 }
        if let v = obj["code-runner.executorMap"] {
            if let m = v as? [String: String] { RemoteSession.executorMap = m }
            else { problems.append("code-runner.executorMap must be like {\"py\": \"python3 -u $fileName\"}") }
        }
        let known: Set<String> = ["code-runner.executorMap", "workbench.colorTheme", "workbench.syntaxColors", "workbench.accentColor",
                                  "workbench.layout.modern", "editor.fontSize", "editor.minimap.enabled",
                                  "editor.stickyScroll.enabled", "editor.bracketPairColorization.enabled",
                                  "editor.inlineSuggest.enabled", "idle.inlineSuggest.model", "idle.inlineSuggest.style", "idle.localModels.pictureDetail",
                                  "idle.inlineProblems.enabled", "window.menuBarVisibility", "idle.explorer.sortOrder", "idle.homeIcon.followsAccent", "idle.undoDelete.enabled", "idle.undoDelete.seconds", "idle.clipboard.enabled", "idle.clipboard.items",
                                  "workbench.activityBar.visible", "workbench.statusBar.visible", "workbench.sideBar.location", "workbench.panel.defaultLocation",
                                  "idle.panel.alignment", "idle.centeredLayout.enabled", "window.density.editorTabHeight", "idle.density.listsAndBars", "idle.quickInput.position",
                                  "editor.guides.indentation", "editor.quickSuggestions", "terminal.hideWhileTyping", "idle.terminal.keyBar",
                                  "python.version", "idle.ai.cursor", "idle.visualize.enabled", "idle.cheatSheet.enabled", "idle.pdfPanel.enabled",
                                  "idle.icons.files", "idle.icons.types", "idle.icons.folders", "idle.icons.folderColor"]
        let unknown = obj.keys.filter { !known.contains($0) }.sorted()
        if !unknown.isEmpty { problems.append("unknown setting \(unknown.joined(separator: ", "))") }
        return problems.isEmpty ? nil : "Saved, but: " + problems.joined(separator: "; ")
    }
}

extension SettingsJSON {
    private static func applyIcons(_ obj: [String: Any], _ s: SettingsStore, _ problems: inout [String]) {
        var p = s.fileIcons
        if let v = obj["idle.icons.files"] {
            if let n = v as? String, let style = FileIconStyle(rawValue: n), style != .material { p.pack = style.rawValue }
            else { problems.append("idle.icons.files must be \"default\", \"original\" or \"classic\"") }
        }
        if let v = obj["idle.icons.types"] {
            if let m = v as? [String: String] {
                var types: [String: String] = [:]
                for (id, value) in m {
                    guard let t = FileIcons.byID[id] else {
                        problems.append("unknown type \(id) in idle.icons.types")
                        continue
                    }
                    if value == FileIconPrefs.custom {
                        if p.images[id] != nil { types[id] = value }
                        else { problems.append("\(id) has no picture yet: the user chooses it in Settings › Icons") }
                    } else if let style = FileIconStyle(rawValue: value), t.styles.contains(style) {
                        types[id] = value
                    } else {
                        problems.append("\(id) in idle.icons.types can be " + t.styles.map(\.rawValue).joined(separator: ", "))
                    }
                }
                p.types = types
            } else { problems.append("idle.icons.types must be like {\"python\": \"original\"}") }
        }
        if let v = obj["idle.icons.folders"] {
            if let on = v as? Bool { p.folders = on } else { problems.append("idle.icons.folders must be true or false") }
        }
        if let v = obj["idle.icons.folderColor"] {
            if let h = v as? String, h == "theme" { p.folderColor = nil }
            else if let h = v as? String, let c = Hex.parse(h) { p.folderColor = c }
            else { problems.append("idle.icons.folderColor must be \"theme\" or like \"#3FA9F5\"") }
        }
        if p != s.fileIcons { s.fileIcons = p }
    }
}

// MARK: - A JSON tab (settings.json, keybindings.json): text, Save, and what went wrong

struct JSONFileTab: View {
    let fileName: String
    var icon: CI = .json
    var iconColor = Color(hex: 0xCBCB41)
    let load: () -> String
    let save: (String) -> String?            // nil = OK, otherwise the problem
    @State private var text = ""
    @State private var saved = ""
    @State private var message: String?
    @State private var ok = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Codicon(icon, size: 16, color: iconColor)
                Text(fileName + (text != saved ? " ●" : "")).font(.system(size: 13)).foregroundStyle(VS.fg)
                Spacer(minLength: 8)
                if let m = message {
                    Text(m).font(.system(size: 12)).foregroundStyle(ok ? VS.descFg : VS.errorFg).lineLimit(2)
                }
                VSButton(title: "Revert", secondary: true, enabled: text != saved) { text = saved; message = nil }
                VSButton(title: "Save", enabled: text != saved) { doSave() }
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 16).frame(height: 40)
            .background(VS.tabsBar)
            VS.border.frame(height: 1)
            TextEditor(text: $text)
                .agentField("jsonFile:" + fileName, "Text of \(fileName) (Save with ⌘S or the Save button)", text: $text)
                .font(MonoFont.font(CGFloat(SettingsStore.shared.editorFontSize)))
                .foregroundStyle(Color(hex: SyntaxTheme.current.text))
                .scrollContentBackground(.hidden)
                .background(VS.editor)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.leading, 12)
        }
        .background(VS.editor)
        .onAppear {
            text = load()
            saved = text
        }
    }

    private func doSave() {
        if let problem = save(text) {
            ok = problem.hasPrefix("Saved")
            message = problem
            if ok { saved = text }
        } else {
            ok = true
            message = "Saved and applied."
            saved = text
        }
    }
}
