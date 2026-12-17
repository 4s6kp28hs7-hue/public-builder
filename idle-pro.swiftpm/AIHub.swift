import SwiftUI
import UIKit

// MARK: - The AI button of the title bar (decided by Tommaso on 15 Dec)
// Nothing connected: a robot. Tapping it opens a panel with three sections, Claude, Gemini and ChatGPT,
// each to use through its app (MCP connector of Idle Pro) or with an API key here. The AI you choose
// becomes the icon of the button; the bar at the bottom, the pointer and the marks in the code follow the AI
// that is working (AIAgent). The local AI keeps its own button (two stars, purple).
// All three work both ways (17 Dec, phase 2): through their apps with the same connector (their apps accept
// remote MCP servers: ChatGPT in developer mode with a paid plan, Gemini from gemini.google.com), or with an API
// key in the Chat panel (ChatStore with ChatBackend: Anthropic, OpenAI Responses, Gemini).
// The bridge (1.2.0+) says which AI connected (clientInfo of initialize): detect() picks its logo and colors.

@MainActor
final class AIHub: ObservableObject {
    static let shared = AIHub()

    enum Way: String { case app, api }

    // the AI chosen in the panel (nil: none yet → the robot)
    @Published var selected: AIAgent? {
        didSet { UserDefaults.standard.set(selected?.rawValue, forKey: "ai.selected") }
    }
    @Published var way: Way {
        didSet { UserDefaults.standard.set(way.rawValue, forKey: "ai.way") }
    }
    // the AI of the chat with an API key (the chat icon, the Chat panel): chosen with "API key" in the panel.
    // Kept apart from selected: when another AI connects through the connector (detect), the chat stays.
    @Published var apiAgent: AIAgent? {
        didSet { UserDefaults.standard.set(apiAgent?.rawValue, forKey: "ai.apiAgent") }
    }

    init() {
        let d = UserDefaults.standard
        if d.object(forKey: "ai.selected") == nil, let src = d.string(forKey: "chat.source") {
            // who already used Claude before this panel existed keeps Claude, the same way
            selected = .claude
            way = src == "api" ? .api : .app
        } else {
            selected = d.string(forKey: "ai.selected").flatMap(AIAgent.init(rawValue:))
            way = d.string(forKey: "ai.way").flatMap(Way.init(rawValue:)) ?? .app
        }
        if let a = d.string(forKey: "ai.apiAgent").flatMap(AIAgent.init(rawValue:)) {
            apiAgent = a
        } else {
            // before build-60: the chosen AI if it was used with a key, else the first AI that has a key
            let withKey = AIHub.choices.filter { Keychain.read($0.keyAccount) != nil }
            if let s = selected, way == .api { apiAgent = s } else { apiAgent = withKey.first }
        }
    }

    static let choices: [AIAgent] = [.claude, .gemini, .chatGPT]

    // the AI the bridge said is connected (nil: an older bridge, or nobody yet)
    @Published private(set) var detected: AIAgent?

    // who is using the app through the connector (MCP): the AI the bridge recognized, else the one chosen
    // for "its app", else Claude
    var connectorAgent: AIAgent {
        if let d = detected { return d }
        if let s = selected, way == .app, s != .localAI { return s }
        return .claude
    }

    // The clientInfo of the MCP client (and its user agent) → which AI it is
    static func agent(fromClient name: String, title: String = "", ua: String = "") -> AIAgent? {
        let s = (name + " " + title + " " + ua).lowercased()
        if s.contains("claude") || s.contains("anthropic") { return .claude }
        if s.contains("openai") || s.contains("chatgpt") { return .chatGPT }
        if s.contains("gemini") || s.contains("google") || s.contains("bard") { return .gemini }
        return nil
    }

    // the bridge told which AI connected: the button, the pointer and the panel follow it; while the
    // Chat with an API key is in use the choice stays (only the pointer and the bar of the connector change)
    func detect(name: String, title: String, ua: String) {
        guard let a = AIHub.agent(fromClient: name, title: title, ua: ua) else { return }
        if detected != a { detected = a }
        if way == .app || selected == nil {
            if selected != a { selected = a }
            if way != .app { way = .app }
        }
    }

    // the AI shown on the button: the chosen one once it is set up (connector connected, or API key)
    func shown(bridgeConnected: Bool, apiKey: Bool) -> AIAgent? {
        guard let s = selected else { return nil }
        return apiKey || bridgeConnected ? s : nil
    }

    // how to add the connector in the app of each AI (step 2 of the connector page)
    static func appSteps(_ a: AIAgent) -> [String] {
        switch a {
        case .claude:
            return ["In the Claude app (or claude.ai): Settings › Connectors › Add custom connector.",
                    "Name: Idle Pro. URL: the address below (Copy). Add.",
                    "In a chat, turn on Idle Pro in the tools menu (+ › Connectors)."]
        case .chatGPT:
            return ["ChatGPT needs a paid plan (Plus or higher) for its own apps.",
                    "On chatgpt.com: Settings › Apps & Connectors › Advanced settings › turn on Developer mode.",
                    "Settings › Apps & Connectors › Create: name Idle Pro, MCP server URL = the address below, authentication: none. Create.",
                    "In a chat, pick Developer mode and Idle Pro in the + menu."]
        case .gemini:
            return ["On gemini.google.com (in English, with a personal account and Keep Activity on): Settings › Connected apps.",
                    "Add a custom app: name Idle Pro, URL = the address below.",
                    "Then in a chat ask Gemini to use Idle Pro (also in the Gemini app, once added on the web)."]
        case .localAI:
            return []
        }
    }

    static func appHelp(_ a: AIAgent) -> String { appSteps(a).joined(separator: " ") }
}

// The AI the panel of the connector speaks of (its name, logo and color): the one chosen, else Claude
@MainActor var panelAI: AIAgent {
    if let s = AIHub.shared.selected, s != .localAI { return s }
    return .claude
}

// The button of the title bar: the robot, or the logo of the chosen AI (a green dot when the connector is on)
struct AIHubTitleButton: View {
    @ObservedObject var chat: ChatStore
    let active: Bool
    let action: () -> Void
    @ObservedObject private var hub = AIHub.shared
    @ObservedObject private var bridge = BridgeClient.shared
    @State private var hover = false

    var body: some View {
        let shown = hub.shown(bridgeConnected: bridge.status == .connected,
                              apiKey: hub.selected.map { chat.hasKey(for: $0) } ?? false)
        Button(action: action) {
            Group {
                if let a = shown {
                    AIAgentMark(agent: a, size: 15)
                } else {
                    Codicon(.robot, size: 16)
                }
            }
            .frame(width: 22, height: 22)
            .background(hover || active ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .bottomTrailing) {
                if bridge.status == .connected {
                    Circle().fill(Color(hex: 0x89D185)).frame(width: 6, height: 6)
                        .overlay(Circle().stroke(VS.titleBar, lineWidth: 1.2))
                        .offset(x: -1, y: -1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(shown.map { "\($0.name) (⌃⌘I)" } ?? "AI: choose Claude, Gemini or ChatGPT")
    }
}

// The chat icon next to the logo (only when the chosen AI has an API key): opens the chat itself
struct AIChatTitleButton: View {
    @ObservedObject var chat: ChatStore
    let active: Bool
    let action: () -> Void
    @ObservedObject private var hub = AIHub.shared
    @State private var hover = false

    var body: some View {
        if let a = hub.apiAgent, a.hasAPIChat, chat.hasKey(for: a) {
            Button(action: action) {
                Codicon(.chatSparkle, size: 16, color: a == .chatGPT ? VS.fg : Color(hex: a.color))
                    .frame(width: 22, height: 22)
                    .background(hover || active ? Color(hex: 0x5A5D5E).opacity(0.31) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Chat with \(a.name) (⌃⌘I)")
            .agentControl("title.chat", "Chat with \(a.name) (API key)", selected: active, action: action)
        }
    }
}

// The panel under the button: the three AIs, each with "Use in its app (MCP)" and "API key"
struct AIHubMenu: View {
    @ObservedObject var chat: ChatStore
    @ObservedObject private var hub = AIHub.shared
    @ObservedObject private var bridge = BridgeClient.shared
    let openChat: () -> Void
    let onClose: () -> Void
    @State private var copied = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 6) {
                Text("AI").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                    .padding(.horizontal, 8).padding(.top, 4)
                ForEach(AIHub.choices, id: \.self) { a in section(a) }
            }
            .padding(6)
            .frame(width: 340)
            .background(VS.widget, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
            .padding(.top, VS.titleBarHeight - 2)
            .padding(.trailing, 8)
        }
        .background {
            Button("") { onClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }

    private func section(_ a: AIAgent) -> some View {
        let chosen = hub.selected == a
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                AIAgentMark(agent: a, size: 18)
                Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                if chosen { Codicon(.check, size: 14) }
                Spacer()
            }
            HStack(spacing: 6) {
                wayButton(a, .app, "Use in the \(a.name) app (MCP)", enabled: true)
                wayButton(a, .api, "API key", enabled: true)
            }
        }
        .padding(8)
        .background(chosen ? Color(hex: a.color).opacity(0.10) : Color.white.opacity(0.03),
                    in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? Color(hex: a.color).opacity(0.6) : VS.widgetBorder, lineWidth: 1))
    }

    private func wayButton(_ a: AIAgent, _ w: AIHub.Way, _ title: String, enabled: Bool) -> some View {
        let on = hub.selected == a && hub.way == w
        return Button { choose(a, w) } label: {
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(enabled ? (on ? Color.white : VS.fg) : VS.descFg)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(on ? VS.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .agentControl("ai.\(a.rawValue).\(w.rawValue)", "\(a.name): \(title)", enabled: enabled, selected: on) { choose(a, w) }
    }

    private func choose(_ a: AIAgent, _ w: AIHub.Way) {
        hub.selected = a
        hub.way = w
        if w == .api { hub.apiAgent = a }
        // the same panel for every AI, with its name, logo and colors: the connector (its app), or the settings
        // of the API key (the chat itself opens from the chat icon next to the logo)
        chat.source = w == .app ? .app : .api
        chat.settingsOpen = w == .api
        onClose()
        openChat()
    }
}
