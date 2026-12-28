import SwiftUI

// MARK: - Diretta: etichetta nella barra e account

/// "LIVE −4 s": quanto è indietro ciò che si vede. Il clic riporta alla diretta, il menu la ritarda per seguire la TV.
struct LiveChip: View {
    @ObservedObject var replay: ReplayModel
    let live: ReplayModel.Live

    var body: some View {
        HStack(spacing: 1) {
            Button { replay.goLive() } label: {
                HStack(spacing: 4) {
                    Circle().fill(color).frame(width: 6, height: 6)
                    Text(title).fontWeight(.semibold)
                }
            }
            .buttonStyle(BarButtonStyle(on: live.following))
            .help(help)
            .accessibilityIdentifier("live.go")
            DeskMenuButton("live.delay", items: delays) { Image(systemName: "chevron.down").font(.system(size: 8)) }
                .help("Delay the data to match your TV")
                .accessibilityLabel("TV delay")
        }
        .fixedSize()
    }

    private var color: Color {
        if !live.connected { return ReplayTint.red }
        if live.waiting { return Color(white: 0.6) }
        if live.silent { return ReplayTint.orange }
        return live.following ? ReplayTint.green : Color(white: 0.6)
    }

    private var title: String {
        if !live.connected { return "RECONNECTING" }
        if live.waiting { return "WAITING" }
        if live.silent { return "NO DATA" }
        return "LIVE" + (live.behind.map { " −\(max($0, 0)) s" } ?? "")
    }

    private var help: String {
        if let p = live.problem, !live.connected { return p + " Trying again." }
        if live.waiting { return "Connected: the session has not started yet." }
        if live.silent { return "Connected, but nothing is arriving: the source may be late." }
        return live.following ? "What you see is this far behind the track, measured on the data received." : "Back to live"
    }

    private func delays() -> [DeskItem] {
        [.title("Delay, to match your TV")] + ReplayModel.tvDelays.map { s in
            DeskItem(name(s), checked: replay.tvDelay == s) { replay.setTVDelay(s) }
        }
    }

    private func name(_ s: Double) -> String { s == 0 ? "As soon as it arrives" : String(format: "%.0f s more", s) }
}

struct AccountButton: View {
    @Environment(\.desk) private var desk

    var body: some View {
        Button("OpenF1 account…") { desk?.panel = .account }
            .buttonStyle(BarButtonStyle())
            .accessibilityIdentifier("live.account")
    }
}

struct AccountWindow: View {
    @ObservedObject var desk: Desk
    @State private var user = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var current = OpenF1Account.user

    var body: some View {
        DeskWindow("OpenF1 account", id: "account", size: CGSize(width: 380, height: 250), close: { desk.panel = nil }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Only for data during a session: OpenF1 asks for a paid account. Past sessions stay free. Name and password stay in this device's Keychain and go only to OpenF1.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let current { signedIn(current) } else { form }
                if let error { Text(error).foregroundStyle(ReplayTint.orange).fixedSize(horizontal: false, vertical: true) }
                Spacer(minLength: 0)
            }
            .font(Theme.body)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func signedIn(_ name: String) -> some View {
        HStack(spacing: 8) {
            Text("Signed in as \(name)").lineLimit(1)
            Spacer(minLength: 0)
            Button("Sign out") {
                Task {
                    await OpenF1Account.shared.signOut()
                    current = nil
                }
            }
            .buttonStyle(BarButtonStyle())
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Email or user name", text: $user)
                .modifier(FieldLook())
            SecureField("Password", text: $password).modifier(FieldLook()).onSubmit { signIn() }
            HStack(spacing: 8) {
                if let page = URL(string: "https://openf1.org/auth.html") { Link("How to get one", destination: page).font(Theme.small) }
                Spacer(minLength: 0)
                if busy { ProgressView().controlSize(.mini) }
                Button("Sign in") { signIn() }
                    .buttonStyle(BarButtonStyle(on: true))
                    .disabled(busy || user.isEmpty || password.isEmpty)
            }
        }
    }

    private func signIn() {
        guard !busy, !user.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        let (u, p) = (user.trimmingCharacters(in: .whitespacesAndNewlines), password)
        Task {
            do {
                try await OpenF1Account.shared.signIn(u, p)
                password = ""
                current = u
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
