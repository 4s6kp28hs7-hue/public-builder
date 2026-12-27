import SwiftUI

// MARK: - Cronaca: l'ultima cosa successa sta in cima

struct ChroniclePane: View {
    @ObservedObject var window: WindowState
    @ObservedObject var replay: ReplayModel
    @AppStorage("replay.cronaca") private var saved = "control,flag,pit,overtake,radio"

    var body: some View {
        ReplayGate(window: window, replay: replay, id: "chronicle",
                   text: "Che cosa succede, in ordine: direzione gara, bandiere, soste, sorpassi, radio.") {
            GeometryReader { g in
                VStack(spacing: 0) {
                    ChronicleFilter(saved: $saved, short: g.size.width < 480)
                    HLine()
                    list
                }
            }
        }
    }

    private var list: some View {
        ChronicleList(replay: replay, vm: window.vm, radio: replay.radio, seen: replay.seen,
                      kinds: ChronicleFilter.read(saved))
    }
}

private struct ChronicleFilter: View {
    @Binding var saved: String
    let short: Bool

    static func read(_ s: String) -> Set<ChronicleKind> {
        Set(s.split(separator: ",").compactMap { ChronicleKind(rawValue: String($0)) })
    }

    var body: some View {
        let on = Self.read(saved)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 1) {
                ForEach(ChronicleKind.allCases) { k in button(k, on.contains(k)) }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 24)
        .background(Theme.header)
    }

    private func button(_ k: ChronicleKind, _ on: Bool) -> some View {
        Button { toggle(k) } label: {
            HStack(spacing: 4) {
                Image(systemName: k.icon).font(.system(size: 9))
                if !short { Text(k.title).font(Theme.small) }
            }
        }
        .buttonStyle(BarButtonStyle(on: on))
        .foregroundStyle(on ? Color.primary : Color.secondary)
        .help(k.title)
        .accessibilityLabel(k.title)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("chronicle.filter.\(k.rawValue)")
    }

    private func toggle(_ k: ChronicleKind) {
        var s = Self.read(saved)
        if s.remove(k) == nil { s.insert(k) }
        saved = ChronicleKind.allCases.filter { s.contains($0) }.map { $0.rawValue }.joined(separator: ",")
    }
}

extension ChronicleKind {
    var icon: String {
        switch self {
        case .control: return "text.bubble"
        case .flag: return "flag.fill"
        case .blue: return "flag"
        case .pit: return "wrench.fill"
        case .overtake: return "arrow.up.arrow.down"
        case .radio: return "antenna.radiowaves.left.and.right"
        }
    }
}

private struct ChronicleList: View {
    let replay: ReplayModel                         // non osservato: basta `seen`
    @ObservedObject var vm: ViewModel
    @ObservedObject var radio: RadioPlayer
    let seen: Int
    let kinds: Set<ChronicleKind>

    var body: some View {
        let rows: [ChronicleItem] = replay.items.prefix(seen).filter { kinds.contains($0.kind) }.reversed()
        ScrollView {
            LazyVStack(spacing: 0) {
                if rows.isEmpty { Text("Ancora niente.").foregroundStyle(.secondary).padding(8) }
                ForEach(rows) { row($0) }
            }
        }
        .font(Theme.small.monospacedDigit())
        .accessibilityIdentifier("chronicle")
    }

    private func row(_ i: ChronicleItem) -> some View {
        HStack(spacing: 0) {
            Button { replay.seek(to: i.time) } label: {
                ChronicleLine(item: i, name: i.driver.map { replay.label($0) }, tint: i.driver.map { replay.tint($0, vm) } ?? .gray)
            }
            .buttonStyle(RowButtonStyle())
            .help("Porta il replay a questo istante")
            .accessibilityIdentifier("chronicle.row.\(i.id)")
            if let u = i.url { listen(u, i.id) }
        }
    }

    private func listen(_ url: String, _ id: Int) -> some View {
        let on = radio.playing == url
        let bad = radio.failed == url
        return Button { radio.toggle(url) } label: {
            Image(systemName: on ? "stop.fill" : bad ? "exclamationmark.triangle" : "play.fill").font(.system(size: 9))
        }
        .buttonStyle(BarButtonStyle(on: on))
        .help(bad ? "Messaggio non disponibile: riprova" : on ? "Ferma" : "Ascolta")
        .accessibilityLabel(on ? "Ferma il messaggio radio" : "Ascolta il messaggio radio")
        .accessibilityIdentifier("chronicle.radio.\(id)")
    }
}

private struct ChronicleLine: View {
    let item: ChronicleItem
    let name: String?
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(ReplayText.time(item.time)).foregroundStyle(.secondary).fixedSize()
            if let l = item.lap { Text("G\(l)").foregroundStyle(.secondary).frame(width: 26, alignment: .leading) }
            Image(systemName: item.kind.icon).font(.system(size: 9)).foregroundStyle(color).frame(width: 12)
            if let name { Text(name).fontWeight(.semibold).foregroundStyle(tint).fixedSize() }
            Text(item.text).lineLimit(3).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(minHeight: Theme.row)
    }

    private var color: Color {
        switch item.kind {
        case .flag, .blue: return ReplayTint.flag(item.flag)
        case .pit: return ReplayTint.blue
        default: return Color(white: 0.6)
        }
    }
}
