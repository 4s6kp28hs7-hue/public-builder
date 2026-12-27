import SwiftUI

// MARK: - Colori della finestra e scheda ingrandibile

enum Theme {
    static let window = Color(red: 0.065, green: 0.067, blue: 0.075)
    static let panel = Color(red: 0.105, green: 0.108, blue: 0.12)
    static let line = Color.white.opacity(0.10)
    static let grid = Color.white.opacity(0.07)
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
