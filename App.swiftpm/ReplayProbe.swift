#if targetEnvironment(simulator)
import SwiftUI

// MARK: - Prova del replay nel simulatore: apre la gara, salta a metà e aspetta i dati per la fotografia

extension Probe {
    @MainActor
    static func replayProbe(_ window: WindowState) async {
        let vm = window.vm
        let replay = window.replay
        func wait(_ seconds: Int, _ ready: () -> Bool) async -> Bool {
            for _ in 0..<(seconds * 4) {
                if ready() { return true }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            return ready()
        }
        if !vm.isRace {
            let catalog = Catalog.shared
            if let y = vm.meeting?.year { await catalog.load(y) }
            guard let m = vm.meeting, let s = catalog.sessions[m.meeting_key]?.last(where: { $0.session_name == "Race" }) else {
                return print("REPLAY: nessuna gara in questo Gran Premio")
            }
            vm.open(s, m)
        }
        await vm.settled()
        showPanes(window)
        replay.attach(vm)
        replay.open()
        guard await wait(120, { !replay.isLoading }), replay.active else { return print("REPLAY: non aperto, \(replay.phase)") }
        let half = replay.log.flatMap { l in l.lapStarts.isEmpty ? nil : l.lapStarts[l.lapStarts.count / 2].time }
        replay.seek(to: half ?? (replay.range.lowerBound + replay.range.upperBound) / 2)
        let ready = await wait(90) { replay.outline != nil && replay.positionsVersion > 0 && !replay.waitingPositions }
        print("REPLAY: giro \(replay.state.lap ?? 0), \(replay.state.drivers.count) piloti, cronaca \(replay.seen), "
              + "posizioni \(ready ? "pronte" : "mancanti: \(replay.positionsError ?? "?")"), non scaricati \(replay.missing)")
    }

    /// Il foglio con la classifica; se è da sola, gli altri pannelli del replay accanto.
    @MainActor
    private static func showPanes(_ window: WindowState) {
        window.show(.classifica)
        let panes = window.book.sheet.root.panes
        guard panes.count == 1, let first = panes.first?.id else { return }
        window.split(first, .row, .auto)
        let map = window.active
        window.split(first, .column, .cronaca)
        window.split(map, .column, .cerchio)
        window.active = nil
    }
}
#endif
