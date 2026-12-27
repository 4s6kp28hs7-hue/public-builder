import Foundation
import Security

// MARK: - Le chiavi dell'utente, solo nel Portachiavi
// Una per fornitore. Per gli indirizzi scritti dall'utente il nome contiene l'indirizzo: cambiandolo, la chiave non lo segue.

enum KeyStore {
    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "telemetria.ia", kSecAttrAccount as String: account]
    }

    static func read(_ account: String) -> String? {
        var q = base(account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func write(_ value: String, _ account: String) -> Bool {
        delete(account)
        var q = base(account)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) { SecItemDelete(base(account) as CFDictionary) }
}

// MARK: - Rete
// Le richieste e la lettura delle risposte stanno in Core (ModelTurn, ChatStream, ResponsesStream, ClaudeStream).

enum AIClient {
    /// Un rimando porterebbe altrove chiave e domande: non si segue mai.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        // Nome scritto per esteso: se la firma cambiasse, il metodo smetterebbe di essere chiamato senza avvisare
        @objc(URLSession:task:willPerformHTTPRedirection:newRequest:completionHandler:)
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    /// Niente cache né cookie su disco.
    private static let session = URLSession(configuration: .ephemeral)
    private static let still = NoRedirects()

    private static func request(_ c: AICall, timeout: Double) throws -> URLRequest {
        var r = URLRequest(url: c.url, timeoutInterval: timeout)
        for (k, v) in c.headers { r.setValue(v, forHTTPHeaderField: k) }
        if let body = try c.data() {
            r.httpMethod = "POST"
            r.httpBody = body
        }
        return r
    }

    /// I modelli che si possono usare qui, letti dal fornitore: i nomi cambiano.
    static func models(_ e: ProviderEndpoint, key: String?) async throws -> [AIModel] {
        var failure: Error = AIFailure(status: 0, message: "\(e.provider.title) non ha dato un elenco di modelli leggibile.")
        for c in e.modelCalls(key: key) {
            do {
                let (data, response) = try await session.data(for: request(c, timeout: 30), delegate: still)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    failure = AIFailure.from(status: status, body: data, endpoint: e, model: "", key: key)
                    continue
                }
                guard let all = AIModel.list(data, provider: e.provider) else { continue }
                let usable = all.filter { $0.tools != false }
                if usable.isEmpty {
                    throw AIFailure(status: 0, message: all.isEmpty ? "\(e.provider.title) non ha modelli disponibili."
                                    : "Nessun modello di \(e.provider.title) può usare gli strumenti, che servono per leggere i dati.")
                }
                return usable
            } catch let error as URLError {
                throw readable(error, e)            // il server non risponde: inutile provare l'altro indirizzo
            }
        }
        throw failure
    }

    static func stream(_ e: ProviderEndpoint, key: String?, model: String, system: String, tools: [ToolDefinition], history: [[String: Any]],
                       timeout: Double = 300, onEvent: @MainActor (ClaudeStream.Event) -> Void) async throws -> ModelTurn {
        do {
            do {
                return try await once(e, key, model, system, tools, history, true, timeout, onEvent)
            } catch let f as AIFailure where e.provider.format == .responses && f.status == 400 && f.message.lowercased().contains("encrypted") {
                // I modelli che non ragionano non accettano la richiesta del ragionamento cifrato
                return try await once(e, key, model, system, tools, history, false, timeout, onEvent)
            }
        } catch let error as URLError {
            throw readable(error, e)
        } catch let error as ClaudeStream.Failure {
            throw AIFailure.midway(error.message, endpoint: e, model: model, key: key)
        }
    }

    private static func once(_ e: ProviderEndpoint, _ key: String?, _ model: String, _ system: String, _ tools: [ToolDefinition],
                             _ history: [[String: Any]], _ encrypted: Bool, _ timeout: Double,
                             _ onEvent: @MainActor (ClaudeStream.Event) -> Void) async throws -> ModelTurn {
        guard let c = e.ask(key: key, model: model, system: system, tools: tools, history: history, encrypted: encrypted) else {
            throw AIFailure(status: 0, message: "Indirizzo non valido.")
        }
        let (bytes, response) = try await session.bytes(for: request(c, timeout: timeout), delegate: still)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            var data = Data()
            for try await b in bytes.prefix(20_000) { data.append(b) }
            throw AIFailure.from(status: status, body: data, endpoint: e, model: model, key: key)
        }
        var reader: any ModelReader = e.reader()
        for try await line in bytes.lines {
            if let event = try reader.feed(line) { await onEvent(event) }
            if reader.finished { break }
        }
        try Task.checkCancellation()
        guard reader.complete else { throw AIFailure(status: 0, message: "La risposta si è interrotta a metà.") }
        return reader.turn
    }

    private static func readable(_ error: URLError, _ e: ProviderEndpoint) -> Error {
        if error.code == .cancelled { return CancellationError() }
        if e.isLocal {
            return AIFailure(status: 0, message: "\(e.host) non risponde. Controlla che il server sia acceso e aperto alla rete, che i due dispositivi siano sulla stessa rete e che l'app abbia il permesso “Rete locale” nelle Impostazioni; se il permesso è stato chiesto adesso, riprova.")
        }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost: return AIFailure(status: 0, message: "Non c'è connessione a internet.")
        case .timedOut: return AIFailure(status: 0, message: "\(e.provider.title) non risponde: riprova tra poco.")
        default: return AIFailure(status: 0, message: "\(e.provider.title) non è raggiungibile. \(AIFailure.clean(error.localizedDescription, key: nil))")
        }
    }
}
