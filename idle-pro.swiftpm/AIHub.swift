import SwiftUI
import UIKit

// MARK: - The AI connected through its app (the robot of the title bar; decided by Tommaso on 15 and 23 Dec)
// Nothing connected: a robot. When Claude, Gemini or ChatGPT connects through the connector (MCP) the robot
// becomes its logo: the bridge (1.2.0+) says which AI it is (clientInfo of initialize, detect()). Under the button:
// the state, what the AI may do, the address to copy and how to add it to each app.
// The chats inside Idle Pro (API keys, local AI) are apart: the secondary side bar (Chat.swift).

@MainActor
final class AIHub: ObservableObject {
    static let shared = AIHub()

    // the AI of the connector: the one that connected the last time, or the one chosen in the guide (nil: none yet)
    @Published var selected: AIAgent? {
        didSet { UserDefaults.standard.set(selected?.rawValue, forKey: "ai.selected") }
    }
    // the AI of the new chats (the last one used in the Chat panel)
    @Published var apiAgent: AIAgent? {
        didSet { UserDefaults.standard.set(apiAgent?.rawValue, forKey: "ai.apiAgent") }
    }

    init() {
        let d = UserDefaults.standard
        let old = d.string(forKey: "ai.selected").flatMap(AIAgent.init(rawValue:))
        // who used Claude before this panel existed keeps Claude
        selected = old ?? (d.string(forKey: "chat.source") == nil ? nil : .claude)
        if let a = d.string(forKey: "ai.apiAgent").flatMap(AIAgent.init(rawValue:)) {
            apiAgent = a
        } else {
            apiAgent = AIHub.choices.first { Keychain.read($0.keyAccount) != nil }
        }
    }

    static let choices: [AIAgent] = [.claude, .gemini, .chatGPT]

    // who is using the app through the connector (MCP)
    var connectorAgent: AIAgent { selected ?? .claude }

    // The clientInfo of the MCP client (and its user agent) → which AI it is
    static func agent(fromClient name: String, title: String = "", ua: String = "") -> AIAgent? {
        let s = (name + " " + title + " " + ua).lowercased()
        if s.contains("claude") || s.contains("anthropic") { return .claude }
        if s.contains("openai") || s.contains("chatgpt") { return .chatGPT }
        if s.contains("gemini") || s.contains("google") || s.contains("bard") { return .gemini }
        return nil
    }

    // the bridge told which AI connected: the button, the pointer and the panel follow it
    func detect(name: String, title: String, ua: String) {
        guard let a = AIHub.agent(fromClient: name, title: title, ua: ua), selected != a else { return }
        selected = a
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

// The button of the title bar: the robot, or the logo of the AI connected (a green dot when the connector is on)
struct AIHubTitleButton: View {
    let active: Bool
    let action: () -> Void
    @ObservedObject private var hub = AIHub.shared
    @ObservedObject private var bridge = BridgeClient.shared
    @State private var hover = false

    var body: some View {
        let shown = bridge.status == .connected ? hub.selected : nil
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
        .help(shown.map { "\($0.name) app connected" } ?? "Connect the Claude, Gemini or ChatGPT app")
    }
}

// The panel under the button: the connector (ConnectorView, Bridge.swift), as tall as what it shows
struct AIHubMenu: View {
    let onClose: () -> Void
    @State private var height: CGFloat = 320

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                ConnectorView(onHeight: { height = $0 })
                    .frame(width: min(380, geo.size.width - 16),
                           height: min(height, max(200, geo.size.height - VS.titleBarHeight - 20)))
                    .background(VS.widget, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.4), radius: 14, y: 6)
                    .padding(.top, VS.titleBarHeight - 2)
                    .padding(.trailing, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .background {
            Button("") { onClose() }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
}

// Claude, Gemini, ChatGPT: whose guide to read
struct AIAppPicker: View {
    let selected: AIAgent
    let pick: (AIAgent) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AIHub.choices, id: \.self) { a in
                Button { pick(a) } label: {
                    HStack(spacing: 6) {
                        AIAgentMark(agent: a, size: 14)
                        Text(a.name).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(selected == a ? Color(hex: a.color).opacity(0.10) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected == a ? Color(hex: a.color).opacity(0.6) : VS.widgetBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("ai.app:" + a.rawValue, "How to add Idle Pro to the \(a.name) app", role: "option", selected: selected == a) { pick(a) }
            }
        }
    }
}
