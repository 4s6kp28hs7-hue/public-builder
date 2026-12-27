import SwiftUI

// MARK: - Che cosa significa ogni grandezza
// Un clic sul nome apre la scheda. Limiti e precisione vengono da docs/DATI.md: se cambia lì, cambia qui.

enum Term: String, CaseIterable, Identifiable {
    case speed, throttle, brake, gear, rpm, accel, drs, delta, distance
    case lapTime, sector, miniSector, deletedLap, outLap, idealLap, segment
    case raceGap, neutral, position, pitStop
    case compound, tyreAge, stint, cleanLaps, median, paceGap, sigma, spread, degradation, fuel
    case topSpeed, minSpeed, meanSpeed, trap, sectionTime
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

    private static let rate = "I dati arrivano circa 3,7 volte al secondo: a 300 km/h c'è un campione ogni 22 metri."

    private static let channels: [Term: TermInfo] = [
        .speed: TermInfo(name: "Velocità", what: "La velocità dell'auto lungo il giro.",
                         how: "I minimi sono le curve, i massimi la fine dei rettilinei. Una linea più alta a parità di metri è un'auto più veloce in quel punto.",
                         unit: "km/h", limit: rate + " È un numero intero: ±1 km/h non è un segnale."),
        .throttle: TermInfo(name: "Acceleratore", what: "Quanto è premuto il pedale del gas.",
                            how: "100 è a fondo. Conta dove la linea torna su dopo una curva: chi riapre prima esce più forte.",
                            unit: "%", limit: rate + " Le letture mancanti del feed vengono scartate."),
        .brake: TermInfo(name: "Freno", what: "Se il pilota sta frenando.",
                         how: "Linea alta: sta frenando. Confronta dove inizia e quanto dura, non quanto forte frena.",
                         unit: "sì o no", limit: "Il feed non dà la pressione. Con un campione ogni 22 metri a 300 km/h il punto di frenata non si conosce al metro."),
        .gear: TermInfo(name: "Marcia", what: "Il rapporto inserito.",
                        how: "Una marcia più bassa nella stessa curva vuol dire più giri motore e di solito una velocità minore.",
                        unit: "1-8", limit: rate),
        .rpm: TermInfo(name: "Giri motore", what: "La velocità di rotazione del motore termico.",
                       how: "Sale e scende a ogni cambiata. Con la stessa marcia segue la velocità.", unit: "giri/min", limit: rate),
        .accel: TermInfo(name: "Accelerazione longitudinale", what: "Quanto l'auto accelera o rallenta, ricavata dalla velocità.",
                         how: "Sopra lo zero accelera, sotto frena.", unit: "g", source: .estimated,
                         limit: "Si calcola su una finestra di mezzo secondo: i picchi delle frenate risultano più bassi del vero."),
        .drs: TermInfo(name: "DRS", what: "L'ala mobile posteriore, usata fino al 2025.", how: "La scritta DRS compare quando era aperta.",
                       limit: "Dal 2026 non esiste più e il canale è vuoto."),
        .delta: TermInfo(name: "Distacco lungo il giro", what: "Quanto tempo un pilota ha perso o guadagnato, metro per metro, rispetto al riferimento.",
                         how: "Sopra lo zero è dietro. Guarda la pendenza: se sale perde in quel punto, se scende recupera.",
                         unit: "s", source: .estimated,
                         limit: "Alle linee dei settori coincide con i tempi ufficiali. Dentro un settore è una stima: una differenza sotto 0,1 s in un tratto non è un fatto."),
        .distance: TermInfo(name: "Distanza", what: "I metri percorsi dal traguardo.", how: "Mette i piloti nello stesso punto della pista e non nello stesso istante.",
                            unit: "m", source: .estimated, limit: "Si ricava dalla velocità, poi si allinea ai settori ufficiali."),
    ]

    private static let laps: [Term: TermInfo] = [
        .lapTime: TermInfo(name: "Tempo sul giro", what: "Il tempo da un passaggio sul traguardo al successivo.",
                           how: "In gara conta il passo su molti giri, in qualifica il giro singolo.", unit: "min:s", source: .official,
                           limit: "È al millesimo."),
        .sector: TermInfo(name: "Settore", what: "Il giro è diviso in tre parti, S1, S2 e S3.",
                          how: "Dice dove nasce la differenza prima ancora di aprire le tracce.", unit: "s", source: .official, limit: "È al millesimo."),
        .miniSector: TermInfo(name: "Tratti del giro", what: "Il giro diviso in 40 parti uguali.", how: "In ognuna si vede chi ci ha messo meno.",
                              source: .estimated, limit: "Differenze sotto 0,1 s in un tratto stanno nell'errore dei dati."),
        .deletedLap: TermInfo(name: "Giro cancellato", what: "Un tempo tolto dalla direzione gara, di solito per i limiti della pista.",
                              how: "Il tempo resta visibile ma sbarrato e non conta per il giro migliore.", source: .official,
                              limit: "Si riconosce dal messaggio della direzione gara: se quel messaggio non arriva, il giro non risulta cancellato."),
        .outLap: TermInfo(name: "Uscita dai box", what: "Il primo giro dopo aver lasciato i box.", how: "È lento per forza: non si usa per il passo.",
                          source: .official),
        .idealLap: TermInfo(name: "Giro ideale", what: "La somma dei tre migliori settori dello stesso pilota, anche di giri diversi.",
                            how: "Resta è il tempo che non ha messo insieme nel giro migliore.", unit: "min:s", source: .computed,
                            limit: "I settori sono ufficiali, il giro intero non è mai stato fatto."),
        .segment: TermInfo(name: "Q1, Q2, Q3", what: "Le tre parti della qualifica: alla fine delle prime due i più lenti escono.",
                           how: "Il confronto giusto è dentro la stessa parte: la pista cambia di minuto in minuto.", source: .estimated,
                           limit: "Le parti si ricavano dalle bandiere a scacchi o, se mancano, dalle pause tra i giri."),
    ]

    private static let race: [Term: TermInfo] = [
        .raceGap: TermInfo(name: "Distacco in gara", what: "Quanti secondi separano un pilota dal primo, o dal riferimento, alla fine di ogni giro.",
                           how: "Una linea che scende sul grafico perde terreno. Un salto di molti secondi è quasi sempre una sosta.",
                           unit: "s", source: .computed, limit: "Si misura al traguardo, una volta per giro. Fuori scala la linea si interrompe."),
        .neutral: TermInfo(name: "Gara neutralizzata", what: "SC è la safety car, VSC quella virtuale, poi c'è la bandiera rossa.",
                           how: "Nelle fasce colorate i tempi non dicono nulla del passo e con la SC i distacchi si azzerano.", source: .computed,
                           limit: "Inizio e fine vengono dai messaggi della direzione gara, arrotondati al giro."),
        .position: TermInfo(name: "Posizione", what: "L'ordine dei piloti alla fine del giro.", how: "P1 è il primo.", source: .computed),
        .pitStop: TermInfo(name: "Sosta", what: "Il cambio gomme.", how: "Il segno in basso è sul giro in cui il pilota riparte; la lettera è la gomma nuova.",
                           source: .official),
    ]

    private static let tyres: [Term: TermInfo] = [
        .compound: TermInfo(name: "Mescola", what: "S morbida, M media, H dura, I intermedia, W da bagnato.",
                            how: "La morbida è più veloce sul giro singolo e di solito dura meno.", source: .official,
                            limit: "La sigla dice la scelta del weekend, non quale delle mescole Pirelli."),
        .tyreAge: TermInfo(name: "Età della gomma", what: "Quanti giri ha già fatto quel treno, compresi quelli di altre sessioni.",
                           how: "Due piloti con lo stesso tempo e gomme di età diversa non hanno lo stesso passo.", unit: "giri", source: .official),
        .stint: TermInfo(name: "Stint", what: "I giri fatti con lo stesso treno di gomme.", how: "Si confrontano stint sulla stessa mescola e con età simile.",
                         source: .official),
        .cleanLaps: TermInfo(name: "Giri puliti", what: "I giri usati per il passo.",
                             how: "Sono esclusi il primo giro, rientri e uscite dai box e quelli oltre il 107% della mediana del pilota.",
                             unit: "giri", source: .computed, limit: "Traffico e bandiere gialle possono restare dentro."),
        .median: TermInfo(name: "Passo mediano", what: "Il tempo che sta a metà tra i giri puliti di un pilota.",
                          how: "Meno sensibile della media a un giro sbagliato.", unit: "min:s", source: .computed,
                          limit: "Non è corretto per gomme, carburante e traffico."),
        .paceGap: TermInfo(name: "Distacco di passo", what: "Differenza tra il passo mediano del pilota e quello del migliore.",
                           how: "Moltiplicato per i giri dà un'idea del distacco finale, senza soste né traffico.", unit: "s al giro", source: .computed),
        .sigma: TermInfo(name: "Costanza (σ)", what: "La deviazione standard dei tempi dentro lo stint.", how: "Più è bassa, più i giri si somigliano.",
                         unit: "s", source: .computed, limit: "Con pochi giri dice poco; cresce anche solo per il degrado."),
        .spread: TermInfo(name: "Distribuzione dei tempi", what: "Come si spargono i giri puliti di un pilota.",
                          how: "La scatola contiene la metà centrale dei giri, il segno bianco è la mediana, la linea va dal migliore al peggiore.",
                          unit: "min:s", source: .computed),
        .degradation: TermInfo(name: "Degrado", what: "Quanti secondi al giro si perdono mentre la gomma invecchia.",
                               how: "+0,050 vuol dire mezzo decimo più lento a ogni giro. Si confronta a parità di mescola.", unit: "s al giro",
                               source: .estimated, limit: "È la pendenza della retta sui giri dello stint. Traffico, gestione e pista che migliora la cambiano; sotto 5 giri non è affidabile."),
        .fuel: TermInfo(name: "Correzione del carburante", what: "L'auto si alleggerisce e a ogni giro va un po' più forte: questo nasconde il degrado.",
                        how: "Con la correzione accesa si toglie un effetto fisso di 0,03 s al giro.", unit: "s al giro", source: .estimated,
                        limit: "0,03 è un'ipotesi uguale per tutti: il carburante a bordo non è un dato pubblico."),
    ]

    private static let speeds: [Term: TermInfo] = [
        .topSpeed: TermInfo(name: "Velocità massima", what: "Il valore più alto del giro o del tratto.",
                            how: "Alta con pochi giri veloci può voler dire poca ala, scia o motore più spinto.", unit: "km/h", limit: rate),
        .minSpeed: TermInfo(name: "Velocità minima", what: "Il valore più basso nella curva o nel tratto.",
                            how: "Più è alta, più velocità il pilota porta dentro la curva.", unit: "km/h", limit: rate + " Il minimo vero può cadere tra due campioni."),
        .meanSpeed: TermInfo(name: "Velocità media", what: "Lunghezza del giro divisa per il tempo.", how: "È un altro modo di leggere il tempo sul giro.",
                             unit: "km/h", source: .computed, limit: "La lunghezza della pista è ricavata dalla telemetria."),
        .trap: TermInfo(name: "Speed trap", what: "La velocità alla fotocellula ufficiale.", how: "Tutti misurati nello stesso punto: è il confronto più pulito.",
                        unit: "km/h", source: .official),
        .sectionTime: TermInfo(name: "Tempo nel tratto", what: "Il tempo passato nel tratto visibile nei grafici.",
                               how: "Ingrandisci una curva e leggi quanto ci mette ognuno.", unit: "s", source: .estimated,
                               limit: "Sotto 0,1 s di differenza non è un fatto, salvo su un settore intero."),
    ]

    private static let pedals: [Term: TermInfo] = [
        .fullThrottle: TermInfo(name: "Gas a fondo", what: "Quota del giro con il gas almeno al 98%.",
                                how: "Più è alta, più la pista o l'assetto permettono di spingere.", unit: "%", source: .computed),
        .partial: TermInfo(name: "Gas parziale", what: "Quota con il gas tra 5 e 98%, senza freno.", how: "Molta parzializzazione in uscita di solito indica poca trazione.",
                           unit: "%", source: .computed),
        .lift: TermInfo(name: "Gas chiuso", what: "Quota con il gas sotto il 5% e senza freno.", how: "Può essere inserimento in curva o risparmio.",
                        unit: "%", source: .computed, limit: "I rilasci più corti di un quarto di secondo possono sfuggire."),
        .braking: TermInfo(name: "In frenata", what: "Quota del giro con il freno premuto.", how: "Frenate più corte a parità di velocità in ingresso vogliono dire più grip o più coraggio.",
                           unit: "%", source: .computed),
        .liftCount: TermInfo(name: "Rilasci", what: "Quante volte il gas viene chiuso senza frenare, quanto durano e quante volte precedono una frenata.",
                             how: "Molti rilasci prima delle frenate possono essere risparmio.", source: .computed, limit: rate),
        .brakeCount: TermInfo(name: "Frenate", what: "Quante sono e quanto sono lunghe in media.", how: "Poche e lunghe su una pista da motore, molte e corte su una lenta.",
                              unit: "n, m", source: .computed, limit: rate),
        .exitThrottle: TermInfo(name: "Gas in uscita", what: "Gas medio nei 150 m dopo il punto centrale di ogni curva.", how: "Più è alto, prima il pilota riapre.",
                                unit: "%", source: .computed),
        .clipping: TermInfo(name: "Clipping", what: "Gas a fondo ma velocità che cala: la parte elettrica ha smesso di spingere.",
                            how: "Le barre in fondo alla velocità dicono dove. Quelle più chiare toccano una curva e valgono meno.",
                            unit: "km/h persi", source: .estimated,
                            limit: "La carica della batteria non è pubblica. Anche una salita o il vento fanno calare la velocità: è un indizio, provato su poche piste."),
        .liftAndCoast: TermInfo(name: "Lift and coast", what: "Gas chiuso ad alta velocità prima di frenare.", how: "Serve a risparmiare carburante o a ricaricare la batteria.",
                                unit: "s", source: .estimated, limit: "Il motivo non si vede dai dati."),
    ]

    private static let track: [Term: TermInfo] = [
        .corner: TermInfo(name: "Curva", what: "Numero della curva. Lenta sotto 130 km/h di minima, veloce da 210 in su, media tra le due.",
                          how: "Un clic sulla riga porta lì cursore e zoom.", source: .computed,
                          limit: "La numerazione viene da MultiViewer; se manca, le curve si riconoscono dalla velocità e i numeri non sono ufficiali."),
        .zone: TermInfo(name: "Tempo per tipo di zona", what: "Somma dei tempi in tutte le curve di un tipo, o nei rettilinei a gas pieno oltre 300 m.",
                        how: "Dice se un'auto guadagna nelle curve lente, veloci o in rettilineo.", unit: "s", source: .estimated,
                        limit: "Le curve si ricavano da tratti di lunghezza fissa attorno al punto centrale."),
        .zoneWins: TermInfo(name: "Zone vinte", what: "In quante zone di quel tipo il pilota è il più veloce.", how: "Va letto insieme al tempo: vincere di poco vale poco.",
                            source: .estimated),
        .dominance: TermInfo(name: "Dominio", what: "La pista colorata con chi è più veloce in ognuno dei 40 tratti.", how: "Tratti lunghi dello stesso colore contano, uno isolato no.",
                             source: .estimated, limit: "Sotto 0,1 s in un tratto il colore può essere sbagliato."),
        .timeShare: TermInfo(name: "Quota di tempo", what: "Quanto tempo del tratto è passato a ogni valore.", how: "Le barre di un pilota sommano a 100.",
                             unit: "%", source: .computed),
        .efficiency: TermInfo(name: "Efficienza", what: "Indice: alto se l'auto è veloce sia in media sia in punta.", how: "Zero è la media del gruppo.",
                              unit: "da -1 a +1", source: .estimated, limit: "Non è una misura aerodinamica: scia, motore, carburante e programma di lavoro pesano."),
        .downforce: TermInfo(name: "Carico", what: "Indice: alto se l'auto è veloce nel giro ma non in punta.", how: "Di solito vuol dire più ala.",
                             unit: "da -1 a +1", source: .estimated, limit: "È un indizio, non una misura di carico."),
        .aeroMap: TermInfo(name: "Mappa punta-media", what: "Ogni punto è il giro migliore: velocità media in orizzontale, di punta in verticale.",
                           how: "In alto a destra veloci ovunque, in basso a destra molto carico, in alto a sinistra poco carico.", unit: "km/h",
                           source: .estimated, limit: "Si legge bene in qualifica. Nelle libere carburante e mappe motore confondono."),
    ]

    private static let session: [Term: TermInfo] = [
        .trackTemp: TermInfo(name: "Temperatura della pista", what: "Il calore dell'asfalto.", how: "Pochi gradi cambiano il comportamento delle gomme.", unit: "°C"),
        .airTemp: TermInfo(name: "Temperatura dell'aria", what: "Misurata dalla stazione della pista.", how: "Aria calda è meno densa: meno carico e meno resistenza.", unit: "°C"),
        .humidity: TermInfo(name: "Umidità", what: "Umidità relativa dell'aria.", how: "Se sale mentre la pista si raffredda può arrivare pioggia.", unit: "%"),
        .wind: TermInfo(name: "Vento", what: "Velocità del vento alla stazione meteo.", how: "In un rettilineo a favore o contro cambia la velocità di punta.", unit: "m/s",
                        limit: "È un punto solo: sulla pista può essere diverso."),
        .rain: TermInfo(name: "Pioggia", what: "Quota delle letture in cui la stazione segna pioggia.", how: "Dice se è piovuto, non quanto.", unit: "%"),
        .raceControl: TermInfo(name: "Direzione gara", what: "I messaggi ufficiali: bandiere, indagini, penalità, giri cancellati.",
                               how: "Il giro è quello indicato nel messaggio.", source: .official,
                               limit: "In prove e qualifica il numero del giro nei messaggi è uno in più di quello delle tabelle. I conteggi sono ricavati dai testi."),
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
                Text(i.source.rawValue).fontWeight(.semibold).foregroundStyle(i.source == .estimated ? Color.orange : Theme.dim)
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
                .accessibilityHint("Spiega che cos'è")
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
        .accessibilityHint("Spiega che cos'è")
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
            .accessibilityLabel("Spiegazione")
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
        case .tracce: return "I canali dei giri a confronto, uno sopra l'altro sulla stessa distanza. Trascina per ingrandire, passa per leggere i valori."
        case .mappa: return "La pista vista dall'alto. Il colore dice chi è più veloce, oppure velocità, marcia o gas di un pilota."
        case .valori: return "I numeri di tutti i piloti nel punto del cursore."
        case .dispersione: return "Un canale contro l'altro, un punto ogni 15 metri del tratto visibile."
        case .istogramma: return "Quanto tempo del tratto visibile si passa a ogni valore di un canale."
        case .giri: return "Tutti i giri dei piloti a confronto. Un clic su un giro lo porta nelle tracce."
        case .andamento: return "I tempi giro per giro, con la gomma nel punto e le soste in basso. Un clic su un punto lo mette a confronto."
        case .distacchi: return "Il distacco alla fine di ogni giro, dal primo o dal pilota di riferimento."
        case .confronto: return "I numeri del giro e del tratto visibile, pilota per pilota."
        case .curve: return "Tutte le curve, con la velocità minima di ognuno e chi ci mette meno."
        case .energia: return "I punti in cui l'auto sembra restare senza spinta elettrica o il pilota alza il piede prima di frenare."
        case .sintesi: return "Che cosa distingue i giri a confronto, scritto in parole, e come si usa il gas."
        case .qualifica: return "Tempi, settori e giro ideale in ogni parte della qualifica."
        case .passo: return "Il passo di gara o dei long run: giri puliti, stint, costanza e degrado."
        case .aero: return "Velocità di punta contro velocità media: un indizio di quanta ala usa ogni auto."
        case .contesto: return "Meteo, circuito e messaggi della direzione gara."
        case .classifica: return "La classifica nell'istante del replay."
        case .auto: return "Dove sono le auto in pista nell'istante del replay."
        case .cerchio: return "Le auto su un cerchio, distanziate per tempo: si vede dove si rientrerebbe dopo una sosta."
        case .cronaca: return "Ciò che è successo fino all'istante del replay."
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
        case .classifica, .auto, .cerchio, .cronaca: return [.raceGap, .pitStop, .tyreAge, .neutral]
        }
    }
}
