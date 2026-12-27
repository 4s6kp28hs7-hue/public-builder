import Foundation

// MARK: - Ciò che i tre formati hanno in comune
// Testo, chiamate, risultati e motivo di fine. La storia invece resta nel formato del fornitore, campi sconosciuti compresi.

/// Uno strumento, descritto una volta sola: ogni formato lo traduce.
struct ToolDefinition {
    let name: String
    let description: String
    let parameters: [String: Any]       // JSON Schema di un oggetto
}

struct ToolReply {
    let id: String
    let text: String
    var failed = false
}

struct ModelTurn {
    enum Stop: Equatable { case done, tools, refusal, length }
    let stop: Stop
    let history: [[String: Any]]        // da aggiungere così com'è alla conversazione
    let calls: [ClaudeCall]             // solo se `stop` è .tools
}

protocol ModelReader {
    /// Una riga della risposta (SSE).
    mutating func feed(_ line: String) throws -> ClaudeStream.Event?
    var finished: Bool { get }          // non serve leggere altro
    var complete: Bool { get }          // se la rete finisce qui, la risposta è intera
    var turn: ModelTurn { get }
}

enum SSE {
    /// L'oggetto di una riga "data:". nil per commenti, eventi e [DONE].
    static func object(_ line: String) -> [String: Any]? {
        payload(line).flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
    }

    static func payload(_ line: String) -> String? {
        line.hasPrefix("data:") ? line.dropFirst(5).trimmingCharacters(in: .whitespaces) : nil
    }

    static func isNull(_ v: Any?) -> Bool { v == nil || v is NSNull }

    /// Argomenti di una chiamata: vuoti valgono {}. nil = JSON non valido.
    static func arguments(_ s: String) -> [String: Any]? {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [:]
            : (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }

    static func string(_ v: Any) -> String {
        if let s = v as? String { return s }
        guard JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: .sortedKeys) else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

extension ClaudeStream: ModelReader {
    var complete: Bool { finished }

    var turn: ModelTurn {
        let stop: ModelTurn.Stop
        switch stopReason {
        case "tool_use": stop = .tools
        case "refusal": stop = .refusal
        case "max_tokens": stop = .length
        default: stop = .done
        }
        let c = content
        return ModelTurn(stop: stop, history: c.isEmpty ? [] : [["role": "assistant", "content": c]], calls: calls)
    }
}

// MARK: - Richieste

struct AICall {
    let url: URL
    var headers: [String: String]
    var body: [String: Any]?

    func data() throws -> Data? { try body.map { try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) } }
}

extension ProviderEndpoint {
    private func headers(_ key: String?) -> [String: String] {
        let key = key ?? ""
        if provider.format == .messages { return ["x-api-key": key, "anthropic-version": "2026-10-21"] }
        return key.isEmpty ? [:] : ["authorization": "Bearer " + key]
    }

    /// Dove si legge l'elenco dei modelli; il secondo indirizzo vale se il primo non esiste.
    func modelCalls(key: String?) -> [AICall] {
        let list: [String]
        switch provider {
        case .anthropic: list = [base + "/models?limit=100"]
        case .ollama: list = [origin + "/api/tags", base + "/models"]               // la prima dice chi usa gli strumenti
        case .lmstudio: list = [origin + "/api/v0/models", base + "/models"]
        default: list = [base + "/models"]
        }
        return list.compactMap { URL(string: $0) }.map { AICall(url: $0, headers: headers(key)) }
    }

    func reader() -> any ModelReader {
        switch provider.format {
        case .messages: return ClaudeStream()
        case .responses: return ResponsesStream()
        case .chat: return ChatStream(provider)
        }
    }

    // MARK: Pezzi della conversazione

    func user(_ text: String) -> [String: Any] {
        provider.format == .messages ? ["role": "user", "content": [["type": "text", "text": text]]] : ["role": "user", "content": text]
    }

    func replies(_ list: [ToolReply]) -> [[String: Any]] {
        switch provider.format {
        case .messages:
            let blocks = list.map { r -> [String: Any] in
                var b: [String: Any] = ["type": "tool_result", "tool_use_id": r.id, "content": r.text]
                if r.failed { b["is_error"] = true }
                return b
            }
            return [["role": "user", "content": blocks]]
        case .responses:
            return list.map { ["type": "function_call_output", "call_id": $0.id, "output": Self.plain($0)] }
        case .chat:
            return list.map { ["role": "tool", "tool_call_id": $0.id, "content": Self.plain($0)] }
        }
    }

    /// Qui non c'è un campo per dire che lo strumento ha fallito: lo dice il testo.
    private static func plain(_ r: ToolReply) -> String { r.failed ? "Errore: " + r.text : r.text }

    // MARK: Domanda

    /// `encrypted`: chiede a Responses il ragionamento cifrato; i modelli che non ragionano possono rifiutarlo.
    func ask(key: String?, model: String, system: String, tools: [ToolDefinition], history: [[String: Any]], encrypted: Bool = true) -> AICall? {
        var h = headers(key)
        h["content-type"] = "application/json"
        var body: [String: Any] = ["model": model, "stream": true]
        let path: String
        switch provider.format {
        case .messages:
            path = "/messages"
            messages(&body, &h, model, system, tools, history)
        case .responses:
            path = "/responses"
            body["input"] = [["role": "system", "content": system]] + history
            body["store"] = false                   // niente conversazioni conservate dal fornitore
            if encrypted { body["include"] = ["reasoning.encrypted_content"] }
            if !tools.isEmpty {
                body["tools"] = tools.map { t -> [String: Any] in
                    ["type": "function", "name": t.name, "description": t.description, "parameters": t.parameters, "strict": false]
                }
            }
        case .chat:
            path = "/chat/completions"
            body["messages"] = [["role": "system", "content": system]] + history
            if !tools.isEmpty { body["tools"] = tools.map { ["type": "function", "function": function($0)] } }
        }
        return URL(string: base + path).map { AICall(url: $0, headers: h, body: body) }
    }

    private func function(_ t: ToolDefinition) -> [String: Any] {
        var f: [String: Any] = ["name": t.name, "description": t.description]
        var p = t.parameters
        if (p["required"] as? [String])?.isEmpty == true { p["required"] = nil }
        if provider == .gemini {
            // Il suo schema è un sottoinsieme: gli argomenti li controlliamo comunque noi
            p["additionalProperties"] = nil
            if (p["properties"] as? [String: Any])?.isEmpty != false { return f }
        }
        f["parameters"] = p
        return f
    }

    /// Questi modelli possono rifiutare una richiesta innocua: il servizio la passa da solo a un altro modello.
    private static let fallbackPrefixes = ["claude-opus-5", "claude-sonnet-5-5", "claude-sonnet-5-6", "claude-fable-5-1", "claude-fable-5-2"]

    private func messages(_ body: inout [String: Any], _ h: inout [String: String], _ model: String, _ system: String,
                          _ tools: [ToolDefinition], _ history: [[String: Any]]) {
        body["max_tokens"] = 32_000
        body["thinking"] = ["type": "adaptive"]
        body["output_config"] = ["effort": "medium"]
        body["cache_control"] = ["type": "ephemeral"]
        body["system"] = system
        body["messages"] = history
        if !tools.isEmpty {
            body["tools"] = tools.map { t -> [String: Any] in
                ["name": t.name, "description": t.description, "input_schema": t.parameters, "eager_input_streaming": true]
            }
        }
        let falls = Self.fallbackPrefixes.contains { model.hasPrefix($0) }
        if falls { body["fallbacks"] = "default" }
        // Serve anche a rileggere una storia in cui il cambio è già avvenuto
        let handedOver = history.contains { ($0["content"] as? [[String: Any]])?.contains { $0["type"] as? String == "fallback" } == true }
        if falls || handedOver { h["anthropic-beta"] = "server-side-fallback-2026-07-01" }
    }
}
