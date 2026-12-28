import Foundation

// MARK: - Pesi della versione 1 e loro prova sul passato
// Tarati su 65 fine settimana 2023-2025 (OpenF1), fermi, poi provati una volta sola sui 23 del 2026.
// Pesi e prova vanno insieme: chi cambia un peso rifà la prova. Nello storico i giri cancellati non erano tolti e
// SC e traffico si riconoscevano solo dal 107%, perché `race_control` non era stato scaricato.

extension QualifyingModel {
    static let v1 = QualifyingModel(weight: 0.6, errors: [
        -1.204, -0.963, -0.767, -0.689, -0.607, -0.552, -0.509, -0.453, -0.399, -0.353, -0.322, -0.286, -0.265, -0.247, -0.225,
        -0.197, -0.168, -0.143, -0.120, -0.101, -0.081, -0.066, -0.039, -0.012, 0.002, 0.028, 0.051, 0.072, 0.104, 0.134,
        0.169, 0.191, 0.219, 0.244, 0.289, 0.331, 0.365, 0.396, 0.449, 0.506, 0.571, 0.634, 0.700, 0.777, 0.857,
        0.987, 1.156, 1.311, 1.648, 2.425
    ], baselineStrength: 1.102)
}

extension RaceModel {
    static let v1 = RaceModel(grid: 1.127, longRun: 0.113, recent: 0.858, retirement: 0.099, baselineStrength: 1.544)
}

extension ForecastProof {
    static let qualifying2026 = ForecastProof(
        races: 23, period: "2026",
        model: ForecastError(position: 2.03, spearman: 0.887, brierFirst: 0.0339, brierTopThree: 0.0773, brierTopTen: 0.0858),
        baseline: ForecastError(position: 2.03, spearman: 0.883, brierFirst: 0.0352, brierTopThree: 0.0818, brierTopTen: 0.1282),
        gain: -0.01, gainLow: -0.11, gainHigh: 0.09)
    static let race2026 = ForecastProof(
        races: 23, period: "2026",
        model: ForecastError(position: 3.15, spearman: 0.718, brierFirst: 0.0261, brierTopThree: 0.0650, brierTopTen: 0.1440),
        baseline: ForecastError(position: 3.33, spearman: 0.670, brierFirst: 0.0265, brierTopThree: 0.0708, brierTopTen: 0.1628),
        gain: 0.18, gainLow: -0.04, gainHigh: 0.42)
    static let qualifyingSprint2026 = ForecastProof(
        races: 6, period: "2026, sprints only",
        model: ForecastError(position: 1.83, spearman: 0.894, brierFirst: 0.0313, brierTopThree: 0.0657, brierTopTen: 0.0586),
        baseline: ForecastError(position: 1.91, spearman: 0.887, brierFirst: 0.0337, brierTopThree: 0.0671, brierTopTen: 0.1149),
        gain: 0.08, gainLow: -0.08, gainHigh: 0.23)
    static let raceSprint2026 = ForecastProof(
        races: 6, period: "2026, sprints only",
        model: ForecastError(position: 3.47, spearman: 0.676, brierFirst: 0.0238, brierTopThree: 0.0649, brierTopTen: 0.1671),
        baseline: ForecastError(position: 3.44, spearman: 0.674, brierFirst: 0.0251, brierTopThree: 0.0706, brierTopTen: 0.1734),
        gain: -0.03, gainLow: -0.31, gainHigh: 0.25)

    /// "Over 23 races (2026) version 1 is off by 3.1 places on average; grid order: 3.3. No clear difference: …"
    func summary(baselineName: String, kind: ForecastReport.Kind = .race) -> String {
        func n(_ v: Double) -> String { String(format: "%.1f", v) }
        return "Over \(races) \(kind == .race ? "races" : "qualifying sessions") (\(period)) version \(Forecast.version) is off by \(n(model.position)) places on average; "
            + "\(baselineName.lowercased()): \(n(baseline.position)). "
            + (isModelBetter ? "Version \(Forecast.version) is better." : "No clear difference: the simple method is shown.")
    }
}

extension Forecast {
    /// Con i pesi e la prova della versione 1: è quella da usare nell'app.
    static func qualifying(_ entries: [QualifyingEntry], setting: ForecastSetting = .init()) -> ForecastReport {
        qualifying(entries, model: .v1, setting: setting, proof: setting.isSprint ? .qualifyingSprint2026 : .qualifying2026)
    }

    static func race(_ entries: [RaceEntry], setting: ForecastSetting = .init()) -> ForecastReport {
        race(entries, model: .v1, setting: setting, proof: setting.isSprint ? .raceSprint2026 : .race2026)
    }
}
