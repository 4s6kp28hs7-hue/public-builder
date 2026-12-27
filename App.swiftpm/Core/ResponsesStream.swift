import Foundation

// MARK: - Risposta in streaming nel formato Responses (OpenAI, xAI)
// Gli elementi finiti si rimandano così come sono: il ragionamento arriva cifrato e serve alla richiesta dopo.

struct ResponsesStream: ModelReader {
    private(set) var finished = false
    private var items: [Int: [String: Any]] = [:]
    private var arguments: [Int: String] = [:]
    private var reason: String?                     // perché è incompleta
    private var refused = false

    var complete: Bool { finished }

    mutating func feed(_ line: String) throws -> ClaudeStream.Event? {
        guard let o = SSE.object(line) else { return nil }
        let i = o["output_index"] as? Int ?? 0
        switch o["type"] as? String {
        case "response.output_item.added":
            let item = o["item"] as? [String: Any] ?? [:]
            items[i] = item
            if item["type"] as? String == "function_call" { return .tool(item["name"] as? String ?? "") }
        case "response.output_text.delta":
            return (o["delta"] as? String).map { .text($0) }
        case "response.refusal.delta":
            refused = true
        case "response.function_call_arguments.delta":
            arguments[i, default: ""] += o["delta"] as? String ?? ""
        case "response.function_call_arguments.done":
            if let s = o["arguments"] as? String { arguments[i] = s }
        case "response.output_item.done":
            if let item = o["item"] as? [String: Any] { items[i] = item }
        case "response.completed", "response.done":
            close(o["response"])
        case "response.incomplete":
            close(o["response"])
            let r = (o["response"] as? [String: Any])?["incomplete_details"] as? [String: Any]
            reason = r?["reason"] as? String ?? "incomplete"
        case "response.failed", "response.cancelled", "error":
            let r = o["response"] as? [String: Any]
            let e = r?["error"] as? [String: Any] ?? o["error"] as? [String: Any] ?? o
            throw ClaudeStream.Failure(type: e["code"] as? String ?? "", message: AIFailure.find(e["message"]) ?? "")
        default: break
        }
        return nil
    }

    private mutating func close(_ response: Any?) {
        finished = true
        let out = (response as? [String: Any])?["output"] as? [[String: Any]] ?? []
        for (i, item) in out.enumerated() where items[i] == nil { items[i] = item }
    }

    private func raw(_ i: Int) -> String {
        let s = items[i]?["arguments"] as? String ?? ""
        return s.isEmpty ? arguments[i] ?? "" : s
    }

    var turn: ModelTurn {
        var history: [[String: Any]] = []
        var calls: [ClaudeCall] = []
        var refusal = refused
        for i in items.keys.sorted() {
            guard var item = items[i] else { continue }
            switch item["type"] as? String {
            case "reasoning":
                // Senza la parte cifrata il fornitore, che non conserva nulla, non saprebbe a che cosa si riferisce
                if (item["encrypted_content"] as? String ?? "").isEmpty { continue }
            case "function_call":
                let text = raw(i), input = SSE.arguments(text)
                if let id = item["call_id"] as? String {
                    calls.append(ClaudeCall(id: id, name: item["name"] as? String ?? "", input: input, raw: text))
                }
                item["arguments"] = input == nil || text.isEmpty ? "{}" : text
            case "message":
                if (item["content"] as? [[String: Any]])?.contains(where: { $0["type"] as? String == "refusal" }) == true { refusal = true }
            default: break
            }
            history.append(item)
        }
        let stop: ModelTurn.Stop
        if let reason { stop = reason == "content_filter" ? .refusal : .length } else {
            stop = refusal ? .refusal : calls.isEmpty ? .done : .tools
        }
        return ModelTurn(stop: stop, history: history, calls: finished && stop == .tools ? calls : [])
    }
}
