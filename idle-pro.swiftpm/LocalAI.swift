import SwiftUI
import UIKit
import FoundationModels

// MARK: - Local AI: Apple's on-device model (Foundation Models), for who has no Claude or is offline.
// A classic chatbot in the secondary side bar: ask questions, get errors explained, let it change and
// run your code. It uses the same tools as Claude (the most useful ones: the model is small and its
// memory is short), with the access level chosen in Claude › access.
// It works on devices with Apple Intelligence (iPadOS 26+, M1 or A17 Pro and later); elsewhere the
// panel says the device isn't supported.

enum LocalAIAvailability: Equatable {
    case available
    case notSupported           // this iPad has no Apple Intelligence
    case turnedOff              // Apple Intelligence is off in Settings
    case downloading            // the model is still being downloaded
    case unknown(String)

    static var current: LocalAIAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .notSupported
            case .appleIntelligenceNotEnabled: return .turnedOff
            case .modelNotReady: return .downloading
            @unknown default: return .unknown("\(reason)")
            }
        @unknown default:
            return .unknown("")
        }
    }
}

// One line of the conversation
struct LocalMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant, tool, notice }
    let id = UUID()
    let role: Role
    var text: String
    var failed = false
    var undo: ChatUndo?
    var undone = false
}

// MARK: - The tools for the local model: the same as Claude's, described for a small model

@MainActor
enum LocalAIRunner {
    static weak var tools: AgentTools?
    static var onCall: ((String, [String: Any], AgentResult) -> Void)?

    // the tools the local model gets (few: their descriptions take room in its short memory)
    static let chosen: [String: String] = [
        "get_state": "What Idle Pro shows now: folder, open tabs, cursor, panels, last error.",
        "get_open_file": "The file open in the editor: path, text, cursor line, selection.",
        "list_files": "List the files of the folder.",
        "read_file": "Read a file of the folder.",
        "search_files": "Find text in all the files of the folder.",
        "edit_file": "Change code: replace old_text (exact, appears once) with new_text in a file.",
        "write_file": "Create a file or replace all its text.",
        "run_file": "Run a .py file and get what it printed (and the error, if any).",
        "run_python": "Run a few lines of Python and get the output.",
        "get_problems": "The last error: file, line, message.",
        "get_terminal": "The last lines of the terminal.",
        "run_command": "Run a command of the app by its title (like View: Toggle Terminal).",
        "terminal_run": "Type a command in the terminal (pip install x, python3 file.py, ls).",
        "get_ui_tree": "The buttons and tabs on screen now, with their ids (to tap one with tap_element).",
        "tap_element": "Tap a button or tab of the app by its id from get_ui_tree (like activity.explorer).",
    ]

    // runs a tool asked by the model; long answers are cut (the model remembers little)
    static func call(_ name: String, _ json: String) async -> String {
        guard let t = tools else { return "No folder is open." }
        let input = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        let level = AgentAccess.current
        ClaudeActivity.shared.setAgent(.localAI)
        let r = await t.call(name, input, access: level)
        onCall?(name, input, r)
        let text = r.text.count > 6000 ? String(r.text.prefix(6000)) + "\n… (cut)" : r.text
        return r.isError ? "Error: " + text : text
    }

    // A JSON schema of an Idle tool → the schema of Foundation Models
    static func schema(_ spec: AgentTools.Spec, description: String) -> GenerationSchema? {
        let props = spec.schema["properties"] as? [String: [String: Any]] ?? [:]
        let required = Set(spec.schema["required"] as? [String] ?? [])
        var list: [DynamicGenerationSchema.Property] = []
        for key in props.keys.sorted() {
            let p = props[key] ?? [:]
            let kind = p["type"] as? String ?? "string"
            let d = p["description"] as? String
            let s: DynamicGenerationSchema
            if let choices = p["enum"] as? [String] {
                s = DynamicGenerationSchema(name: spec.name + "_" + key, anyOf: choices)
            } else if kind == "integer" {
                s = DynamicGenerationSchema(type: Int.self)
            } else if kind == "boolean" {
                s = DynamicGenerationSchema(type: Bool.self)
            } else if kind == "array" {
                s = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: Int.self), minimumElements: nil, maximumElements: nil)
            } else {
                s = DynamicGenerationSchema(type: String.self)
            }
            list.append(DynamicGenerationSchema.Property(name: key, description: d, schema: s, isOptional: !required.contains(key)))
        }
        let root = DynamicGenerationSchema(name: spec.name, description: description, properties: list)
        return try? GenerationSchema(root: root, dependencies: [])
    }

    static func makeTools() -> [any Tool] {
        var out: [any Tool] = []
        let access = AgentAccess.current
        for spec in AgentTools.allSpecs {
            guard let d = chosen[spec.name], access.allows(spec.name), let s = schema(spec, description: d) else { continue }
            out.append(IdleTool(name: spec.name, description: d, parameters: s))
        }
        return out
    }
}

// One tool of Idle, as Foundation Models wants it (its arguments arrive as generated JSON)
struct IdleTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema

    func call(arguments: GeneratedContent) async throws -> String {
        await LocalAIRunner.call(name, arguments.jsonString)
    }
}

// MARK: - The conversation

@MainActor
final class LocalChatStore: ObservableObject {
    @Published var messages: [LocalMessage] = []
    @Published private(set) var busy = false
    @Published private(set) var availability = LocalAIAvailability.current

    weak var tools: AgentTools?
    private var session: LanguageModelSession?
    private var task: Task<Void, Never>?

    static let instructions = """
    You are the assistant built into Idle Pro, a code editor for iPad that looks like VS Code, where students write Python.
    Always answer in the language the user writes in. Be short, clear and friendly.
    Before answering about the user's code, look at it with the tools (get_open_file, read_file).
    To change code use edit_file with the exact old text, then run_file to check that it works.
    When there is an error, explain what it means and how to fix it, simply.
    Put code in markdown code blocks.
    """

    func refreshAvailability() { availability = LocalAIAvailability.current }

    func newChat() {
        stop()
        messages = []
        session = nil
    }

    func stop() {
        task?.cancel()
        task = nil
        busy = false
    }

    private func makeSession() -> LanguageModelSession {
        LocalAIRunner.tools = tools
        let text = LocalChatStore.instructions
        return LanguageModelSession(tools: LocalAIRunner.makeTools()) { text }
    }

    // a few words about what the user is looking at, with every question
    private func context() -> String {
        guard let t = tools, let ws = t.ws else { return "" }
        var parts: [String] = []
        if let n = ws.activeName {
            var s = "The user has \(n) open"
            if let ed = t.editor { s += " (cursor at line \(ed.cursor.line))" }
            parts.append(s)
            if let tv = t.editor?.textView, let r = tv.selectedTextRange, !r.isEmpty, let sel = tv.text(in: r) {
                parts.append("Selected text:\n" + String(sel.prefix(1500)))
            }
        }
        if let py = t.py, let e = py.errorMessage {
            parts.append("Last error: \(py.errorFile ?? "?"), line \(py.errorLine ?? 0): " + e)
        }
        return parts.isEmpty ? "" : "[Idle Pro: " + parts.joined(separator: ". ") + "]\n\n"
    }

    // Stop in the bar over the window stops the answer too
    private var stopObserver: NSObjectProtocol?
    private func watchStop() {
        guard stopObserver == nil else { return }
        stopObserver = NotificationCenter.default.addObserver(forName: .claudeStop, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func send(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        ClaudeActivity.shared.resume()
        ClaudeActivity.shared.setAgent(.localAI)
        watchStop()
        refreshAvailability()
        guard availability == .available else { return }
        messages.append(LocalMessage(role: .user, text: q))
        busy = true
        LocalAIRunner.tools = tools
        LocalAIRunner.onCall = { [weak self] name, input, r in
            guard let self = self else { return }
            var m = LocalMessage(role: .tool, text: AgentTools.title(name, input))
            m.failed = r.isError
            m.undo = r.undo
            self.messages.append(m)
        }
        let prompt = context() + q
        task = Task { [weak self] in
            await self?.answer(prompt, retry: true)
        }
    }

    private func answer(_ prompt: String, retry: Bool) async {
        if session == nil { session = makeSession() }
        guard let s = session else { return }
        do {
            let r = try await s.respond(to: prompt)
            messages.append(LocalMessage(role: .assistant, text: r.content))
        } catch let e as LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = e, retry {
                // its memory is full: a new conversation, with the same question
                session = nil
                messages.append(LocalMessage(role: .notice, text: "The conversation got too long for the local model: it starts again from here."))
                await answer(prompt, retry: false)
                return
            }
            var m = LocalMessage(role: .assistant, text: LocalChatStore.explain(e))
            m.failed = true
            messages.append(m)
        } catch {
            if Task.isCancelled { busy = false; return }
            var m = LocalMessage(role: .assistant, text: "Something went wrong: " + error.localizedDescription)
            m.failed = true
            messages.append(m)
        }
        busy = false
    }

    static func explain(_ e: LanguageModelSession.GenerationError) -> String {
        switch e {
        case .exceededContextWindowSize: return "The conversation is too long for the local model: start a new chat."
        case .guardrailViolation: return "The local model can't answer this question."
        case .unsupportedLanguageOrLocale: return "The local model doesn't speak this language yet: try in English or Italian."
        case .assetsUnavailable: return "The model isn't ready: Apple Intelligence may still be downloading."
        case .rateLimited: return "Too many questions in a short time: wait a moment."
        default: return "The local model couldn't answer: " + e.localizedDescription
        }
    }

    // "Insert" on a code block of an answer: the code goes where the cursor is
    func insertAtCursor(_ code: String) {
        guard let tv = tools?.editor?.textView, let r = tv.selectedTextRange else { return }
        tv.replace(r, withText: code)
    }

    func undo(_ m: LocalMessage) {
        guard let u = m.undo, let i = messages.firstIndex(where: { $0.id == m.id }) else { return }
        tools?.undo(u)
        messages[i].undone = true
    }
}

// MARK: - The panel

struct LocalAIPanel: View {
    @ObservedObject var store: LocalChatStore
    let onClose: () -> Void
    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            switch store.availability {
            case .available:
                messageList
                inputBox
            default:
                unavailable
            }
        }
        .background(VS.sideBar)
        .onAppear { store.refreshAvailability() }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("LOCAL AI").font(.system(size: 11)).foregroundStyle(VS.fg).tracking(0.4)
            Spacer()
            if store.availability == .available {
                ActionButton(icon: .newSession, help: "New Chat") { store.newChat() }
            }
            ActionButton(icon: .close, help: "Close", action: onClose)
        }
        .padding(.leading, 20).padding(.trailing, 8)
        .frame(height: VS.tabHeight)
    }

    // MARK: Not available here

    private var unavailable: some View {
        VStack(spacing: 14) {
            Spacer()
            Codicon(.sparkleFilled, size: 34, color: Color(hex: AIAgent.localAI.color))
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(VS.fg)
                .multilineTextAlignment(.center)
            Text(detail).font(.system(size: 12)).foregroundStyle(VS.descFg)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            switch store.availability {
            case .notSupported:
                Link("Supported devices", destination: URL(string: "https://support.apple.com/121115")!)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                    .agentControl("localAI.supportedDevices", "Supported devices (Apple support page)", role: "link") {
                        if let u = URL(string: "https://support.apple.com/121115") { UIApplication.shared.open(u) }
                    }
            case .turnedOff:
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                .agentControl("localAI.openSettings", "Open the iPad Settings (to turn on Apple Intelligence)") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            default:
                Button("Try Again") { store.refreshAvailability() }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                    .agentControl("localAI.tryAgain", "Try Again (local AI)") { store.refreshAvailability() }
            }
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch store.availability {
        case .notSupported: return "Your device is not supported"
        case .turnedOff: return "Apple Intelligence is off"
        case .downloading: return "The model is downloading"
        default: return "The local AI isn't available"
        }
    }

    private var detail: String {
        switch store.availability {
        case .notSupported: return "The local AI uses Apple Intelligence, which needs an iPad with M1 or A17 Pro or later. You can still use Claude, Gemini or ChatGPT."
        case .turnedOff: return "Turn on Apple Intelligence in Settings › Apple Intelligence & Siri, then come back here."
        case .downloading: return "Apple Intelligence is getting ready on this iPad: try again in a few minutes."
        case .unknown(let r): return r.isEmpty ? "Try again later." : r
        case .available: return ""
        }
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if store.messages.isEmpty { welcome }
                    ForEach(store.messages) { m in
                        row(m).id(m.id)
                    }
                    if store.busy {
                        HStack(spacing: 8) {
                            avatar
                            TypingDots()
                        }
                        .id("typing")
                    }
                    Color.clear.frame(height: 4).id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.messages) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onChange(of: store.busy) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
    }

    private var avatar: some View {
        Codicon(.sparkleFilled, size: 13, color: Color.white)
            .frame(width: 24, height: 24)
            .background(LinearGradient(colors: [Color(hex: 0x5E5CE6), Color(hex: 0xBF5AF2)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            avatar.scaleEffect(1.3).padding(.leading, 3)
            Text("Local AI").font(.system(size: 18, weight: .semibold)).foregroundStyle(VS.fg)
            Text("Apple's model, on this iPad: it works offline and nothing leaves the device. It can read your files, explain errors, change your code and run it.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                suggestion("Explain the code I have open")
                suggestion("Why do I get this error?")
                suggestion("Add comments to my code")
                suggestion("Write a function that sorts a list")
            }
            .padding(.top, 4)
        }
        .padding(.top, 16)
    }

    private func suggestion(_ s: String) -> some View {
        Button { store.send(s) } label: {
            Text(s).font(.system(size: 12)).foregroundStyle(VS.fg)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .agentControl("localAI.suggestion:" + s, "Ask the local AI: " + s, role: "item") { store.send(s) }
    }

    @ViewBuilder private func row(_ m: LocalMessage) -> some View {
        switch m.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(m.text)
                    .font(.system(size: 13)).foregroundStyle(Color.white)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(VS.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .assistant:
            HStack(alignment: .top, spacing: 8) {
                avatar
                ChatMarkdown(text: m.text) { code in store.insertAtCursor(code) }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(m.failed ? Color(hex: 0xF14C4C).opacity(0.12) : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Spacer(minLength: 20)
            }
        case .tool:
            HStack(spacing: 6) {
                Codicon(m.failed ? .close : .check, size: 12, color: m.failed ? Color(hex: 0xF14C4C) : Color(hex: 0x89D185))
                Text(m.text).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1)
                Spacer(minLength: 4)
                if m.undo != nil {
                    if m.undone {
                        Text("Undone").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    } else {
                        Button("Undo") { store.undo(m) }
                            .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(VS.accent)
                            .agentControl("localAI.undo:" + String(m.text.prefix(30)), "Undo this change of the local AI") { store.undo(m) }
                    }
                }
            }
            .padding(.leading, 32)
        case .notice:
            Text(m.text).font(.system(size: 11)).italic().foregroundStyle(VS.descFg)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: Input

    private var inputBox: some View {
        VStack(spacing: 6) {
        QuickPromptList(text: input) { p in
            input = ""
            store.send(p.prompt)
        }
        .padding(.horizontal, 10)
        HStack(alignment: .bottom, spacing: 8) {
            TextField("", text: $input, prompt: Text("Ask the local AI… (/ for quick prompts)").foregroundStyle(Color(hex: 0x989898)), axis: .vertical)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .lineLimit(1...6)
                .focused($focused)
                .onSubmit(submit)
                .agentField("localAI.input", "Message to the local AI (Apple Intelligence)", text: $input,
                            submit: { submit() }, focus: { focused = true })
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(focused ? VS.accent : VS.inputBorder, lineWidth: 1))
            Button {
                if store.busy { store.stop() } else { submit() }
            } label: {
                Image(systemName: store.busy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(Color.white)
                    .frame(width: 32, height: 32)
                    .background(store.busy || !input.trimmingCharacters(in: .whitespaces).isEmpty ? VS.accent : Color.white.opacity(0.12),
                                in: Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .agentControl(store.busy ? "localAI.stop" : "localAI.send", store.busy ? "Stop the local AI" : "Send to the local AI") {
                if store.busy { store.stop() } else { submit() }
            }
        }
        .padding(10)
        }
    }

    private func submit() {
        let q = input
        input = ""
        store.send(QuickPrompt.expand(q))
    }
}

// The three dots while the model thinks
struct TypingDots: View {
    @State private var on = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(VS.descFg).frame(width: 6, height: 6)
                    .opacity(on ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.5).repeatForever().delay(Double(i) * 0.15), value: on)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear { on = true }
    }
}

// MARK: - The button of the title bar, between Claude and the moon

struct LocalAITitleButton: View {
    let active: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            // always the two stars, in the purple of the local AI (AIAgent.localAI)
            Codicon(.sparkleFilled, size: 15, color: Color(hex: AIAgent.localAI.color))
                .frame(width: 22, height: 22)
                .background(hover || active ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Local AI (Apple Intelligence)")
        .accessibilityLabel("Local AI")
    }
}
