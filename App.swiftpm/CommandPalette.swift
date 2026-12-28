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
        if q.isEmpty { return Array(items.prefix(14)) }
        let scored = items.enumerated().compactMap { i, item -> (Int, Int, PaletteItem)? in
            TextSearch.score(q, in: item.words).map { ($0, i, item) }
        }
        let found = scored.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 > $1.0 }.prefix(40).map { $0.2 }
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let window = window
        return found + [PaletteItem("Ask: \(question)", detail: "Engineer", icon: "sparkles", id: "ask") { window.assistant.ask(question) }]
    }

    var body: some View {
        let list = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                field(list)
                HLine()
                rows(list)
            }
            .frame(maxWidth: 580)
            .deskFrame()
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
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
            TextField("Command, driver, session (“monza 25 q”) or question", text: $text)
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
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private func rows(_ list: [PaletteItem]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if list.isEmpty { Text("No results").foregroundStyle(Theme.dim).padding(20) }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                        Button { pick(item) } label: { row(item, on: i == index) }
                            .buttonStyle(.plain)
                            .id(i)
                            .onHover { if $0 { index = i } }
                    }
                }
                .padding(4)
            }
            .frame(maxHeight: 380)
            .onChange(of: index) { _, new in reader.scrollTo(new) }
        }
    }

    private func row(_ item: PaletteItem, on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon).frame(width: 22).foregroundStyle(Theme.dim)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(item.detail).font(Theme.small).foregroundStyle(Theme.dim)
        }
        .font(Theme.body)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(on ? Theme.pick : .clear, in: RoundedRectangle(cornerRadius: Theme.soft))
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
        let near: [Int] = window.sheets.map { $0.id }
        var out: [PaletteItem] = window.book.sheets.map { s in
            let key: String = near.firstIndex(of: s.id).flatMap { $0 < 9 ? " · ⌘\($0 + 1)" : nil } ?? ""
            return PaletteItem(s.name, detail: s.mode.title + " sheet" + key, icon: "rectangle.split.3x1", id: "sheet/\(s.id)") { window.select(s.id) }
        }
        for (i, m) in WorkMode.main.enumerated() {
            out.append(PaletteItem("Go to \(m.title)", detail: "Mode · ⌥⌘\(i + 1)", icon: "square.grid.2x2", id: "mode/\(m.rawValue)") { window.go(m) })
        }
        out += [
            PaletteItem("Open session", detail: "Command · ⌘O", icon: "calendar") { window.showSessions = true },
            PaletteItem("Use fastest laps", detail: "Command", icon: "bolt") { vm.useFastestLaps() },
            PaletteItem("Whole lap", detail: "Command · ⌘0", icon: "arrow.left.and.right") { vm.focus.reset() },
            PaletteItem("New sheet", detail: "Command · ⌘T", icon: "plus.rectangle") { window.newSheet() },
            PaletteItem("Sidebar", detail: "Command · ⌥⌘S", icon: "sidebar.leading") { window.showSidebar.toggle() },
            PaletteItem("Engineer", detail: "Command · ⌥⌘A", icon: "sparkles") { window.showAssistant.toggle() },
            PaletteItem("Add a lap to the comparison", detail: "Any session or year at this circuit", icon: "plus", also: "compare years season same driver confronta anni giro") { window.desk.panel = .addLap },
            PaletteItem("OpenF1 account", detail: "For live sessions", icon: "dot.radiowaves.left.and.right", also: "live diretta sign in login") { window.desk.panel = .account },
            PaletteItem("How to use Flowvis", detail: "Guide · ⌘/", icon: "questionmark.circle", also: "help manual aiuto come si usa") { window.desk.panel = .howTo("") },
            PaletteItem("Share panel as image", detail: "Command", icon: "square.and.arrow.up", also: "png social photo foto") {
                if let p = window.target.flatMap({ window.pane($0) }) { window.share(p) }
            },
        ]
        for d in vm.drivers where vm.bestTime(d) != nil {
            let on = vm.selected.contains(d)
            out.append(PaletteItem("\(d.full_name ?? d.label)", detail: on ? "Remove from comparison" : "Add to comparison", icon: "person",
                                   also: "\(d.label) \(d.driver_number) \(d.team_name ?? "")", id: "driver/\(d.driver_number)") {
                vm.toggle(d)
            })
        }
        for k in PaneKind.allCases {
            out.append(PaletteItem("Panel: \(k.title)", detail: "Add on the right", icon: "rectangle.split.2x1", id: "pane/\(k.rawValue)") { window.split(nil, .row, k) })
        }
        for l in WindowState.layouts {
            out.append(PaletteItem("Layout: \(l.name)", detail: "New sheet", icon: "rectangle.split.3x1", id: "layout/\(l.name)") { window.addLayout(l) })
        }
        for t in Term.allCases {
            out.append(PaletteItem("What is: \(t.info.name)", detail: "Guide", icon: "character.book.closed", id: "term/\(t.rawValue)") { window.desk.panel = .howTo(t.info.name) })
        }
        for y in catalog.years.reversed() {
            for m in catalog.meetings[y] ?? [] {
                for s in catalog.sessions[m.meeting_key] ?? [] {
                    let place = [m.circuit_short_name, m.location, m.country_name, s.session_name].compactMap { $0 }.joined(separator: " ")
                    out.append(PaletteItem("\(m.circuit_short_name ?? m.meeting_name) \(y) · \(s.title)", detail: "Session", icon: s.icon,
                                           also: m.meeting_name + " " + place, id: "session/\(s.session_key)") { vm.open(s, m) })
                }
            }
        }
        return out
    }
}
