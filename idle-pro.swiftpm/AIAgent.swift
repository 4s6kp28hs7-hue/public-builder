import SwiftUI
import UIKit

// MARK: - Which AI is working in Idle Pro
// The pointer, the bar with Stop, the lines in the editor and in the terminal show the name, the color and
// the logo of the AI that is using the app: Claude (the Claude app connector or the Chat with the API key)
// or the local AI (Apple Foundation Models). ChatGPT and Gemini are ready for later.
// Logos: only the official images given by Tommaso (Assets: ClaudeLogo, GeminiLogo, ChatGPTLogo — the
// ChatGPT one is a black shape, drawn in the color of the place). The local AI always has the two stars,
// purple.

enum AIAgent: String, CaseIterable, Codable {
    case claude, localAI, chatGPT, gemini

    // the AI working now (read from any thread: the terminal marks its lines from the Python thread)
    nonisolated(unsafe) static var current: AIAgent = .claude

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .localAI: return "Local AI"
        case .chatGPT: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    // from its name in a file ("Claude", "chatgpt")
    static func named(_ text: String) -> AIAgent? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.first { $0.name.lowercased() == t || $0.rawValue.lowercased() == t }
    }

    // Claude orange; local AI purple, Gemini blue-azure, ChatGPT light grey (chosen by Tommaso on 15 Dec)
    var color: UInt32 {
        switch self {
        case .claude: return 0xD87857
        case .localAI: return 0x9B6BFF
        case .gemini: return 0x4A9DFF
        case .chatGPT: return 0xC9CCD1
        }
    }

    var uiColor: UIColor {
        UIColor(red: CGFloat((color >> 16) & 0xFF) / 255, green: CGFloat((color >> 8) & 0xFF) / 255,
                blue: CGFloat(color & 0xFF) / 255, alpha: 1)
    }

    // text on a background of its color (light grey needs dark text)
    var uiTextOnColor: UIColor { self == .chatGPT ? UIColor(white: 0.12, alpha: 1) : .white }

    // the official logo in the Assets, if there is one
    private var assetName: String? {
        switch self {
        case .claude: return "ClaudeLogo"
        case .gemini: return "GeminiLogo"
        case .chatGPT: return "ChatGPTLogo"
        case .localAI: return nil
        }
    }

    // the logo as a picture (for the bar with Stop)
    func logo(size: CGFloat) -> UIImage? {
        if self == .chatGPT { return UIImage(named: "ChatGPTLogo")?.withTintColor(uiColor, renderingMode: .alwaysOriginal) }
        if let n = assetName { return UIImage(named: n) }
        return AIAgent.sparkle(size: size, color: uiColor)
    }

    // the two stars of the codicons, drawn in a color
    static func sparkle(size: CGFloat, color: UIColor) -> UIImage {
        let font = unsafeBitCast(CodiconFont.ctFont(size), to: UIFont.self)
        let text = NSAttributedString(string: CI.sparkleFilled.char,
                                      attributes: [.font: font, .foregroundColor: color])
        let r = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return r.image { _ in
            let b = text.size()
            text.draw(at: CGPoint(x: (size - b.width) / 2, y: (size - b.height) / 2))
        }
    }

    // the pointer: Tommaso's cursor (the one of Claude) for every AI, in its color: the white border
    // (AICursorBorder) and the inside (AICursorFill, a template) drawn in the color of the AI
    func cursor() -> UIImage? {
        if self == .claude { return UIImage(named: "ClaudeCursor") }
        guard let border = UIImage(named: "AICursorBorder"), let fill = UIImage(named: "AICursorFill") else { return nil }
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = border.scale
        return UIGraphicsImageRenderer(size: border.size, format: f).image { _ in
            border.draw(at: .zero)
            fill.withTintColor(uiColor, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
    }
}

// The logo of an AI in SwiftUI (Claude: its PNG; the others: the two stars in their color)
struct AIAgentMark: View {
    var agent: AIAgent
    var size: CGFloat = 16

    var body: some View {
        switch agent {
        case .claude:
            ClaudeMark(size: size)
        case .gemini:
            Image("GeminiLogo").resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
        case .chatGPT:
            // black in the official image: drawn in the color of the text of the theme, like the other icons
            Image("ChatGPTLogo").renderingMode(.template).resizable().interpolation(.high).scaledToFit()
                .foregroundStyle(VS.fg).frame(width: size, height: size)
        case .localAI:
            Codicon(.sparkleFilled, size: size, color: Color(hex: agent.color))
        }
    }
}
