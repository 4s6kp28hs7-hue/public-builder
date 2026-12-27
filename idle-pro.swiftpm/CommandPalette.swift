import SwiftUI

// MARK: - Extra commands (palette, quick open, text size, autocomplete)
// Kept apart from AppCommand so ContentView doesn't need to know about them.

enum ExtraCommand {
    case commandPalette, quickOpen, goToLine, increaseFont, decreaseFont, resetFont, toggleAutocomplete
    case selectInterpreter
    // windows and editor groups
    case newWindow, closeWindow, switchWindow, splitEditor, focusGroup1, focusGroup2, focusGroup3
    case sourceControl, goToSymbol
    // the terminals (split terminal) and the Chat with an API key
    case newTerminal, splitTerminal, killTerminal, focusNextTerminal, focusPreviousTerminal, toggleChat
    // ⌘;: Step Into while the debugger is paused, otherwise the first key of a Testing chord (TestingMore.swift)
    case testChord
    // ⌘K: clears the terminal in use, otherwise the first key of ⌘K Z (Zen Mode), ⌘K ⌘I, ⌘K ⌘S
    case layoutChord

    func send() { NotificationCenter.default.post(name: .extraCommand, object: self) }
}

extension Notification.Name {
    static let extraCommand = Notification.Name("app.extraCommand")
}

// Menu bar items for the extra commands (added next to AppMenus in MyApp)
struct ExtraMenus: Commands {
    var body: some Commands {
        CommandMenu("Editor") {
            Button("Command Palette…") { ExtraCommand.commandPalette.send() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
            Button("Increase Text Size") { ExtraCommand.increaseFont.send() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Decrease Text Size") { ExtraCommand.decreaseFont.send() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Default Text Size") { ExtraCommand.resetFont.send() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Turn Autocomplete On/Off") { ExtraCommand.toggleAutocomplete.send() }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Divider()
            Button("Split Editor") { ExtraCommand.splitEditor.send() }
                .keyboardShortcut("\\", modifiers: .command)
            Button("Focus First Editor Group") { ExtraCommand.focusGroup1.send() }
                .keyboardShortcut("1", modifiers: .command)
            Button("Focus Second Editor Group") { ExtraCommand.focusGroup2.send() }
                .keyboardShortcut("2", modifiers: .command)
            Button("Focus Third Editor Group") { ExtraCommand.focusGroup3.send() }
                .keyboardShortcut("3", modifiers: .command)
            Divider()
            Button("Source Control") { ExtraCommand.sourceControl.send() }
                .keyboardShortcut("g", modifiers: [.control, .shift])
            Button("Chat") { ExtraCommand.toggleChat.send() }
                .keyboardShortcut("i", modifiers: [.control, .command])
        }
        CommandMenu("Terminal") {
            Button("New Terminal") { ExtraCommand.newTerminal.send() }
                .keyboardShortcut("`", modifiers: [.control, .shift])
            Button("Split Terminal") { ExtraCommand.splitTerminal.send() }
                .keyboardShortcut("5", modifiers: [.command, .shift])
            Button("Kill Terminal") { ExtraCommand.killTerminal.send() }
            Divider()
            Button("Focus Previous Terminal") { ExtraCommand.focusPreviousTerminal.send() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Focus Next Terminal") { ExtraCommand.focusNextTerminal.send() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        // iPadOS windows (they work in the IPA with multiple windows turned on)
        CommandGroup(after: .newItem) {
            Divider()
            Button("New Window") { ExtraCommand.newWindow.send() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Close Window") { ExtraCommand.closeWindow.send() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            Button("Switch Window…") { ExtraCommand.switchWindow.send() }
                .keyboardShortcut("w", modifiers: .control)
        }
    }
}

// MARK: - Palette entries for the existing commands

extension AppCommand {
    // The commands shown in the palette, in this order
    static let paletteList: [AppCommand] = [
        .run, .debug, .visualize, .stop, .goToError, .clearTerminal,
        .quickOpen, .goToLine, .goBack, .goForward,
        .newFile, .newFolder, .openFolder, .save, .closeTab, .share, .nextTab, .previousTab,
        .indent, .outdent, .toggleComment,
        .debugContinue, .stepOver, .stepInto, .stepOut, .stepBack, .reverseContinue,
        .showExplorer, .showSearch, .showDebugView, .showExtensions, .showProblems,
        .find, .replace, .findNext, .findPrevious, .saveAll,
        .toggleExplorer, .toggleTerminal, .toggleSymbols, .togglePDF, .cheatSheet, .settings
    ]

    var title: String {
        switch self {
        case .newFile: return "File: New File…"
        case .newFolder: return "File: New Folder…"
        case .visualize: return "Python: Visualize Step by Step"
        case .openFolder: return "File: Open Folder…"
        case .save: return "File: Save"
        case .closeTab: return "View: Close Editor"
        case .share: return "File: Share…"
        case .nextTab: return "View: Open Next Editor"
        case .previousTab: return "View: Open Previous Editor"
        case .indent: return "Indent Line"
        case .outdent: return "Outdent Line"
        case .toggleComment: return "Toggle Line Comment"
        case .run: return "Python: Run Python File"
        case .debug: return "Debug: Start Debugging"
        case .stop: return "Debug: Stop"
        case .clearTerminal: return "Terminal: Clear"
        case .goToError: return "Go to Next Problem (Error, Warning, Info)"
        case .debugContinue: return "Debug: Continue"
        case .stepOver: return "Debug: Step Over"
        case .stepInto: return "Debug: Step Into"
        case .stepOut: return "Debug: Step Out"
        case .stepBack: return "Debug: Step Back"
        case .reverseContinue: return "Debug: Reverse Continue"
        case .toggleExplorer: return "View: Toggle Primary Side Bar Visibility"
        case .toggleTerminal: return "View: Toggle Panel Visibility"
        case .toggleSymbols: return "View: Toggle Symbol Bar"
        case .togglePDF: return "View: Toggle Secondary Side Bar Visibility"
        case .cheatSheet: return "Help: Cheat Sheet"
        case .settings: return "Preferences: Open Settings"
        case .browser: return "Browser: Open Integrated Browser"
        case .showExplorer: return "View: Show Explorer"
        case .showSearch: return "Search: Find in Files"
        case .showDebugView: return "View: Show Run and Debug"
        case .showProblems: return "View: Toggle Problems"
        case .quickOpen: return "Go to File…"
        case .goToLine: return "Go to Line/Column…"
        case .goBack: return "Go Back"
        case .goForward: return "Go Forward"
        case .showExtensions: return "Extensions: Show Extensions"
        case .find: return "Find"
        case .replace: return "Replace"
        case .findNext: return "Find Next"
        case .findPrevious: return "Find Previous"
        case .saveAll: return "File: Save All Files"
        }
    }

    var icon: String {
        switch self {
        case .newFile: return "doc.badge.plus"
        case .newFolder: return "folder.badge.plus"
        case .visualize: return "point.3.connected.trianglepath.dotted"
        case .openFolder: return "folder"
        case .save: return "square.and.arrow.down"
        case .closeTab: return "xmark.square"
        case .share: return "square.and.arrow.up"
        case .nextTab: return "arrow.right.square"
        case .previousTab: return "arrow.left.square"
        case .indent: return "increase.indent"
        case .outdent: return "decrease.indent"
        case .toggleComment: return "number"
        case .run: return "play.fill"
        case .debug: return "ladybug"
        case .stop: return "stop.fill"
        case .clearTerminal: return "trash"
        case .goToError: return "exclamationmark.triangle"
        case .debugContinue: return "forward.end"
        case .stepOver: return "arrow.turn.down.right"
        case .stepInto: return "arrow.down.to.line"
        case .stepOut: return "arrow.up.to.line"
        case .stepBack: return "arrow.uturn.backward"
        case .reverseContinue: return "backward.end"
        case .toggleExplorer: return "sidebar.left"
        case .toggleTerminal: return "terminal"
        case .toggleSymbols: return "textformat"
        case .togglePDF: return "sidebar.right"
        case .cheatSheet: return "book"
        case .settings: return "gearshape"
        case .browser: return "globe"
        case .showExplorer: return "doc.on.doc"
        case .showSearch: return "magnifyingglass"
        case .showDebugView: return "ladybug"
        case .showProblems: return "exclamationmark.circle"
        case .quickOpen: return "doc.text.magnifyingglass"
        case .goToLine: return "number"
        case .goBack: return "arrow.left"
        case .goForward: return "arrow.right"
        case .showExtensions: return "square.grid.2x2"
        case .find, .findNext, .findPrevious: return "magnifyingglass"
        case .replace: return "arrow.left.arrow.right"
        case .saveAll: return "square.and.arrow.down.on.square"
        }
    }

    var shortcut: String {
        switch self {
        case .newFile: return "⌘N"
        case .newFolder: return "⌥⌘N"
        case .visualize: return "⌥⌘V"
        case .openFolder: return "⇧⌘O"
        case .save: return "⌘S"
        case .closeTab: return "⌘W"
        case .share: return ""
        case .nextTab: return "⇧⌘]"
        case .previousTab: return "⇧⌘["
        case .indent: return "⌘]"
        case .outdent: return "⌘["
        case .toggleComment: return "⌘/"
        case .run: return "⌘R"
        case .debug: return "F5"
        case .stop: return "⇧F5"
        case .clearTerminal: return "⌘K"
        case .goToError: return "⌥⌘E"
        case .debugContinue: return "F5"
        case .stepOver: return "F10"
        case .stepInto: return "F11"
        case .stepOut: return "⇧F11"
        case .stepBack, .reverseContinue: return ""
        case .toggleExplorer: return "⌘B"
        case .toggleTerminal: return "⌘J"
        case .toggleSymbols: return "⌥⌘S"
        case .togglePDF: return "⌥⌘B"
        case .cheatSheet: return "⌥⌘C"
        case .settings: return "⌘,"
        case .browser: return "⌥⌘/"
        case .showExplorer: return "⇧⌘E"
        case .showSearch: return "⇧⌘F"
        case .showDebugView: return "⇧⌘D"
        case .showProblems: return "⇧⌘M"
        case .quickOpen: return "⌘P"
        case .goToLine: return "⌃G"
        case .goBack: return "⌃-"
        case .goForward: return "⌃⇧-"
        case .showExtensions: return "⇧⌘X"
        case .find: return "⌘F"
        case .replace: return "⌥⌘F"
        case .findNext: return "⌘G"
        case .findPrevious: return "⇧⌘G"
        case .saveAll: return "⌥⌘S"
        }
    }
}

// MARK: - Quick input (the VS Code Command Palette / Quick Open)

struct PaletteItem: Identifiable {
    let id: String
    let title: String
    var detail: String? = nil       // grey text after the title (folder of a file)
    var icon: CI? = nil
    var filePath: String? = nil     // file entries show their file icon
    let shortcut: String?
    let action: () -> Void
}

// What the palette needs from its window (files, editor, cursor), passed in by the window itself
struct PaletteContext {
    var files: [String] = []
    var openFile: (String) -> Void = { _ in }
    var goToLine: (Int) -> Void = { _ in }
    var lineCount: Int = 0
    var cursorLine: Int = 1
    var cursorColumn: Int = 1
    var symbols: [OutlineSymbol] = []       // "@": Go to Symbol in Editor
}

struct CommandPaletteOverlay: View {
    let commands: [PaletteItem]
    let initial: String             // ">" = commands, "" = files, ":" = go to line
    var context = PaletteContext()
    var custom: [PaletteItem]? = nil        // a list of its own (Switch Window…)
    var customPlaceholder = ""
    let onClose: () -> Void

    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var mode: Character? { query.first.flatMap { ">:@".contains($0) ? $0 : nil } }

    private var placeholder: String {
        if custom != nil { return customPlaceholder }
        switch mode {
        case ">": return ""
        case ":": return ""
        case "@": return ""
        default: return "Search files by name (append : to go to a line or > to run a command)"
        }
    }

    private var results: [PaletteItem] {
        if let c = custom { return CommandPaletteOverlay.filter(c, query) }
        switch mode {
        case ">": return CommandPaletteOverlay.filter(commands, String(query.dropFirst()))
        case ":": return lineItems
        case "@": return symbolItems
        default: return fileItems
        }
    }
    
    // Go to Symbol in Editor (@): the classes and functions of the file
    private var symbolItems: [PaletteItem] {
        let go = context.goToLine
        let items = context.symbols.map { s in
            PaletteItem(id: "sym:\(s.line)", title: String(repeating: "  ", count: s.indent / 4) + s.name,
                        detail: (s.detail.isEmpty ? "" : s.detail + " · ") + "line \(s.line)", icon: s.icon, shortcut: nil) { go(s.line) }
        }
        if items.isEmpty {
            return [PaletteItem(id: "sym.none", title: "No symbols found in this file", shortcut: nil) {}]
        }
        let q = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? items : CommandPaletteOverlay.filter(items, q)
    }

    private var fileItems: [PaletteItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let open = context.openFile
        let files = context.files.map { f in
            PaletteItem(id: "file:" + f, title: Workspace.displayName(f),
                        detail: Workspace.parent(f).isEmpty ? nil : Workspace.parent(f),
                        filePath: f, shortcut: nil) { open(f) }
        }
        if q.isEmpty { return Array(files.prefix(60)) }
        return Array(CommandPaletteOverlay.filter(files, q).prefix(60))
    }

    private var lineItems: [PaletteItem] {
        let count = context.lineCount
        let go = context.goToLine
        let n = Int(query.dropFirst().trimmingCharacters(in: .whitespaces))
        if let n = n, n >= 1 {
            let line = min(n, max(count, 1))
            return [PaletteItem(id: "line", title: "Go to line \(line).", shortcut: nil) { go(line) }]
        }
        let hint = "Current Line: \(context.cursorLine), Character: \(context.cursorColumn). " +
            "Type a line number between 1 and \(max(count, 1)) to navigate to."
        return [PaletteItem(id: "line.hint", title: hint, shortcut: nil) {}]
    }

    // Words in order first ("tog ter" → Toggle Terminal), then letters in order ("tgtr")
    static func filter(_ items: [PaletteItem], _ raw: String) -> [PaletteItem] {
        let q = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        let words = q.split(separator: " ").map(String.init)
        // like VS Code: the words of the title that start with what you type come first
        // ("pet" → "Pets: …" before "View: Open Next Editor")
        func score(_ title: String) -> Int {
            let t = title.lowercased()
            let parts = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            var sc = 0
            if t.hasPrefix(q) { sc += 4 }
            for w in words where parts.contains(where: { $0.hasPrefix(w) }) { sc += 2 }
            return sc
        }
        let direct = items.filter { item in
            let t = item.title.lowercased()
            return words.allSatisfy { t.contains($0) }
        }
        .enumerated()
        .sorted { a, b in
            let sa = score(a.element.title), sb = score(b.element.title)
            return sa != sb ? sa > sb : a.offset < b.offset
        }
        .map(\.element)
        let ids = Set(direct.map { $0.id })
        // letters in order: only when they start words ("tgtr" → Toggle Terminal), not scattered
        let compact = q.replacingOccurrences(of: " ", with: "")
        let loose = items.filter { item in
            !ids.contains(item.id) && initialsMatch(compact, item.title.lowercased())
        }
        return direct + loose
    }

    // every letter of q, in order, and each new run of letters begins a word of the title
    static func initialsMatch(_ q: String, _ t: String) -> Bool {
        let chars = Array(t)
        var i = 0
        var prevMatched = false
        for c in q {
            var found = false
            while i < chars.count {
                let startOfWord = i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber)
                if chars[i] == c && (startOfWord || prevMatched) {
                    found = true
                    i += 1
                    break
                }
                prevMatched = false
                i += 1
            }
            if !found { return false }
            prevMatched = true
        }
        return true
    }

    static func subsequence(_ q: String, _ t: String) -> Bool {
        var it = t.makeIterator()
        for c in q {
            var found = false
            while let x = it.next() { if x == c { found = true; break } }
            if !found { return false }
        }
        return true
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { onClose() }
                    .agentControl("palette.close", "Close the palette (tap outside it, or Esc)") { onClose() }
                card
                    .frame(width: min(600, geo.size.width - 24))
                    .quickInputPlace(1)
            }
        }
        .onAppear {
            query = custom == nil ? initial : ""
            DispatchQueue.main.async { focused = true }
        }
        .agentLayer(AgentLayer.palette)
    }

    // the input of the palette (on its own: one long expression was too slow for the compiler)
    private var agentLabel: String {
        custom != nil ? customPlaceholder : "Quick Open / Command Palette: a file name, > a command, : a line, @ a symbol"
    }

    private func inputField(_ list: [PaletteItem]) -> some View {
        TextField("", text: $query, prompt: Text(placeholder).foregroundStyle(Color(hex: 0x989898)))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(VS.fg)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .focused($focused)
            .submitLabel(.go)
            .onSubmit { run(list) }
            .onKeyPress(.upArrow) {
                if !list.isEmpty { selected = (selected - 1 + list.count) % list.count }
                return .handled
            }
            .onKeyPress(.downArrow) {
                if !list.isEmpty { selected = (selected + 1) % list.count }
                return .handled
            }
            .onKeyPress(.escape) { onClose(); return .handled }
            .onChange(of: query) { _, _ in selected = 0 }
            .agentField("palette.input", agentLabel,
                        text: $query, submit: { run(list) }, focus: { focused = true })
    }

    // the card is made of small pieces: as one long expression it was too slow for the compiler (Intel runner)
    private var card: some View {
        let list = results
        return VStack(spacing: 0) {
            inputBox(list)
            if list.isEmpty {
                emptyText
            } else {
                resultsList(list)
            }
        }
        .background(Color(hex: 0x222222), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x313131), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.36), radius: 8, y: 2)
        .environment(\.colorScheme, .dark)
    }

    private func inputBox(_ list: [PaletteItem]) -> some View {
        HStack(spacing: 0) {
            inputField(list)
                .padding(.horizontal, 6)
        }
        .frame(height: 26)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 4)
    }

    private var emptyText: some View {
        let text = mode == ">" && custom == nil ? "No matching commands" : "No matching results"
        return Text(text)
            .font(.system(size: 13))
            .foregroundStyle(VS.fg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11).frame(height: 22)
            .padding(.bottom, 6)
    }

    private func resultsList(_ list: [PaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { pair in
                        itemRow(pair.element, index: pair.offset, list: list)
                    }
                }
                .padding(.bottom, 6)
            }
            .frame(maxHeight: 22 * 18 + 6)
            .onChange(of: selected) { _, new in
                if list.indices.contains(new) { proxy.scrollTo(list[new].id) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipped()          // the rows went on under the card, behind the keyboard
    }

    private func itemLabel(_ item: PaletteItem) -> String {
        var label = item.title.trimmingCharacters(in: .whitespaces)
        if let d = item.detail { label += " — " + d }
        if let k = item.shortcut, !k.isEmpty { label += " [" + k + "]" }
        return label
    }

    private func itemRow(_ item: PaletteItem, index: Int, list: [PaletteItem]) -> some View {
        let isSelected = index == selected
        let id = "palette.item:" + item.title.trimmingCharacters(in: .whitespaces)
        let choose: () -> Void = {
            selected = index
            run(list)
        }
        return row(item, isSelected)
            .id(item.id)
            .onTapGesture(perform: choose)
            .agentControl(id, itemLabel(item), role: "item", selected: isSelected, action: choose)
    }

    private func row(_ item: PaletteItem, _ sel: Bool) -> some View {
        HStack(spacing: 6) {
            if let f = item.filePath {
                FileIcon(path: f)
            } else if let i = item.icon {
                Codicon(i, size: 16, color: VS.fg)
            }
            Text(item.title)
                .font(.system(size: 13))
                .foregroundStyle(sel ? Color.white : VS.fg)
                .lineLimit(1)
            if let d = item.detail {
                Text(d)
                    .font(.system(size: 12))
                    .foregroundStyle(sel ? Color.white.opacity(0.8) : VS.descFg)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let s = item.shortcut, !s.isEmpty {
                KeyCap(text: s)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 22)
        .background(sel ? VS.listActiveSel : Color.clear, in: RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(sel ? VS.accent : Color.clear, lineWidth: 1))
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }

    private func run(_ list: [PaletteItem]) {
        guard list.indices.contains(selected) else { return }
        let action = list[selected].action
        onClose()
        DispatchQueue.main.async { action() }
    }
}

// MARK: - Host (one per window: applied inside ContentView)
// Commands from the menu bar and the keyboard reach every window: only the key window acts on them.

struct PaletteHost: ViewModifier {
    let view: ContentView
    @ObservedObject var settings = SettingsStore.shared
    @State private var palette: String?              // nil = closed, otherwise the initial text
    @State private var custom: [PaletteItem]?
    @State private var customPlaceholder = ""
    
    private var items: [PaletteItem] {
        // The visualizer appears only when it is turned on in Settings
        let list = AppCommand.paletteList.filter { $0 != .visualize || settings.vizEnabled }
        var out = list.map { c in
            PaletteItem(id: "app.\(c.title)", title: c.title, shortcut: c.shortcut) { c.send() }
        }
        let v = view
        out.append(PaletteItem(id: "python.interpreter", title: "Python: Select Interpreter", shortcut: nil) {
            v.openInterpreterPicker()
        })
        out.append(PaletteItem(id: "view.split", title: "View: Split Editor", shortcut: "⌘\\") { v.splitEditor() })
        for l in EditorLayout.allCases {
            out.append(PaletteItem(id: "layout.\(l.rawValue)", title: "View: \(l.title) Editor Layout", shortcut: nil) {
                v.setLayout(l)
            })
        }
        out.append(PaletteItem(id: "term.new", title: "Terminal: Create New Terminal", shortcut: "⌃⇧`") { v.askNewTerminal() })
        out.append(PaletteItem(id: "term.split", title: "Terminal: Split Terminal", shortcut: "⇧⌘5") { v.splitTerminal() })
        out.append(PaletteItem(id: "term.kill", title: "Terminal: Kill the Active Terminal Instance", shortcut: nil) { v.killActiveTerminal() })
        out.append(PaletteItem(id: "term.next", title: "Terminal: Focus Next Terminal in Terminal Group", shortcut: "⌥⌘→") { v.focusTerminal(1) })
        out.append(PaletteItem(id: "term.prev", title: "Terminal: Focus Previous Terminal in Terminal Group", shortcut: "⌥⌘←") { v.focusTerminal(-1) })
        out.append(PaletteItem(id: "chat.toggle", title: "Chat: Toggle Chat", shortcut: "⌃⌘I") { v.toggleChat() })
        out.append(PaletteItem(id: "chat.new", title: "Chat: New Chat", shortcut: nil) { v.chat.newChat(); v.openChat() })
        out.append(PaletteItem(id: "chat.list", title: "Chat: Show All Chats", shortcut: nil) { v.chat.screen = .list; v.openChat() })
        out.append(PaletteItem(id: "ai.connector", title: "AI: Connect the Claude, Gemini or ChatGPT App…", shortcut: nil) { v.showAIMenu = true })
        for c in AICursor.allCases {
            out.append(PaletteItem(id: "ai.cursor." + c.rawValue, title: "AI: Pointer · " + c.title, shortcut: nil) { SettingsStore.shared.aiCursor = c })
        }
        if SettingsStore.shared.clipboardHistory {
            out.append(PaletteItem(id: "clipboard", title: "View: Show Clipboard", shortcut: nil) { v.showClips = true })
        }
        out.append(PaletteItem(id: "backup.save", title: "Preferences: Save a Backup…", shortcut: nil) { Backup.save() })
        out.append(PaletteItem(id: "backup.restore", title: "Preferences: Restore a Backup…", shortcut: nil) { Backup.choose() })
        for (name, size) in [("iPad in Portrait", "820"), ("Two Thirds", "782"), ("Half", "585"), ("One Third", "375"), ("Half, Low", "585x480"), ("Off", "off")] {
            out.append(PaletteItem(id: "simulate." + size, title: "Developer: Simulate a Window · " + name, shortcut: nil) { v.ws.notice = v.simulateWindow(size) })
        }
        out.append(PaletteItem(id: "howto", title: "Help: How to Use", shortcut: nil) { v.howTo.shown = true })
        if SettingsStore.shared.cheatEnabled {
            for e in CheatLibrary.entries {
                out.append(PaletteItem(id: "cheat." + e.id, title: "Help: Cheat Sheet · " + e.name, shortcut: nil) {
                    v.openSpecial(.cheatSheet)
                    CheatSheetStore.shared.id = e.id
                })
            }
        }
        out.append(PaletteItem(id: "win.new", title: "New Window", shortcut: "⇧⌘N") { v.newWindow() })
        out.append(PaletteItem(id: "win.close", title: "Close Window", shortcut: "⇧⌘W") { v.closeWindow() })
        out.append(PaletteItem(id: "win.switch", title: "Window: Switch Window…", shortcut: "⌃W") {
            ExtraCommand.switchWindow.send()
        })
        out.append(PaletteItem(id: "acct", title: "Accounts: Manage Profiles…", shortcut: nil) { v.openAccount() })
        // Keyboard Shortcuts, settings.json, folding, column selection
        out.append(PaletteItem(id: "kb", title: "Preferences: Open Keyboard Shortcuts", shortcut: "⌘K ⌘S") { v.openSpecial(.keybindings) })
        out.append(PaletteItem(id: "kbjson", title: "Preferences: Open Keyboard Shortcuts (JSON)", shortcut: nil) { v.openSpecial(.keybindingsJSON) })
        out.append(PaletteItem(id: "setjson", title: "Preferences: Open User Settings (JSON)", shortcut: nil) { v.openSpecial(.settingsJSON) })
        let ed = v.editor
        let ctv: () -> CodeTextView? = { ed.textView as? CodeTextView }
        out.append(PaletteItem(id: "fold", title: "Fold", shortcut: "⌥⌘[") { ctv()?.foldAtCursor() })
        out.append(PaletteItem(id: "unfold", title: "Unfold", shortcut: "⌥⌘]") { ctv()?.unfoldAtCursor() })
        out.append(PaletteItem(id: "foldall", title: "Fold All", shortcut: nil) { ctv()?.foldAll() })
        out.append(PaletteItem(id: "unfoldall", title: "Unfold All", shortcut: nil) { ctv()?.unfoldAll() })
        out.append(PaletteItem(id: "colsel", title: "Toggle Column Selection Mode", shortcut: nil) { ed.columnMode.toggle() })
        out.append(PaletteItem(id: "symbol", title: "Go to Symbol in Editor…", shortcut: nil) { ExtraCommand.goToSymbol.send() })
        out.append(PaletteItem(id: "definition", title: "Go to Definition", shortcut: nil) { view.goToDefinition() })
        // Testing (Testing.swift)
        let ts = v.tests
        out.append(PaletteItem(id: "test.view", title: "View: Show Testing", shortcut: nil) {
            if !(v.showSidebar && v.sideView == .testing) { v.showView(.testing) }
        })
        // the shortcuts are the ⌘; chords of VS Code (TestChord)
        let key: (String) -> String? = { TestChord.label($0) }
        out.append(PaletteItem(id: "test.runAll", title: "Test: Run All Tests", shortcut: key("runAll")) { ts.runAll() })
        out.append(PaletteItem(id: "test.debugAll", title: "Test: Debug All Tests", shortcut: key("debugAll")) { ts.runAll(kind: .debug) })
        out.append(PaletteItem(id: "test.coverageAll", title: "Test: Run All Tests with Coverage", shortcut: key("coverageAll")) { ts.runAll(kind: .coverage) })
        out.append(PaletteItem(id: "test.runFile", title: "Test: Run Tests in Current File", shortcut: key("runFile")) { v.runTestsInCurrentFile() })
        out.append(PaletteItem(id: "test.debugFile", title: "Test: Debug Tests in Current File", shortcut: key("debugFile")) { v.runTestsInCurrentFile(kind: .debug) })
        out.append(PaletteItem(id: "test.coverageFile", title: "Test: Run Tests in Current File with Coverage", shortcut: key("coverageFile")) { v.runTestsInCurrentFile(kind: .coverage) })
        out.append(PaletteItem(id: "test.runCursor", title: "Test: Run Test at Cursor", shortcut: key("runCursor")) { v.runTestAtCursor() })
        out.append(PaletteItem(id: "test.debugCursor", title: "Test: Debug Test at Cursor", shortcut: key("debugCursor")) { v.runTestAtCursor(kind: .debug) })
        out.append(PaletteItem(id: "test.coverageCursor", title: "Test: Run Test at Cursor with Coverage", shortcut: key("coverageCursor")) { v.runTestAtCursor(kind: .coverage) })
        out.append(PaletteItem(id: "test.rerunFailed", title: "Test: Rerun Failed Tests", shortcut: key("rerunFailed")) { ts.runFailed() })
        out.append(PaletteItem(id: "test.debugFailed", title: "Test: Debug Failed Tests", shortcut: key("debugFailed")) { ts.runFailed(kind: .debug) })
        out.append(PaletteItem(id: "test.rerunLast", title: "Test: Rerun Last Run", shortcut: key("rerunLast")) { ts.rerunLast() })
        out.append(PaletteItem(id: "test.debugLast", title: "Test: Debug Last Run", shortcut: key("debugLast")) { ts.rerunLast(debug: true) })
        out.append(PaletteItem(id: "test.continuous", title: ts.continuousRun ? "Test: Turn Off Continuous Run" : "Test: Turn On Continuous Run (run on save)",
                               shortcut: key("toggleContinuous")) { ts.continuousRun.toggle() })
        if !ts.coverage.isEmpty {
            out.append(PaletteItem(id: "test.inlineCoverage", title: ts.inlineCoverage ? "Test: Hide Inline Coverage" : "Test: Show Inline Coverage", shortcut: nil) {
                ts.inlineCoverage.toggle()
            })
            out.append(PaletteItem(id: "test.closeCoverage", title: "Test: Close Coverage", shortcut: nil) { ts.clearCoverage() })
        }
        out.append(PaletteItem(id: "test.refresh", title: "Test: Refresh Tests", shortcut: nil) { ts.scan() })
        out.append(PaletteItem(id: "test.output", title: "Test: Show Output", shortcut: key("showOutput")) { v.showTestResults() })
        out.append(PaletteItem(id: "test.clear", title: "Test: Clear All Results", shortcut: nil) { ts.clearResults() })
        if ts.isRunning {
            out.append(PaletteItem(id: "test.cancel", title: "Test: Cancel Test Run", shortcut: nil) { ts.stop() })
        }
        out.append(PaletteItem(id: "newnb", title: "Create: New Jupyter Notebook", shortcut: nil) { v.askNewFile("ipynb") })
        for s in ExplorerSort.allCases {
            out.append(PaletteItem(id: "explorerSort." + s.rawValue, title: "Explorer: Sort by " + s.title, shortcut: nil) { v.setExplorerSort(s) })
        }
        out.append(PaletteItem(id: "saveas", title: "File: Save As…", shortcut: nil) { v.startSaveAs() })
        out.append(PaletteItem(id: "restoreDeleted", title: "File: Restore Last Deleted", shortcut: nil) { v.ws.restoreLastDeleted() })
        out.append(PaletteItem(id: "revert", title: "File: Revert File", shortcut: nil) {
            if let n = v.ws.activeName { v.ws.revert(n) }
        })
        let st = SettingsStore.shared
        out.append(PaletteItem(id: "minimap", title: "View: Toggle Minimap", shortcut: nil) { st.minimap.toggle() })
        out.append(PaletteItem(id: "sticky", title: "View: Toggle Sticky Scroll", shortcut: nil) { st.stickyScroll.toggle() })
        out.append(PaletteItem(id: "brackets", title: "View: Toggle Bracket Pair Colorization", shortcut: nil) { st.bracketColors.toggle() })
        out.append(PaletteItem(id: "inlineSuggest", title: "View: Toggle Code Suggestions While Typing", shortcut: nil) { st.inlineSuggest.toggle() })
        out.append(PaletteItem(id: "inlineProblems", title: "View: Toggle Problems at the End of the Line", shortcut: nil) { st.inlineProblems.toggle() })
        out.append(PaletteItem(id: "folderIcons", title: "View: Toggle Folder Icons", shortcut: nil) { st.fileIcons.folders.toggle() })
        out.append(PaletteItem(id: "zen", title: "View: Toggle Zen Mode", shortcut: "⌘K Z") { v.toggleZen() })
        out += v.placeCommands()
        out.append(PaletteItem(id: "history", title: "Local History: Find Entry to Restore…", shortcut: nil) { v.showLocalHistory() })
        // Live Preview (as the extension of VS Code)
        out.append(PaletteItem(id: "lpshow", title: "Live Preview: Show Preview", shortcut: nil) { v.showLivePreview() })
        out.append(PaletteItem(id: "lpstop", title: "Live Preview: Stop Server", shortcut: nil) { v.closeLivePreview() })
        // Performance: what took time since the launch (to find what is slow on this iPad)
        // Python: formatter and linter
        out.append(PaletteItem(id: "format", title: "Format Document", shortcut: "⇧⌥F") { view.formatDocument() })
        out.append(PaletteItem(id: "quickFix", title: "Quick Fix…", shortcut: "⌘.") { view.quickFix() })
        out.append(PaletteItem(id: "showHover", title: "Show Hover", shortcut: "⌘K ⌘I") { view.showHover() })
        out.append(PaletteItem(id: "lint", title: LintStore.shared.enabled ? "Python: Turn Off Linting" : "Python: Turn On Linting",
                               shortcut: nil) {
            LintStore.shared.enabled.toggle()
            if LintStore.shared.enabled, let n = view.ws.activeName { view.activate(n) }
        })
        // quick prompts for Claude or the local AI
        for p in QuickPrompt.all {
            out.append(PaletteItem(id: "ask" + p.command, title: "Ask AI: " + p.title + "  (" + p.command + ")", shortcut: nil) {
                view.askAI(p.prompt)
            })
        }
        for s in SkillStore.shared.enabled {
            out.append(PaletteItem(id: "skill/" + s.name, title: "Ask AI with a Skill: " + s.name, shortcut: nil) {
                if !view.chat.skills.contains(s.name) { view.chat.skills.append(s.name) }
                view.chat.screen = .chat
                view.openChat()
            })
        }
        out.append(PaletteItem(id: "localAI", title: "Local AI: Open Chat", shortcut: nil) {
            view.chat.choose(.localAI)
            view.openChat()
        })
        out.append(PaletteItem(id: "claudeFollow",
                               title: ClaudeActivity.shared.follow ? "AI: Don't Follow the AI's Changes" : "AI: Follow the AI's Changes",
                               shortcut: nil) {
            ClaudeActivity.shared.follow.toggle()
            AppNotifications.shared.post(ClaudeActivity.shared.follow
                ? "The editor will show the files and lines the AI changes."
                : "The editor won't move when the AI changes a file (its lines are still marked in its color).")
        })
        out.append(PaletteItem(id: "perfLog", title: "Developer: Show Performance Log", shortcut: nil) {
            let steps = LaunchGuard.steps
            let lines = Array(Perf.log.reversed())
                + (steps.isEmpty ? [] : ["— THE STEPS OF THIS LAUNCH (seconds since the app started, + seconds since the step before) —"] + steps)
            ExtensionHost.shared.quickPick = ExtQuickPick(placeholder: lines.isEmpty ? "Nothing slow so far" : "Performance log (newest first)",
                                                          items: lines.isEmpty ? ["Nothing slow so far"] : lines) { _ in }
        })
        // the screen of the safe start (parts to start at launch): the app closes and shows it when opened again
        out.append(PaletteItem(id: "launchOptions", title: "Developer: Launch Options… (restarts Idle Pro)", shortcut: nil) {
            LaunchOptions.change { $0.showAtLaunch = true }
            AppNotifications.shared.post("Open Idle Pro again: the Launch Options screen will appear.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
        })
        // what Claude can use on screen (green) and what has no id (red): taken after the palette closes
        out.append(PaletteItem(id: "claudeCoverage", title: "Developer: AI Coverage (what the AI can use on screen)", shortcut: nil) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { AgentUI.shared.showCoverage() }
        })
        // The integrated browser
        out.append(PaletteItem(id: "brOpen", title: "Browser: Open Integrated Browser", shortcut: "⌥⌘/") { v.openBrowser() })
        out.append(PaletteItem(id: "brNew", title: "Browser: New Browser Tab", shortcut: nil) {
            BrowserStore.shared.newPage()
            v.openSpecial(.browser)
        })
        out.append(PaletteItem(id: "brQuick", title: "Browser: Quick Open Browser Tab…", shortcut: "⇧⌘A") { v.browserQuickPick() })
        out.append(PaletteItem(id: "brCloseAll", title: "Browser: Close All Browser Tabs", shortcut: nil) { v.closeAllBrowserTabs() })
        out.append(PaletteItem(id: "brClear", title: "Browser: Clear Cookies and Site Data", shortcut: nil) { BrowserStore.shared.clearStorage() })
        if let n = v.ws.activeName, SyntaxLanguage.of(n) == .html {
            out.append(PaletteItem(id: "brFile", title: "Browser: Open Current File in Integrated Browser", shortcut: nil) {
                BrowserStore.shared.openWorkspaceFile(n, ws: v.ws)
            })
        }
        // Extensions: their commands, and managing them
        out.append(PaletteItem(id: "extnew", title: "Extensions: New Extension…", shortcut: nil) { v.newExtension() })
        out.append(PaletteItem(id: "extreload", title: "Developer: Reload Extensions", shortcut: nil) { ExtensionHost.shared.reload() })
        let auto = ExtensionHost.shared.autoReload
        out.append(PaletteItem(id: "extautoreload", title: auto ? "Developer: Turn Off Extension Auto Reload" : "Developer: Turn On Extension Auto Reload",
                               shortcut: nil) {
            ExtensionHost.shared.autoReload = !auto
            v.ws.notice = "Extensions of the folder restart when their file changes: " + (!auto ? "on" : "off") + "."
        })
        if !ExtensionHost.shared.overlays.isEmpty {
            out.append(PaletteItem(id: "extoverlays", title: "Extensions: Close All Overlays", shortcut: nil) {
                ExtensionHost.shared.closeAllOverlays()
            })
        }
        for c in ExtensionHost.shared.commands {
            out.append(PaletteItem(id: "ext." + c.id, title: c.title, shortcut: nil) { ExtensionHost.shared.run(command: c.id) })
        }
        // Aula live
        let lv = LiveShare.shared
        if lv.isActive {
            out.append(PaletteItem(id: "livestop", title: lv.role == .host ? "Aula live: Stop Collaboration Session" : "Aula live: Leave Collaboration Session", shortcut: nil) { lv.stop() })
        } else {
            out.append(PaletteItem(id: "liveshare", title: "Aula live: Share", shortcut: nil) {
                v.bindLive()
                lv.startHosting()
                v.showView(.liveShare)
            })
            out.append(PaletteItem(id: "livejoin", title: "Aula live: Join Session…", shortcut: nil) {
                v.bindLive()
                v.showView(.liveShare)
            })
        }
        // Remote - SSH
        let rs = RemoteSession.shared
        out.append(PaletteItem(id: "sshconnect", title: "Remote-SSH: Connect to Host…", shortcut: nil) { v.openRemotePicker() })
        out.append(PaletteItem(id: "sshkey", title: "Remote-SSH: Show the Public Key of this iPad", shortcut: nil) { v.showRemoteKey = true })
        if rs.isConnected {
            out.append(PaletteItem(id: "sshterm", title: "Remote-SSH: New SSH Terminal", shortcut: nil) { v.newSSHTerminal() })
            out.append(PaletteItem(id: "sshclose", title: "Remote-SSH: Close Remote Connection", shortcut: nil) { rs.disconnect() })
            out.append(PaletteItem(id: "sshrefresh", title: "Remote-SSH: Refresh Remote Folder", shortcut: nil) {
                Task { await rs.refreshFromRemote(quiet: false) }
            })
            out.append(PaletteItem(id: "sshlang", title: "Remote-SSH: Languages on This Computer", shortcut: nil) {
                rs.pickLanguages = true
                v.openRemotePicker()
            })
            if rs.running {
                out.append(PaletteItem(id: "ssheof", title: "Remote-SSH: Send End of Input (Ctrl+D)", shortcut: nil) { rs.sendEOF() })
                out.append(PaletteItem(id: "sshint", title: "Remote-SSH: Interrupt the Program (Ctrl+C)", shortcut: nil) { rs.stop() })
            }
        }
        // Git (when the folder is connected to GitHub)
        let git = v.git
        let ws = v.ws
        if git.isLinked {
            out.append(PaletteItem(id: "gco", title: "Git: Checkout to…", shortcut: nil) { v.gitPick = .checkout })
            out.append(PaletteItem(id: "gbr", title: "Git: Create Branch…", shortcut: nil) { v.gitPick = .checkout })
            out.append(PaletteItem(id: "gmerge", title: "Git: Merge Branch…", shortcut: nil) { v.gitPick = .merge })
            out.append(PaletteItem(id: "gdel", title: "Git: Delete Branch…", shortcut: nil) { v.gitPick = .deleteBranch })
            out.append(PaletteItem(id: "gpull", title: "Git: Pull", shortcut: nil) { Task { await git.pull(ws) } })
            out.append(PaletteItem(id: "gpush", title: "Git: Push", shortcut: nil) { Task { await git.push(ws) } })
            out.append(PaletteItem(id: "gsync", title: "Git: Sync", shortcut: nil) { Task { await git.sync(ws) } })
            out.append(PaletteItem(id: "gamend", title: "Git: Commit (Amend)", shortcut: nil) { git.commit(ws, amend: true) })
            out.append(PaletteItem(id: "gstash", title: "Git: Stash", shortcut: nil) { git.stash(ws, includeUntracked: false) })
            out.append(PaletteItem(id: "gstashu", title: "Git: Stash (Include Untracked)", shortcut: nil) { git.stash(ws, includeUntracked: true) })
            out.append(PaletteItem(id: "gpop", title: "Git: Pop Stash…", shortcut: nil) { v.gitPick = .popStash })
            out.append(PaletteItem(id: "gapply", title: "Git: Apply Stash…", shortcut: nil) { v.gitPick = .applyStash })
            out.append(PaletteItem(id: "gdrop", title: "Git: Drop Stash…", shortcut: nil) { v.gitPick = .dropStash })
            out.append(PaletteItem(id: "gpr", title: "GitHub: Create Pull Request…", shortcut: nil) { v.showPullRequest = true })
        }
        // Source Control (GitHub)
        out.append(PaletteItem(id: "scm.view", title: "View: Show Source Control", shortcut: "⌃⇧G") { v.showView(.scm) })
        out.append(PaletteItem(id: "git.clone", title: "Git: Clone", shortcut: nil) {
            v.showView(.scm)
            if v.gitAccount.isSignedIn { v.showRepoPicker = true }
        })
        if v.git.isLinked {
            let w = v.ws, g = v.git
            out.append(PaletteItem(id: "git.commit", title: "Git: Commit", shortcut: "⌘⏎") {
                v.showView(.scm)
                g.commit(w)
            })
            out.append(PaletteItem(id: "git.sync", title: "Git: Sync", shortcut: nil) { Task { await g.sync(w) } })
            out.append(PaletteItem(id: "git.undo", title: "Git: Undo Last Commit", shortcut: nil) { g.undoLastCommit(w) })
        } else {
            out.append(PaletteItem(id: "git.publish", title: "Publish to GitHub", shortcut: nil) { v.showView(.scm) })
        }
        if let n = v.ws.activeName {
            out.append(PaletteItem(id: "gist", title: "GitHub: Share as Gist", shortcut: nil) { v.shareGist(n) })
        }
        out.append(PaletteItem(id: "font.up", title: "View: Zoom In", shortcut: "⌘+") { ExtraCommand.increaseFont.send() })
        out.append(PaletteItem(id: "font.down", title: "View: Zoom Out", shortcut: "⌘-") { ExtraCommand.decreaseFont.send() })
        out.append(PaletteItem(id: "font.reset", title: "View: Reset Zoom", shortcut: "⌘0") { ExtraCommand.resetFont.send() })
        out.append(PaletteItem(id: "autocomplete",
                               title: settings.autocompleteEnabled ? "Editor: Turn Off Autocomplete"
                               : "Editor: Turn On Autocomplete",
                               shortcut: "⌥⌘A") { ExtraCommand.toggleAutocomplete.send() })
        for t in AppBackground.all {
            out.append(PaletteItem(id: "theme.\(t.id)", title: "Preferences: Color Theme · \(t.name)", shortcut: nil) {
                settings.backgroundID = t.id
            })
        }
        return out
    }
    
    private var context: PaletteContext {
        let v = view
        let tv = v.editor.textView
        var c = PaletteContext()
        c.files = v.ws.names
        c.openFile = { f in v.activate(f) }
        c.goToLine = { l in v.editor.goTo(line: l) }
        c.lineCount = (tv as? CodeTextView)?.lineStarts.count ?? 0
        c.cursorLine = v.editor.cursor.line
        c.cursorColumn = v.editor.cursor.column
        if let n = v.ws.activeName, v.activeSpecial == nil {
            if let s = ExtensionHost.shared.extSymbols[n] { c.symbols = s }        // an extension's symbols
            else if Workspace.isPython(n) { c.symbols = OutlineSymbol.parse(v.ws.content(of: n)) }
        }
        return c
    }
    
    func body(content: Content) -> some View {
        content
            .overlay { overlay }
            .animation(.easeOut(duration: 0.1), value: palette)
            .onAppear {
                // Claude (full access) runs the same commands as the palette
                let host = self
                view.chat.tools.commands = { host.items }
            }
            .onReceive(NotificationCenter.default.publisher(for: .extraCommand)) { n in
                guard let c = n.object as? ExtraCommand, view.windowRef.isKey else { return }
                handle(c)
            }
    }
    
    @ViewBuilder private var overlay: some View {
        if let p = palette {
            CommandPaletteOverlay(commands: items, initial: p, context: context,
                                  custom: custom, customPlaceholder: customPlaceholder) {
                palette = nil
                custom = nil
            }
            .id(p + (custom == nil ? "" : "#custom"))
            .transition(.opacity)
        }
    }
    
    private func handle(_ c: ExtraCommand) {
        switch c {
        case .commandPalette: toggle(">")
        case .quickOpen: toggle("")
        case .goToLine: toggle(":")
        case .goToSymbol: toggle("@")
        case .increaseFont: settings.changeFont(1)
        case .decreaseFont: settings.changeFont(-1)
        case .resetFont: settings.resetFont()
        case .toggleAutocomplete: settings.autocompleteEnabled.toggle()
        case .selectInterpreter:
            palette = nil
            view.openInterpreterPicker()
        case .newWindow: view.newWindow()
        case .closeWindow: view.closeWindow()
        case .switchWindow: showWindows()
        case .splitEditor: view.splitEditor()
        case .focusGroup1: view.focusGroup(0)
        case .focusGroup2: view.focusGroup(1)
        case .focusGroup3: view.focusGroup(2)
        case .sourceControl:
            palette = nil
            view.showView(.scm)
        case .newTerminal: view.askNewTerminal()
        case .splitTerminal: view.splitTerminal()
        case .killTerminal: view.killActiveTerminal()
        case .focusNextTerminal: view.focusTerminal(1)
        case .focusPreviousTerminal: view.focusTerminal(-1)
        case .toggleChat: view.toggleChat()
        case .testChord:
            palette = nil
            view.beginTestChord()
        case .layoutChord:
            palette = nil
            view.beginLayoutChord()
        }
    }
    
    // Window: Switch Window… — the windows of Idle open on this iPad
    private func showWindows() {
        let list = WindowManager.windows(current: view.windowRef.window?.windowScene)
        custom = list.map { w in
            PaletteItem(id: w.id, title: w.title, detail: w.isCurrent ? "current window" : nil,
                        icon: .layout, shortcut: nil) { WindowManager.activate(w.session) }
        }
        customPlaceholder = "Select a window to switch to"
        view.menus.close()
        palette = "#windows"
    }
    
    private func toggle(_ initial: String) {
        view.menus.close()
        custom = nil
        if palette == initial { palette = nil; return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        palette = initial
    }
}
