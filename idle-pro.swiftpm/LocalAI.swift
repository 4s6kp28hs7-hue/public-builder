import SwiftUI
import UIKit
import FoundationModels

// MARK: - Local AI: Apple's on-device model (Foundation Models), for who has no Claude or is offline.
// It is one of the AIs of the chats (ChatConversation.swift): ask questions, get errors explained, let it change
// and run your code. It uses the same tools as Claude (the most useful ones: the model is small and its
// memory is short), with the access level chosen in Claude › access.
// It works on devices with Apple Intelligence (iPadOS 26+, M1 or A17 Pro and later); elsewhere the
// panel says the device isn't supported.

enum LocalAIAvailability: Equatable {
    case available
    case notSupported           // this iPad has no Apple Intelligence
    case turnedOff              // Apple Intelligence is off in Settings
    case downloading            // the model is still being downloaded
    case unknown(String)

    static var current: LocalAIAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return .notSupported
            case .appleIntelligenceNotEnabled: return .turnedOff
            case .modelNotReady: return .downloading
            @unknown default: return .unknown("\(reason)")
            }
        @unknown default:
            return .unknown("")
        }
    }
}

// MARK: - The tools for the local model: the same as Claude's, described for a small model

@MainActor
enum LocalAIRunner {
    // the tools the local model gets (few: their descriptions take room in its short memory)
    static let chosen: [String: String] = [
        "get_state": "Version and build of Idle Pro, and what it shows now: folder, open tabs, cursor, panels, last error.",
        "get_open_file": "The file open in the editor: path, text, cursor line, selection.",
        "list_files": "List the files of the folder.",
        "read_file": "Read a file of the folder.",
        "search_files": "Find text in all the files of the folder.",
        "edit_file": "Change code: replace old_text (exact, appears once) with new_text in a file.",
        "write_file": "Create a file or replace all its text.",
        "run_file": "Run a .py file and get what it printed (and the error, if any).",
        "run_python": "Run a few lines of Python and get the output.",
        "get_problems": "The last error: file, line, message.",
        "get_terminal": "The last lines of the terminal.",
        "run_command": "Run a command of the app by its title (like View: Toggle Terminal).",
        "terminal_run": "Type a command in the terminal (pip install x, python3 file.py, ls).",
        "get_ui_tree": "The buttons and tabs on screen now, with their ids (to tap one with tap_element).",
        "tap_element": "Tap a button or tab of the app by its id from get_ui_tree (like activity.explorer).",
    ]

    // A JSON schema of an Idle tool → the schema of Foundation Models
    static func schema(_ spec: AgentTools.Spec, description: String) -> GenerationSchema? {
        let props = spec.schema["properties"] as? [String: [String: Any]] ?? [:]
        let required = Set(spec.schema["required"] as? [String] ?? [])
        var list: [DynamicGenerationSchema.Property] = []
        for key in props.keys.sorted() {
            let p = props[key] ?? [:]
            let kind = p["type"] as? String ?? "string"
            let d = p["description"] as? String
            let s: DynamicGenerationSchema
            if let choices = p["enum"] as? [String] {
                s = DynamicGenerationSchema(name: spec.name + "_" + key, anyOf: choices)
            } else if kind == "integer" {
                s = DynamicGenerationSchema(type: Int.self)
            } else if kind == "boolean" {
                s = DynamicGenerationSchema(type: Bool.self)
            } else if kind == "array" {
                s = DynamicGenerationSchema(arrayOf: DynamicGenerationSchema(type: Int.self), minimumElements: nil, maximumElements: nil)
            } else {
                s = DynamicGenerationSchema(type: String.self)
            }
            list.append(DynamicGenerationSchema.Property(name: key, description: d, schema: s, isOptional: !required.contains(key)))
        }
        let root = DynamicGenerationSchema(name: spec.name, description: description, properties: list)
        return try? GenerationSchema(root: root, dependencies: [])
    }

    static let instructions = """
    You are the assistant built into Idle Pro, a code editor for iPad that looks like VS Code, where students write Python.
    Always answer in the language the user writes in. Be short, clear and friendly.
    Before answering about the user's code, look at it with the tools (get_open_file, read_file).
    To change code use edit_file with the exact old text, then run_file to check that it works.
    When there is an error, explain what it means and how to fix it, simply.
    Put code in markdown code blocks.
    """

    // a new conversation: run does a tool for it (name, arguments as JSON → what the model reads)
    static func makeSession(_ access: AgentAccess, run: @escaping @Sendable (String, String) async -> String) -> LanguageModelSession {
        var tools: [any Tool] = []
        for spec in AgentTools.allSpecs {
            guard let d = chosen[spec.name], access.allows(spec.name), let s = schema(spec, description: d) else { continue }
            tools.append(IdleTool(name: spec.name, description: d, parameters: s, run: run))
        }
        let text = instructions
        return LanguageModelSession(tools: tools) { text }
    }

    static func explain(_ e: LanguageModelSession.GenerationError) -> String {
        switch e {
        case .exceededContextWindowSize: return "The conversation is too long for the local model: start a new chat."
        case .guardrailViolation: return "The local model can't answer this question."
        case .unsupportedLanguageOrLocale: return "The local model doesn't speak this language yet: try in English or Italian."
        case .assetsUnavailable: return "The model isn't ready: Apple Intelligence may still be downloading."
        case .rateLimited: return "Too many questions in a short time: wait a moment."
        default: return "The local model couldn't answer: " + e.localizedDescription
        }
    }
}

// One tool of Idle, as Foundation Models wants it (its arguments arrive as generated JSON)
struct IdleTool: Tool {
    let name: String
    let description: String
    let parameters: GenerationSchema
    let run: @Sendable (String, String) async -> String

    func call(arguments: GeneratedContent) async throws -> String {
        await run(name, arguments.jsonString)
    }
}

// MARK: - Why it can't be used here (the page of the local AI in the panel, Chat.swift)

struct LocalAIUnavailable: View {
    @ObservedObject private var library = ChatLibrary.shared

    var body: some View {
        VStack(spacing: 14) {
            Codicon(.sparkleFilled, size: 34, color: Color(hex: AIAgent.localAI.color))
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(VS.fg)
                .multilineTextAlignment(.center)
            Text(detail).font(.system(size: 12)).foregroundStyle(VS.descFg)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            switch library.local {
            case .notSupported:
                Link("Supported devices", destination: URL(string: "https://support.apple.com/121115")!)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                    .agentControl("localAI.supportedDevices", "Supported devices (Apple support page)", role: "link") {
                        if let u = URL(string: "https://support.apple.com/121115") { UIApplication.shared.open(u) }
                    }
            case .turnedOff:
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                .agentControl("localAI.openSettings", "Open the iPad Settings (to turn on Apple Intelligence)") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            default:
                Button("Try Again") { library.refreshLocal() }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.accent)
                    .agentControl("localAI.tryAgain", "Try Again (local AI)") { library.refreshLocal() }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        switch library.local {
        case .notSupported: return "Your device is not supported"
        case .turnedOff: return "Apple Intelligence is off"
        case .downloading: return "The model is downloading"
        default: return "The local AI isn't available"
        }
    }

    private var detail: String {
        switch library.local {
        case .notSupported: return "The local AI uses Apple Intelligence, which needs an iPad with M1 or A17 Pro or later. You can still use Claude, Gemini or ChatGPT."
        case .turnedOff: return "Turn on Apple Intelligence in Settings › Apple Intelligence & Siri, then come back here."
        case .downloading: return "Apple Intelligence is getting ready on this iPad: try again in a few minutes."
        case .unknown(let r): return r.isEmpty ? "Try again later." : r
        case .available: return ""
        }
    }
}
