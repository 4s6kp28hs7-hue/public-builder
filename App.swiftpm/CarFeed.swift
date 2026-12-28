import SwiftUI

// MARK: - Telemetria del momento: scaricarla solo per chi si guarda
// Nel replay si chiedono 5 minuti per pilota alla volta. In diretta i dati nuovi arrivano con i messaggi, per tutti.

@MainActor
final class CarFeed: ObservableObject {
    static let maxRate = 10.0                       // oltre, le richieste supererebbero il limite di OpenF1

    private struct Part: Hashable {
        let driver: Int
        let from: Double
    }

    @Published private(set) var problem: String?
    @Published private(set) var waiting: Set<Int> = []              // piloti senza l'istante corrente
    private(set) var stream = CarStream()
    private var users = 0
    private var done: Set<Part> = []
    private var task: Task<Void, Never>?
    private var doing: Part?
    private var run = 0
    private var retryAt = 0.0

    func appeared() { users += 1 }
    func disappeared() { users = max(0, users - 1) }

    func reset() {
        task?.cancel()
        (task, doing, problem) = (nil, nil, nil)
        run += 1
        done = []
        stream = CarStream()
        retryAt = 0
        if !waiting.isEmpty { waiting = [] }
    }

    func merge(_ new: [Int: [CarMoment]]) { if !new.isEmpty { stream.merge(new) } }

    /// Dopo un'interruzione della diretta ciò che è da lì in poi ha un buco.
    func forget(after t: Double) { done = done.filter { $0.from + TrackPositions.chunk < t } }

    /// `since`: in diretta, da quando i messaggi arrivano senza buchi. `edge`: fin dove ci sono dati.
    func tick(_ t: Double, rate: Double, session: Int, drivers: [Int], since: Double?, edge: Double, wall: Double) {
        guard users > 0, rate <= Self.maxRate else { return }
        let size = TrackPositions.chunk
        let here = (t / size).rounded(.down) * size
        func missing(_ from: Double) -> [Part] {
            guard from < edge - 5, from < since ?? .infinity else { return [] }
            return drivers.map { Part(driver: $0, from: from) }.filter { !done.contains($0) }
        }
        let now = missing(here)
        let late = Set(now.map { $0.driver })
        if late != waiting { waiting = late }
        // Prima ciò che si vede, poi la coda del grafico, poi i 5 minuti dopo
        var next = now + (t - here < 60 ? missing(here - size) : [])
        if here + size - t < max(60, rate * 20) { next += missing(here + size) }
        guard doing == nil, wall >= retryAt, let p = next.first else { return }
        doing = p
        let me = run
        let to = min(p.from + size, edge)
        task = Task { [weak self] in
            do {
                let list = try await ReplayLoad.cars(session: session, driver: p.driver, p.from...to)
                guard let self, me == self.run else { return }
                self.done.insert(p)
                self.doing = nil
                self.stream.merge(list)
                self.problem = nil
            } catch {
                guard let self, me == self.run else { return }
                self.doing = nil
                self.retryAt = ReplayModel.wall() + 10
                if !(error is CancellationError) { self.problem = error.localizedDescription }
            }
        }
    }
}
