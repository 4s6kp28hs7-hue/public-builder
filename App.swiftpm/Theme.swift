import SwiftUI

// MARK: - Aspetto da postazione di lavoro
// Grigi neutri, linee sottili, angoli vivi, testo piccolo: lo spazio è per i dati.

enum Theme {
    static let plot = Color(white: 0.035)           // fondo dei grafici
    static let panel = Color(white: 0.075)
    static let window = Color(white: 0.11)
    static let header = Color(white: 0.15)
    static let line = Color.white.opacity(0.14)
    static let grid = Color.white.opacity(0.07)

    static let small = Font.system(size: 11)
    static let body = Font.system(size: 12)
    static let row: CGFloat = 20
    static let bar: CGFloat = 30
}

/// Pulsante di una barra: piatto, si accende al passaggio del puntatore.
struct BarButtonStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(Theme.body)
                .padding(.horizontal, 7)
                .frame(minWidth: 24, minHeight: 22)
                .background(.white.opacity(configuration.isPressed ? 0.24 : on ? 0.17 : hover && enabled ? 0.10 : 0),
                            in: RoundedRectangle(cornerRadius: 4))
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Rectangle())
                .onHover { hover = $0 }
        }
    }
}

/// Riga di un elenco o di una tabella.
struct RowButtonStyle: ButtonStyle {
    var on = false
    var tint = Color.accentColor

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, tint: tint) }

    private struct Face: View {
        let configuration: Configuration
        let on: Bool
        let tint: Color
        @State private var hover = false

        var body: some View {
            configuration.label
                .background(on ? tint.opacity(0.32) : .white.opacity(configuration.isPressed ? 0.16 : hover ? 0.07 : 0))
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
        .foregroundStyle(Color(white: 0.68))        // non il colore dei menu, blu scuro su nero
        .contentShape(Rectangle())
    }
}

struct VLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(width: 1) }
}

struct HLine: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

/// Scheda che si apre a schermo intero.
struct Expandable<Content: View>: View {
    let title: String
    let content: (Bool, (() -> Void)?) -> Content
    @State private var open = false

    init(title: String, @ViewBuilder content: @escaping (Bool, (() -> Void)?) -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        content(false, { open = true })
            .fullScreenCover(isPresented: $open) {
                NavigationStack {
                    ScrollView { content(true, nil).padding(16) }
                        .background(Theme.window)
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Chiudi") { open = false }
                                    .keyboardShortcut(.cancelAction)
                            }
                        }
                }
                .preferredColorScheme(.dark)
            }
    }
}
