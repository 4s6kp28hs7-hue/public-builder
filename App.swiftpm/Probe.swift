#if targetEnvironment(simulator)
import SwiftUI
import UIKit

// MARK: - Prova nel simulatore
// Il lavoro "prova" di GitHub apre l'app con -prova <scena> e fotografa. Non esiste nella build per iPad.

enum Probe {
    @MainActor
    static func run(_ window: WindowState) async {
        guard let scene = UserDefaults.standard.string(forKey: "prova") else { return }
        let vm = window.vm
        if UserDefaults.standard.bool(forKey: "orizzontale") {
            for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                s.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { print("Rotazione: \($0)") }
            }
        }
        // Aspetta il primo confronto, al massimo due minuti
        for _ in 0..<240 where vm.comparison == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard let cmp = vm.comparison else { return }
        vm.cursor.value = cmp.length * 0.42
        switch scene {
        case "cinque":
            for d in vm.drivers.filter({ !vm.selected.contains($0) }).prefix(3) { vm.toggle(d) }
            window.panelTab = .energia
        case "zoom":
            vm.focus.set(1500...2700, label: "Tratto", length: cmp.length)
            vm.cursor.value = 2100
            window.panelTab = .curve
        case "cerca":
            window.showPalette = true
        case "sessioni":
            window.showSessions = true
        case "qualifica": vm.section = .qualifica
        case "passo": vm.section = .passo
        default: break
        }
    }
}
#endif
