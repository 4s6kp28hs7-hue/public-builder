import Foundation

// MARK: - Account OpenF1 dell'utente: serve solo per i dati in diretta
// Nome e password stanno nel Portachiavi e vanno solo a OpenF1. Il token dura un'ora e resta in memoria.

enum OpenF1Host {
    /// Solo nel simulatore: un finto OpenF1 sul Mac, per provare la diretta senza una gara in corso.
    static let test: String? = {
        #if targetEnvironment(simulator)
        return UserDefaults.standard.string(forKey: "finta-diretta")
        #else
        return nil
        #endif
    }()

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    static let rest = (test.map { "http://" + $0 } ?? "https://api.openf1.org") + "/v1"
    static let token = (test.map { "http://" + $0 } ?? "https://api.openf1.org") + "/token"
    static let socket = test.map { "ws://" + $0 + "/mqtt" } ?? "wss://mqtt.openf1.org:8084/mqtt"
}

actor OpenF1Account {
    static let shared = OpenF1Account()

    private struct Token {
        let text: String
        let until: Date
    }

    private struct Answer: Decodable {
        let access_token: String
        let expires_in: Double

        private enum Key: String, CodingKey { case access_token, expires_in }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            access_token = try c.decode(String.self, forKey: .access_token)
            // La guida lo mostra come testo: "3600"
            expires_in = (try? c.decode(Double.self, forKey: .expires_in))
                ?? (try? c.decode(String.self, forKey: .expires_in)).flatMap { Double($0) } ?? 3600
        }
    }

    private static let userKey = "openf1.user"
    private static let passwordKey = "openf1.password"

    private var token: Token?
    private var asking: Task<Token, Error>?
    private var failedAt = Date.distantPast                         // ultimo errore di rete chiedendo il token
    private var refused = false                                     // nome o password sbagliati: non si insiste

    nonisolated static var user: String? { OpenF1Host.test != nil ? "test" : KeyStore.read(userKey) }
    nonisolated static var isSet: Bool { user != nil }

    /// Salva solo dopo che OpenF1 ha accettato nome e password.
    func signIn(_ user: String, _ password: String) async throws {
        let t = try await Self.ask(user, password)
        guard KeyStore.write(user, Self.userKey), KeyStore.write(password, Self.passwordKey) else {
            KeyStore.delete(Self.userKey)
            throw APIError(message: "The Keychain did not accept the account.")
        }
        (token, refused, asking) = (t, false, nil)
    }

    func signOut() {
        KeyStore.delete(Self.userKey)
        KeyStore.delete(Self.passwordKey)
        asking?.cancel()
        (token, refused, asking) = (nil, false, nil)
    }

    /// L'utente ha premuto Retry: si riprova anche dopo un rifiuto.
    func retry() { (refused, failedAt) = (false, .distantPast) }

    /// nil senza account, o se è stato rifiutato. `patient: false`: per lo storico, che si scarica anche senza token,
    /// non si aspetta di nuovo una risposta che un attimo fa non è arrivata. Un token che scade tra meno di due minuti si cambia subito.
    func bearer(patient: Bool = true) async throws -> String? {
        guard let user = Self.user, !refused else { return nil }
        if let token, token.until.timeIntervalSinceNow > 120 { return token.text }
        if !patient, failedAt.timeIntervalSinceNow > -60 { return nil }
        if let asking { return try await asking.value.text }
        let password = OpenF1Host.test != nil ? "test" : KeyStore.read(Self.passwordKey) ?? ""
        let task = Task { try await Self.ask(user, password) }
        asking = task
        defer { if asking == task { asking = nil } }
        do {
            let t = try await task.value
            if asking == task { token = t }
            return t.text
        } catch let e as APIError {
            if asking == task { (refused, failedAt) = (e.message == Self.wrong, Date()) }
            throw e
        } catch {
            if asking == task { failedAt = Date() }
            throw error
        }
    }

    /// Il token è stato rifiutato: al prossimo giro se ne chiede uno nuovo.
    func drop(_ text: String) { if token?.text == text { token = nil } }

    static let wrong = "OpenF1 did not accept this name and password."

    private static func ask(_ user: String, _ password: String) async throws -> Token {
        func form(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
        guard let url = URL(string: OpenF1Host.token) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("username=\(form(user))&password=\(form(password))".utf8)
        let (data, response) = try await OpenF1Host.session.data(for: r, delegate: AIClient.still)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200:
            guard let a = try? JSONDecoder().decode(Answer.self, from: data) else {
                throw APIError(message: "OpenF1 answered in an unexpected way: no token.")
            }
            return Token(text: a.access_token, until: Date().addingTimeInterval(a.expires_in))
        case 400, 401: throw APIError(message: wrong)
        default: throw APIError(message: "OpenF1 sign-in failed (\(code)).")
        }
    }
}
