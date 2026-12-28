import SwiftUI

// MARK: - Velocità massime dalla telemetria, una lettura per sessione
// Si scaricano solo quando si chiedono: in gara sono circa 9 MB, in qualifica 1.

@MainActor
final class TopSpeedStore: ObservableObject {
    static let shared = TopSpeedStore()

    struct Reading {
        let speeds: [LapRef: Double]
        let floor: Int                      // km/h: sotto questa velocità la fonte non ha mandato nulla
    }

    @Published private(set) var ready: [Int: Reading] = [:]
    @Published private(set) var errors: [Int: String] = [:]
    private var order: [Int] = []
    private var running: [Int: Task<Void, Never>] = [:]

    func load(_ session: Session?, _ source: SessionLaps) async {
        guard let sk = session?.session_key, ready[sk] == nil else { return }
        if let t = running[sk] {
            _ = await ViewModel.wait(t)
            return
        }
        errors[sk] = nil
        let windows: [TopSpeeds.Window] = source.laps.compactMap { l in
            guard let d = l.driver_number, let s = l.date_start?.timeIntervalSince1970, let t = l.lap_duration else { return nil }
            return TopSpeeds.Window(ref: LapRef(driver: d, lap: l.lap_number), start: s, end: s + t)
        }
        let known: Set<LapRef> = Set(windows.map { $0.ref })
        let clean: Set<LapRef> = source.clean.intersection(known)
        let wanted: Set<LapRef> = clean.isEmpty ? known : clean             // sul bagnato nessun giro è "pulito"
        let t = Task {
            do {
                for floor in TopSpeeds.floors {
                    let data: Data = try await API.raw("/car_data?session_key=\(sk)&speed>=\(floor)")
                    let found: [LapRef: Double] = try await Task.detached(priority: .userInitiated) {
                        TopSpeeds.perLap(windows, samples: try TopSpeeds.read(data))
                    }.value
                    try Task.checkCancellation()
                    guard TopSpeeds.isEnough(found, of: wanted) || floor == TopSpeeds.floors.last else { continue }
                    keep(sk, Reading(speeds: found, floor: floor))
                    break
                }
            } catch {
                if !(error is CancellationError), (error as? URLError)?.code != .cancelled { errors[sk] = error.localizedDescription }
            }
            running[sk] = nil
        }
        running[sk] = t
        _ = await ViewModel.wait(t)
    }

    private func keep(_ sk: Int, _ r: Reading) {
        order.append(sk)
        ready[sk] = r
        while order.count > 4 { ready[order.removeFirst()] = nil }
    }
}
