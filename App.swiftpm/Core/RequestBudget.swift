import Foundation

// MARK: - Limiti di richiesta di una fonte
// OpenF1 gratuito: 3 richieste al secondo e 30 al minuto. Le pause fisse di prima non garantivano il
// limite al minuto (da lì i 429). Puro: l'ora si passa da fuori, così si prova senza aspettare.

struct RequestBudget {
    struct Window { let seconds: Double; let limit: Int }

    static let openF1Free = RequestBudget(windows: [Window(seconds: 1, limit: 3), Window(seconds: 60, limit: 30)])
    /// Con l'account: openf1.org, 28 dicembre 2026.
    static let openF1Paid = RequestBudget(windows: [Window(seconds: 1, limit: 6), Window(seconds: 60, limit: 60)])

    private(set) var windows: [Window]
    private var sent: [Double] = []

    init(windows: [Window]) { self.windows = windows }

    /// Cambia i limiti senza dimenticare le richieste già fatte.
    mutating func change(to other: RequestBudget) { windows = other.windows }

    /// Prenota la prossima richiesta e dice quando può partire (>= now).
    /// `now` non deve tornare indietro: usare un orologio monotono, non l'ora del sistema.
    mutating func reserve(now: Double) -> Double {
        var at = max(now, sent.last ?? now)
        for w in windows where sent.count >= w.limit {
            at = max(at, sent[sent.count - w.limit] + w.seconds)
        }
        sent.append(at)
        let keep = windows.map { $0.limit }.max() ?? 0
        if sent.count > keep { sent.removeFirst(sent.count - keep) }
        return at
    }
}
