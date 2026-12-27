import Foundation

// MARK: - A client for remote MCP servers (27 Dec): "Streamable HTTP", every message is a POST to one address
// Two families of the protocol, found out by asking:
//   modern   2026-07-28 and later: no session, each request says its version (_meta and headers)
//   legacy   2025-11-25 and earlier: initialize, then the session of the server (Mcp-Session-Id)
// An answer is one JSON or a stream of events (SSE). Only Foundation here: tools/mcp_test tries it against real servers.
// What a server says is never trusted: sizes and times have a limit, and a redirect never takes a token to another host.

struct MCPProblem: LocalizedError {
    enum Kind: Equatable {
        case signIn(String)                  // 401; what WWW-Authenticate says
        case scope(String)                   // 403 with insufficient_scope
        case notMCP, server, network, tooBig, stopped
    }
    let kind: Kind
    let message: String
    var status = 0
    var errorDescription: String? { message }

    init(_ kind: Kind, _ message: String, status: Int = 0) {
        self.kind = kind
        self.message = message
        self.status = status
    }
}

struct MCPTool: Codable, Equatable, Sendable {
    let name: String
    var title: String
    var description: String
    var schema: Data                         // inputSchema, as JSON with its keys in order
    var readOnly: Bool                       // what the server says: shown, never trusted

    var schemaObject: [String: Any] { (try? JSONSerialization.jsonObject(with: schema)) as? [String: Any] ?? [:] }

    // nil: a definition that can't be used
    init?(_ o: [String: Any]) {
        guard let n = o["name"] as? String, !n.isEmpty, n.count <= 128 else { return nil }
        let s = o["inputSchema"] as? [String: Any] ?? ["type": "object"]
        guard JSONSerialization.isValidJSONObject(s), let d = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys]), d.count < 100_000,
              MCPClient.mirrored(s) != nil else { return nil }
        let notes = o["annotations"] as? [String: Any] ?? [:]
        name = n
        title = String((o["title"] as? String ?? notes["title"] as? String ?? "").prefix(80))
        description = String((o["description"] as? String ?? "").prefix(4000))
        schema = d
        readOnly = notes["readOnlyHint"] as? Bool ?? false
    }
}

struct MCPReply: Sendable {
    var text = ""
    var images: [String] = []                // base64
    var isError = false
}

struct MCPInfo: Sendable {
    var name = ""
    var version = ""                         // of the protocol
    var instructions = ""
}

// Where a server can be: https, or http for a computer of the local network
enum MCPAddress {
    static func check(_ raw: String) -> Result<URL, MCPProblem> {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return .failure(MCPProblem(.notMCP, "Write the address of the server.")) }
        if !s.contains("://") { s = "https://" + s }
        guard var c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(), !host.isEmpty else {
            return .failure(MCPProblem(.notMCP, "This isn't an address."))
        }
        guard scheme == "https" || scheme == "http" else { return .failure(MCPProblem(.notMCP, "The address has to start with https://")) }
        guard c.user == nil, c.password == nil else { return .failure(MCPProblem(.notMCP, "Take the name and the password out of the address.")) }
        if scheme == "http" && !isLocal(host) {
            return .failure(MCPProblem(.notMCP, "Only https:// is accepted, because http:// isn't encrypted. A computer of your own network can use http://."))
        }
        if scheme == "https" && !host.contains(".") && !host.contains(":") && host != "localhost" { return .failure(MCPProblem(.notMCP, "This isn't an address.")) }
        c.scheme = scheme
        c.host = host
        c.fragment = nil
        guard let u = c.url else { return .failure(MCPProblem(.notMCP, "This isn't an address.")) }
        return .success(u)
    }

    static func isLocal(_ h: String) -> Bool {
        let host = h.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        if host.contains(":") { return host.hasPrefix("fe80:") || host.hasPrefix("fd") || host.hasPrefix("fc") }
        let p = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard p.count == 4, !p.contains(where: { $0 == nil || $0! < 0 || $0! > 255 }), let a = p[0], let b = p[1] else { return false }
        return a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254)
    }

    static func sameHost(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "http" ? 80 : 443) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }
}

// Redirects are followed by hand (MCPClient.post), and only on the same host
final class MCPNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

actor MCPClient {
    static let modern = "2026-07-28"
    static let legacy = "2025-11-25"
    static let most = 5_000_000              // bytes of an answer
    static let mostTools = 400

    private enum Era { case modern, legacy(version: String, session: String?) }

    private var url: URL
    private let appVersion: String
    // the headers with the access (token), read again for each request: a token can be renewed
    private let access: @Sendable () async -> [String: String]
    private let session: URLSession
    private var era: Era?
    private var lastID = 0
    private(set) var info = MCPInfo()

    init(url: URL, appVersion: String, access: @escaping @Sendable () async -> [String: String]) {
        self.url = url
        self.appVersion = appVersion
        self.access = access
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 90         // without receiving anything
        c.timeoutIntervalForResource = 300       // the whole answer
        c.waitsForConnectivity = false
        session = URLSession(configuration: c)
    }

    deinit { session.finishTasksAndInvalidate() }

    // MARK: What it does

    func tools() async throws -> [MCPTool] {
        var out: [MCPTool] = []
        var cursor: String?
        var seen: Set<String> = []
        for _ in 0..<40 {
            var params: [String: Any] = [:]
            if let c = cursor { params["cursor"] = c }
            let r = try await request("tools/list", params)
            for t in (r["tools"] as? [[String: Any]] ?? []).compactMap(MCPTool.init) where !out.contains(where: { $0.name == t.name }) {
                if out.count < MCPClient.mostTools { out.append(t) }
            }
            guard let next = r["nextCursor"] as? String, !next.isEmpty, seen.insert(next).inserted, out.count < MCPClient.mostTools else { break }
            cursor = next
        }
        return out
    }

    // args: the arguments as JSON
    func call(_ tool: MCPTool, _ args: Data) async throws -> MCPReply {
        let a = (try? JSONSerialization.jsonObject(with: args)) as? [String: Any] ?? [:]
        var headers: [String: String] = [:]
        for (path, name) in MCPClient.mirrored(tool.schemaObject) ?? [] {
            var v: Any? = a
            for k in path { v = (v as? [String: Any])?[k] }
            if let s = MCPClient.headerText(v) { headers["Mcp-Param-" + name] = MCPClient.headerValue(s) }
        }
        return MCPClient.reply(try await request("tools/call", ["name": tool.name, "arguments": a], name: tool.name, headers: headers))
    }

    // MARK: Requests

    private func request(_ method: String, _ params: [String: Any], name: String? = nil, headers: [String: String] = [:]) async throws -> [String: Any] {
        for attempt in 0..<2 {
            let known = era != nil
            if era == nil { try await connect() }
            let a = try await send(method, params, name: name, headers: headers)
            if let r = a.message?["result"] as? [String: Any] { return r }
            // the session ended, or the server changed family since the last time: once more from the start
            var again = false
            switch era {
            case .legacy(_, let s): again = s != nil && (a.status == 404 || (a.status == 400 && a.errorText.lowercased().contains("session")))
            case .modern: again = known && a.message?["error"] == nil && (a.status == 400 || a.status == 404 || a.status == 405)
            case nil: break
            }
            guard again, attempt == 0 else { throw a.problem }
            era = nil
        }
        throw MCPProblem(.server, "The server didn't answer.")
    }

    // which family: a modern request first, as the specification says
    private func connect() async throws {
        info = MCPInfo()
        era = .modern
        var first: Answer
        do {
            first = try await send("server/discover", [:])
        } catch {
            era = nil
            throw error
        }
        if let r = first.message?["result"] as? [String: Any] {
            let versions = r["supportedVersions"] as? [String] ?? []
            if versions.isEmpty || versions.contains(MCPClient.modern) {
                let who = (r["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any] ?? r["serverInfo"] as? [String: Any] ?? [:]
                note(who, MCPClient.modern, r["instructions"])
                return
            }
        }
        if first.code == -32020 || first.code == -32021 { era = nil; throw first.problem }
        era = nil
        let hello: [String: Any] = ["protocolVersion": MCPClient.legacy, "capabilities": [String: Any](),
                                    "clientInfo": ["name": "Idle Pro", "version": appVersion]]
        era = .legacy(version: "", session: nil)
        let second: Answer
        do {
            second = try await send("initialize", hello)
        } catch {
            era = nil
            throw error
        }
        guard let r = second.message?["result"] as? [String: Any] else {
            era = nil
            // a modern server without server/discover
            if first.code == -32601, second.code != nil {
                era = .modern
                return
            }
            if second.code == nil, first.code != nil { throw first.problem }
            throw second.problem
        }
        let v = r["protocolVersion"] as? String ?? MCPClient.legacy
        era = .legacy(version: v, session: second.session)
        note(r["serverInfo"] as? [String: Any] ?? [:], v, r["instructions"])
        _ = try? await send("notifications/initialized", [:], notification: true)
    }

    private func note(_ who: [String: Any], _ version: String, _ instructions: Any?) {
        info = MCPInfo(name: String((who["title"] as? String ?? who["name"] as? String ?? "").prefix(80)), version: version,
                       instructions: String((instructions as? String ?? "").prefix(4000)))
    }

    private struct Answer {
        let status: Int
        let message: [String: Any]?
        let session: String?
        let raw: String                      // the start of an answer that isn't MCP

        var code: Int? { (message?["error"] as? [String: Any])?["code"] as? Int }
        var errorText: String { (message?["error"] as? [String: Any])?["message"] as? String ?? raw }

        var problem: MCPProblem {
            if let e = message?["error"] as? [String: Any] {
                return MCPProblem(.server, String((e["message"] as? String ?? "The server answered with an error.").prefix(500)), status: status)
            }
            switch status {
            case 429: return MCPProblem(.server, "The server is getting too many requests: try again in a moment.", status: status)
            case 403: return MCPProblem(.server, "The server refused the request (403).", status: status)
            case 500...599: return MCPProblem(.server, "The server has a problem right now (error \(status)).", status: status)
            default:
                return MCPProblem(.notMCP, "There is no MCP server at this address" + (status == 200 || status == 0 ? "." : " (error \(status)).")
                    + " It has to be the address for “Streamable HTTP”, often ending in /mcp.", status: status)
            }
        }
    }

    private func send(_ method: String, _ sent: [String: Any], name: String? = nil, headers: [String: String] = [:],
                      notification: Bool = false) async throws -> Answer {
        var params = sent
        var h = headers
        switch era {
        case .legacy(let v, let s):
            h = [:]
            if !v.isEmpty { h["MCP-Protocol-Version"] = v }
            if let s = s { h["Mcp-Session-Id"] = s }
        default:
            params["_meta"] = ["io.modelcontextprotocol/protocolVersion": MCPClient.modern,
                               "io.modelcontextprotocol/clientInfo": ["name": "Idle Pro", "version": appVersion],
                               "io.modelcontextprotocol/clientCapabilities": [String: Any]()] as [String: Any]
            h["MCP-Protocol-Version"] = MCPClient.modern
            h["Mcp-Method"] = method
            if let n = name { h["Mcp-Name"] = MCPClient.headerValue(n) }
        }
        var body: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if !params.isEmpty { body["params"] = params }
        var id: Int?
        if !notification {
            lastID += 1
            id = lastID
            body["id"] = lastID
        }
        return try await post(try JSONSerialization.data(withJSONObject: body), h, id)
    }

    private func post(_ body: Data, _ headers: [String: String], _ id: Int?) async throws -> Answer {
        for _ in 0..<4 {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = body
            for (k, v) in await access() { req.setValue(v, forHTTPHeaderField: k) }
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            req.setValue("Idle Pro", forHTTPHeaderField: "User-Agent")
            do {
                let (bytes, resp) = try await session.bytes(for: req, delegate: MCPNoRedirect())
                guard let http = resp as? HTTPURLResponse else { throw MCPProblem(.network, "The server didn't answer.") }
                let status = http.statusCode
                if [301, 302, 307, 308].contains(status) {
                    bytes.task.cancel()
                    guard let l = http.value(forHTTPHeaderField: "Location"), let to = URL(string: l, relativeTo: url)?.absoluteURL else {
                        throw MCPProblem(.notMCP, "The server sent the request nowhere.", status: status)
                    }
                    guard MCPAddress.sameHost(to, url) else {
                        throw MCPProblem(.notMCP, "This address sends to another one, \(to.host ?? "?"): if you trust it, add that one.", status: status)
                    }
                    url = to
                    continue
                }
                let who = http.value(forHTTPHeaderField: "WWW-Authenticate") ?? ""
                if status == 401 {
                    bytes.task.cancel()
                    throw MCPProblem(.signIn(who), "The server asks who you are.", status: status)
                }
                if status == 403, who.lowercased().contains("insufficient_scope") {
                    bytes.task.cancel()
                    throw MCPProblem(.scope(who), "The server asks for one more permission.", status: status)
                }
                let sid = http.value(forHTTPHeaderField: "Mcp-Session-Id")
                guard let wanted = id else {
                    bytes.task.cancel()
                    return Answer(status: status, message: nil, session: sid, raw: "")
                }
                let kind = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if kind.contains("text/event-stream") {
                    let m = try await MCPClient.event(bytes, wanted)
                    bytes.task.cancel()
                    return Answer(status: status, message: m, session: sid, raw: "")
                }
                var data = Data()
                for try await b in bytes {
                    data.append(b)
                    if data.count > MCPClient.most { throw MCPProblem(.tooBig, "The answer of the server is too long.") }
                }
                return Answer(status: status, message: MCPClient.find(data, wanted, lone: true), session: sid,
                              raw: String(String(decoding: data.prefix(300), as: UTF8.self)))
            } catch let e as MCPProblem {
                throw e
            } catch is CancellationError {
                throw MCPProblem(.stopped, "Stopped.")
            } catch let e as URLError {
                if e.code == .cancelled { throw MCPProblem(.stopped, "Stopped.") }
                throw MCPProblem(.network, e.code == .timedOut ? "The server took too long to answer." : e.localizedDescription)
            }
        }
        throw MCPProblem(.notMCP, "The server keeps sending to another address.")
    }

    // the event with the answer to this request; the others (progress, logs) go by
    private static func event(_ bytes: URLSession.AsyncBytes, _ id: Int) async throws -> [String: Any]? {
        var held = ""                        // an event can have its JSON on more "data:" lines
        var size = 0
        for try await line in bytes.lines {
            size += line.utf8.count
            if size > most { throw MCPProblem(.tooBig, "The answer of the server is too long.") }
            guard line.hasPrefix("data:") else {
                if !line.hasPrefix(":") { held = "" }
                continue
            }
            var t = String(line.dropFirst(5))
            if t.hasPrefix(" ") { t.removeFirst() }
            if let o = try? JSONSerialization.jsonObject(with: Data(t.utf8)), o is [String: Any] || o is [Any] {
                held = ""
                if let m = find(Data(t.utf8), id, lone: false) { return m }
                continue
            }
            held += (held.isEmpty ? "" : "\n") + t
            if let m = find(Data(held.utf8), id, lone: false) { return m }
        }
        return nil
    }

    // the answer with this id, also in a list; lone: an error without an id counts too
    private static func find(_ d: Data, _ id: Int, lone: Bool) -> [String: Any]? {
        let o = try? JSONSerialization.jsonObject(with: d)
        let all = (o as? [[String: Any]]) ?? (o as? [String: Any]).map { [$0] } ?? []
        return all.first { m in
            guard m["result"] != nil || m["error"] is [String: Any] else { return false }
            if let i = m["id"] as? Int { return i == id }
            if let s = m["id"] as? String { return s == String(id) }
            return lone && m["error"] is [String: Any]
        }
    }

    // MARK: Headers

    // the parameters a server wants in the headers too (x-mcp-header): path and name. nil: a wrong definition
    static func mirrored(_ schema: [String: Any]) -> [([String], String)]? {
        var out: [([String], String)] = []
        var ok = true
        func walk(_ o: [String: Any], _ path: [String]) {
            guard path.count < 12 else { return }
            for (k, v) in o["properties"] as? [String: Any] ?? [:] {
                guard let p = v as? [String: Any] else { continue }
                if let h = p["x-mcp-header"] {
                    let kinds = ["string", "integer", "boolean"]
                    let name = h as? String ?? ""
                    let token = name.range(of: "^[!#$%&'*+.^_`|~0-9A-Za-z-]+$", options: .regularExpression) != nil
                    if !token || !kinds.contains(p["type"] as? String ?? "") || out.contains(where: { $0.1.lowercased() == name.lowercased() }) {
                        ok = false
                    } else {
                        out.append((path + [k], name))
                    }
                }
                walk(p, path + [k])
            }
        }
        walk(schema, [])
        return ok ? out : nil
    }

    static func headerText(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        guard let n = v as? NSNumber else { return nil }
        if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        return n.stringValue
    }

    // plain ASCII as it is, the rest in base64 between the marks of the specification
    static func headerValue(_ s: String) -> String {
        let plain = s.unicodeScalars.allSatisfy { $0.value == 9 || (0x20...0x7E).contains($0.value) }
            && s == s.trimmingCharacters(in: .whitespaces) && !(s.hasPrefix("=?base64?") && s.hasSuffix("?="))
        return plain ? s : "=?base64?" + Data(s.utf8).base64EncodedString() + "?="
    }

    // MARK: The answer of a tool

    static func reply(_ r: [String: Any]) -> MCPReply {
        var out = MCPReply()
        if (r["resultType"] as? String ?? "complete") != "complete" {
            out.isError = true
            out.text = "The server asks for more information in a way Idle Pro can't show yet."
            return out
        }
        out.isError = r["isError"] as? Bool ?? false
        var parts: [String] = []
        for c in r["content"] as? [[String: Any]] ?? [] {
            switch c["type"] as? String ?? "" {
            case "text":
                parts.append(c["text"] as? String ?? "")
            case "image":
                let d = c["data"] as? String ?? ""
                if !d.isEmpty && d.count < 6_000_000 && out.images.count < 4 { out.images.append(d) } else { parts.append("(a picture, too big or too many)") }
            case "audio":
                parts.append("(a sound, \(c["mimeType"] as? String ?? "audio"): it can't be read)")
            case "resource_link":
                parts.append([c["title"] as? String ?? c["name"] as? String ?? "", c["uri"] as? String ?? "", c["description"] as? String ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " — "))
            case "resource":
                let x = c["resource"] as? [String: Any] ?? [:]
                let u = x["uri"] as? String ?? ""
                if let t = x["text"] as? String { parts.append((u.isEmpty ? "" : u + "\n") + t) } else { parts.append("(a file that isn't text: \(u))") }
            default: break
            }
        }
        out.text = parts.joined(separator: "\n\n")
        // the same data in a form for programs: only if there is nothing else to read
        if out.text.isEmpty, let s = r["structuredContent"], !(s is NSNull),
           let d = try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]) {
            out.text = String(decoding: d, as: UTF8.self)
        }
        return out
    }
}

// MARK: - The schema of a tool as the three AIs accept it
// Claude wants an object at the top, ChatGPT "items" in every list, Gemini knows only a part of JSON Schema: what they
// don't take is left out (the server checks the arguments anyway), and $ref is replaced with what it points to.

enum MCPSchema {
    static func clean(_ schema: [String: Any]) -> [String: Any] {
        let defs = (schema["$defs"] as? [String: Any] ?? [:]).merging(schema["definitions"] as? [String: Any] ?? [:]) { a, _ in a }
        var room = 3000                      // nodes: a schema that repeats itself ends here
        var out = node(schema, defs, [], &room)
        // the choices at the top ("this or that") aren't accepted: their properties are put together, none required
        if out["properties"] == nil, let choices = out["anyOf"] as? [[String: Any]] {
            out["properties"] = choices.reduce(into: [String: Any]()) { r, c in r.merge(c["properties"] as? [String: Any] ?? [:]) { a, _ in a } }
        }
        out["anyOf"] = nil
        out["type"] = "object"
        if out["properties"] == nil { out["properties"] = [String: Any]() }
        out["description"] = nil
        return out
    }

    private static func node(_ sent: [String: Any], _ defs: [String: Any], _ inside: [String], _ room: inout Int) -> [String: Any] {
        room -= 1
        guard room > 0, inside.count < 8 else { return ["type": "object", "properties": [String: Any]()] }
        var s = sent
        var chain = inside
        if let r = s["$ref"] as? String {
            let name = r.components(separatedBy: "/").last ?? r
            let note = s["description"]
            guard !inside.contains(name), let d = defs[name] as? [String: Any] else {
                var o: [String: Any] = ["type": "object", "properties": [String: Any]()]
                if let n = note as? String { o["description"] = n }
                return o
            }
            s = d
            if let n = note { s["description"] = n }
            chain.append(name)
        }
        // allOf: everything together
        for p in s["allOf"] as? [[String: Any]] ?? [] {
            let c = node(p, defs, chain, &room)
            if let props = c["properties"] as? [String: Any] { s["properties"] = (s["properties"] as? [String: Any] ?? [:]).merging(props) { a, _ in a } }
            if let q = c["required"] as? [String] { s["required"] = (s["required"] as? [String] ?? []) + q }
            for (k, v) in c where s[k] == nil { s[k] = v }
        }
        var out: [String: Any] = [:]
        var notes: [String] = []
        if let d = s["description"] as? String, !d.isEmpty { notes.append(String(d.prefix(1000))) }
        var type = s["type"] as? String
        if let many = s["type"] as? [String] { type = many.first { $0 != "null" } }
        var values = s["enum"] as? [Any]
        if values == nil, let c = s["const"], !(c is NSNull) { values = [c] }
        if let v = values {
            if v.allSatisfy({ $0 is String }), let texts = v as? [String], type == nil || type == "string" {
                type = "string"
                let good = texts.filter { !$0.isEmpty }
                if !good.isEmpty { out["enum"] = good }
            } else {
                notes.append("One of: " + v.map { "\($0)" }.joined(separator: ", "))
                if type == nil { type = v.first is String ? "string" : "number" }
            }
        }
        if let choices = (s["anyOf"] ?? s["oneOf"]) as? [[String: Any]], values == nil {
            let real = choices.filter { ($0["type"] as? String) != "null" }.map { node($0, defs, chain, &room) }
            if real.count == 1 {
                for (k, v) in real[0] { if k == "description", !notes.isEmpty { continue } else { out[k] = v } }
                if type == nil { type = out["type"] as? String }
            } else if type == nil || type == "object" {
                if s["properties"] == nil { type = nil }
                if s["properties"] == nil || inside.isEmpty { out["anyOf"] = real }
            }
        }
        if type == nil, out["anyOf"] == nil {
            if s["properties"] != nil { type = "object" } else if s["items"] != nil { type = "array" } else { type = "string" }
        }
        if let t = type { out["type"] = t }
        if type == "object" {
            var props: [String: Any] = [:]
            for (k, v) in s["properties"] as? [String: Any] ?? [:] {
                // names Claude doesn't accept
                guard k.range(of: "^[a-zA-Z0-9_.-]{1,64}$", options: .regularExpression) != nil else { continue }
                props[k] = node(v as? [String: Any] ?? [:], defs, chain, &room)
            }
            if out["properties"] == nil || !props.isEmpty { out["properties"] = props }
            let have = out["properties"] as? [String: Any] ?? [:]
            var need: [String] = []
            for r in s["required"] as? [String] ?? [] where have[r] != nil && !need.contains(r) { need.append(r) }
            if !need.isEmpty { out["required"] = need }
            if let more = s["additionalProperties"] as? [String: Any], !more.isEmpty, have.isEmpty { notes.append("Any names, each with a value.") }
        }
        if type == "array", out["items"] == nil {
            out["items"] = node(s["items"] as? [String: Any] ?? ["type": "string"], defs, chain, &room)
        }
        for k in ["minimum", "maximum", "minItems", "maxItems"] where s[k] is NSNumber { out[k] = s[k] }
        if let d = s["default"], !(d is NSNull), !(d is [Any]), !(d is [String: Any]) { notes.append("Default: \(d)") }
        if let f = s["format"] as? String { notes.append("Format: \(f)") }
        if !notes.isEmpty { out["description"] = notes.joined(separator: ". ") }
        return out
    }
}
