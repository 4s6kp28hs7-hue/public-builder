import Foundation

// MARK: - Che cosa si sta studiando
// Il giro secco, la qualifica, la gara e il replay sono lavori diversi: la barra in alto ne mostra uno per volta, con i suoi fogli.
// Il modo appartiene al foglio e si decide quando nasce: aggiungere un pannello non lo sposta sotto gli occhi.

enum WorkMode: String, Codable, CaseIterable {
    case lap, qualifying, race, replay
    case any                                    // meteo, direzione gara: il foglio si vede in tutti i modi

    static let main: [WorkMode] = [.lap, .qualifying, .race, .replay]

    var title: String {
        switch self {
        case .lap: return "Single lap"
        case .qualifying: return "Qualifying"
        case .race: return "Race"
        case .replay: return "Replay"
        case .any: return "All"
        }
    }

    /// Il primo pannello di un foglio nuovo.
    var starter: PaneKind {
        switch self {
        case .lap, .any: return .tracce
        case .qualifying: return .qualifica
        case .race: return .distacchi
        case .replay: return .classifica
        }
    }

    /// Il modo più presente tra i pannelli; a parità il primo che compare, `any` se nessuno ne ha uno.
    static func of(_ kinds: [PaneKind]) -> WorkMode {
        var count: [WorkMode: Int] = [:]
        for k in kinds { if let m = k.mode { count[m, default: 0] += 1 } }
        guard let top = count.values.max() else { return .any }
        return kinds.compactMap { $0.mode }.first { count[$0] == top } ?? .any
    }
}

extension PaneKind {
    /// Nil: serve in ogni sessione.
    var mode: WorkMode? {
        switch self {
        case .tracce, .mappa, .valori, .dispersione, .istogramma, .confronto, .curve, .energia, .sintesi, .spinta: return .lap
        case .qualifica, .settori, .aero: return .qualifying
        case .distacchi, .soste, .ritmo, .gomme, .passo: return .race
        case .classifica, .auto, .cerchio, .cronaca, .telemetria: return .replay
        case .giri, .andamento, .velocita, .previsione, .contesto: return nil
        }
    }
}
