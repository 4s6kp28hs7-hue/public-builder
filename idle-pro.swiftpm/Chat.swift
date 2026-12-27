import SwiftUI
import UIKit
import Combine

// MARK: - The AI in the app (like the Chat of VS Code): the secondary side bar, with many chats, each one with
// its own AI: Claude, Gemini or ChatGPT through their API with your own key (kept in the Keychain; the backends
// are in ChatProviders.swift), or the local AI of Apple (LocalAI.swift). The chats are in ChatConversation.swift.
// In Ask mode the AI can read the files; in Agent mode it can also write and edit them and run code to check its work.
// The apps of the AIs (connector, MCP) are apart: the robot of the title bar (AIHub.swift).

enum ChatMode: String, CaseIterable, Identifiable {
    case ask = "Ask", agent = "Agent"
    var id: String { rawValue }
    var detail: String {
        self == .ask ? "Answers and explains: it can read your files" : "Edits files and runs code to check its work"
    }
}

struct ChatToolCall: Equatable, Codable {
    enum Status: String, Codable { case running, done, failed }
    let id: String
    let name: String
    var title: String
    var status: Status = .running
    var detail = ""
    var undo: ChatUndo?
    var undone = false
}

// what a file was before Claude changed it (nil = it didn't exist)
struct ChatUndo: Equatable, Codable {
    let path: String
    let before: String?
    var after: String?               // what the change left: Undo takes back only its lines (nil = the file was deleted)
}

struct ChatBlock: Identifiable, Equatable, Codable {
    var id = UUID()
    var text: String?
    var tool: ChatToolCall?
}

struct ChatMessage: Identifiable, Equatable, Codable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    let role: Role
    var blocks: [ChatBlock] = []
    var error: String?
    var context: String?             // the file attached to a question
    var agent: AIAgent = .claude     // who answered
    var file: String?                // an answer: the file that was open, and what was selected in it (Apply…)
    var selection: String?
}

// What a window shows of the chats: the one open, the list, the page of a provider; and what the AIs can do here
// (the folder, the editor, Python of this window). The chats themselves are in ChatConversation.swift.
@MainActor
final class ChatStore: ObservableObject {
    enum Screen: Equatable { case chat, list, setup(AIAgent) }

    let library = ChatLibrary.shared
    @Published private(set) var current: ChatConversation
    @Published var screen: Screen = .chat {
        didSet { if case .setup = screen, oldValue != screen { before = oldValue } }
    }
    private var before: Screen = .chat               // where the page of a provider was opened from
    func back() {
        if case .setup = screen, before == .list { screen = .list } else { screen = .chat }
    }
    @Published var mode: ChatMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "chat.mode") }
    }
    @Published var includeFile: Bool {
        didSet { UserDefaults.standard.set(includeFile, forKey: "chat.includeFile") }
    }
    @Published var extras: [ChatExtra] = []          // what isn't a file of the folder (ChatAttach.swift), for the next question
    // the changes proposed in an answer (CodeEditView.swift)
    struct EditNote: Equatable {
        let message: UUID
        let text: String
    }
    @Published var editNote: EditNote?
    @Published var toFix: UUID?                      // the answer whose code gave an error when it ran
    var showEdit: ((CodeEdit?) -> Void)?             // the window shows or closes them
    private(set) var target: (file: String, selection: String?)?     // the open file sent with the question

    @Published var attachBusy = false
    @Published var attachNote: String?               // a problem of what was chosen
    @Published var choosingInFiles = false           // the Files app is open

    @Published var files: [String] = []              // other files of the folder for the next question (+, any type)
    @Published var pickingFiles = false {            // the list of "+", over the box
        didSet { if !pickingFiles, oldValue { attachNote = nil } }
    }
    weak var git: GitStore?                          // the repository of the folder (issues and pull requests)

    // the skills chosen for the next question (Skills.swift)
    @Published var skills: [String] = []
    func toggleSkill(_ name: String) {
        if skills.contains(name) { skills.removeAll { $0 == name } } else { skills.append(name) }
    }

    // the box: "/debugging why does it stop?" chooses the skill and sends the rest; with nothing after it, it only chooses it
    func sendTyped(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = String(t.prefix { !$0.isWhitespace })
        if t.hasPrefix("/"), !QuickPrompt.all.contains(where: { $0.command.lowercased() == head.lowercased() }),
           let s = SkillStore.shared.enabled.first(where: { "/" + $0.name == head.lowercased() }) {
            if !skills.contains(s.name) { skills.append(s.name) }
            let rest = t.dropFirst(head.count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty { send(rest) }
            return
        }
        send(QuickPrompt.expand(t))
    }

    // what was done in this chat, to do it again: the skill that writes skills
    var canMakeSkill: Bool { mode == .agent && !current.busy && !current.messages.isEmpty && current.agent != .localAI }
    func makeSkill() {
        pickingFiles = false
        skills = ["create-skill"]
        send("Create a skill from what we did in this chat, so that next time it is done the same way.")
    }

    // the text of the chosen ones, before the question; the list is emptied
    private func takeSkills(_ most: Int) -> (text: String, names: [String]) {
        let list = skills.compactMap { SkillStore.shared.find($0) }
        skills = []
        return (list.map { SkillStore.attached($0, most: most / max(1, list.count)) }.joined(), list.map(\.name))
    }

    func addFile(_ path: String) {
        guard ws?.isListed(path) ?? false, !files.contains(path) else { return }
        files.append(path)
    }

    func removeFile(_ path: String) { files.removeAll { $0 == path } }

    // what the AI can do in the folder (shared with the connector of the AI apps)
    let tools = AgentTools()
    weak var ws: Workspace? { didSet { tools.ws = ws } }
    weak var py: PythonRunner? { didSet { tools.py = py } }
    weak var editor: EditorController? { didSet { tools.editor = editor } }
    // runs a file like the Run button and gives back what it printed (set by the window)
    var runFile: ((String, @escaping (String) -> Void) -> Void)? { didSet { tools.runFile = runFile } }

    init() {
        LaunchGuard.mark("Chat")
        let d = UserDefaults.standard
        mode = ChatMode(rawValue: d.string(forKey: "chat.mode") ?? "") ?? .agent
        includeFile = d.object(forKey: "chat.includeFile") as? Bool ?? true
        let lib = ChatLibrary.shared
        // the chat that was open the last time (its messages are read when the panel shows it)
        if let s = d.string(forKey: "chat.current"), let c = lib.chats.first(where: { $0.id.uuidString == s }) {
            current = c
        } else {
            let a = lib.defaultAgent
            current = ChatConversation(agent: a, model: lib.defaultModel(a))
        }
    }

    // MARK: Which chat

    func open(_ c: ChatConversation) {
        c.load()
        if c.id != current.id { current = c }
        screen = .chat
        UserDefaults.standard.set(c.id.uuidString, forKey: "chat.current")
    }

    // a new chat (the empty one, if it's already there), with an AI and a model: nil = the last used
    func newChat(_ agent: AIAgent? = nil, model: String? = nil) {
        let a = agent ?? library.defaultAgent
        let m = model ?? library.defaultModel(a)
        if current.isNew {
            current.setAgent(a, model: m)
        } else {
            current = ChatConversation(agent: a, model: m)
            UserDefaults.standard.removeObject(forKey: "chat.current")
        }
        screen = .chat
    }

    // the AI chosen in a new chat: its chat if it is set up, its page if not
    func choose(_ a: AIAgent) {
        if library.isReady(a) { newChat(a) } else { screen = .setup(a) }
    }

    func choose(model m: String) {
        current.model = m
        library.setDefaultModel(m, current.agent)
        if !current.isNew { library.saveIndex() }
    }

    func delete(_ c: ChatConversation) {
        library.delete(c)
        guard c.id == current.id else { return }
        let a = library.defaultAgent
        current = ChatConversation(agent: a, model: library.defaultModel(a))
        UserDefaults.standard.removeObject(forKey: "chat.current")
    }

    // MARK: Asking

    var canAsk: Bool { library.anyReady != nil }

    // the last question with what was added to it: after an error it can be asked again as it was
    struct Asked {
        let chat: UUID
        let text: String
        let files: [String]
        let extras: [ChatExtra]
        let skills: [String]
        let active: String?              // the open file that went with it
    }
    private var asked: Asked?

    func canTryAgain(_ m: ChatMessage) -> Bool {
        m.error != nil && !current.busy && m.id == current.messages.last?.id && asked?.chat == current.id
    }

    func tryAgain() {
        guard let a = asked, a.chat == current.id, !current.busy else { return }
        current.dropFailed()
        extras = a.extras + extras
        skills = a.skills
        files = a.files + files.filter { !a.files.contains($0) }
        if let n = a.active, n != ws?.activeName { addFile(n) }
        send(a.text)
    }

    // Pictures for an AI that can't look at them: the user is asked before sending (nil: nothing to ask)
    struct PictureAsk {
        let chat: UUID
        let model: String
        let text: String
    }
    @Published private var pictureAsk: PictureAsk?
    // asked only while it is still so: the picture is there, and the model is the same
    var askingPictures: PictureAsk? {
        guard let a = pictureAsk, a.chat == current.id, a.model == current.model, !current.busy, hasUnseenPictures else { return nil }
        return a
    }

    private var hasUnseenPictures: Bool {
        guard !current.seesPictures else { return false }
        if includeFile, let n = ws?.activeName, FileTypes.kind(n) == .image { return true }
        if files.contains(where: { FileTypes.kind($0) == .image && (ws?.isListed($0) ?? false) }) { return true }
        return ChatExtra.chips(extras).contains { c in c.paths.contains { FileTypes.kind($0) == .image } }
    }

    // read: the text that iPadOS finds in the pictures; false: only their names; nil: the question isn't sent
    func answerPictures(read: Bool?) {
        guard let a = askingPictures else { return }
        pictureAsk = nil
        guard let r = read else { return }
        current.draft = ""
        send(a.text, readPictures: r)
    }

    func send(_ text: String, readPictures: Bool? = nil) {
        if readPictures == nil, !current.busy, hasUnseenPictures, library.isReady(current.agent),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pictureAsk = PictureAsk(chat: current.id, model: current.model, text: text)
            current.draft = text
            return
        }
        pictureAsk = nil
        if !current.busy, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            asked = Asked(chat: current.id, text: text, files: files, extras: extras, skills: skills, active: includeFile ? ws?.activeName : nil)
        }
        current.send(text, in: self, readPictures: readPictures ?? false)
        if !current.isNew { UserDefaults.standard.set(current.id.uuidString, forKey: "chat.current") }
    }

    // a question from elsewhere (quick prompts of the palette): in the chat open now, else in a new one
    func ask(_ prompt: String) {
        current.load()
        if !library.isReady(current.agent) || current.busy { newChat(library.anyReady) }
        screen = .chat
        send(prompt)
    }

    func attach(_ label: String, _ text: String) {
        add(ChatExtra(label: label, icon: .globe, content: .text(text)))
    }

    // the files that go with the question (the open one too when it isn't text: a PDF, a picture); the list is emptied
    private func takeFiles() -> [String] {
        var out = files.filter { ws?.isListed($0) ?? false }
        if includeFile, let n = ws?.activeName {
            out.removeAll { $0 == n }
            if !Workspace.isText(n) { out.insert(n, at: 0) }
        }
        files = []
        pickingFiles = false
        return out
    }

    // the texts and the files added with + that aren't in the folder; the list is emptied
    private func takeExtras(_ most: Int) -> (texts: [(String, String)], files: [ChatFiles.Source], names: [String]) {
        var texts: [(String, String)] = []
        var files: [ChatFiles.Source] = []
        for e in extras {
            switch e.content {
            case .text(let t): texts.append((e.label, String(t.prefix(most))))
            case .file(let u):
                // a screenshot has a name without its type
                let path = Workspace.ext(e.label) == Workspace.ext(u.lastPathComponent) ? e.label : u.lastPathComponent
                files.append(ChatFiles.Source(path: path, url: u, text: nil, outside: true))
            }
        }
        let names = ChatExtra.chips(extras).map(\.name)
        extras = []
        return (texts, files, names)
    }

    private static func names(_ ctx: String?, _ extras: [String], _ files: [String]) -> String? {
        let all = (ctx.map { [$0] } ?? []) + extras + files.map { Workspace.displayName($0) }
        return all.isEmpty ? nil : all.joined(separator: " + ")
    }

    // what ChatFiles needs to read them away from the interface
    func sources(_ paths: [String]) -> [ChatFiles.Source] {
        guard let ws = ws else { return [] }
        return paths.map { ChatFiles.Source(path: $0, url: ws.absoluteURL($0), text: ws.cachedText($0)) }
    }

    // the question with what the user is looking at, the names of what was added, and the files to read
    func question(_ text: String, most: Int = 60_000) -> (String, String?, [ChatFiles.Source]) {
        let chosen = takeSkills(most == 60_000 ? 100_000 : most / 2)
        var userText = chosen.text + text
        var ctx: String?
        target = nil
        editNote = nil
        toFix = nil
        let more = takeFiles()
        if includeFile, let ws = ws, let n = ws.activeName, Workspace.isText(n) {
            let content = String(ws.content(of: n).prefix(most))
            var extra = "\n\n<current_file path=\"\(n)\">\n\(content)\n</current_file>"
            if let sel = selectedText(), !sel.isEmpty {
                extra += "\n<selection>\n\(sel.prefix(min(8000, most / 3)))\n</selection>"
            }
            userText += extra
            ctx = Workspace.displayName(n)
            target = (n, selectedText().flatMap { $0.isEmpty ? nil : String($0.prefix(8000)) })
        }
        let added = takeExtras(most == 60_000 ? most : most / max(2, extras.count + 1))
        for (label, t) in added.texts { userText += "\n\n<attachment name=\"\(label)\">\n\(t)\n</attachment>" }
        if let py = py, let err = py.errorMessage, let f = py.errorFile {
            userText += "\n\n<last_error file=\"\(f)\" line=\"\(py.errorLine ?? 0)\">\(err)</last_error>"
        }
        return (userText, ChatStore.names(ctx, chosen.names.map { "/" + $0 } + added.names, more), sources(more) + added.files)
    }

    // the same for the local AI, in a few words: its memory is short, it opens the file with a tool
    func localQuestion(_ text: String) -> (String, String?, [ChatFiles.Source]) {
        let chosen = takeSkills(1800)
        var parts: [String] = []
        var ctx: String?
        target = nil
        let more = takeFiles()
        if includeFile, let n = ws?.activeName, Workspace.isText(n) {
            parts.append("The user has \(n) open" + (editor.map { " (cursor at line \($0.cursor.line))" } ?? ""))
            if let sel = selectedText(), !sel.isEmpty { parts.append("Selected text:\n" + String(sel.prefix(1500))) }
            ctx = Workspace.displayName(n)
        }
        let added = takeExtras(max(800, 3000 / max(1, extras.count)))
        for (label, t) in added.texts { parts.append("\(label):\n" + t) }
        if let py = py, let e = py.errorMessage {
            parts.append("Last error: \(py.errorFile ?? "?"), line \(py.errorLine ?? 0): " + e)
        }
        return (chosen.text + (parts.isEmpty ? "" : "[Idle Pro: " + parts.joined(separator: ". ") + "]\n\n") + text,
                ChatStore.names(ctx, chosen.names.map { "/" + $0 } + added.names, more), sources(more) + added.files)
    }

    private func selectedText() -> String? {
        guard let tv = editor?.textView, let r = tv.selectedTextRange, !r.isEmpty else { return nil }
        return tv.text(in: r)
    }

    func systemPrompt(_ agent: AIAgent) -> String {
        let ws = self.ws
        let files = (ws?.names ?? []).prefix(300).joined(separator: "\n")
        var s = """
        You are \(agent.name), the AI assistant inside Idle Pro, a code editor for iPad that looks and works like VS Code.
        Version of the app: \(AppInfo.forAI).
        Python runs in Pyodide (CPython compiled to WebAssembly, version \(PythonStore.shared.active.python)): \
        input() works, files are read and written in the open folder, pure-Python packages can be installed from PyPI, \
        numpy/pandas/matplotlib and the other Pyodide packages are available. There are no subprocesses and no raw sockets.
        The editor can also run JavaScript files (.js) and SQL files (SQLite), and Jupyter notebooks (.ipynb).
        The user is often a student: explain clearly and simply, and answer in the language the user writes in.
        Be concise. Use Markdown; put code in fenced blocks with the language.
        Open folder: "\(ws?.folderTitle ?? "")". Its files:
        \(files)
        """
        if mode == .agent {
            s += """

            You are in Agent mode: change the files with the tools instead of pasting whole files in the chat. \
            Prefer edit_file for small changes. After changing code, run it (run_file or run_python) to check it \
            works when that makes sense, and fix what fails. Don't run programs that wait for input() unless the \
            user asked. When you're done, say briefly what you changed. \
            With full access you can also use the interface like the user (computer use): get_ui_tree lists the \
            controls on screen, tap_element taps one, type_text and press_key type in fields, scroll; prefer the \
            direct tools when one does the job. For a task of more than 3 steps use set_plan (the user follows it), \
            and wait_for after starting something long; ui_coverage shows what on screen has no id. \
            In the browser, browser_devtools sends Chrome DevTools Protocol commands to the page (inspect.toggle \
            shows DevTools to the user). Files that aren't text open as previews (SQLite: sqlite.query; archives: \
            Extract All); editor.preview shows HTML, Markdown, CSV and SVG next to the editor. \
            The terminals tool manages split terminals: terminal 1 is the one of Run; the others have their own Python. \
            Deleting, discarding and publishing ask the user in Idle Pro: if the answer is no, don't insist. \
            If a tool says the user pressed Stop, stop and wait.
            """
        } else {
            s += "\n\nYou are in Ask mode: you can read files, but not change them. Show code in the chat."
        }
        for more in [SkillStore.shared.promptText, MCPStore.shared.promptText] where !more.isEmpty { s += "\n\n" + more }
        return s
    }

    // the text of the code block at the cursor of the editor
    func insertAtCursor(_ code: String) {
        guard let tv = editor?.textView, let r = tv.selectedTextRange else { return }
        tv.replace(r, withText: code)
    }
}

struct ChatError: LocalizedError {
    let status: Int
    let body: String
    var message: String?
    var agent: AIAgent = .claude

    // OpenAI doesn't keep the conversation any more (previous_response_id not found)
    var conversationLost: Bool { (body + " " + (message ?? "")).lowercased().contains("previous_response") || (body + " " + (message ?? "")).contains("Previous response") }

    var errorDescription: String? {
        var m = message ?? ""
        if m.isEmpty, let d = body.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            if let e = o["error"] as? [String: Any] {
                m = e["message"] as? String ?? ""
            } else if let e = o["message"] as? String {
                m = e
            }
        }
        // Gemini answers in a list sometimes: [{ "error": … }]
        if m.isEmpty, let d = body.data(using: .utf8), let a = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]],
           let e = a.first?["error"] as? [String: Any] {
            m = e["message"] as? String ?? ""
        }
        let low = m.lowercased()
        if low.contains("api key not valid") || low.contains("invalid api key") || low.contains("incorrect api key") {
            return "The API key isn't valid. Check it in the settings of the chat."
        }
        switch status {
        case 401: return "The API key isn't valid. Check it in the settings of the chat."
        case 403: return "This key can't use the API" + (m.isEmpty ? "." : ": \(m)")
        case 404:
            return "This model isn't available for your key: choose another one in the settings of the chat (↻ refreshes the list)." + (m.isEmpty ? "" : " (\(m))")
        case 429:
            if agent == .gemini { return "You reached the limit of your Gemini key for now (requests per minute or per day of the free tier): wait a little, or choose a lighter model." }
            if agent == .chatGPT && (low.contains("quota") || low.contains("billing")) { return "Your OpenAI account has no credit left: add some on platform.openai.com › Billing." }
            return "Too many requests right now: wait a moment and try again."
        case 529, 503, 500, 502: return "\(agent.name) is overloaded right now: try again in a moment."
        default:
            if status == 400 && low.contains("credit") { return "Your API account has no credit left: add some on \(agent.consoleName)." }
            if !m.isEmpty { return m }
            return status == 0 ? "The answer stopped with an error." : "Error \(status) from the API."
        }
    }
}

// MARK: - The panel: the secondary side bar

struct ChatPanel: View {
    @ObservedObject var store: ChatStore
    @ObservedObject private var library = ChatLibrary.shared
    let ws: Workspace
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch store.screen {
            case .list:
                ChatListView(store: store, onClose: onClose)
            case .setup(let a):
                ChatSetupView(store: store, agent: a, onClose: onClose)
                    .id(a)
            case .chat:
                ChatView(store: store, chat: store.current, ws: ws, onClose: onClose)
                    .id(store.current.id)
            }
        }
        .background(VS.sideBar)
        .onAppear {
            library.refreshLocal()
            store.current.load()
        }
    }
}

// the title of each page of the panel
private struct ChatHeader<Leading: View, Trailing: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 4) {
            leading()
            Text(title)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg)
                .lineLimit(1).truncationMode(.tail)
                .padding(.leading, 2)
            Spacer(minLength: 4)
            trailing()
            ActionButton(icon: .close, help: "Close", agentID: "chat.close", action: onClose)
        }
        .padding(.horizontal, 8)
        .frame(height: VS.titleBarHeight)
    }
}

// MARK: The list of the chats, and the providers

struct ChatListView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject private var library = ChatLibrary.shared
    let onClose: () -> Void
    @State private var renaming: UUID?
    @State private var newTitle = ""
    @FocusState private var titleFocused: Bool

    private func askDelete(_ c: ChatConversation) {
        AppQuestion.delete("Delete “\(c.title)”?", "Its messages are deleted from this iPad. The files it changed stay as they are.",
                           button: "Delete Chat", userOnly: true) { store.delete(c) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(title: "Chats", onClose: onClose) {
                ActionButton(icon: .arrowLeft, help: "Back to the Chat", agentID: "chat.back") { store.screen = .chat }
            } trailing: {
                ActionButton(icon: .newSession, help: "New Chat", agentID: "chat.new") { store.newChat() }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if library.chats.isEmpty {
                        Text("Your chats will be here. They stay on this iPad.")
                            .font(.system(size: 12)).foregroundStyle(VS.descFg)
                            .padding(.horizontal, 10).padding(.vertical, 8)
                    }
                    ForEach(groups, id: \.0) { g in
                        sectionTitle(g.0)
                        ForEach(g.1) { c in row(c) }
                    }
                    sectionTitle("Providers")
                    ForEach(ChatLibrary.agents, id: \.self) { a in provider(a) }
                }
                .padding(.horizontal, 6).padding(.bottom, 12)
            }
        }
    }

    private var groups: [(String, [ChatConversation])] {
        let cal = Calendar.current
        var out: [(String, [ChatConversation])] = []
        for c in library.chats {
            let name = cal.isDateInToday(c.date) ? "Today" : (cal.isDateInYesterday(c.date) ? "Yesterday" : "Earlier")
            if out.last?.0 == name { out[out.count - 1].1.append(c) } else { out.append((name, [c])) }
        }
        return out
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
    }

    @ViewBuilder private func row(_ c: ChatConversation) -> some View {
        if renaming == c.id {
            TextField("", text: $newTitle)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .focused($titleFocused)
                .onSubmit { endRename(c) }
                .onChange(of: titleFocused) { _, f in if !f { endRename(c) } }
                .agentField("chat.rename", "New name of the chat", text: $newTitle, submit: { endRename(c) }, focus: { titleFocused = true })
                .padding(.horizontal, 8).frame(height: 28)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.accent, lineWidth: 1))
                .padding(.vertical, 6)
        } else {
            ChatListRow(chat: c, selected: c.id == store.current.id, onOpen: { store.open(c) }, onDelete: { askDelete(c) })
                .vsContextMenu(agent: "chat.item:" + c.title) {
                    [.item("Open") { store.open(c) },
                     .item("Rename…") {
                         newTitle = c.title
                         renaming = c.id
                         DispatchQueue.main.async { titleFocused = true }
                     },
                     .separator,
                     .item("Delete…", destructive: true) { askDelete(c) }]
                }
        }
    }

    private func endRename(_ c: ChatConversation) {
        guard renaming == c.id else { return }
        renaming = nil
        library.rename(c, newTitle)
    }

    private func provider(_ a: AIAgent) -> some View {
        let ready = library.isReady(a)
        return Button { store.screen = .setup(a) } label: {
            HStack(spacing: 10) {
                AIAgentMark(agent: a, size: 16).frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.system(size: 13)).foregroundStyle(VS.fg)
                    Text(library.state(a)).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                }
                Spacer(minLength: 4)
                if ready { Circle().fill(Color(hex: 0x89D185)).frame(width: 7, height: 7) }
                Codicon(.chevronRight, size: 14, color: VS.descFg)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRow(selected: false)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .agentControl("chat.setup:" + a.rawValue, "\(a.name): " + (ready ? "settings of the chat" : "set it up"), role: "item",
                      value: library.state(a)) { store.screen = .setup(a) }
    }
}

// one chat of the list (it watches the chat: the title, and if it is writing)
private struct ChatListRow: View {
    @ObservedObject var chat: ChatConversation
    let selected: Bool
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            AIAgentMark(agent: chat.agent, size: 16).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(chat.title).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Text(chat.busy ? "Writing…" : ChatLibrary.shared.modelName(chat.model, chat.agent) + " · " + when)
                    .font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 4)
            if chat.busy {
                ProgressView().controlSize(.mini).frame(width: 22, height: 22)
            } else {
                ActionButton(icon: .trash, help: "Delete Chat", iconSize: 14, color: VS.descFg, agentID: "chat.delete:" + chat.title, action: onDelete)
            }
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .contentShape(Rectangle())
        .listRow(selected: selected)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onTapGesture(perform: onOpen)
        .agentControl("chat.item:" + chat.title, "\(chat.title) (\(chat.agent.name))", role: "item", selected: selected, action: onOpen)
    }

    private var when: String {
        if Calendar.current.isDateInToday(chat.date) || Calendar.current.isDateInYesterday(chat.date) {
            return chat.date.formatted(date: .omitted, time: .shortened)
        }
        return chat.date.formatted(.dateTime.day().month(.abbreviated))
    }
}

// MARK: The page of a provider: the key, the model, the mode

struct ChatSetupView: View {
    @ObservedObject var store: ChatStore
    let agent: AIAgent
    @ObservedObject private var library = ChatLibrary.shared
    let onClose: () -> Void
    @State private var keyField = ""

    private var ready: Bool { library.isReady(agent) }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(title: agent.name, onClose: onClose) {
                ActionButton(icon: .arrowLeft, help: "Back", agentID: "chat.back") { store.back() }
            } trailing: { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if agent == .localAI {
                        intro
                        if ready { VSButton(title: "Start Chatting") { store.newChat(agent) } }
                        if ready { modelSection }
                        LocalModelsSection()
                        // Apple's own model: only when it can be turned on
                        switch library.local {
                        case .turnedOff, .downloading: LocalAIUnavailable()
                        case .available: modeSection
                        default: EmptyView()
                        }
                    } else {
                        intro
                        keySection
                        modelSection
                        modeSection
                        if ready { VSButton(title: "Start Chatting") { store.newChat(agent) } }
                    }
                }
                .padding(16)
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AIAgentMark(agent: agent, size: 22)
                Text(agent.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(VS.fg)
            }
            Text(agent == .localAI
                 ? "An AI on this iPad: it works offline, and nothing leaves the device."
                 : agent.chatIntro)
                .font(.system(size: 13)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var keySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("API KEY").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
            // agent: skip the key is typed only by the user
            SecureField("", text: $keyField, prompt: Text(ready ? "•••••••• (saved)" : agent.keyPrompt).foregroundStyle(Color(hex: 0x989898)))
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit(saveKey)
                .padding(.horizontal, 8).frame(height: 28)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
            HStack(spacing: 8) {
                VSButton(title: "Save Key", enabled: !keyField.trimmingCharacters(in: .whitespaces).isEmpty, action: saveKey)
                if ready { VSButton(title: "Remove Key", secondary: true) { library.setKey("", for: agent) } }
            }
            Text(agent.keyHelp)
                .font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            Link("Open \(agent.consoleName)", destination: URL(string: agent.consoleURL)!)
                .font(.system(size: 12)).foregroundStyle(VS.accent)
                .agentControl("chat.openConsole", "Open \(agent.consoleName) (in Safari)", role: "link") {
                    if let u = URL(string: agent.consoleURL) { UIApplication.shared.open(u) }
                }
        }
    }

    private func saveKey() {
        guard !keyField.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        library.setKey(keyField, for: agent)
        keyField = ""
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("MODEL OF THE NEW CHATS").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                Spacer()
                if library.loadingModels.contains(agent) {
                    ProgressView().controlSize(.mini)
                } else if ready && agent != .localAI {
                    ActionButton(icon: .refresh, help: "Refresh the list of models", size: 22, iconSize: 13,
                                 agentID: "chat.refreshModels") { library.refreshModels(agent) }
                }
            }
            if let e = library.modelsError[agent] {
                Text(e).font(.system(size: 11)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(library.models(agent)) { m in
                choiceRow(m.name, m.detail, library.defaultModel(agent) == m.id) {
                    library.setDefaultModel(m.id, agent)
                    if store.current.isNew && store.current.agent == agent { store.current.model = m.id }
                }
            }
        }
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("MODE").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                ForEach(ChatMode.allCases) { m in
                    choiceRow(m.rawValue, m.detail, store.mode == m) { store.mode = m }
                }
            }
            if store.mode == .agent {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHAT THE AI CAN DO (AGENT MODE)").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    AgentAccessPicker()
                }
            }
        }
    }

    private func choiceRow(_ title: String, _ detail: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14)).foregroundStyle(on ? VS.accent : VS.descFg)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13)).foregroundStyle(VS.fg)
                    if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(VS.descFg) }
                }
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("chat.choice:" + title, title + " — " + detail, role: "option", selected: on, action: action)
    }
}

// MARK: The chat

struct ChatView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var chat: ChatConversation
    @ObservedObject private var library = ChatLibrary.shared
    @ObservedObject var ws: Workspace
    let onClose: () -> Void
    @FocusState private var inputFocused: Bool

    private var ready: Bool { library.isReady(chat.agent) }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(title: chat.isNew ? "New Chat" : chat.title, onClose: onClose) {
                ActionButton(icon: .history, help: "All Chats", agentID: "chat.list") { store.screen = .list }
            } trailing: {
                ActionButton(icon: .newSession, help: "New Chat", enabled: !chat.isNew, agentID: "chat.new") { store.newChat() }
                ActionButton(icon: .settingsGear, help: "\(chat.agent.name) Settings", agentID: "chat.settings") { store.screen = .setup(chat.agent) }
            }
            messageList
            if ready { inputBox } else { notReady }
        }
        .onAppear { chat.load() }
    }

    // a chat whose AI has no key any more (or a new one with nothing set up)
    private var notReady: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(chat.agent == .localAI ? "Download a model to use the local AI." : "\(chat.agent.name) needs an API key to answer.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
            VSButton(title: chat.agent == .localAI ? "Choose a Model" : "Set Up \(chat.agent.name)", wide: true) { store.screen = .setup(chat.agent) }
        }
        .padding(12)
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if chat.messages.isEmpty { welcome }
                    ForEach(chat.messages) { m in
                        messageView(m).id(m.id)
                    }
                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { if !chat.messages.isEmpty { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onChange(of: chat.messages) { _, m in if !m.isEmpty { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
    }

    private var whatItDoes: String {
        if chat.localModel != nil {
            return library.modelName(chat.model, chat.agent) + " answers on this iPad, offline. Ask it to change your code: tap Apply… to see the changes before they are made."
        }
        let n = chat.agent.name
        return store.mode == .agent ? "Agent mode: \(n) can edit your files and run them." : "Ask mode: \(n) reads your files and answers."
    }

    private var boxHint: String {
        let n = chat.agent.name
        return store.mode == .agent && chat.localModel == nil ? "Ask \(n) to change your code… (/ for prompts and skills)" : "Ask \(n)… (/ for prompts and skills)"
    }

    // a new chat: which AI, and a few ideas
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            AIAgentMark(agent: chat.agent, size: 30)
            Text("Ask \(chat.agent.name)").font(.system(size: 18, weight: .semibold)).foregroundStyle(VS.fg)
            Text(whatItDoes)
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(ChatLibrary.agents, id: \.self) { a in agentCard(a) }
            }
            .padding(.vertical, 6)
            if ready {
                VStack(alignment: .leading, spacing: 6) {
                    suggestion("Explain this file")
                    suggestion("Why does my code give this error?")
                    suggestion("Add comments to the code")
                    suggestion("Write tests for the functions of this file")
                }
            }
        }
        .padding(.top, 12)
    }

    private func agentCard(_ a: AIAgent) -> some View {
        let on = chat.agent == a
        let set = library.isReady(a)
        return Button { store.choose(a) } label: {
            HStack(spacing: 8) {
                AIAgentMark(agent: a, size: 18).opacity(set ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(set ? VS.fg : VS.descFg)
                    Text(library.state(a)).font(.system(size: 11)).foregroundStyle(VS.descFg)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? Color(hex: a.color).opacity(0.10) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color(hex: a.color).opacity(0.6) : VS.widgetBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("chat.agent:" + a.rawValue, set ? "Chat with \(a.name)" : "Set up \(a.name)", role: "option",
                      value: library.state(a), selected: on) { store.choose(a) }
    }

    private func suggestion(_ s: String) -> some View {
        Button { store.send(s) } label: {
            Text(s).font(.system(size: 12)).foregroundStyle(VS.fg)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .agentControl("chat.suggestion:" + s, "Ask: " + s, role: "item") { store.send(s) }
    }

    @ViewBuilder private func messageView(_ m: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if m.role == .user {
                    ProfileAvatar(profile: AccountStore.shared.active, photo: AccountStore.shared.activePhoto, size: 20)
                    Text(AccountStore.shared.active.displayName == "Default" ? "You" : AccountStore.shared.active.displayName)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg)
                } else {
                    AIAgentMark(agent: m.agent, size: 15)
                        .frame(width: 20, height: 20)
                    Text(m.agent.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg)
                }
                if let c = m.context {
                    HStack(spacing: 3) {
                        FileIcon(path: c, size: 12)
                        Text(c).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(2)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            ForEach(m.blocks) { b in
                if let t = b.text {
                    ChatMarkdown(text: t, onInsert: { store.insertAtCursor($0) }, applyTo: applyTo(m), onApply: { store.proposeEdit($0, m) })
                } else if let call = b.tool {
                    toolRow(call)
                }
            }
            if let n = store.editNote, n.message == m.id {
                Text(n.text).font(.system(size: 12)).foregroundStyle(Color(hex: 0xE2C08D)).fixedSize(horizontal: false, vertical: true)
                    .agentControl("chat.editNote", n.text, role: "text", action: nil)
            }
            if store.toFix == m.id, !chat.busy {
                SettingsButton(title: "Fix the Error", id: "chat.fixError", label: "Ask the AI to fix the error of the program") { store.askToFix() }
            }
            if m.role == .assistant && m.blocks.isEmpty && m.error == nil && chat.busy && m.id == chat.messages.last?.id {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").font(.system(size: 12)).foregroundStyle(VS.descFg)
                }
            }
            if let e = m.error {
                HStack(alignment: .top, spacing: 6) {
                    Codicon(.error, size: 14, color: Color(hex: 0xF14C4C))
                    Text(e).font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
                }
                // the same question, with the same attachments
                if store.canTryAgain(m) {
                    SettingsButton(title: "Try Again", id: "chat.tryAgain", label: "Ask the same question again, with its attachments",
                                   secondary: true) { store.tryAgain() }
                }
            }
        }
    }

    // the file the code of an answer can go to: not while it is being written
    private func applyTo(_ m: ChatMessage) -> String? {
        guard m.role == .assistant, let f = m.file, !(chat.busy && m.id == chat.messages.last?.id) else { return nil }
        return f
    }

    private func toolRow(_ c: ChatToolCall) -> some View {
        HStack(spacing: 6) {
            switch c.status {
            case .running: ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            case .done: Codicon(.check, size: 13, color: Color(hex: 0x89D185))
            case .failed: Codicon(.close, size: 13, color: Color(hex: 0xF14C4C))
            }
            if c.name.hasPrefix("mcp__") { Codicon(.plug, size: 13, color: VS.descFg) }
            Text(c.title).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
            if !c.detail.isEmpty {
                Text(c.detail).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
            }
            Spacer(minLength: 4)
            if c.undo != nil {
                if c.undone {
                    Text("Undone").font(.system(size: 11)).foregroundStyle(VS.descFg)
                } else {
                    Button("Undo") { store.undo(c) }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(VS.accent)
                        .agentControl("chat.undo:" + c.title, "Undo: " + c.title) { store.undo(c) }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.border, lineWidth: 1))
    }

    // MARK: The box to write in

    private var inputBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.pickingFiles { ChatAttachPicker(store: store, ws: ws) }
            ChipFlow {
                if let n = ws.activeName { currentFileChip(n) }
                ForEach(store.skills, id: \.self) { n in skillChip(n) }
                ForEach(ChatExtra.chips(store.extras)) { c in extraChip(c) }
                ForEach(shownFiles, id: \.self) { p in fileChip(p) }
                ActionButton(icon: .add, help: "Add context: files, screenshots, chats, issues…", size: 20, iconSize: 14,
                             active: store.pickingFiles, agentID: "chat.attach") { store.pickingFiles.toggle() }
            }
            // a problem of something added after the list was closed
            if !store.pickingFiles, store.attachBusy {
                Text("Reading the files…").font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
            if !store.pickingFiles, let n = store.attachNote {
                Text(n).font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
            if let a = store.askingPictures { picturesQuestion(a) }
            QuickPromptList(text: chat.draft) { p in
                chat.draft = ""
                if let s = p.skill {
                    if !store.skills.contains(s) { store.skills.append(s) }
                    inputFocused = true
                } else {
                    store.send(p.prompt)
                }
            }
            TextField("", text: $chat.draft, prompt: Text(boxHint)
                .foregroundStyle(Color(hex: 0x989898)), axis: .vertical)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .lineLimit(1...10)
                .focused($inputFocused)
                .agentField("chat.input", "Message to \(chat.agent.name) in the chat of Idle Pro", text: $chat.draft,
                            submit: { submit() }, focus: { inputFocused = true })
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    submit()
                    return .handled
                }
            HStack(spacing: 6) {
                // the local models only answer: there is no Agent mode to choose
                if chat.localModel == nil {
                    VSMenuControl(id: "chat.mode", label: "Mode of the chat (Ask / Agent)", value: store.mode.rawValue) {
                        ChatMode.allCases.map { m in VSMenuItem.item(m.rawValue, checked: store.mode == m) { store.mode = m } }
                    } content: {
                        Text(store.mode.rawValue).font(.system(size: 11)).foregroundStyle(VS.fg)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                modelMenu
                Spacer()
                if chat.busy {
                    ActionButton(icon: .stopCircle, help: "Stop", agentID: "chat.stop") { chat.stop() }
                } else {
                    ActionButton(icon: .send, help: "Send (⏎)", color: chat.draft.trimmingCharacters(in: .whitespaces).isEmpty ? VS.descFg : VS.accent,
                                 agentID: "chat.send") {
                        submit()
                    }
                }
            }
        }
        .padding(8)
        .background(VS.input, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(inputFocused ? VS.accent : VS.inputBorder, lineWidth: 1))
        .padding(10)
        .sheet(isPresented: $store.choosingInFiles) {
            AnyFilePicker { urls in
                store.choosingInFiles = false
                store.pickingFiles = false
                store.addChosen(urls)
            }
        }
    }

    private var whyNoPictures: String {
        let n = library.modelName(chat.model, chat.agent)
        if let m = chat.localModel, LocalModels.shared.failedToSee(m) { return "\(n) couldn't look at the last picture: probably there isn't enough memory." }
        if let m = chat.localModel, m.eyes > 0 { return "\(n) can look at pictures only with one more file: Settings › AI › Local models › Add Pictures (\(AppMemory.text(m.eyes)))." }
        return "\(n) can't look at pictures."
    }

    private func picturesQuestion(_ a: ChatStore.PictureAsk) -> some View {
        let t = whyNoPictures + " iPadOS can read the text in the picture and send that instead: drawings, charts and formulas are lost."
        return VStack(alignment: .leading, spacing: 8) {
            Text(t).font(.system(size: 12)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
                .agentControl("chat.pictures", t, role: "text", action: nil)
            ChipFlow(spacing: 6) {
                SettingsButton(title: "Send the Text", id: "chat.pictures.text", label: "Send the text that iPadOS reads in the picture") { store.answerPictures(read: true) }
                SettingsButton(title: "Send Without It", id: "chat.pictures.without", label: "Send the question with only the name of the picture", secondary: true) { store.answerPictures(read: false) }
                SettingsButton(title: "Cancel", id: "chat.pictures.cancel", label: "Don't send the question", secondary: true) { store.answerPictures(read: nil) }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.border, lineWidth: 1))
    }

    // the files added with + (the open file has its own chip)
    private var shownFiles: [String] {
        store.files.filter { !(store.includeFile && $0 == ws.activeName) && ws.isListed($0) }
    }

    private func currentFileChip(_ n: String) -> some View {
        Button { store.includeFile.toggle() } label: {
            HStack(spacing: 4) {
                FileIcon(path: n, size: 12)
                Text(Workspace.displayName(n)).font(.system(size: 11))
                    .foregroundStyle(store.includeFile ? VS.fg : VS.descFg)
                    .strikethrough(!store.includeFile)
                    .lineLimit(1)
                Text(store.includeFile ? "Current file" : "Not attached").font(.system(size: 10)).foregroundStyle(VS.descFg)
            }
            .padding(.horizontal, 6).frame(height: 20)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("Attach the open file to your question")
        .agentControl("chat.includeFile", "Attach the open file " + Workspace.displayName(n) + " to the question", role: "toggle",
                      value: store.includeFile ? "on" : "off", selected: store.includeFile) { store.includeFile.toggle() }
    }

    private func unseenNote(_ p: String) -> String {
        if chat.agent == .localAI, FileTypes.kind(p) == .image {
            return "\(p) — this model can't look at pictures: before sending you can choose to send the text in it"
        }
        let how = store.mode == .agent ? "it can open it with Python" : "in Agent mode it can open it with Python"
        return "\(p) — \(chat.agent.name) can't read this type in a message, it gets only its name (\(how))"
    }

    private func fileChip(_ p: String) -> some View {
        // what this AI can't read in the message is given by name: said here, before sending
        let seen = ChatFiles.canSee(p, chat.agent, eyes: chat.seesPictures)
        let note = seen ? p : unseenNote(p)
        return HStack(spacing: 4) {
            FileIcon(path: p, size: 12)
            Text(Workspace.displayName(p)).font(.system(size: 11)).foregroundStyle(VS.fg).lineLimit(1)
            if !seen { Text("by name").font(.system(size: 10)).foregroundStyle(VS.descFg) }
            Button { store.removeFile(p) } label: { Codicon(.close, size: 11, color: VS.descFg).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .agentControl("chat.removeFile:" + p, "Remove " + note) { store.removeFile(p) }
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        .help(note)
    }

    private func skillChip(_ n: String) -> some View {
        HStack(spacing: 4) {
            Codicon(.wand, size: 12, color: VS.accent)
            Text(n).font(.system(size: 11)).foregroundStyle(VS.fg).lineLimit(1)
            Text("Skill").font(.system(size: 10)).foregroundStyle(VS.descFg)
            Button { store.toggleSkill(n) } label: { Codicon(.close, size: 11, color: VS.descFg).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .agentControl("chat.removeSkill:" + n, "Remove the skill " + n) { store.toggleSkill(n) }
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        .help(SkillStore.shared.find(n)?.description ?? n)
    }

    private func extraChip(_ c: ChatExtra.Chip) -> some View {
        let unseen = c.paths.filter { !ChatFiles.canSee($0, chat.agent, eyes: chat.seesPictures) }.count
        let note = unseen == 0 ? "" : (c.paths.count == 1 ? "by name" : "\(unseen) by name")
        let help = c.name + (unseen == 0 ? "" : " — \(chat.agent.name) can't read \(c.paths.count == 1 ? "this type" : "some types") in a message, it gets only the name")
        return HStack(spacing: 4) {
            if let f = c.file { FileIcon(path: f, size: 12) } else { Codicon(c.icon, size: 12, color: VS.descFg) }
            Text(c.name).font(.system(size: 11)).foregroundStyle(VS.fg).lineLimit(1)
            if !note.isEmpty { Text(note).font(.system(size: 10)).foregroundStyle(VS.descFg) }
            Button { removeExtra(c) } label: { Codicon(.close, size: 11, color: VS.descFg).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .agentControl("chat.removeAttachment:" + c.name, "Remove " + help) { removeExtra(c) }
        }
        .padding(.horizontal, 6).frame(height: 20)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
        .help(help)
    }

    private func removeExtra(_ c: ChatExtra.Chip) { store.extras.removeAll { c.ids.contains($0.id) } }

    // the model of this chat; the other AIs start a new chat
    private var modelMenu: some View {
        VSMenuControl(id: "chat.model", label: "Model of the chat, and the other AIs (in a new chat)",
                      value: library.modelName(chat.model, chat.agent), items: { modelItems() }) {
            HStack(spacing: 4) {
                AIAgentMark(agent: chat.agent, size: 11)
                Text(library.modelName(chat.model, chat.agent)).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                Codicon(.chevronDown, size: 10, color: VS.descFg)
            }
        }
    }

    private var others: [AIAgent] { ChatLibrary.agents.filter { $0 != chat.agent } }

    private func modelItems() -> [VSMenuItem] {
        var out: [VSMenuItem] = library.models(chat.agent).map { m in
            VSMenuItem.item(m.name, checked: chat.model == m.id) { store.choose(model: m.id) }
        }
        out.append(.separator)
        for a in others {
            if library.isReady(a) {
                out.append(.item("New Chat with \(a.name)") { store.newChat(a) })
            } else {
                out.append(.item("Set Up \(a.name)…") { store.screen = .setup(a) })
            }
        }
        return out
    }

    private func submit() {
        let t = chat.draft
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !chat.busy else { return }
        chat.draft = ""
        store.sendTyped(t)
    }
}

// MARK: - The text of an answer: Markdown, and code blocks with Copy / Insert at Cursor

struct ChatMarkdown: View {
    let text: String
    let onInsert: (String) -> Void
    var applyTo: String? = nil
    var onApply: ((String) -> Void)? = nil

    enum Part { case text(String), code(String, String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ChatMarkdown.parts(text).enumerated()), id: \.offset) { _, p in
                switch p {
                case .text(let t):
                    MarkdownBlock(text: t, widest: 240)
                        .copyMenu { t }
                case .code(let lang, let code):
                    if lang.lowercased() == "math" { MathBlockView(latex: code) } else { codeBlock(lang, code) }
                }
            }
        }
    }

    private func codeBlock(_ lang: String, _ code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(lang.isEmpty ? "code" : lang).font(.system(size: 10)).foregroundStyle(VS.descFg)
                Spacer()
                if let f = applyTo, let go = onApply, !ChatStore.notCode.contains(lang.lowercased()) { applyButton(f) { go(code) } }
                ActionButton(icon: .copy, help: "Copy", size: 22, iconSize: 13) { UIPasteboard.general.string = code }
                ActionButton(icon: .insert, help: "Insert at Cursor", size: 22, iconSize: 13) { onInsert(code) }
            }
            .padding(.leading, 8).padding(.trailing, 2)
            .frame(height: 24)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(VS.fg)
                    .copyMenu { code }
                    .padding(.horizontal, 8).padding(.bottom, 8)
            }
        }
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.border, lineWidth: 1))
    }

    private func applyButton(_ file: String, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 4) {
                Codicon(.diff, size: 12, color: VS.accent)
                Text("Apply…").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.accent)
            }
            .padding(.horizontal, 6).frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("chat.apply", "Apply this code to \(Workspace.displayName(file)): shows the changes first", action: go)
    }

    static func parts(_ s: String) -> [Part] {
        var out: [Part] = []
        var buf: [String] = []
        var code: [String]?
        var lang = ""
        for line in s.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if let c = code {
                    out.append(.code(lang, c.joined(separator: "\n")))
                    code = nil
                } else {
                    if !buf.isEmpty { out.append(.text(buf.joined(separator: "\n"))); buf = [] }
                    lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    code = []
                }
                continue
            }
            if code != nil { code?.append(line) } else { buf.append(line) }
        }
        if let c = code { out.append(.code(lang, c.joined(separator: "\n"))) }   // still being written
        if !buf.isEmpty { out.append(.text(buf.joined(separator: "\n"))) }
        return out
    }
}

// An observer of NotificationCenter that removes itself once
final class ObserverBox {
    var token: NSObjectProtocol?
    func remove() {
        if let t = token { NotificationCenter.default.removeObserver(t) }
        token = nil
    }
}
