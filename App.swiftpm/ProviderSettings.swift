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
            Text("Who answers").fontWeight(.semibold)
            Spacer(minLength: 0)
            if let close {
                Button("Close") { close() }.buttonStyle(BarButtonStyle())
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
        if active { return "in use" }
        if ready { return "active" }
        if provider.freeTier { return "has a free tier" }
        if provider == .ollama || provider == .lmstudio { return "on your computer" }
        return ""
    }
}

/// Che cosa si può fare senza chiave su questo dispositivo.
private struct DeviceSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let problem = DeviceEngineer.problem {
                Text(problem).fontWeight(.semibold)
                Text("There are two ways that work:")
                Text("1. A provider with a key. These advertise a free tier: \(free). Limits change often and the provider may use what you send: read its terms.")
                Text("2. Ollama or LM Studio on a computer on the same network: no cost, and the data stays at home.")
            } else {
                Text("On-device engineer: ready").fontWeight(.semibold)
                Text("With no key and no network it explains one panel at a time, with simpler answers. Questions about the whole session need a provider.")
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
            Button("Use \(provider.title)") {
                assistant.choose(provider)
                Task { await assistant.loadModels() }
            }
            .buttonStyle(BarButtonStyle(on: true))
            if !assistant.items.isEmpty { Text("The open conversation will start over.").foregroundStyle(.secondary) }
        }
        HStack(spacing: 6) {
            Button(provider.needsKey ? "Change key" : "Change address") { editing = true }.buttonStyle(BarButtonStyle())
            Button(provider.needsKey ? "Remove key" : "Remove") { assistant.disconnect(provider) }
                .buttonStyle(BarButtonStyle()).foregroundStyle(.red)
        }
        if current, let done, !assistant.model.isEmpty {
            Button("Go to conversation") {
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
                Text("Create the key at")
                Link(page, destination: url).foregroundStyle(Color.accentColor)
            }
        }
        if provider.hasOwnAddress {
            Text("Address").font(Theme.small).foregroundStyle(.secondary)
            TextField(provider.addressHint, text: $address)
                .keyboardType(.URL)
                .modifier(FieldLook())
                .onSubmit { connect() }
                .accessibilityIdentifier("provider.address")
        }
        Text(provider.needsKey ? "Key" : "Key, only if the server asks for it").font(Theme.small).foregroundStyle(.secondary)
        SecureField("Paste here", text: $key)
            .modifier(FieldLook())
            .onSubmit { connect() }
            .accessibilityIdentifier("provider.key")
        if let problem { Text(problem).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        Text(consent).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            Button(checking ? "Checking…" : "Accept and activate") { connect() }
                .buttonStyle(BarButtonStyle(on: true))
                .disabled(checking || (provider.needsKey ? key.isEmpty : address.isEmpty))
                .accessibilityIdentifier("provider.connect")
            if editing { Button("Cancel") { editing = false }.buttonStyle(BarButtonStyle()) }
        }
    }

    private var receiver: String {
        if let r = provider.receiver { return r }
        return (try? ProviderEndpoint(provider, address: address))?.receiver ?? "the server at this address"
    }

    private var consent: String {
        "Every question, and every panel you ask to have explained, sends to \(receiver): the text you write, the session you are viewing and the numbers needed to answer. Nothing is sent unless you ask. The key stays in this device's Keychain and goes only to that address."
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
            if assistant.models.count > 8 { TextField("Filter", text: $filter).modifier(FieldLook()) }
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
        if assistant.models.isEmpty { return assistant.model.isEmpty ? "Loading models…" : "Model: \(assistant.model)" }
        return assistant.model.isEmpty ? "Choose a model" : "Model"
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
            if asks { Text(model.tools == true ? "tools" : "untested").font(Theme.small).foregroundStyle(.secondary) }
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
                Button(running ? "Testing…" : "Test connection") { run() }
                    .buttonStyle(BarButtonStyle(on: true))
                    .disabled(running || assistant.model.isEmpty)
                Text("A real request, a few tokens").font(Theme.small).foregroundStyle(.secondary)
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
