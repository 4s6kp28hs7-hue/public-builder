import Foundation

// MARK: - Calendario: Gran Premi e sessioni di ogni anno

extension Session {
    var title: String {
        let n = session_name
        if n.hasPrefix("Practice ") { return "Prove libere " + n.dropFirst(9) }
        if n.hasPrefix("Day ") { return "Test, giorno " + n.dropFirst(4) }
        switch n {
        case "Qualifying": return "Qualifica"
        case "Race": return "Gara"
        case "Sprint": return "Sprint"
        case "Sprint Qualifying", "Sprint Shootout": return "Qualifica sprint"
        default: return n
        }
    }

    var icon: String {
        switch session_type {
        case "Race": return "flag.checkered"
        case "Qualifying": return "stopwatch"
        default: return "wrench.and.screwdriver"
        }
    }

    var hasStarted: Bool { (date_start ?? .distantFuture) < Date() }
}

@MainActor
final class Catalog: ObservableObject {
    static let shared = Catalog()
    static let firstYear = 2023

    @Published private(set) var meetings: [Int: [Meeting]] = [:]            // per anno, dal più recente
    @Published private(set) var sessions: [Int: [Session]] = [:]            // per Gran Premio
    @Published private(set) var errorText: String?

    var years: [Int] {
        Array(Self.firstYear...max(Self.firstYear, Calendar.current.component(.year, from: Date())))
    }

    func load(_ year: Int) async {
        do {
            async let m: [Meeting] = API.get("/meetings?year=\(year)")
            async let s: [Session] = API.get("/sessions?year=\(year)")
            let (ms, ss) = try await (m, s)
            let started = ss.filter { $0.is_cancelled != true && $0.hasStarted }
            let byMeeting = Dictionary(grouping: started) { $0.meeting_key ?? 0 }
            for (key, list) in byMeeting {
                sessions[key] = list.sorted { ($0.date_start ?? .distantPast) < ($1.date_start ?? .distantPast) }
            }
            meetings[year] = ms.filter { byMeeting[$0.meeting_key] != nil }
                .sorted { ($0.date_start ?? .distantPast) > ($1.date_start ?? .distantPast) }
            errorText = nil
        } catch is CancellationError {
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// La qualifica più recente: la prima cosa che si vede la prima volta.
    func latestQualifying() async -> (Session, Meeting)? {
        for year in years.reversed().prefix(2) {
            await load(year)
            for m in meetings[year] ?? [] {
                if let s = sessions[m.meeting_key]?.last(where: { $0.session_name == "Qualifying" }) { return (s, m) }
            }
        }
        return nil
    }
}
