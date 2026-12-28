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

    /// La diretta contro il finto OpenF1 (tools/finta.py): si collega, resta al bordo, torna indietro e rientra.
    @MainActor
    static func liveProbe(_ window: WindowState) async {
        setvbuf(stdout, nil, _IONBF, 0)                 // il testo va in un file: senza, si perde alla chiusura
        let vm = window.vm
        let replay = window.replay
        let catalog = Catalog.shared
        if let y = vm.meeting?.year { await catalog.load(y) }
        guard let m = vm.meeting, let s = catalog.sessions[m.meeting_key]?.last(where: { $0.session_name == "Race" }) else { return print("LIVE: nessuna gara") }
        vm.open(s, m)
        await vm.settled()
        showPanes(window)
        replay.attach(vm)
        print("LIVE: dalle \(vm.session?.date_start?.description ?? "?") alle \(vm.session?.date_end?.description ?? "?"), adesso \(Date()), account \(OpenF1Account.isSet)")
        replay.open()
        func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        for _ in 0..<80 where !replay.active { await pause(0.5) }
        print("LIVE: \(replay.phase), collegata \(replay.live?.connected ?? false), \(replay.live?.problem ?? "nessun problema")")
        await pause(6)
        let (a, wa) = (replay.now, ReplayModel.wall())
        await pause(6)
        print(String(format: "LIVE: in %.1f s la sessione avanza di %.1f s, indietro %d s", ReplayModel.wall() - wa, replay.now - a, replay.live?.behind ?? -1))
        replay.step(-60)
        await pause(1)
        print("LIVE: dopo il salto indietro \(replay.live?.behind ?? -1) s, segue \(replay.live?.following ?? false)")
        replay.goLive()
        await pause(2)
        print("LIVE: rientrata \(replay.live?.behind ?? -1) s, giro \(replay.state.lap ?? 0), piloti \(replay.state.drivers.count), posizioni \(replay.positionsVersion), linea \(replay.outline != nil), non scaricati \(replay.missing)")
        // Il finto OpenF1 fa cadere la prima connessione dopo 30 s
        var fell = false
        for _ in 0..<120 {
            if replay.live?.connected == false { fell = true }
            if fell, replay.live?.connected == true { break }
            await pause(0.5)
        }
        await pause(8)
        print("LIVE: caduta \(fell), collegata \(replay.live?.connected ?? false), indietro \(replay.live?.behind ?? -1) s, giro \(replay.state.lap ?? 0), non scaricati \(replay.missing), telemetria \(replay.carBrief.prefix(120))")
    }

    /// Il foglio "Replay": classifica, auto in pista, cerchio dei distacchi e cronaca.
    @MainActor
    private static func showPanes(_ window: WindowState) {
        window.show(.classifica)
        window.active = nil
    }
}
#endif
