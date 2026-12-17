import SwiftUI
import UIKit

// MARK: - OUTPUT: the log of Python itself (loading, downloads, libraries), in the VS Code log format
// 2026-11-29 12:57:01.123 [info] Python 3.12 ready

struct OutputPanel: View {
    @ObservedObject var term: TerminalLog
    var fontSize: CGFloat = 12

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
        let lines = term.lines.filter { $0.output }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { l in
                        row(l).id(l.id)
                    }
                }
                .textSelection(.enabled)
                .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 4)
            }
            .onChange(of: lines.count) { _, _ in
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onAppear {
                if let last = lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    // Colors of the "log" language of VS Code: date green, level blue / red
    private func row(_ l: OutLine) -> some View {
        var date = AttributedString(OutputPanel.stamp.string(from: l.date) + " ")
        date.foregroundColor = Color(hex: 0x6A9955)
        let isError = l.kind == .err
        var level = AttributedString(isError ? "[error] " : "[info] ")
        level.foregroundColor = isError ? Color(hex: 0xF44747) : Color(hex: 0x569CD6)
        var text = AttributedString(l.text)
        text.foregroundColor = Color(hex: 0xCCCCCC)
        return Text(date + level + text)
            .font(MonoFont.font(fontSize))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 1)
    }
}

// MARK: - DEBUG CONSOLE: evaluate expressions while the debugger is paused

struct DebugConsolePanel: View {
    @ObservedObject var console: DebugConsoleLog
    let paused: Bool
    var fontSize: CGFloat = 13
    let onEvaluate: (String) -> Void
    @State private var text = ""
    @State private var history: [String] = []
    @State private var historyIndex: Int?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(console.lines) { l in row(l).id(l.id) }
                    }
                    .textSelection(.enabled)
                    .padding(.leading, 20).padding(.trailing, 12).padding(.vertical, 4)
                }
                .onChange(of: console.lines.count) { _, _ in
                    if let last = console.lines.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            // the input at the bottom, with the › of VS Code
            HStack(spacing: 6) {
                Codicon(.chevronRight, size: 14, color: paused ? VS.link : VS.descFg)
                TextField("", text: $text,
                          prompt: Text(paused ? "" : "Please start a debug session to evaluate expressions")
                            .foregroundStyle(Color(hex: 0x989898)))
                    .font(MonoFont.font(fontSize))
                    .foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .disabled(!paused)
                    .onSubmit { submit() }
                    .agentField("debugConsole.input", "Debug Console: a Python expression to evaluate while paused", text: $text,
                                submit: { submit() }, focus: { focused = true })
                    .onKeyPress(.upArrow) { older(); return .handled }
                    .onKeyPress(.downArrow) { newer(); return .handled }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .overlay(alignment: .top) { VS.border.frame(height: 1) }
        }
        .onChange(of: paused) { _, p in if p { focused = true } }
    }

    private func row(_ l: ConsoleLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if l.kind == .input {
                Codicon(.chevronRight, size: 12, color: VS.descFg)
            }
            Text(l.text)
                .font(MonoFont.font(fontSize))
                .foregroundStyle(color(l.kind))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }

    private func color(_ k: ConsoleLine.Kind) -> Color {
        switch k {
        case .input: return VS.descFg
        case .result: return Color(hex: 0xCCCCCC)
        case .error: return Color(hex: 0xF48771)
        }
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        history.append(t)
        historyIndex = nil
        text = ""
        onEvaluate(t)
        DispatchQueue.main.async { focused = true }
    }

    // ↑ ↓ go through the expressions already typed
    private func older() {
        guard !history.isEmpty else { return }
        let i = max(0, (historyIndex ?? history.count) - 1)
        historyIndex = i
        text = history[i]
    }

    private func newer() {
        guard let i = historyIndex else { return }
        if i + 1 < history.count {
            historyIndex = i + 1
            text = history[i + 1]
        } else {
            historyIndex = nil
            text = ""
        }
    }
}

// MARK: - PORTS: same table as VS Code, empty (programs run inside the app and can't open ports)

struct PortsPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                header("Port", width: 140)
                header("Forwarded Address", width: 220)
                header("Running Process", width: 200)
                header("Origin", width: nil)
            }
            .frame(height: 24)
            .overlay(alignment: .bottom) { VS.border.frame(height: 1) }
            VStack(alignment: .leading, spacing: 6) {
                Text("No forwarded ports.")
                    .font(.system(size: 13))
                    .foregroundStyle(VS.fg)
                Text("Python runs inside Idle (in the app's own engine), so programs can't open network ports to forward.")
                    .font(.system(size: 13))
                    .foregroundStyle(VS.descFg)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 10)
            Spacer(minLength: 0)
        }
    }

    private func header(_ t: String, width: CGFloat?) -> some View {
        Text(t)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(VS.fg)
            .padding(.leading, 20)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? CGFloat.infinity : nil, alignment: .leading)
    }
}
