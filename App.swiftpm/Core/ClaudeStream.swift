import Foundation

// MARK: - Risposta di Claude in streaming (Messages API, eventi SSE)
// Ricompone i blocchi così come sono: vanno rimandati identici nella richiesta dopo, ragionamento compreso.

struct ClaudeCall {
    let id: String
    let name: String
    let input: [String: Any]?           // nil = JSON non valido
    let raw: String
}

struct ClaudeStream {
    enum Event: Equatable {
        case text(String)
        case tool(String)               // sta preparando la chiamata a questo strumento
    }

    struct Failure: LocalizedError {
        let type: String
        let message: String
        var errorDescription: String? { message }
    }

    private(set) var stopReason = ""
    private(set) var finished = false
    private(set) var usage: [String: Int] = [:]
    private var blocks: [Int: [String: Any]] = [:]
    private var json: [Int: String] = [:]

    mutating func feed(_ line: String) throws -> Event? {
        guard line.hasPrefix("data:"),
              let o = Self.object(line.dropFirst(5).trimmingCharacters(in: .whitespaces)) else { return nil }
        let i = o["index"] as? Int ?? 0
        switch o["type"] as? String {
        case "message_start":
            read((o["message"] as? [String: Any])?["usage"])
        case "content_block_start":
            let b = o["content_block"] as? [String: Any] ?? [:]
            blocks[i] = b
            if b["type"] as? String == "tool_use" {
                json[i] = ""
                return .tool(b["name"] as? String ?? "")
            }
        case "content_block_delta":
            let d = o["delta"] as? [String: Any] ?? [:]
            switch d["type"] as? String {
            case "text_delta":
                let t = d["text"] as? String ?? ""
                append(t, "text", i)
                return .text(t)
            case "thinking_delta": append(d["thinking"] as? String ?? "", "thinking", i)
            case "signature_delta": blocks[i]?["signature"] = d["signature"]
            case "input_json_delta": json[i, default: ""] += d["partial_json"] as? String ?? ""
            default: break
            }
        case "content_block_stop":
            if let s = json[i] { blocks[i]?["input"] = Self.input(s) ?? [String: Any]() }
        case "message_delta":
            if let s = (o["delta"] as? [String: Any])?["stop_reason"] as? String { stopReason = s }
            read(o["usage"])
        case "message_stop":
            finished = true
        case "error":
            let e = o["error"] as? [String: Any] ?? [:]
            throw Failure(type: e["type"] as? String ?? "", message: e["message"] as? String ?? "The reply was cut off.")
        default: break
        }
        return nil
    }

    /// I blocchi da rimettere nella conversazione. Se un altro modello ha preso il posto del primo (blocco "fallback"),
    /// ragionamento e chiamate di prima del passaggio non si rimandano.
    var content: [[String: Any]] {
        let keys = blocks.keys.sorted()
        let handover = keys.last { blocks[$0]?["type"] as? String == "fallback" }
        return keys.compactMap { k in
            guard let b = blocks[k], let type = b["type"] as? String else { return nil }
            if type == "text", (b["text"] as? String ?? "").isEmpty { return nil }
            if let handover, k < handover, type != "text", type != "fallback" { return nil }
            return b
        }
    }

    /// Le chiamate si eseguono solo se la risposta è finita per quello.
    var calls: [ClaudeCall] {
        guard finished, stopReason == "tool_use" else { return [] }
        let handover = blocks.keys.filter { blocks[$0]?["type"] as? String == "fallback" }.max() ?? -1
        return blocks.keys.sorted().filter { $0 > handover }.compactMap { k in
            guard let b = blocks[k], b["type"] as? String == "tool_use", let id = b["id"] as? String else { return nil }
            let raw = json[k] ?? ""
            return ClaudeCall(id: id, name: b["name"] as? String ?? "", input: Self.input(raw), raw: raw)
        }
    }

    private mutating func append(_ t: String, _ key: String, _ i: Int) {
        let old = blocks[i]?[key] as? String ?? ""
        blocks[i]?[key] = old + t
    }

    private mutating func read(_ u: Any?) {
        for (k, v) in u as? [String: Any] ?? [:] { if let n = v as? Int { usage[k] = n } }
    }

    private static func input(_ s: String) -> [String: Any]? { s.isEmpty ? [:] : object(s) }

    private static func object(_ s: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }
}

// MARK: - Controllo degli argomenti di uno strumento
// Con lo streaming immediato l'API non li verifica: tocca a noi, prima di eseguire.

enum ToolInput {
    /// nil = va bene. `schema`: JSON Schema con type, properties, required, items ed enum.
    static func problem(_ input: [String: Any], schema: [String: Any]) -> String? {
        let props = schema["properties"] as? [String: [String: Any]] ?? [:]
        for r in schema["required"] as? [String] ?? [] where input[r] == nil { return "\(r) is missing." }
        for (k, v) in input {
            guard let p = props[k] else { return "\(k) does not exist." }
            if let e = check(v, p) { return "\(k): \(e)" }
        }
        return nil
    }

    private static func check(_ v: Any, _ p: [String: Any]) -> String? {
        switch p["type"] as? String {
        case "string":
            guard let s = v as? String else { return "must be text." }
            if let list = p["enum"] as? [String], !list.contains(s) { return "allowed values: \(list.joined(separator: ", "))." }
        case "integer":
            guard let n = v as? Double ?? (v as? Int).map(Double.init), n == n.rounded(), abs(n) < 1e9 else { return "must be a whole number." }
        case "number":
            guard v as? Double != nil || v as? Int != nil else { return "must be a number." }
        case "array":
            guard let list = v as? [Any] else { return "must be a list." }
            for x in list { if let e = check(x, p["items"] as? [String: Any] ?? [:]) { return e } }
        default: break
        }
        return nil
    }
}
