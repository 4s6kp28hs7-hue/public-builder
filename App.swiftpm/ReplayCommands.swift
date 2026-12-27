import SwiftUI
import UIKit

// MARK: - Menu Replay
// Le scorciatoie senza ⌘ valgono solo a replay aperto: da chiuso i comandi sono spenti e i tasti restano ai grafici.

struct ReplayCommands: Commands {
    @FocusedObject private var window: WindowState?

    var body: some Commands {
        CommandMenu("Replay") {
            if let window { ReplayMenuItems(window: window, replay: window.replay) }
        }
    }
}

/// Vero mentre si scrive in un campo: spazio e frecce devono restare al testo.
@MainActor
final class TypingWatch: ObservableObject {
    static let shared = TypingWatch()
    @Published private(set) var on = false
    private var tokens: [NSObjectProtocol] = []

    private init() {
        let begin = [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification]
        let end = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]
        for n in begin { watch(n, true) }
        for n in end { watch(n, false) }
    }

    private func watch(_ name: Notification.Name, _ value: Bool) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.on = value }
        })
    }
}

private struct ReplayMenuItems: View {
    let window: WindowState
    @ObservedObject var replay: ReplayModel
    @ObservedObject private var typing = TypingWatch.shared

    var body: some View {
        Button(replay.active ? "Chiudi il replay" : "Avvia il replay") {
            replay.attach(window.vm)
            if replay.active { replay.close() } else { replay.open() }
        }
        Button(replay.spoilerGuard ? "Spegni il blocco spoiler" : "Attiva il blocco spoiler") {
            replay.setSpoilerGuard(!replay.spoilerGuard)
        }
        Divider()
        Group {
            Button("Riproduci o metti in pausa") { replay.togglePlay() }.keyboardShortcut(.space, modifiers: [])
            Button("Indietro di 10 secondi") { replay.step(-10) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("Avanti di 10 secondi") { replay.step(10) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("Giro precedente") { replay.previousLap() }.keyboardShortcut(.leftArrow, modifiers: .shift)
            Button("Giro successivo") { replay.nextLap() }.keyboardShortcut(.rightArrow, modifiers: .shift)
            Button("Evento precedente") { replay.previousEvent() }
            Button("Evento successivo") { replay.nextEvent() }
        }
        .disabled(!replay.active || typing.on)
        Divider()
        ForEach(ReplayClock.rates, id: \.self) { r in
            Button("Velocità " + ReplayText.rate(r)) { replay.setRate(r) }
        }
        .disabled(!replay.active)
    }
}
