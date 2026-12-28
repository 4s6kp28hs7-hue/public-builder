#if targetEnvironment(simulator)
import SwiftUI

// MARK: - Prova del replay nel simulatore: apre la gara, salta a metà e aspetta i dati per la fotografia

extension Probe {
    @MainActor
    static func replayProbe(_ window: WindowState, session name: String = "Race") async {
        let vm = window.vm
        let replay = window.replay
        func wait(_ seconds: Int, _ ready: () -> Bool) async -> Bool {
            for _ in 0..<(seconds * 4) {
                if ready() { return true }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return ready()
        }
        if vm.session?.session_name != name {
            let catalog = Catalog.shared
            if let y = vm.meeting?.year { await catalog.load(y) }
            guard let m = vm.meeting, let s = catalog.sessions[m.meeting_key]?.last(where: { $0.session_name == name }) else {
                return print("REPLAY: nessuna sessione \(name) in questo Gran Premio")
            }
            vm.open(s, m)
        }
        await vm.settled()
        showPanes(window)
        replay.attach(vm)
        replay.open()
        guard await wait(120, { !replay.isLoading }), replay.active else { return print("REPLAY: non aperto, \(replay.phase)") }
        let half = replay.log.flatMap { l in l.lapStarts.isEmpty ? nil : l.lapStarts[l.lapStarts.count / 2].time }
        // In qualifica: verso la fine di Q2, con gli eliminati già sotto
        let part = replay.log.flatMap { l in l.partStarts.count == 3 ? l.partStarts[2] - 300 : nil }
        replay.seek(to: half ?? part ?? (replay.range.lowerBound + replay.range.upperBound) / 2)
        let ready = await wait(90) { replay.outline != nil && replay.positionsVersion > 0 && !replay.waitingPositions }
        print("REPLAY: giro \(replay.state.lap ?? 0), \(replay.state.drivers.count) piloti, cronaca \(replay.seen), "
              + "posizioni \(ready ? "pronte" : "mancanti: \(replay.positionsError ?? "?")"), non scaricati \(replay.missing)")
    }

    /// Il foglio "Replay": classifica, auto in pista, cerchio dei distacchi e cronaca.
    @MainActor
    private static func showPanes(_ window: WindowState) {
        window.show(.classifica)
        window.active = nil
    }
}
#endif
