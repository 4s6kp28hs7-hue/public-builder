import Foundation
import Security
import SwiftUI

// MARK: - La chiave dell'utente, solo nel Portachiavi

enum KeyStore {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                              kSecAttrService as String: "telemetria.ia",
                                              kSecAttrAccount as String: "anthropic"]

    static func read() -> String? {
        var q = base
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String) -> Bool {
        delete()
        var q = base
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() { SecItemDelete(base as CFDictionary) }
}

// MARK: - Messages API

struct ClaudeError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }

    static func from(_ status: Int, _ body: Data) -> ClaudeError {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let text = (o?["error"] as? [String: Any])?["message"] as? String ?? ""
        switch status {
        case 401: return .init(status: status, message: "La chiave non è valida o è stata revocata.")
        case 403: return .init(status: status, message: "La chiave non ha accesso a questo modello.")
        case 429: return .init(status: status, message: "Troppe richieste o credito al limite: riprova tra un minuto. \(text)")
        case 500...: return .init(status: status, message: "Il servizio è sovraccarico: riprova tra poco.")
        default: return .init(status: status, message: text.isEmpty ? "Errore \(status)." : text)
        }
    }
}

struct ClaudeModel: Identifiable, Equatable {
    let id: String
    let name: String
}

enum ClaudeAPI {
    static let defaultModel = "claude-opus-5-6"

    private static func request(_ path: String, key: String) -> URLRequest? {
        guard let url = URL(string: "https://api.anthropic.com/v1/" + path) else { return nil }
        var r = URLRequest(url: url)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return r
    }

    /// I modelli che la chiave può usare, letti dal servizio: i nomi cambiano. Solo quelli con ragionamento adattivo.
    static func models(key: String) async throws -> [ClaudeModel] {
        guard let r = request("models?limit=100", key: key) else { return [] }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ClaudeError.from(status, data) }
        let o = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (o?["data"] as? [[String: Any]] ?? []).compactMap { m in
            guard let id = m["id"] as? String,
                  let caps = m["capabilities"] as? [String: Any],
                  let types = (caps["thinking"] as? [String: Any])?["types"] as? [String: Any],
                  (types["adaptive"] as? [String: Any])?["supported"] as? Bool == true else { return nil }
            return ClaudeModel(id: id, name: m["display_name"] as? String ?? id)
        }
    }

    /// Questi modelli possono rifiutare una richiesta innocua: il servizio la passa da solo a un altro modello.
    private static let fallbackPrefixes = ["claude-opus-5", "claude-sonnet-5-5", "claude-sonnet-5-6", "claude-fable-5-1", "claude-fable-5-2"]

    static func stream(key: String, model: String, system: String, tools: [[String: Any]], messages: [[String: Any]],
                       onEvent: @MainActor (ClaudeStream.Event) -> Void) async throws -> ClaudeStream {
        guard var r = request("messages", key: key) else { throw ClaudeError(status: 0, message: "Indirizzo non valido.") }
        var body: [String: Any] = [
            "model": model, "max_tokens": 32_000, "stream": true,
            "thinking": ["type": "adaptive"], "output_config": ["effort": "medium"],
            "cache_control": ["type": "ephemeral"],
            "system": system, "tools": tools, "messages": messages,
        ]
        if fallbackPrefixes.contains(where: { model.hasPrefix($0) }) {
            body["fallbacks"] = "default"
        }
        // Serve anche a rileggere una storia in cui il cambio è già avvenuto
        let handedOver = messages.contains { ($0["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "fallback" } == true }
        if body["fallbacks"] != nil || handedOver {
            r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        r.httpMethod = "POST"
        r.timeoutInterval = 300
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        let (bytes, response) = try await URLSession.shared.bytes(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var data = Data()
            for try await b in bytes.prefix(20_000) { data.append(b) }
            throw ClaudeError.from(status, data)
        }
        var s = ClaudeStream()
        for try await line in bytes.lines {
            if let e = try s.feed(line) { await onEvent(e) }
            if s.finished { break }
        }
        try Task.checkCancellation()
        guard s.finished else { throw ClaudeError(status: 0, message: "La risposta si è interrotta a metà.") }
        return s
    }
}

// MARK: - La conversazione

struct ChatItem: Identifiable {
    enum Role { case user, answer, tool, note }
    let id = UUID()
    let role: Role
    var text: String
    var unsourced: [String] = []            // numeri che il motore non ha dato
    var again: (() -> Void)?                // rifà vedere ciò che lo strumento ha aperto
}

@MainActor
final class Assistant: ObservableObject {
    @Published private(set) var items: [ChatItem] = []
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var hasKey = KeyStore.read() != nil
    @Published private(set) var models: [ClaudeModel] = []
    @Published var draft = ""
    @Published var model = UserDefaults.standard.string(forKey: "modelloIA") ?? ClaudeAPI.defaultModel {
        didSet { UserDefaults.standard.set(model, forKey: "modelloIA") }
    }

    weak var window: WindowState?
    /// Solo aggiunte: riscrivere il passato invalida il ragionamento già firmato.
    private var history: [[String: Any]] = []
    private var sources: [String] = []
    private var task: Task<Void, Never>?
    private var generation = 0                      // una conversazione azzerata non riceve più nulla
    private static let maxSteps = 24

    // MARK: Chiave

    func saveKey(_ text: String) async -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "Incolla la chiave." }
        do {
            models = try await ClaudeAPI.models(key: key)
        } catch {
            return error.localizedDescription
        }
        guard KeyStore.write(key) else { return "Il Portachiavi non ha accettato la chiave." }
        hasKey = true
        fixModel()
        return nil
    }

    func removeKey() {
        stop()
        KeyStore.delete()
        hasKey = false
        models = []
    }

    func loadModels() async {
        guard models.isEmpty, let key = KeyStore.read(), let list = try? await ClaudeAPI.models(key: key) else { return }
        models = list
        fixModel()
    }

    private func fixModel() {
        guard !models.isEmpty, !models.contains(where: { $0.id == model }) else { return }
        model = models.first { $0.id == ClaudeAPI.defaultModel }?.id ?? models[0].id
    }

    // MARK: Domande

    func reset() {
        stop()
        generation += 1
        busy = false
        status = ""
        items = []
        history = []
        sources = []
    }

    func stop() {
        task?.cancel()
    }

    func ask(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        window?.showAssistant = true
        guard !question.isEmpty else { return }
        guard hasKey, !busy, let key = KeyStore.read() else {
            draft = question                        // si manda quando la chiave c'è o la risposta è finita
            return
        }
        draft = ""
        items.append(ChatItem(role: .user, text: question))
        busy = true
        status = "Penso…"
        let me = generation
        task = Task {
            await run(question, key: key)
            guard me == generation else { return }
            busy = false
            status = ""
        }
    }

    private func run(_ question: String, key: String) async {
        guard let window else { return }
        let before = history, me = generation
        let tools = AssistantTools(window: window)
        let state = tools.state()
        sources += [question, state]
        history.append(["role": "user", "content": [["type": "text", "text": "<stato_app>\n\(state)\n</stato_app>\n\n\(question)"]]])
        do {
            for _ in 0..<Self.maxSteps {
                var answer: Int?
                let s = try await ClaudeAPI.stream(key: key, model: model, system: AssistantTools.instructions,
                                                   tools: AssistantTools.specs.map { $0.json }, messages: history) { event in
                    guard me == generation else { return }
                    switch event {
                    case .text(let t):
                        if let answer { items[answer].text += t } else {
                            items.append(ChatItem(role: .answer, text: t))
                            answer = items.count - 1
                        }
                    case .tool: status = "Preparo i dati…"
                    }
                }
                guard me == generation else { return }
                if let answer { items[answer].unsourced = NumberCheck.unsourced(items[answer].text, sources: sources + [AssistantTools.instructions]) }
                switch s.stopReason {
                case "tool_use":
                    history.append(["role": "assistant", "content": s.content])
                    var results: [[String: Any]] = []
                    for c in s.calls {
                        results.append(await result(of: c, tools))
                        guard me == generation else { return }
                    }
                    history.append(["role": "user", "content": results])
                    try Task.checkCancellation()
                    status = "Penso…"
                case "refusal":
                    note("Il modello non ha voluto rispondere. Prova a riformulare.")
                    history = before
                    return
                case "max_tokens":
                    note("Risposta troppo lunga, interrotta. Chiedi una cosa più precisa.")
                    history = before
                    return
                default:
                    if !s.content.isEmpty { history.append(["role": "assistant", "content": s.content]) }
                    return
                }
            }
            note("Mi sono fermato dopo \(Self.maxSteps) passaggi. Scrivi “continua” per andare avanti.")
        } catch {
            guard me == generation else { return }
            history = before                        // una domanda a metà non resta nella conversazione
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                note("Interrotto.")
            } else {
                note(error.localizedDescription)
                if draft.isEmpty { draft = question }
            }
        }
    }

    private func result(of c: ClaudeCall, _ tools: AssistantTools) async -> [String: Any] {
        var out: [String: Any] = ["type": "tool_result", "tool_use_id": c.id]
        func fail(_ t: String) -> [String: Any] {
            out["content"] = t
            out["is_error"] = true
            return out
        }
        guard !Task.isCancelled else { return fail("Interrotto dall'utente.") }
        guard let spec = AssistantTools.specs.first(where: { $0.name == c.name }) else { return fail("Strumento sconosciuto.") }
        guard let input = c.input else {
            let bad = (try? JSONSerialization.data(withJSONObject: ["INVALID_JSON": c.raw])).flatMap { String(data: $0, encoding: .utf8) }
            return fail(bad ?? "JSON non valido.")
        }
        if let p = ToolInput.problem(input, schema: spec.schema) { return fail(p) }
        status = spec.doing + "…"
        let me = generation
        let r = await tools.run(c.name, input)
        guard me == generation else { return fail("Interrotto dall'utente.") }
        if r.failed { return fail(r.text) }
        items.append(ChatItem(role: .tool, text: r.label, again: r.again))
        sources.append(r.text)
        out["content"] = r.text
        return out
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
