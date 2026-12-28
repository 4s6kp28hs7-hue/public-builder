import SwiftUI

// MARK: - Il modo di lavoro nella finestra
// In alto si sceglie che cosa si studia; sotto restano solo i fogli di quel modo.

extension WindowState {
    /// Il modo in vista. Un foglio che vale sempre lascia quello di prima.
    var mode: WorkMode { book.sheet.mode == .any ? lastMode : book.sheet.mode }

    /// I fogli della barra, nell'ordine di ⌘1…⌘9.
    var sheets: [Sheet] { book.sheets(in: mode) }

    /// Torna all'ultimo foglio usato in quel modo; se non ce ne sono più, rimette quelli di serie.
    func go(_ m: WorkMode) {
        guard m != mode || book.sheet.mode == .any else { return }
        let mine: [Sheet] = book.sheets.filter { $0.mode == m }
        if let s = mine.first(where: { $0.id == lastSheet[m] }) ?? mine.first { return select(s.id) }
        let set: [Layout] = Self.layouts.filter { l in l.mode == m && Workbook.standard.sheets.contains { $0.name == l.name } }
        for l in set { addLayout(l) }
        if let first = book.sheets.first(where: { $0.mode == m }) { select(first.id) }
    }

    func modeItems() -> [DeskItem] {
        WorkMode.main.enumerated().map { i, m in DeskItem(m.title, detail: "⌥⌘\(i + 1)", checked: m == mode) { self.go(m) } }
    }
}

/// Quattro scelte e una pillola che scorre sotto quella accesa.
struct ModePicker: View {
    @ObservedObject var window: WindowState

    private static let widths: [CGFloat] = WorkMode.main.map { DeskMetrics.width($0.title, size: 12, weight: .semibold) + 24 }

    var body: some View {
        let on: Int = WorkMode.main.firstIndex(of: window.mode) ?? 0
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: Theme.soft)
                .fill(Theme.accent)
                .frame(width: Self.widths[on], height: 22)
                .offset(x: Self.widths[..<on].reduce(0, +))
            HStack(spacing: 0) {
                ForEach(WorkMode.main.indices, id: \.self) { i in
                    Segment(mode: WorkMode.main[i], key: i + 1, on: i == on, width: Self.widths[i]) { window.go(WorkMode.main[i]) }
                }
            }
        }
        .animation(Motion.move, value: on)
        .padding(2)
        .background(Theme.plot, in: RoundedRectangle(cornerRadius: Theme.soft + 2))
        .overlay(RoundedRectangle(cornerRadius: Theme.soft + 2).strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bar.mode")
    }

    private struct Segment: View {
        let mode: WorkMode
        let key: Int
        let on: Bool
        let width: CGFloat
        let pick: () -> Void
        @State private var hover = false

        var body: some View {
            Button(action: pick) {
                Text(mode.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(on ? Color.black : hover ? Theme.text : Theme.dim)
                    .lineLimit(1)
                    .frame(width: width, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("\(mode.title) (⌥⌘\(key))")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("mode.\(mode.rawValue)")
        }
    }
}

/// La sessione aperta non è quella che questo modo studia: lo dice e porta a quella giusta dello stesso fine settimana.
struct SessionHint: View {
    let mode: WorkMode
    @ObservedObject var vm: ViewModel
    @ObservedObject private var catalog = Catalog.shared

    /// Nil: la sessione va bene, o il modo non ne vuole una precisa.
    private var wanted: String? {
        guard let s = vm.session else { return nil }
        if mode == .race, !vm.isRace { return "Race" }
        if mode == .qualifying, s.session_type != "Qualifying" { return "Qualifying" }
        return nil
    }

    var body: some View {
        if let wanted, let s = vm.session, let m = vm.meeting {
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                Text("\(s.title) is open").lineLimit(1)
                if let other = catalog.sessions[m.meeting_key]?.last(where: { $0.session_name == wanted }) {
                    Button("Open \(other.title.lowercased())") { vm.open(other, m) }
                        .buttonStyle(BarButtonStyle(framed: true))
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("hint.open")
                }
            }
            .foregroundStyle(Theme.dim)
            .padding(.leading, 6)
        }
    }
}
