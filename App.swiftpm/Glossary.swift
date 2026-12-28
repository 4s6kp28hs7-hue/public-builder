import SwiftUI

// MARK: - Che cosa significa ogni grandezza
// Un clic sul nome apre la scheda. Limiti e precisione vengono da docs/DATI.md: se cambia lì, cambia qui.

enum Term: String, CaseIterable, Identifiable {
    case speed, throttle, brake, gear, rpm, accel, netPower, drs, delta, distance
    case lapTime, sector, miniSector, deletedLap, outLap, idealLap, segment
    case raceGap, neutral, position, pitStop, pitLoss, undercut
    case compound, tyreAge, stint, cleanLaps, median, paceGap, sigma, spread, degradation, fuel
    case topSpeed, minSpeed, meanSpeed, medianSpeed, trap, sectionTime
    case fullThrottle, partial, lift, braking, liftCount, brakeCount, exitThrottle
    case clipping, liftAndCoast
    case corner, zone, zoneWins, dominance, timeShare
    case efficiency, downforce, aeroMap
    case trackTemp, airTemp, humidity, wind, rain, raceControl

    var id: String { rawValue }
    var info: TermInfo { Glossary.all[self] ?? TermInfo(name: rawValue, what: "", how: "") }
}

struct TermInfo {
    enum Source: String {
        case official = "Ufficiale"
        case measured = "Misurato"
        case computed = "Calcolato"
        case estimated = "Stimato"

        /// Ciò che si mostra.
        var title: String {
            switch self {
            case .official: return "Official"
            case .measured: return "Measured"
            case .computed: return "Calculated"
            case .estimated: return "Estimated"
            }
        }
    }

    let name: String
    let what: String
    let how: String
    var unit = ""
    var source = Source.measured
    var limit = ""
}

enum Glossary {
    static let all: [Term: TermInfo] = channels.merging(laps) { a, _ in a }.merging(race) { a, _ in a }
        .merging(tyres) { a, _ in a }.merging(speeds) { a, _ in a }.merging(pedals) { a, _ in a }
        .merging(track) { a, _ in a }.merging(session) { a, _ in a }

    private static let rate = "Data arrives about 3.7 times a second: at 300 km/h that is one sample every 22 metres."

    private static let channels: [Term: TermInfo] = [
        .speed: TermInfo(name: "Speed", what: "The car's speed around the lap.",
                         how: "The dips are the corners, the peaks the ends of the straights. A higher line at the same point on track means a faster car there.",
                         unit: "km/h", limit: rate + " It is a whole number: ±1 km/h is not a signal."),
        .throttle: TermInfo(name: "Throttle", what: "How far the throttle pedal is pressed.",
                            how: "100 is flat out. What matters is where the line climbs again after a corner: the earlier it does, the stronger the exit.",
                            unit: "%", limit: rate + " Readings missing from the feed are discarded."),
        .brake: TermInfo(name: "Brake", what: "Whether the driver is braking.",
                         how: "High line: braking. Compare where it starts and how long it lasts, not how hard it is.",
                         unit: "on or off", limit: "The feed gives no brake pressure. With one sample every 22 metres at 300 km/h, the braking point is not known to the metre."),
        .gear: TermInfo(name: "Gear", what: "The gear engaged.",
                        how: "A lower gear in the same corner means higher revs and usually a lower speed.",
                        unit: "1-8", limit: rate),
        .rpm: TermInfo(name: "Engine speed", what: "How fast the combustion engine is turning.",
                       how: "It rises and falls with every gear change. In the same gear it follows the car's speed.", unit: "rpm", limit: rate),
        .accel: TermInfo(name: "Longitudinal acceleration", what: "How much the car speeds up or slows down, derived from its speed.",
                         how: "Above zero it is accelerating, below zero it is braking.", unit: "g", source: .estimated,
                         limit: "Worked out over about a second: braking peaks come out lower than they really are."),
        .netPower: TermInfo(name: "Net power per kg", what: "Speed times acceleration: the push that is left after everything that holds the car back.",
                            how: "Compare cars at the same speed. Below zero the car slows down even at full throttle.", unit: "kW/kg", source: .estimated,
                            limit: "It is not engine power: drag, slope, wind, tow, fuel load, active aero and Overtake Mode are inside it."),
        .drs: TermInfo(name: "DRS", what: "The movable rear wing flap, used until 2025.", how: "The DRS label appears when it was open.",
                       limit: "It no longer exists from 2026 and the channel is empty."),
        .delta: TermInfo(name: "Delta along the lap", what: "How much time a driver has lost or gained against the reference, metre by metre.",
                         how: "Above zero is behind. Watch the slope: rising means losing time at that point, falling means gaining it.",
                         unit: "s", source: .estimated,
                         limit: "At the sector lines it matches the official times. Inside a sector it is an estimate: a difference under 0.1 s over a stretch is not a fact."),
        .distance: TermInfo(name: "Distance", what: "Metres covered since the finish line.", how: "Puts drivers at the same point on track rather than at the same moment.",
                            unit: "m", source: .estimated, limit: "Derived from speed, then aligned to the official sectors."),
    ]

    private static let laps: [Term: TermInfo] = [
        .lapTime: TermInfo(name: "Lap time", what: "The time from one crossing of the finish line to the next.",
                           how: "In a race the pace over many laps counts, in qualifying the single lap.", unit: "min:s", source: .official,
                           limit: "To the thousandth."),
        .sector: TermInfo(name: "Sector", what: "The lap is split into three parts: S1, S2 and S3.",
                          how: "Shows where the difference comes from before you even open the traces.", unit: "s", source: .official, limit: "To the thousandth."),
        .miniSector: TermInfo(name: "Lap stretches", what: "The lap split into 40 equal parts.", how: "Each one shows who was quickest through it.",
                              source: .estimated, limit: "Differences under 0.1 s over a stretch are within the error of the data."),
        .deletedLap: TermInfo(name: "Deleted lap", what: "A time removed by race control, usually for track limits.",
                              how: "The time stays visible but struck through, and does not count as a best lap.", source: .official,
                              limit: "Recognised from the race control message: if that message does not arrive, the lap is not shown as deleted."),
        .outLap: TermInfo(name: "Out lap", what: "The first lap after leaving the pits.", how: "Slow by nature: it is not used for pace.",
                          source: .official),
        .idealLap: TermInfo(name: "Ideal lap", what: "The sum of the driver's three best sectors, even from different laps.",
                            how: "What is left is the time the driver did not put together on the best lap.", unit: "min:s", source: .computed,
                            limit: "The sectors are official, but the whole lap was never driven."),
        .segment: TermInfo(name: "Q1, Q2, Q3", what: "The three parts of qualifying: the slowest drop out at the end of the first two.",
                           how: "Compare within the same part: the track changes from minute to minute.", source: .estimated,
                           limit: "The parts are worked out from the chequered flags or, if those are missing, from the pauses between laps."),
    ]

    private static let race: [Term: TermInfo] = [
        .raceGap: TermInfo(name: "Race gap", what: "How many seconds separate a driver from the leader, or from the reference, at the end of each lap.",
                           how: "A line that drops is losing ground. A jump of many seconds is almost always a pit stop.",
                           unit: "s", source: .computed, limit: "Measured at the finish line, once per lap. Off the scale the line breaks."),
        .neutral: TermInfo(name: "Neutralised race", what: "SC is the safety car, VSC the virtual one, and then there is the red flag.",
                           how: "In the coloured bands lap times say nothing about pace, and the SC wipes out the gaps.", source: .computed,
                           limit: "Start and end come from race control messages, rounded to the lap."),
        .position: TermInfo(name: "Position", what: "The order of the drivers at the end of the lap.", how: "P1 is the leader.", source: .computed),
        .pitStop: TermInfo(name: "Pit stop", what: "A tyre change.", how: "The mark at the bottom is on the lap the driver rejoins; the letter is the new tyre.",
                           source: .official),
        .pitLoss: TermInfo(name: "Pit loss", what: "How much time the stop cost, compared with the driver's own clean laps before and after.",
                           how: "It holds the pit lane at limited speed, the time stationary, and the out lap on cold tyres.", unit: "s", source: .computed,
                           limit: "Under SC or VSC everyone is slow, so it is measured against the cars that stayed out: indicative. Pit lane and stationary times come from the feed."),
        .undercut: TermInfo(name: "Undercut", what: "Stopping before the car ahead, to pass it with fresh tyres while it is still out. An overcut is the opposite: staying out and coming out in front.",
                            how: "The gap at the line before the first stop, against the gap once both cars have done their out lap. A positive gain helped the driver who stopped first.", unit: "s", source: .computed,
                            limit: "Cars within 4 s of each other, with stops up to 6 laps apart. Traffic after the stop is inside the number, so it is not the value of the tyres alone."),
    ]

    private static let tyres: [Term: TermInfo] = [
        .compound: TermInfo(name: "Compound", what: "S soft, M medium, H hard, I intermediate, W wet.",
                            how: "The soft is quicker over a single lap and usually lasts less.", source: .official,
                            limit: "The letter is the choice for that weekend, not which Pirelli compound it is."),
        .tyreAge: TermInfo(name: "Tyre age", what: "How many laps that set has already done, including in other sessions.",
                           how: "Two drivers with the same time on tyres of different age do not have the same pace.", unit: "laps", source: .official),
        .stint: TermInfo(name: "Stint", what: "The laps done on the same set of tyres.", how: "Compare stints on the same compound and at a similar age.",
                         source: .official),
        .cleanLaps: TermInfo(name: "Clean laps", what: "The laps used for pace.",
                             how: "Out: lap 1, in and out laps, safety car and yellow flag laps, wet laps, deleted laps and anything over 107% of the stint's median.",
                             unit: "laps", source: .computed, limit: "Traffic is removed only where the panel says so."),
        .median: TermInfo(name: "Median pace", what: "The time in the middle of a driver's clean laps.",
                          how: "Less sensitive than the mean to one bad lap.", unit: "min:s", source: .computed,
                          limit: "Race pace corrects it for an assumed fuel load; nothing corrects it for tyres, and traffic is removed only where the panel says so."),
        .paceGap: TermInfo(name: "Pace gap", what: "The difference between the driver's median pace and the best one.",
                           how: "Multiplied by the laps it gives an idea of the final gap, without pit stops or traffic.", unit: "s per lap", source: .computed),
        .sigma: TermInfo(name: "Consistency (σ)", what: "The standard deviation of the times within the stint.", how: "The lower it is, the more alike the laps are.",
                         unit: "s", source: .computed, limit: "With few laps it says little; degradation alone also raises it."),
        .spread: TermInfo(name: "Lap time spread", what: "How a driver's clean laps are spread out.",
                          how: "The box holds the middle half of the laps, the white mark is the median, the line runs from best to worst.",
                          unit: "min:s", source: .computed),
        .degradation: TermInfo(name: "Degradation", what: "How many seconds per lap are lost as the tyre ages.",
                               how: "+0.050 means half a tenth slower every lap. Compare like with like: same compound.", unit: "s per lap",
                               source: .estimated, limit: "It is the slope of the line through the stint's laps. Traffic, tyre management and an improving track all change it; under \(AnalysisTuning.degradationLaps) clean laps it is not given."),
        .fuel: TermInfo(name: "Fuel correction", what: "The car gets lighter and a little faster every lap, which hides degradation.",
                        how: "In a race the start load is burnt lap by lap: about 0.03 to 0.06 s per lap, depending on the number of laps.", unit: "s per lap", source: .estimated,
                        limit: "An assumption, the same for everyone: the fuel on board is not public data. Outside races it is not known at all."),
    ]

    private static let speeds: [Term: TermInfo] = [
        .topSpeed: TermInfo(name: "Top speed", what: "The highest value on the lap or stretch.",
                            how: "High with a poor lap time can mean a small wing, a slipstream or a stronger engine mode.", unit: "km/h", limit: rate),
        .minSpeed: TermInfo(name: "Minimum speed", what: "The lowest value in the corner or stretch.",
                            how: "The higher it is, the more speed the driver carries through the corner.", unit: "km/h", limit: rate + " The true minimum can fall between two samples."),
        .meanSpeed: TermInfo(name: "Average speed", what: "Lap length divided by lap time.", how: "Another way to read the lap time.",
                             unit: "km/h", source: .computed, limit: "The track length is derived from telemetry."),
        .medianSpeed: TermInfo(name: "Median speed", what: "The speed in the middle of a driver's laps: half are faster, half slower.",
                               how: "Less sensitive than the highest value to a single lap in a tow.", unit: "km/h", source: .computed),
        .trap: TermInfo(name: "Speed trap", what: "Speed at the official timing beam.", how: "Everyone is measured at the same point, so it compares well.",
                        unit: "km/h", source: .official, limit: "It is not the highest speed of the lap. Tow, wind and Overtake Mode still count."),
        .sectionTime: TermInfo(name: "Stretch time", what: "Time spent in the stretch visible in the charts.",
                               how: "Zoom into a corner and read how long each driver takes.", unit: "s", source: .estimated,
                               limit: "A difference under 0.1 s is not a fact, except over a whole sector."),
    ]

    private static let pedals: [Term: TermInfo] = [
        .fullThrottle: TermInfo(name: "Full throttle", what: "Share of the lap with the throttle at 98% or more.",
                                how: "The higher it is, the more the track or the setup lets the driver push.", unit: "%", source: .computed),
        .partial: TermInfo(name: "Part throttle", what: "Share with the throttle between 5 and 98%, off the brake.", how: "A lot of part throttle on corner exit usually points to poor traction.",
                           unit: "%", source: .computed),
        .lift: TermInfo(name: "Off throttle", what: "Share with the throttle under 5% and off the brake.", how: "It can be corner entry or saving.",
                        unit: "%", source: .computed, limit: "Lifts shorter than a quarter of a second can be missed."),
        .braking: TermInfo(name: "Braking", what: "Share of the lap on the brake.", how: "Shorter braking from the same entry speed means more grip or more commitment.",
                           unit: "%", source: .computed),
        .liftCount: TermInfo(name: "Lifts", what: "How often the driver lifts without braking, for how long, and how often a lift comes before braking.",
                             how: "Many lifts before braking can be a sign of saving.", source: .computed, limit: rate),
        .brakeCount: TermInfo(name: "Braking zones", what: "How many there are and how long they are on average.", how: "Few and long on a power track, many and short on a slow one.",
                              unit: "n, m", source: .computed, limit: rate),
        .exitThrottle: TermInfo(name: "Exit throttle", what: "Average throttle over the 150 m after the middle of each corner.", how: "The higher it is, the earlier the driver gets back on the power.",
                                unit: "%", source: .computed),
        .clipping: TermInfo(name: "Clipping", what: "Full throttle but falling speed: the electrical power has stopped pushing.",
                            how: "The bars below the speed trace show where. The lighter ones overlap a corner and count for less.",
                            unit: "km/h lost", source: .estimated,
                            limit: "Battery charge is not public. A climb or the wind also bring speed down: it is a clue, tested on only a few tracks."),
        .liftAndCoast: TermInfo(name: "Lift and coast", what: "Throttle closed at high speed before braking.", how: "Used to save fuel or to recharge the battery.",
                                unit: "s", source: .estimated, limit: "The data does not show the reason."),
    ]

    private static let track: [Term: TermInfo] = [
        .corner: TermInfo(name: "Corner", what: "Corner number. Slow is under 130 km/h minimum speed, fast is 210 or more, medium is in between.",
                          how: "Click the row to take the cursor and zoom there.", source: .computed,
                          limit: "The numbering comes from MultiViewer; if it is missing, corners are recognised from speed and the numbers are not official."),
        .zone: TermInfo(name: "Time by zone type", what: "Total time in all corners of one type, or on full-throttle straights over 300 m.",
                        how: "Shows whether a car gains in slow corners, fast corners or on the straights.", unit: "s", source: .estimated,
                        limit: "Corners are stretches of fixed length around their middle point."),
        .zoneWins: TermInfo(name: "Zones won", what: "In how many zones of that type the driver is quickest.", how: "Read it with the time: winning by a little is worth little.",
                            source: .estimated),
        .dominance: TermInfo(name: "Track dominance", what: "The track coloured by who is quickest in each of the 40 stretches.", how: "Long runs of one colour matter, an isolated one does not.",
                             source: .estimated, limit: "Under 0.1 s over a stretch the colour can be wrong."),
        .timeShare: TermInfo(name: "Share of time", what: "How much of the stretch's time was spent at each value.", how: "One driver's bars add up to 100.",
                             unit: "%", source: .computed),
        .efficiency: TermInfo(name: "Efficiency", what: "Index: high if the car is fast both on average and at top speed.", how: "Zero is the average of the field.",
                              unit: "-1 to +1", source: .estimated, limit: "Not an aerodynamic measurement: slipstream, engine, fuel and run plan all weigh in."),
        .downforce: TermInfo(name: "Downforce", what: "Index: high if the car is fast over the lap but not at top speed.", how: "It usually means more wing.",
                             unit: "-1 to +1", source: .estimated, limit: "It is a clue, not a measurement of downforce."),
        .aeroMap: TermInfo(name: "Speed trap vs average speed", what: "Each point is a best lap: average speed across, speed trap up.",
                           how: "Top right is fast everywhere, bottom right is high downforce, top left is low downforce.", unit: "km/h",
                           source: .estimated, limit: "It reads well in qualifying. In practice, fuel and engine modes blur it."),
    ]

    private static let session: [Term: TermInfo] = [
        .trackTemp: TermInfo(name: "Track temperature", what: "How hot the asphalt is.", how: "A few degrees change how the tyres behave.", unit: "°C"),
        .airTemp: TermInfo(name: "Air temperature", what: "Measured by the track's weather station.", how: "Hot air is less dense: less downforce and less drag.", unit: "°C"),
        .humidity: TermInfo(name: "Humidity", what: "Relative humidity of the air.", how: "If it rises while the track cools, rain may be coming.", unit: "%"),
        .wind: TermInfo(name: "Wind", what: "Wind speed at the weather station.", how: "A headwind or tailwind on a straight changes the top speed.", unit: "m/s",
                        limit: "It is a single point: it can be different around the track."),
        .rain: TermInfo(name: "Rain", what: "Share of readings in which the station reports rain.", how: "It says whether it rained, not how much.", unit: "%"),
        .raceControl: TermInfo(name: "Race control", what: "The official messages: flags, investigations, penalties, deleted laps.",
                               how: "The lap is the one given in the message.", source: .official,
                               limit: "In practice and qualifying the lap number in the messages is one higher than in the tables. The counts are derived from the texts."),
    ]
}

extension Desk {
    func explain(_ t: Term, at rect: CGRect) { show(at: rect, width: 330) { TermCard(term: t) } }

    func explain(_ k: PaneKind, at rect: CGRect) { show(at: rect, width: 330) { PaneCard(kind: k) } }
}

// MARK: - Schede

struct TermCard: View {
    let term: Term

    var body: some View {
        let i = term.info
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(i.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(i.unit).foregroundStyle(Theme.dim)
            }
            Text(i.what).foregroundStyle(Theme.text)
            Text(i.how).foregroundStyle(Theme.text)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(i.source.title).fontWeight(.semibold).foregroundStyle(i.source == .estimated ? Color.orange : Theme.dim)
                Text(i.limit).foregroundStyle(Theme.dim)
            }
        }
        .font(Theme.body)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("term.card.\(term.rawValue)")
    }
}

private struct PaneCard: View {
    let kind: PaneKind
    @State private var term: Term?

    var body: some View {
        if let term {
            VStack(alignment: .leading, spacing: 0) {
                Button { self.term = nil } label: { Label(kind.title, systemImage: "chevron.left") }
                    .buttonStyle(BarButtonStyle()).padding(3)
                HLine()
                TermCard(term: term)
            }
        } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(kind.title).font(.system(size: 13, weight: .semibold))
                Text(kind.about).font(Theme.body).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 0) { ForEach(kind.terms) { t in line(t) } }
            }
            .foregroundStyle(Theme.text)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func line(_ t: Term) -> some View {
        Button { term = t } label: {
            HStack {
                Text(t.info.name)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
            }
            .font(Theme.body)
            .padding(.horizontal, 4)
            .frame(height: 21)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("term.\(t.rawValue)")
    }
}

/// Il nome di una grandezza: si sottolinea al passaggio, un clic lo spiega.
struct TermLabel: View {
    @Environment(\.desk) private var desk
    let text: String
    let term: Term?
    @State private var box = FrameBox()
    @State private var hover = false

    init(_ text: String, _ term: Term?) {
        self.text = text
        self.term = term
    }

    var body: some View {
        if let term {
            Button { desk?.explain(term, at: box.rect) } label: { Text(text).underline(hover).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .tracked(box)
                .accessibilityHint("Explains what it is")
                .accessibilityIdentifier("term.\(term.rawValue)")
        } else {
            Text(text)
        }
    }
}

/// Zona cliccabile sopra un nome disegnato in un Canvas.
struct TermSpot: View {
    @Environment(\.desk) private var desk
    let text: String
    let term: Term
    var size: CGFloat = 9
    @State private var box = FrameBox()
    @State private var hover = false

    var width: CGFloat { DeskMetrics.width(text, size: size, weight: .semibold) + 6 }

    var body: some View {
        Button { desk?.explain(term, at: box.rect) } label: {
            Rectangle().fill(Color.white.opacity(hover ? 0.6 : 0)).frame(height: 1)
                .padding(.horizontal, 3)
                .frame(width: width, height: 15, alignment: .bottom)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .tracked(box)
        .accessibilityLabel(text)
        .accessibilityHint("Explains what it is")
        .accessibilityIdentifier("term.\(term.rawValue)")
    }
}

/// La "i" accanto a un comando.
struct InfoButton: View {
    @Environment(\.desk) private var desk
    let text: String
    @State private var box = FrameBox()

    var body: some View {
        Button {
            desk?.show(at: box.rect, width: 320) {
                Text(text).font(Theme.body).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
        } label: { Image(systemName: "info.circle") }
            .buttonStyle(IconButtonStyle())
            .tracked(box)
            .accessibilityLabel("Explanation")
    }
}

// MARK: - Dai canali e dai pannelli alle voci

extension Channel {
    var term: Term {
        switch self {
        case .speed: return .speed
        case .throttle: return .throttle
        case .brake: return .brake
        case .gear: return .gear
        case .rpm: return .rpm
        case .accel: return .accel
        }
    }
}

extension PaneKind {
    /// Che cosa mostra il pannello, in due righe.
    var about: String {
        switch self {
        case .tracce: return "The channels of the compared laps, stacked over the same distance. Drag to zoom, hover to read the values."
        case .mappa: return "The track from above. The colour shows who is fastest, or one driver's speed, gear or throttle."
        case .valori: return "Every driver's numbers at the cursor."
        case .dispersione: return "One channel against another, one point every 15 metres of the visible stretch."
        case .istogramma: return "How much of the visible stretch's time is spent at each value of a channel."
        case .giri: return "All the laps of the compared drivers. Click a lap to put it in the traces."
        case .andamento: return "Lap by lap times, with the tyre in the point and pit stops at the bottom. Click a point to compare that lap."
        case .distacchi: return "The gap at the end of each lap, to the leader or to the reference driver."
        case .confronto: return "The numbers of the lap and of the visible stretch, driver by driver."
        case .curve: return "Every corner, with each driver's minimum speed and who is quickest through it."
        case .energia: return "Where the car seems to run out of electrical power or the driver lifts before braking."
        case .sintesi: return "What sets the compared laps apart, in words, and how the throttle is used."
        case .qualifica: return "Times, sectors and ideal lap in each part of qualifying."
        case .passo: return "Race or long run pace: clean laps, stints, consistency and degradation."
        case .aero: return "Top speed against average speed: a clue to how much wing each car runs."
        case .contesto: return "Weather, circuit and race control messages."
        case .classifica: return "The order at this moment of the replay. In qualifying it is rebuilt from lap data: the official result can differ."
        case .auto: return "Where the cars are on track at this moment of the replay."
        case .cerchio: return "The cars on a circle, spaced by time: it shows where a driver would rejoin after a pit stop."
        case .cronaca: return "What has happened up to this moment of the replay."
        case .ritmo: return "Every clean lap of the race, driver by driver or team by team. The box holds the middle half of the laps, the white line is the median, the thin one its uncertainty."
        case .gomme: return "How many seconds per lap each stint loses as the tyre ages, with the range the data allow."
        case .soste: return "What every pit stop really cost, and how long each team keeps the car stationary."
        case .settori: return "How far each driver is from the best in every sector. All three share one scale, so the biggest bar is the biggest loss."
        case .spinta: return "How hard each car pushes at every speed, at full throttle. Where the curve drops early the electrical power may be fading, but drag, a climb or the wind look the same."
        case .velocita: return "Speed lap by lap (push laps only outside races), driver by driver, at the timing beam or as the highest telemetry sample, or the 15 highest readings in order: who is fast often, and who only once in a tow."
        case .previsione: return "Chances for qualifying and the race, worked out only from what was known before. The error on past races is shown underneath."
        }
    }

    var terms: [Term] {
        switch self {
        case .tracce: return [.speed, .delta, .throttle, .brake, .gear, .rpm, .accel, .distance]
        case .mappa: return [.dominance, .miniSector, .speed, .corner]
        case .valori: return [.speed, .throttle, .brake, .gear, .accel, .delta, .drs]
        case .dispersione: return [.speed, .accel, .throttle, .rpm]
        case .istogramma: return [.timeShare]
        case .giri: return [.lapTime, .deletedLap, .outLap, .compound]
        case .andamento: return [.lapTime, .compound, .pitStop, .neutral]
        case .distacchi: return [.raceGap, .pitStop, .neutral, .position]
        case .confronto: return [.lapTime, .sector, .topSpeed, .meanSpeed, .trap, .sectionTime]
        case .curve: return [.corner, .minSpeed, .sectionTime]
        case .energia: return [.clipping, .liftAndCoast]
        case .sintesi: return [.zone, .zoneWins, .fullThrottle, .partial, .lift, .braking, .exitThrottle]
        case .qualifica: return [.segment, .lapTime, .sector, .idealLap, .compound]
        case .passo: return [.median, .paceGap, .cleanLaps, .stint, .degradation, .fuel, .sigma, .spread]
        case .aero: return [.aeroMap, .efficiency, .downforce, .topSpeed, .meanSpeed]
        case .contesto: return [.trackTemp, .airTemp, .humidity, .wind, .rain, .raceControl]
        case .ritmo: return [.median, .paceGap, .cleanLaps, .spread, .fuel, .compound]
        case .gomme: return [.degradation, .tyreAge, .stint, .cleanLaps, .fuel, .sigma]
        case .soste: return [.pitLoss, .undercut, .pitStop, .neutral]
        case .settori: return [.sector, .idealLap, .segment]
        case .spinta: return [.accel, .netPower, .speed, .clipping, .fullThrottle]
        case .velocita: return [.trap, .topSpeed, .medianSpeed]
        case .previsione: return [.position]
        case .classifica, .auto, .cerchio, .cronaca: return [.raceGap, .pitStop, .tyreAge, .neutral]
        }
    }
}
