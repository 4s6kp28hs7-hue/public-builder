import Foundation

// MARK: - Dati in diretta: messaggi e risposte REST in un solo elenco
// All'apertura si scarica ciò che è già successo (REST), poi arrivano i messaggi. Un messaggio può correggere una riga:
// stessa `_key`, vale l'`_id` più alto. Le righe REST non hanno `_key`: si riconoscono dai campi che le identificano.
// Ne escono gli stessi JSON del replay, così registro, classifica e pannelli non sanno se la gara è in corso.

struct LiveFeed {
    /// Le raccolte che formano il registro, con i campi che identificano una riga.
    static let fields: [String: [String]] = [
        "drivers": ["driver_number"], "laps": ["driver_number", "lap_number"], "stints": ["driver_number", "stint_number"],
        "pit": ["driver_number", "lap_number"], "position": ["date", "driver_number"], "intervals": ["date", "driver_number"],
        "race_control": ["date", "message"], "weather": ["date"], "team_radio": ["date", "driver_number"],
        "overtakes": ["date", "overtaking_driver_number", "overtaken_driver_number"],
    ]

    private struct Row {
        var bytes: Data
        var id: Double
        var arrived: Double
    }

    private struct Table {
        var rows: [Row] = []
        var byKey: [String: Int] = [:]          // `_key` del messaggio
        var byName: [String: Int] = [:]         // campi che identificano la riga
        var text = Data([91])
        var written = 0                         // righe già in `text`

        mutating func put(_ row: Row, at i: Int) {
            rows[i] = row
            if i < written { (text, written) = (Data([91]), 0) }
        }

        mutating func json() -> Data {
            for r in rows[written...] {
                if text.count > 1 { text.append(44) }
                text.append(r.bytes)
            }
            written = rows.count
            return text + [93]
        }
    }

    let session: Int
    private var tables: [String: Table] = [:]
    private(set) var version = 0                // cambia quando cambia una riga

    init(session: Int) { self.session = session }

    /// Un messaggio: un oggetto, o un elenco. Le righe di un'altra sessione non contano.
    mutating func receive(_ collection: String, _ payload: Data, at arrived: Double) throws {
        try take(collection, Self.list(payload), arrived: arrived, asked: nil)
    }

    /// Una risposta REST chiesta all'istante `asked`: più nuova di ciò che era arrivato prima, più vecchia del resto.
    mutating func fill(_ collection: String, _ data: Data, asked: Double) throws {
        try take(collection, data, arrived: asked, asked: asked)
    }

    /// nil: raccolta mai arrivata, diversa da un elenco vuoto.
    mutating func json(_ collection: String) -> Data? { tables[collection]?.json() }

    static func list(_ payload: Data) -> Data {
        payload.first { $0 > 32 } == 123 ? Data([91]) + payload + [93] : payload
    }

    private mutating func take(_ collection: String, _ data: Data, arrived: Double, asked: Double?) throws {
        guard let names = Self.fields[collection] else { return }
        var t = tables[collection] ?? Table()
        tables[collection] = nil                            // così la tabella non si copia
        defer { tables[collection] = t }
        var changed = false
        try FeedRows.read(data, ["session_key", "_key", "_id"] + names) { r in
            if let s = r.int(0), s != session { return }
            let key = r.text(1)
            let id = r.number(2) ?? 0
            let name = names.indices.map { i -> String in
                if names[i] == "date" { return r.date(i + 3).map { String(Int(($0 * 1000).rounded())) } ?? "" }
                return r.int(i + 3).map(String.init) ?? r.text(i + 3) ?? ""
            }.joined(separator: "|")
            let row = Row(bytes: r.raw, id: id, arrived: arrived)
            if let i = key.flatMap({ t.byKey[$0] }) ?? t.byName[name] {
                let old = t.rows[i]
                let newer = asked == nil ? id >= old.id : old.arrived < arrived
                if let key { t.byKey[key] = i }
                guard newer, old.bytes != row.bytes else { return }
                t.put(row, at: i)
                t.byName[name] = i
            } else {
                t.rows.append(row)
                if let key { t.byKey[key] = t.rows.count - 1 }
                t.byName[name] = t.rows.count - 1
            }
            changed = true
        }
        if changed { version += 1 }
    }
}

/// Quanto indietro stanno i dati rispetto all'orologio di questo dispositivo. Un orologio sbagliato si compensa da solo.
struct LiveDelay {
    static let window = 30.0                    // s di letture da ricordare
    static let margin = 0.5                     // s: così la lettura dopo è quasi sempre già arrivata

    private var seen: [(at: Double, delay: Double)] = []

    mutating func add(date: Double, arrived: Double) {
        if let last = seen.last, arrived - last.at < 0.2 {         // basta il più lento di ogni gruppo
            seen[seen.count - 1].delay = max(last.delay, arrived - date)
        } else {
            seen.append((arrived, arrived - date))
        }
        seen.removeAll { $0.at < arrived - Self.window }
    }

    /// Il ritardo che copre 9 letture su 10; nil finché non è arrivato nulla.
    var value: Double? {
        guard !seen.isEmpty else { return nil }
        let v = seen.map { $0.delay }.sorted()
        return v[min(v.count - 1, v.count * 9 / 10)]
    }

    /// L'ultimo istante della sessione di cui si sa tutto. Se i dati si fermano non va oltre l'ultima lettura.
    func edge(_ wall: Double) -> Double? {
        guard let value, let last = seen.last else { return nil }
        return min(wall, last.at + 1) - value - Self.margin
    }

    /// Secondi senza ricevere nulla.
    func silence(_ wall: Double) -> Double? { seen.last.map { max(0, wall - $0.at) } }
}

/// OpenF1 chiude i dati, anche storici, da mezz'ora prima a mezz'ora dopo ogni sessione: in quel tempo serve un account.
enum LiveWindow {
    static let around = 1800.0                  // s

    static func contains(_ now: Double, start: Double?, end: Double?) -> Bool {
        guard let start else { return false }
        return now >= start - around && now <= (end ?? start + 4 * 3600) + around
    }
}
