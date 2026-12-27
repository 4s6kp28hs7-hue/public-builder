import SwiftUI

// MARK: - ⌘K: comandi, piloti e sessioni di ogni anno

private struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let words: [String]
    let run: () -> Void

    init(_ title: String, detail: String, icon: String, also: String = "", id: String? = nil, run: @escaping () -> Void) {
        self.id = id ?? "\(detail)/\(title)"
        self.title = title
        self.detail = detail
        self.icon = icon
        self.words = TextSearch.words(title + " " + also)
        self.run = run
    }
}

struct CommandPalette: View {
    @ObservedObject var window: WindowState
    @ObservedObject var vm: ViewModel
    @ObservedObject private var catalog = Catalog.shared
    @State private var text = ""
    @State private var index = 0
    @State private var items: [PaletteItem] = []
    @FocusState private var focused: Bool

    private var results: [PaletteItem] {
        let q = TextSearch.words(text)
        if q.isEmpty { return Array(items.prefix(12)) }
        let scored = items.enumerated().compactMap { i, item -> (Int, Int, PaletteItem)? in
            TextSearch.score(q, in: item.words).map { ($0, i, item) }
        }
        return scored.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.prefix(40).map { $0.2 }
    }

    var body: some View {
        let list = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                field(list)
                Divider()
                rows(list)
            }
            .frame(maxWidth: 580)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line))
            .shadow(radius: 30)
            .padding(.horizontal, 20)
            .padding(.top, 60)
        }
        .onAppear {
            items = build()
            focused = true
        }
        .onChange(of: vm.drivers) { _, _ in items = build() }
        .task {
            // La prima volta scarica i calendari; poi arrivano dal disco
            let current = catalog.years.last
            for y in catalog.years.reversed() where y == current || catalog.meetings[y] == nil {
                await catalog.load(y)
                items = build()
            }
        }
    }

    private func field(_ list: [PaletteItem]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Comando, pilota o sessione: “monza 25 q”", text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .accessibilityIdentifier("palette.field")
                .onKeyPress(.upArrow) {
                    index = max(index - 1, 0)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    index = min(index + 1, max(list.count - 1, 0))
                    return .handled
                }
                .onKeyPress(.escape) {
                    close()
                    return .handled
                }
                .onSubmit { if list.indices.contains(index) { pick(list[index]) } }
                .onChange(of: text) { _, _ in index = 0 }
        }
        .font(.title3)
        .padding(14)
    }

    private func rows(_ list: [PaletteItem]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if list.isEmpty { Text("Nessun risultato").foregroundStyle(.secondary).padding(20) }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        Button { pick(item) } label: { row(item, on: i == index) }
                            .buttonStyle(.plain)
                            .id(i)
                            .onHover { if $0 { index = i } }
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 380)
            .onChange(of: index) { _, new in reader.scrollTo(new) }
        }
    }

    private func row(_ item: PaletteItem, on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon).frame(width: 22).foregroundStyle(.secondary)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(item.detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(on ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private func close() { window.showPalette = false }

    private func pick(_ item: PaletteItem) {
        close()
        item.run()
    }

    private func build() -> [PaletteItem] {
        let window = window
        let vm = vm
        var out: [PaletteItem] = AppSection.allCases.enumerated().map { i, s in
            PaletteItem(s.title, detail: "Sezione · ⌘\(i + 1)", icon: s.icon) { vm.section = s }
        }
        out += [
            PaletteItem("Apri sessione", detail: "Comando · ⌘O", icon: "calendar") { window.showSessions = true },
            PaletteItem("Usa i giri più veloci", detail: "Comando", icon: "bolt") { vm.useFastestLaps() },
            PaletteItem("Giro intero", detail: "Comando · ⌘0", icon: "arrow.left.and.right") { vm.focus.reset() },
            PaletteItem("Mostra o nascondi l'ispettore", detail: "Comando · ⌥⌘I", icon: "sidebar.trailing") { window.toggleInspector() },
            PaletteItem("Mostra o nascondi il pannello in basso", detail: "Comando · ⌘J", icon: "rectangle.bottomthird.inset.filled") { window.showPanel.toggle() },
        ]
        for d in vm.drivers where vm.bestTime(d) != nil {
            let on = vm.selected.contains(d)
            out.append(PaletteItem("\(d.full_name ?? d.label)", detail: on ? "Togli dal confronto" : "Aggiungi al confronto", icon: "person",
                                   also: "\(d.label) \(d.driver_number) \(d.team_name ?? "")", id: "driver/\(d.driver_number)") {
                vm.section = .telemetria
                vm.toggle(d)
            })
        }
        for y in catalog.years.reversed() {
            for m in catalog.meetings[y] ?? [] {
                for s in catalog.sessions[m.meeting_key] ?? [] {
                    let place = [m.circuit_short_name, m.location, m.country_name, s.session_name].compactMap { $0 }.joined(separator: " ")
                    out.append(PaletteItem("\(m.circuit_short_name ?? m.meeting_name) \(y) · \(s.title)", detail: "Sessione", icon: s.icon,
                                           also: m.meeting_name + " " + place, id: "session/\(s.session_key)") { vm.open(s, m) })
                }
            }
        }
        return out
    }
}
