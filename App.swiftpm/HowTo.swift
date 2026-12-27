import SwiftUI

// MARK: - Come si usa: la guida dentro l'app
// Una finestra interna: si trascina e non blocca i pannelli, così si prova ciò che si legge. ⌘/

private struct GuideTopic: Identifiable {
    let name: String
    let icon: String
    let lines: [(head: String, text: String)]
    var id: String { name }
}

private enum Guide {
    static let topics: [GuideTopic] = [
        GuideTopic(name: "Primi passi", icon: "flag.checkered", lines: [
            ("Apri una sessione", "Clic sul titolo in alto o ⌘O. Le sessioni partono dal 2023."),
            ("Scegli i piloti", "Un clic nel navigatore a sinistra li mette a confronto, fino a \(Tune.maxTelemetryDrivers). Il primo è il riferimento: i distacchi si leggono da lui."),
            ("Scegli il giro", "Si parte dal giro migliore. “G12” accanto al pilota apre l'elenco dei suoi giri; oppure clic su un giro nella tabella o nel grafico dei tempi."),
            ("Leggi il grafico", "Passa sulle tracce: pista, curve e valori seguono lo stesso punto."),
            ("Che cosa vuol dire?", "Clic sul nome di una grandezza, di una colonna o di un asse: si apre la spiegazione."),
        ]),
        GuideTopic(name: "Fogli e pannelli", icon: "rectangle.split.3x1", lines: [
            ("Fogli", "Sono le linguette in alto. “+” ne crea uno vuoto o con una disposizione pronta. Clic destro: rinomina, duplica, chiudi. Doppio clic: rinomina."),
            ("Cambiare contenuto", "Clic sul nome del pannello e scegli che cosa mostrare."),
            ("Dividere", "Il pulsante con due riquadri, o il clic destro sull'intestazione, divide a destra o in basso e fa scegliere il contenuto."),
            ("Spostare", "Trascina l'intestazione su un altro pannello: vicino a un bordo si affianca, al centro si scambiano."),
            ("Misure", "Trascina il divisorio; doppio clic lo riporta a metà. Lo stesso vale per i bordi di navigatore e ingegnere."),
            ("Ingrandire", "Doppio clic sull'intestazione, o il pulsante con le frecce. Si torna indietro allo stesso modo."),
            ("Pannelli stretti", "Quando manca spazio restano “…” e ingrandisci: nel menu “…” ci sono tutte le azioni."),
        ]),
        GuideTopic(name: "Mouse e trackpad", icon: "computermouse", lines: [
            ("Passaggio", "Muove il cursore in tutti i pannelli del giro."),
            ("Trascinare", "Sulle tracce seleziona un tratto e lo ingrandisce."),
            ("Rotella o pizzico", "Ingrandisce nel punto del puntatore. Con ⇧, o in orizzontale, sposta."),
            ("Doppio clic", "Sulle tracce torna al giro intero."),
            ("Clic destro", "Apre il menu dell'elemento: grafico, pilota, riga, intestazione, foglio."),
            ("Con le dita", "Tocco e trascinamento muovono il cursore, il pizzico ingrandisce, due dita spostano, il tocco prolungato è il clic destro. Sulle intestazioni si usa “…”."),
        ]),
        GuideTopic(name: "Tastiera", icon: "keyboard", lines: [
            ("⌘K", "Cerca comandi, piloti e sessioni, o scrivi una domanda."),
            ("⌘O  ⌘R", "Apri una sessione, ricaricala."),
            ("⌘1 … ⌘9  ⌘T", "Vai a un foglio, crea un foglio."),
            ("⌘D  ⇧⌘D", "Dividi a destra, dividi in basso."),
            ("⇧⌘↩  ⌃⌘W", "Ingrandisci o riduci il pannello, chiudilo."),
            ("⌘+  ⌘−  ⌘0", "Ingrandisci, riduci, giro intero."),
            ("← →", "Muovono il cursore dopo un clic sulle tracce."),
            ("⌥⌘S  ⌥⌘A", "Navigatore, ingegnere."),
            ("Nei menu", "Frecce per scorrere, Invio per scegliere, Esc per chiudere."),
        ]),
        GuideTopic(name: "Grafici", icon: "chart.xyaxis.line", lines: [
            ("Tracce", "“Canali” sceglie che cosa mostrare: il menu resta aperto per sceglierne più d'uno."),
            ("Distacco", "Sopra lo zero il pilota è dietro al riferimento, sotto è davanti. Se la linea sale sta perdendo tempo."),
            ("Tratto visibile", "S1, S2, S3 e lo zoom valgono per tutti i pannelli del giro: Confronto, X/Y e Distribuzione si ricalcolano lì."),
            ("Tempi e distacchi", "La linea si interrompe dove il giro è fuori scala: una sosta o una neutralizzazione. In basso, il segno della sosta con la gomma nuova."),
            ("Condividere", "“…”, poi “Condividi immagine”: verticale, quadrata o larga, pronta per i social."),
        ]),
        GuideTopic(name: "Replay", icon: "play.rectangle", lines: [
            ("Avviarlo", "Dalla barra in basso o dal menu Replay. La disposizione “Replay” si trova nel “+” dei fogli."),
            ("Muoversi", "Trascina sulla linea del tempo. Spazio: riproduci o pausa. ← →: dieci secondi. ⇧← ⇧→: un giro."),
            ("Niente spoiler", "Con il blocco attivo tempi, ordine e analisi della sessione finita sono coperti. “Mostra lo stesso” scopre un solo pannello."),
            ("Tastiera", "A replay aperto le frecce muovono il tempo; per il cursore del giro usa il puntatore."),
        ]),
        GuideTopic(name: "Ingegnere", icon: "sparkles", lines: [
            ("Che cos'è", "Un'intelligenza artificiale che risponde con i numeri calcolati dall'app e apre il grafico che li mostra."),
            ("Collegarlo", "⌥⌘A e scegli chi risponde: un fornitore con la tua chiave, un server nella tua rete o, dove c'è, il modello del dispositivo. La chiave resta nel Portachiavi."),
            ("Da un grafico", "Il pulsante con le stelline, sull'intestazione di ogni pannello, chiede di spiegarlo."),
            ("Fidarsi il giusto", "Un numero segnato come non verificato non viene dal motore: controllalo sul grafico."),
        ]),
        GuideTopic(name: "Limiti dei dati", icon: "exclamationmark.triangle", lines: [
            ("Da dove vengono", "OpenF1, un progetto indipendente. Flowvis non è un'app ufficiale e non è legata a Formula 1."),
            ("Quando arrivano", "Le sessioni sono disponibili circa 30 minuti dopo la fine."),
            ("Quanto sono fitti", "Circa 3,7 letture al secondo: a 300 km/h una ogni 22 metri. Un punto di frenata non è preciso al metro."),
            ("Che cosa è ufficiale", "Tempi sul giro e settori, al millesimo. Dentro un settore il distacco è ricostruito: sotto un decimo non è un fatto."),
            ("Che cosa è stimato", "Degrado, carburante, cali di spinta elettrica e indici di efficienza e carico: l'app li ricava, nessuno li pubblica."),
            ("Che cosa manca", "Batteria, aerodinamica attiva e temperature delle gomme non sono pubbliche. Dal 2026 il DRS non esiste più."),
        ]),
    ]
}

struct HowToWindow: View {
    let desk: Desk
    @State private var text: String
    @State private var topic = Guide.topics[0].name
    @FocusState private var focused: Bool

    init(desk: Desk, start: String) {
        self.desk = desk
        _text = State(initialValue: start)
    }

    var body: some View {
        DeskWindow("Come si usa Flowvis", id: "howto", size: CGSize(width: 660, height: 520), close: { desk.panel = nil }) {
            GeometryReader { g in
                if g.size.width >= 480 {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            field
                            HLine()
                            ScrollView { list }
                        }
                        .frame(width: 180)
                        .background(Theme.window)
                        VLine()
                        page
                    }
                } else {
                    VStack(spacing: 0) {
                        field
                        HLine()
                        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 2) { chips }.padding(.horizontal, 5) }.frame(height: 28)
                        HLine()
                        page
                    }
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(Theme.dim)
            TextField("Cerca", text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($focused)
                .accessibilityIdentifier("howto.search")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Cancella la ricerca")
            }
        }
        .font(Theme.body)
        .padding(.leading, 9)
        .frame(height: 28)
    }

    private static let glossary = "Grandezze"
    private var names: [(String, String)] { Guide.topics.map { ($0.name, $0.icon) } + [(Self.glossary, "character.book.closed")] }

    private func pick(_ name: String) {
        topic = name
        text = ""
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(names, id: \.0) { n in
                Button { pick(n.0) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: n.1).font(.system(size: 10)).frame(width: 16).foregroundStyle(Theme.dim)
                        Text(n.0).foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                    }
                    .font(Theme.body)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                }
                .buttonStyle(RowButtonStyle(on: text.isEmpty && topic == n.0))
                .accessibilityIdentifier("howto.\(n.0)")
            }
        }
        .padding(.vertical, 4)
    }

    private var chips: some View {
        ForEach(names, id: \.0) { n in
            Button(n.0) { pick(n.0) }.buttonStyle(BarButtonStyle(on: text.isEmpty && topic == n.0)).accessibilityIdentifier("howto.\(n.0)")
        }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if !text.isEmpty { found } else if topic == Self.glossary { terms(Term.allCases) } else { lines }
            }
            .padding(12)
        }
        .id(topic + (text.isEmpty ? "" : "?"))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var lines: some View {
        if let t = Guide.topics.first(where: { $0.name == topic }) {
            if t.name == Guide.topics[0].name { BrandName(size: 18) }
            Text(t.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
            ForEach(t.lines.indices, id: \.self) { i in GuideLine(head: t.lines[i].head, text: t.lines[i].text) }
        }
    }

    private func matches(_ s: String) -> Bool { TextSearch.score(TextSearch.words(text), in: TextSearch.words(s)) != nil }

    @ViewBuilder
    private var found: some View {
        let hits: [(topic: String, head: String, text: String)] = Guide.topics.flatMap { t in
            t.lines.filter { matches("\(t.name) \($0.head) \($0.text)") }.map { (topic: t.name, head: $0.head, text: $0.text) }
        }
        let words: [Term] = Term.allCases.filter { matches("\($0.info.name) \($0.info.what)") }
        if hits.isEmpty && words.isEmpty { Text("Nessun risultato per “\(text)”.").font(Theme.body).foregroundStyle(Theme.dim) }
        ForEach(hits.indices, id: \.self) { i in GuideLine(head: "\(hits[i].topic) · \(hits[i].head)", text: hits[i].text) }
        terms(words)
    }

    private func terms(_ list: [Term]) -> some View {
        ForEach(list) { t in GuideLine(head: t.info.name, text: t.info.what + " " + t.info.how) }
    }
}

private struct GuideLine: View {
    let head: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(head).fontWeight(.semibold).foregroundStyle(Theme.text)
            Text(text).foregroundStyle(Color(white: 0.76)).lineSpacing(1.5)
        }
        .font(Theme.body)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
