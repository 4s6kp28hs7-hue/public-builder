import SwiftUI
import UIKit
import GameController

// MARK: - Terminal (VS Code integrated terminal look)

// The line where the program waits for input(): the question, then a text field (like the VS Code terminal)
struct TerminalInputRow: View {
    let prompt: String
    var fontSize: CGFloat = 13
    let onSubmit: (String) -> Void
    var agentSuffix = ""                 // "@2": the field of a split terminal that isn't the active one
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(prompt)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xCCCCCC))
            TextField("", text: $text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color.white)
                .tint(Color(hex: 0xCCCCCC))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .focused($focused)
                .onSubmit { send() }
                .agentField("terminal.programInput" + agentSuffix, "Input for the running program (\(prompt))", text: $text,
                            submit: { send() }, focus: { focused = true })
                .frame(maxWidth: .infinity)
        }
        .onAppear { focusSoon() }
        // a new input() with the field still on screen: start empty and keep the keyboard up
        .onChange(of: prompt) { _, _ in
            text = ""
            focusSoon()
        }
    }

    private func send() {
        let value = text
        text = ""
        onSubmit(value)
        focusSoon()
    }

    private func focusSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { focused = true }
    }
}

// The integrated terminal: zsh-style prompt, the commands VS Code types (with the blue / red circle of
// shell integration next to them), the output of the program and, when idle, a prompt to type commands
struct TerminalOutputView: View {
    @ObservedObject var term: TerminalLog
    var fontSize: CGFloat = 13
    var fileName: String = "main.py"                 // shown instead of <exec> in tracebacks
    var sourceLine: (Int) -> String? = { _ in nil }  // the code line printed under each frame
    var onGoToLine: ((Int) -> Void)? = nil
    var prompt: String = "% "
    var running: Bool = false
    var sessionOpen: Bool = false                    // python3 interactive mode: its command is still "running"
    var onCommand: ((String) -> Void)? = nil
    // split terminals: the ids of the terminals that aren't active end with "@<number>", and a tap on the
    // empty space focuses the prompt of this terminal only
    var agentSuffix: String = ""
    var focusKey: String? = nil
    
    enum CommandStatus { case running, success, failure }
    // selection mode: the whole terminal as text you can select with the finger, ⌘A and ⌘C
    @State private var selecting = false
    @State private var copied = false
    
    var body: some View {
        let lines = term.lines.filter { !$0.output }
        return ZStack(alignment: .topTrailing) {
            if selecting {
                selectionView(lines)
            } else {
                outputView(lines)
                TerminalSelectButton(icon: "text.cursor", help: "Select Text") { selecting = true }
                    .agentControl("terminal.selectText" + agentSuffix, "Select Text (to copy it)") { selecting = true }
                    .padding(.top, 4).padding(.trailing, 10)
            }
        }
    }
    
    // All the text of the terminal (tracebacks as they are shown)
    private func plainText(_ lines: [OutLine]) -> String {
        var file = fileName
        return lines.map { l -> String in
            if l.kind == .cmd { file = Traceback.fileOfCommand(l.text) }
            return l.kind == .err ? Traceback.plain(l.text, file: l.file ?? file) : l.text
        }.joined(separator: "\n")
    }
    
    private func selectionView(_ lines: [OutLine]) -> some View {
        let text = plainText(lines)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.cursor").font(.system(size: 11))
                Text("Select text with your finger, then Copy (or ⌘A and ⌘C)")
                    .font(.system(size: 12)).lineLimit(1)
                Spacer()
                Button(copied ? "Copied" : "Copy All") {
                    UIPasteboard.general.string = text
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                .font(.system(size: 12, weight: .semibold))
                .agentControl("terminal.copyAll" + agentSuffix, copied ? "Copied" : "Copy All (the text of the terminal)") {
                    UIPasteboard.general.string = text
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                Button("Done") { selecting = false }
                    .font(.system(size: 12, weight: .semibold))
                    .keyboardShortcut(.cancelAction)
                    .agentControl("terminal.selectDone" + agentSuffix, "Done (stop selecting)") { selecting = false }
            }
            .foregroundStyle(Color(hex: 0xCCCCCC))
            .padding(.horizontal, 12).frame(height: 28)
            .background(Color.white.opacity(0.06))
            SelectableTerminalText(text: text, fontSize: fontSize)
        }
    }
    
    private func outputView(_ lines: [OutLine]) -> some View {
        let status = TerminalOutputView.status(of: lines, running: running || sessionOpen)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { l in
                            lineView(l, status[l.id]).id(l.id)
                        }
                    }
                    .textSelection(.enabled)
                    if let p = term.inputPrompt {
                        TerminalInputRow(prompt: p, fontSize: fontSize, onSubmit: { term.submit?($0) }, agentSuffix: agentSuffix)
                            .id("input")
                    } else if !running || sessionOpen {
                        // python3 interactive: the prompt stays while a line runs (what you type waits its turn)
                        ShellPromptRow(prompt: prompt, fontSize: fontSize, onSubmit: { onCommand?($0) },
                                       agentSuffix: agentSuffix, focusKey: focusKey)
                            .id("prompt")
                        // the empty space under the prompt: a tap there types in the terminal too
                        // agent: skip terminal.input is the field Claude types in
                        Color.clear
                            .frame(maxWidth: .infinity, minHeight: 160)
                            .contentShape(Rectangle())
                            .onTapGesture { NotificationCenter.default.post(name: .terminalFocusPrompt, object: focusKey) }
                    }
                }
                .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 4)
            }
            .onChange(of: lines.count) { _, _ in scrollToEnd(proxy, lines) }
            .onChange(of: running) { _, _ in
                DispatchQueue.main.async { scrollToEnd(proxy, lines) }
            }
            .onChange(of: term.inputPrompt) { _, _ in
                DispatchQueue.main.async { scrollToEnd(proxy, lines) }
            }
            // the panel got shorter or taller (keyboard closed, sash dragged, panel opened low): keep the
            // prompt in view, like the VS Code terminal does
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
                DispatchQueue.main.async { scrollToEnd(proxy, lines) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { scrollToEnd(proxy, lines) }
            }
        }
    }
    
    // A command failed when an error was printed after it (before the next command)
    static func status(of lines: [OutLine], running: Bool) -> [UUID: CommandStatus] {
        var out: [UUID: CommandStatus] = [:]
        var current: UUID?
        var failed = false
        for l in lines {
            if l.kind == .cmd {
                if let c = current { out[c] = failed ? .failure : .success }
                current = l.id
                failed = false
            } else if l.kind == .err {
                failed = true
            }
        }
        if let c = current { out[c] = running ? .running : (failed ? .failure : .success) }
        return out
    }
    
    private var lineHeight: CGFloat { (fontSize * 1.2).rounded() + 1 }
    
    // Claude's lines (a command it typed, what its run printed): an orange edge and tint, and its name
    // on the command, like the lines it changes in the editor
    @ViewBuilder private func lineView(_ l: OutLine, _ st: CommandStatus?) -> some View {
        if l.claude {
            // the name has its own place: over the text it covered the end of the long commands
            HStack(alignment: .top, spacing: 8) {
                lineContent(l, st)
                if l.kind == .cmd { ClaudeTerminalTag(fontSize: fontSize) }
            }
                .background(Color(hex: ClaudeActivity.color).opacity(0.10))
                .overlay(alignment: .leading) {
                    Color(hex: ClaudeActivity.color).frame(width: 2).offset(x: -4)
                }
        } else {
            lineContent(l, st)
        }
    }

    @ViewBuilder private func lineContent(_ l: OutLine, _ st: CommandStatus?) -> some View {
        if l.kind == .cmd {
            Text(l.text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xCCCCCC))
                .frame(maxWidth: .infinity, minHeight: lineHeight, alignment: .leading)
                .overlay(alignment: .leading) { decoration(st).offset(x: -14) }
        } else if l.kind == .err, let tb = Traceback.clean(l.text, file: l.file ?? fileName, source: sourceLine) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tb.indices, id: \.self) { i in tracebackRow(tb[i]) }
                // the line of your file where it happened: one tap opens it
                if let n = Traceback.errorLine(tb), let go = onGoToLine {
                    GoToLineLink(line: n, fontSize: fontSize) { go(n) }
                        .agentControl("terminal.goToLine:\(n)" + agentSuffix, "Go to line \(n) (where the error happened)", role: "link") { go(n) }
                }
            }
        } else {
            Text(l.text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(color(l.kind))
                .frame(maxWidth: .infinity, minHeight: lineHeight, alignment: .leading)
        }
    }
    
    // terminalCommandDecoration colors of VS Code
    @ViewBuilder private func decoration(_ st: CommandStatus?) -> some View {
        switch st {
        case .success:
            Circle().fill(Color(hex: 0x1B81A8)).frame(width: 8, height: 8)
        case .failure:
            Circle().fill(Color(hex: 0xF14C4C)).frame(width: 8, height: 8)
        default:
            Circle().stroke(Color.white.opacity(0.4), lineWidth: 1).frame(width: 8, height: 8)
        }
    }
    
    // A traceback like the one of Python: white text, links on the lines of your file, red error at the end
    @ViewBuilder private func tracebackRow(_ r: Traceback.Line) -> some View {
        switch r.kind {
        case .link(let n):
            TerminalLink(text: r.text, fontSize: fontSize, minHeight: lineHeight) { onGoToLine?(n) }
                .agentControl("terminal.traceback:\(n)" + agentSuffix, "Traceback: \(r.text.trimmingCharacters(in: .whitespaces)) (opens line \(n))",
                              role: "link") { onGoToLine?(n) }
        case .error:
            Text(r.text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xF14C4C))
                .frame(maxWidth: .infinity, minHeight: lineHeight, alignment: .leading)
        case .plain:
            Text(r.text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xCCCCCC))
                .frame(maxWidth: .infinity, minHeight: lineHeight, alignment: .leading)
        }
    }
    
    // Terminal ANSI colors of VS Code (terminal.foreground, ansiRed, ansiBrightBlack)
    private func color(_ k: OutLine.Kind) -> Color {
        switch k {
        case .out, .cmd: return Color(hex: 0xCCCCCC)
        case .err: return Color(hex: 0xF14C4C)
        case .info: return Color(hex: 0x8B8B8B)
        }
    }
    
    private func scrollToEnd(_ proxy: ScrollViewProxy, _ lines: [OutLine]) {
        if term.inputPrompt != nil {
            proxy.scrollTo("input", anchor: .bottom)
        } else if !running || sessionOpen {
            proxy.scrollTo("prompt", anchor: .bottom)
        } else if let last = lines.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }
}

// "Claude" at the end of a command Claude typed in the terminal (like the note on the lines it edits)
struct ClaudeTerminalTag: View {
    var fontSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 4) {
            AIAgentMark(agent: AIAgent.current, size: max(10, fontSize - 2))
            Text(AIAgent.current.name)
                .font(.system(size: max(10, fontSize - 2), weight: .semibold))
                .foregroundStyle(Color(hex: ClaudeActivity.color))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(Color(hex: ClaudeActivity.color).opacity(0.16), in: Capsule())
        // leaves room for the Select Text button in the top right corner of the terminal (it covered the name)
        .padding(.trailing, 30)
        .allowsHitTesting(false)
    }
}

// The prompt at the end of the terminal when nothing is running: type a command and press Return
struct ShellPromptRow: View {
    let prompt: String
    var fontSize: CGFloat = 13
    let onSubmit: (String) -> Void
    var agentSuffix = ""
    var focusKey: String? = nil          // the terminal it belongs to (split terminals)
    @State private var text = ""
    @State private var historyIndex: Int?
    @FocusState private var focused: Bool
    static var history: [String] = []
    private static var inUse: Set<String> = []       // the prompts with the keyboard (split terminals)
    static var typing: Bool { !inUse.isEmpty }       // ⌘K clears the terminal only then
    
    var body: some View {
        // agent: skip the tap only focuses the field; Claude uses terminal.input
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(prompt)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xCCCCCC))
                .fixedSize()
            TextField("", text: $text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(Color(hex: 0xCCCCCC))
                .tint(Color(hex: 0xCCCCCC))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit { send() }
                .agentField("terminal.input" + agentSuffix, "Terminal command line (\(prompt))", text: $text,
                            submit: { send() }, focus: { focused = true })
                .onKeyPress(.upArrow) { older(); return .handled }
                .onKeyPress(.downArrow) { newer(); return .handled }
                .frame(maxWidth: .infinity)
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: focused) { _, f in
            if f { ShellPromptRow.inUse.insert(agentSuffix) } else { ShellPromptRow.inUse.remove(agentSuffix) }
        }
        .onDisappear { ShellPromptRow.inUse.remove(agentSuffix) }
        .onReceive(NotificationCenter.default.publisher(for: .terminalFocusPrompt)) { n in
            // a tap in another terminal (split) isn't for this one
            if let k = n.object as? String, let mine = focusKey, k != mine { return }
            focused = true
        }
    }
    
    private func send() {
        let t = text
        text = ""
        historyIndex = nil
        if !t.trimmingCharacters(in: .whitespaces).isEmpty { ShellPromptRow.history.append(t) }
        onSubmit(t)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { focused = true }
    }
    
    private func older() {
        let h = ShellPromptRow.history
        guard !h.isEmpty else { return }
        let i = max(0, (historyIndex ?? h.count) - 1)
        historyIndex = i
        text = h[i]
    }
    
    private func newer() {
        let h = ShellPromptRow.history
        guard let i = historyIndex else { return }
        if i + 1 < h.count { historyIndex = i + 1; text = h[i + 1] } else { historyIndex = nil; text = "" }
    }
}

// "Go to line 2" under an error, in the link color
struct GoToLineLink: View {
    let line: Int
    let fontSize: CGFloat
    let action: () -> Void
    @State private var hover = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Codicon(.arrowRight, size: 12, color: VS.link)
                Text("Go to line \(line)")
                    .font(.system(size: max(11, fontSize - 1)))
                    .foregroundStyle(VS.link)
                    .underline(hover, color: VS.link)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open the line of the error in the editor")
    }
}

// `File "main.py", line 2, in <module>`: underlined on hover, a tap opens the line (like VS Code links)
struct TerminalLink: View {
    let text: String
    let fontSize: CGFloat
    let minHeight: CGFloat
    let action: () -> Void
    @State private var hover = false
    
    var body: some View {
        Text(text)
            .font(MonoFont.font(fontSize))
            .foregroundStyle(Color(hex: 0xCCCCCC))
            .underline(hover, color: Color(hex: 0x4DAAFC))
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .onTapGesture(perform: action)
            .help("Go to line")
    }
}

// Rebuilds a Python traceback without the frames of Pyodide and of the app,
// so it reads like the one printed by python in a real terminal
enum Traceback {
    struct Line {
        enum Kind { case plain, link(Int), error }
        let text: String
        let kind: Kind
    }
    
    static let workspacePrefix = "/home/pyodide/ws/"
    
    // The same traceback as text (what Claude reads through its tools)
    static func plain(_ text: String, file: String) -> String {
        guard let lines = clean(text, file: file, source: { _ in nil }) else { return text }
        return lines.map(\.text).joined(separator: "\n")
    }

    // The file of a terminal command, as a path of the folder ("python3 /home/pyodide/esinfo/a/b.py" → "a/b.py")
    static func fileOfCommand(_ cmd: String) -> String {
        guard let last = cmd.split(separator: " ").last else { return "main.py" }
        let p = String(last)
        guard p.hasPrefix("/home/pyodide/") else { return p }
        let parts = p.dropFirst("/home/pyodide/".count).split(separator: "/")
        return parts.count > 1 ? parts.dropFirst().joined(separator: "/") : String(parts.last ?? "main.py")
    }

    static func clean(_ text: String, file: String, source: (Int) -> String?) -> [Line]? {
        let raw = text.components(separatedBy: "\n")
        let hasFrames = raw.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("File \"") }
        guard hasFrames || raw.contains(where: { $0.hasPrefix("Traceback (most recent call last)") }) else { return nil }
        // Your code always runs as "<main>"; "<exec>" frames belong to Pyodide and to Idle itself
        let userTag = "<main>"
        var out: [Line] = []
        var keep = true
        var i = 0
        while i < raw.count {
            let line = raw[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Traceback (most recent call last)") {
                out.append(Line(text: "Traceback (most recent call last):", kind: .plain))
                keep = true
            } else if t.hasPrefix("File \"") {
                let afterQuote = t.dropFirst(6)
                let path = String(afterQuote.prefix { $0 != "\"" })
                let rest = String(afterQuote.dropFirst(path.count + 1))       // `, line 2, in <module>`
                let isMain = path == userTag
                let isModule = path.hasPrefix(workspacePrefix)
                let isStdin = path == "<stdin>"              // interactive mode
                keep = isMain || isModule || isStdin
                if keep {
                    let shown = isMain ? file : (isStdin ? path : String(path.dropFirst(workspacePrefix.count)))
                    let n = lineNumber(rest)
                    let kind: Line.Kind = (isMain && n != nil) ? .link(n ?? 1) : .plain
                    out.append(Line(text: "  File \"\(shown)\"\(rest)", kind: kind))
                    // Pyodide has no source for the main code: add the line like python does
                    let next = i + 1 < raw.count ? raw[i + 1] : ""
                    if isMain, !next.hasPrefix("    "), let n = n,
                       let src = source(n)?.trimmingCharacters(in: .whitespaces), !src.isEmpty {
                        out.append(Line(text: "    " + src, kind: .plain))
                    }
                }
            } else if line.hasPrefix("  ") && !t.isEmpty {
                if keep { out.append(Line(text: line, kind: .plain)) }
            } else if !t.isEmpty {
                keep = true
                out.append(Line(text: line, kind: .plain))
            }
            i += 1
        }
        // A traceback with no frame of yours (an error inside a library call): keep at least the message
        if !out.contains(where: { if case .link = $0.kind { return true }; return false }),
           out.count == 1, out.first?.text.hasPrefix("Traceback") == true {
            return nil
        }
        // The message at the end is the line that matters: red, like the errors of VS Code
        if let last = out.lastIndex(where: { !$0.text.hasPrefix(" ") && !$0.text.hasPrefix("Traceback") }) {
            for j in last..<out.count where !out[j].text.hasPrefix(" ") {
                out[j] = Line(text: out[j].text, kind: .error)
            }
        }
        return out.isEmpty ? nil : out
    }
    
    // The deepest line of your file in the traceback (where the error happened)
    static func errorLine(_ lines: [Line]) -> Int? {
        for l in lines.reversed() {
            if case .link(let n) = l.kind { return n }
        }
        return nil
    }
    
    private static func lineNumber(_ rest: String) -> Int? {
        guard let r = rest.range(of: "line ") else { return nil }
        return Int(rest[r.upperBound...].prefix { $0.isNumber })
    }
}

// MARK: - Workbench state

// .ext: a view of an extension (ExtensionHost.activeSide)
enum SideView: String { case explorer, search, scm, debug, extensions, testing, liveShare, ext }
enum PanelTab: String, CaseIterable {
    case problems, output, debugConsole, terminal, ports, testResults
    case ext                  // a view of an extension (ExtensionHost.activePanel): its tab is drawn apart
    static var allCases: [PanelTab] { [.problems, .output, .debugConsole, .terminal, .ports, .testResults] }
    var title: String {
        switch self {
        case .problems: return "PROBLEMS"
        case .output: return "OUTPUT"
        case .debugConsole: return "DEBUG CONSOLE"
        case .terminal: return "TERMINAL"
        case .ports: return "PORTS"
        case .testResults: return "TEST RESULTS"
        case .ext: return ExtensionHost.shared.views.first { $0.id == ExtensionHost.shared.activePanel }?.title.uppercased() ?? "EXTENSION"
        }
    }
}

// Editors that aren't files (they open as tabs, like the Settings editor of VS Code)
enum SpecialTab: RawRepresentable, Identifiable, Hashable {
    case settings, cheatSheet, keybindings, settingsJSON, keybindingsJSON, browser
    case ext(String)              // a view of an extension in the editor area ("ext:<view id>")

    init?(rawValue: String) {
        switch rawValue {
        case "settings": self = .settings
        case "cheatSheet": self = .cheatSheet
        case "keybindings": self = .keybindings
        case "settingsJSON": self = .settingsJSON
        case "keybindingsJSON": self = .keybindingsJSON
        case "browser": self = .browser
        default:
            guard rawValue.hasPrefix("ext:"), rawValue.count > 4 else { return nil }
            self = .ext(String(rawValue.dropFirst(4)))
        }
    }
    var rawValue: String {
        switch self {
        case .settings: return "settings"
        case .cheatSheet: return "cheatSheet"
        case .keybindings: return "keybindings"
        case .settingsJSON: return "settingsJSON"
        case .keybindingsJSON: return "keybindingsJSON"
        case .browser: return "browser"
        case .ext(let id): return "ext:" + id
        }
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .settings: return "Settings"
        case .cheatSheet: return "Cheat Sheet"
        case .keybindings: return "Keyboard Shortcuts"
        case .settingsJSON: return "settings.json"
        case .keybindingsJSON: return "keybindings.json"
        case .browser: return "Browser"
        case .ext(let id): return ExtensionHost.shared.views.first { $0.id == id }?.title ?? id
        }
    }
    var icon: CI {
        switch self {
        case .settings: return .settingsGear
        case .cheatSheet: return .book
        case .keybindings: return .keyboard
        case .settingsJSON, .keybindingsJSON: return .json
        case .browser: return .globe
        case .ext: return .extensions
        }
    }
}

enum ActiveSheet: Identifiable {
    case folder
    var id: String { "folder" }
}

// The inline text field of the Explorer (new file / new folder / rename)
struct InlineEdit: Equatable {
    enum Kind { case newFile, newFolder, rename, saveAs }
    let kind: Kind
    let folder: String      // where the new item goes (or the parent of the renamed one)
    let path: String?       // the item being renamed
}

struct ContentView: View {
    @StateObject var ws = Workspace()
    @StateObject var py = PythonRunner()
    // the terminals of the TERMINAL panel (terminal 1 = py; the others have their own Python)
    @StateObject var terms = TerminalManager()
    @StateObject var editor = EditorController()
    // The chats with the AIs (on the right). Kept with @State, not @StateObject: the window doesn't redraw at
    // every word Claude writes, only the Chat panel (it observes the store itself)
    @State var codeEdit: CodeEdit?                 // the changes proposed in a chat (CodeEditView.swift)
    @State var chat = ChatStore()
    // where Claude is working (the orange lines in the editor)
    @ObservedObject var claudeActivity = ClaudeActivity.shared
    // the linter of Python (notes at the end of the lines, PROBLEMS)
    @ObservedObject var lint = LintStore.shared
    // the tests of the folder: Testing view, TEST RESULTS, icons in the margin (Testing.swift)
    @StateObject var tests = TestStore()
    @State var showChat = false
    // the secondary side bar: the chats, and the Live Preview while it's open
    enum SideTab { case chat, preview }
    @State var sideTab: SideTab = .chat
    @State var previewWasOpen = false              // the bar was closed with the preview in it
    @ObservedObject var settings = SettingsStore.shared
    @StateObject var menus = MenuCenter()          // the open menu of this window
    @State var windowRef = WindowRef()             // the iPadOS window that shows this workbench
    
    // Editor groups (split editors) and their layout
    @State var groups: [EditorGroupState] = [EditorGroupState()]
    @State var focusedGroup = 0
    @State var editorLayout: EditorLayout = .single
    @State var dropTarget: Int?                    // the group a tab is being dragged onto
    // the size of each group (side by side or one above the other), and of the 2x2 grid: dragged with the
    // line between the groups (sash.editorGroup.N, sash.editorGrid.columns / .rows), double tap = equal
    @State var groupWeights: [UUID: CGFloat] = [:]
    @State var groupSashStart: (CGFloat, CGFloat)?
    @State var gridSplit = CGSize(width: 0.5, height: 0.5)
    @State var gridSashStart: CGFloat?
    
    // Name of the terminal, like VS Code: zsh, then Python (Run) or Python Debug Console (Debug)
    @State var terminalTitle = "zsh"

    // Parts of the workbench
    @State var showSidebar = true
    @State var sideView: SideView = .explorer
    @AppStorage("wb.sidebarW") var sidebarWidth: Double = 260
    @State var sidebarBase: Double?
    @State var showPanel = true
    @AppStorage("wb.panelH") var panelHeight: Double = 230
    @State var panelBase: Double?
    @State var panelMaximized = false
    @State var panelTab: PanelTab = .terminal
    @State var showPreview = false          // the Live Preview in the secondary side bar (instead of the PDF)
    @AppStorage("wb.pdfW") var pdfWidth: Double = 360
    @State var pdfBase: Double?
    @State var showSymbols = (GCKeyboard.coalesced == nil)
    @State var specials: [SpecialTab] = []
    @State var activeSpecial: SpecialTab?
    @State var hiddenByTyping = false
    @State var narrow = false
    @State var showSettings = false              // Settings: a window over everything
    @State var showInterpreter = false           // the "Select Interpreter" quick pick
    @State var showAccount = false               // Accounts: profiles, photo, sync, statistics
    @State var showFocusMenu = false             // the list of the Focus (title bar)
    @State var focusEditing = false              // the editor of a Focus (new or existing)
    @State var focusToEdit: FocusMode?
    @State var menuBarWidth: CGFloat = 400
    @State var compare: TimelineCompare?          // Timeline: a saved version compared with the file
    
    // Source Control (GitHub)
    @StateObject var git = GitStore()
    @ObservedObject var remote = RemoteSession.shared
    @ObservedObject var extensions = ExtensionHost.shared
    @ObservedObject var live = LiveShare.shared
    @ObservedObject var about = AboutPresenter.shared
    @ObservedObject var howTo = HowToPresenter.shared
    @ObservedObject var notifications = AppNotifications.shared
    @State var extensionDetails: ExtensionManifest?
    @State var showRemotePicker = false
    @State var showRemoteKey = false
    @State var gitPick: GitQuickPick?          // Checkout to… / Merge / Delete Branch / stashes
    @State var gitPatch: GitPatch?             // a file of a commit (GRAPH)
    @State var showPullRequest = false
    @ObservedObject var gitAccount = GitAccount.shared
    @State var gitDiff: GitChange?                // the diff of a changed file
    @State var showRepoPicker = false             // "Clone Repository": the list of the repositories

    // Sheets and dialogs
    @State var sheet: ActiveSheet?
    @State var folderToDelete: String?
    @State var fileToDelete: String?
    @State var inlineEdit: InlineEdit?
    @State var inlineText = ""

    // Side bar sections
    @State var explorerOpen = true
    @State var outlineOpen = false
    @State var timelineOpen = false
    @State var showAIMenu = false            // the AI panel (the robot of the title bar)
    @State var showLayoutMenu = false        // Customize Layout (the button of the title bar)
    @State var zenSaved: [Bool]? = nil       // Zen Mode: what was showing before (side bar, panel, chat, PDF)
    @State var varsOpen = true
    @State var watchOpen = true
    @State var stackOpen = true
    @State var bpOpen = true
    @State var localsOpen = true
    @State var globalsOpen = false

    // Search view
    @State var searchQuery = ""
    @State var searchCase = false
    @State var searchWord = false
    @State var searchRegex = false
    @State var searchReplace = ""
    @State var searchShowReplace = false
    @State var searchShowDetails = false
    @State var searchInclude = ""
    @State var searchExclude = ""
    @State var collapsedResults: Set<String> = []

    // Go › Back / Forward
    @State var history: [String] = []
    @State var historyIndex = -1
    @State var navigating = false

    // MARK: Body

    var body: some View {
        // The workbench starts below the iPadOS status bar and window controls (they can't be removed):
        // only the colors of the title bar extend behind them
        GeometryReader { geo in
            let _ = RenderWatch.tick()
            workbench(geo.size)
        }
        // a window over the workbench is modal (VoiceOver and Claude see only the window)
        .accessibilityHidden(windowOpen)
        .background(alignment: .top) { VS.titleBar.ignoresSafeArea() }
        .background(webHost)
        .coordinateSpace(.workbench)
        .modifier(ShakeOnTick(tick: extensions.shake))
        .overlay {
            PlotWindow(py: py)          // over the editor, under Settings and the other windows
            settingsOverlay
        }
        .overlay { interpreterOverlay }
        .overlay { accountOverlay }
        .overlay { compareOverlay }
        .overlay { proOverlays }
        .overlay { vizOverlay }
        .overlay { LivePreviewFullScreen() }
        .modifier(PaletteHost(view: self))
        .overlay { MenuLayer() }        // over everything: the menus of the windows (Settings, Focus…) too
        .background(WindowProbe(ref: windowRef, title: ws.folderTitle))
        .preferredColorScheme(.dark)
        .tint(VS.accent)
        .modifier(WorkbenchEvents(view: self))
        // "Open in Idle Pro" (Share sheet, Files): the file is copied into the open folder and opened
        .onOpenURL { url in
            guard url.isFileURL else { return }
            if let p = ws.importShared(url) {
                activate(p)
                AppNotifications.shared.post("Opened \(Workspace.displayName(p)) in \(ws.folderTitle).")
            } else {
                ws.notice = "\(url.lastPathComponent) couldn't be opened in Idle Pro."
            }
        }
        .environmentObject(menus)
    }

    private var webHost: some View {
        ZStack {
            WebHost(webView: py.webView)
                .id(ObjectIdentifier(py.webView))
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
            // the Pythons of the extra terminals (split terminal): each one its own web view
            ForEach(terms.extraRunners, id: \.self) { r in
                WebHost(webView: r.webView)
                    .id(ObjectIdentifier(r.webView))
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }
            // the C/C++ compiler (CRuntime.swift), created the first time it's needed
            ClangHostView()
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
            // the engine of the extensions (one Web Worker per extension)
            EngineHostView()
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var settingsOverlay: some View {
        if showSettings {
            SettingsOverlay(layout: settingsLayoutRows, onDeleteChats: { for c in chat.library.chats { chat.delete(c) } }, onOpen: { tab in
                // the floating Settings closes and the page opens as a tab of the editor
                withAnimation(.easeOut(duration: 0.15)) { showSettings = false }
                openSpecial(tab)
            }) { withAnimation(.easeOut(duration: 0.15)) { showSettings = false } }
                .transition(.opacity)
        }
    }
    
    // a window is open over the workbench (Claude and VoiceOver see only it)
    var windowOpen: Bool {
        if codeEdit != nil { return true }
        return showSettings || showInterpreter || showAccount || compare != nil || py.viz != nil || py.vizLoading
            || gitDiff != nil || gitPick != nil || gitPatch != nil || showPullRequest || showRepoPicker
            || remote.question != nil || showRemoteKey || showRemotePicker || showFocusMenu || focusEditing || showLayoutMenu || showAIMenu
            || about.shown || howTo.shown || extensions.inputBox != nil || extensions.quickPick != nil || extensionDetails != nil
            || extensions.trustPrompt != nil || extensions.newExtensionOpen
    }

    @ViewBuilder private var interpreterOverlay: some View {
        if showInterpreter {
            InterpreterPicker(onOpenSettings: { openSettings() },
                              onClose: { showInterpreter = false })
                .agentWindow("interpreter", "Select Interpreter (Python versions)") { showInterpreter = false }
        }
    }
    
    @ViewBuilder private var accountOverlay: some View {
        if showAccount {
            AccountOverlay { withAnimation(.easeOut(duration: 0.15)) { showAccount = false } }
                .transition(.opacity)
                .agentWindow("accounts", "Accounts (profiles, sync, statistics)") {
                    withAnimation(.easeOut(duration: 0.15)) { showAccount = false }
                }
        }
    }
    
    @ViewBuilder private var compareOverlay: some View {
        if let c = compare {
            CompareOverlay(compare: c, current: ws.content(of: c.file),
                           onRestore: { restore(c.entry, file: c.file); compare = nil },
                           onClose: { compare = nil })
                .agentWindow("compare", "Compare with Local History") { compare = nil }
        }
    }
    
    @ViewBuilder private var vizOverlay: some View {
        if py.vizLoading && py.viz == nil {
            VisualizerLoadingOverlay(fileName: ws.activeName ?? "", steps: py.vizSteps, limit: PythonRunner.vizLimit,
                                     onStop: { py.stopVisualizing() }, onClose: { py.cancelVisualizing() })
                .agentWindow("visualizer", "Visualize (loading)") { py.cancelVisualizing() }
        } else if let t = py.viz {
            VisualizerOverlay(trace: t, fileName: py.vizFile ?? "") {
                withAnimation(.easeOut(duration: 0.18)) { py.viz = nil }
            }
            .transition(.opacity)
            .agentWindow("visualizer", "Visualize step by step") {
                withAnimation(.easeOut(duration: 0.18)) { py.viz = nil }
            }
        }
    }

    // MARK: Layout

    private func workbench(_ size: CGSize) -> some View {
        LaunchGuard.mark("drawing: window")
        let w = size.width
        let isNarrow = w < 700
        return VStack(spacing: 0) {
            AnyView(titleBar(w))
            Group {
                if settings.modernLayout {
                    modernBody(size, isNarrow)
                } else {
                    classicBody(size, isNarrow)
                }
            }
            .frame(maxHeight: .infinity)
            if settings.showStatusBar {
                AnyView(statusBar)
            } else {
                // status bar hidden (Customize Layout): the edge of the screen still takes the color of the AI at work
                Color.clear
                    .frame(height: 0)
                    .background { ClaudeEdge(base: Color.clear).ignoresSafeArea(edges: .bottom) }
            }
        }
        // .top: if something doesn't fit (keyboard on screen), the title bar and the tabs stay in sight
        .frame(width: size.width, height: size.height, alignment: .top)
        .onAppear {
            narrow = isNarrow
            if isNarrow { showSidebar = false }
        }
        .onChange(of: isNarrow) { _, n in
            narrow = n
            withAnimation(.easeInOut(duration: 0.2)) { showSidebar = !n }
        }
    }
    
    // The classic layout: the parts touch each other, separated by 1 px lines
    private func classicBody(_ size: CGSize, _ isNarrow: Bool) -> some View {
        let w = size.width
        return HStack(spacing: 0) {
            if settings.showActivityBar { activityBar }
            if showSidebar && !isNarrow {
                sideBar
                    .frame(width: clampedSidebar(w))
                    .overlay(alignment: .trailing) { sidebarSash(w).offset(x: 5) }
                    .zIndex(2)
            }
            centerColumn(size)
                .overlay(alignment: .leading) { narrowSideBar(w, isNarrow) }
                .zIndex(1)
            if secondaryOpen && !isNarrow {
                AnyView(secondarySideBar)
                    .frame(width: clampedPDF(w))
                    .overlay(alignment: .leading) { pdfSash(w).offset(x: -5) }
                    .zIndex(2)
            }
        }
        .background(VS.editor)
        .clipped()
    }
    
    // The modern UI of VS Code: activity bar + side bar, editor, panel and PDF are rounded cards
    // on the window background, 4 pt apart
    private func modernBody(_ size: CGSize, _ isNarrow: Bool) -> some View {
        let w = size.width
        let g = VS.cardGap
        let sideOpen = showSidebar && !isNarrow
        return HStack(spacing: g) {
            HStack(spacing: 0) {
                if settings.showActivityBar { activityBar }
                if sideOpen {
                    sideBar.frame(width: clampedSidebar(w))
                }
            }
            .vsCard(VS.sideBar)
            .overlay(alignment: .trailing) {
                if sideOpen { sidebarSash(w).offset(x: 5 + g / 2) }
            }
            .zIndex(2)
            centerColumn(size)
                .overlay(alignment: .leading) { narrowSideBar(w, isNarrow) }
                .zIndex(1)
            if secondaryOpen && !isNarrow {
                AnyView(secondarySideBar)
                    .frame(width: clampedPDF(w))
                    .vsCard(VS.sideBar)
                    .overlay(alignment: .leading) { pdfSash(w).offset(x: -5 - g / 2) }
                    .zIndex(2)
            }
        }
        .padding(.horizontal, g)
        .padding(.bottom, g)
        .background(VS.titleBar)
    }
    
    // Narrow windows: the side bar opens over the editor
    @ViewBuilder private func narrowSideBar(_ w: CGFloat, _ isNarrow: Bool) -> some View {
        if showSidebar && isNarrow {
            sideBar
                .frame(width: min(300, w - 90))
                .modifier(NarrowCard(modern: settings.modernLayout))
                .shadow(color: Color.black.opacity(0.5), radius: 12)
                .transition(.move(edge: .leading))
        }
    }

    // the editor keeps at least this width: the side bars give up room first (like VS Code)
    static let minEditorWidth: CGFloat = 300
    
    func clampedSidebar(_ w: CGFloat) -> CGFloat {
        let wanted = min(max(CGFloat(sidebarWidth), 170), max(170, w * 0.5))
        let other: CGFloat = secondaryOpen && !narrow ? 220 : 0
        let room = w - VS.activityBarWidth - other - ContentView.minEditorWidth
        return max(170, min(wanted, room))
    }

    func clampedPDF(_ w: CGFloat) -> CGFloat {
        let wanted = min(max(CGFloat(pdfWidth), 220), max(220, w * 0.45))
        let side: CGFloat = showSidebar && !narrow ? clampedSidebar(w) : 0
        let room = w - VS.activityBarWidth - side - ContentView.minEditorWidth
        return max(220, min(wanted, room))
    }

    private func sidebarSash(_ w: CGFloat) -> some View {
        Sash(axis: .vertical, onChange: { dx in
            if sidebarBase == nil { sidebarBase = Double(clampedSidebar(w)) }
            sidebarWidth = min(max((sidebarBase ?? 260) + Double(dx), 170), Double(w) * 0.5)
        }, onEnd: { sidebarBase = nil }, onDoubleTap: { sidebarWidth = 260 },
           agentID: "sash.sideBar", agentLabel: "Width of the side bar")
    }

    private func pdfSash(_ w: CGFloat) -> some View {
        Sash(axis: .vertical, onChange: { dx in
            if pdfBase == nil { pdfBase = Double(clampedPDF(w)) }
            pdfWidth = min(max((pdfBase ?? 360) - Double(dx), 220), Double(w) * 0.45)
        }, onEnd: { pdfBase = nil }, onDoubleTap: { pdfWidth = 360 },
           agentID: "sash.secondarySideBar", agentLabel: "Width of the secondary side bar")
    }

    // Editor group above, panel below (two cards in the modern UI)
    private func centerColumn(_ size: CGSize) -> some View {
        let modern = settings.modernLayout
        let maxPanel = max(120, size.height - VS.titleBarHeight - VS.statusBarHeight - 110)
        let h = panelMaximized ? maxPanel : min(max(CGFloat(panelHeight), 90), maxPanel)
        return VStack(spacing: modern ? VS.cardGap : 0) {
            editorGroup
                .frame(maxHeight: .infinity)
                .modifier(CardIf(on: modern, bg: VS.editor))
            if showPanel {
                AnyView(panelView)
                    .frame(height: h)
                    .modifier(CardIf(on: modern, bg: VS.panel))
                    .overlay(alignment: .top) {
                        Sash(axis: .horizontal, onChange: { dy in
                            if panelBase == nil { panelBase = Double(h) }
                            panelMaximized = false
                            panelHeight = min(max((panelBase ?? 230) - Double(dy), 90), Double(maxPanel))
                        }, onEnd: { panelBase = nil }, onDoubleTap: { panelMaximized.toggle() },
                           agentID: "sash.panel", agentLabel: "Height of the panel")
                        .offset(y: modern ? -5 - VS.cardGap / 2 : -5)
                    }
            }
        }
        .background(modern ? Color.clear : VS.editor)
    }

    // MARK: Commands

    func perform(_ c: AppCommand) {
        switch c {
        case .newFile: startInline(.newFile, in: currentFolder)
        case .newFolder: startInline(.newFolder, in: currentFolder)
        case .visualize:
            if settings.vizEnabled {
                visualizeTapped()
            } else {
                ws.notice = "Turn on the step-by-step visualizer in Settings › Editor."
            }
        case .openFolder: sheet = .folder
        case .save: ws.flush()
        case .closeTab: closeActiveEditor()
        case .share: shareFile()
        case .nextTab: cycleTab(1)
        case .previousTab: cycleTab(-1)
        case .indent: editor.indent()
        case .outdent: editor.outdent()
        case .toggleComment: editor.toggleComment()
        case .run: if !py.running { runTapped() }
        case .debug:
            if py.debug != nil { py.debugCommand("continue") } else { debugTapped() }
        case .stop: if remote.running { remote.stop() } else if py.running { py.stop() }
        case .clearTerminal: clearActiveTerminal()
        case .goToError: goToError()
        case .debugContinue: py.debugCommand("continue")
        case .stepOver: py.debugCommand("over")
        case .stepInto: py.debugCommand("into")
        case .stepOut: py.debugCommand("out")
        case .stepBack: py.debugCommand("back")
        case .reverseContinue: py.debugCommand("rcontinue")
        case .toggleExplorer: if GlobalKeys.once("sideBar") { toggleSidebar() }
        case .toggleTerminal: if GlobalKeys.once("panel") { togglePanel(.terminal) }
        case .toggleSymbols:
            withAnimation(.easeInOut(duration: 0.2)) { showSymbols.toggle() }
        case .togglePDF:
            // ⌥⌘B: the secondary side bar (Chat, Live Preview, local AI), like VS Code
            if GlobalKeys.once("secondary") { toggleSecondarySideBar() }
        case .cheatSheet: if settings.cheatEnabled { openSpecial(.cheatSheet) }
        case .browser: openBrowser()
        case .settings:
            if showSettings {
                withAnimation(.easeOut(duration: 0.15)) { showSettings = false }
            } else {
                openSettings()
            }
        case .showExplorer: showView(.explorer)
        case .showSearch: showView(.search)
        case .showDebugView: showView(.debug)
        case .showProblems: togglePanel(.problems)
        case .quickOpen: ExtraCommand.quickOpen.send()
        case .goToLine: ExtraCommand.goToLine.send()
        case .goBack: navigate(-1)
        case .goForward: navigate(1)
        case .showExtensions: showView(.extensions)
        case .find: if ws.activeName != nil && activeSpecial == nil { editor.find.open(replace: false) }
        case .replace: if ws.activeName != nil && activeSpecial == nil { editor.find.open(replace: true) }
        case .findNext: if editor.find.visible { editor.find.next() } else { editor.find.open(replace: false) }
        case .findPrevious: if editor.find.visible { editor.find.previous() } else { editor.find.open(replace: false) }
        case .saveAll: ws.flush()
        }
    }

    func showView(_ v: SideView) {
        if showSidebar && sideView == v && !narrow {
            withAnimation(.easeInOut(duration: 0.15)) { showSidebar = false }
        } else {
            sideView = v
            withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true }
        }
    }

    // a view of an extension: tapping its icon again hides the side bar (like the others)
    func showExtView(_ id: String) {
        if showSidebar && sideView == .ext && extensions.activeSide == id && !narrow {
            withAnimation(.easeInOut(duration: 0.15)) { showSidebar = false }
        } else {
            extensions.activeSide = id
            sideView = .ext
            withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true }
        }
    }

    // an extension asked to show one of its views or an OUTPUT channel
    func applyExtensionReveal() {
        // the tabs of views that an extension disposed (or of an extension that stopped) close
        let alive = Set(extensions.views.filter { $0.location == "editor" }.map(\.id))
        for t in specials { if case .ext(let id) = t, !alive.contains(id) { closeSpecial(t) } }
        var stale: [(Int, SpecialTab)] = []
        for i in groups.indices where i != focusedGroup {
            for t in groups[i].specials { if case .ext(let id) = t, !alive.contains(id) { stale.append((i, t)) } }
        }
        for (i, t) in stale.reversed() where groups.indices.contains(i) { closeSpecial(t, in: i) }
        let target = extensions.revealTarget
        if target.hasPrefix("editor:") {
            let id = String(target.dropFirst(7))
            if alive.contains(id) { openSpecial(.ext(id)) }
            return
        }
        switch target {
        case "sidebar":
            sideView = .ext
            withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true }
        case "panel":
            panelTab = .ext
            withAnimation(.easeInOut(duration: 0.15)) { showPanel = true }
        case "output":
            panelTab = .output
            withAnimation(.easeInOut(duration: 0.15)) { showPanel = true }
        default:
            break
        }
    }

    func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.15)) { showSidebar.toggle() }
    }

    // ⌘J / ⇧⌘M: show the panel on that tab, or hide it when it's already showing it
    func togglePanel(_ tab: PanelTab) {
        hiddenByTyping = false
        if showPanel && panelTab == tab {
            withAnimation(.easeInOut(duration: 0.15)) { showPanel = false }
        } else {
            panelTab = tab
            withAnimation(.easeInOut(duration: 0.15)) { showPanel = true }
        }
    }

    func openSettings() {
        menus.close()
        editor.dismissKeyboard()
        withAnimation(.easeOut(duration: 0.15)) { showSettings = true }
    }
    
    func openAccount() {
        menus.close()
        editor.dismissKeyboard()
        withAnimation(.easeOut(duration: 0.15)) { showAccount.toggle() }
    }
    
    func openInterpreterPicker() {
        menus.close()
        editor.dismissKeyboard()
        showInterpreter.toggle()
    }
    
    func openSpecial(_ t: SpecialTab) {
        // Settings is a window over everything (like the first Idle), not an editor tab
        if t == .settings { openSettings(); return }
        // already open in another group: that group comes to the front; otherwise it opens here
        if !specials.contains(t), let j = groups.indices.first(where: { $0 != focusedGroup && groups[$0].specials.contains(t) }) {
            focusGroup(j)
        }
        if t == .cheatSheet && activeSpecial != t { CheatSheetStore.shared.follow(ws.activeName) }
        if !specials.contains(t) { specials.append(t) }
        activeSpecial = t
        editor.dismissKeyboard()
    }

    func closeSpecial(_ t: SpecialTab) {
        specials.removeAll { $0 == t }
        if activeSpecial == t { activeSpecial = specials.last }
        closeFocusedGroupIfEmpty()
        browserTabClosed()
    }

    // MARK: The integrated browser

    // View › Browser (⌥⌘/), the globe of the title bar: when the browser is open, the list of its tabs
    func openBrowser(_ url: URL? = nil) {
        let b = BrowserStore.shared
        if let u = url {
            b.newPage(u)
        } else if browserIsOpen && !b.pages.isEmpty {
            browserQuickPick()
            return
        } else {
            b.ensurePage()
        }
        openSpecial(.browser)
    }

    var browserIsOpen: Bool { specials.contains(.browser) || groups.contains { $0.specials.contains(.browser) } }

    // Browser: Quick Open Browser Tab… (⇧⌘A)
    func browserQuickPick() {
        let b = BrowserStore.shared
        let pages = b.pages
        var items = pages.map { $0.displayTitle + ($0.url.isEmpty ? "" : "  —  " + $0.url) }
        items.append("+ New Browser Tab")
        if !pages.isEmpty { items.append("✕ Close All Browser Tabs") }
        extensions.quickPick = ExtQuickPick(placeholder: "Select a browser tab", items: items) { i in
            guard let i = i else { return }
            if i < pages.count {
                b.activeID = pages[i].id
                openSpecial(.browser)
            } else if i == pages.count {
                b.newPage()
                openSpecial(.browser)
            } else {
                closeAllBrowserTabs()
            }
        }
    }

    func closeAllBrowserTabs() {
        BrowserStore.shared.closeAll()
        for i in groups.indices where groups[i].specials.contains(.browser) { closeSpecial(.browser, in: i) }
        if specials.contains(.browser) { closeSpecial(.browser) }
    }

    // the last browser tab closed: its pages go away
    func browserTabClosed() {
        if !browserIsOpen && !BrowserStore.shared.pages.isEmpty { BrowserStore.shared.closeAll() }
    }

    func closeActiveEditor() {
        if let s = activeSpecial { closeSpecial(s) } else if let n = ws.activeName { ws.close(n) }
    }

    func activate(_ name: String) {
        activeSpecial = nil
        if ws.activeName != name { ws.open(name) }
        if Workspace.isPython(name) { lint.schedule(ws.fileKey(name), ws.content(of: name), py, delay: 0.4) }
    }

    // A quick prompt from the Command Palette: to the chat, else copied for the AI app
    func askAI(_ prompt: String) {
        chat.library.refreshLocal()
        if chat.canAsk {
            openChat()
            chat.ask(prompt)
        } else {
            UIPasteboard.general.string = prompt
            AppNotifications.shared.post("Copied: paste it in the \(panelAI.name) app (with the Idle Pro connector on).")
        }
    }

    // Format Document (⇧⌥F): black when installed, otherwise a basic tidy-up; it can be undone
    func formatDocument() {
        // a formatter of an extension for this language (it wins over the one of Python)
        if let n = ws.activeName, extensions.hasFormatter(for: n), let tv = editor.textView,
           let all = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument) {
            let text = tv.text ?? ""
            extensions.format(file: n, text: text) { out, msg in
                guard let t = out else { AppNotifications.shared.post(msg); return }
                if t != text, tv.text == text {
                    let caret = tv.selectedRange.location
                    tv.replace(all, withText: t)
                    tv.selectedRange = NSRange(location: min(caret, (t as NSString).length), length: 0)
                }
            }
            return
        }
        guard let n = ws.activeName, Workspace.isPython(n) || ["go", "zig"].contains(Workspace.ext(n)), let tv = editor.textView,
              let all = tv.textRange(from: tv.beginningOfDocument, to: tv.endOfDocument) else {
            AppNotifications.shared.post("Format Document works on Python, Go and Zig files.")
            return
        }
        let text = tv.text ?? ""
        let show: (String?, String) -> Void = { out, msg in
            guard let t = out else { AppNotifications.shared.post(msg); return }
            if t != text, tv.text == text {
                let caret = tv.selectedRange.location
                tv.replace(all, withText: t)
                tv.selectedRange = NSRange(location: min(caret, (t as NSString).length), length: 0)
            }
            if !msg.isEmpty { AppNotifications.shared.post(msg) }
        }
        if Workspace.isPython(n) { lint.format(text, py, done: show) } else { py.formatCode(text, zig: Workspace.ext(n) == "zig", done: show) }
    }

    func cycleTab(_ d: Int) {
        let tabs = ws.openNames
        guard tabs.count > 1, let a = ws.activeName, let i = tabs.firstIndex(of: a) else { return }
        activate(tabs[(i + d + tabs.count) % tabs.count])
    }

    // MARK: Go › Back / Forward

    func recordHistory(_ name: String?) {
        guard let n = name, !navigating else { return }
        if historyIndex >= 0, historyIndex < history.count, history[historyIndex] == n { return }
        if historyIndex < history.count - 1 { history.removeSubrange((historyIndex + 1)...) }
        history.append(n)
        if history.count > 50 { history.removeFirst() }
        historyIndex = history.count - 1
    }

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex >= 0 && historyIndex < history.count - 1 }

    func navigate(_ d: Int) {
        var i = historyIndex + d
        while i >= 0 && i < history.count {
            let n = history[i]
            if ws.isListed(n) {          // also PDFs and the other files that aren't text
                navigating = true
                historyIndex = i
                activate(n)
                DispatchQueue.main.async { navigating = false }
                return
            }
            i += d
        }
    }

    // MARK: Errors on the line

    // Opens the file of the error (if needed) and puts the cursor on the line
    func goTo(line: Int, in file: String?) {
        activeSpecial = nil
        if let f = file, ws.activeName != f, ws.names.contains(f) {
            ws.open(f)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { editor.goTo(line: line) }
        } else {
            editor.goTo(line: line)
        }
    }

    func goToError() {
        guard let l = py.errorLine else { return }
        goTo(line: l, in: py.errorFile)
    }

    // MARK: Sharing

    // Shares a copy of the file (AirDrop, Messages, Mail, Save to Files…)
    func shareFile(_ name: String? = nil) {
        guard let n = name ?? ws.activeName else { return }
        ws.flush()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(Workspace.displayName(n))
        do {
            try ws.content(of: n).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            ws.notice = "Couldn't prepare \(n) for sharing."
            return
        }
        guard let top = Prompt.topController() else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
        }
        top.present(vc, animated: true)
    }

    // MARK: Events

    func handleDebugPause(_ paused: Bool) {
        // Like VS Code: the Run and Debug view opens when the debugger stops
        if paused {
            sideView = .debug
            if !narrow { withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true } }
        }
    }

    // The program is waiting for input(): make sure the terminal is visible so the answer can be typed there
    func handleInputWait(_ waiting: Bool) {
        guard waiting else { return }
        hiddenByTyping = false
        panelTab = .terminal
        withAnimation(.easeInOut(duration: 0.2)) { showPanel = true }
    }

    func handleScene(_ phase: ScenePhase) {
        if phase == .active {
            if LaunchOptions.current.connector { BridgeClient.shared.wake() }   // iOS closed the connector in the background
            if LaunchOptions.current.settingsFiles { SettingsFiles.sync() }    // settings.json may have been edited in Files
            Perf.phase = "Coming back to the app"
            ws.refreshInBackground()
            remote.wake()                       // iOS closes the SSH connection in the background: it connects again
            // Settings Sync: changes made on another device arrive when you come back to the app
            let acct = AccountStore.shared
            if acct.autoSync && acct.syncFolderName != nil { acct.syncNow() }
        } else {
            ws.flush(sync: true)
            CodingStats.shared.flushActivity()
        }
    }

    func applyTint() {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
            .forEach { $0.tintColor = Theme.uiBlue }
        UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = Theme.uiBlue
    }

    // MARK: Terminal hiding while typing

    func handleEditing(_ editing: Bool) {
        if editing {
            guard settings.hideTerminalWhileTyping, showPanel, !py.waitingInput else { return }
            hiddenByTyping = true
            withAnimation(.easeInOut(duration: 0.2)) { showPanel = false }
        } else {
            restoreTerminalIfHidden()
        }
    }

    func restoreTerminalIfHidden() {
        guard hiddenByTyping else { return }
        hiddenByTyping = false
        withAnimation(.easeInOut(duration: 0.2)) { showPanel = true }
    }

    // Run / Debug: the terminal comes back so the output is visible
    func revealTerminal() {
        hiddenByTyping = false
        panelTab = .terminal
        terms.focusPrimary()        // Run and the debugger write in terminal 1
        if !showPanel { withAnimation(.easeInOut(duration: 0.15)) { showPanel = true } }
        editor.dismissKeyboard()
    }

    // MARK: Explorer actions

    // Folder of the open file: new files and folders go there
    var currentFolder: String {
        ws.activeName.map { Workspace.parent($0) } ?? ""
    }

    // New file / folder / rename happen in a text field inside the tree, like in VS Code
    func startInline(_ kind: InlineEdit.Kind, in folder: String, path: String? = nil) {
        sideView = .explorer
        explorerOpen = true
        withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true }
        if !folder.isEmpty { ws.reveal(Workspace.join(folder, "x")) }
        if kind != .rename, !folder.isEmpty, !ws.expanded.contains(folder) { ws.toggleExpanded(folder) }
        inlineText = path.map { Workspace.displayName($0) } ?? ""
        inlineEdit = InlineEdit(kind: kind, folder: folder, path: path)
    }

    // View: Toggle Zen Mode — only the editor; again: everything back as it was
    func toggleZen() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if let saved = zenSaved, saved.count == 4 {
                showSidebar = saved[0]; showPanel = saved[1]; showChat = saved[2]; showPreview = saved[3]
                zenSaved = nil
            } else {
                zenSaved = [showSidebar, showPanel, showChat, showPreview]
                showSidebar = false; showPanel = false; showChat = false; showPreview = false
                showPreview = false
            }
        }
    }
    
    // Local History: the TIMELINE of the Explorer, with the versions of the file to restore
    func showLocalHistory() {
        sideView = .explorer
        timelineOpen = true
        withAnimation(.easeInOut(duration: 0.15)) { showSidebar = true }
        if ws.activeName == nil { ws.notice = "Open a file to see its local history." }
    }
    
    // File › Save As…: a new name in the same folder (the field starts with "name copy.py")
    func startSaveAs() {
        guard let n = ws.activeName, activeSpecial == nil else { return }
        startInline(.saveAs, in: Workspace.parent(n), path: n)
        let base = Workspace.displayName(n) as NSString
        let ext = base.pathExtension
        inlineText = base.deletingPathExtension + " copy" + (ext.isEmpty ? "" : "." + ext)
    }

    func commitInline() {
        guard let e = inlineEdit else { return }
        let name = inlineText.trimmingCharacters(in: .whitespaces)
        inlineEdit = nil
        guard !name.isEmpty else { return }
        switch e.kind {
        case .newFile: ws.newFile(named: name, in: e.folder)
        case .newFolder: ws.newFolder(named: name, in: e.folder)
        case .saveAs:
            if let p = e.path { ws.saveAs(p, to: name) }
        case .rename:
            guard let p = e.path, name != Workspace.displayName(p) else { return }
            if ws.folders.contains(p) { ws.renameFolder(p, to: name) } else { ws.rename(p, to: name) }
        }
    }

    // MARK: Run / Debug / Visualize

    var canRunActive: Bool {
        if remote.isConnected {
            // on the remote host: every language it has (python3, gcc, java, node…)
            return activeSpecial == nil && !remote.running && (ws.activeName.map(RemoteSession.canRun) ?? false)
        }
        // a file can be run while Python is still loading: it starts by itself when Python is ready
        // (a notebook needs its kernel, so it still waits for Python)
        let notebook = ws.activeName.map { Workspace.ext($0) == "ipynb" } ?? false
        let downloading = ws.activeName.map { ws.loading.contains($0) } ?? false     // still in iCloud
        return activeSpecial == nil && !py.running && !py.waitingToRun && !downloading
            && (py.ready || (!notebook && !py.loadFailed))
            && (ws.activeName.map { Workspace.isRunnable($0) || Workspace.ext($0) == "ipynb" } ?? false)
    }
    // the debugger is for the programs that run on the iPad
    var canDebugActive: Bool {
        !remote.isConnected && canRunActive && (ws.activeName.map { Languages.canDebug($0) } ?? false)
    }
    // only Python can be visualized step by step
    var canVisualizeActive: Bool { canDebugActive && (ws.activeName.map(Workspace.isPython) ?? false) }
    var debugTitle: String {
        guard let n = ws.activeName, canDebugActive else { return "Debug File" }
        return "Debug" + String(runTitle(n).dropFirst(3))
    }

    // "Run Python File", "Run JavaScript File", "Run SQL File"
    func runTitle(_ n: String?) -> String {
        guard let n = n else { return "Run File" }
        if remote.isConnected { return "Run Code on \(remote.connected?.host ?? "the Remote Host")" }
        if Workspace.ext(n) == "ipynb" { return "Run All Cells" }
        if TSHost.isTS(n) { return "Run TypeScript File" }
        let lang = SyntaxLanguage.of(n)
        if lang == .javascript { return "Run JavaScript File" }
        if lang == .sql { return "Run SQL File" }
        if lang == .python { return "Run Python File" }
        if CBuild.isC(n) { return "Run C File" }
        if CBuild.isCpp(n) { return "Run C++ File" }
        if let l = Languages.of(n) { return "Run \(l.name) File" }
        return "Run Python File"
    }

    func runTapped() {
        if remote.isConnected {
            if remote.running {
                remote.stop()
            } else if let n = ws.activeName, RemoteSession.canRun(n) {
                activeSpecial = nil
                revealTerminal()
                terminalTitle = "ssh"
                bindRemote()
                remote.runFile(n)
            }
            return
        }
        if py.running || py.cellBusy != nil || py.waitingToRun {
            py.stop()
        } else if py.loadFailed {
            py.reload()
        } else if let n = ws.activeName, Workspace.ext(n) == "ipynb", py.ready {
            // a notebook: Run All
            activeSpecial = nil
            NotificationCenter.default.post(name: .notebookRunAll, object: n)
        } else if let n = ws.activeName, Workspace.isRunnable(n) {
            activeSpecial = nil
            runFile(n)
        }
    }
    
    // What VS Code types in the terminal for "Run Python File" (python + absolute path of the file)
    func runFile(_ n: String, echo: Bool = true) {
        if CBuild.isSource(n) { runCProgram(n, echo: echo); return }
        if TSHost.isTS(n) { runTSFile(n, echo: echo); return }
        if let l = Languages.of(n) { runLanguageFile(n, l, echo: echo); return }
        revealTerminal()
        ws.flush()
        let lang = SyntaxLanguage.of(n)
        if lang == .javascript || lang == .sql {
            // what you'd type in a real terminal: node file.js, sqlite3 < file.sql
            terminalTitle = lang == .sql ? "sqlite3" : "node"
            echoCommand(lang == .sql ? "sqlite3 :memory: < \(shellCwd)/\(n)" : "node \(shellCwd)/\(n)")
            CodingStats.shared.addRun()
            let code = ws.content(of: n)
            let p = py
            ws.loadTextFiles(forFile: n) { files in p.runScript(code, name: n, language: lang, files: files) }
            return
        }
        if echo {
            terminalTitle = "Python"
            echoCommand("\(ContentView.pythonPath) \(shellCwd)/\(n)")
        }
        CodingStats.shared.addRun()
        let code = ws.content(of: n)
        let p = py
        Perf.phase = "Run"
        ws.loadTextFiles(forFile: n) { files in p.run(code, name: n, files: files) }
    }
    
    func debugTapped() {
        guard canDebugActive, let n = ws.activeName else { return }
        if let l = Languages.of(n) { runLanguageFile(n, l, debugging: true); return }
        if Languages.isScript(n) { debugScriptFile(n); return }
        if CBuild.isSource(n) { runCProgram(n, debugging: true); return }
        revealTerminal()
        ws.flush()
        // the debugpy launcher line of the Python Debugger extension (with its leading space)
        let port = Int.random(in: 50000...65000)
        terminalTitle = "Python Debug Console"
        echoCommand(" cd \(shellCwd) ; /usr/bin/env \(ContentView.pythonPath) " +
                    "/home/pyodide/.vscode/extensions/ms-python.debugpy-2025.10.0/bundled/libs/debugpy/adapter/../../debugpy/launcher " +
                    "\(port) -- \(shellCwd)/\(n) ")
        CodingStats.shared.addDebug()
        let code = ws.content(of: n)
        let bps = Array(ws.bps(for: n))
        let p = py
        Perf.phase = "Debug"
        ws.loadTextFiles(forFile: n) { files in p.run(code, name: n, debugBreakpoints: bps, files: files) }
    }
    
    // MARK: Terminal prompt and commands
    
    static let pythonPath = "/usr/local/bin/python3"
    static let hostName: String = {
        let n = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        return n.isEmpty ? "iPad" : n
    }()
    
    // zsh default prompt: user@host folder %
    var terminalPrompt: String {
        remote.isConnected ? remote.prompt : localPrompt(nil)
    }
    
    // The prompt shown now: zsh, or >>> / ... inside python3
    var activePrompt: String {
        py.replActive ? (py.replMore ? "... " : ">>> ") : terminalPrompt
    }
    
    // A line typed in the terminal goes to Python (interactive mode), to the remote host or to the shell
    func terminalCommand(_ line: String) {
        if py.replActive {
            py.replPush(line)
        } else if remote.isConnected {
            remote.command(line)
        } else {
            runShell(line)
        }
    }

    // MARK: Remote - SSH

    // the remote session writes in this window's terminal and folder
    func bindRemote() {
        remote.ws = ws
        remote.term = py.term
        let p = py
        remote.log = { [weak p] text, kind in p?.log(text, kind) }
    }

    // Git, Remote - SSH, extensions, About: one overlay (fewer modifiers for the type checker)
    var proOverlays: some View {
        LaunchGuard.mark("drawing: overlays")
        return ZStack {
            gitOverlay
            remoteOverlay
            extensionOverlay
            NotificationsLayer(store: notifications)
            focusOverlay
            layoutMenuOverlay
            aiMenuOverlay
            aboutOverlay
            howToOverlay
        }
    }

    @ViewBuilder var focusOverlay: some View {
        if showFocusMenu {
            FocusMenu(onEdit: { m in
                showFocusMenu = false
                focusToEdit = m
                focusEditing = true
            }, onClose: { showFocusMenu = false })
            .transition(.opacity)
            .agentWindow("focus", "Focus") { showFocusMenu = false }
        }
        if focusEditing {
            FocusEditor(original: focusToEdit) {
                withAnimation(.easeOut(duration: 0.15)) { focusEditing = false }
                focusToEdit = nil
            }
            .transition(.opacity)
            .agentWindow("focusEditor", "Edit Focus") {
                withAnimation(.easeOut(duration: 0.15)) { focusEditing = false }
                focusToEdit = nil
            }
        }
    }

    // Help › How to Use
    @ViewBuilder var howToOverlay: some View {
        if howTo.shown {
            HowToOverlay { withAnimation(.easeOut(duration: 0.15)) { howTo.shown = false } }
                .transition(.opacity)
        }
    }

    // About: the background fades, the card grows in softly (and the other way when it closes)
    var aboutOverlay: some View {
        ZStack {
            if about.shown {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { about.shown = false }
                    .transition(.opacity)
                AboutOverlay(onClose: { about.shown = false })
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .agentWindow("about", "About Idle Pro") { about.shown = false }
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.88), value: about.shown)
    }

    @ViewBuilder var remoteOverlay: some View {
        if let q = remote.question {
            // a question of the SSH server (password, host key): the user answers, not Claude
            RemoteQuestionOverlay(question: q, remote: remote)
                .agentWindow("remoteQuestion", "Question of the remote computer (only the user answers it)", onClose: nil)
        } else if showRemoteKey {
            RemoteKeyOverlay(onClose: { showRemoteKey = false })
                .agentWindow("remoteKey", "SSH key") { showRemoteKey = false }
        } else if showRemotePicker {
            RemotePickerOverlay(remote: remote, onShowKey: { showRemoteKey = true },
                                onClose: { showRemotePicker = false })
                .agentWindow("remote", "Open a Remote Window (SSH)") { showRemotePicker = false }
        }
    }

    // MARK: Aula live

    func bindLive() {
        live.ws = ws
        live.editor = editor
        let v = self
        live.openFile = { path, line in
            v.activate(path)
            if let l = line { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { v.goTo(line: l, in: path) } }
        }
    }

    // MARK: Extensions

    func bindExtensions() {
        let h = extensions
        h.ws = ws
        h.editor = editor
        h.py = py
        h.tests = tests
        let p = py
        h.log = { [weak p] text, kind in p?.log("[ext] " + text, kind, output: true) }
        let v = self
        h.openFile = { path, line in
            // a text file that isn't there yet (NOTES.md of Quick Notes): created empty, like "code NOTES.md"
            if !v.ws.names.contains(path), Workspace.isText(path) {
                v.ws.newFile(named: Workspace.displayName(path), in: Workspace.parent(path))
            }
            v.activate(path)
            if let l = line { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { v.goTo(line: l, in: path) } }
        }
        if LaunchOptions.current.extensions { h.startAll() }
    }

    @ViewBuilder var extensionOverlay: some View {
        ZStack {
            ConfettiOverlay(tick: extensions.confetti)
            SparksOverlay()
            ExtOverlayLayer(host: extensions,
                            leadingInset: VS.activityBarWidth + (showSidebar && !narrow ? CGFloat(sidebarWidth) : 0))
            PetOverlay(host: extensions,
                       leadingInset: VS.activityBarWidth + (showSidebar && !narrow ? CGFloat(sidebarWidth) : 0))
            if let input = extensions.inputBox {
                ExtInputOverlay(input: input, onClose: { extensions.inputBox = nil })
                    .agentWindow("extInput", "Input box of an extension") { extensions.inputBox = nil }
            }
            if let h = extensions.hover {
                VStack {
                    ExtHoverCard(hover: h) { extensions.hover = nil }.padding(.top, 90)
                    Spacer()
                }
            }
            if extensions.newExtensionOpen {
                ExtNewOverlay(onCreate: { n, d, s in createExtension(name: n, description: d, starter: s) },
                              onClose: { extensions.newExtensionOpen = false })
                    .agentWindow("newExtension", "New Extension") { extensions.newExtensionOpen = false }
            }
            if let list = extensions.trustPrompt {
                ExtTrustOverlay(list: list, folder: ws.folderTitle, host: extensions)
                    .agentWindow("extTrust", "Trust the extensions of this folder? (only the user can say yes)") { extensions.notNowTrust() }
            }
            if let q = extensions.quickPick {
                ExtQuickPickOverlay(pick: q, onClose: { extensions.quickPick = nil })
                    .agentWindow("extQuickPick", "Quick pick of an extension") { extensions.quickPick = nil }
            } else if let m = extensionDetails {
                ExtensionDetailsOverlay(m: m, host: extensions, onClose: { extensionDetails = nil },
                                        onCustomize: { customizeExtension($0) },
                                        onDelete: { deleteExtension($0) },
                                        onOpenSource: { openExtensionSource($0) })
                    .agentWindow("extension", "Extension details") { extensionDetails = nil }
            }
        }
    }

    // "New Extension…": a file in extensions/ of the folder, from the template, opened and started
    // Quick Fix (⌘.): the fixes the extensions give for the line of the cursor
    func quickFix() {
        guard let n = ws.activeName else { return }
        extensions.showFixes(file: n, line: editor.cursor.line)
    }

    // Show Hover (⌘K ⌘I): what the extensions say about the word at the cursor
    func showHover() {
        guard let n = ws.activeName, let tv = editor.textView else { return }
        let ns = (tv.text ?? "") as NSString
        let loc = min(tv.selectedRange.location, ns.length)
        var a = loc, b = loc
        while a > 0, let c = AutoPair.char(ns, a - 1), AutoPair.isWord(c) { a -= 1 }
        while b < ns.length, let c = AutoPair.char(ns, b), AutoPair.isWord(c) { b += 1 }
        let word = ns.substring(with: NSRange(location: a, length: b - a))
        let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
        extensions.showHover(file: n, word: word, line: editor.cursor.line, col: loc - lr.location + 1,
                             lineText: ns.substring(with: lr).trimmingCharacters(in: .newlines))
    }

    // Go to Definition: the extensions' definition providers, otherwise the def / class of that name (Python)
    func goToDefinition() {
        guard let n = ws.activeName, let tv = editor.textView else { return }
        let ns = (tv.text ?? "") as NSString
        let loc = min(tv.selectedRange.location, ns.length)
        var a = loc, b = loc
        while a > 0, let c = AutoPair.char(ns, a - 1), AutoPair.isWord(c) { a -= 1 }
        while b < ns.length, let c = AutoPair.char(ns, b), AutoPair.isWord(c) { b += 1 }
        let word = ns.substring(with: NSRange(location: a, length: b - a))
        let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
        extensions.goToDefinition(file: n, word: word, line: editor.cursor.line, col: loc - lr.location + 1,
                                  lineText: ns.substring(with: lr).trimmingCharacters(in: .newlines))
    }

    // "Write your own extension…": the window that asks the name and what to start from
    func newExtension() {
        extensions.newExtensionOpen = true
    }

    func createExtension(name: String, description: String, starter: ExtStarter) {
        let slug = ExtNewOverlay.slug(name)
        var path = "extensions/\(slug).js"
        var id = "user." + slug
        var n = 2
        while ws.names.contains(path) || extensions.manifest(id) != nil {
            path = "extensions/\(slug)-\(n).js"
            id = "user.\(slug)-\(n)"
            n += 1
        }
        let clean = name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
        var header: [String] = [
            "// @name " + clean,
            "// @id " + id,
            "// @description " + (description.isEmpty ? "My extension" : description.replacingOccurrences(of: "\n", with: " ")),
            "// @version 0.0.1",
            "// @icon " + (starter == .empty ? "puzzlepiece.extension" : starter.icon),
            "// @color #5B6CFF"
        ]
        if starter.permissions.isEmpty {
            header.append("// (to use fetch, add for example: // @permission network api.github.com)")
        } else {
            for p in starter.permissions { header.append("// @permission " + p) }
        }
        header.append("// (to write files: // @permission files.write)")
        header.append("")
        let headerText = header.joined(separator: "\n")
        let src = headerText + "\n" + starter.body(slug: slug, name: clean) + "\n"
        extensions.newExtensionOpen = false
        ws.applyPythonWrites([path: src])
        activate(path)
        // the user writes it: the folder is trusted
        extensions.trustFolder()
        extensions.reload()
    }

    // a copy of an extension in extensions/ of the folder, to change its code (the original turns off)
    func customizeExtension(_ m: ExtensionManifest) {
        guard let copy = extensions.customize(m) else { return }
        let (path, src) = copy
        if !ws.names.contains(path) { ws.applyPythonWrites([path: src]) }
        activate(path)
        extensions.trustFolder()
        extensions.reload()
    }

    // an extension of yours (extensions/*.js of the folder): the file is deleted
    func deleteExtension(_ id: String) {
        if let p = ws.names.first(where: { $0.hasPrefix("extensions/") && ExtensionManifest.parse(ws.readText($0), fallbackID: "local." + Workspace.displayName($0)).id == id }) {
            ExtMakers.forget(id)
            ws.delete(p)
            extensions.reload()
        }
    }

    func openExtensionSource(_ id: String) {
        if let p = ws.names.first(where: { $0.hasPrefix("extensions/") && ExtensionManifest.parse(ws.readText($0), fallbackID: "local." + Workspace.displayName($0)).id == id }) {
            activate(p)
        }
    }

    func openRemotePicker() {
        bindRemote()
        showRemotePicker = true
    }
    var shellCwd: String { "/home/pyodide/\(ws.folderTitle)" }
    
    func echoCommand(_ command: String) {
        py.log(terminalPrompt + command, .cmd)
    }
    
    // A small shell: python3 <file>, pip install, ls, pwd, echo, clear (unknown commands answer like zsh).
    // s: an extra terminal (split terminal), with its own Python; nil = terminal 1
    func runShell(_ raw: String, in s: TerminalSession? = nil) {
        let extra = (s?.primary == false) ? s : nil
        let line = raw.trimmingCharacters(in: .whitespaces)
        if let e = extra { e.write(localPrompt(e) + line, .cmd) } else { echoCommand(line) }
        guard !line.isEmpty else { return }
        runShellChain(ContentView.shellChain(line), extra: extra)
    }

    // "a && b ; c" like zsh: after && the next command runs only if the one before worked (g++ … && ./name)
    static func shellChain(_ line: String) -> [(cmd: String, onlyIfOK: Bool)] {
        var out: [(cmd: String, onlyIfOK: Bool)] = []
        var cur = ""
        var quote: Character? = nil
        var nextNeedsOK = false
        let chars = Array(line)
        var i = 0
        func push(_ needs: Bool) {
            let t = cur.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { out.append((t, nextNeedsOK)) }
            cur = ""
            nextNeedsOK = needs
        }
        while i < chars.count {
            let c = chars[i]
            if let q = quote {
                if c == q { quote = nil }
                cur.append(c)
            } else if c == "\"" || c == "'" {
                quote = c
                cur.append(c)
            } else if c == "&", i + 1 < chars.count, chars[i + 1] == "&" {
                push(true)
                i += 1
            } else if c == ";" {
                push(false)
            } else {
                cur.append(c)
            }
            i += 1
        }
        push(false)
        return out
    }

    func runShellChain(_ chain: [(cmd: String, onlyIfOK: Bool)], extra: TerminalSession?, lastOK: Bool = true) {
        guard let first = chain.first else { return }
        let rest = Array(chain.dropFirst())
        if first.onlyIfOK && !lastOK {
            // skipped: the ones after a ";" still run
            if let k = rest.firstIndex(where: { !$0.onlyIfOK }) { runShellChain(Array(rest[k...]), extra: extra) }
            return
        }
        let runner = extra == nil ? py : extra?.runner
        let stops = runner?.stops ?? 0
        let runs = runner?.runsDone ?? 0
        runShellOne(first.cmd, extra: extra) { ok in
            guard !rest.isEmpty else { return }
            // a program (or a language to download) goes on after its command: the next one waits for its end, like in zsh
            guard ok, !ContentView.quickCommands.contains(ContentView.shellWords(first.cmd).first ?? "") else {
                self.runShellChain(rest, extra: extra, lastOK: ok)
                return
            }
            Task { @MainActor in
                let r = extra == nil ? self.py : extra?.runner
                var quiet = 0
                while quiet < 3 {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                    if r?.terminalBusy == true { quiet = 0 } else { quiet += 1 }
                }
                guard let r = r else { self.runShellChain(rest, extra: extra, lastOK: ok); return }
                if r.stops != stops { return }        // stopped: the rest doesn't start
                self.runShellChain(rest, extra: extra, lastOK: r.runsDone == runs || r.lastRunOK)
            }
        }
    }

    // the commands that are over when they return (gcc / g++ say themselves when clang has finished)
    static let quickCommands: Set<String> = ["clear", "cls", "pwd", "cd", "ls", "echo", "cat", "markitdown", "whoami", "date", "history", "help", "exit",
                                             "gcc", "g++", "clang", "clang++", "cc", "c++"]

    // the words of a command: quotes and \\ keep the spaces inside
    static func shellWords(_ line: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var any = false
        var quote: Character?
        var it = line.makeIterator()
        while let c = it.next() {
            if let q = quote {
                if c == q { quote = nil }
                else if c == "\\", q == "\"", let n = it.next() { cur += "\"\\$`".contains(n) ? String(n) : "\\" + String(n) }
                else { cur.append(c) }
            } else if c == "\"" || c == "'" {
                quote = c
                any = true
            } else if c == "\\", let n = it.next() {
                cur.append(n)
                any = true
            } else if c == " " || c == "\t" {
                if any || !cur.isEmpty { out.append(cur) }
                cur = ""
                any = false
            } else {
                cur.append(c)
            }
        }
        if any || !cur.isEmpty { out.append(cur) }
        return out
    }

    // "../x" typed in the folder here → its path from the open folder; nil = above it
    static func shellJoin(_ here: String, _ path: String) -> String? {
        var l = path.hasPrefix("/") ? [] : here.split(separator: "/").map(String.init)
        for x in path.split(separator: "/") where x != "." {
            if x == ".." { if l.isEmpty { return nil }; l.removeLast() } else { l.append(String(x)) }
        }
        return l.joined(separator: "/")
    }

    // an argument that is a file or a folder there; anything else stays as it is
    private func shellPath(_ a: String, from here: String) -> String {
        if a.isEmpty || a.hasPrefix("-") || a.hasPrefix("/") || a == "." || (here.isEmpty && !a.contains("..")) { return a }
        guard let p = ContentView.shellJoin(here, a), !p.isEmpty else { return a }
        return ws.names.contains(p) || ws.documents.contains(p) || ws.folders.contains(p) ? p : a
    }

    // cd folder, cd .., cd (the open folder)
    private func shellCD(_ to: String?, from here: String, extra: TerminalSession?) -> Bool {
        let out = ShellOut(py: py, extra: extra)
        var a = to ?? ""
        if a == "~" || a.isEmpty { terms.move(extra, to: ""); return true }
        if a.hasPrefix("~/") { a = "/" + String(a.dropFirst(2)) }
        if a == shellCwd { a = "/" } else if a.hasPrefix(shellCwd + "/") { a = String(a.dropFirst(shellCwd.count)) }
        guard let p = ContentView.shellJoin(here, a) else {
            out.log("cd: \(to ?? ""): the terminal stays inside the open folder", .out)
            return false
        }
        guard p.isEmpty || ws.folders.contains(p) else {
            out.log("cd: \(ws.names.contains(p) || ws.documents.contains(p) ? "not a directory" : "no such file or directory"): \(to ?? "")", .out)
            return false
        }
        terms.move(extra, to: p)
        return true
    }

    // one command of the line (already echoed); done(ok) when the next one of the chain can start
    func runShellOne(_ line: String, extra: TerminalSession?, done: @escaping (Bool) -> Void) {
        let py = ShellOut(py: self.py, extra: extra)
        let here = shellFolder(of: extra)
        terms.here = here
        var parts = ContentView.shellWords(line)
        guard !parts.isEmpty else { done(true); return }
        // after cd, a path that is there becomes the one from the open folder, which the commands use
        if parts[0] != "echo" { for i in parts.indices.dropFirst() { parts[i] = shellPath(parts[i], from: here) } }
        // gcc / g++ call done themselves when clang has finished
        let compiles = ["gcc", "g++", "clang", "clang++", "cc", "c++"].contains(parts[0])
        var ok = true
        defer { if !compiles { done(ok) } }
        let cmd = parts[0]
        switch cmd {
        case "clear", "cls":
            py.clear()
        case "pwd":
            py.log(shellCwd + (here.isEmpty ? "" : "/" + here), .out)
        case "cd":
            ok = shellCD(ContentView.shellWords(line).dropFirst().first, from: here, extra: extra)
        case "ls":
            // every file, like the Explorer (PDFs and images too); "ls docs" lists a folder; options like -la are ignored
            var dir = parts.dropFirst().first { !$0.hasPrefix("-") } ?? here
            while dir.hasPrefix("./") { dir.removeFirst(2) }
            while dir.hasSuffix("/") { dir.removeLast() }
            if dir == "." { dir = here }
            guard dir.isEmpty || ws.folders.contains(dir) else {
                py.log("ls: \(dir): No such file or directory", .out)
                ok = false
                break
            }
            let found = (ws.folders + ws.names + ws.documents).filter { Workspace.parent($0) == dir }
                .map { Workspace.displayName($0) }
            if !found.isEmpty {
                py.log(found.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: "    "), .out)
            }
        case "echo":
            // the quotes go away like in zsh: echo "ciao mondo" → ciao mondo
            let rest = line.dropFirst(cmd.count).trimmingCharacters(in: .whitespaces)
            py.log(rest.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "'", with: ""), .out)
        case "cat":
            for f in parts.dropFirst() {
                var rel = f
                if rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
                if ws.names.contains(rel) {
                    let t = ws.readText(rel)
                    py.log(t.hasSuffix("\n") ? String(t.dropLast()) : t, .out)
                } else {
                    py.log("cat: \(f): No such file or directory", .out)
                    ok = false
                }
            }
        case "markitdown":
            // like Microsoft's command, for the extension MarkItDown: the Markdown goes next to the file
            let given = parts.dropFirst().filter { !$0.hasPrefix("-") }.map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }
            if !ExtensionHost.shared.isRunning(MarkItDownExtension.id) {
                py.log("markitdown: install the extension MarkItDown (Extensions view), then try again", .out)
                ok = false
            } else if given.count != 1 {
                py.log("Usage: markitdown <file or folder>", .out)
                ok = false
            } else if let p = given.first, ws.isListed(p) || ws.folders.contains(p) {
                py.log("Converting \(p)… (progress in the status bar, details in OUTPUT › MarkItDown)", .out)
                ExtensionHost.shared.run(command: "markitdown.convert", args: [p])
            } else {
                py.log("markitdown: \(given.first ?? ""): No such file or directory", .out)
                ok = false
            }
        case "whoami":
            py.log("mobile", .out)
        case "date":
            py.log(Date().formatted(date: .complete, time: .standard), .out)
        case "history":
            for (i, h) in ShellPromptRow.history.enumerated() { py.log(String(format: "%5d  ", i + 1) + h, .out) }
        case "help":
            py.log("Commands: python3 [file.py], pip install <package>, gcc / g++ / clang <files> [-o name], ./name, node <file.js>, tsx / ts-node <file.ts>, tsc [files] [--noEmit | --init], java <file.java>, javac <file.java>, go run / test / build / fmt, gofmt <file.go>, dotnet run / build / new, csc <file.cs>, csi, php [file.php], perl [file.pl], Rscript <file.R>, R, zig run / test / fmt, lua [file.lua], ruby [file.rb], irb, a && b, ls, cd <folder>, pwd, cat <file>, markitdown <file>, echo, clear, history, date, whoami, exit", .out)
        case "python", "python3", "py", ContentView.pythonPath, "/usr/bin/python3":
            if let e = extra { shellPythonExtra(Array(parts.dropFirst()), e) } else { shellPython(Array(parts.dropFirst())) }
        case "pip", "pip3":
            if parts.count >= 3, parts[1] == "install" {
                py.log("Collecting \(parts[2])", .out)
                if let e = extra { terms.runner(for: e).pipInstall(parts[2], fromTerminal: true) } else { self.py.pipInstall(parts[2], fromTerminal: true) }
            } else {
                py.log("Usage: pip install <package>", .out)
            }
        case "gcc", "g++", "clang", "clang++", "cc", "c++":
            shellCompile(cmd, Array(parts.dropFirst()), extra: extra, done: done)
        case "npx":
            // npx tsc / npx tsx file.ts: the tools are in the app
            if parts.count > 1 { runShellOne(String(line.dropFirst(3)), extra: extra) { _ in } }
            else { py.log("Usage: npx tsc | npx tsx file.ts", .out) }
        case "tsc":
            shellTSC(Array(parts.dropFirst()), extra: extra)
        case "node", "tsx", "ts-node":
            shellNode(cmd, Array(parts.dropFirst()), extra: extra)
        case _ where Languages.command(cmd) != nil:
            if let l = Languages.command(cmd) { shellLanguage(cmd, l, Array(parts.dropFirst()), extra: extra) }
        case _ where cmd.hasPrefix("./"):
            shellRunProgram(cmd, Array(parts.dropFirst()), extra: extra)
        case "exit":
            // like zsh: an extra terminal closes; terminal 1 hides the panel
            if let e = extra { terms.kill(e.id) } else { withAnimation(.easeInOut(duration: 0.15)) { showPanel = false } }
        default:
            py.log("zsh: command not found: \(cmd)", .out)
            ok = false
        }
    }
    
    private func shellPython(_ args: [String]) {
        guard let first = args.first else {
            guard py.ready else {
                py.log("Python is still loading: try again in a moment.", .out)
                return
            }
            let p = py
            ws.loadTextFiles(forFile: ws.activeName) { files in p.startREPL(files: files) }
            return
        }
        if first == "--version" || first == "-V" {
            py.log("Python \(PythonStore.shared.active.python)", .out)
            return
        }
        // a path relative to the folder, or the absolute one printed by Run
        var rel = first
        if rel.hasPrefix(shellCwd + "/") { rel = String(rel.dropFirst(shellCwd.count + 1)) }
        if rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
        guard ws.names.contains(rel) else {
            py.log("\(ContentView.pythonPath): can't open file '\(shellCwd)/\(rel)': [Errno 2] No such file or directory", .out)
            return
        }
        runFile(rel, echo: false)       // if Python is still loading, it starts by itself when ready
    }
    
    // MARK: Timeline
    
    func restore(_ entry: HistoryEntry, file: String) {
        let key = ws.fileKey(file)
        // the current text is kept in the timeline too, so restoring can be undone
        LocalHistory.shared.record(key, text: ws.content(of: file))
        ws.binding(for: file).wrappedValue = entry.text
        ws.reloadToken += 1
        LocalHistory.shared.record(key, text: entry.text, source: "Restored")
    }
    
    func visualizeTapped() {
        guard canVisualizeActive, let n = ws.activeName else { return }
        revealTerminal()
        ws.flush()
        CodingStats.shared.addVisualization()
        let code = ws.content(of: n)
        let p = py
        Perf.phase = "Visualize"
        ws.loadTextFiles(forFile: n) { files in p.visualize(code, name: n, files: files) }
    }
}

// The card of the modern UI, only when it's turned on
struct CardIf: ViewModifier {
    let on: Bool
    let bg: Color
    
    @ViewBuilder func body(content: Content) -> some View {
        if on {
            content.vsCard(bg)
        } else {
            content
        }
    }
}

// The side bar over the editor (narrow windows): a card too in the modern UI
struct NarrowCard: ViewModifier {
    let modern: Bool
    
    @ViewBuilder func body(content: Content) -> some View {
        if modern {
            content.vsCard(VS.sideBar)
        } else {
            content
        }
    }
}

extension Notification.Name {
    static let openFileRequest = Notification.Name("wb.openFile")
    static let terminalFocusPrompt = Notification.Name("wb.terminalFocusPrompt")
}

// All the onChange / onReceive / sheets of the workbench, kept apart so the body stays small.
// Split in three modifiers: one long chain is too much for the type checker.
struct WorkbenchEvents: ViewModifier {
    let view: ContentView
    
    func body(content: Content) -> some View {
        content
            .modifier(WorkbenchChanges(view: view))
            .modifier(WorkbenchNotifications(view: view))
            .modifier(WorkbenchDialogs(view: view))
    }
}

// Changes of state: settings, Python, open file, app going to background
struct WorkbenchChanges: ViewModifier {
    let view: ContentView
    @Environment(\.scenePhase) private var scenePhase
    
    func body(content: Content) -> some View {
        let accent: UInt32 = view.settings.accentHex
        let version: String = view.settings.pythonVersion
        let paused: Bool = view.py.debug != nil
        let waiting: Bool = view.py.waitingInput
        let active: String? = view.ws.activeName
        let open: [String] = view.ws.openNames
        let names: [String] = view.ws.names
        let errorMessage: String? = view.py.errorMessage
        return content
            .onChange(of: errorMessage) { _, m in if let m = m { CodingStats.shared.addError(m) } }
            .onAppear { appeared() }
            .onChange(of: accent) { _, _ in view.applyTint() }
            .onChange(of: version) { _, _ in view.py.reload() }
            .onChange(of: paused) { _, p in view.handleDebugPause(p) }
            .onChange(of: waiting) { _, w in view.handleInputWait(w) }
            .onChange(of: active) { _, n in activeChanged(n) }
            .onChange(of: open) { _, _ in view.syncFocusedGroup() }
            .onChange(of: names) { _, _ in view.pruneGroups() }
            .onChange(of: scenePhase) { _, phase in view.handleScene(phase) }
            .modifier(GitHooks(view: view))
            .onChange(of: view.extensions.revealTick) { _, _ in view.applyExtensionReveal() }
    }
    
    private func appeared() {
        LaunchGuard.mark("first screen")
        if LaunchOptions.current.watchdogs { Perf.startWatchdog() }
        DispatchQueue.main.async { Perf.launched() }     // the first screen is on: how long did it take?
        // profiles (and their statistics) start with the app, so settings changes are recorded
        CodingStats.shared.load(AccountStore.shared.activeID)
        let w = view.ws
        view.py.onFilesWritten = { files in w.applyPythonWrites(files) }
        // terminal 1 is the Python of the window; the extra terminals write their files in the folder too
        view.terms.attach(view.py)
        view.terms.onFilesWritten = { files in w.applyPythonWrites(files) }
        // the PDFs, images, zips… of the folder: Python sees them too (open(p, "rb"), os.listdir, ls)
        let binaries: () -> (URL, [String: String], [String])? = { [weak w] in w.map { ($0.rootURL, $0.binaryFilesForPython(), $0.folders) } }
        view.py.workspace = binaries
        view.terms.workspace = binaries
        do {
            let v = view
            view.py.onPauseInFile = { f, l in v.followTestDebugger(f, l) }
        }
        // Testing: the tests of the folder; a run shows TEST RESULTS (like VS Code)
        view.tests.attach(ws: w, py: view.py)
        do {
            let tv = view
            view.tests.onRunStart = { tv.showTestResults() }
            view.tests.onDebugStart = { f in tv.showTestDebugging(f) }
            view.tests.onDebugPause = { f, l in tv.followTestDebugger(f, l) }
        }
        // Claude: the folder, Python, the editor, and how to run a file for it
        view.chat.ws = w
        view.chat.py = view.py
        view.chat.git = view.git
        view.chat.editor = view.editor
        let v = view
        view.chat.runFile = { path, done in v.runForChat(path, done) }
        // the browser shows its tab when a page opens (links, Claude…)
        if LaunchOptions.current.browser { BrowserStore.shared.onShow = { if !v.browserIsOpen || v.activeSpecial != .browser { v.openSpecial(.browser) } } }
        view.chat.showEdit = { e in v.codeEdit = e }
        view.chat.tools.openBrowser = { url in v.openBrowser(url) }
        view.chat.tools.openFile = { path, line in
            v.activate(path)
            if let l = line { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { v.goTo(line: l, in: path) } }
        }
        // full access: the menu commands, the terminal, what the window shows
        view.chat.tools.performCommand = { c in v.perform(c) }
        view.chat.tools.terminalCommand = { line in
            v.terms.focusPrimary()          // terminal_run types in terminal 1
            v.terminalCommand(line)
        }
        view.chat.tools.windowState = { v.agentState() }
        // the AI shows the file or the extension it works on (AgentShow)
        w.showSide = { side, ask in
            guard v.showSidebar, !v.narrow else { return false }
            if side == .explorer, v.sideView != .explorer, v.sideView == .debug || v.sideView == .testing { return false }
            if !ask {
                if side == .explorer { v.explorerOpen = true }
                if v.sideView != side { v.sideView = side }
            }
            return true
        }
        view.chat.tools.windowTool = { name, input in await v.agentWindowTool(name, input) }
        // the Claude app (connector) works in this window
        LaunchGuard.mark("Claude connector")
        if LaunchOptions.current.connector { BridgeClient.shared.attach(view.chat.tools) }
        // Settings/ in the app's folder of Files (settings.json, keybindings.json)
        if LaunchOptions.current.settingsFiles { SettingsFiles.start() }
        LaunchGuard.mark("Remote - SSH")
        Perf.measure("Launch: Remote - SSH", over: 20) { view.bindRemote() }
        LaunchGuard.mark("extensions")
        Perf.measure("Launch: extensions", over: 20) { view.bindExtensions() }
        LaunchGuard.mark("Aula live")
        Perf.measure("Launch: Aula live", over: 20) { view.bindLive() }
        view.applyTint()
        view.recordHistory(view.ws.activeName)
        LaunchGuard.mark("ready")
        // a few seconds with the app answering, and no endless redraws: it really opened
        if LaunchOptions.current.watchdogs {
        RenderWatch.watch("folder", view.ws)
        RenderWatch.watch("Python", view.py)
        RenderWatch.watch("editor", view.editor)
        RenderWatch.watch("chat", view.chat)
        RenderWatch.watch("menus", view.menus)
        RenderWatch.watch("git", view.git)
        }
        RenderWatch.check(after: 6)

    }
    
    private func activeChanged(_ n: String?) {
        // a file that gets opened (from anywhere) comes to the front, over the Cheat Sheet
        if n != nil && view.inlineEdit == nil { view.activeSpecial = nil }
        view.syncFocusedGroup()
        if let n = n { LocalHistory.shared.recordIfEmpty(view.ws.fileKey(n), text: view.ws.content(of: n)) }
        view.restoreTerminalIfHidden()
        view.recordHistory(n)
        ExtensionHost.shared.activeChanged(n)
    }
}

// Menu bar commands and requests from the Command Palette
struct WorkbenchNotifications: ViewModifier {
    let view: ContentView
    
    func body(content: Content) -> some View {
        let center = NotificationCenter.default
        return content
            .onReceive(center.publisher(for: .appCommand)) { n in command(n) }
            .onReceive(center.publisher(for: .openFileRequest)) { n in openFile(n) }
            .onReceive(center.publisher(for: .selectInterpreter)) { _ in
                if view.windowRef.isKey { view.openInterpreterPicker() }
            }
    }
    
    // The menu bar talks to every window: only the one in front acts
    private func command(_ n: Notification) {
        guard view.windowRef.isKey else { return }
        if let c = n.object as? AppCommand { view.perform(c) }
    }
    
    private func openFile(_ n: Notification) {
        guard view.windowRef.isKey else { return }
        if let f = n.object as? String { view.activate(f) }
    }
}

// Sheets, alerts and delete confirmations
struct WorkbenchDialogs: ViewModifier {
    let view: ContentView
    
    func body(content: Content) -> some View {
        content
            .sheet(item: view.$sheet) { s in sheetContent(s) }
            // every message becomes a notification (toast + the bell's center), like VS Code
            .onChange(of: view.ws.notice) { _, n in
                guard let m = n else { return }
                AppNotifications.shared.post(m)
                view.ws.notice = nil
            }
            .confirmationDialog(deleteFolderTitle, isPresented: folderDeleteShown, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteFolder() }
            } message: {
                Text("The folder and everything inside it go to the Trash of Idle: File › Restore Last Deleted brings them back.")
            }
            .confirmationDialog(deleteFileTitle, isPresented: fileDeleteShown, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteFile() }
            } message: {
                Text("It goes to the Trash of Idle: File › Restore Last Deleted brings it back.")
            }
    }
    
    private var noticeShown: Binding<Bool> {
        let ws = view.ws
        return Binding(get: { ws.notice != nil }, set: { if !$0 { ws.notice = nil } })
    }
    
    private var folderDeleteShown: Binding<Bool> {
        let v = view
        return Binding(get: { v.folderToDelete != nil }, set: { if !$0 { v.folderToDelete = nil } })
    }
    
    private var fileDeleteShown: Binding<Bool> {
        let v = view
        return Binding(get: { v.fileToDelete != nil }, set: { if !$0 { v.fileToDelete = nil } })
    }
    
    private func deleteFolder() {
        if let f = view.folderToDelete { view.ws.deleteFolder(f) }
        view.folderToDelete = nil
    }
    
    private func deleteFile() {
        if let f = view.fileToDelete { view.ws.delete(f) }
        view.fileToDelete = nil
    }
    
    private var deleteFolderTitle: String {
        let name = view.folderToDelete.map { Workspace.displayName($0) } ?? ""
        return "Are you sure you want to delete '\(name)'?"
    }
    
    private var deleteFileTitle: String {
        let name = view.fileToDelete.map { Workspace.displayName($0) } ?? ""
        return "Are you sure you want to delete '\(name)'?"
    }
    
    @ViewBuilder private func sheetContent(_ s: ActiveSheet) -> some View {
        switch s {
        case .folder:
            FolderPicker { url in view.ws.chooseFolder(url) }.ignoresSafeArea()
        }
    }
}

// MARK: - Source Control: keeps the GitHub state in step with the folder of the window

struct GitHooks: ViewModifier {
    let view: ContentView
    @Environment(\.scenePhase) private var scenePhase
    
    func body(content: Content) -> some View {
        let root: String = view.ws.rootPath
        let names: [String] = view.ws.names
        let info: String? = view.git.info
        let error: String? = view.git.error
        return content
            .onAppear {
                view.git.attach(view.ws)
                Task { await view.git.checkRemote() }
            }
            .onChange(of: root) { _, _ in
                view.git.attach(view.ws)
                Task { await view.git.checkRemote() }
                ExtensionHost.shared.folderChanged()
            }
            .onChange(of: names) { _, _ in
                view.git.scheduleStatus(view.ws, delay: 0.3)
                ExtensionHost.shared.folderChanged()
            }
            .onChange(of: info) { _, m in
                guard let m = m else { return }
                view.ws.notice = m
                view.git.info = nil
            }
            .onChange(of: error) { _, m in
                guard let m = m else { return }
                view.ws.notice = m
                view.git.error = nil
            }
            .onChange(of: scenePhase) { _, p in
                if p == .active {
                    view.git.refreshStatus(view.ws)
                    Task { await view.git.checkRemote() }
                }
            }
    }
}

extension ContentView {
    // MARK: Source Control view and its windows
    
    var scmView: some View {
        VStack(spacing: 0) {
            viewTitle("SOURCE CONTROL") {
                if git.isLinked {
                    ActionButton(icon: .check, help: "Commit (⌘⏎)", enabled: !git.changes.isEmpty, agentID: "scm.commit") { git.commit(ws) }
                    ActionButton(icon: .sync, help: "Sync Changes", agentID: "scm.sync", sensitive: true) { Task { await git.sync(ws) } }
                    ActionButton(icon: .refresh, help: "Refresh", agentID: "scm.refresh") {
                        git.refreshStatus(ws)
                        Task { await git.checkRemote() }
                    }
                }
            }
            SourceControlPanel(ws: ws, git: git,
                               onOpen: { p in activate(p) },
                               onDiff: { c in gitDiff = c },
                               onClone: { showRepoPicker = true },
                               onQuickPick: { k in gitPick = k },
                               onPatch: { p in gitPatch = p },
                               onPullRequest: { showPullRequest = true })
        }
    }
    
    @ViewBuilder var gitOverlay: some View {
        if let e = codeEdit {
            CodeEditOverlay(edit: e, canRun: Workspace.isRunnable(e.path),
                            onAccept: { run in chat.acceptEdit(e, run: run) },
                            onClose: { codeEdit = nil })
                .agentWindow("codeEdit", "Changes proposed for \(e.path)") { codeEdit = nil }
        }
        if let c = gitDiff {
            GitDiffOverlay(change: c,
                           old: git.headTextForDisplay(c.path) ?? (GitHash.isMarker(git.headText(c.path) ?? "") ? "(binary file)" : ""),
                           new: c.kind == .deleted ? "" : (Workspace.isText(c.path) ? ws.readText(c.path) : "(binary file)"),
                           onOpen: { gitDiff = nil; activate(c.path) },
                           onDiscard: { gitDiff = nil; git.discard(c, ws) },
                           onClose: { gitDiff = nil })
                .agentWindow("gitDiff", "Changes of \(c.path) (Git)") { gitDiff = nil }
        } else if let k = gitPick {
            GitQuickPickOverlay(kind: k, git: git, ws: ws, onClose: { gitPick = nil })
                .agentWindow("gitPick", "Git") { gitPick = nil }
        } else if let p = gitPatch {
            GitPatchOverlay(patch: p, onClose: { gitPatch = nil })
                .agentWindow("gitPatch", "Patch (Git)") { gitPatch = nil }
        } else if showPullRequest {
            PullRequestOverlay(git: git, ws: ws, onClose: { showPullRequest = false })
                .agentWindow("pullRequest", "Create Pull Request") { showPullRequest = false }
        } else if showRepoPicker {
            RepoPickerOverlay(onPick: { r in
                showRepoPicker = false
                Task { await git.clone(r, ws) }
            }, onClose: { showRepoPicker = false })
                .agentWindow("repoPicker", "Clone Repository") { showRepoPicker = false }
        }
    }
    
    // Status bar: the branch (with * when there are changes) and Sync with ↓ ↑
    @ViewBuilder func gitStatusItems(_ fg: Color) -> some View {
        if let l = git.link {
            StatusItem(fg: fg, help: "\(l.fullName) (Git) - \(l.branch)", agentID: "status.branch",
                       agentText: l.branch + (git.changes.isEmpty ? "" : "*")) {
                Codicon(.gitBranch, size: 14, color: fg)
                Text(l.branch + (git.changes.isEmpty ? "" : "*"))
            } action: { gitPick = .checkout }          // like VS Code: the branch picker
            StatusItem(fg: fg, help: git.busy ?? "Synchronize Changes", agentID: "status.sync", sensitive: true) {
                Codicon(git.busy != nil ? .loading : .sync, size: 14, color: fg)
                if let i = git.incoming, i > 0 { Text("\(i)↓") }
                if git.outgoing > 0 { Text("\(git.outgoing)↑") }
            } action: { Task { await git.sync(ws) } }
        }
    }
    
    // "Share as GitHub Gist": a private link to the file, copied to the clipboard
    func shareGist(_ path: String) {
        guard gitAccount.isSignedIn else {
            ws.notice = "Sign in to GitHub in Source Control (⌃⇧G) to share Gists."
            return
        }
        let name = Workspace.displayName(path)
        let text = ws.readText(path)
        Task {
            if let url = await git.shareGist(name: name, content: text), !url.isEmpty {
                UIPasteboard.general.string = url
                ws.notice = "Secret Gist created: the link is copied (\(url))."
            }
        }
    }
}


// The small button over the terminal (top right): it turns on the selection of the text
struct TerminalSelectButton: View {
    let icon: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xCCCCCC).opacity(hover ? 1 : 0.6))
                .frame(width: 24, height: 22)
                .background(Color(hex: 0x2B2B2B).opacity(hover ? 1 : 0.8), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// The terminal as one text view: drag to select, the Copy menu, ⌘A, ⌘C (opens at the end, like the terminal)
struct SelectableTerminalText: UIViewRepresentable {
    let text: String
    let fontSize: CGFloat

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.delegate = EditMenuDelegate.shared
        v.backgroundColor = .clear
        v.textColor = UIColor(white: 0.8, alpha: 1)
        v.font = MonoFont.ui(fontSize)
        v.textContainerInset = UIEdgeInsets(top: 6, left: 16, bottom: 6, right: 12)
        v.alwaysBounceVertical = true
        v.text = text
        DispatchQueue.main.async {
            let end = NSRange(location: (v.text as NSString).length, length: 0)
            v.scrollRangeToVisible(end)
            v.becomeFirstResponder()           // ⌘A and ⌘C go to it
        }
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        if v.text != text { v.text = text }
        if v.font?.pointSize != fontSize { v.font = MonoFont.ui(fontSize) }
    }
}


// MARK: - What the window shows, in words (Claude's get_state)
extension ContentView {
    func agentState() -> String {
        var out: [String] = ["App: " + AppInfo.forAI]
        out.append("Folder: " + ws.folderTitle + " (\(ws.names.count) files)")
        let tabs = ws.openNames.map { $0 == ws.activeName ? $0 + " (active)" : $0 }
        out.append("Open tabs: " + (tabs.isEmpty ? "none" : tabs.joined(separator: ", ")))
        if activeSpecial == .browser { out.append("The editor shows the integrated browser") }
        if let n = ws.activeName {
            out.append("Cursor: \(n), line \(editor.cursor.line), column \(editor.cursor.column)")
        }
        out.append("Side bar: " + (showSidebar ? sideView.rawValue : "hidden"))
        out.append("Panel: " + (showPanel ? "\(panelTab)" : "hidden"))
        out.append("Theme: " + (AppBackground.all.first { $0.id == settings.backgroundID }?.name ?? settings.backgroundID)
                   + ", font size \(Int(settings.editorFontSize))")
        out.append("Python: " + settings.pythonVersion + (py.ready ? "" : " (loading)") + (py.running ? ", a program is running" : ""))
        if let d = py.debug { out.append("Debugger: stopped in \(py.debugFile ?? "?") at line \(d.line)") }
        if let e = py.errorMessage { out.append("Last error: \(py.errorFile ?? "?"), line \(py.errorLine ?? 0): " + e) }
        if let l = git.link { out.append("Git: \(l.owner)/\(l.repo), branch \(l.branch)") } else { out.append("Git: not linked") }
        if LaunchOptions.current.browser {
            let pages = BrowserStore.shared.pages.map { $0.displayTitle }
            if !pages.isEmpty { out.append("Browser tabs: " + pages.joined(separator: ", ")) }
        }
        if LaunchOptions.current.focus, let f = FocusStore.shared.active { out.append("Focus: " + f.name) }
        out.append("AI access: " + AgentAccess.current.title)
        return out.joined(separator: "\n")
    }
}
