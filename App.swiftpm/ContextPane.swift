import SwiftUI

// MARK: - Meteo, circuito e direzione gara

struct ContextPane: View {
    @ObservedObject var vm: ViewModel
    let size: CGSize

    var body: some View {
        if let c = vm.contextData, let s = vm.session {
            if size.width > 720 {
                HStack(spacing: 0) {
                    ScrollView { left(c, s, size.width * 0.45) }.frame(width: size.width * 0.45)
                    VLine()
                    RaceControlLog(messages: c.rc).frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    ScrollView { left(c, s, size.width) }.frame(height: size.height * 0.5)
                    HLine()
                    RaceControlLog(messages: c.rc)
                }
            }
        } else {
            PartNote(vm: vm, part: .contesto, wait: "Loading weather and race control…")
        }
    }

    private func left(_ c: ContextData, _ s: Session, _ width: CGFloat) -> some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Session", detail: s.title)
            ForEach(facts(c, s), id: \.0) { f in FactRow(name: f.0, value: f.1) }
            DeskHeading(title: "Weather", term: .trackTemp, detail: "during the session")
            if c.weather.isEmpty {
                PaneNote(text: "No weather data for this session.")
            } else {
                WeatherTable(weather: c.weather, width: width)
                WeatherPlot(weather: c.weather).frame(height: 170)
            }
        }
    }

    private func facts(_ c: ContextData, _ s: Session) -> [(String, String)] {
        var out: [(String, String)] = []
        if let n = s.circuit_short_name { out.append(("Circuit", n)) }
        if let l = s.location { out.append(("Location", [l, s.country_name].compactMap { $0 }.joined(separator: ", "))) }
        if let d = s.date_start { out.append(("Start", Dates.full(d))) }
        if let n = c.cornerCount { out.append(("Corners", "\(n)")) } else if let n = vm.comparison?.cornerCount { out.append(("Corners, from telemetry", "\(n)")) }
        if vm.isRace, let t = c.totalLaps { out.append(("Laps completed", "\(t)")) }
        return out
    }
}

private struct FactRow: View {
    let name: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Theme.dim).frame(width: 110, alignment: .leading)
            Text(value).foregroundStyle(Theme.text).textSelection(.enabled)
            Spacer(minLength: 4)
        }
        .font(Theme.small.monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: Theme.row)
        .accessibilityElement(children: .combine)
    }
}

struct WeatherTable: View {
    let weather: [Weather]
    let width: CGFloat

    private let columns: [DeskColumn] = [
        DeskColumn(title: "", width: 104, leading: true),
        DeskColumn(title: "Min", width: 46), DeskColumn(title: "Average", width: 46), DeskColumn(title: "Max", width: 46),
    ]

    var body: some View { DeskTable(columns: columns, rows: rows, width: width, id: "weather") }

    private var rows: [DeskRow] {
        let lines: [(String, Term, [Double])] = [
            ("Track, °C", .trackTemp, weather.compactMap { $0.track_temperature }),
            ("Air, °C", .airTemp, weather.compactMap { $0.air_temperature }),
            ("Humidity, %", .humidity, weather.compactMap { $0.humidity }),
            ("Wind, m/s", .wind, weather.compactMap { $0.wind_speed }),
        ]
        var out: [DeskRow] = lines.enumerated().map { i, l in
            let v: [Double] = l.2
            let mean: Double? = v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
            let numbers: [Double?] = [v.min(), mean, v.max()]
            var cells: [DeskCell] = [DeskCell.name(l.0, l.1)]
            for n in numbers { cells.append(DeskCell(text: n.map(f1) ?? "–")) }
            return DeskRow(id: i, cells: cells)
        }
        let known: [Double] = weather.compactMap { $0.rainfall }
        let wet: Int = known.filter { $0 > 0 }.count
        let share: Double = Double(wet) / Double(max(known.count, 1)) * 100
        var rain = known.isEmpty ? "–" : "no"
        if wet > 0 { rain = "\(max(Int(share), 1))%" }
        out.append(DeskRow(id: 9, cells: [.name("Rain", .rain), DeskCell(), DeskCell(text: rain), DeskCell()]))
        return out
    }
}

struct WeatherPlot: View {
    let weather: [Weather]
    var still = false

    private static let track = Color.orange
    private static let air = Color.cyan

    var body: some View {
        let list: [Weather] = weather.sorted { $0.date < $1.date }
        let temps: [Double] = list.flatMap { [$0.track_temperature, $0.air_temperature].compactMap { $0 } }
        if let first = list.first?.date, let last = list.last?.date, last > first, let lo = temps.min(), let hi = temps.max() {
            GeometryReader { g in
                let a = GraphAxes(size: g.size, x: 0...(last.timeIntervalSince(first) / 60), y: (lo - 1)...(hi + 1), right: 34)
                ZStack {
                    Canvas { ctx, _ in draw(ctx, a, list, first) }
                    if !still {
                        WeatherHover(list: list, first: first, axes: a)
                        AxisSpots(axes: a, y: ("°C", .trackTemp))
                    }
                }
            }
            .background(Theme.plot)
            .accessibilityLabel("Track and air temperature during the session")
        }
    }

    private func draw(_ ctx: GraphicsContext, _ a: GraphAxes, _ list: [Weather], _ first: Date) {
        a.draw(ctx, xTitle: "minutes", yTitle: "°C", xText: { String(format: "%.0f", $0) }, yText: GraphAxes.plain)
        line(ctx, a, list.map { ($0.date, $0.track_temperature) }, first, "track", Self.track)
        line(ctx, a, list.map { ($0.date, $0.air_temperature) }, first, "air", Self.air)
    }

    private func line(_ ctx: GraphicsContext, _ a: GraphAxes, _ v: [(Date, Double?)], _ first: Date, _ name: String, _ color: Color) {
        var p = Path()
        var open = false
        var end = CGPoint.zero
        for (d, t) in v {
            guard let t else { open = false; continue }
            end = CGPoint(x: a.px(d.timeIntervalSince(first) / 60), y: a.py(t))
            if open { p.addLine(to: end) } else { p.move(to: end) }
            open = true
        }
        ctx.stroke(p, with: .color(color), lineWidth: 1.4)
        ctx.draw(Text(name).font(.system(size: 9, weight: .bold)).foregroundStyle(color), at: CGPoint(x: a.rect.maxX + 4, y: end.y), anchor: .leading)
    }
}

private struct WeatherHover: View {
    let list: [Weather]
    let first: Date
    let axes: GraphAxes
    @State private var at: Int?

    var body: some View {
        Canvas { ctx, _ in
            guard let at, list.indices.contains(at) else { return }
            let x: CGFloat = axes.px(list[at].date.timeIntervalSince(first) / 60)
            ctx.fill(Path(CGRect(x: x, y: axes.rect.minY, width: 1, height: axes.rect.height)), with: .color(.white.opacity(0.7)))
            ctx.draw(Text(text(list[at])).font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text),
                     at: CGPoint(x: axes.rect.maxX, y: 8), anchor: .trailing)
        }
        .contentShape(Rectangle())
        .onContinuousHover { if case .active(let p) = $0 { move(p) } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { move($0.location) })
    }

    private func move(_ p: CGPoint) {
        let t: Double = axes.value(p) * 60
        let n: Int? = list.indices.min { abs(list[$0].date.timeIntervalSince(first) - t) < abs(list[$1].date.timeIntervalSince(first) - t) }
        if n != at { at = n }
    }

    private func text(_ w: Weather) -> String {
        var out: [String] = [Dates.clock(w.date)]
        if let t = w.track_temperature { out.append("track \(f1(t))") }
        if let t = w.air_temperature { out.append("air \(f1(t))") }
        if let h = w.humidity { out.append("humidity \(Int(h))%") }
        if let v = w.wind_speed { out.append("wind \(f1(v))") }
        if let r = w.rainfall, r > 0 { out.append("rain") }
        return out.joined(separator: " · ")
    }
}

// MARK: - Direzione gara

struct RaceControlLog: View {
    let messages: [RaceControl]?            // nil: non scaricati
    @State private var all = false

    static func isMain(_ r: RaceControl) -> Bool {
        let m: String = (r.message ?? "").uppercased()
        let f: String = (r.flag ?? "").uppercased()
        return (r.category ?? "").uppercased() == "SAFETYCAR" || f == "RED" || f == "CHEQUERED"
            || m.contains("PENALTY") || m.contains("INVESTIGATION") || m.contains("INCIDENT")
    }

    var body: some View {
        VStack(spacing: 0) {
            DeskHeading(title: "Race control", term: .raceControl)
            if let messages {
                let list: [RaceControl] = messages.filter { all || Self.isMain($0) }.sorted { $0.date < $1.date }
                bar(messages)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if list.isEmpty { PaneNote(text: "No messages.") }
                        ForEach(list.indices, id: \.self) { i in MessageRow(message: list[i], odd: i % 2 == 1) }
                    }
                }
            } else {
                PaneNote(text: "Race control not available. Try again with ⌘R.", kind: .problem)
                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier("race.control")
    }

    private func bar(_ m: [RaceControl]) -> some View {
        ThinBar {
            Button("Main") { all = false }.buttonStyle(BarButtonStyle(on: !all)).accessibilityIdentifier("rc.main")
            Button("All") { all = true }.buttonStyle(BarButtonStyle(on: all)).accessibilityIdentifier("rc.all")
            VLine().frame(height: 14)
            ForEach(Self.counts(m), id: \.0) { c in
                HStack(spacing: 3) {
                    Text(c.0).foregroundStyle(Theme.dim)
                    Text("\(c.1)").fontWeight(.semibold)
                }
            }
        }
    }

    /// Conteggi ricavati dai testi: indicativi.
    static func counts(_ m: [RaceControl]) -> [(String, Int)] {
        let t: [String] = m.map { ($0.message ?? "").uppercased() }
        return [
            ("SC", t.filter { $0.contains("SAFETY CAR DEPLOYED") && !$0.contains("VIRTUAL") }.count),
            ("VSC", t.filter { $0.contains("VIRTUAL SAFETY CAR DEPLOYED") || $0.hasPrefix("VSC DEPLOYED") }.count),
            ("Red flags", m.filter { ($0.flag ?? "").uppercased() == "RED" }.count),
            ("Yellow flags", m.filter { ($0.flag ?? "").uppercased().contains("YELLOW") }.count),
            ("Penalties", t.filter { $0.contains("PENALTY") }.count),
            ("Investigations", t.filter { $0.contains("INVESTIGATION") }.count),
        ]
    }
}

private struct MessageRow: View {
    let message: RaceControl
    let odd: Bool

    private var color: Color? {
        let f: String = (message.flag ?? "").uppercased()
        if f == "RED" { return .red }
        if f.contains("YELLOW") || (message.category ?? "").uppercased() == "SAFETYCAR" { return .yellow }
        if f == "GREEN" || f == "CLEAR" { return .green }
        return f == "BLUE" ? .blue : nil
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Dates.clock(message.date)).foregroundStyle(Theme.dim).frame(width: 40, alignment: .leading)
            Text(message.lap_number.map { "L\($0)" } ?? "").foregroundStyle(Theme.dim).frame(width: 26, alignment: .leading)
            Text(message.message ?? "").foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.small.monospacedDigit())
        .padding(.leading, 9)
        .padding(.trailing, 7)
        .padding(.vertical, 3)
        .frame(minHeight: Theme.row)
        .background(Color.white.opacity(odd ? 0.022 : 0))
        .overlay(alignment: .leading) { Rectangle().fill(color ?? Color.clear).frame(width: 3) }
        .accessibilityElement(children: .combine)
    }
}
