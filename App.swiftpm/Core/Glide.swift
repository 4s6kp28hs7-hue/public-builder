import Foundation

// MARK: - Movimento morbido verso un valore che cambia a scatti
// Una molla senza rimbalzo, in forma chiusa: nessuna posizione viene inventata, si arriva sempre al dato e lì ci si ferma.
// Se il dato cambia mentre ci si muove, posizione e velocità continuano da dove sono.

struct Glide<Key: Hashable> {
    static var calm: Double { 1.6 }             // 1/s: dura circa quanto l'attesa tra due distacchi (4 s)
    static var quick: Double { 5 }              // 1/s: dopo un salto nel tempo si arriva in circa un secondo
    static var brake: Double { 12 }             // 1/s: oltre sembrerebbe un salto
    static var settle: Double { 4.5 }           // s dopo cui tutto è fermo, anche al passo più lento

    private struct Item {
        var to: Double
        var offset: Double                      // quanto mancava alla partenza
        var speed: Double
        var since: Double
        var pull: Double

        func value(_ w: Double) -> Double {
            let t = max(w - since, 0)
            return to + (offset + (speed + pull * offset) * t) * exp(-pull * t)
        }

        func velocity(_ w: Double) -> Double {
            let t = max(w - since, 0), b = speed + pull * offset
            return (b - pull * (offset + b * t)) * exp(-pull * t)
        }
    }

    private var items: [Key: Item] = [:]
    let turns: Bool                             // valori su un cerchio di lunghezza 1: si prende la via più corta
    let far: Double                             // oltre questa distanza si va in fretta

    init(turns: Bool, far: Double) {
        self.turns = turns
        self.far = far
    }

    /// Nuovi valori all'istante `w`. Chi è nuovo compare già al suo posto, chi manca sparisce.
    mutating func aim(_ targets: [Key: Double], at w: Double, rate: Double = 1, jump: Bool = false) {
        var new: [Key: Item] = [:]
        for (k, target) in targets where target.isFinite {
            guard !jump, let old = items[k] else {
                new[k] = Item(to: target, offset: 0, speed: 0, since: w, pull: Self.calm)
                continue
            }
            var move = target - old.to
            if turns { move -= move.rounded() }
            if abs(move) < 1e-9 {
                new[k] = old
                continue
            }
            let here = old.value(w)
            var to = old.to + move
            if turns { to -= (to - here).rounded() }
            var pull = abs(to - here) > far ? Self.quick : Self.calm * min(max(rate, 1), 3)
            let offset = here - to
            var speed = old.velocity(w)
            // Chi arriva veloce vicino alla meta la supererebbe: si frena quanto basta per fermarsi lì
            if offset * speed < 0 {
                pull = min(max(pull, -speed / offset), Self.brake)
                if abs(speed) > pull * abs(offset) { speed = -pull * offset }
            }
            new[k] = Item(to: to, offset: offset, speed: speed, since: w, pull: pull)
        }
        items = new
    }

    func value(_ k: Key, at w: Double) -> Double? { items[k]?.value(w) }
}
