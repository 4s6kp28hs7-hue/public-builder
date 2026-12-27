import SwiftUI
import Combine

// MARK: - Where Claude is working (chat with the API key or the Claude app connector):
// what it is doing now, and the file and lines of its last change. The editor tints those lines
// in orange with Claude's name on the first one, the status bar says what it is doing, and with
// "Follow" on the editor opens the file Claude is changing, at the line.

@MainActor
final class ClaudeActivity: ObservableObject {
    static let shared = ClaudeActivity()
    // the color of the AI at work (Claude orange, local AI purple…: AIAgent)
    nonisolated static var color: UInt32 { AIAgent.current.color }

    // the AI that uses the app now: its name, color and logo on the pointer, the bar, the lines
    func setAgent(_ a: AIAgent) {
        guard AIAgent.current != a else { return }
        AIAgent.current = a
        objectWillChange.send()
        NotificationCenter.default.post(name: .claudeActivityChanged, object: nil)
    }

    @Published private(set) var doing: String?               // "Editing main.py"
    @Published private(set) var busy = false
    // Claude is at work (a tool, or the Chat writing): stays on a moment between tools, so the
    // status bar doesn't flicker
    @Published private(set) var working = false
    private var workingOff: DispatchWorkItem?
    private var thinking = false

    private func setWorking(_ on: Bool) {
        workingOff?.cancel()
        if on {
            if !working { working = true }
            return
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, !self.busy, !self.thinking else { return }
            self.working = false
        }
        workingOff = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    // the Chat (API key) is writing an answer
    func setThinking(_ on: Bool) {
        thinking = on
        setWorking(on || busy)
    }
    @Published private(set) var file: String?                // the file of the last change
    @Published private(set) var lines: ClosedRange<Int>?     // its changed lines (from 1)
    @Published var follow: Bool {
        didSet { UserDefaults.standard.set(follow, forKey: "claude.follow") }
    }
    private var clearing: DispatchWorkItem?

    // The plan of a long task (set_plan): the bar shows "Step 3 of 8 · …"
    @Published private(set) var plan: [String] = []
    @Published private(set) var planStep = 0          // from 1; past the last = finished
    private var planEnd: DispatchWorkItem?

    func setPlan(steps: [String]?, current: Int?, finished: Bool, clear: Bool) {
        planEnd?.cancel()
        if clear { plan = []; planStep = 0; return }
        if let s = steps, !s.isEmpty { plan = s; if current == nil { planStep = 1 } }
        if let c = current { planStep = max(1, c) }
        if finished { planStep = plan.count + 1 }
        // finished: the bar says so for a moment, and a notification if the user isn't in Idle Pro
        if !plan.isEmpty && planStep > plan.count {
            AgentNotifier.shared.postInfo(title: "\(AIAgent.current.name) finished", body: "\(plan.count) of \(plan.count) steps: " + (plan.last ?? ""))
            let w = DispatchWorkItem { [weak self] in
                self?.plan = []
                self?.planStep = 0
            }
            planEnd = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
        }
    }

    // Stop (the bar over the window): the tools refuse until Resume, or 20 seconds without calls
    @Published private(set) var halted = false
    private var haltEnd: DispatchWorkItem?
    private var changes: AnyCancellable?

    private init() {
        follow = UserDefaults.standard.object(forKey: "claude.follow") as? Bool ?? true
        // the bar with Stop follows what Claude is doing
        changes = objectWillChange.sink { _ in
            DispatchQueue.main.async { NotificationCenter.default.post(name: .claudeActivityChanged, object: nil) }
        }
        DispatchQueue.main.async { AgentOverlay.shared.start() }
    }

    // the user pressed Stop: the Chat stops, the tools refuse, the pointer goes away
    func stop() {
        halted = true
        ClaudeTerminal.active = false
        NotificationCenter.default.post(name: .claudeStop, object: nil)
        AgentPointer.shared.hide()
        thinking = false
        busy = false
        workingOff?.cancel()
        working = false
        doing = nil
        holdHalt()
    }

    func resume() {
        haltEnd?.cancel()
        if halted { halted = false }
    }

    // a tool refused because of Stop: the stop lasts 20 seconds more
    func refused() { holdHalt() }

    private func holdHalt() {
        haltEnd?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.halted = false }
        haltEnd = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }

    // a tool starts
    func begin(_ text: String) {
        clearing?.cancel()
        doing = text
        busy = true
        ClaudeTerminal.active = true
        // the first time Claude works: the permission for the "Claude needs you" notifications
        AgentNotifier.shared.prepare()
        setWorking(true)
    }

    // a file was changed: these lines
    func changed(_ path: String, _ r: ClosedRange<Int>?) {
        file = path
        lines = r
    }

    // the tool is done: the marks stay a few seconds, then go away
    func end() {
        busy = false
        // what the tool printed reaches the terminal a moment later (the log is flushed every 50 ms)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            if self?.busy == false { ClaudeTerminal.active = false }
        }
        setWorking(thinking)
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.doing = nil
            self.file = nil
            self.lines = nil
        }
        clearing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    // the notes of the editor for a file
    func notes(for name: String) -> [Int: InlineNote] {
        guard file == name, let r = lines else { return [:] }
        var out: [Int: InlineNote] = [:]
        let label = busy ? "\(AIAgent.current.name) is editing" : AIAgent.current.name
        for n in r.prefix(400) {
            out[n] = InlineNote(text: n == r.lowerBound ? label : "", color: ClaudeActivity.color,
                                icon: n == r.lowerBound ? "ai:" + AIAgent.current.rawValue : nil)
        }
        return out
    }

    // The lines that differ between two texts (in the new text)
    static func changedLines(_ a: String, _ b: String) -> ClosedRange<Int>? {
        let x = a.components(separatedBy: "\n")
        let y = b.components(separatedBy: "\n")
        var i = 0
        while i < x.count && i < y.count && x[i] == y[i] { i += 1 }
        if i == x.count && i == y.count { return nil }
        var j = 0
        while j < x.count - i && j < y.count - i && x[x.count - 1 - j] == y[y.count - 1 - j] { j += 1 }
        let lastIndex = min(max(i, y.count - 1 - j), max(0, y.count - 1))
        let first = min(i, max(0, y.count - 1))
        return (first + 1)...(lastIndex + 1)
    }

    // what a tool does, in a few words (the status bar)
    static func describe(_ name: String, _ path: String) -> String {
        let f = path.isEmpty ? "" : Workspace.displayName(path)
        switch name {
        case "list_files": return "Looking at the files"
        case "read_file": return "Reading " + f
        case "get_open_file": return "Looking at the editor"
        case "get_problems": return "Reading the problems"
        case "get_terminal": return "Reading the terminal"
        case "open_file": return "Opening " + f
        case "write_file": return "Writing " + f
        case "edit_file": return "Editing " + f
        case "delete_file": return "Deleting " + f
        case "run_file": return "Running " + f
        case "run_python": return "Running Python"
        case "use_skill": return "Reading a skill"
        case "save_skill": return "Saving a skill"
        case "browser_open": return "Opening a page"
        case "browser_read": return "Reading the page"
        case "browser_screenshot": return "Looking at the page"
        case "browser_run_js": return "Working in the page"
        case "browser_devtools": return "Inspecting the page"
        case "get_ui_tree": return "Looking at the controls"
        case "ui_coverage": return "Checking what \(AIAgent.current.name) can reach"
        case "app_screenshot": return "Looking at the screen"
        case "tap_element", "tap_point": return "Tapping"
        case "long_press": return "Opening a menu"
        case "drag": return "Dragging"
        case "press_shortcut": return "Pressing keys"
        case "set_plan": return "Planning"
        case "wait_for": return "Waiting"
        case "type_text", "press_key": return "Typing"
        case "scroll": return "Scrolling"
        case "get_state": return "Looking at Idle Pro"
        case "search_files": return "Searching the files"
        case "get_output": return "Reading the output"
        case "get_settings", "update_settings": return "In the settings"
        case "terminal_run", "terminals": return "In the terminal"
        case "visualize": return "Visualizing step by step"
        case "debug": return "Debugging"
        case "tests": return "Testing"
        case "git": return "In Source Control"
        case "extensions": return "In the extensions"
        case "layout": return "Changing the layout"
        case "folder", "create_folder": return "In the folders"
        default: return "Working"
        }
    }
}


// Claude is running a tool: what the terminal prints now is marked as Claude's (read from any thread)
enum ClaudeTerminal {
    static var active = false
}

// The edge of the screen under the status bar: Claude's color while Claude works (fading in and out)
struct ClaudeEdge: View {
    let base: Color
    @ObservedObject private var activity = ClaudeActivity.shared

    var body: some View {
        ZStack {
            base
            Color(hex: ClaudeActivity.color).opacity(activity.working ? 1 : 0)
        }
        .animation(.easeInOut(duration: 0.45), value: activity.working)
    }
}
