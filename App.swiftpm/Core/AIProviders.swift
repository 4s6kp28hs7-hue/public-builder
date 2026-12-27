import Foundation

// MARK: - Fornitori di IA: chi sono, dove stanno, che cosa accettano
// Fonti e limiti in docs/AI-FORNITORI.md. Nessun nome di modello qui, tranne il predefinito di Anthropic.

enum AIFormat { case messages, responses, chat }

enum AIProvider: String, CaseIterable, Identifiable {
    case anthropic, openai, gemini, xai, mistral, deepseek, openrouter, groq
    case ollama, lmstudio, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anthropic: return "Anthropic Claude"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .xai: return "xAI Grok"
        case .mistral: return "Mistral"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .groq: return "Groq"
        case .ollama: return "Ollama"
        case .lmstudio: return "LM Studio"
        case .custom: return "Indirizzo personalizzato"
        }
    }

    /// Chi riceve i dati, da scrivere nel consenso. nil: dipende dall'indirizzo.
    var receiver: String? {
        switch self {
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google"
        case .xai: return "xAI"
        case .mistral: return "Mistral AI"
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter, che li passa a chi ospita il modello scelto"
        case .groq: return "Groq"
        case .ollama, .lmstudio, .custom: return nil
        }
    }

    var format: AIFormat {
        switch self {
        case .anthropic: return .messages
        case .openai, .xai: return .responses
        default: return .chat
        }
    }

    /// Indirizzo fisso: la chiave va solo lì. nil: lo scrive l'utente.
    var fixedBase: String? {
        switch self {
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .xai: return "https://api.x.ai/v1"
        case .mistral: return "https://api.mistral.ai/v1"
        case .deepseek: return "https://api.deepseek.com"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .groq: return "https://api.groq.com/openai/v1"
        case .ollama, .lmstudio, .custom: return nil
        }
    }

    var hasOwnAddress: Bool { fixedBase == nil }
    var needsKey: Bool { fixedBase != nil }

    var addressHint: String {
        switch self {
        case .ollama: return "http://nome-del-mac.local:11434"
        case .lmstudio: return "http://nome-del-mac.local:1234"
        default: return "https://esempio.it/v1"
        }
    }

    /// Pagina dove si crea la chiave.
    var keyPage: String? {
        switch self {
        case .anthropic: return "platform.claude.com"
        case .openai: return "platform.openai.com"
        case .gemini: return "aistudio.google.com"
        case .xai: return "console.x.ai"
        case .mistral: return "console.mistral.ai"
        case .deepseek: return "platform.deepseek.com"
        case .openrouter: return "openrouter.ai"
        case .groq: return "console.groq.com"
        case .ollama, .lmstudio, .custom: return nil
        }
    }

    /// Dichiara un livello gratuito (docs/AI-FORNITORI.md). I limiti cambiano: qui nessun numero.
    var freeTier: Bool { [.gemini, .mistral, .openrouter, .groq].contains(self) }

    var note: String {
        switch self {
        case .anthropic: return "Si paga a consumo e non è compreso nell'abbonamento a Claude."
        case .openai: return "Si paga a consumo e non è compreso nell'abbonamento a ChatGPT."
        case .gemini: return "Dichiara un livello gratuito. Lì Google può usare ciò che invii per migliorare i suoi prodotti."
        case .xai, .deepseek: return "Si paga a consumo."
        case .mistral, .groq: return "Dichiara un livello gratuito con limiti che cambiano: controlla le condizioni sull'uso dei dati."
        case .openrouter: return "Una chiave per molti modelli. Alcuni sono gratuiti, con pochi messaggi al giorno e condizioni diverse sull'uso dei dati."
        case .ollama: return "Gira su un tuo computer nella stessa rete, senza costi. Va aperto alla rete con OLLAMA_HOST=0.0.0.0 e con un contesto più largo di quello di partenza (OLLAMA_CONTEXT_LENGTH=32768): con 4.096 token gli strumenti non ci stanno."
        case .lmstudio: return "Gira su un tuo computer nella stessa rete, senza costi. Avvia il server dalla scheda Developer, permetti l'accesso dalla rete e carica il modello con un contesto largo."
        case .custom: return "Un server che parla il formato Chat Completions, per esempio llama.cpp o vLLM. Senza cifratura (http) solo nella rete locale."
        }
    }

    static let defaultAnthropicModel = "claude-opus-5-6"
    var defaultModel: String { self == .anthropic ? Self.defaultAnthropicModel : "" }

    // MARK: Profilo per Chat Completions

    /// Campi del messaggio che questo fornitore vuole riavere. Ciò che sta dentro una chiamata si rimanda sempre.
    var returned: Set<String> {
        switch self {
        case .gemini: return ["extra_content"]
        case .deepseek: return ["reasoning_content"]
        case .openrouter: return ["reasoning", "reasoning_details"]
        case .groq, .ollama: return ["reasoning"]
        case .lmstudio, .custom: return ["reasoning", "reasoning_content", "extra_content"]
        default: return []
        }
    }

    /// DeepSeek vuole il campo in ogni messaggio del modello, anche vuoto.
    var alwaysReasoning: Bool { self == .deepseek }
}

// MARK: - Modelli

struct AIModel: Identifiable, Equatable {
    let id: String
    let name: String
    var tools: Bool?                    // nil: il fornitore non lo dice
    var created = 0.0

    /// Legge l'elenco nella forma di ciascun fornitore. nil: la risposta non è un elenco.
    static func list(_ data: Data, provider: AIProvider) -> [AIModel]? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = o["data"] as? [[String: Any]] ?? o["models"] as? [[String: Any]] else { return nil }
        var out: [AIModel] = []
        for m in rows {
            guard let r = row(m, provider), !out.contains(where: { $0.id == r.id }) else { continue }
            out.append(r)
        }
        // Anthropic li dà già in ordine; per gli altri prima i più recenti
        return provider == .anthropic ? out : out.enumerated().sorted {
            $0.element.created == $1.element.created ? $0.offset < $1.offset : $0.element.created > $1.element.created
        }.map { $0.element }
    }

    private static func row(_ m: [String: Any], _ provider: AIProvider) -> AIModel? {
        guard var id = m["id"] as? String ?? m["name"] as? String, !id.isEmpty else { return nil }
        let created = (m["created"] as? NSNumber)?.doubleValue ?? 0
        switch provider {
        case .anthropic:
            // Solo quelli con ragionamento adattivo: è ciò che chiediamo
            guard let caps = m["capabilities"] as? [String: Any],
                  let types = (caps["thinking"] as? [String: Any])?["types"] as? [String: Any],
                  (types["adaptive"] as? [String: Any])?["supported"] as? Bool == true else { return nil }
            return AIModel(id: id, name: m["display_name"] as? String ?? id, tools: true)
        case .mistral:
            let c = m["capabilities"] as? [String: Any]
            if c?["completion_chat"] as? Bool == false { return nil }
            return AIModel(id: id, name: id, tools: c?["function_calling"] as? Bool, created: created)
        case .openrouter:
            return AIModel(id: id, name: m["name"] as? String ?? id,
                           tools: (m["supported_parameters"] as? [String])?.contains("tools"), created: created)
        case .ollama:
            return AIModel(id: id, name: id, tools: (m["capabilities"] as? [String])?.contains("tools"), created: created)
        case .lmstudio:
            if m["type"] as? String == "embeddings" { return nil }
            // Gli altri li usano con un formato di ripiego: non è un no
            return AIModel(id: id, name: id, tools: (m["capabilities"] as? [String])?.contains("tool_use") == true ? true : nil, created: created)
        case .gemini:
            if id.hasPrefix("models/") { id.removeFirst(7) }
            return AIModel(id: id, name: id, created: created)
        default:
            return AIModel(id: id, name: m["name"] as? String ?? id, created: created)
        }
    }
}

// MARK: - Indirizzo: dove possono andare dati e chiave

struct ProviderEndpoint: Equatable {
    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    let provider: AIProvider
    let base: String                    // senza barra finale
    let origin: String                  // schema, nome e porta: la chiave salvata vale solo per questo
    let host: String

    /// `address` conta solo per i fornitori senza indirizzo fisso.
    init(_ provider: AIProvider, address: String? = nil) throws {
        self.provider = provider
        if let fixed = provider.fixedBase {
            guard let c = URLComponents(string: fixed), let h = c.host else { throw Problem(message: "Indirizzo non valido.") }
            (base, origin, host) = (fixed, "https://" + h, h)
            return
        }
        var text = (address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem(message: "Scrivi l'indirizzo del server.") }
        if !text.contains("://") {
            let name = URLComponents(string: "http://" + text)?.host ?? ""
            text = (Self.isLocal(name) ? "http://" : "https://") + text
        }
        guard let c = URLComponents(string: text), let scheme = c.scheme?.lowercased(), let h = c.host?.lowercased(), !h.isEmpty,
              scheme == "http" || scheme == "https" else { throw Problem(message: "Indirizzo non valido. Esempio: \(provider.addressHint)") }
        guard c.user == nil, c.password == nil, c.query == nil, c.fragment == nil else {
            throw Problem(message: "Nell'indirizzo vanno solo nome, porta e percorso. La chiave ha il suo campo.")
        }
        guard scheme == "https" || Self.isLocal(h) else {
            throw Problem(message: "Fuori dalla rete locale serve https: con http chiave e domande viaggerebbero in chiaro.")
        }
        var path = c.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { path = "/v1" }
        let name = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
        origin = scheme + "://" + name + (c.port.map { ":\($0)" } ?? "")
        base = origin + path
        host = h
    }

    var isLocal: Bool { provider.hasOwnAddress && Self.isLocal(host) }

    /// Il nome sotto cui la chiave sta nel Portachiavi. "anthropic" è quello di sempre.
    var account: String { provider.hasOwnAddress ? provider.rawValue + "|" + origin : provider.rawValue }

    var receiver: String { provider.receiver ?? (isLocal ? "il computer \(host) della tua rete" : host) }

    /// Nomi e indirizzi che non escono dalla rete di casa.
    static func isLocal(_ raw: String) -> Bool {
        let h = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h.contains(":") {
            let first = h.split(separator: "%")[0].split(separator: ":", omittingEmptySubsequences: false)[0]
            guard let n = Int(first, radix: 16) else { return h == "::1" }
            return n & 0xffc0 == 0xfe80 || n & 0xfe00 == 0xfc00
        }
        if h == "localhost" || (h.hasSuffix(".local") && h.count > 6) { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1 {
            // Un numero solo o 0x… è un indirizzo IP scritto in un altro modo, non il nome di un computer
            return h.first?.isLetter == true && h.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
        let n = parts.compactMap { p -> Int? in
            guard let v = Int(p), String(v) == p, (0...255).contains(v) else { return nil }
            return v
        }
        guard parts.count == 4, n.count == 4 else { return false }
        return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) || (n[0] == 172 && (16...31).contains(n[1])) || (n[0] == 169 && n[1] == 254)
    }
}

// MARK: - Errori: chiari, e mai con la chiave dentro

struct AIFailure: LocalizedError, Equatable {
    let status: Int
    let message: String
    var errorDescription: String? { message }

    static func from(status: Int, body: Data, endpoint: ProviderEndpoint, model: String, key: String?) -> AIFailure {
        let text = clean(Self.text(body), key: key)
        let tail = text.isEmpty ? "" : " Risposta: \(text)"
        if let m = known(text, model: model, local: endpoint.isLocal) { return .init(status: status, message: m + tail) }
        let who = endpoint.provider.title
        let message: String
        switch status {
        case 300..<400: message = "\(who) rimanda a un altro indirizzo: non lo seguo, per non mandare altrove chiave e domande."
        case 401: message = endpoint.provider.needsKey ? "La chiave non è valida o è stata revocata." : "Il server chiede una chiave valida."
        case 402: message = "Il credito presso \(who) è finito." + tail
        case 403: message = "La chiave non ha accesso a questo modello." + tail
        case 404: message = "\(who) non trova il modello o l'indirizzo: controlla la scelta." + tail
        case 429: message = "Troppe richieste o credito al limite: riprova tra un minuto." + tail
        case 500...: message = (endpoint.isLocal ? "Il server ha avuto un errore." : "Il servizio è sovraccarico: riprova tra poco.") + (endpoint.isLocal ? tail : "")
        default: message = text.isEmpty ? "Errore \(status) da \(who)." : text
        }
        return .init(status: status, message: message)
    }

    /// Un errore arrivato a risposta già iniziata.
    static func midway(_ text: String, endpoint: ProviderEndpoint, model: String, key: String?) -> AIFailure {
        let t = clean(text, key: key)
        if let m = known(t, model: model, local: endpoint.isLocal) { return .init(status: 0, message: "\(m) Risposta: \(t)") }
        return .init(status: 0, message: t.isEmpty ? "La risposta si è interrotta." : "La risposta si è interrotta: \(t)")
    }

    private static func known(_ text: String, model: String, local: Bool) -> String? {
        let t = text.lowercased()
        let no = ["not support", "unsupported", "no endpoints", "not available", "not enabled"].contains { t.contains($0) }
        if no, t.contains("tool") || t.contains("function call") {
            return "Il modello \(model) non può usare gli strumenti, che servono per leggere i dati: scegline un altro."
        }
        if t.contains("context"), ["length", "window", "exceed", "too long", "size"].contains(where: { t.contains($0) }) {
            return "I dati non stanno nella memoria del modello: apri una conversazione nuova" + (local ? " o avvialo con un contesto più largo." : ".")
        }
        return nil
    }

    /// Ogni fornitore scrive gli errori a modo suo.
    static func text(_ body: Data) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed) else { return "" }
        return find(o) ?? ""
    }

    static func find(_ any: Any?) -> String? {
        if let s = any as? String { return s.isEmpty ? nil : s }
        if let l = any as? [Any] { return l.lazy.compactMap { find($0) }.first }
        guard let d = any as? [String: Any] else { return nil }
        for k in ["error", "message", "detail", "msg"] { if let s = find(d[k]) { return s } }
        return nil
    }

    /// Toglie la chiave e tutto ciò che le somiglia: alcuni servizi la ripetono, anche a pezzi.
    static func clean(_ text: String, key: String?) -> String {
        var t = text
        if let key, key.count > 3 { t = t.replacingOccurrences(of: key, with: "•••") }
        t = t.replacingOccurrences(of: #"\b((sk|gsk|xai|pk|rk)[-_]|AIza)[^\s"',;)]{5,}"#, with: "•••", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)bearer\s+\S+"#, with: "•••", options: .regularExpression)
        t = t.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return t.count > 300 ? String(t.prefix(300)) + "…" : t
    }
}
