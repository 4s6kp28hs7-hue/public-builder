import SwiftUI
import Foundation

// MARK: - The API key chat for Claude, ChatGPT and Gemini (phase 2, 17 Dec)
// Each chat (ChatConversation) talks to its AI with the user's own key (Keychain):
//   Claude  → Anthropic Messages API (streaming, tool_use)
//   ChatGPT → OpenAI Responses API (streaming, function calls; the conversation stays on OpenAI's side through
//             previous_response_id, so reasoning models keep their reasoning between tool calls)
//   Gemini  → Gemini API streamGenerateContent (function calls with parametersJsonSchema; the parts are sent
//             back as they came, with their thought signatures)
// Same tools (AgentTools), same access levels and confirmations, same activity rows and Undo for all three.
// The models: a few defaults, then the list the provider gives for the key (names change often).

extension AIAgent {
    // the AIs that have an API key chat
    var hasAPIChat: Bool { self != .localAI }

    var keyAccount: String {
        switch self {
        case .claude: return "anthropic.apiKey"
        case .chatGPT: return "openai.apiKey"
        case .gemini: return "google.apiKey"
        case .localAI: return ""
        }
    }

    var keyPrompt: String {
        switch self {
        case .claude: return "sk-ant-…"
        case .chatGPT: return "sk-…"
        case .gemini: return "AIza…"
        case .localAI: return ""
        }
    }

    var consoleName: String {
        switch self {
        case .claude: return "console.anthropic.com"
        case .chatGPT: return "platform.openai.com"
        case .gemini: return "aistudio.google.com"
        case .localAI: return ""
        }
    }

    var consoleURL: String {
        switch self {
        case .claude: return "https://console.anthropic.com/settings/keys"
        case .chatGPT: return "https://platform.openai.com/api-keys"
        case .gemini: return "https://aistudio.google.com/apikey"
        case .localAI: return ""
        }
    }

    var keyHelp: String {
        switch self {
        case .claude:
            return "Create a key on console.anthropic.com (Settings › API Keys). The API is paid by use, separately from a Claude subscription. The key stays in the Keychain of this iPad."
        case .chatGPT:
            return "Create a key on platform.openai.com (API keys › Create new secret key). The API is paid by use (add credit under Billing), separately from a ChatGPT subscription. The key stays in the Keychain of this iPad."
        case .gemini:
            return "Create a key on aistudio.google.com (Get API key › Create API key). The free tier needs no card and covers the Flash models with daily limits; on the free tier Google may use what you send to improve its products. The key stays in the Keychain of this iPad."
        case .localAI:
            return ""
        }
    }

    var chatIntro: String {
        "Ask questions about your code, get errors explained, or let \(name) change your files and run them to check its work."
    }
}

struct ChatModel: Identifiable, Hashable {
    let id: String
    let name: String
    let detail: String

    // used before the list of the provider arrives (and if it can't be read)
    static func defaults(_ a: AIAgent) -> [ChatModel] {
        switch a {
        case .claude:
            return [ChatModel(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", detail: "Fast and smart: the best for coding"),
                    ChatModel(id: "claude-opus-5-6", name: "Claude Opus 5.6", detail: "The most capable, for hard problems"),
                    ChatModel(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", detail: "The quickest and cheapest")]
        case .chatGPT:
            return [ChatModel(id: "gpt-6.3-astra", name: "GPT-6.3 Astra", detail: "The newest flagship model"),
                    ChatModel(id: "gpt-5.6-sol", name: "GPT-5.6 Sol", detail: "The previous model"),
                    ChatModel(id: "gpt-5-mini", name: "GPT-5 mini", detail: "Quick and cheap")]
        case .gemini:
            return [ChatModel(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", detail: "Fast and smart · in the free tier"),
                    ChatModel(id: "gemini-3.5-flash-lite", name: "Gemini 3.5 Flash-Lite", detail: "The quickest · in the free tier"),
                    ChatModel(id: "gemini-4-argon", name: "Gemini 4 Argon", detail: "The most capable · paid")]
        case .localAI:
            return [ChatModel(id: "apple-on-device", name: "Apple Intelligence", detail: "On this iPad: offline and private")]
        }
    }

    // the list read from the provider the last time (UserDefaults), else the defaults
    static func saved(_ a: AIAgent) -> [ChatModel] {
        guard let raw = UserDefaults.standard.array(forKey: "chat.models." + a.rawValue) as? [[String: String]], !raw.isEmpty else {
            return defaults(a)
        }
        return raw.compactMap { d in
            guard let id = d["id"] else { return nil }
            return ChatModel(id: id, name: d["name"] ?? id, detail: d["detail"] ?? "")
        }
    }

    static func save(_ list: [ChatModel], for a: AIAgent) {
        UserDefaults.standard.set(list.map { ["id": $0.id, "name": $0.name, "detail": $0.detail] }, forKey: "chat.models." + a.rawValue)
    }

    // The models the key can use, newest first
    static func fetch(_ a: AIAgent, key: String) async throws -> [ChatModel] {
        switch a {
        case .claude:
            var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=50")!)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let o = try await getJSON(req, a)
            let data = o["data"] as? [[String: Any]] ?? []
            return data.compactMap { m in
                guard let id = m["id"] as? String else { return nil }
                return ChatModel(id: id, name: m["display_name"] as? String ?? id, detail: id)
            }
        case .chatGPT:
            var req = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let o = try await getJSON(req, a)
            let skip = ["audio", "realtime", "tts", "transcribe", "image", "search", "embedding", "moderation",
                        "instruct", "dall-e", "whisper", "davinci", "babbage", "sora", "computer-use", "deep-research"]
            let data = (o["data"] as? [[String: Any]] ?? []).filter { m in
                let id = (m["id"] as? String ?? "").lowercased()
                let chatty = id.hasPrefix("gpt-") || id.hasPrefix("o1") || id.hasPrefix("o3") || id.hasPrefix("o4") || id.hasPrefix("chatgpt")
                return chatty && !skip.contains { id.contains($0) }
            }
            let sorted = data.sorted { ($0["created"] as? Int ?? 0) > ($1["created"] as? Int ?? 0) }
            return sorted.prefix(30).compactMap { m in
                guard let id = m["id"] as? String else { return nil }
                return ChatModel(id: id, name: id, detail: "")
            }
        case .gemini:
            var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200")!)
            req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let o = try await getJSON(req, a)
            let skip = ["tts", "image", "live", "embedding", "transcribe", "audio", "aqa", "robotics", "veo", "imagen", "lyria"]
            let models = (o["models"] as? [[String: Any]] ?? []).filter { m in
                let id = (m["name"] as? String ?? "").lowercased()
                let methods = m["supportedGenerationMethods"] as? [String] ?? []
                return id.contains("gemini") && methods.contains("generateContent") && !skip.contains { id.contains($0) }
            }
            return models.reversed().compactMap { m in
                guard let full = m["name"] as? String else { return nil }
                let id = full.hasPrefix("models/") ? String(full.dropFirst(7)) : full
                return ChatModel(id: id, name: m["displayName"] as? String ?? id, detail: id)
            }
        case .localAI:
            return []
        }
    }

    private static func getJSON(_ r: URLRequest, _ a: AIAgent) async throws -> [String: Any] {
        var req = r
        req.timeoutInterval = 30
        let (d, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ChatError(status: status, body: String(decoding: d, as: UTF8.self), agent: a) }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }
}

// MARK: - The conversation with one provider

struct ChatCall {
    let id: String
    let name: String
    let input: [String: Any]
}

// what the backend tells the panel while the answer streams
struct ChatSink {
    let text: (String) -> Void
    let toolStarted: (String, String) -> Void                     // id, name
    let toolInput: (String, String, [String: Any]) -> Void        // id, name, input
}

@MainActor
protocol ChatBackend: AnyObject {
    func reset()
    // a new question (the tool calls left without an answer by a Stop are closed first)
    // files: pictures, PDFs… as the provider wants them (the text files are already in userText)
    func beginTurn(_ userText: String, _ files: [ChatFilePart])
    // one answer, streamed; the tool calls it asks for (none: the answer is finished)
    func step(key: String, model: String, system: String, tools: [AgentTools.Spec], sink: ChatSink) async throws -> [ChatCall]
    func addResults(_ results: [(ChatCall, AgentResult)])
    // the question goes out of the history (an error: it can be asked again)
    func rollback()
    // the history, as JSON, to keep the chat when the app closes
    func saved() -> Any?
    func restore(_ o: Any)
}

// The history without its pictures (screenshots, figures): megabytes for each one, and seen already
private func withoutImages(_ v: Any) -> Any {
    if let a = v as? [Any] { return a.map(withoutImages) }
    guard let d = v as? [String: Any] else { return v }
    if (d["type"] as? String) == "image", d["source"] != nil { return ["type": "text", "text": "(a picture, seen before)"] }
    if (d["type"] as? String) == "document", d["source"] != nil { return ["type": "text", "text": "(a file, seen before)"] }
    if d["inlineData"] != nil { return ["text": "(a picture or a file, seen before)"] }
    return d.mapValues(withoutImages)
}

// Server-sent events: open the stream (an error answer is read whole and thrown), then the "data:" lines as JSON
private func sseOpen(_ req: URLRequest, _ agent: AIAgent) async throws -> URLSession.AsyncBytes {
    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
    if status != 200 {
        var raw = ""
        for try await line in bytes.lines { raw += line }
        throw ChatError(status: status, body: raw, agent: agent)
    }
    return bytes
}

private func sseEvent(_ line: String) -> [String: Any]? {
    guard line.hasPrefix("data:") else { return nil }
    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    guard payload != "[DONE]", let d = payload.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
}

private func jsonObject(_ s: String) -> [String: Any] {
    guard !s.isEmpty, let d = s.data(using: .utf8) else { return [:] }
    return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
}

// MARK: Claude — Anthropic Messages API

@MainActor
final class AnthropicBackend: ChatBackend {
    private var api: [[String: Any]] = []        // the conversation as the API wants it
    private var sendBase = 0                     // where the last question started in it

    func reset() { api = []; sendBase = 0 }

    func saved() -> Any? { ["api": withoutImages(api)] }

    func restore(_ o: Any) {
        api = (o as? [String: Any])?["api"] as? [[String: Any]] ?? []
        sendBase = api.count
    }

    func beginTurn(_ userText: String, _ files: [ChatFilePart]) {
        var content: [[String: Any]] = []
        // a conversation stopped in the middle: its unfinished tools are closed, or the API refuses it
        if let last = api.last, (last["role"] as? String) == "user" { api.removeLast() }
        if let last = api.last, (last["role"] as? String) == "assistant",
           let blocks = last["content"] as? [[String: Any]] {
            for b in blocks where (b["type"] as? String) == "tool_use" {
                content.append(["type": "tool_result", "tool_use_id": b["id"] as? String ?? "",
                                "content": "Stopped by the user.", "is_error": true])
            }
        }
        for f in files {
            let source: [String: Any] = ["type": "base64", "media_type": f.mime, "data": f.data]
            if f.kind == .image {
                content.append(["type": "image", "source": source])
            } else {
                content.append(["type": "document", "source": source, "title": f.name])
            }
        }
        content.append(["type": "text", "text": userText])
        sendBase = api.count
        api.append(["role": "user", "content": content])
    }

    func rollback() {
        if api.count > sendBase { api.removeSubrange(sendBase...) }
    }

    func addResults(_ results: [(ChatCall, AgentResult)]) {
        var out: [[String: Any]] = []
        for (c, r) in results {
            // the figures of run_python and the screenshots go back as images
            var content: [[String: Any]] = [["type": "text", "text": r.text]]
            for img in r.images.prefix(4) {
                content.append(["type": "image", "source": ["type": "base64", "media_type": AgentTools.mime(img), "data": img]])
            }
            var item: [String: Any] = ["type": "tool_result", "tool_use_id": c.id, "content": content]
            if r.isError { item["is_error"] = true }
            out.append(item)
        }
        api.append(["role": "user", "content": out])
    }

    func step(key: String, model: String, system: String, tools: [AgentTools.Spec], sink: ChatSink) async throws -> [ChatCall] {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = ["model": model, "max_tokens": 8192, "stream": true,
                                   "system": system, "messages": api,
                                   "tools": tools.map { ["name": $0.name, "description": $0.description, "input_schema": $0.schema] }]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        var blocks: [Int: [String: Any]] = [:]
        var json: [Int: String] = [:]
        var stop = ""
        let bytes = try await sseOpen(req, .claude)
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            guard let ev = sseEvent(line) else { continue }
            switch ev["type"] as? String ?? "" {
            case "content_block_start":
                let i = ev["index"] as? Int ?? 0
                var b = ev["content_block"] as? [String: Any] ?? [:]
                if (b["type"] as? String) == "tool_use" {
                    b["input"] = [String: Any]()
                    json[i] = ""
                    sink.toolStarted(b["id"] as? String ?? "", b["name"] as? String ?? "")
                }
                blocks[i] = b
            case "content_block_delta":
                let i = ev["index"] as? Int ?? 0
                let delta = ev["delta"] as? [String: Any] ?? [:]
                if let t = delta["text"] as? String {
                    if var b = blocks[i] {
                        b["text"] = ((b["text"] as? String) ?? "") + t
                        blocks[i] = b
                    }
                    sink.text(t)
                } else if let p = delta["partial_json"] as? String {
                    json[i, default: ""] += p
                }
            case "content_block_stop":
                let i = ev["index"] as? Int ?? 0
                if let s = json[i], var b = blocks[i] {
                    let input = jsonObject(s)
                    b["input"] = input
                    blocks[i] = b
                    sink.toolInput(b["id"] as? String ?? "", b["name"] as? String ?? "", input)
                }
            case "message_delta":
                if let d = ev["delta"] as? [String: Any], let s = d["stop_reason"] as? String { stop = s }
            case "error":
                let e = ev["error"] as? [String: Any] ?? [:]
                throw ChatError(status: 0, body: "", message: e["message"] as? String ?? "The answer stopped with an error.", agent: .claude)
            default:
                break
            }
        }
        if Task.isCancelled { throw CancellationError() }
        let content = blocks.keys.sorted().compactMap { i -> [String: Any]? in
            guard var b = blocks[i] else { return nil }
            if (b["type"] as? String) == "text", ((b["text"] as? String) ?? "").isEmpty { return nil }
            if (b["type"] as? String) == "text" { b = ["type": "text", "text": b["text"] ?? ""] }
            return b
        }
        api.append(["role": "assistant", "content": content])
        guard stop == "tool_use" else { return [] }
        return content.compactMap { b in
            guard (b["type"] as? String) == "tool_use" else { return nil }
            return ChatCall(id: b["id"] as? String ?? "", name: b["name"] as? String ?? "", input: b["input"] as? [String: Any] ?? [:])
        }
    }
}

// MARK: ChatGPT — OpenAI Responses API

@MainActor
final class OpenAIBackend: ChatBackend {
    private var lastResponse: String?            // the conversation so far, kept by OpenAI
    private var turnStart: String?               // where the last question started (for rollback)
    private var next: [[String: Any]] = []       // the items to send with the next request
    private var pending: [String] = []           // call ids still without an output

    func reset() { lastResponse = nil; turnStart = nil; next = []; pending = [] }

    func saved() -> Any? { lastResponse.map { ["last": $0, "pending": pending] as [String: Any] } }

    func restore(_ o: Any) {
        reset()
        let d = o as? [String: Any]
        lastResponse = d?["last"] as? String
        pending = d?["pending"] as? [String] ?? []
    }

    func beginTurn(_ userText: String, _ files: [ChatFilePart]) {
        var items: [[String: Any]] = pending.map { ["type": "function_call_output", "call_id": $0, "output": "Stopped by the user."] }
        pending = []
        var content: [[String: Any]] = files.map { f -> [String: Any] in
            let url = "data:\(f.mime);base64,\(f.data)"
            if f.kind == .image { return ["type": "input_image", "image_url": url] }
            return ["type": "input_file", "filename": f.name, "file_data": url]
        }
        content.append(["type": "input_text", "text": userText])
        items.append(["role": "user", "content": content])
        turnStart = lastResponse
        next = items
    }

    func rollback() {
        lastResponse = turnStart
        next = []
        pending = []
    }

    func addResults(_ results: [(ChatCall, AgentResult)]) {
        var items: [[String: Any]] = []
        var images: [[String: Any]] = []
        for (c, r) in results {
            items.append(["type": "function_call_output", "call_id": c.id,
                          "output": r.isError ? "Error: " + r.text : r.text])
            for img in r.images.prefix(4) {
                images.append(["type": "input_image", "image_url": "data:\(AgentTools.mime(img));base64,\(img)"])
            }
        }
        // the pictures of the tools (screenshots, figures) as a message after the outputs
        if !images.isEmpty {
            items.append(["role": "user", "content": [["type": "input_text", "text": "Images returned by the tools above:"]] + images])
        }
        next = items
        pending = []
    }

    func step(key: String, model: String, system: String, tools: [AgentTools.Spec], sink: ChatSink) async throws -> [ChatCall] {
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "model": model, "instructions": system, "input": next, "stream": true, "store": true,
            "tools": tools.map { ["type": "function", "name": $0.name, "description": $0.description,
                                  "parameters": $0.schema, "strict": false] as [String: Any] },
        ]
        if let p = lastResponse { body["previous_response_id"] = p }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        var responseID: String?
        var calls: [ChatCall] = []
        var args: [String: String] = [:]          // item id → arguments so far
        var names: [String: (String, String)] = [:]  // item id → (call id, name)
        let bytes = try await sseOpen(req, .chatGPT)
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            guard let ev = sseEvent(line) else { continue }
            switch ev["type"] as? String ?? "" {
            case "response.created", "response.in_progress":
                if let r = ev["response"] as? [String: Any], let id = r["id"] as? String { responseID = id }
            case "response.output_text.delta":
                if let t = ev["delta"] as? String { sink.text(t) }
            case "response.output_item.added":
                if let item = ev["item"] as? [String: Any], (item["type"] as? String) == "function_call" {
                    let iid = item["id"] as? String ?? ""
                    let cid = item["call_id"] as? String ?? iid
                    let name = item["name"] as? String ?? ""
                    names[iid] = (cid, name)
                    args[iid] = ""
                    sink.toolStarted(cid, name)
                }
            case "response.function_call_arguments.delta":
                if let iid = ev["item_id"] as? String, let d = ev["delta"] as? String { args[iid, default: ""] += d }
            case "response.output_item.done":
                if let item = ev["item"] as? [String: Any], (item["type"] as? String) == "function_call" {
                    let iid = item["id"] as? String ?? ""
                    let cid = item["call_id"] as? String ?? names[iid]?.0 ?? iid
                    let name = item["name"] as? String ?? names[iid]?.1 ?? ""
                    let input = jsonObject(item["arguments"] as? String ?? args[iid] ?? "")
                    sink.toolInput(cid, name, input)
                    calls.append(ChatCall(id: cid, name: name, input: input))
                }
            case "response.completed", "response.incomplete":
                if let r = ev["response"] as? [String: Any], let id = r["id"] as? String { responseID = id }
            case "response.failed":
                let r = ev["response"] as? [String: Any] ?? [:]
                let e = r["error"] as? [String: Any] ?? [:]
                throw ChatError(status: 0, body: "", message: e["message"] as? String ?? "The answer stopped with an error.", agent: .chatGPT)
            case "error":
                let e = (ev["error"] as? [String: Any]) ?? ev
                throw ChatError(status: 0, body: "", message: e["message"] as? String ?? "The answer stopped with an error.", agent: .chatGPT)
            default:
                break
            }
        }
        if Task.isCancelled { throw CancellationError() }
        if let id = responseID { lastResponse = id }
        next = []
        pending = calls.map(\.id)
        return calls
    }
}

// MARK: Gemini — Gemini API

@MainActor
final class GeminiBackend: ChatBackend {
    private var contents: [[String: Any]] = []
    private var sendBase = 0
    private var pending: [ChatCall] = []
    private var withID: Set<String> = []          // calls that came with an id from Gemini (sent back with it)
    private var counter = 0

    func reset() { contents = []; sendBase = 0; pending = []; withID = []; counter = 0 }

    func saved() -> Any? {
        ["contents": withoutImages(contents), "pending": pending.map { ["id": $0.id, "name": $0.name] },
         "withID": Array(withID), "counter": counter] as [String: Any]
    }

    func restore(_ o: Any) {
        reset()
        guard let d = o as? [String: Any] else { return }
        contents = d["contents"] as? [[String: Any]] ?? []
        sendBase = contents.count
        pending = (d["pending"] as? [[String: String]] ?? []).map { ChatCall(id: $0["id"] ?? "", name: $0["name"] ?? "", input: [:]) }
        withID = Set(d["withID"] as? [String] ?? [])
        counter = d["counter"] as? Int ?? 0
    }

    private func response(_ c: ChatCall, _ result: [String: Any]) -> [String: Any] {
        var fr: [String: Any] = ["name": c.name, "response": result]
        if withID.contains(c.id) { fr["id"] = c.id }
        return ["functionResponse": fr]
    }

    func beginTurn(_ userText: String, _ files: [ChatFilePart]) {
        if let last = contents.last, (last["role"] as? String) == "user" { contents.removeLast() }
        var parts: [[String: Any]] = pending.map { response($0, ["error": "Stopped by the user."]) }
        pending = []
        for f in files { parts.append(["inlineData": ["mimeType": f.mime, "data": f.data]]) }
        parts.append(["text": userText])
        sendBase = contents.count
        contents.append(["role": "user", "parts": parts])
    }

    func rollback() {
        if contents.count > sendBase { contents.removeSubrange(sendBase...) }
        pending = []
    }

    func addResults(_ results: [(ChatCall, AgentResult)]) {
        var parts: [[String: Any]] = []
        var images: [[String: Any]] = []
        for (c, r) in results {
            parts.append(response(c, r.isError ? ["error": r.text] : ["output": r.text]))
            for img in r.images.prefix(4) {
                images.append(["inlineData": ["mimeType": AgentTools.mime(img), "data": img]])
            }
        }
        contents.append(["role": "user", "parts": parts + images])
        pending = []
    }

    func step(key: String, model: String, system: String, tools: [AgentTools.Spec], sink: ChatSink) async throws -> [ChatCall] {
        let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):streamGenerateContent?alt=sse")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let decls: [[String: Any]] = tools.map { ["name": $0.name, "description": $0.description, "parametersJsonSchema": $0.schema] }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": contents,
            "tools": [["functionDeclarations": decls]],
            "generationConfig": ["maxOutputTokens": 16384],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        var parts: [[String: Any]] = []
        var calls: [ChatCall] = []
        let bytes = try await sseOpen(req, .gemini)
        for try await line in bytes.lines {
            if Task.isCancelled { throw CancellationError() }
            guard let ev = sseEvent(line) else { continue }
            if let e = ev["error"] as? [String: Any] {
                throw ChatError(status: e["code"] as? Int ?? 0, body: "", message: e["message"] as? String, agent: .gemini)
            }
            if let fb = ev["promptFeedback"] as? [String: Any], let why = fb["blockReason"] as? String {
                throw ChatError(status: 0, body: "", message: "Gemini didn't answer (blocked: \(why)).", agent: .gemini)
            }
            guard let cands = ev["candidates"] as? [[String: Any]], let cand = cands.first else { continue }
            let got = (cand["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            for p in got {
                if let fc = p["functionCall"] as? [String: Any] {
                    let name = fc["name"] as? String ?? ""
                    var id = fc["id"] as? String ?? ""
                    if id.isEmpty {
                        counter += 1
                        id = "gemini-\(counter)"
                    } else {
                        withID.insert(id)
                    }
                    let input = fc["args"] as? [String: Any] ?? [:]
                    sink.toolStarted(id, name)
                    sink.toolInput(id, name, input)
                    calls.append(ChatCall(id: id, name: name, input: input))
                    parts.append(p)
                } else if let t = p["text"] as? String {
                    let thought = (p["thought"] as? Bool) == true
                    if !thought && !t.isEmpty { sink.text(t) }
                    // plain text right after plain text: one part (the parts with a signature stay as they are)
                    if !thought, p.count == 1, let last = parts.last, last.count == 1, let lt = last["text"] as? String {
                        parts[parts.count - 1] = ["text": lt + t]
                    } else {
                        parts.append(p)
                    }
                } else {
                    parts.append(p)
                }
            }
            if let why = cand["finishReason"] as? String, ["SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII"].contains(why) {
                if parts.isEmpty { throw ChatError(status: 0, body: "", message: "Gemini stopped the answer (\(why.lowercased())).", agent: .gemini) }
            }
        }
        if Task.isCancelled { throw CancellationError() }
        if !parts.isEmpty { contents.append(["role": "model", "parts": parts]) }
        pending = calls
        return calls
    }
}
