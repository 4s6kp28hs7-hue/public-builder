import SwiftUI

// MARK: - Chi fa da ingegnere: fornitore, chiave, indirizzo, modello
// Si apre nel pannello dell'ingegnere, al posto della conversazione.

struct ProviderSettings: View {
    @ObservedObject var assistant: Assistant
    var close: (() -> Void)?                        // nil: non c'è una conversazione a cui tornare
    @State private var picked: AIProvider

    init(assistant: Assistant, close: (() -> Void)? = nil) {
        self.assistant = assistant
        self.close = close
        _picked = State(initialValue: assistant.provider)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                title
                if assistant.ready.isEmpty { DeviceSection() }
                list
                HLine()
                ProviderForm(assistant: assistant, provider: picked, done: close).id(picked)
                if !assistant.ready.isEmpty { DeviceSection() }
            }
            .font(Theme.body)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.panel)
        .accessibilityIdentifier("providers")
    }

    private var title: some View {
        HStack(spacing: 8) {
            Text("Chi risponde").fontWeight(.semibold)
            Spacer(minLength: 0)
            if let close {
                Button("Chiudi") { close() }.buttonStyle(BarButtonStyle())
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(AIProvider.allCases) { p in
                Button { picked = p } label: { ProviderRow(provider: p, ready: assistant.ready.contains(p), active: active(p)) }
                    .buttonStyle(RowButtonStyle(on: picked == p))
                    .accessibilityIdentifier("provider.\(p.rawValue)")
            }
        }
        .background(Theme.plot)
        .overlay { Rectangle().strokeBorder(Theme.line) }
    }

    private func active(_ p: AIProvider) -> Bool { assistant.hasKey && assistant.provider == p }
}

private struct ProviderRow: View {
    let provider: AIProvider
    let ready: Bool
    let active: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: active ? "largecircle.fill.circle" : ready ? "checkmark" : "circle")
                .font(.system(size: 9))
                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                .opacity(active || ready ? 1 : 0.35)
                .frame(width: 12)
            Text(provider.title).lineLimit(1)
            Spacer(minLength: 4)
            Text(tag).font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 22)
    }

    private var tag: String {
        if active { return "in uso" }
        if ready { return "attivo" }
        if provider.freeTier { return "ha un livello gratuito" }
        if provider == .ollama || provider == .lmstudio { return "sul tuo computer" }
        return ""
    }
}

/// Che cosa si può fare senza chiave su questo dispositivo.
private struct DeviceSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let problem = DeviceEngineer.problem {
                Text(problem).fontWeight(.semibold)
                Text("Le strade che funzionano sono due:")
                Text("1. Un fornitore con una chiave. Dichiarano un livello gratuito: \(free). I limiti cambiano spesso e il fornitore può usare ciò che invii: leggi le sue condizioni.")
                Text("2. Ollama o LM Studio su un computer della stessa rete: nessun costo, i dati restano in casa.")
            } else {
                Text("Ingegnere sul dispositivo: pronto").fontWeight(.semibold)
                Text("Senza chiave e senza rete spiega un pannello alla volta, con risposte più semplici. Per le domande su tutta la sessione serve un fornitore.")
            }
        }
        .foregroundStyle(Color(white: 0.78))
        .fixedSize(horizontal: false, vertical: true)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.window)
    }

    private var free: String { AIProvider.allCases.filter { $0.freeTier }.map { $0.title }.joined(separator: ", ") }
}

// MARK: - Il fornitore scelto nell'elenco

private struct ProviderForm: View {
    @ObservedObject var assistant: Assistant
    let provider: AIProvider
    let done: (() -> Void)?
    @State private var key = ""
    @State private var address = ""
    @State private var problem: String?
    @State private var checking = false
    @State private var editing = false              // cambia chiave o indirizzo di un fornitore già attivo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(provider.title).fontWeight(.semibold)
            Text(provider.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ready && !editing { readyPart } else { setup }
        }
        .onAppear { address = assistant.address(provider) }
    }

    private var ready: Bool { assistant.ready.contains(provider) }
    private var current: Bool { ready && assistant.provider == provider }

    @ViewBuilder private var readyPart: some View {
        if current {
            ModelList(assistant: assistant)
            ConnectionTest(assistant: assistant).id(assistant.model)
        } else {
            Button("Usa \(provider.title)") {
                assistant.choose(provider)
                Task { await assistant.loadModels() }
            }
            .buttonStyle(BarButtonStyle(on: true))
            if !assistant.items.isEmpty { Text("La conversazione aperta ricomincia da capo.").foregroundStyle(.secondary) }
        }
        HStack(spacing: 6) {
            Button(provider.needsKey ? "Cambia chiave" : "Cambia indirizzo") { editing = true }.buttonStyle(BarButtonStyle())
            Button(provider.needsKey ? "Togli la chiave" : "Togli") { assistant.disconnect(provider) }
                .buttonStyle(BarButtonStyle()).foregroundStyle(.red)
        }
        if current, let done, !assistant.model.isEmpty {
            Button("Vai alla conversazione") {
                done()
                assistant.resume()
            }
            .buttonStyle(BarButtonStyle(on: true))
        }
    }

    // MARK: Attivazione

    @ViewBuilder private var setup: some View {
        if let page = provider.keyPage, let url = URL(string: "https://" + page) {
            HStack(spacing: 4) {
                Text("La chiave si crea su")
                Link(page, destination: url).foregroundStyle(Color.accentColor)
            }
        }
        if provider.hasOwnAddress {
            Text("Indirizzo").font(Theme.small).foregroundStyle(.secondary)
            TextField(provider.addressHint, text: $address)
                .keyboardType(.URL)
                .modifier(FieldLook())
                .onSubmit { connect() }
                .accessibilityIdentifier("provider.address")
        }
        Text(provider.needsKey ? "Chiave" : "Chiave, solo se il server la chiede").font(Theme.small).foregroundStyle(.secondary)
        SecureField("Incolla qui", text: $key)
            .modifier(FieldLook())
            .onSubmit { connect() }
            .accessibilityIdentifier("provider.key")
        if let problem { Text(problem).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        Text(consent).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            Button(checking ? "Verifico…" : "Accetto e attivo") { connect() }
                .buttonStyle(BarButtonStyle(on: true))
                .disabled(checking || (provider.needsKey ? key.isEmpty : address.isEmpty))
                .accessibilityIdentifier("provider.connect")
            if editing { Button("Annulla") { editing = false }.buttonStyle(BarButtonStyle()) }
        }
    }

    private var receiver: String {
        if let r = provider.receiver { return r }
        return (try? ProviderEndpoint(provider, address: address))?.receiver ?? "il server a questo indirizzo"
    }

    private var consent: String {
        "Ogni domanda, e ogni pannello che fai spiegare, invia a \(receiver): il testo che scrivi, la sessione che stai guardando e i numeri che servono a rispondere. Mai da solo. La chiave resta nel Portachiavi di questo dispositivo e va solo a quell'indirizzo."
    }

    private func connect() {
        guard !checking else { return }
        checking = true
        problem = nil
        Task {
            problem = await assistant.connect(provider, key: key, address: address)
            checking = false
            guard problem == nil else { return }
            key = ""
            editing = false
            address = assistant.address(provider)
        }
    }
}

private struct FieldLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 6)
            .frame(height: 24)
            .background(Theme.plot)
            .overlay { Rectangle().strokeBorder(Theme.line) }
    }
}

// MARK: - Modello e prova

private struct ModelList: View {
    @ObservedObject var assistant: Assistant
    @State private var filter = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(heading).font(Theme.small).foregroundStyle(assistant.model.isEmpty ? Color.orange : Color.secondary)
            if assistant.models.count > 8 { TextField("Filtra", text: $filter).modifier(FieldLook()) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { m in
                        Button { assistant.model = m.id } label: { ModelRow(model: m, asks: assistant.provider != .anthropic) }
                            .buttonStyle(RowButtonStyle(on: m.id == assistant.model))
                    }
                }
            }
            .frame(height: min(CGFloat(max(shown.count, 1)) * 22, 176))
            .background(Theme.plot)
            .overlay { Rectangle().strokeBorder(Theme.line) }
        }
        .task(id: assistant.provider) { await assistant.loadModels() }
    }

    private var heading: String {
        if assistant.models.isEmpty { return assistant.model.isEmpty ? "Leggo i modelli…" : "Modello: \(assistant.model)" }
        return assistant.model.isEmpty ? "Scegli un modello" : "Modello"
    }

    private var shown: [AIModel] {
        let q = filter.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return assistant.models }
        return assistant.models.filter { $0.name.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q) }
    }
}

private struct ModelRow: View {
    let model: AIModel
    let asks: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(model.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            if asks { Text(model.tools == true ? "strumenti" : "da provare").font(Theme.small).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, minHeight: 22)
    }
}

private struct ConnectionTest: View {
    @ObservedObject var assistant: Assistant
    @State private var running = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button(running ? "Provo…" : "Prova il collegamento") { run() }
                    .buttonStyle(BarButtonStyle(on: true))
                    .disabled(running || assistant.model.isEmpty)
                Text("Una richiesta vera, pochi token").font(Theme.small).foregroundStyle(.secondary)
            }
            if let result {
                Label(result.text, systemImage: result.ok ? "checkmark" : "exclamationmark.triangle")
                    .foregroundStyle(result.ok ? Color.green : Color.orange)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func run() {
        running = true
        result = nil
        Task {
            result = await assistant.test()
            running = false
        }
    }
}
