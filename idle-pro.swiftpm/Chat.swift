import SwiftUI
import UIKit
import Combine

// MARK: - The AI in the app (like the Chat of VS Code): a panel on the right that talks to the AI chosen in
// the AI panel (Claude, ChatGPT or Gemini) through its API with your own key (kept in the Keychain; the
// backends are in ChatProviders.swift). In Ask mode the AI can read the files; in Agent mode it can also
// write and edit them and run code to check its work.

enum ChatMode: String, CaseIterable, Identifiable {
    case ask = "Ask", agent = "Agent"
    var id: String { rawValue }
    var detail: String {
        self == .ask ? "Answers and explains: it can read your files" : "Edits files and runs code to check its work"
    }
}

struct ChatToolCall: Equatable {
    enum Status: Equatable { case running, done, failed }
    let id: String
    let name: String
    var title: String
    var status: Status = .running
    var detail = ""
    var undo: ChatUndo?
    var undone = false
}

// what a file was before Claude changed it (nil = it didn't exist)
struct ChatUndo: Equatable {
    let path: String
    let before: String?
}

struct ChatBlock: Identifiable, Equatable {
    let id = UUID()
    var text: String?
    var tool: ChatToolCall?
}

struct ChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var blocks: [ChatBlock] = []
    var error: String?
    var context: String?             // the file attached to a question
    var agent: AIAgent = .claude     // who answered
}

@MainActor
final class ChatStore: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var busy = false {
        didSet { if busy != oldValue { ClaudeActivity.shared.setThinking(busy) } }
    }
    @Published var mode: ChatMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "chat.mode") }
    }
    // the AI of the API key chat: the one chosen in the AI panel (Claude, ChatGPT, Gemini)
    @Published private(set) var provider: AIAgent
    @Published var model: String {
        didSet {
            UserDefaults.standard.set(model, forKey: "chat.model." + provider.rawValue)
            if provider == .claude { UserDefaults.standard.set(model, forKey: "chat.model") }
        }
    }
    @Published private(set) var models: [ChatModel]
    @Published private(set) var loadingModels = false
    @Published private(set) var modelsError: String?
    @Published var includeFile: Bool {
        didSet { UserDefaults.standard.set(includeFile, forKey: "chat.includeFile") }
    }
    // the AIs with a key saved
    @Published private(set) var keyed: Set<AIAgent> = []
    var hasKey: Bool { keyed.contains(provider) }
    func hasKey(for a: AIAgent) -> Bool { keyed.contains(a) }
    // where you talk to the AI: in its app (connector, with your subscription) or here (API key)
    enum Source: String { case app, api }
    @Published var source: Source {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "chat.source") }
    }
    var showConnector: Bool {
        get { source == .app }
        set { source = newValue ? .app : .api }
    }
    @Published var attachment: ChatAttachment?       // something added to the next question (a browser page…)
    // the settings of the API key chat (key, model, mode): opened by "API key" in the AI panel and by the gear
    @Published var settingsOpen = false

    // what the AI can do in the folder (shared with the connector of the AI apps)
    let tools = AgentTools()
    weak var ws: Workspace? { didSet { tools.ws = ws } }
    weak var py: PythonRunner? { didSet { tools.py = py } }
    weak var editor: EditorController? { didSet { tools.editor = editor } }
    // runs a file like the Run button and gives back what it printed (set by the window)
    var runFile: ((String, @escaping (String) -> Void) -> Void)? { didSet { tools.runFile = runFile } }

    private var backend: ChatBackend
    private var task: Task<Void, Never>?
    private var hubWatch: AnyCancellable?

    static func providerOf(_ a: AIAgent?) -> AIAgent {
        if let a = a, a.hasAPIChat { return a }
        return .claude
    }

    static func backend(for a: AIAgent) -> ChatBackend {
        switch a {
        case .chatGPT: return OpenAIBackend()
        case .gemini: return GeminiBackend()
        default: return AnthropicBackend()
        }
    }

    static func savedModel(_ a: AIAgent, in list: [ChatModel]) -> String {
        let d = UserDefaults.standard
        let m = d.string(forKey: "chat.model." + a.rawValue) ?? (a == .claude ? d.string(forKey: "chat.model") : nil)
        if let m = m, list.contains(where: { $0.id == m }) { return m }
        return list.first?.id ?? ""
    }

    init() {
        LaunchGuard.mark("Chat")
        let d = UserDefaults.standard
        mode = ChatMode(rawValue: d.string(forKey: "chat.mode") ?? "") ?? .agent
        let p = ChatStore.providerOf(AIHub.shared.apiAgent)
        provider = p
        let list = ChatModel.saved(p)
        models = list
        model = ChatStore.savedModel(p, in: list)
        backend = ChatStore.backend(for: p)
        includeFile = d.object(forKey: "chat.includeFile") as? Bool ?? true
        var k: Set<AIAgent> = []
        for a in AIHub.choices where Keychain.read(a.keyAccount) != nil { k.insert(a) }
        keyed = k
        if let s = Source(rawValue: d.string(forKey: "chat.source") ?? "") {
            source = s
        } else {
            source = d.bool(forKey: "bridge.enabled") || !k.contains(.claude) ? .app : .api
        }
        // the AI chosen for the API key in the AI panel changes: the chat talks to it (a new conversation)
        hubWatch = AIHub.shared.$apiAgent.sink { [weak self] a in
            let p = ChatStore.providerOf(a)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.switchProvider(p) }
            }
        }
    }

    private func switchProvider(_ p: AIAgent) {
        guard p != provider else { return }
        newChat()
        provider = p
        backend = ChatStore.backend(for: p)
        let list = ChatModel.saved(p)
        models = list
        model = ChatStore.savedModel(p, in: list)
        modelsError = nil
    }

    var modelName: String { models.first { $0.id == model }?.name ?? model }

    func setKey(_ k: String) {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { Keychain.delete(provider.keyAccount) } else { Keychain.write(t, provider.keyAccount) }
        if t.isEmpty { keyed.remove(provider) } else { keyed.insert(provider) }
        if !t.isEmpty { refreshModels() }
    }

    // the models the key can use (also a check of the key)
    func refreshModels() {
        let p = provider
        guard let key = Keychain.read(p.keyAccount), !loadingModels else { return }
        loadingModels = true
        modelsError = nil
        Task {
            do {
                let list = try await ChatModel.fetch(p, key: key)
                guard p == provider else { loadingModels = false; return }
                if !list.isEmpty {
                    ChatModel.save(list, for: p)
                    models = list
                    if !list.contains(where: { $0.id == model }) {
                        // the default it had isn't there: the first of the same kind, else the first
                        let pick = list.first { m in ChatModel.defaults(p).contains { $0.id == m.id } } ?? list[0]
                        model = pick.id
                    }
                }
            } catch {
                if p == provider { modelsError = error.localizedDescription }
            }
            loadingModels = false
        }
    }

    func attach(_ label: String, _ text: String) {
        attachment = ChatAttachment(label: label, text: text)
        showConnector = false
        settingsOpen = !hasKey
    }

    func newChat() {
        stop()
        messages = []
        backend.reset()
    }

    func stop() {
        task?.cancel()
        task = nil
        busy = false
        for i in messages.indices {
            for j in messages[i].blocks.indices where messages[i].blocks[j].tool?.status == .running {
                messages[i].blocks[j].tool?.status = .failed
            }
        }
    }

    // MARK: Sending

    // Stop in the bar over the window stops the answer too
    private var stopObserver: NSObjectProtocol?
    private func watchStop() {
        guard stopObserver == nil else { return }
        stopObserver = NotificationCenter.default.addObserver(forName: .claudeStop, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        // a new question: the AI may work again after a Stop
        ClaudeActivity.shared.resume()
        ClaudeActivity.shared.setAgent(provider)
        watchStop()
        guard let key = Keychain.read(provider.keyAccount) else { keyed.remove(provider); return }
        var userText = text
        var ctx: String?
        if includeFile, let ws = ws, let n = ws.activeName, Workspace.isText(n) {
            let content = String(ws.content(of: n).prefix(60_000))
            var extra = "\n\n<current_file path=\"\(n)\">\n\(content)\n</current_file>"
            if let sel = selectedText(), !sel.isEmpty {
                extra += "\n<selection>\n\(sel.prefix(8000))\n</selection>"
            }
            userText += extra
            ctx = Workspace.displayName(n)
        }
        if let a = attachment {
            userText += "\n\n<attachment name=\"\(a.label)\">\n\(a.text.prefix(60_000))\n</attachment>"
            ctx = (ctx.map { $0 + " + " } ?? "") + a.label
            attachment = nil
        }
        if let py = py, let err = py.errorMessage, let f = py.errorFile {
            userText += "\n\n<last_error file=\"\(f)\" line=\"\(py.errorLine ?? 0)\">\(err)</last_error>"
        }
        messages.append(ChatMessage(role: .user, blocks: [ChatBlock(text: text)], context: ctx))
        backend.beginTurn(userText)
        busy = true
        Perf.phase = "\(provider.name) is answering"
        task = Task { [weak self] in await self?.loop(key: key) }
    }

    private func selectedText() -> String? {
        guard let tv = editor?.textView, let r = tv.selectedTextRange, !r.isEmpty else { return nil }
        return tv.text(in: r)
    }

    private var systemPrompt: String {
        let ws = self.ws
        let files = (ws?.names ?? []).prefix(300).joined(separator: "\n")
        var s = """
        You are \(provider.name), the AI assistant inside Idle Pro, a code editor for iPad that looks and works like VS Code.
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
        return s
    }

    // MARK: The conversation loop: stream an answer, run its tools, send back the results…

    private func loop(key: String) async {
        let agent = provider
        messages.append(ChatMessage(role: .assistant, agent: agent))
        defer {
            busy = false
            task = nil
        }
        let access = mode == .agent ? AgentAccess.current : .read
        let specs = AgentTools.allSpecs.filter { access.allows($0.name) }
        let sink = ChatSink(
            text: { [weak self] t in self?.appendText(t) },
            toolStarted: { [weak self] id, name in
                self?.addTool(ChatToolCall(id: id, name: name, title: AgentTools.title(name, [:])))
            },
            toolInput: { [weak self] id, name, input in
                self?.updateTool(id) { $0.title = AgentTools.title(name, input) }
            })
        let b = backend
        for _ in 0..<ChatStore.maxSteps {
            if Task.isCancelled { return }
            do {
                let calls = try await b.step(key: key, model: model, system: systemPrompt, tools: specs, sink: sink)
                if calls.isEmpty { return }
                var results: [(ChatCall, AgentResult)] = []
                for c in calls {
                    if Task.isCancelled { return }
                    let r = await runTool(c, agent: agent)
                    results.append((c, r))
                }
                b.addResults(results)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { setError(error.localizedDescription) }
                // the question goes out of the history, so it can be asked again
                b.rollback()
                return
            }
        }
        // the limit of steps: the AI stops, and the user can say to go on
        appendText("\n\n_Stopped after \(ChatStore.maxSteps) steps: write “continue” to go on._")
    }

    // the most tool rounds of one answer (computer use needs more than editing code)
    static let maxSteps = 40

    private func setError(_ s: String) {
        guard !messages.isEmpty else { return }
        messages[messages.count - 1].error = s
    }

    private func appendText(_ s: String) {
        guard !messages.isEmpty else { return }
        let i = messages.count - 1
        if let j = messages[i].blocks.indices.last, messages[i].blocks[j].tool == nil {
            messages[i].blocks[j].text = (messages[i].blocks[j].text ?? "") + s
        } else {
            messages[i].blocks.append(ChatBlock(text: s))
        }
    }

    private func addTool(_ call: ChatToolCall) {
        guard !messages.isEmpty else { return }
        // Gemini sends a call whole: its row is added once
        if messages[messages.count - 1].blocks.contains(where: { $0.tool?.id == call.id }) { return }
        messages[messages.count - 1].blocks.append(ChatBlock(tool: call))
    }

    private func updateTool(_ id: String, _ f: (inout ChatToolCall) -> Void) {
        for i in messages.indices.reversed() {
            for j in messages[i].blocks.indices where messages[i].blocks[j].tool?.id == id {
                if var t = messages[i].blocks[j].tool {
                    f(&t)
                    messages[i].blocks[j].tool = t
                }
                return
            }
        }
    }

    // MARK: Tools

    private func runTool(_ c: ChatCall, agent: AIAgent) async -> AgentResult {
        ClaudeActivity.shared.setAgent(agent)
        let r = await tools.call(c.name, c.input, access: mode == .agent ? AgentAccess.current : .read)
        updateTool(c.id) {
            $0.status = r.isError ? .failed : .done
            $0.detail = r.detail.isEmpty && r.isError ? r.text : r.detail
            $0.undo = r.undo
        }
        return r
    }

    func undo(_ call: ChatToolCall) {
        guard let u = call.undo else { return }
        tools.undo(u)
        updateTool(call.id) { $0.undo = u; $0.undone = true }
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

// MARK: - The panel

struct ChatPanel: View {
    @ObservedObject private var hub = AIHub.shared       // name, logo and colors of the chosen AI
    @ObservedObject var store: ChatStore
    let onClose: () -> Void
    @State private var input = ""
    @State private var keyField = ""
    @FocusState private var inputFocused: Bool
    @ObservedObject private var ws: Workspace

    init(store: ChatStore, ws: Workspace, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        self.ws = ws
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.source == .app {
                ConnectorView()
            } else if !store.hasKey || store.settingsOpen {
                settings
            } else {
                messageList
                inputBox
            }
        }
        .background(VS.sideBar)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(store.source == .app ? "\(panelAI.name) app".uppercased() : store.provider.name.uppercased())
                .font(.system(size: 11, weight: .regular)).foregroundStyle(VS.fg).tracking(0.4)
            Spacer()
            if store.source == .api {
                ActionButton(icon: .newSession, help: "New Chat") { store.newChat() }
                ActionButton(icon: .settingsGear, help: "Chat Settings", active: store.settingsOpen) { store.settingsOpen.toggle() }
            }
            ActionButton(icon: .close, help: "Close", action: onClose)
        }
        .padding(.leading, 20).padding(.trailing, 8)
        .frame(height: VS.tabHeight)
    }

    // MARK: Settings: the key, the model

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        AIAgentMark(agent: store.provider, size: 22)
                        Text(store.provider.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(VS.fg)
                    }
                    Text(store.provider.chatIntro)
                        .font(.system(size: 13)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("API KEY").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    SecureField("", text: $keyField, prompt: Text(store.hasKey ? "•••••••• (saved)" : store.provider.keyPrompt).foregroundStyle(Color(hex: 0x989898)))
                        .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(VS.input)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                    HStack(spacing: 8) {
                        VSButton(title: "Save Key", enabled: !keyField.trimmingCharacters(in: .whitespaces).isEmpty) {
                            store.setKey(keyField)
                            keyField = ""
                        }
                        if store.hasKey {
                            VSButton(title: "Remove Key", secondary: true) { store.setKey("") }
                        }
                    }
                    Text(store.provider.keyHelp)
                        .font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
                    Link("Open \(store.provider.consoleName)", destination: URL(string: store.provider.consoleURL)!)
                        .font(.system(size: 12)).foregroundStyle(VS.accent)
                        .agentControl("chat.openConsole", "Open \(store.provider.consoleName) (in Safari)", role: "link") {
                            if let u = URL(string: store.provider.consoleURL) { UIApplication.shared.open(u) }
                        }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("MODEL").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                        Spacer()
                        if store.loadingModels {
                            ProgressView().controlSize(.mini)
                        } else if store.hasKey {
                            ActionButton(icon: .refresh, help: "Refresh the list of models", size: 22, iconSize: 13,
                                         agentID: "chat.refreshModels") { store.refreshModels() }
                        }
                    }
                    if let e = store.modelsError {
                        Text(e).font(.system(size: 11)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(store.models) { m in
                        choiceRow(m.name, m.detail, store.model == m.id) { store.model = m.id }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("MODE").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                    ForEach(ChatMode.allCases) { m in
                        choiceRow(m.rawValue, m.detail, store.mode == m) { store.mode = m }
                    }
                }
                if store.mode == .agent {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("WHAT \(store.provider.name.uppercased()) CAN DO (AGENT MODE)").font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
                        AgentAccessPicker()
                    }
                }
                if store.hasKey {
                    VSButton(title: "Start Chatting", secondary: true) { store.settingsOpen = false }
                }
            }
            .padding(16)
        }
    }

    private func choiceRow(_ title: String, _ detail: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 14)).foregroundStyle(on ? VS.accent : VS.descFg)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13)).foregroundStyle(VS.fg)
                    Text(detail).font(.system(size: 11)).foregroundStyle(VS.descFg)
                }
                Spacer()
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .agentControl("chat.choice:" + title, title + " — " + detail, role: "option", selected: on, action: action)
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if store.messages.isEmpty { welcome }
                    ForEach(store.messages) { m in
                        messageView(m).id(m.id)
                    }
                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            AIAgentMark(agent: store.provider, size: 30)
            Text("Ask \(store.provider.name)").font(.system(size: 18, weight: .semibold)).foregroundStyle(VS.fg)
            Text(store.mode == .agent ? "Agent mode: \(store.provider.name) can edit your files and run them." : "Ask mode: \(store.provider.name) reads your files and answers.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg)
            VStack(alignment: .leading, spacing: 6) {
                suggestion("Explain this file")
                suggestion("Why does my code give this error?")
                suggestion("Add comments to the code")
                suggestion("Write tests for the functions of this file")
            }
            .padding(.top, 4)
        }
        .padding(.top, 20)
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
                        Text(c).font(.system(size: 11)).foregroundStyle(VS.descFg)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            ForEach(m.blocks) { b in
                if let t = b.text {
                    ChatMarkdown(text: t, onInsert: { store.insertAtCursor($0) })
                } else if let call = b.tool {
                    toolRow(call)
                }
            }
            if m.role == .assistant && m.blocks.isEmpty && m.error == nil && store.busy && m.id == store.messages.last?.id {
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
            }
        }
    }

    private func toolRow(_ c: ChatToolCall) -> some View {
        HStack(spacing: 6) {
            switch c.status {
            case .running: ProgressView().controlSize(.mini).frame(width: 14, height: 14)
            case .done: Codicon(.check, size: 13, color: Color(hex: 0x89D185))
            case .failed: Codicon(.close, size: 13, color: Color(hex: 0xF14C4C))
            }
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
            if let a = store.attachment { attachmentChip(a) }
            if let n = ws.activeName {
                Button { store.includeFile.toggle() } label: {
                    HStack(spacing: 4) {
                        FileIcon(path: n, size: 12)
                        Text(Workspace.displayName(n)).font(.system(size: 11))
                            .foregroundStyle(store.includeFile ? VS.fg : VS.descFg)
                            .strikethrough(!store.includeFile)
                        Text(store.includeFile ? "Current file" : "Not attached").font(.system(size: 10)).foregroundStyle(VS.descFg)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Attach the open file to your question")
                .agentControl("chat.includeFile", "Attach the open file " + Workspace.displayName(n) + " to the question", role: "toggle",
                              value: store.includeFile ? "on" : "off", selected: store.includeFile) { store.includeFile.toggle() }
            }
            QuickPromptList(text: input) { p in
                input = ""
                store.send(p.prompt)
            }
            TextField("", text: $input, prompt: Text(store.mode == .agent ? "Ask \(store.provider.name) to change your code… (/ for quick prompts)" : "Ask \(store.provider.name)… (/ for quick prompts)")
                .foregroundStyle(Color(hex: 0x989898)), axis: .vertical)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .lineLimit(1...10)
                .focused($inputFocused)
                .agentField("chat.input", "Message to the \(store.provider.name) chat of Idle Pro (API key)", text: $input,
                            submit: { submit() }, focus: { inputFocused = true })
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    submit()
                    return .handled
                }
            HStack(spacing: 6) {
                Menu {
                    ForEach(ChatMode.allCases) { m in
                        Button { store.mode = m } label: { Text(m.rawValue + (store.mode == m ? "  ✓" : "")) }
                    }
                } label: {
                    Text(store.mode.rawValue).font(.system(size: 11)).foregroundStyle(VS.fg)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                }
                .agentMenu("chat.mode", "Mode of the chat (Ask / Agent)", value: store.mode.rawValue) {
                    ChatMode.allCases.map { m in VSMenuItem.item(m.rawValue, checked: store.mode == m) { store.mode = m } }
                }
                Menu {
                    ForEach(store.models) { m in
                        Button { store.model = m.id } label: { Text(m.name + (store.model == m.id ? "  ✓" : "")) }
                    }
                } label: {
                    Text(store.modelName).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                }
                .agentMenu("chat.model", "Model of the chat", value: store.modelName) {
                    store.models.map { m in VSMenuItem.item(m.name, checked: store.model == m.id) { store.model = m.id } }
                }
                Spacer()
                if store.busy {
                    ActionButton(icon: .stopCircle, help: "Stop", agentID: "chat.stop") { store.stop() }
                } else {
                    ActionButton(icon: .send, help: "Send (⏎)", color: input.trimmingCharacters(in: .whitespaces).isEmpty ? VS.descFg : VS.accent,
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
    }

    private func attachmentChip(_ a: ChatAttachment) -> some View {
        HStack(spacing: 4) {
            Codicon(.globe, size: 12, color: VS.descFg)
            Text(a.label).font(.system(size: 11)).foregroundStyle(VS.fg)
            Button { store.attachment = nil } label: { Codicon(.close, size: 11, color: VS.descFg) }.buttonStyle(.plain)
                .agentControl("chat.removeAttachment", "Remove the attachment “\(a.label)”") { store.attachment = nil }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
    }

    private func submit() {
        let t = input
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !store.busy else { return }
        input = ""
        store.send(QuickPrompt.expand(t))
    }
}

// MARK: - The text of an answer: Markdown, and code blocks with Copy / Insert at Cursor

struct ChatMarkdown: View {
    let text: String
    let onInsert: (String) -> Void

    enum Part { case text(String), code(String, String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(ChatMarkdown.parts(text).enumerated()), id: \.offset) { _, p in
                switch p {
                case .text(let t):
                    MarkdownBlock(text: t)
                        .textSelection(.enabled)
                case .code(let lang, let code):
                    codeBlock(lang, code)
                }
            }
        }
    }

    private func codeBlock(_ lang: String, _ code: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                Text(lang.isEmpty ? "code" : lang).font(.system(size: 10)).foregroundStyle(VS.descFg)
                Spacer()
                ActionButton(icon: .copy, help: "Copy", size: 22, iconSize: 13) { UIPasteboard.general.string = code }
                ActionButton(icon: .insert, help: "Insert at Cursor", size: 22, iconSize: 13) { onInsert(code) }
            }
            .padding(.leading, 8).padding(.trailing, 2)
            .frame(height: 24)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(VS.fg)
                    .textSelection(.enabled)
                    .padding(.horizontal, 8).padding(.bottom, 8)
            }
        }
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(VS.border, lineWidth: 1))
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

struct ChatAttachment {
    let label: String
    let text: String
}
