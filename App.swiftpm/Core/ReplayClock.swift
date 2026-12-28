import Foundation

// MARK: - Orologio del replay
// Traduce l'ora di sistema (`wall`, in secondi, data da fuori) nell'istante della sessione. Non legge mai l'ora da sé.

struct ReplayClock: Equatable {
    static let rates: [Double] = [0.5, 1, 2, 5, 10, 30]

    private(set) var range: ClosedRange<Double>
    private(set) var playing = false
    private(set) var rate = 1.0
    private var anchor: Double          // istante della sessione...
    private var anchorWall = 0.0        // ...a questa ora di sistema

    init(range: ClosedRange<Double>, at: Double) {
        self.range = range
        anchor = Self.clamp(at, range)
    }

    /// Fermo ai bordi. Se l'ora di sistema torna indietro, la sessione aspetta.
    func now(_ wall: Double) -> Double {
        guard playing else { return anchor }
        return Self.clamp(anchor + max(wall - anchorWall, 0) * rate, range)
    }

    mutating func play(_ wall: Double) {
        guard !playing else { return }
        anchorWall = wall
        playing = true
    }

    mutating func pause(_ wall: Double) {
        anchor = now(wall)
        playing = false
    }

    mutating func seek(to t: Double, _ wall: Double) {
        anchor = Self.clamp(t, range)
        anchorWall = wall
    }

    /// In diretta la sessione si allunga. Non si accorcia mai: ciò che si è visto resta raggiungibile.
    /// L'istante corrente non si muove: chi era fermo al bordo riparte da lì, senza saltare.
    mutating func extend(to end: Double, _ wall: Double) {
        guard end.isFinite, end > range.upperBound else { return }
        let t = now(wall)
        range = range.lowerBound...end
        anchor = t
        anchorWall = wall
    }

    /// Vale qualsiasi velocità positiva; le altre sono ignorate.
    mutating func setRate(_ r: Double, _ wall: Double) {
        guard r > 0, r.isFinite else { return }
        seek(to: now(wall), wall)
        rate = r
    }

    private static func clamp(_ t: Double, _ r: ClosedRange<Double>) -> Double {
        t.isNaN ? r.lowerBound : min(max(t, r.lowerBound), r.upperBound)
    }
}
