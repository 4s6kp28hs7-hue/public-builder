import Foundation

// MARK: - Date e ore: inglese, 24 ore, ora del dispositivo

enum Dates {
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = format
        return f
    }

    @MainActor private static let short = make("HH:mm")
    @MainActor private static let long = make("d MMM yyyy, HH:mm")

    /// "13:05"
    @MainActor static func clock(_ d: Date) -> String { short.string(from: d) }
    /// "6 Dec 2026, 13:00"
    @MainActor static func full(_ d: Date) -> String { long.string(from: d) }
}
