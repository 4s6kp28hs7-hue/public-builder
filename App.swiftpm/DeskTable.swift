import SwiftUI

// MARK: - Tabella densa: righe da 20 pt, colonne che si adattano alla larghezza del pannello

struct DeskColumn {
    let title: String
    let width: CGFloat                  // minima
    var term: Term?
    var rank = 0                        // 0: c'è sempre; più alto, prima sparisce in un pannello stretto
    var leading = false
}

struct DeskCell {
    var text = ""
    var color = Theme.text
    var bold = false
    var mark: Color?                    // barretta del pilota
    var bar: Double?                    // 0...1: barra dietro il numero
    var tyre: String?                   // lettera della mescola, prima del testo
    var struck = false
    var term: Term?                     // nome di una grandezza: un clic la spiega

    static func name(_ text: String, _ term: Term?) -> DeskCell { DeskCell(text: text, color: Theme.dim, term: term) }

    static func dim(_ text: String) -> DeskCell { DeskCell(text: text, color: Theme.dim) }

    static func best(_ text: String, _ isBest: Bool, _ color: Color = Theme.best) -> DeskCell {
        DeskCell(text: text, color: isBest ? color : Theme.text, bold: isBest)
    }
}

struct DeskRow: Identifiable {
    let id: Int
    let cells: [DeskCell]
    var on = false
    var tint = Theme.accent
    var near = false                    // sotto il cursore comune
    var cut = false                     // linea rossa sopra: da qui in giù eliminati
    var spoken: String?                 // per VoiceOver, se le celle non bastano
    var menu: (() -> [DeskItem])?
    var action: (() -> Void)?
}

/// Quali colonne ci stanno e quanto sono larghe.
struct DeskTableLayout {
    static let gap: CGFloat = 6
    static let pad: CGFloat = 7

    let shown: [Int]
    let widths: [CGFloat]
    let total: CGFloat

    init(_ columns: [DeskColumn], width: CGFloat) {
        var keep = Array(columns.indices)
        func sum() -> CGFloat {
            keep.reduce(2 * Self.pad) { $0 + columns[$1].width } + CGFloat(max(keep.count - 1, 0)) * Self.gap
        }
        while sum() > width, let worst = keep.filter({ columns[$0].rank > 0 }).max(by: { columns[$0].rank < columns[$1].rank }) {
            keep.removeAll { $0 == worst }
        }
        // Un po' d'aria dove c'è posto, ma i numeri restano vicini al nome
        let bare: CGFloat = keep.reduce(0) { $0 + columns[$1].width }
        let grow: CGFloat = bare > 0 ? min(max((width - sum()) / bare, 0), 0.6) + 1 : 1
        shown = keep
        widths = keep.map { (columns[$0].width * grow).rounded(.down) }
        total = widths.reduce(2 * Self.pad, +) + CGFloat(max(keep.count - 1, 0)) * Self.gap
    }

    static func fits(_ columns: [DeskColumn], in width: CGFloat) -> Bool { DeskTableLayout(columns, width: width).shown.count == columns.count }
}

struct DeskTable: View {
    let columns: [DeskColumn]
    let rows: [DeskRow]
    let width: CGFloat
    var id = "table"

    var body: some View {
        let layout = DeskTableLayout(columns, width: width)
        if layout.total > width + 1 {
            ScrollView(.horizontal, showsIndicators: false) { grid(layout).frame(width: layout.total) }
        } else {
            grid(layout)
        }
    }

    private func grid(_ layout: DeskTableLayout) -> some View {
        VStack(spacing: 0) {
            DeskTableHeader(columns: columns, layout: layout)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                DeskTableRow(row: row, columns: columns, layout: layout, odd: i % 2 == 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

struct DeskTableHeader: View {
    let columns: [DeskColumn]
    let layout: DeskTableLayout

    var body: some View {
        HStack(spacing: DeskTableLayout.gap) {
            ForEach(layout.shown.indices, id: \.self) { k in
                let c = columns[layout.shown[k]]
                TermLabel(c.title, c.term)
                    .lineLimit(1)
                    .frame(width: layout.widths[k], alignment: c.leading ? .leading : .trailing)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, DeskTableLayout.pad)
        .frame(height: 18)
        .background(Theme.header)
        .overlay(alignment: .bottom) { HLine() }
    }
}

struct DeskTableRow: View {
    let row: DeskRow
    let columns: [DeskColumn]
    let layout: DeskTableLayout
    let odd: Bool
    @Environment(\.deskStill) private var still

    @ViewBuilder
    var body: some View {
        if let menu = row.menu, !still {
            press.deskContext(menu)
        } else {
            press
        }
    }

    @ViewBuilder
    private var press: some View {
        if let action = row.action {
            Button(action: action) { cells }
                .buttonStyle(RowButtonStyle(on: row.on, tint: row.tint))
                .accessibilityLabel(spoken)
                .accessibilityAddTraits(row.on ? .isSelected : [])
        } else {
            cells.accessibilityElement(children: .contain).accessibilityLabel(spoken)
        }
    }

    private var spoken: String {
        if let s = row.spoken { return s }
        return row.cells.indices.filter { !row.cells[$0].text.isEmpty && $0 < columns.count }
            .map { columns[$0].title.isEmpty ? row.cells[$0].text : "\(columns[$0].title) \(row.cells[$0].text)" }
            .joined(separator: ", ")
    }

    private var cells: some View {
        HStack(spacing: DeskTableLayout.gap) {
            ForEach(layout.shown.indices, id: \.self) { k in
                let i = layout.shown[k]
                if i < row.cells.count {
                    DeskCellView(cell: row.cells[i], leading: columns[i].leading, width: layout.widths[k])
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DeskTableLayout.pad)
        .frame(height: Theme.row)
        .background(Color.white.opacity(row.near ? 0.07 : odd ? 0.022 : 0))
        .overlay(alignment: .leading) { if row.near { Rectangle().fill(Color.white).frame(width: 2) } }
        .overlay(alignment: .top) { if row.cut { Rectangle().fill(Color.red.opacity(0.8)).frame(height: 1) } }
    }
}

private struct DeskCellView: View {
    let cell: DeskCell
    let leading: Bool
    let width: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            if let m = cell.mark { Rectangle().fill(m).frame(width: 3, height: 12) }
            if let t = cell.tyre { TyreLetter(compound: t) }
            TermLabel(cell.text, cell.term)
                .fontWeight(cell.bold ? .bold : .regular)
                .foregroundStyle(cell.color)
                .strikethrough(cell.struck)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(Theme.small.monospacedDigit())
        .frame(width: width, alignment: leading ? .leading : .trailing)
        .background(alignment: .trailing) { fill }
    }

    @ViewBuilder
    private var fill: some View {
        if let b = cell.bar {
            Rectangle().fill(Color.white.opacity(0.10)).frame(width: max((width + 3) * CGFloat(min(max(b, 0), 1)), 1), height: 14).offset(x: 3)
        }
    }
}

/// Lettera della gomma col suo colore: mai solo il colore.
struct TyreLetter: View {
    let compound: String?

    var body: some View {
        Text(compound == nil || normCompound(compound) == "UNKNOWN" ? "?" : String(normCompound(compound).prefix(1)))
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(compoundColor(compound))
            .frame(width: 10)
            .accessibilityLabel(normCompound(compound).lowercased())
    }
}

/// Titolo di una parte dentro un pannello; un clic sul nome lo spiega.
struct DeskHeading: View {
    let title: String
    var term: Term?
    var detail = ""

    var body: some View {
        HStack(spacing: 8) {
            TermLabel(title, term).foregroundStyle(Theme.text).fontWeight(.semibold)
            Text(detail).foregroundStyle(Theme.dim)
            Spacer(minLength: 0)
        }
        .font(Theme.small)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .frame(height: Theme.row)
        .background(Theme.window)
        .overlay(alignment: .top) { HLine() }
    }
}

/// Quale valore è il migliore; nil se sono tutti uguali o ce n'è uno solo.
func bestIndex(_ vals: [Double?], lower: Bool) -> Int? {
    let present: [Double] = vals.compactMap { $0 }
    guard present.count > 1, Set(present).count > 1, let target = lower ? present.min() : present.max() else { return nil }
    return vals.firstIndex { $0 == target }
}

/// Le voci comuni del clic destro su un pilota.
@MainActor
func driverMenu(_ vm: ViewModel, _ d: Driver, lap: Int? = nil) -> [DeskItem] {
    let on: Bool = vm.selected.contains(d)
    var out: [DeskItem] = [.title(d.full_name ?? d.label)]
    out.append(DeskItem(on ? "Remove from comparison" : "Add to comparison", enabled: on || vm.fastest(d) != nil) { vm.toggle(d) })
    out.append(DeskItem("Only \(d.label)", enabled: vm.fastest(d) != nil) { vm.solo(d) })
    out.append(DeskItem("Use as reference", checked: vm.selected.first == d, enabled: on) { vm.makeReference(d) })
    out.append(DeskItem("Compare another lap of \(d.label)", icon: "plus", enabled: on && vm.selected.count < Tune.maxTelemetryDrivers) { vm.addAnother(d) })
    if let lap {
        out.append(.separator)
        out.append(DeskItem("Open lap \(lap) in the traces", enabled: vm.lap(lap, of: d) != nil) {
            Task { await vm.analyzeLap(driver: d, lap: lap) }
        })
    }
    return out
}
