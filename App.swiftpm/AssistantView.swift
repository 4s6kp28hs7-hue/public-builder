import SwiftUI

// MARK: - L'ingegnere: conversazione accanto ai pannelli

struct AssistantView: View {
    @ObservedObject var window: WindowState
    @ObservedObject var assistant: Assistant

    var body: some View {
        VStack(spacing: 0) {
            header
            HLine()
            if assistant.hasKey {
                conversation
                HLine()
                input
            } else {
                KeySetup(assistant: assistant)
            }
        }
        .background(Theme.panel)
        .task(id: assistant.hasKey) { await assistant.loadModels() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Ingegnere").fontWeight(.semibold)
            if assistant.hasKey {
                Menu {
                    if assistant.models.isEmpty { Text(assistant.model) }
                    Picker("Modello", selection: $assistant.model) {
                        ForEach(assistant.models) { Text($0.name).tag($0.id) }
                    }
                    Divider()
                    Button("Togli la chiave", systemImage: "key.slash", role: .destructive) { assistant.removeKey() }
                } label: { MenuLabel(assistant.models.first { $0.id == assistant.model }?.name ?? assistant.model) }
            }
            Spacer(minLength: 0)
            if !assistant.items.isEmpty {
                Button { assistant.reset() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Nuova conversazione")
            }
            Button { window.showAssistant = false } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Chiudi l'ingegnere")
        }
        .font(Theme.small)
        .padding(.horizontal, 8)
        .frame(height: Theme.row)
        .background(Theme.header)
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if assistant.items.isEmpty { suggestions }
                ForEach(assistant.items) { ItemView(item: $0) }
                if assistant.busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(assistant.status).foregroundStyle(.secondary)
                    }
                    .font(Theme.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .defaultScrollAnchor(assistant.items.isEmpty ? .top : .bottom)
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Risponde con i numeri del motore e apre il grafico che li mostra.").foregroundStyle(.secondary).padding(.bottom, 4)
            ForEach(ideas, id: \.self) { q in
                Button { assistant.ask(q) } label: {
                    Text(q).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
                .buttonStyle(RowButtonStyle())
            }
        }
        .font(Theme.body)
    }

    private var ideas: [String] {
        var out: [String] = []
        let s = window.vm.selected
        if s.count > 1 { out.append("Dove guadagna \(s[0].label) su \(s[1].label), e come?") }
        if window.vm.isRace {
            out += ["Chi ha gestito meglio le gomme?", "Qual è stato il momento che ha deciso la gara?"]
        } else {
            out += ["Chi va più forte in curva e chi in rettilineo?", "Quali giri sono stati cancellati e quanto pesavano?"]
        }
        return out + ["Prepara un foglio per studiare le frenate"]
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Chiedi all'ingegnere", text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .font(Theme.body)
                .onKeyPress(.return, phases: .down) { k in
                    if k.modifiers.contains(.shift) { return .ignored }         // ⇧ Invio: a capo
                    send()
                    return .handled
                }
                .accessibilityIdentifier("assistant.field")
            if assistant.busy {
                Button { assistant.stop() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(BarButtonStyle(on: true)).accessibilityLabel("Interrompi")
            } else {
                Button { send() } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(BarButtonStyle(on: true)).accessibilityLabel("Invia")
                    .disabled(assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(8)
    }

    private func send() {
        if !assistant.busy { assistant.ask(assistant.draft) }
    }
}

private struct ItemView: View {
    let item: ChatItem

    var body: some View {
        switch item.role {
        case .user:
            Text(item.text).font(Theme.body).textSelection(.enabled).padding(7)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .answer:
            VStack(alignment: .leading, spacing: 4) {
                Text(markdown).font(.system(size: 13)).lineSpacing(2).textSelection(.enabled)
                if !item.unsourced.isEmpty {
                    Label("Non verificati dal motore: " + item.unsourced.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                        .font(Theme.small).foregroundStyle(.orange)
                }
            }
        case .tool:
            Button { item.again?() } label: {
                HStack(spacing: 5) {
                    Image(systemName: item.again == nil ? "checkmark" : "arrow.up.forward.square").font(.system(size: 9))
                    Text(item.text).lineLimit(1)
                }
                .font(Theme.small)
                .foregroundStyle(item.again == nil ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(item.again == nil)
        case .note:
            Text(item.text).font(Theme.small).foregroundStyle(.orange).textSelection(.enabled)
        }
    }

    private var markdown: AttributedString {
        (try? AttributedString(markdown: item.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(item.text)
    }
}

private struct KeySetup: View {
    @ObservedObject var assistant: Assistant
    @State private var key = ""
    @State private var problem: String?
    @State private var checking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Per rispondere serve una chiave API di Claude.").font(Theme.body.weight(.semibold))
                Text("Si crea su platform.claude.com, alla voce API Keys. Si paga a consumo e non è compresa nell'abbonamento a Claude.")
                SecureField("sk-ant-…", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { save() }
                if let problem { Text(problem).foregroundStyle(.orange) }
                Button(checking ? "Verifico…" : "Verifica e attiva") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(checking || key.isEmpty)
                Text("La chiave resta nel Portachiavi di questo iPad. A ogni domanda partono verso Anthropic il testo che scrivi, la sessione che stai guardando e i numeri che servono a rispondere. Nient'altro, e mai da solo.")
                    .foregroundStyle(.secondary)
            }
            .font(Theme.body)
            .padding(12)
        }
    }

    private func save() {
        guard !checking else { return }
        checking = true
        Task {
            problem = await assistant.saveKey(key)
            checking = false
            if problem == nil {
                key = ""
                let waiting = assistant.draft
                if !waiting.isEmpty { assistant.ask(waiting) }
            }
        }
    }
}
