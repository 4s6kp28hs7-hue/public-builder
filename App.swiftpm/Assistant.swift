import Foundation
import SwiftUI

// MARK: - La conversazione

struct ChatItem: Identifiable {
    enum Role { case user, answer, tool, note }
    let id = UUID()
    let role: Role
    var text: String
    var unsourced: [String] = []            // numeri che il motore non ha dato
    var again: (() -> Void)?                // rifà vedere ciò che lo strumento ha aperto
}

/// Chi risponde adesso.
enum AIEngine: Equatable {
    case provider(ProviderEndpoint)
    case device
}

@MainActor
final class Assistant: ObservableObject {
    @Published private(set) var items: [ChatItem] = []
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var hasKey = false                      // il fornitore scelto è pronto
    @Published private(set) var provider: AIProvider
    @Published private(set) var ready: Set<AIProvider> = []         // fornitori già attivati
    @Published private(set) var models: [AIModel] = []
    @Published var draft = ""
    @Published var model: String {
        didSet {
            defaults.set(model, forKey: Self.modelKey(provider))
            // Il ragionamento di un modello non vale per un altro. Solo Anthropic sa rileggerlo
            if model != oldValue, provider.format != .messages, !history.isEmpty || !replayTalk.history.isEmpty { reset() }
        }
    }

    weak var window: WindowState?
    /// Nel formato del fornitore. Solo aggiunte: riscrivere il passato invalida il ragionamento già firmato.
    private var history: [[String: Any]] = []
    private var replayTalk: (session: Int, time: Double, history: [[String: Any]]) = (0, 0, [])    // le domande fatte senza spoiler
    private var sources: [String] = []
    private var task: Task<Void, Never>?
    private var generation = 0                      // una conversazione azzerata non riceve più nulla
    private var waiting: (pane: PaneKind, snapshot: String?)?       // chiesto prima di avere un fornitore
    private let defaults = UserDefaults.standard
    private static let maxSteps = 24

    init() {
        let p = UserDefaults.standard.string(forKey: "fornitoreIA").flatMap { AIProvider(rawValue: $0) } ?? .anthropic
        provider = p
        model = UserDefaults.standard.string(forKey: Self.modelKey(p)) ?? p.defaultModel
        refresh()
    }

    // MARK: Chi risponde

    /// "modelloIA" è il nome usato quando c'era solo Anthropic.
    private static func modelKey(_ p: AIProvider) -> String { p == .anthropic ? "modelloIA" : "modelloIA." + p.rawValue }

    /// Il fornitore scelto se è pronto, altrimenti il modello del dispositivo se c'è.
    var engine: AIEngine? {
        if hasKey, let e = endpoint(provider) { return .provider(e) }
        return DeviceEngineer.problem == nil ? .device : nil
    }

    var isConnected: Bool { engine != nil }

    /// Prima di parlare serve la vista di impostazione: nessuno risponde, o manca il modello.
    var needsSetup: Bool { engine == nil || (hasKey && model.isEmpty) }

    var engineName: String {
        switch engine {
        case .provider(let e): return e.provider == .custom ? e.host : e.provider.title
        case .device: return DeviceEngineer.name
        case nil: return "None"
        }
    }

    /// L'indirizzo scritto dall'utente, vuoto per i fornitori che ne hanno uno fisso.
    func address(_ p: AIProvider) -> String { defaults.string(forKey: "indirizzoIA." + p.rawValue) ?? "" }

    private func endpoint(_ p: AIProvider) -> ProviderEndpoint? { try? ProviderEndpoint(p, address: address(p)) }

    private func refresh() {
        ready = Set(AIProvider.allCases.filter { p in
            guard let e = endpoint(p) else { return false }
            return !p.needsKey || KeyStore.read(e.account) != nil
        })
        hasKey = ready.contains(provider)
    }

    /// Passa a un fornitore già attivato. La storia di uno non vale per l'altro: si ricomincia.
    func choose(_ p: AIProvider) {
        guard p != provider else { return }
        reset()
        models = []
        provider = p
        defaults.set(p.rawValue, forKey: "fornitoreIA")
        model = defaults.string(forKey: Self.modelKey(p)) ?? p.defaultModel
        refresh()
    }

    /// Verifica, salva e sceglie. Va chiamata solo da un pulsante accanto al testo che dice chi riceve i dati: è il consenso.
    /// Restituisce che cosa non va, nil se è andata bene.
    func connect(_ p: AIProvider, key text: String, address: String = "") async -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty || !p.needsKey else { return "Paste the key." }
        guard key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return "The key contains spaces or invalid characters: copy it again." }
        let list: [AIModel], e: ProviderEndpoint
        do {
            e = try ProviderEndpoint(p, address: address)
            list = try await AIClient.models(e, key: key.isEmpty ? nil : key)
        } catch {
            return error.localizedDescription
        }
        if let old = endpoint(p), old.account != e.account { KeyStore.delete(old.account) }
        if key.isEmpty { KeyStore.delete(e.account) } else if !KeyStore.write(key, e.account) { return "The Keychain did not accept the key." }
        if p == provider { reset() }                // chiave o indirizzo nuovi: anche chi riceve può essere cambiato
        if p.hasOwnAddress { defaults.set(e.base, forKey: "indirizzoIA." + p.rawValue) }
        choose(p)
        refresh()
        models = list
        fixModel()
        return nil
    }

    func disconnect(_ p: AIProvider) {
        if p == provider { reset() }
        if let e = endpoint(p) { KeyStore.delete(e.account) }
        defaults.removeObject(forKey: "indirizzoIA." + p.rawValue)
        if p == provider { models = [] }
        refresh()
    }

    /// Una richiesta vera e piccola: il modello risponde e usa gli strumenti?
    func test() async -> (ok: Bool, text: String) {
        guard hasKey, let e = endpoint(provider) else { return (false, "Set up a provider first.") }
        guard !model.isEmpty else { return (false, "Choose a model.") }
        let tool = ToolDefinition(name: "prova_collegamento", description: "Confirms that tools work.",
                                  parameters: ["type": "object", "properties": ["numero": ["type": "integer", "description": "The number received"]],
                                               "required": ["numero"], "additionalProperties": false])
        do {
            let t = try await AIClient.stream(e, key: KeyStore.read(e.account), model: model, system: "You are a connection test.", tools: [tool],
                                              history: [e.user("Call the prova_collegamento tool with numero 7. Write nothing else.")], timeout: 90) { _ in }
            let used = t.calls.contains { $0.name == tool.name && ($0.input?["numero"] as? NSNumber)?.intValue == 7 }
            return used ? (true, "It works: \(model) replies and uses tools.")
                : (false, "\(model) replies but did not use the test tool: the engineer might not read the data. Better to pick another model.")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // Usate dalla vista attuale
    func saveKey(_ text: String) async -> String? { await connect(provider, key: text, address: address(provider)) }
    func removeKey() { disconnect(provider) }

    func loadModels() async {
        refresh()                                   // un'altra finestra può aver cambiato le chiavi
        let p = provider
        guard hasKey, models.isEmpty, let e = endpoint(p),
              let list = try? await AIClient.models(e, key: KeyStore.read(e.account)), p == provider else { return }
        models = list
        fixModel()
    }

    /// Si tiene la scelta se esiste ancora. Senza un predefinito sceglie l'utente, a meno che ce ne sia uno solo.
    private func fixModel() {
        guard !models.isEmpty, !models.contains(where: { $0.id == model }) else { return }
        let fallback = provider == .anthropic || models.count == 1 ? models[0].id : ""
        model = models.first { $0.id == provider.defaultModel }?.id ?? fallback
    }

    // MARK: Domande

    func reset() {
        stop()
        generation += 1
        busy = false
        status = ""
        items = []
        history = []
        replayTalk.history = []
        sources = []
    }

    func stop() {
        task?.cancel()
    }

    func ask(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.showAssistant = true
        guard !question.isEmpty else { return }
        guard let engine = usable() else {
            draft = question                        // si manda quando c'è chi risponde o la risposta è finita
            return
        }
        // Con il blocco spoiler si risponde solo con ciò che è successo fino all'istante del replay
        var brief: ToolOutcome?
        if let replay = window?.replay, replay.hidesResults {
            guard replay.active else {
                draft = question
                return note("The replay is loading: ask again in a moment.")
            }
            brief = ToolOutcome(text: replay.brief)
        }
        draft = ""
        start(question) { me in
            if let brief {
                switch engine {
                case .provider(let e): await self.run(question, e, brief: brief, isolated: true, me)
                case .device: await self.runDevice(question, brief, me)
                }
                return
            }
            switch engine {
            case .provider(let e): await self.run(question, e, brief: nil, me)
            case .device:
                // Senza strumenti: i dati sono quelli del pannello su cui si lavora
                let w = self.window
                let kind = w?.book.sheet.root.panes.first { $0.id == w?.target }?.kind ?? .confronto
                guard !Self.replayPanes.contains(kind) else {
                    self.note("Here the on-device model explains one panel at a time: use the panel's Engineer button.")
                    return
                }
                await self.runDevice(question, await self.data(kind, nil), me)
            }
        }
    }

    /// Mostrano una gara a metà: i dati li dà chi conosce l'orologio, altrimenti si rivelerebbe il finale.
    private static let replayPanes: [PaneKind] = [.classifica, .auto, .cerchio, .cronaca, .telemetria]

    /// Il pulsante Ingegnere di un pannello. `snapshot`: i dati a quell'istante, per i pannelli del replay (PaneBrief.replay).
    func explain(pane kind: PaneKind, snapshot: String? = nil) {
        window?.showAssistant = true
        guard !busy else { return }
        // Un pannello scoperto a mano mostra la sessione finita: spiegarlo qui svelerebbe il seguito
        guard snapshot != nil || window?.replay.hidesResults != true else {
            waiting = nil
            return note("The spoiler block is on and this panel comes from the finished session. Turn the block off in the replay bar to have it explained.")
        }
        guard let engine = usable() else {
            waiting = (kind, snapshot)
            return
        }
        waiting = nil
        let question = "Explain the “\(kind.title)” panel: what it shows, the most important thing in it and what to look at next."
        start("Explain: \(kind.title)") { me in
            let d = await self.data(kind, snapshot)
            guard me == self.generation else { return }
            switch engine {
            case .provider(let e): await self.run(question, e, brief: d, isolated: snapshot != nil, me)
            case .device: await self.runDevice(question, d, me)
            }
        }
    }

    /// Dopo aver attivato un fornitore: manda ciò che era stato chiesto prima.
    func resume() {
        guard !busy, engine != nil else { return }
        if let w = waiting { explain(pane: w.pane, snapshot: w.snapshot) } else if !draft.isEmpty { ask(draft) }
    }

    private func usable() -> AIEngine? {
        guard !busy, let e = engine else { return nil }
        guard case .provider = e, model.isEmpty else { return e }
        let t = "Choose a \(provider.title) model first."
        if items.last?.text != t { note(t) }
        return nil
    }

    private func start(_ shown: String, _ work: @escaping @MainActor (Int) async -> Void) {
        items.append(ChatItem(role: .user, text: shown))
        busy = true
        status = "Preparing the data…"
        let me = generation
        task = Task {
            await work(me)
            guard me == generation else { return }
            busy = false
            status = ""
        }
    }

    private func data(_ kind: PaneKind, _ snapshot: String?) async -> ToolOutcome {
        if let snapshot { return ToolOutcome(text: snapshot) }
        guard let window else { return .fail("Window closed.") }
        if Self.replayPanes.contains(kind) { return .fail("Start the replay: this panel is explained with the data at the moment you are watching.") }
        return await AssistantTools(window: window).brief(kind)
    }

    // MARK: Sul dispositivo

    private func runDevice(_ question: String, _ d: ToolOutcome, _ me: Int) async {
        guard me == generation else { return }
        guard !d.failed else { return note(d.text) }
        status = "Thinking…"
        var answer: Int?
        do {
            try await DeviceEngineer.answer(question, data: d.text) { text in
                guard me == generation else { return }
                if let answer { items[answer].text = text } else {
                    items.append(ChatItem(role: .answer, text: text))
                    answer = items.count - 1
                }
            }
            guard me == generation else { return }
            if let answer { items[answer].unsourced = NumberCheck.unsourced(items[answer].text, sources: [question, d.text]) }
        } catch {
            guard me == generation else { return }
            explainFailure(error, question: nil)
        }
    }

    // MARK: Con un fornitore

    /// `brief`: dati già pronti. `isolated`: replay in corso. Niente strumenti, e una conversazione
    /// separata da quella che conosce la sessione intera, per non svelare il seguito.
    private func run(_ question: String, _ e: ProviderEndpoint, brief: ToolOutcome?, isolated: Bool = false, _ me: Int) async {
        guard let window, me == generation else { return }
        if let brief, brief.failed { return note(brief.text) }
        let whole = history, key = KeyStore.read(e.account)
        let replay = window.replay
        if isolated {
            // Un'altra sessione, o si è tornati indietro: quelle risposte sarebbero il futuro
            if replayTalk.session != replay.sessionKey || replayTalk.time > replay.now { replayTalk.history = [] }
            (replayTalk.session, replayTalk.time) = (replay.sessionKey, replay.now)
        }
        let before = isolated ? replayTalk.history : whole
        history = before
        let tools = AssistantTools(window: window)
        let state = isolated ? "Replay in progress, and the user does not want spoilers: only what has happened up to this moment is known. Never mention or hint at what happens later, even if you recognise the session. You have no tools here: if the data below is not enough, say so." : tools.state()
        var text = "<app_state>\n\(state)\n</app_state>\n\n"
        if let brief { text += "<panel_data>\n\(PaneBrief.fit(brief.text, characters: 24_000))\n</panel_data>\n\n" }
        sources += [question, state, brief?.text ?? ""]
        history.append(e.user(text + question))
        defer {
            if isolated, me == generation {
                replayTalk.history = history
                history = whole
            }
        }
        status = "Thinking…"
        var worked = false                          // ha usato almeno uno strumento: può finire anche senza parole
        do {
            for _ in 0..<Self.maxSteps {
                var answer: Int?
                let turn = try await AIClient.stream(e, key: key, model: model, system: AssistantTools.instructions,
                                                     tools: isolated ? [] : AssistantTools.specs.map { $0.definition }, history: history) { event in
                    guard me == generation else { return }
                    switch event {
                    case .text(let t):
                        if let answer { items[answer].text += t } else {
                            items.append(ChatItem(role: .answer, text: t))
                            answer = items.count - 1
                        }
                    case .tool: status = "Preparing the data…"
                    }
                }
                guard me == generation else { return }
                if let answer { items[answer].unsourced = NumberCheck.unsourced(items[answer].text, sources: sources + [AssistantTools.instructions]) }
                switch turn.stop {
                case .tools:
                    worked = true
                    history += turn.history
                    var results: [ToolReply] = []
                    for c in turn.calls {
                        results.append(await result(of: c, tools))
                        guard me == generation else { return }
                    }
                    history += e.replies(results)
                    try Task.checkCancellation()
                    status = "Thinking…"
                case .refusal:
                    note("The model declined to answer. Try rephrasing.")
                    history = before
                    return
                case .length:
                    note("Answer too long, cut off. Ask something more specific.")
                    history = before
                    return
                case .done:
                    if answer == nil, !worked {
                        note("The model wrote nothing. Try again or choose another one.")
                        history = before
                    } else {
                        history += turn.history
                    }
                    return
                }
            }
            note("Stopped after \(Self.maxSteps) steps. Type “continue” to carry on.")
        } catch {
            guard me == generation else { return }
            history = before                        // una domanda a metà non resta nella conversazione
            explainFailure(error, question: brief == nil ? question : nil)
        }
    }

    private func explainFailure(_ error: Error, question: String?) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return note("Stopped.") }
        note(error.localizedDescription)
        if let question, draft.isEmpty { draft = question }
    }

    private func result(of c: ClaudeCall, _ tools: AssistantTools) async -> ToolReply {
        func fail(_ t: String) -> ToolReply { ToolReply(id: c.id, text: t, failed: true) }
        guard !Task.isCancelled else { return fail("Stopped by the user.") }
        guard let spec = AssistantTools.specs.first(where: { $0.name == c.name }) else { return fail("Unknown tool.") }
        guard let input = c.input else {
            let bad = (try? JSONSerialization.data(withJSONObject: ["INVALID_JSON": c.raw])).flatMap { String(data: $0, encoding: .utf8) }
            return fail(bad ?? "Invalid JSON.")
        }
        if let p = ToolInput.problem(input, schema: spec.schema) { return fail(p) }
        status = spec.doing + "…"
        let me = generation
        let r = await tools.run(c.name, input)
        guard me == generation else { return fail("Stopped by the user.") }
        if r.failed { return fail(r.text) }
        items.append(ChatItem(role: .tool, text: r.label, again: r.again))
        sources.append(r.text)
        return ToolReply(id: c.id, text: r.text)
    }

    private func note(_ t: String) { items.append(ChatItem(role: .note, text: t)) }

    #if targetEnvironment(simulator)
    /// Una conversazione finta per vedere l'aspetto nelle schermate di prova.
    func rehearse(_ list: [ChatItem]) {
        hasKey = true
        items = list
    }
    #endif
}
