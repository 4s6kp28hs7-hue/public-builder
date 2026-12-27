import SwiftUI

// MARK: - Scelta della sessione: tendina sotto il titolo
// Clic fuori o Esc: chiude. ↑↓ Gran Premio, ←→ sessione, Invio apre.

struct SessionBrowser: View {
    @ObservedObject var vm: ViewModel
    @Binding var show: Bool
    @ObservedObject private var catalog = Catalog.shared
    @State private var year = 0
    @State private var picked: Meeting?
    @State private var mark: Int?                   // sessione scelta con la tastiera

    private var meetings: [Meeting] { catalog.meetings[year] ?? [] }

    private var sessions: [Session] {
        guard let m = picked, m.year == year else { return [] }
        return catalog.sessions[m.meeting_key] ?? []
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).contentShape(Rectangle()).ignoresSafeArea()
                    .onTapGesture { show = false }
                    .accessibilityHidden(true)
                KeyCatcher(onKey: press).frame(width: 1, height: 1)
                panel
                    .frame(width: min(520, g.size.width - 16), height: min(560, g.size.height - Theme.bar - 16))
                    .deskFrame()
                    .offset(x: min(102, max(g.size.width - 528, 8)), y: Theme.bar + 2)
            }
        }
        .onAppear {
            year = vm.year > 0 ? vm.year : (catalog.years.last ?? Catalog.firstYear)
            picked = vm.meeting
        }
        .task(id: year) {
            guard year > 0 else { return }
            await catalog.load(year)
            if picked?.year != year { picked = catalog.meetings[year]?.first }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { show = false }
        .accessibilityIdentifier("sessions")
    }

    private var panel: some View {
        VStack(spacing: 0) {
            years
            HLine()
            HStack(spacing: 0) {
                meetingList
                VLine()
                sessionList.frame(width: 190)
            }
        }
    }

    private var years: some View {
        HStack(spacing: 2) {
            ForEach(catalog.years, id: \.self) { y in
                Button(String(y)) { year = y }
                    .buttonStyle(BarButtonStyle(on: y == year))
                    .accessibilityAddTraits(y == year ? .isSelected : [])
                    .accessibilityIdentifier("sessions.year.\(String(y))")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(height: 28)
        .background(Theme.header)
    }

    private var meetingList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if catalog.meetings[year] != nil {
                        if meetings.isEmpty { PaneNote(text: "Nessuna sessione.") }
                        ForEach(meetings) { m in
                            row(m.meeting_name, m.circuit_short_name ?? "", on: picked?.meeting_key == m.meeting_key) { pick(m) }
                                .id(m.meeting_key)
                                .accessibilityIdentifier("sessions.meeting.\(m.meeting_key)")
                        }
                    } else if let e = catalog.errorText {
                        PaneNote(text: e, kind: .problem)
                    } else {
                        PaneNote(text: "Carico il calendario…", kind: .wait)
                    }
                }
                .padding(.vertical, 3)
            }
            .onChange(of: picked?.meeting_key) { _, k in if let k { reader.scrollTo(k) } }
        }
        .frame(maxWidth: .infinity)
    }

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(sessions.indices, id: \.self) { i in
                    row(sessions[i].title, "", on: mark == i || (mark == nil && vm.session?.session_key == sessions[i].session_key)) { open(i) }
                        .accessibilityIdentifier("sessions.session.\(sessions[i].session_key)")
                }
            }
            .padding(.vertical, 3)
        }
    }

    private func row(_ title: String, _ detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).foregroundStyle(Theme.text)
                Spacer(minLength: 4)
                Text(detail).font(Theme.small).foregroundStyle(Theme.dim)
            }
            .font(Theme.body)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 22)
        }
        .buttonStyle(RowButtonStyle(on: on))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func pick(_ m: Meeting) {
        picked = m
        mark = nil
    }

    private func open(_ i: Int) {
        guard let m = picked, sessions.indices.contains(i) else { return }
        vm.open(sessions[i], m)
        show = false
    }

    private func press(_ k: Desk.Key) {
        switch k {
        case .up, .down:
            guard !meetings.isEmpty else { return }
            let now: Int = meetings.firstIndex { $0.meeting_key == picked?.meeting_key } ?? 0
            pick(meetings[min(max(now + (k == .up ? -1 : 1), 0), meetings.count - 1)])
        case .left, .right:
            guard !sessions.isEmpty else { return }
            let start: Int = k == .left ? sessions.count : -1
            mark = min(max((mark ?? start) + (k == .left ? -1 : 1), 0), sessions.count - 1)
        case .enter: open(mark ?? sessions.count - 1)
        case .escape: show = false
        }
    }
}
