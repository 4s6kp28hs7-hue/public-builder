import Foundation
import CryptoKit
import Network

// MARK: - Signing in to a remote MCP server (OAuth 2.1 with PKCE), 27 Dec
// 1. the server says who gives the access (Protected Resource Metadata), and that one says its addresses
// 2. Idle Pro introduces itself (Dynamic Client Registration), or uses the Client ID written by the user
// 3. the page of the login opens in the browser of iPadOS: Idle Pro never sees the password
// 4. the page comes back to http://127.0.0.1:<port>/callback, which only this app is listening to
// The tokens are in the Keychain. Only Foundation, CryptoKit and Network: tools/mcp_test tries steps 1 and 2.

struct MCPTokens: Codable, Sendable {
    var access: String
    var refresh: String?
    var expires: Date?
    var scope: String
    var client: MCPOAuth.Client
    var tokenURL: String
    var resource: String

    // a minute early, so it doesn't end on the way
    var isOld: Bool { expires.map { $0.timeIntervalSinceNow < 60 } ?? false }
}

enum MCPOAuth {
    static let port: UInt16 = 41703
    static func redirect(_ port: UInt16) -> String { "http://127.0.0.1:\(port)/callback" }

    struct Client: Codable, Equatable, Sendable {
        var id: String
        var secret: String?
        var method: String                   // none, client_secret_post, client_secret_basic
        var issuer: String                   // who gave it: it is never used with another one
        var redirect: String
    }

    struct Plan: Sendable {
        var issuer: String
        var authorize: URL
        var token: URL
        var register: URL?
        var scope: String
        var resource: String
        var sendsIssuer: Bool
    }

    // MARK: Who gives the access

    static func plan(_ server: URL, challenge: String) async throws -> Plan {
        let origin = root(server)
        var meta: [String: Any] = [:]
        var places: [URL] = []
        if let s = parameter("resource_metadata", challenge), let u = URL(string: s), safe(u) { places.append(u) }
        let path = server.path == "/" ? "" : server.path
        if !path.isEmpty, let u = URL(string: origin + "/.well-known/oauth-protected-resource" + path) { places.append(u) }
        if let u = URL(string: origin + "/.well-known/oauth-protected-resource") { places.append(u) }
        for u in places {
            if let o = await json(u), o["resource"] != nil || o["authorization_servers"] != nil { meta = o; break }
        }
        // the resource must be this server, or the token could be used elsewhere
        var resource = canonical(server)
        if let r = meta["resource"] as? String {
            guard let u = URL(string: r), MCPAddress.sameHost(u, server), (server.path + "/").hasPrefix(u.path == "/" || u.path.isEmpty ? "/" : u.path + (u.path.hasSuffix("/") ? "" : "/")) else {
                throw MCPProblem(.server, "The sign-in of this server is for another address, so it wasn't opened.")
            }
            resource = r
        }
        // before June 2025 the server gave the access itself
        let issuer = (meta["authorization_servers"] as? [String])?.first ?? origin
        guard let iu = URL(string: issuer), safe(iu) else { throw MCPProblem(.server, "This server has no sign-in Idle Pro can use.") }
        guard let a = await metadata(iu, issuer) else { throw MCPProblem(.server, "This server has no sign-in Idle Pro can use. If it gives you a token, write it here.") }
        guard let au = (a["authorization_endpoint"] as? String).flatMap(URL.init), let tu = (a["token_endpoint"] as? String).flatMap(URL.init), safe(au), safe(tu) else {
            throw MCPProblem(.server, "The sign-in of this server isn't complete.")
        }
        guard (a["code_challenge_methods_supported"] as? [String] ?? []).contains("S256") else {
            throw MCPProblem(.server, "The sign-in of this server isn't safe enough (it has no PKCE), so it wasn't opened.")
        }
        var scopes = (parameter("scope", challenge) ?? (meta["scopes_supported"] as? [String])?.joined(separator: " ") ?? "")
            .split(separator: " ").map(String.init)
        if (a["scopes_supported"] as? [String] ?? []).contains("offline_access"), !scopes.isEmpty, !scopes.contains("offline_access") { scopes.append("offline_access") }
        return Plan(issuer: a["issuer"] as? String ?? issuer, authorize: au, token: tu,
                    register: (a["registration_endpoint"] as? String).flatMap(URL.init).flatMap { safe($0) ? $0 : nil },
                    scope: scopes.joined(separator: " "), resource: resource,
                    sendsIssuer: a["authorization_response_iss_parameter_supported"] as? Bool ?? false)
    }

    private static func metadata(_ u: URL, _ issuer: String) async -> [String: Any]? {
        let o = root(u)
        var path = u.path
        while path.hasSuffix("/") { path.removeLast() }
        var list = [o + "/.well-known/oauth-authorization-server" + path, o + "/.well-known/openid-configuration" + path]
        if !path.isEmpty { list.append(o + path + "/.well-known/openid-configuration") }
        func bare(_ s: String) -> String { s.hasSuffix("/") ? String(s.dropLast()) : s }
        for s in list {
            // the document has to be of the one that was asked
            if let x = URL(string: s), let m = await json(x), bare(m["issuer"] as? String ?? "") == bare(issuer) { return m }
        }
        return nil
    }

    // MARK: Introducing Idle Pro

    static func register(_ p: Plan, redirect: String) async throws -> Client {
        guard let u = p.register else {
            throw MCPProblem(.server, "This server accepts only apps it knows: create a Client ID in its settings and write it here.")
        }
        var body: [String: Any] = ["client_name": "Idle Pro", "redirect_uris": [redirect], "grant_types": ["authorization_code", "refresh_token"],
                                   "response_types": ["code"], "token_endpoint_auth_method": "none", "application_type": "native"]
        if !p.scope.isEmpty { body["scope"] = p.scope }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (o, status) = try await ask(req)
        guard (200...299).contains(status), let id = o["client_id"] as? String, !id.isEmpty else {
            throw MCPProblem(.server, "The server didn't accept Idle Pro" + said(o) + ".", status: status)
        }
        let secret = o["client_secret"] as? String
        let method = o["token_endpoint_auth_method"] as? String ?? (secret == nil ? "none" : "client_secret_basic")
        return Client(id: id, secret: secret, method: method, issuer: p.issuer, redirect: redirect)
    }

    // MARK: The page, and its answer

    struct Page: Sendable {
        let url: URL
        let state: String
        let verifier: String
    }

    static func page(_ p: Plan, _ c: Client) throws -> Page {
        let verifier = random(48)
        let state = random(24)
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var items = [("response_type", "code"), ("client_id", c.id), ("redirect_uri", c.redirect), ("state", state),
                     ("code_challenge", challenge), ("code_challenge_method", "S256"), ("resource", p.resource)]
        if !p.scope.isEmpty { items.append(("scope", p.scope)) }
        var u = p.authorize.absoluteString
        if let h = u.firstIndex(of: "#") { u = String(u[..<h]) }
        u += (u.contains("?") ? "&" : "?") + form(items)
        guard let url = URL(string: u) else { throw MCPProblem(.server, "The sign-in page can't be opened.") }
        return Page(url: url, state: state, verifier: verifier)
    }

    // answer: what came back to /callback
    static func finish(_ p: Plan, _ c: Client, _ page: Page, _ answer: [String: String]) async throws -> MCPTokens {
        // the answer has to be for this question, and from the one that was asked
        guard answer["state"] == page.state else { throw MCPProblem(.server, "The answer of the sign-in wasn't for Idle Pro. Try again.") }
        if let i = answer["iss"] {
            guard i == p.issuer else { throw MCPProblem(.server, "The answer of the sign-in came from another server. Try again.") }
        } else if p.sendsIssuer {
            throw MCPProblem(.server, "The answer of the sign-in doesn't say who sent it. Try again.")
        }
        if let e = answer["error"] {
            throw MCPProblem(.server, e == "access_denied" ? "The access wasn't given." : "The sign-in didn't work: " + (answer["error_description"] ?? e))
        }
        guard let code = answer["code"], !code.isEmpty else { throw MCPProblem(.server, "The sign-in didn't give an answer.") }
        return try await token([("grant_type", "authorization_code"), ("code", code), ("redirect_uri", c.redirect), ("code_verifier", page.verifier)],
                               c, p.token, p.resource, p.scope, nil)
    }

    static func renew(_ t: MCPTokens) async throws -> MCPTokens {
        guard let r = t.refresh, let u = URL(string: t.tokenURL) else { throw MCPProblem(.signIn(""), "Sign in again.") }
        return try await token([("grant_type", "refresh_token"), ("refresh_token", r)], t.client, u, t.resource, t.scope, r)
    }

    private static func token(_ fields: [(String, String)], _ c: Client, _ u: URL, _ resource: String, _ scope: String, _ old: String?) async throws -> MCPTokens {
        var items = fields + [("resource", resource)]
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let s = c.secret, c.method == "client_secret_basic" {
            req.setValue("Basic " + Data((escape(c.id) + ":" + escape(s)).utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        } else {
            items.append(("client_id", c.id))
            if let s = c.secret, c.method != "none" { items.append(("client_secret", s)) }
        }
        req.httpBody = Data(form(items).utf8)
        let (o, status) = try await ask(req)
        guard (200...299).contains(status), let a = o["access_token"] as? String, !a.isEmpty else {
            // refused: the sign-in has to be done again. A server that is down is another thing
            throw MCPProblem((400...499).contains(status) ? .signIn("") : .network, "The server didn't give the access" + said(o) + ".", status: status)
        }
        let life = (o["expires_in"] as? NSNumber)?.doubleValue ?? (o["expires_in"] as? String).flatMap(Double.init)
        return MCPTokens(access: a, refresh: o["refresh_token"] as? String ?? old, expires: life.map { Date().addingTimeInterval($0) },
                         scope: o["scope"] as? String ?? scope, client: c, tokenURL: u.absoluteString, resource: resource)
    }

    // MARK: Small things

    // the scopes it had and the ones the server asks for now
    static func scopes(_ had: String, _ challenge: String) -> String {
        var out = had.split(separator: " ").map(String.init)
        for s in (parameter("scope", challenge) ?? "").split(separator: " ").map(String.init) where !out.contains(s) { out.append(s) }
        return out.joined(separator: " ")
    }

    // name="value" (or name=value) in WWW-Authenticate
    static func parameter(_ name: String, _ header: String) -> String? {
        let p = "(?:^|[\\s,])" + NSRegularExpression.escapedPattern(for: name) + "\\s*=\\s*(?:\"([^\"]*)\"|([^\\s,]+))"
        guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
              let m = re.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else { return nil }
        for i in 1...2 { if let r = Range(m.range(at: i), in: header) { return String(header[r]) } }
        return nil
    }

    static func root(_ u: URL) -> String {
        (u.scheme ?? "https") + "://" + (u.host.map { $0.contains(":") ? "[\($0)]" : $0 } ?? "") + (u.port.map { ":\($0)" } ?? "")
    }

    private static func canonical(_ u: URL) -> String { root(u) + (u.path == "/" ? "" : u.path) }

    private static func safe(_ u: URL) -> Bool {
        u.scheme?.lowercased() == "https" || (u.scheme?.lowercased() == "http" && MCPAddress.isLocal(u.host ?? ""))
    }

    private static func said(_ o: [String: Any]) -> String {
        let t = o["error_description"] as? String ?? o["error"] as? String ?? o["message"] as? String ?? ""
        return t.isEmpty ? "" : ": " + String(t.prefix(200)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 40
        return URLSession(configuration: c)
    }()

    private static func json(_ u: URL) async -> [String: Any]? {
        var req = URLRequest(url: u)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(MCPClient.modern, forHTTPHeaderField: "MCP-Protocol-Version")
        guard let (d, r) = try? await session.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 500_000 else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    }

    // with a code or a secret in it: no redirects
    private static func ask(_ req: URLRequest) async throws -> ([String: Any], Int) {
        do {
            let (d, r) = try await session.data(for: req, delegate: MCPNoRedirect())
            return ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:], (r as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw MCPProblem(.network, "The sign-in server doesn't answer: " + error.localizedDescription)
        }
    }

    private static func random(_ n: Int) -> String {
        base64URL(SymmetricKey(size: SymmetricKeySize(bitCount: n * 8)).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? s
    }

    private static func form(_ items: [(String, String)]) -> String { items.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&") }
}

// MARK: - The page that comes back: a tiny web server on 127.0.0.1, open only during the sign-in

final class MCPCallback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "idle.mcp.callback")
    private var listener: NWListener?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    private final class Once: @unchecked Sendable { var done = false }        // only on the queue

    // the port it listens to: the usual one, or a free one if another app has it
    func start() async throws -> UInt16 {
        if let p = try? await listen(MCPOAuth.port) { return p }
        return try await listen(0)
    }

    private func listen(_ port: UInt16) async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // only this iPad can reach it
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        return try await withCheckedThrowingContinuation { c in
            let once = Once()
            l.stateUpdateHandler = { [weak self] s in
                guard !once.done else { return }
                switch s {
                case .ready:
                    once.done = true
                    self?.listener = l
                    c.resume(returning: l.port?.rawValue ?? port)
                case .failed(let e):
                    once.done = true
                    l.cancel()
                    c.resume(throwing: e)
                case .waiting(let e):
                    once.done = true
                    l.cancel()
                    c.resume(throwing: e)
                default: break
                }
            }
            l.start(queue: queue)
        }
    }

    func wait() async throws -> [String: String] {
        try await withCheckedThrowingContinuation { c in
            queue.async {
                if let r = self.result { c.resume(with: r) } else { self.waiting = c }
            }
        }
    }

    // the user closed the page, or it took too long
    func stop(_ e: MCPProblem? = nil) {
        queue.async {
            self.end(.failure(e ?? MCPProblem(.stopped, "The sign-in was closed.")))
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func end(_ r: Result<[String: String], Error>) {
        guard result == nil else { return }
        result = r
        waiting?.resume(with: r)
        waiting = nil
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, over, e in
            guard let self = self else { c.cancel(); return }
            let all = had + (d ?? Data())
            let text = String(decoding: all, as: UTF8.self)
            guard let line = text.range(of: "\r\n") else {
                if over || e != nil || all.count > 32_768 { c.cancel() } else { self.read(c, all) }
                return
            }
            let words = text[..<line.lowerBound].split(separator: " ")
            guard words.count >= 2, words[0] == "GET", let u = URLComponents(string: "http://127.0.0.1" + words[1]), u.path == "/callback" else {
                self.answer(c, "404 Not Found", "")
                return
            }
            // "+" is a space in a form
            var q: [String: String] = [:]
            for i in URLComponents(string: "http://a/?" + (u.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%20"))?.queryItems ?? [] { q[i.name] = i.value ?? "" }
            self.answer(c, "200 OK", "You can go back to Idle Pro.")
            self.end(.success(q))
        }
    }

    private func answer(_ c: NWConnection, _ status: String, _ text: String) {
        let page = "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width\"><title>Idle Pro</title></head>"
            + "<body style=\"background:#1f1f1f;color:#ccc;font:17px -apple-system;text-align:center;padding-top:30vh\">\(text)</body></html>"
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        c.send(content: Data((head + page).utf8), completion: .contentProcessed { _ in c.cancel() })
    }
}
