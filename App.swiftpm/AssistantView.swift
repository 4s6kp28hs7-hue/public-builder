import SwiftUI

// MARK: - L'ingegnere: conversazione accanto ai pannelli

struct AssistantView: View {
    @ObservedObject var window: WindowState
    @ObservedObject var assistant: Assistant
    @State private var showProviders = false

    private var settings: Bool { showProviders || assistant.needsSetup }

    var body: some View {
        VStack(spacing: 0) {
            header
            HLine()
            if settings {
                ProviderSettings(assistant: assistant, close: assistant.needsSetup ? nil : { showProviders = false })
            } else {
                conversation
                HLine()
                SpoilerWatch(replay: window.replay) { hidden in if hidden { blind } }
                input
            }
        }
        .onChange(of: assistant.needsSetup) { _, on in if !on && !showProviders { assistant.resume() } }
        .background(Theme.panel)
        .task(id: assistant.hasKey) { await assistant.loadModels() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("assistant")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Engineer").fontWeight(.semibold)
            if assistant.isConnected {
                Button { showProviders.toggle() } label: {
                    Text(engine).font(Theme.small).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
                }
                .buttonStyle(BarButtonStyle(on: settings))
                .accessibilityLabel("Answered by: " + engine)
                .accessibilityIdentifier("assistant.engine")
            }
            Spacer(minLength: 0)
            if !assistant.items.isEmpty {
                Button { assistant.reset() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(IconButtonStyle()).accessibilityIdentifier("assistant.new").accessibilityLabel("New conversation")
            }
            Button { window.showAssistant = false } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle()).accessibilityIdentifier("assistant.close").accessibilityLabel("Close the engineer")
        }
        .font(Theme.small)
        .padding(.horizontal, 8)
        .frame(height: Theme.paneBar)
        .background(Theme.header)
    }

    private var engine: String {
        let model: String = assistant.hasKey ? assistant.models.first { $0.id == assistant.model }?.name ?? assistant.model : ""
        return model.isEmpty ? assistant.engineName : assistant.engineName + " · " + model
    }

    /// Con il blocco spoiler attivo l'ingegnere sa solo ciò che è successo fino all'istante del replay.
    private var blind: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye.slash")
            Text("No spoilers: it only knows the replay up to this moment.").fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(Theme.small)
        .foregroundStyle(Theme.dim)
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .accessibilityIdentifier("assistant.spoiler")
    }

    private var conversation: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if assistant.items.isEmpty { SpoilerWatch(replay: window.replay) { suggestions(blind: $0) } }
                ForEach(assistant.items) { ItemView(item: $0) }
                if assistant.busy {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(assistant.status).foregroundStyle(Theme.dim)
                    }
                    .font(Theme.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .defaultScrollAnchor(assistant.items.isEmpty ? .top : .bottom)
    }

    private func suggestions(blind: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(blind ? "Answers with what has happened so far in the replay." : "Answers with the app's own numbers and opens the chart that shows them.").foregroundStyle(Theme.dim).padding(.bottom, 4)
            ForEach(blind ? Self.replayIdeas : ideas, id: \.self) { q in
                Button { assistant.ask(q) } label: {
                    Text(q).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
                .buttonStyle(RowButtonStyle())
            }
        }
        .font(Theme.body)
    }

    private static let replayIdeas = ["What is happening right now?", "Who is under pressure, and from whom?", "What should I watch in the next few minutes?"]

    private var ideas: [String] {
        var out: [String] = []
        let s = window.vm.selected
        if s.count > 1 { out.append("Where does \(s[0].label) gain on \(s[1].label), and how?") }
        if window.vm.isRace {
            out += ["Who managed the tyres best?", "What was the decisive moment of the race?"]
        } else {
            out += ["Who is faster in the corners and who on the straights?", "Which laps were deleted and how much did they matter?"]
        }
        return out + ["Prepare a sheet to study the braking"]
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask the engineer", text: $assistant.draft, axis: .vertical)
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
                    .buttonStyle(BarButtonStyle(on: true)).accessibilityLabel("Stop")
            } else {
                Button { send() } label: { Image(systemName: "arrow.up") }
                    .buttonStyle(BarButtonStyle(on: true)).accessibilityLabel("Send")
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
                    Label("Not verified by the app: " + item.unsourced.joined(separator: ", "), systemImage: "exclamationmark.triangle")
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
                .foregroundStyle(item.again == nil ? Theme.dim : Color.accentColor)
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
