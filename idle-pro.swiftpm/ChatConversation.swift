import SwiftUI
import UIKit
import Combine
import FoundationModels

// MARK: - The chats with the AIs (23 Dec, asked by Tommaso)
// Many chats, like the chatbots of today: each one has its own AI (Claude, Gemini, ChatGPT with an API key, or the
// local AI of Apple) and its own model, and they can answer at the same time. They stay on the iPad
// (Application Support/Chats: index.json, and one file for each chat) and are there when the app opens again.
//   ChatLibrary       the list of the chats, the keys and the models of the providers (one for the whole app)
//   ChatConversation  one chat: its messages, the answer that streams, its tools
//   ChatStore         what a window shows of them (Chat.swift, with the panel)

struct ChatMeta: Codable {
    let id: UUID
    var title: String
    var agent: AIAgent
    var model: String
    var date: Date
}

// a chat on disk: the messages as they are shown, and the history as its provider wants it (JSON)
private struct ChatFile: Codable {
    var messages: [ChatMessage]
    var history: Data?
}

@MainActor
final class ChatLibrary: ObservableObject {
    static let shared = ChatLibrary()

    // the chats with at least a question, the newest first
    @Published private(set) var chats: [ChatConversation] = []
    // the AIs with a key saved
    @Published private(set) var keyed: Set<AIAgent> = []
    @Published private(set) var local = LocalAIAvailability.current
    @Published private(set) var loadingModels: Set<AIAgent> = []
    @Published private(set) var modelsError: [AIAgent: String] = [:]
    @Published private var lists: [AIAgent: [ChatModel]] = [:]

    static let agents: [AIAgent] = [.claude, .gemini, .chatGPT, .localAI]

    private static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Chats", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private static let queue = DispatchQueue(label: "idle.chats", qos: .utility)
    private static var indexURL: URL { folder.appendingPathComponent("index.json") }
    static func fileURL(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    init() {
        for a in AIHub.choices where Keychain.read(a.keyAccount) != nil { keyed.insert(a) }
        if let d = try? Data(contentsOf: ChatLibrary.indexURL), let list = try? JSONDecoder().decode([ChatMeta].self, from: d) {
            chats = list.sorted { $0.date > $1.date }.map { ChatConversation($0) }
        }
    }

    // MARK: The providers

    func isReady(_ a: AIAgent) -> Bool { a == .localAI ? local == .available || !localModels.isEmpty : keyed.contains(a) }

    // the models of Hugging Face that are on this iPad (LocalModels.swift)
    @Published private(set) var localModels: [LocalModel] = LocalModel.all.filter(\.isHere)

    var anyReady: AIAgent? {
        if let a = AIHub.shared.apiAgent, isReady(a) { return a }
        return ChatLibrary.agents.first { isReady($0) }
    }

    // the AI of a new chat: the last one used, if it is set up
    var defaultAgent: AIAgent { anyReady ?? AIHub.shared.apiAgent ?? .claude }

    func refreshLocal() {
        let now = LocalAIAvailability.current
        if now != local { local = now }
        let here = LocalModel.all.filter(\.isHere)
        if here != localModels {
            localModels = here
            // the empty chats and the ones whose model is gone take one that is here
            let list = models(.localAI)
            for c in chats where c.agent == .localAI && !list.contains(where: { $0.id == c.model }) { c.model = defaultModel(.localAI) }
        }
    }

    // a few words about an AI in the lists
    func state(_ a: AIAgent) -> String {
        if a == .localAI { return isReady(a) ? modelName(defaultModel(a), a) : "Choose a model" }
        return isReady(a) ? modelName(defaultModel(a), a) : "Set up"
    }

    func setKey(_ k: String, for a: AIAgent) {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { Keychain.delete(a.keyAccount) } else { Keychain.write(t, a.keyAccount) }
        if t.isEmpty { keyed.remove(a) } else { keyed.insert(a) }
        modelsError[a] = nil
        if !t.isEmpty { refreshModels(a) }
    }

    func forgetKey(_ a: AIAgent) { keyed.remove(a) }

    // MARK: The models

    func models(_ a: AIAgent) -> [ChatModel] {
        guard a == .localAI else { return lists[a] ?? ChatModel.saved(a) }
        return (local == .available ? ChatModel.defaults(a) : [])
            + localModels.map { ChatModel(id: $0.id, name: $0.name, detail: "On this iPad: offline and private") }
    }

    func modelName(_ id: String, _ a: AIAgent) -> String { models(a).first { $0.id == id }?.name ?? id }

    // the model of the new chats with this AI: the last one chosen
    func defaultModel(_ a: AIAgent) -> String {
        let d = UserDefaults.standard
        let m = d.string(forKey: "chat.model." + a.rawValue) ?? (a == .claude ? d.string(forKey: "chat.model") : nil)
        let list = models(a)
        if let m = m, list.contains(where: { $0.id == m }) { return m }
        return list.first?.id ?? ""
    }

    func setDefaultModel(_ m: String, _ a: AIAgent) {
        UserDefaults.standard.set(m, forKey: "chat.model." + a.rawValue)
        objectWillChange.send()
    }

    // the models the key can use (also a check of the key)
    func refreshModels(_ a: AIAgent) {
        guard a.hasAPIChat, let key = Keychain.read(a.keyAccount), !loadingModels.contains(a) else { return }
        loadingModels.insert(a)
        modelsError[a] = nil
        Task {
            do {
                let list = try await ChatModel.fetch(a, key: key)
                if !list.isEmpty {
                    let wanted = UserDefaults.standard.string(forKey: "chat.model." + a.rawValue)
                    ChatModel.save(list, for: a)
                    lists[a] = list
                    if !list.contains(where: { $0.id == wanted }) {
                        // the model it had isn't there: the first of the usual ones, else the newest that isn't one of
                        // the expensive "pro" models (nor a dated copy of another)
                        let pick = list.first { m in ChatModel.defaults(a).contains { $0.id == m.id } }
                            ?? list.first { m in
                                let id = m.id.lowercased()
                                return !id.contains("-pro") && id.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2}", options: .regularExpression) == nil
                            } ?? list[0]
                        setDefaultModel(pick.id, a)
                    }
                    // the empty chats and the ones whose model is gone take the default
                    for c in chats where c.agent == a && !list.contains(where: { $0.id == c.model }) { c.model = defaultModel(a) }
                }
            } catch {
                modelsError[a] = error.localizedDescription
            }
            loadingModels.remove(a)
        }
    }

    // MARK: The list

    // a chat enters the list with its first question, and goes to the top at every new one
    func touch(_ c: ChatConversation) {
        c.date = Date()
        chats.removeAll { $0.id == c.id }
        chats.insert(c, at: 0)
        saveIndex()
    }

    func delete(_ c: ChatConversation) {
        c.stop()
        c.deleted = true
        chats.removeAll { $0.id == c.id }
        saveIndex()
        let u = ChatLibrary.fileURL(c.id)
        ChatLibrary.queue.async { try? FileManager.default.removeItem(at: u) }
    }

    func rename(_ c: ChatConversation, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        c.title = String(t.prefix(80))
        saveIndex()
    }

    func saveIndex() {
        let list = chats.map(\.meta)
        let u = ChatLibrary.indexURL
        ChatLibrary.queue.async {
            if let d = try? JSONEncoder().encode(list) { try? d.write(to: u, options: .atomic) }
        }
    }

    // the last write first, if there is one waiting
    static func read(_ id: UUID) -> ([ChatMessage], Data?)? {
        queue.sync {
            guard let d = try? Data(contentsOf: fileURL(id)), let f = try? JSONDecoder().decode(ChatFile.self, from: d) else { return nil }
            return (f.messages, f.history)
        }
    }

    static func write(_ id: UUID, _ messages: [ChatMessage], _ history: Any?) {
        let data = history.flatMap { h in JSONSerialization.isValidJSONObject(h) ? try? JSONSerialization.data(withJSONObject: h) : nil }
        let u = fileURL(id)
        queue.async {
            if let d = try? JSONEncoder().encode(ChatFile(messages: messages, history: data)) { try? d.write(to: u, options: .atomic) }
        }
    }

    // MARK: Working

    // some chat is writing: the bar with Stop, the line of the AI at work
    private var working = 0
    func began() {
        working += 1
        if working == 1 { ClaudeActivity.shared.setThinking(true) }
    }

    func ended() {
        working = max(0, working - 1)
        if working == 0 { ClaudeActivity.shared.setThinking(false) }
    }
}

// MARK: - One chat

@MainActor
final class ChatConversation: ObservableObject, Identifiable {
    nonisolated let id: UUID
    @Published var title: String
    @Published private(set) var agent: AIAgent
    @Published var model: String
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var busy = false
    @Published var draft = ""                       // what is being written in its box
    var date: Date
    var deleted = false

    private var loaded: Bool                        // false: its messages are still only on disk
    private var backend: ChatBackend
    private var task: Task<Void, Never>?
    // the local AI: its session (with the mode it was made for: its tools depend on it)
    private var session: LanguageModelSession?
    private var sessionMode: ChatMode?
    private var goal: (file: String, selection: String?)?      // the open file of the last question: its answer can change it

    // a new chat
    init(agent: AIAgent, model: String) {
        id = UUID()
        title = "New Chat"
        self.agent = agent
        self.model = model
        date = Date()
        loaded = true
        backend = ChatConversation.backend(for: agent)
    }

    // a chat of the list
    init(_ m: ChatMeta) {
        id = m.id
        title = m.title
        agent = m.agent
        model = m.model
        date = m.date
        loaded = false
        backend = ChatConversation.backend(for: m.agent)
    }

    var meta: ChatMeta { ChatMeta(id: id, title: title, agent: agent, model: model, date: date) }

    // no question yet: it isn't in the list, and its AI can still be changed
    var isNew: Bool { loaded && messages.isEmpty }

    static func backend(for a: AIAgent) -> ChatBackend {
        switch a {
        case .chatGPT: return OpenAIBackend()
        case .gemini: return GeminiBackend()
        default: return AnthropicBackend()
        }
    }

    func setAgent(_ a: AIAgent, model m: String) {
        guard isNew else { return }
        if a != agent {
            agent = a
            backend = ChatConversation.backend(for: a)
            session = nil
        }
        model = m
    }

    // the messages come from the disk the first time the chat is shown
    func load() {
        guard !loaded else { return }
        loaded = true
        guard let (m, h) = ChatLibrary.read(id) else { return }
        messages = m
        if let h = h, let o = try? JSONSerialization.jsonObject(with: h) { backend.restore(o) }
    }

    private func save() {
        guard loaded, !deleted, !messages.isEmpty else { return }
        var list = messages
        for i in list.indices {
            for j in list[i].blocks.indices where list[i].blocks[j].tool != nil {
                // Undo is only for now: later the file may have changed in other ways
                if list[i].blocks[j].tool?.undone != true { list[i].blocks[j].tool?.undo = nil }
                if list[i].blocks[j].tool?.status == .running { list[i].blocks[j].tool?.status = .failed }
            }
        }
        ChatLibrary.write(id, list, agent == .localAI ? nil : backend.saved())
    }

    // what was said, for an AI that doesn't have it any more (the local AI after a restart, an expired conversation)
    private func transcript(_ limit: Int, skipLast: Int = 1) -> String {
        let old = messages.dropLast(skipLast)
        let text = old.map { m in
            (m.role == .user ? "User: " : "Assistant: ") + m.blocks.compactMap(\.text).joined(separator: "\n")
        }.joined(separator: "\n\n")
        return text.count > limit ? "…" + text.suffix(limit) : text
    }

    // MARK: Stop

    func stop() {
        guard busy else { return }
        task?.cancel()
        task = nil
        finish()
        for i in messages.indices {
            for j in messages[i].blocks.indices where messages[i].blocks[j].tool?.status == .running {
                messages[i].blocks[j].tool?.status = .failed
            }
        }
    }

    private func finish() {
        guard busy else { return }
        busy = false
        task = nil
        ChatLibrary.shared.ended()
        save()
    }

    // Stop in the bar over the window stops the answer too
    private var stopObserver: NSObjectProtocol?
    private func watchStop() {
        guard stopObserver == nil else { return }
        stopObserver = NotificationCenter.default.addObserver(forName: .claudeStop, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    // MARK: Sending

    func send(_ raw: String, in host: ChatStore, readPictures: Bool = false) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        load()
        var key = ""
        if agent != .localAI {
            guard let k = Keychain.read(agent.keyAccount) else { ChatLibrary.shared.forgetKey(agent); return }
            key = k
        } else {
            ChatLibrary.shared.refreshLocal()
            guard ChatLibrary.shared.isReady(.localAI) else { return }
        }
        // a new question: the AI may work again after a Stop
        ClaudeActivity.shared.resume()
        ClaudeActivity.shared.setAgent(agent)
        watchStop()
        // Apple's model opens the files with its tools; the ones of Hugging Face get the text, as much as they can remember
        let small = localModel
        let (question, context, sources) = agent == .localAI && small == nil ? host.localQuestion(text) : host.question(text, most: small == nil ? 60_000 : 6000)
        goal = host.target
        if messages.isEmpty, title == "New Chat" {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            title = line.count > 48 ? String(line.prefix(48)).trimmingCharacters(in: .whitespaces) + "…" : line
        }
        messages.append(ChatMessage(role: .user, blocks: [ChatBlock(text: text)], context: context))
        AIHub.shared.apiAgent = agent
        ChatLibrary.shared.touch(self)
        save()
        busy = true
        ChatLibrary.shared.began()
        Perf.phase = "\(agent.name) is answering"
        let mine = agent
        let canRun = host.mode == .agent && small == nil
        let eyes = seesPictures
        task = Task { [weak self] in
            // the files are read here: iCloud may have to download them
            let files = await ChatFiles.load(sources, for: mine, canRun: canRun, eyes: eyes, readPictures: readPictures)
            if Task.isCancelled { return }
            let asked = question + files.text
            if let m = small {
                await self?.smallAnswer(m, asked, files.parts)
            } else if mine == .localAI {
                await self?.localLoop(asked, host)
            } else {
                await self?.loop(key: key, question: asked, files: files.parts, host)
            }
            if !Task.isCancelled { self?.finish() }
        }
    }

    // before asking again: the question that got only an error leaves the chat (if something was already done it stays)
    func dropFailed() {
        guard !busy, messages.count >= 2, let last = messages.last, last.role == .assistant, last.error != nil, last.blocks.isEmpty,
              messages[messages.count - 2].role == .user else { return }
        messages.removeLast(2)
    }

    // the most tool rounds of one answer (computer use needs more than editing code)
    static let maxSteps = 40

    // stream an answer, run its tools, send back the results…
    private func loop(key: String, question: String, files: [ChatFilePart], _ host: ChatStore) async {
        backend.beginTurn(question, files)
        messages.append(ChatMessage(role: .assistant, agent: agent, file: goal?.file, selection: goal?.selection))
        let access = host.mode == .agent ? AgentAccess.current : .read
        // the tools of Idle Pro, then the ones of the MCP servers (MCPServers.swift): in Ask too, each one with its question
        await MCPStore.shared.prepare()
        if Task.isCancelled { return }
        let own = AgentTools.allSpecs.filter { access.allows($0.name) }
        let specs = own + MCPStore.shared.specs(room: max(0, 128 - own.count))
        let sink = ChatSink(
            text: { [weak self] t in self?.appendText(t) },
            toolStarted: { [weak self] id, name in
                self?.addTool(ChatToolCall(id: id, name: name, title: AgentTools.title(name, [:])))
            },
            toolInput: { [weak self] id, name, input in
                self?.updateTool(id) { $0.title = AgentTools.title(name, input) }
            })
        let b = backend
        var again = false
        for _ in 0..<ChatConversation.maxSteps {
            if Task.isCancelled { return }
            do {
                let calls = try await b.step(key: key, model: model, system: host.systemPrompt(agent), tools: specs, sink: sink)
                if calls.isEmpty { return }
                var results: [(ChatCall, AgentResult)] = []
                for c in calls {
                    if Task.isCancelled { return }
                    results.append((c, await runTool(c, access, host.tools)))
                }
                b.addResults(results)
            } catch is CancellationError {
                return
            } catch let e as ChatError where e.conversationLost && !again {
                // the provider doesn't have this conversation any more (OpenAI keeps it 30 days): it starts
                // again with what was said
                again = true
                b.reset()
                b.beginTurn("<earlier_in_this_chat>\n\(transcript(40_000, skipLast: 2))\n</earlier_in_this_chat>\n\n" + question, files)
            } catch {
                if !Task.isCancelled { setError(error.localizedDescription) }
                // the question goes out of the history, so it can be asked again
                b.rollback()
                return
            }
        }
        // the limit of steps: the AI stops, and the user can say to go on
        appendText("\n\n_Stopped after \(ChatConversation.maxSteps) steps: write “continue” to go on._")
    }

    // MARK: The local models of Hugging Face (they only answer, for now)

    var localModel: LocalModel? { agent == .localAI ? LocalModel.find(model) : nil }

    // the ones with a key all look at pictures; Apple's model and some of Hugging Face don't
    var seesPictures: Bool { agent != .localAI || (localModel.map { LocalModels.shared.sees($0) } ?? false) }

    // the last pictures sent to a local model, with their question: it can be asked about them again (not after a restart)
    private var looked: (message: UUID, images: [Data])?

    private func smallAnswer(_ m: LocalModel, _ question: String, _ parts: [ChatFilePart]) async {
        let images = parts.filter { $0.kind == .image }.compactMap { Data(base64Encoded: $0.data) }
        if !images.isEmpty, let q = messages.last { looked = (q.id, images) }
        let old = images.isEmpty && seesPictures ? looked : nil
        messages.append(ChatMessage(role: .assistant, agent: .localAI, file: goal?.file, selection: goal?.selection))
        // what was said before, from the end, as much as fits in its memory
        var turns = [LocalModel.Turn(user: true, text: question, images: images)]
        var room = max(0, (images.isEmpty && old == nil ? 7000 : 4000) - question.count)
        for x in messages.dropLast(2).reversed() {
            let t = x.blocks.compactMap(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            guard t.count <= room else { break }
            room -= t.count
            turns.insert(LocalModel.Turn(user: x.role == .user, text: t, images: old?.message == x.id ? old?.images ?? [] : []), at: 0)
        }
        // it has to start with a question
        while let f = turns.first, !f.user { turns.removeFirst() }
        let e = await LocalModels.shared.reply(m, turns) { [weak self] s in self?.appendText(s) }
        if let e = e, !Task.isCancelled { setError(e) }
    }

    // MARK: The local AI (Foundation Models runs the tools by itself, during the answer)

    private func localLoop(_ question: String, _ host: ChatStore) async {
        messages.append(ChatMessage(role: .assistant, agent: .localAI, file: goal?.file, selection: goal?.selection))
        if sessionMode != host.mode { session = nil }
        await localAnswer(question, host, retry: true)
    }

    private func localAnswer(_ question: String, _ host: ChatStore, retry: Bool) async {
        var prompt = question
        if session == nil {
            sessionMode = host.mode
            let access = host.mode == .agent ? AgentAccess.current : .read
            let tools = host.tools
            session = LocalAIRunner.makeSession(access) { [weak self] name, json in
                await self?.localTool(name, json, access, tools) ?? "The chat was closed."
            }
            // its memory is short: only the end of what was said before
            let before = retry ? transcript(1500, skipLast: 2) : ""
            if !before.isEmpty { prompt = "[Earlier in this chat:\n\(before)]\n\n" + prompt }
        }
        guard let s = session else { return }
        do {
            let r = try await s.respond(to: prompt)
            if !Task.isCancelled { appendText(r.content) }
        } catch let e as LanguageModelSession.GenerationError {
            if Task.isCancelled { return }
            if case .exceededContextWindowSize = e, retry {
                session = nil
                appendText("_The chat got too long for the local model: it goes on without the first part._\n\n")
                await localAnswer(question, host, retry: false)
                return
            }
            setError(LocalAIRunner.explain(e))
        } catch {
            if !Task.isCancelled { setError("Something went wrong: " + error.localizedDescription) }
        }
    }

    private func localTool(_ name: String, _ json: String, _ access: AgentAccess, _ tools: AgentTools) async -> String {
        guard busy else { return "Stopped by the user." }
        let input = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        let c = ChatCall(id: UUID().uuidString, name: name, input: input)
        addTool(ChatToolCall(id: c.id, name: name, title: AgentTools.title(name, input)))
        let r = await runTool(c, access, tools)
        // long answers are cut: the model remembers little
        let text = r.text.count > 6000 ? String(r.text.prefix(6000)) + "\n… (cut)" : r.text
        return r.isError ? "Error: " + text : text
    }

    // MARK: The messages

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

    // something done with an answer after it was written (its code applied, the program run)
    func note(_ message: UUID, _ c: ChatToolCall) {
        guard let i = messages.firstIndex(where: { $0.id == message }) else { return }
        messages[i].blocks.append(ChatBlock(tool: c))
        save()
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

    private func runTool(_ c: ChatCall, _ access: AgentAccess, _ tools: AgentTools) async -> AgentResult {
        ClaudeActivity.shared.setAgent(agent)
        let r = c.name.hasPrefix("mcp__") ? await MCPStore.shared.run(c.name, c.input, agent: agent) : await tools.call(c.name, c.input, access: access)
        updateTool(c.id) {
            $0.status = r.isError ? .failed : .done
            $0.detail = r.detail.isEmpty && r.isError ? r.text : r.detail
            $0.undo = tools.noted(r.undo)
        }
        return r
    }

    // false: those lines changed again later, nothing was done
    func undo(_ call: ChatToolCall, _ tools: AgentTools) -> Bool {
        guard let u = call.undo, tools.undo(u) else { return false }
        updateTool(call.id) { $0.undo = u; $0.undone = true }
        save()
        return true
    }
}
