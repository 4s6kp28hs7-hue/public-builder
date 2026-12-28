import Foundation

// MARK: - Giri neutralizzati, dai messaggi della direzione gara

struct NeutralPhase: Equatable {
    enum Kind: String {
        case safetyCar = "SC", virtual = "VSC", red = "Bandiera rossa"

        /// Ciò che si mostra.
        var title: String { self == .red ? "Red flag" : rawValue }
    }
    let kind: Kind
    let first: Int                      // giri
    let last: Int
}

enum NeutralPhases {
    /// `messages` in ordine di tempo, con il giro del primo in quel momento.
    static func find(_ messages: [(lap: Int, text: String)], lastLap: Int) -> [NeutralPhase] {
        var out: [NeutralPhase] = []
        var open: (kind: NeutralPhase.Kind, lap: Int)?
        func close(_ lap: Int) {
            if let o = open { out.append(NeutralPhase(kind: o.kind, first: o.lap, last: max(lap, o.lap))) }
            open = nil
        }
        for m in messages {
            let t = m.text.uppercased()
            if t.hasPrefix("RED FLAG") {        // non "CHEQUERED FLAG", né "… RED FLAG INFRINGEMENT"
                close(m.lap)
                open = (.red, m.lap)
            } else if t.contains("VIRTUAL SAFETY CAR DEPLOYED") || t.hasPrefix("VSC DEPLOYED") {
                close(m.lap)
                open = (.virtual, m.lap)
            } else if t.contains("SAFETY CAR DEPLOYED") {
                close(m.lap)
                open = (.safetyCar, m.lap)
            } else if t.contains("SAFETY CAR IN THIS LAP") || t.contains("SAFETY CAR ENDING") || t.hasPrefix("VSC ENDING") {
                close(m.lap)
            } else if open?.kind == .red, t.contains("RESUME") || t.contains("STANDING START") || t.contains("ROLLING START") {
                close(m.lap)
            }
        }
        close(lastLap)
        return out
    }
}
