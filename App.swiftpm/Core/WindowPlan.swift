import Foundation

// MARK: - Come si divide la finestra
// Il grafico non scende sotto i 400 pt di larghezza: se non c'è posto, l'ispettore gli si apre sopra.

struct WindowPlan: Equatable {
    static let minChart = 400.0
    static let inspectorWidth = 300.0
    static let minChartHeight = 220.0
    static let minPanel = 120.0

    let inspectorFloats: Bool
    let inspector: Double           // pt
    let panel: Double               // altezza del pannello in basso, pt

    /// `width` e `height`: area accanto alla barra laterale.
    static func make(width: Double, height: Double, panelWanted: Double) -> WindowPlan {
        let floats = width - inspectorWidth < minChart
        let most = max(minPanel, height - minChartHeight)
        return WindowPlan(inspectorFloats: floats,
                          inspector: min(inspectorWidth, max(width - 40, 0)),
                          panel: min(max(panelWanted, minPanel), most))
    }
}
