import SwiftUI

// MARK: - Scelta della sessione

struct SessionBrowser: View {
    @ObservedObject var vm: ViewModel
    @Binding var show: Bool
    @ObservedObject private var catalog = Catalog.shared
    @State private var year = 0
    @State private var picked: Meeting?

    var body: some View {
        VStack(spacing: 0) {
            Picker("Anno", selection: $year) {
                ForEach(catalog.years, id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(8)
            Divider()
            HStack(spacing: 0) {
                meetingList
                Divider()
                sessionList
            }
        }
        .frame(minWidth: 320, idealWidth: 560, minHeight: 360, idealHeight: 480)
        .onAppear {
            year = vm.year > 0 ? vm.year : (catalog.years.last ?? Catalog.firstYear)
            picked = vm.meeting
        }
        .task(id: year) {
            guard year > 0 else { return }
            await catalog.load(year)
            if picked?.year != year { picked = catalog.meetings[year]?.first }
        }
    }

    private var meetingList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let list = catalog.meetings[year] {
                    if list.isEmpty { Text("Nessuna sessione.").foregroundStyle(.secondary).padding() }
                    ForEach(list) { m in
                        row(m.meeting_name, m.circuit_short_name ?? "", "", on: picked?.meeting_key == m.meeting_key) { picked = m }
                    }
                } else if let e = catalog.errorText {
                    Text(e).font(.footnote).foregroundStyle(.orange).padding()
                } else {
                    ProgressView().padding()
                }
            }
            .padding(4)
        }
        .frame(maxWidth: .infinity)
    }

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let m = picked, m.year == year {
                    ForEach(catalog.sessions[m.meeting_key] ?? []) { s in
                        row(s.title, "", s.icon, on: vm.session?.session_key == s.session_key) {
                            vm.open(s, m)
                            show = false
                        }
                    }
                }
            }
            .padding(4)
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ title: String, _ detail: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !icon.isEmpty { Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary) }
                Text(title).font(Theme.body).lineLimit(1)
                if !detail.isEmpty { Text(detail).font(Theme.small).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(on: on))
    }
}
