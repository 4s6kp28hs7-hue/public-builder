import SwiftUI
import UIKit

// MARK: - Recorded run (sent by Python as JSON)

enum VizValue {
    case prim(String, String)      // repr, type name
    case ref(Int)                  // id of an object in the heap
    
    static func parse(_ a: Any?) -> VizValue {
        guard let arr = a as? [Any], let tag = arr.first as? String else { return .prim("?", "") }
        if tag == "r", arr.count > 1, let i = arr[1] as? Int { return .ref(i) }
        let r = arr.count > 1 ? (arr[1] as? String ?? "") : ""
        let t = arr.count > 2 ? (arr[2] as? String ?? "") : ""
        return .prim(r, t)
    }
}

struct VizObject {
    let type: String               // list, tuple, set, dict, instance, func, class, other
    let name: String
    let items: [VizValue]
    let pairs: [(VizValue, VizValue)]
    let fields: [(String, VizValue)]
    let more: Int
    let repr: String
    
    var children: [VizValue] {
        items + pairs.flatMap { [$0.0, $0.1] } + fields.map { $0.1 }
    }
    
    static func parse(_ o: [String: Any]) -> VizObject {
        let items = (o["items"] as? [Any] ?? []).map { VizValue.parse($0) }
        let pairs: [(VizValue, VizValue)] = (o["pairs"] as? [[Any]] ?? []).compactMap { p in
            p.count == 2 ? (VizValue.parse(p[0]), VizValue.parse(p[1])) : nil
        }
        let fields: [(String, VizValue)] = (o["fields"] as? [[Any]] ?? []).compactMap { p in
            guard p.count == 2, let k = p[0] as? String else { return nil }
            return (k, VizValue.parse(p[1]))
        }
        return VizObject(type: o["t"] as? String ?? "other", name: o["name"] as? String ?? "",
                         items: items, pairs: pairs, fields: fields,
                         more: o["more"] as? Int ?? 0, repr: o["repr"] as? String ?? "")
    }
}

struct VizFrame {
    let name: String
    let vars: [(String, VizValue)]
    let ret: VizValue?

    static func parse(_ f: [String: Any]) -> VizFrame {
        let vars: [(String, VizValue)] = (f["vars"] as? [[Any]] ?? []).compactMap { p in
            guard p.count == 2, let k = p[0] as? String else { return nil }
            return (k, VizValue.parse(p[1]))
        }
        return VizFrame(name: f["name"] as? String ?? "", vars: vars, ret: f["ret"].map { VizValue.parse($0) })
    }
}

struct VizStep {
    let line: Int
    let event: String              // line, call, return, exception
    let frames: [VizFrame]
    let heap: [Int: VizObject]
    let out: Int                   // how much of the output had been printed
    let exc: String?
    
    // Objects in the order they are first reached from the frames (like Python Tutor)
    var objectOrder: [Int] {
        var seen = Set<Int>()
        var queue: [Int] = []
        func push(_ v: VizValue) {
            if case .ref(let i) = v, heap[i] != nil, !seen.contains(i) {
                seen.insert(i)
                queue.append(i)
            }
        }
        for f in frames {
            for (_, v) in f.vars { push(v) }
            if let r = f.ret { push(r) }
        }
        var k = 0
        while k < queue.count {
            let i = queue[k]
            k += 1
            heap[i]?.children.forEach(push)
        }
        return queue
    }
}

struct VizTrace {
    var steps: [VizStep]
    let output: String
    let error: String?
    let errorLine: Int
    let truncated: Bool
    var lines: [String] = []
    var colored: [AttributedString] = []        // the code already colored (done in the background)
    
}

// Puts the steps together from the pieces that Python sends while it records (class _Viz in PythonRuntime.swift):
// a frame that is 0 is the same as in the step before, "heap" has only the objects that changed, "keys" comes only
// when the objects in sight change. The parts that don't change are shared between the steps (little memory).
// Used only on its queue (PythonRunner.vizQueue).
final class VizBuilder: @unchecked Sendable {
    private var steps: [VizStep] = []
    private var output = ""
    private var objects: [Int: VizObject] = [:]
    private var keys: [Int] = []
    private var heap: [Int: VizObject] = [:]
    private var frames: [VizFrame] = []

    // a piece; the number of the steps so far
    func add(_ text: String) -> Int {
        guard let d = text.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return steps.count }
        output += o["out"] as? String ?? ""
        for s in o["steps"] as? [[String: Any]] ?? [] { add(step: s) }
        return steps.count
    }

    private func add(step o: [String: Any]) {
        var now: [VizFrame] = []
        for (i, f) in (o["frames"] as? [Any] ?? []).enumerated() {
            if let d = f as? [String: Any] {
                now.append(VizFrame.parse(d))
            } else if frames.indices.contains(i) {
                now.append(frames[i])
            }
        }
        frames = now
        let changed = o["heap"] as? [String: Any]
        for (k, v) in changed ?? [:] {
            if let i = Int(k), let d = v as? [String: Any] { objects[i] = VizObject.parse(d) }
        }
        let list = o["keys"] as? [Int]
        if let l = list { keys = l }
        if changed != nil || list != nil {
            var h: [Int: VizObject] = [:]
            h.reserveCapacity(keys.count)
            for k in keys { h[k] = objects[k] }
            heap = h
        }
        steps.append(VizStep(line: o["line"] as? Int ?? 0, event: o["event"] as? String ?? "line",
                             frames: now, heap: heap, out: o["out"] as? Int ?? 0, exc: o["exc"] as? String))
    }

    // the whole recording; end: what Python said at the end (nil: stopped before)
    func trace(code: String, end: String?) -> VizTrace? {
        var error: String?
        var line = 0
        var cut = end == nil
        if let t = end {
            guard let d = t.data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
            error = o["error"] as? String
            line = o["errline"] as? Int ?? 0
            cut = o["truncated"] as? Bool ?? false
        }
        if error != nil && line == 0, let last = steps.last { line = last.line }
        let lines = code.components(separatedBy: "\n")
        return VizTrace(steps: steps, output: output, error: error, errorLine: line, truncated: cut,
                        lines: lines, colored: VizColoring.lines(lines))
    }
}

// MARK: - Arrow anchors

struct VizAnchor {
    let from: Bool                 // true = a reference dot, false = an object box
    let target: Int
    let bounds: Anchor<CGRect>
}

struct VizAnchorKey: PreferenceKey {
    static let defaultValue: [VizAnchor] = []
    static func reduce(value: inout [VizAnchor], nextValue: () -> [VizAnchor]) {
        value.append(contentsOf: nextValue())
    }
}

// Colors the code of the visualizer like the editor. Not part of a view, so it can run in the background.
enum VizColoring {
    static func lines(_ lines: [String]) -> [AttributedString] {
        let code = lines.joined(separator: "\n")
        let storage = NSTextStorage(string: code)
        Highlighter.apply(to: storage)
        let ns = code as NSString
        var out: [AttributedString] = []
        var loc = 0
        for line in lines {
            let len = (line as NSString).length
            var a = AttributedString()
            if len == 0 {
                a = AttributedString(" ")
            } else {
                storage.enumerateAttribute(.foregroundColor, in: NSRange(location: loc, length: len)) { v, r, _ in
                    var piece = AttributedString(ns.substring(with: r))
                    if let c = v as? UIColor { piece.foregroundColor = Color(uiColor: c) }
                    a += piece
                }
            }
            out.append(a)
            loc += len + 1
        }
        return out
    }
}

// MARK: - The window while the steps are being recorded (it opens at once, then fills)

struct VisualizerLoadingOverlay: View {
    let fileName: String
    let steps: Int                   // recorded so far
    let limit: Int
    let onStop: () -> Void           // stops and shows the steps recorded
    let onClose: () -> Void
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Codicon(.graph, size: 16, color: VS.link)
                        Text("Visualize: \(Workspace.displayName(fileName))")
                            .font(.system(size: 13))
                            .foregroundStyle(VS.tabActiveFg)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        ActionButton(icon: .close, help: "Cancel (Esc)", agentID: "visualizer.cancel", action: onClose)
                    }
                    .padding(.leading, 12).padding(.trailing, 8)
                    .frame(height: VS.tabHeight)
                    .background(VS.tabsBar)
                    VS.border.frame(height: 1)
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(VS.fg)
                        Text(steps == 0 ? "Recording the steps…" : "Recording the steps… \(steps)")
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(VS.fg)
                        // how long the program is isn't known before it ends: the bar goes towards the limit
                        ProgressView(value: Double(min(steps, limit)), total: Double(limit))
                            .tint(VS.accent)
                            .frame(width: 280)
                        Text(steps > 500 ? "This is a big program: it can take a while. Up to \(limit) steps are recorded."
                             : "The program runs once and every step is saved (up to \(limit)).")
                            .font(.system(size: 12))
                            .foregroundStyle(VS.descFg)
                            .multilineTextAlignment(.center)
                        VSButton(title: "Stop and Show the Steps", secondary: true, enabled: steps > 0, action: onStop)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: max(300, min(geo.size.width - 24, 1400)),
                       height: max(300, geo.size.height - 24))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background {
            Button("", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false)
        }
    }
}

// MARK: - Overlay (Python Tutor layout, VS Code look)

struct VisualizerOverlay: View {
    let trace: VizTrace
    let fileName: String
    let onClose: () -> Void
    
    @State private var index = 0
    @State private var colored: [AttributedString] = []
    // Share of the width (or height) for the code, remembered between uses
    @AppStorage("viz.split") private var savedSplit: Double = 0.42
    @State private var split: Double = 0.42
    @State private var splitStart: Double?
    
    private var step: VizStep { trace.steps[min(index, trace.steps.count - 1)] }
    private var count: Int { trace.steps.count }
    private var previousLine: Int? { index > 0 ? trace.steps[index - 1].line : nil }
    private var theme: SyntaxTheme { SyntaxTheme.current }
    private var atEnd: Bool { index >= count - 1 }
    
    // Python Tutor colors for the two arrows
    private let justRanColor = Color(hex: 0x8CC152)
    private let nextColor = Color(hex: 0xE5484D)
    private let cellBorder = Color(hex: 0x3C3C3C)
    private let cellBG = Color(hex: 0x252526)
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                VStack(spacing: 0) {
                    header
                    VS.border.frame(height: 1)
                    content(geo.size)
                }
                .frame(width: max(300, min(geo.size.width - 24, 1400)),
                       height: max(300, geo.size.height - 24))
                .background(VS.editor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.5), radius: 24, y: 8)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear {
            colored = trace.colored.isEmpty ? VisualizerOverlay.colorLines(trace.lines) : trace.colored
            split = savedSplit
        }
        // keyboard: ← → move, Home / End jump, Esc closes
        .background {
            Group {
                Button("") { index = max(0, index - 1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { index = min(count - 1, index + 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { index = 0 }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("") { index = count - 1 }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("", action: onClose).keyboardShortcut(.cancelAction)
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
    }
    
    // MARK: Header: like an editor tab of VS Code
    
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Codicon(.graph, size: 16, color: VS.link)
                Text("Visualize: \(Workspace.displayName(fileName))")
                    .font(.system(size: 13))
                    .foregroundStyle(VS.tabActiveFg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: VS.tabHeight)
            .background(VS.editor)
            .overlay(alignment: .top) { VS.accent.frame(height: 1) }
            .overlay(alignment: .trailing) { VS.border.frame(width: 1) }
            Spacer(minLength: 8)
            Text("Python Tutor style · \(count) step\(count == 1 ? "" : "s")")
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
                .lineLimit(1)
            ActionButton(icon: .close, help: "Close (Esc)", action: onClose)
                .padding(.horizontal, 8)
        }
        .frame(height: VS.tabHeight)
        .background(VS.tabsBar)
    }
    
    // MARK: Layout
    
    // Code (with controls and output) on the left, frames and objects on the right;
    // one above the other in narrow windows
    private func content(_ size: CGSize) -> some View {
        GeometryReader { g in
            if size.width >= 820 {
                let total = g.size.width
                let codeW = min(max(260, total * split), max(260, total - 340))
                HStack(spacing: 0) {
                    leftColumn.frame(width: codeW)
                    splitHandle(vertical: true, total: total)
                    diagram
                }
            } else {
                let total = g.size.height
                let codeH = min(max(220, total * split), max(220, total - 200))
                VStack(spacing: 0) {
                    leftColumn.frame(height: codeH)
                    splitHandle(vertical: false, total: total)
                    diagram
                }
            }
        }
    }
    
    // A VS Code sash: 1 pt line, lit while dragging
    private func splitHandle(vertical: Bool, total: CGFloat) -> some View {
        ZStack {
            VS.border.frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            if splitStart != nil {
                VS.accent.frame(width: vertical ? 4 : nil, height: vertical ? nil : 4)
            }
        }
        .frame(width: vertical ? 8 : nil, height: vertical ? nil : 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    if splitStart == nil { splitStart = split }
                    let delta = (vertical ? v.translation.width : v.translation.height) / max(total, 1)
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) {
                        split = min(0.75, max(0.2, (splitStart ?? split) + Double(delta)))
                    }
                }
                .onEnded { _ in
                    splitStart = nil
                    savedSplit = split
                }
        )
        .accessibilityLabel("Resize code and drawing")
    }
    
    private var leftColumn: some View {
        VStack(spacing: 0) {
            codePane
            legend
            if let msg = errorText { errorBox(msg) }
            VS.border.frame(height: 1)
            controls
            VS.border.frame(height: 1)
            outputBox
        }
    }
    
    // MARK: Code with the two arrows
    
    // A scroll view in both directions centers content smaller than itself: the minimum frame
    // (as wide as the pane, aligned top-left) keeps the code against the left margin
    private var codePane: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(trace.lines.indices, id: \.self) { i in
                            codeLine(i).id(i + 1)
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                }
                .onAppear { proxy.scrollTo(step.line, anchor: UnitPoint(x: 0, y: 0.5)) }
                .onChange(of: index) { _, _ in
                    withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(step.line, anchor: UnitPoint(x: 0, y: 0.5)) }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background(VS.editor)
    }
    
    private func codeLine(_ i: Int) -> some View {
        let n = i + 1
        let isNext = n == step.line && !atEndAndFinished
        let justRan = n == previousLine || (atEndAndFinished && n == step.line)
        let isError = isNext && step.event == "exception"
        return HStack(spacing: 0) {
            ZStack {
                if justRan && !isNext { arrow(justRanColor) }
                if isNext { arrow(isError ? VS.errorFg : nextColor) }
            }
            .frame(width: 22)
            Text("\(n)")
                .font(MonoFont.font(13))
                .foregroundStyle(isNext ? Color(uiColor: VS.lineNumberActive) : Color(uiColor: VS.lineNumber))
                .frame(width: 32, alignment: .trailing)
                .padding(.trailing, 14)
            Group {
                if i < colored.count {
                    Text(colored[i])
                } else {
                    Text(trace.lines[i].isEmpty ? " " : trace.lines[i])
                        .foregroundStyle(Color(hex: theme.text))
                }
            }
            .font(MonoFont.font(13))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 21)
        .background(isNext ? (isError ? VS.errorFg.opacity(0.14) : Color(hex: 0xFFFF00).opacity(0.10)) : Color.clear)
    }
    
    // "Program finished": the last line ran, nothing comes next
    private var atEndAndFinished: Bool {
        atEnd && step.event == "return" && step.frames.count <= 1 && trace.error == nil
    }
    
    private func arrow(_ c: Color) -> some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(c)
    }
    
    // Same colors as the editor, line by line
    static func colorLines(_ lines: [String]) -> [AttributedString] { VizColoring.lines(lines) }
    
    // The legend under the code, as in Python Tutor
    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                arrow(justRanColor)
                Text("line that just executed")
            }
            HStack(spacing: 6) {
                arrow(nextColor)
                Text("next line to execute")
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12))
        .foregroundStyle(VS.descFg)
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(VS.editor)
        .overlay(alignment: .top) { VS.border.frame(height: 1) }
    }
    
    private var errorText: String? {
        if step.event == "exception" { return step.exc ?? trace.error }
        if atEnd, let e = trace.error { return e }
        return nil
    }
    
    private func errorBox(_ msg: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Codicon(.error, size: 16, color: VS.errorFg)
            Text(msg)
                .font(MonoFont.font(12))
                .foregroundStyle(VS.fg)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(VS.errorFg.opacity(0.10))
        .overlay(Rectangle().stroke(VS.errorFg.opacity(0.6), lineWidth: 1))
        .padding(.horizontal, 12).padding(.bottom, 10)
    }
    
    // MARK: Step controls (<< First  < Prev  Next >  Last >>)
    
    private var eventText: String {
        if atEndAndFinished { return "Program finished" }
        let fn = step.frames.last?.name ?? ""
        switch step.event {
        case "call": return "Calling \(fn)()"
        case "return":
            if fn == "Global frame" { return trace.error != nil ? "Program stopped by an error" : "Program finished" }
            return "Returning from \(fn)()"
        case "exception": return "Exception on line \(step.line)"
        default: return "Next: line \(step.line)"
        }
    }
    
    private var controls: some View {
        VStack(spacing: 8) {
            Slider(value: Binding(get: { Double(index) },
                                  set: { index = min(count - 1, max(0, Int($0.rounded()))) }),
                   in: 0...Double(max(count - 1, 1)), step: 1)
            .disabled(count <= 1)
            .tint(VS.accent)
            HStack(spacing: 6) {
                VSButton(title: "<< First", secondary: true, enabled: index > 0) { index = 0 }
                VSButton(title: "< Prev", secondary: true, enabled: index > 0) { index = max(0, index - 1) }
                VSButton(title: "Next >", enabled: !atEnd) { index = min(count - 1, index + 1) }
                VSButton(title: "Last >>", secondary: true, enabled: !atEnd) { index = count - 1 }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Step \(index + 1) of \(count)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(VS.fg)
                    Text(eventText)
                        .font(.system(size: 11))
                        .foregroundStyle(errorText != nil ? VS.errorFg : VS.descFg)
                        .lineLimit(1)
                }
            }
            if trace.truncated {
                Text("Only the first \(count) steps were recorded.")
                    .font(.system(size: 11))
                    .foregroundStyle(VS.warningFg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(VS.sideBar)
    }
    
    // MARK: Print output (a small terminal)
    
    private var outputBox: some View {
        let scalars = trace.output.unicodeScalars
        let n = min(step.out, scalars.count)
        let shown = String(String.UnicodeScalarView(scalars.prefix(n)))
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PRINT OUTPUT")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0xE7E7E7))
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { VS.accent.frame(height: 1) }
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 30)
            ScrollViewReader { proxy in
                ScrollView {
                    Text(shown.isEmpty ? " " : shown)
                        .font(MonoFont.font(12))
                        .foregroundStyle(Color(hex: 0xCCCCCC))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.horizontal, 20).padding(.bottom, 8)
                    Color.clear.frame(height: 1).id("end")
                }
                .onChange(of: index) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .frame(height: 140)
        .background(VS.panel)
    }
    
    // MARK: Frames and objects
    
    // Frames and objects start at the top left, like in Python Tutor
    private var diagram: some View {
        GeometryReader { g in
            ScrollView([.horizontal, .vertical]) {
                diagramContent
                    .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VS.editor)
    }
    
    private var diagramContent: some View {
        Group {
            HStack(alignment: .top, spacing: 70) {
                VStack(alignment: .trailing, spacing: 14) {
                    columnTitle("Frames")
                    ForEach(step.frames.indices, id: \.self) { i in
                        frameBox(step.frames[i], current: i == step.frames.count - 1)
                    }
                }
                VStack(alignment: .leading, spacing: 18) {
                    columnTitle("Objects")
                    let order = step.objectOrder
                    ForEach(order, id: \.self) { id in
                        if let o = step.heap[id] { objectBox(o, id: id) }
                    }
                }
            }
            .padding(24)
            .overlayPreferenceValue(VizAnchorKey.self) { anchors in
                GeometryReader { proxy in arrows(anchors, proxy) }
                    .allowsHitTesting(false)
            }
        }
    }
    
    private func columnTitle(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(VS.descFg)
    }
    
    // Python Tutor frame: name on top, then "name | value" rows (names right-aligned)
    private func frameBox(_ f: VizFrame, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(f.name)
                .font(.system(size: 13, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? Color.white : VS.fg)
            if f.vars.isEmpty && f.ret == nil {
                Text(" ").font(.system(size: 12))
            } else {
                Grid(alignment: .trailing, horizontalSpacing: 6, verticalSpacing: 4) {
                    ForEach(f.vars.indices, id: \.self) { i in
                        GridRow {
                            Text(f.vars[i].0)
                                .font(MonoFont.font(13))
                                .foregroundStyle(Color(hex: 0x9CDCFE))
                                .gridColumnAlignment(.trailing)
                            valueCell(f.vars[i].1)
                                .gridColumnAlignment(.leading)
                        }
                    }
                    if let r = f.ret {
                        GridRow {
                            Text("Return value")
                                .font(.system(size: 12))
                                .foregroundStyle(VS.descFg)
                            valueCell(r)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(minWidth: 160, alignment: .leading)
        .background(current ? Color(hex: 0x2A2D2E) : cellBG)
        .overlay(alignment: .leading) { if current { VS.accent.frame(width: 2) } }
        .overlay(Rectangle().stroke(cellBorder, lineWidth: 1))
    }
    
    // A value: written inside the box, or a dot with an arrow to its object
    @ViewBuilder private func value(_ v: VizValue) -> some View {
        switch v {
        case .prim(let r, let t):
            Text(r)
                .font(MonoFont.font(13))
                .foregroundStyle(primColor(t))
                .lineLimit(1)
                .fixedSize()
        case .ref(let id):
            Circle()
                .fill(step.heap[id] != nil ? VS.link : Color.gray)
                .frame(width: 8, height: 8)
                .anchorPreference(key: VizAnchorKey.self, value: .bounds) {
                    [VizAnchor(from: true, target: id, bounds: $0)]
                }
                .frame(width: 22, height: 18)
        }
    }
    
    private func valueCell(_ v: VizValue) -> some View {
        value(v)
            .padding(.horizontal, 8)
            .frame(minWidth: 36, minHeight: 26)
            .background(Color(hex: 0x1E1E1E))
            .overlay(Rectangle().stroke(cellBorder, lineWidth: 1))
    }
    
    private func primColor(_ t: String) -> Color {
        switch t {
        case "str": return Color(hex: theme.string)
        case "int", "float", "complex": return Color(hex: theme.number)
        case "bool", "NoneType": return Color(hex: theme.constant)
        default: return Color(hex: theme.text)
        }
    }
    
    @ViewBuilder private func objectBox(_ o: VizObject, id: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(objectLabel(o))
                .font(.system(size: 11))
                .foregroundStyle(VS.descFg)
            objectBody(o)
        }
        .anchorPreference(key: VizAnchorKey.self, value: .bounds) {
            [VizAnchor(from: false, target: id, bounds: $0)]
        }
    }
    
    private func objectLabel(_ o: VizObject) -> String {
        switch o.type {
        case "instance": return "\(o.name) instance"
        case "func": return "function"
        case "class": return "\(o.name) class"
        case "other": return o.name
        default: return o.type
        }
    }
    
    private func emptyBox(_ t: String) -> some View {
        Text(t)
            .font(.system(size: 12))
            .foregroundStyle(VS.descFg)
            .padding(.horizontal, 10).frame(minHeight: 26)
            .background(cellBG)
            .overlay(Rectangle().stroke(cellBorder, lineWidth: 1))
    }
    
    @ViewBuilder private func objectBody(_ o: VizObject) -> some View {
        switch o.type {
        case "list", "tuple", "set":
            if o.items.isEmpty {
                emptyBox("empty \(o.type)")
            } else {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(o.items.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 0) {
                            if o.type != "set" {
                                Text("\(i)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(VS.descFg)
                                    .padding(.leading, 3)
                            }
                            valueCell(o.items[i])
                                .background(seqColor(o.type))
                        }
                    }
                    if o.more > 0 {
                        Text("+\(o.more)")
                            .font(.system(size: 11)).foregroundStyle(VS.descFg)
                            .padding(.leading, 6).padding(.bottom, 5)
                    }
                }
            }
        case "dict":
            if o.pairs.isEmpty {
                emptyBox("empty dict")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(o.pairs.indices, id: \.self) { i in
                        GridRow {
                            valueCell(o.pairs[i].0).background(cellBG)
                            valueCell(o.pairs[i].1)
                        }
                    }
                }
                if o.more > 0 { Text("+\(o.more) more").font(.system(size: 11)).foregroundStyle(VS.descFg) }
            }
        case "instance":
            if o.fields.isEmpty {
                emptyBox("no attributes")
            } else {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    ForEach(o.fields.indices, id: \.self) { i in
                        GridRow {
                            Text(o.fields[i].0)
                                .font(MonoFont.font(13))
                                .foregroundStyle(Color(hex: 0x9CDCFE))
                                .padding(.horizontal, 8)
                                .frame(minHeight: 26)
                                .background(cellBG)
                                .overlay(Rectangle().stroke(cellBorder, lineWidth: 1))
                            valueCell(o.fields[i].1)
                        }
                    }
                }
            }
        default:
            Text(o.type == "other" ? o.repr : o.name)
                .font(MonoFont.font(13))
                .foregroundStyle(Color(hex: o.type == "func" ? theme.function : theme.text))
                .lineLimit(2)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(cellBG)
                .overlay(Rectangle().stroke(cellBorder, lineWidth: 1))
        }
    }
    
    // Lists, tuples and sets each get their own tint (like the yellow / blue cells of Python Tutor)
    private func seqColor(_ t: String) -> Color {
        switch t {
        case "tuple": return Color(hex: 0xB180D7).opacity(0.10)
        case "set": return Color(hex: 0xEE9D28).opacity(0.10)
        default: return Color(hex: 0x4DAAFC).opacity(0.08)
        }
    }
    
    // MARK: Arrows (from the dot to the left edge of the object)
    
    private struct Arrow {
        let p0: CGPoint
        let c1: CGPoint
        let c2: CGPoint
        let p1: CGPoint
    }
    
    private func arrows(_ list: [VizAnchor], _ proxy: GeometryProxy) -> some View {
        var targets: [Int: CGRect] = [:]
        for a in list where !a.from { targets[a.target] = proxy[a.bounds] }
        var shapes: [Arrow] = []
        for a in list where a.from {
            guard let t = targets[a.target] else { continue }
            let r = proxy[a.bounds]
            let p0 = CGPoint(x: r.midX, y: r.midY)
            let fromLeft = t.minX >= p0.x - 4
            let p1 = CGPoint(x: fromLeft ? t.minX - 2 : t.maxX + 2, y: t.minY + 24)
            let dx = max(36, abs(p1.x - p0.x) * 0.45)
            let c1 = CGPoint(x: p0.x + dx, y: p0.y)
            let c2 = CGPoint(x: fromLeft ? p1.x - dx : p1.x + dx, y: p1.y)
            shapes.append(Arrow(p0: p0, c1: c1, c2: c2, p1: p1))
        }
        let color = VS.link
        return Canvas { ctx, _ in
            for s in shapes {
                var path = Path()
                path.move(to: s.p0)
                path.addCurve(to: s.p1, control1: s.c1, control2: s.c2)
                ctx.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 1.5)
                let angle = atan2(s.p1.y - s.c2.y, s.p1.x - s.c2.x)
                let len: CGFloat = 9
                var head = Path()
                head.move(to: s.p1)
                head.addLine(to: CGPoint(x: s.p1.x - len * cos(angle - 0.45), y: s.p1.y - len * sin(angle - 0.45)))
                head.addLine(to: CGPoint(x: s.p1.x - len * cos(angle + 0.45), y: s.p1.y - len * sin(angle + 0.45)))
                head.closeSubpath()
                ctx.fill(head, with: .color(color))
            }
        }
    }
}
