#if targetEnvironment(simulator)
import SwiftUI

// MARK: - Prova nel simulatore
// Il lavoro "prova" di GitHub apre l'app con -prova <scena> e fotografa. Non esiste nella build per iPad.

enum Probe {
    @MainActor
    static func run(_ window: WindowState) async {
        guard let scene = UserDefaults.standard.string(forKey: "prova") else { return }
        let vm = window.vm
        // Aspetta il primo confronto, al massimo due minuti
        for _ in 0..<240 where vm.comparison == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard let cmp = vm.comparison else { return }
        vm.cursor.value = cmp.length * 0.42
        window.edit { $0 = .standard }
        // Le scene hanno nomi italiani, i fogli di partenza (Core/PaneLayout.swift) inglesi
        let sheets = ["guida": "Driving", "energia": "Energy", "qualifica": "Best laps", "assetto": "Setup", "sessione": "Session", "gara": "Gaps and pace", "strategia": "Strategy"]
        func sheet(_ name: String) { if let s = window.book.sheets.first(where: { $0.name == name }) { window.select(s.id) } }
        switch scene {
        case "cinque":
            for d in vm.drivers.filter({ !vm.selected.contains($0) }).prefix(3) { vm.toggle(d) }
        case "anni":
            // Lo stesso pilota nella stessa qualifica di un anno prima, più un suo secondo giro
            guard let s = vm.session, let d = vm.selected.first else { return }
            await Catalog.shared.load(vm.year - 1)
            vm.solo(d)
            await vm.settled()
            vm.addAnother(d)
            await vm.settled()
            let past = Catalog.shared.sessions.values.flatMap { $0 }.first { $0.circuit_key == s.circuit_key && $0.session_name == s.session_name && $0.session_key != s.session_key }
            guard let past, let g = try? await GuestSession.load(past, year: vm.year - 1) else { return print("ANNI: sessione non trovata") }
            if let p = g.drivers.first(where: { $0.label == d.label }) ?? g.drivers.first { vm.addGuest(p, from: g) }
            await vm.settled()
            print("ANNI: \(vm.selected.map { $0.label }) \(vm.comparison?.traces.map { fmtLap($0.lapTime) } ?? []) \(vm.errorText ?? "")")
        case "modo": window.go(.race)                            // con la qualifica aperta: il suggerimento e i fogli di gara
        case "aggiungi": window.desk.panel = .addLap
        case "zoom":
            vm.focus.set(1500...2700, label: "Stretch", length: cmp.length)
            vm.cursor.value = 2100
        case "cerca": window.showPalette = true
        case "sessioni": window.showSessions = true
        case "guida", "energia", "qualifica", "assetto", "sessione": sheet(sheets[scene] ?? "")
        case "gara", "strategia", "duelli", "finestra", "pari":
            sheet(sheets[scene] ?? "Strategy")
            let catalog = Catalog.shared
            if let y = vm.meeting?.year { await catalog.load(y) }
            if let m = vm.meeting, let s = catalog.sessions[m.meeting_key]?.last(where: { $0.session_name == "Race" }) { vm.open(s, m) }
            if scene == "gara" {
                // La linea del giro, come col puntatore sopra. Dopo il caricamento: il grafico che se ne va azzera il cursore
                for _ in 0..<80 where vm.gaps.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(3))
                vm.lapCursor.lap = 20
                print("CURSORE: giro \(vm.lapCursor.lap ?? 0), distacchi di \(vm.gaps.count) piloti")
            }
            if scene == "pari", let p = window.book.sheet.root.panes.first(where: { $0.kind == .ritmo }) {
                window.change(p.id) { $0.channels = ["same", "clear"] }
                window.maximised = p.id
            }
            if ["duelli", "finestra"].contains(scene), let p = window.book.sheet.root.panes.first(where: { $0.kind == .soste }) {
                window.change(p.id) { $0.channels = [scene == "duelli" ? "duels" : "window"] }
                window.maximised = p.id
            }
        case "ingegnere":
            // Gli strumenti veri, con una risposta scritta a mano: nel simulatore non c'è una chiave
            window.showAssistant = true
            let tools = AssistantTools(window: window)
            let names = vm.selected.map { $0.label }
            let c = await tools.run("confronta", ["piloti": names])
            let t = await tools.run("tratto", ["da": 2000, "a": 2500])
            let m = await tools.run("mostra", ["pannello": "tracce", "da": 1900, "a": 2700])
            print("STRUMENTI\n\(c.text)\n\(t.text)\n\(m.text)")
            window.assistant.rehearse([
                ChatItem(role: .user, text: "Where does \(names.first ?? "") gain in the second sector?"),
                ChatItem(role: .tool, text: c.label, again: c.again), ChatItem(role: .tool, text: t.label, again: t.again),
                ChatItem(role: .answer, text: "**Layout test, not a real answer.**\n" + t.text, unsourced: ["0.2 s"]),
                ChatItem(role: .tool, text: m.label, again: m.again),
            ])
        case "chiave": window.showAssistant = true
        case "replay": await replayProbe(window)
        case "diretta": await liveProbe(window)
        case "account": window.desk.panel = .account
        case "replayq": await replayProbe(window, session: "Qualifying")
        case "comesiusa": window.desk.panel = .howTo("")
        case "largo":
            window.sideWidth = 360
        case "menu", "sottomenu", "destro", "spiega", "condividi", "canali": await desk(scene, window)
        default: break
        }
    }

    /// Menu, schede e immagini, aperti accanto al primo pannello come farebbe un clic.
    @MainActor
    private static func desk(_ scene: String, _ window: WindowState) async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)       // i pannelli devono aver detto dove stanno
        guard let pane = window.book.sheet.root.panes.first, let r = window.frames[pane.id] else { return }
        let more = CGRect(x: r.maxX - 74, y: r.minY, width: 24, height: Theme.paneBar)
        switch scene {
        case "menu": window.desk.open(at: more) { window.paneItems(pane.id, at: { more }) }
        case "sottomenu":
            window.desk.open(at: more) { window.paneItems(pane.id, at: { more }) }
            try? await Task.sleep(nanoseconds: 800_000_000)     // il sottomenu si aggancia alla riga: deve esserci
            if let i = window.desk.items.firstIndex(where: { $0.text == "Replace with" }) { window.desk.choose(0, i, first: true) }
        case "destro":
            if let d = window.vm.drivers.dropFirst(4).first {
                window.desk.open(at: CGRect(x: 120, y: 320, width: 0, height: 0)) { driverMenu(window.vm, d) }
            }
        case "canali": window.desk.open(at: CGRect(x: r.minX + 80, y: r.minY, width: 50, height: Theme.paneBar)) { window.optionItems(pane.id) }
        case "spiega": window.desk.explain(.delta, at: CGRect(x: r.minX + 5, y: r.midY, width: 90, height: 15))
        case "condividi": window.share(pane)
        default: break
        }
    }
}
#endif
