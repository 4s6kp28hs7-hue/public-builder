import SwiftUI

// MARK: - Come si usa: la guida dentro l'app
// Una finestra interna: si trascina e non blocca i pannelli, così si prova ciò che si legge. ⌘/

private struct GuideTopic: Identifiable {
    let id: String                      // resta in italiano: è l'identificativo di accessibilità
    let name: String
    let icon: String
    let lines: [(head: String, text: String)]
}

private enum Guide {
    static let topics: [GuideTopic] = [
        GuideTopic(id: "Primi passi", name: "First steps", icon: "flag.checkered", lines: [
            ("Open a session", "Click the title at the top or press ⌘O. Sessions go back to 2023."),
            ("Choose the drivers", "Click them in the sidebar on the left to compare them, up to \(Tune.maxTelemetryDrivers). The first is the reference: deltas are read against it."),
            ("Compare years and laps", "Add a lap, under Comparing, takes any session at this circuit since 2023, or a second lap of the same driver. If the layout was different the lap is refused: its deltas would be false."),
            ("Choose the lap", "You start from the best lap. “L12” next to the driver opens the list of their laps; or click a lap in the table or in the lap times chart."),
            ("Read the chart", "Hover over the traces: track map, corners and values follow the same point."),
            ("What does it mean?", "Click the name of a quantity, a column or an axis to open its explanation."),
        ]),
        GuideTopic(id: "Fogli e pannelli", name: "Sheets and panels", icon: "rectangle.split.3x1", lines: [
            ("Modes", "Single lap, Qualifying, Race and Replay at the top: each has its own sheets, so one-lap pace and race pace never mix. ⌥⌘1 … ⌥⌘4 switch between them. The Session sheet is in every mode."),
            ("Sheets", "They are the tabs under the title. “+” creates an empty one or one with a ready-made layout. Right-click: rename, duplicate, move to another mode, close."),
            ("Changing content", "Click the panel's name and choose what to show."),
            ("Splitting", "The button with two boxes, or a right-click on the header, splits right or down and lets you choose the content."),
            ("Moving", "Drag the header onto another panel: near an edge it goes alongside, in the centre they swap."),
            ("Sizes", "Drag the divider; double-click puts it back in the middle. The same goes for the edges of the sidebar and the engineer."),
            ("Maximising", "Double-click the header, or use the button with the arrows. Go back the same way."),
            ("Narrow panels", "When space runs out only “…” and maximise remain: the “…” menu has every action."),
        ]),
        GuideTopic(id: "Mouse e trackpad", name: "Mouse and trackpad", icon: "computermouse", lines: [
            ("Hover", "Moves the cursor in all the lap panels."),
            ("Drag", "On the traces it selects a stretch and zooms into it."),
            ("Wheel or pinch", "Zooms at the pointer. With ⇧, or horizontally, it pans."),
            ("Double-click", "On the traces it goes back to the whole lap."),
            ("Right-click", "Opens the menu for the item: chart, driver, row, header, sheet."),
            ("With your fingers", "Tap and drag move the cursor, pinch zooms, two fingers pan, a long press is a right-click. On headers use “…”."),
        ]),
        GuideTopic(id: "Tastiera", name: "Keyboard", icon: "keyboard", lines: [
            ("⌘K", "Search commands, drivers and sessions, or type a question."),
            ("⌘O  ⌘R", "Open a session, reload it."),
            ("⌥⌘1 … ⌥⌘4", "Single lap, Qualifying, Race, Replay."),
            ("⌘1 … ⌘9  ⌘T", "Go to a sheet of the current mode, create a sheet."),
            ("⌘D  ⇧⌘D", "Split right, split down."),
            ("⇧⌘↩  ⌃⌘W", "Maximise or restore the panel, close it."),
            ("⌘+  ⌘−  ⌘0", "Zoom in, zoom out, whole lap."),
            ("← →", "Move the cursor after a click on the traces."),
            ("⌥⌘S  ⌥⌘A", "Sidebar, engineer."),
            ("In menus", "Arrows to move, Return to choose, Esc to close."),
        ]),
        GuideTopic(id: "Grafici", name: "Charts", icon: "chart.xyaxis.line", lines: [
            ("Traces", "“Channels” chooses what to show: the menu stays open so you can pick more than one."),
            ("Delta", "Above zero the driver is behind the reference, below it is ahead. If the line rises, the driver is losing time."),
            ("Visible stretch", "S1, S2, S3 and the zoom apply to all the lap panels: Comparison, X/Y plot and Distribution are recalculated there."),
            ("Lap times and gaps", "The line breaks where a lap is off the scale: a pit stop or a neutralisation. At the bottom, the pit stop mark with the new tyre."),
            ("Sharing", "“…”, then “Share image”: portrait, square or wide, ready for social media."),
        ]),
        GuideTopic(id: "Replay", name: "Replay", icon: "play.rectangle", lines: [
            ("Starting it", "From the bar at the bottom or the Replay menu. The panels are in the Replay mode at the top."),
            ("Moving around", "Drag along the timeline. Space: play or pause. ← →: ten seconds. ⇧← ⇧→: one lap."),
            ("Live", "During a session the same button follows it live, but OpenF1 asks for a paid account: Replay menu, “OpenF1 account…”. The label in the bar says how many seconds you are behind the track; the arrow next to it adds a delay to match your TV. You can pause and go back at any time, then click “LIVE”."),
            ("Live telemetry", "Speed, throttle, brake and gear of the selected drivers at that moment, in the replay as in a live session."),
            ("No spoilers", "With the block on, times, order and analysis of the finished session are hidden. “Show anyway” uncovers a single panel."),
            ("Keyboard", "With the replay open the arrows move time; for the lap cursor use the pointer."),
        ]),
        GuideTopic(id: "Ingegnere", name: "Engineer", icon: "sparkles", lines: [
            ("What it is", "An artificial intelligence that answers with the numbers calculated by the app and opens the chart that shows them."),
            ("Connecting it", "⌥⌘A, then choose who answers: a provider with your own key, a server on your network or, where there is one, the on-device model. The key stays in the Keychain."),
            ("From a chart", "The button with the sparkles, on every panel's header, asks for an explanation."),
            ("How far to trust it", "A number marked as not verified does not come from the app: check it on the chart."),
        ]),
        GuideTopic(id: "Limiti dei dati", name: "Data limits", icon: "exclamationmark.triangle", lines: [
            ("Where it comes from", "OpenF1, an independent project. Flowvis is an unofficial app and is not associated with Formula 1."),
            ("When it arrives", "Sessions are available about 30 minutes after they end."),
            ("How dense it is", "About 3.7 readings a second: one every 22 metres at 300 km/h. A braking point is not accurate to the metre."),
            ("What is official", "Lap times and sectors, to the thousandth. Inside a sector the delta is reconstructed: under a tenth it is not a fact."),
            ("What is estimated", "Degradation, fuel, and what lies behind a loss of speed at full throttle: the app derives them, nobody publishes them."),
            ("What is missing", "Battery, active aerodynamics and tyre temperatures are not public. DRS no longer exists from 2026."),
        ]),
    ]
}

struct HowToWindow: View {
    let desk: Desk
    @State private var text: String
    @State private var topic = Guide.topics[0].id
    @FocusState private var focused: Bool

    init(desk: Desk, start: String) {
        self.desk = desk
        _text = State(initialValue: start)
    }

    var body: some View {
        DeskWindow("How to use Flowvis", id: "howto", size: CGSize(width: 660, height: 520), close: { desk.panel = nil }) {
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
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($focused)
                .accessibilityIdentifier("howto.search")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Clear search")
            }
        }
        .font(Theme.body)
        .padding(.leading, 9)
        .frame(height: 28)
    }

    private static let glossary = "Grandezze"
    private var names: [(id: String, name: String, icon: String)] {
        Guide.topics.map { ($0.id, $0.name, $0.icon) } + [(Self.glossary, "Glossary", "character.book.closed")]
    }

    private func pick(_ id: String) {
        topic = id
        text = ""
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(names, id: \.id) { n in
                Button { pick(n.id) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: n.icon).font(.system(size: 10)).frame(width: 16).foregroundStyle(Theme.dim)
                        Text(n.name).foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                    }
                    .font(Theme.body)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                }
                .buttonStyle(RowButtonStyle(on: text.isEmpty && topic == n.id))
                .accessibilityIdentifier("howto.\(n.id)")
            }
        }
        .padding(.vertical, 4)
    }

    private var chips: some View {
        ForEach(names, id: \.id) { n in
            Button(n.name) { pick(n.id) }.buttonStyle(BarButtonStyle(on: text.isEmpty && topic == n.id)).accessibilityIdentifier("howto.\(n.id)")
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
        if let t = Guide.topics.first(where: { $0.id == topic }) {
            if t.id == Guide.topics[0].id { BrandName(size: 18) }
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
        if hits.isEmpty && words.isEmpty { Text("No results for “\(text)”.").font(Theme.body).foregroundStyle(Theme.dim) }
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
