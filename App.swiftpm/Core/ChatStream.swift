import Foundation

// MARK: - Risposta in streaming nel formato Chat Completions
// Ogni fornitore aggiunge i suoi campi. Si ricompongono tutti; il profilo dice quali rimandare.

struct ChatStream: ModelReader {
    private struct Call {
        let index: Int?
        var fields: [String: Any] = [:]             // tutto il resto, per esempio extra_content con la firma di Gemini
        var function: [String: Any] = [:]
        var id = ""
        var name = ""
        var arguments = ""
    }

    let provider: AIProvider
    private(set) var finished = false
    private var finish: String?
    private var text = ""
    private var parts: [[String: Any]] = []         // Mistral può scrivere il contenuto a blocchi
    private var extra: [String: Any] = [:]
    private var list: [Call] = []
    private var refused = false
    private var think = ThinkFilter()

    init(_ provider: AIProvider) { self.provider = provider }

    var complete: Bool { finished || finish != nil }

    mutating func feed(_ line: String) throws -> ClaudeStream.Event? {
        if SSE.payload(line) == "[DONE]" {
            finished = true
            return nil
        }
        guard let o = SSE.object(line) else { return nil }
        if !SSE.isNull(o["error"]) { throw Self.failure(o["error"]) }
        if let g = o["x_groq"] as? [String: Any], !SSE.isNull(g["error"]) { throw Self.failure(g["error"]) }
        guard let c = (o["choices"] as? [[String: Any]])?.first(where: { ($0["index"] as? Int ?? 0) == 0 }) else { return nil }
        if let f = c["finish_reason"] as? String, !f.isEmpty { finish = f }
        // Finita per un guasto del servizio, non perché la risposta è intera
        if finish == "error" || finish == "insufficient_system_resource" { throw Self.failure(c["error"]) }
        guard let d = c["delta"] as? [String: Any] else { return nil }
        var event: ClaudeStream.Event?
        for call in d["tool_calls"] as? [[String: Any]] ?? [] {
            if let name = add(call) { event = .tool(name) }
        }
        let shown = add(content: d["content"])
        if !shown.isEmpty { event = .text(shown) }
        for (k, v) in d where !["content", "role", "tool_calls", "function_call"].contains(k) && !SSE.isNull(v) { add(k, v) }
        return event
    }

    private static func failure(_ e: Any?) -> ClaudeStream.Failure {
        ClaudeStream.Failure(type: (e as? [String: Any])?["type"] as? String ?? "", message: AIFailure.find(e) ?? "")
    }

    // MARK: Contenuto

    /// Restituisce ciò che si vede.
    private mutating func add(content v: Any?) -> String {
        if let s = v as? String {
            if parts.isEmpty { text += s } else if !s.isEmpty { Self.join(&parts, ["type": "text", "text": s]) }
            return think.feed(s)
        }
        guard let blocks = v as? [[String: Any]] else { return "" }
        if parts.isEmpty, !text.isEmpty { parts = [["type": "text", "text": text]] }
        var shown = ""
        for b in blocks {
            Self.join(&parts, b)
            if b["type"] as? String == "text" { shown += b["text"] as? String ?? "" }
        }
        return shown
    }

    private mutating func add(_ key: String, _ v: Any) {
        if key == "refusal" { refused = refused || !((v as? String)?.isEmpty ?? true) }
        if let s = v as? String {
            extra[key] = (extra[key] as? String ?? "") + s
        } else if let l = v as? [[String: Any]] {
            var old = extra[key] as? [[String: Any]] ?? []
            for x in l { Self.join(&old, x) }
            extra[key] = old
        } else {
            extra[key] = v
        }
    }

    /// Blocchi dello stesso tipo arrivati a pezzi diventano uno. Una firma chiude il blocco che firma.
    private static func join(_ list: inout [[String: Any]], _ x: [String: Any]) {
        let type = x["type"] as? String
        let keys = ["text": "text", "reasoning.text": "text", "reasoning.summary": "summary", "thinking": "thinking"]
        guard let type, let key = keys[type], var last = list.last, last["type"] as? String == type,
              SSE.isNull(last["signature"]), last["closed"] as? Bool != true else {
            list.append(x)
            return
        }
        if let more = x[key] as? [[String: Any]] {
            var inner = last[key] as? [[String: Any]] ?? []
            for m in more { join(&inner, m) }
            last[key] = inner
        } else {
            last[key] = (last[key] as? String ?? "") + (x[key] as? String ?? "")
        }
        for (k, v) in x where k != key && !SSE.isNull(v) { last[k] = v }
        list[list.count - 1] = last
    }

    // MARK: Chiamate

    /// Restituisce il nome quando ne comincia una nuova. Non tutti danno l'indice, e qualcuno lo ripete per chiamate diverse.
    private mutating func add(_ c: [String: Any]) -> String? {
        let f = c["function"] as? [String: Any] ?? [:]
        let id = c["id"] as? String ?? "", name = f["name"] as? String ?? "", index = c["index"] as? Int
        var at = index == nil ? (id.isEmpty ? list.indices.last : list.lastIndex { $0.id == id }) : list.lastIndex { $0.index == index }
        if index == nil, id.isEmpty, !name.isEmpty { at = nil }
        if let i = at, !id.isEmpty, !list[i].id.isEmpty, list[i].id != id, !name.isEmpty { at = nil }
        let i = at ?? list.count
        if at == nil { list.append(Call(index: index)) }
        let new = list[i].name.isEmpty && !name.isEmpty
        if list[i].id.isEmpty { list[i].id = id }
        if new { list[i].name = name }
        if let a = f["arguments"], !SSE.isNull(a) { list[i].arguments += SSE.string(a) }
        for (k, v) in c where !["index", "id", "function"].contains(k) && !SSE.isNull(v) { list[i].fields[k] = v }
        for (k, v) in f where !["name", "arguments"].contains(k) && !SSE.isNull(v) { list[i].function[k] = v }
        return new ? name : nil
    }

    // MARK: Risultato

    var turn: ModelTurn {
        var calls: [ClaudeCall] = []
        var sent: [[String: Any]] = []
        for (n, c) in list.enumerated() {
            let id = c.id.isEmpty ? "chiamata_\(n + 1)" : c.id, input = SSE.arguments(c.arguments)
            calls.append(ClaudeCall(id: id, name: c.name, input: input, raw: c.arguments))
            var f = c.function
            f["name"] = c.name
            // Argomenti rotti farebbero rifiutare la richiesta dopo: l'errore lo spiega il risultato dello strumento
            f["arguments"] = input == nil || c.arguments.isEmpty ? "{}" : c.arguments
            var o = c.fields
            o["id"] = id
            o["type"] = o["type"] ?? "function"
            o["function"] = f
            sent.append(o)
        }
        var m: [String: Any] = ["role": "assistant"]
        if !parts.isEmpty { m["content"] = parts } else if text.isEmpty && !sent.isEmpty { m["content"] = NSNull() } else { m["content"] = text }
        if !sent.isEmpty { m["tool_calls"] = sent }
        for k in provider.returned { if let v = extra[k] { m[k] = v } }
        if provider.alwaysReasoning, m["reasoning_content"] == nil { m["reasoning_content"] = "" }
        let empty = text.isEmpty && parts.isEmpty && sent.isEmpty

        let stop: ModelTurn.Stop
        let f = finish ?? ""
        if ["length", "model_length", "max_tokens"].contains(f) { stop = .length }
        else if f.hasPrefix("content_filter") || (refused && sent.isEmpty) { stop = .refusal }
        else { stop = sent.isEmpty ? .done : .tools }           // Gemini può scrivere "stop" anche con delle chiamate
        return ModelTurn(stop: stop, history: empty ? [] : [m], calls: complete && stop == .tools ? calls : [])
    }
}

/// I modelli locali a volte scrivono il ragionamento nel testo, tra <think> e </think>, all'inizio: non si mostra.
struct ThinkFilter {
    private enum State { case start, inside, open }
    private var state = State.start
    private var held = ""

    mutating func feed(_ s: String) -> String {
        if state == .open { return s }
        held += s
        if state == .start {
            let t = held.drop { $0.isWhitespace }
            if t.count < 7, "<think>".hasPrefix(t) { return "" }
            guard t.hasPrefix("<think>") else {
                state = .open
                return held
            }
            state = .inside
        }
        guard let end = held.range(of: "</think>") else { return "" }
        state = .open
        return String(held[end.upperBound...].drop { $0.isWhitespace })
    }
}
