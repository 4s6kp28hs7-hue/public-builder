import SwiftUI

// MARK: - Aspetto da postazione di lavoro
// Quasi nero, pannelli staccati con angoli appena tondi, testo piccolo: lo spazio è per i dati.
// Quattro gradini: finestra, grafici, pannelli, barre. I testi `dim` e `faint` stanno sopra 4,5:1 su tutti.

enum Theme {
    static let window = Color(red: 0.027, green: 0.031, blue: 0.035)    // #070809, si vede tra un pannello e l'altro
    static let plot = Color(red: 0.043, green: 0.047, blue: 0.055)      // #0B0C0E, fondo dei grafici
    static let panel = Color(red: 0.071, green: 0.078, blue: 0.086)     // #121416
    static let header = Color(red: 0.102, green: 0.110, blue: 0.125)    // #1A1C20
    static let menu = Color(red: 0.086, green: 0.094, blue: 0.106)      // #16181B
    static let line = Color.white.opacity(0.10)
    static let grid = Color.white.opacity(0.075)
    static let edge = Color.white.opacity(0.22)     // bordo di menu e finestrelle

    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.64)
    static let faint = Color(white: 0.54)
    static let pick = Color(red: 0.24, green: 0.34, blue: 0.07)     // voce evidenziata, testo bianco sopra (circa 8:1)
    static let best = Color(red: 0.80, green: 0.52, blue: 1)        // il migliore di una colonna, sempre anche in grassetto

    static let brand = Color(red: 180 / 255, green: 1, blue: 43 / 255)              // #B4FF2B
    static let accent = brand                       // comandi, selezioni, bordi attivi (decisione 22)
    static let brandBack = Color(red: 105 / 255, green: 113 / 255, blue: 123 / 255) // #69717B

    static let small = Font.system(size: 11)
    static let body = Font.system(size: 12)
    static let row: CGFloat = 20
    static let bar: CGFloat = 38
    static let tabBar: CGFloat = 28
    static let paneBar: CGFloat = 23
    static let gap: CGFloat = 6                     // tra i pannelli: è anche la maniglia per ridimensionarli
    static let radius: CGFloat = 8                  // pannelli, menu, finestre
    static let soft: CGFloat = 5                    // pulsanti e righe
    static let toolBar: CGFloat = 24
}

/// Pulsante di una barra: piatto, si accende al passaggio del puntatore.
struct BarButtonStyle: ButtonStyle {
    var on = false
    var framed = false                  // un'azione, non una scelta: si vede dal bordo

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, framed: framed) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        let framed: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        private var light: Double {
            if configuration.isPressed { return 0.22 }
            if on { return 0.15 }
            return hover && enabled ? 0.09 : 0
        }

        var body: some View {
            configuration.label
                .font(Theme.body)
                .padding(.horizontal, 7)
                .frame(minWidth: 24, minHeight: 22)
                .background(Color.white.opacity(light), in: RoundedRectangle(cornerRadius: Theme.soft))
                .overlay { if framed { RoundedRectangle(cornerRadius: Theme.soft).strokeBorder(Theme.edge, lineWidth: 1).padding(.vertical, 2) } }
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Icona quadrata nelle intestazioni dei pannelli.
struct IconButtonStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        private var light: Double {
            if configuration.isPressed { return 0.22 }
            return hover && enabled ? 0.11 : 0
        }

        var body: some View {
            configuration.label
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hover || on ? Theme.text : Theme.dim)
                .frame(width: 24, height: 22)
                .background(Color.white.opacity(light), in: RoundedRectangle(cornerRadius: Theme.soft))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Riga di un elenco o di una tabella.
struct RowButtonStyle: ButtonStyle {
    var on = false
    var tint = Theme.accent

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, tint: tint) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        let tint: Color
        @State private var hover = false

        private var fill: Color {
            if on { return tint.opacity(hover ? 0.22 : 0.15) }
            return Color.white.opacity(configuration.isPressed ? 0.15 : hover ? 0.07 : 0)
        }

        var body: some View {
            configuration.label
                .background { RoundedRectangle(cornerRadius: Theme.soft).fill(fill).padding(.horizontal, 2) }
                .overlay(alignment: .leading) { if on { Capsule().fill(tint).frame(width: 2.5).padding(.vertical, 3).padding(.leading, 2) } }
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Etichetta di un menu nelle barre: testo e freccia.
struct MenuLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 3) {
            Text(title).lineLimit(1).fixedSize()
            Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
        }
        .font(Theme.small)
        .foregroundStyle(Theme.dim)
        .contentShape(Rectangle())
    }
}

struct VLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(width: 1) }
}

struct HLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

/// Riga di comandi sottile in cima a un pannello.
struct ThinBar<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) { content }
                .font(Theme.small)
                .padding(.horizontal, 6)
                .frame(height: Theme.toolBar)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: Theme.toolBar)
        .background(Theme.panel)
        .overlay(alignment: .bottom) { HLine() }
    }
}

/// Avviso dentro un pannello: attesa, vuoto o errore.
struct PaneNote: View {
    enum Kind { case hint, wait, problem }
    let text: String
    var kind = Kind.hint

    var body: some View {
        HStack(spacing: 6) {
            if kind == .wait { ProgressView().controlSize(.mini) }
            if kind == .problem { Image(systemName: "exclamationmark.triangle.fill") }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.small)
        .foregroundStyle(kind == .problem ? Color.orange : Theme.dim)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Quanto spesso si ridisegna ciò che si muove: la frequenza dello schermo, o la metà con il risparmio energetico.
enum Motion {
    static var frame: Double { ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 30 : 1.0 / 60 }

    /// Ciò che cambia posto o misura: fogli, modi, zoom. Nulla se si è chiesto di ridurre il movimento.
    @MainActor static var move: Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .smooth(duration: 0.3) }
}
