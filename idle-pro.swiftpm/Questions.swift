import SwiftUI
import UIKit

// MARK: - The questions of the app (25 Dec, asked by Tommaso): one card for all, instead of the alerts of iPadOS
// Used before something is deleted, for what an AI may do, and for the alert / confirm / prompt of the web pages.
// The card is presented over everything (also over a sheet), like an alert: nothing under it can be used.
//   Esc = Cancel. Return = the main button, but never when the question is only for the user.
//   Computer use: question.confirm (asks the user first when it is sensitive), question.cancel, question.field.
//   With userOnly an AI sees that a question is open, but can't answer it.

struct AppQuestion {
    let title: String
    var message: String = ""
    var button: String = "OK"
    var cancel: String? = "Cancel"               // nil: only one button
    var destructive = false
    var sensitive = false                        // an AI asks the user before tapping the main button
    var userOnly = false                         // permissions, the connector: an AI never answers
    var agent: AIAgent? = nil                    // the AI that asks: its logo
    var field: String? = nil                     // the text of a field to fill in
    var fieldLabel = ""                          // written over the field
    var placeholder = ""
    var caretAtStart = false                     // the field starts with an extension: the name is written before it
    var icon: CI? = nil
    var places: [String] = []                    // folders to choose from ("" = the top level, shown as rootName)
    var place = ""
    var rootName = ""
    var problem: ((String, String) -> String?)? = nil   // (text, place) → why it can't be confirmed; the card stays
    var onPlace: ((String, String) -> Void)? = nil      // with the text and the place, instead of action
    var checks: [QuestionCheck] = []             // things to choose (question.check:<id>), all on at the start
    var onChecks: ((Set<String>) -> Void)? = nil // with the ones left on, instead of action
    var second: String? = nil                    // one more button before the main one (question.second), with onSecond instead of action
    var onSecond: () -> Void = {}
    var onCancel: () -> Void = {}
    let action: (String) -> Void

    // Before something is deleted
    @MainActor static func delete(_ title: String, _ message: String = "", button: String = "Delete", userOnly: Bool = false,
                                  _ action: @escaping () -> Void) {
        AppQuestion(title: title, message: message, button: button, destructive: true, sensitive: true, userOnly: userOnly,
                    action: { _ in action() }).ask()
    }

    // The card, in the window in use. nil: there is nowhere to show it, and onCancel ran
    @MainActor @discardableResult func ask() -> QuestionController? {
        guard let w = AgentUI.targetWindow(), w.rootViewController != nil else { onCancel(); return nil }
        let c = QuestionController(self)
        c.show(in: w)
        return c
    }
}

struct QuestionCheck: Identifiable {
    let id: String
    let title: String
    var detail = ""
}

final class QuestionModel: ObservableObject {
    let question: AppQuestion
    @Published var text: String { didSet { if text != oldValue && problem != nil { problem = nil } } }
    @Published var checked: Set<String>
    @Published var place: String
    @Published var problem: String?
    var answer: (Bool) -> Void = { _ in }
    var answerSecond: () -> Void = {}

    init(_ q: AppQuestion) {
        question = q
        text = q.field ?? ""
        place = q.place
        checked = Set(q.checks.map(\.id))
    }
}

final class QuestionController: UIViewController {
    let model: QuestionModel
    private var answered = false
    private weak var before: UIView?             // what had the keyboard

    init(_ q: AppQuestion) {
        model = QuestionModel(q)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        model.answer = { [weak self] ok in self?.finish(ok) }
        model.answerSecond = { [weak self] in self?.finish(true, second: true) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        overrideUserInterfaceStyle = .dark
        let host = UIHostingController(rootView: QuestionCard(model: model))
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    // Another card or a sheet that is opening or closing: iPadOS would ignore this one, so it waits
    func show(in w: UIWindow, tries: Int = 0) {
        guard !answered else { return }
        var top = w.rootViewController
        while let p = top?.presentedViewController { top = p }
        guard let t = top, tries < 40 else { finish(false); return }
        if t.isBeingDismissed || t.isBeingPresented {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak w] in
                guard let w = w else { self.finish(false); return }
                self.show(in: w, tries: tries + 1)
            }
            return
        }
        before = AgentUI.firstResponder(in: w)
        t.present(self, animated: true)
    }

    // the keyboard leaves the code under the card, so Return and Esc come here
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if model.question.field == nil { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        var keys = [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeKey))]
        if !model.question.userOnly {
            keys.append(UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(returnKey)))
        }
        keys.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return keys
    }

    @objc private func escapeKey() { finish(false) }
    @objc private func returnKey() { finish(true) }

    // closed from outside (the sheet under it went away): it counts as Cancel, or the web page would wait for ever
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !answered && presentingViewController == nil { finish(false) }
    }

    func finish(_ ok: Bool, second: Bool = false) {
        guard !answered else { return }
        if ok && !model.question.checks.isEmpty && model.checked.isEmpty { return }      // nothing chosen
        if ok, let why = model.question.problem?(model.text, model.place) { model.problem = why; return }
        answered = true
        let q = model.question
        let place = model.place
        let text = model.text
        let checked = model.checked
        var done = false
        let end = { [weak self] in
            guard !done else { return }
            done = true
            if let b = self?.before, b.window != nil { b.becomeFirstResponder() }
            if !ok {
                q.onCancel()
            } else if second {
                q.onSecond()
            } else if let f = q.onChecks {
                f(checked)
            } else if let f = q.onPlace {
                f(text, place)
            } else {
                q.action(text)
            }
        }
        guard let from = presentingViewController else { end(); return }
        // in the background the animation wouldn't end
        let animated = UIApplication.shared.applicationState == .active
        from.dismiss(animated: animated) { end() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { end() }
    }
}

struct QuestionCard: View {
    @ObservedObject var model: QuestionModel
    @FocusState private var typing: Bool
    @State private var choosing = false          // the list of the folders is open

    private var q: AppQuestion { model.question }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // agent: skip only darkens what is under: a tap outside doesn't answer
                Color.black.opacity(0.45).ignoresSafeArea()
                card
                    .padding(.vertical, 20)
                    .frame(width: max(240, min(geo.size.width - 40, 420)))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .agentWindow("question", q.title, onClose: q.userOnly ? nil : { model.answer(false) })
        .preferredColorScheme(.dark)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                mark
                Text(q.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.tabActiveFg)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !q.message.isEmpty {
                ViewThatFits(in: .vertical) {
                    message
                    ScrollView { message }
                }
            }
            if q.field != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if !q.fieldLabel.isEmpty { caption(q.fieldLabel) }
                    field
                    if let p = model.problem {
                        Text(p).font(.system(size: 12)).foregroundStyle(VS.errorFg).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !q.places.isEmpty { places }
            if !q.checks.isEmpty { checks }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if let c = q.cancel {
                    SettingsButton(title: c, id: "question.cancel", secondary: true) { model.answer(false) }
                }
                if let s = q.second {
                    SettingsButton(title: s, id: "question.second", label: s + ": " + q.title, secondary: true, sensitive: q.sensitive) { model.answerSecond() }
                }
                SettingsButton(title: q.button, id: "question.confirm", label: q.button + ": " + q.title,
                               enabled: q.checks.isEmpty || !model.checked.isEmpty, destructive: q.destructive, sensitive: q.sensitive) { model.answer(true) }
            }
        }
        .padding(18)
        .background(VS.widget, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(VS.widgetBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 18, y: 6)
    }

    @ViewBuilder private var mark: some View {
        if let a = q.agent {
            AIAgentMark(agent: a, size: 18)
        } else if let i = q.icon {
            Codicon(i, size: 18, color: VS.fg)
        } else {
            Codicon(q.destructive ? .warning : .info, size: 18, color: Color(hex: q.destructive ? 0xCCA700 : 0x3794FF))
        }
    }

    private var message: some View {
        Text(q.message).font(.system(size: 13)).foregroundStyle(VS.fg)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(VS.descFg)
    }

    private func placeName(_ p: String) -> String { p.isEmpty ? q.rootName : p }

    // the folder: a tap opens the list under it (the menus of the workbench can't be seen over a card)
    private var places: some View {
        VStack(alignment: .leading, spacing: 5) {
            caption("Folder")
            Button { choosing.toggle() } label: {
                HStack(spacing: 6) {
                    FolderIcon()
                    Text(placeName(model.place)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1).truncationMode(.head)
                    Spacer(minLength: 4)
                    Codicon(choosing ? .chevronDown : .chevronRight, size: 14, color: VS.fg)
                }
                .padding(.horizontal, 8).frame(height: 28)
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .agentControl("question.place", "Folder: " + placeName(model.place), value: choosing ? "expanded" : "collapsed") { choosing.toggle() }
            if choosing {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(q.places, id: \.self) { p in placeRow(p) }
                    }
                }
                .frame(height: min(CGFloat(q.places.count) * 26, 170))
                .background(VS.input)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
            }
        }
    }

    private func placeRow(_ p: String) -> some View {
        let level = p.isEmpty ? 0 : p.components(separatedBy: "/").count
        return Button { choose(p) } label: {
            HStack(spacing: 6) {
                FolderIcon()
                Text(p.isEmpty ? q.rootName : Workspace.displayName(p)).font(.system(size: 13)).foregroundStyle(VS.fg).lineLimit(1)
                Spacer(minLength: 0)
                if p == model.place { Codicon(.check, size: 14, color: VS.fg) }
            }
            .padding(.leading, 8 + CGFloat(level) * 14).padding(.trailing, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRow(selected: p == model.place)
        .agentControl("question.place:" + p, placeName(p), role: "option", selected: p == model.place) { choose(p) }
    }

    private func choose(_ p: String) {
        model.place = p
        model.problem = nil
        choosing = false
    }

    // before the extension, so the name is written at once
    private func focusField() {
        typing = true
        guard q.caretAtStart else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let w = AgentUI.targetWindow(), let f = AgentUI.firstResponder(in: w) as? UITextField, f.text == q.field else { return }
            f.selectedTextRange = f.textRange(from: f.beginningOfDocument, to: f.beginningOfDocument)
        }
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(q.checks) { c in
                let on = model.checked.contains(c.id)
                Button { toggle(c.id) } label: {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(on ? VS.accent : VS.input)
                            .frame(width: 18, height: 18)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? VS.accent : VS.inputBorder, lineWidth: 1))
                            .overlay { if on { Codicon(.check, size: 14, color: Color.white) } }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).font(.system(size: 13)).foregroundStyle(VS.fg)
                            if !c.detail.isEmpty {
                                Text(c.detail).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(3)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .agentControl("question.check:" + c.id, c.title, role: "checkbox", selected: on) { toggle(c.id) }
            }
        }
    }

    private func toggle(_ id: String) {
        if model.checked.contains(id) { model.checked.remove(id) } else { model.checked.insert(id) }
    }

    private var field: some View {
        TextField("", text: $model.text, prompt: Text(q.placeholder).foregroundStyle(VS.descFg))
            .font(.system(size: 13)).foregroundStyle(VS.fg)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($typing)
            .onSubmit { model.answer(true) }
            .padding(.horizontal, 8).frame(height: 28)
            .background(VS.input)
            .overlay(RoundedRectangle(cornerRadius: 2).stroke(typing ? VS.accent : VS.inputBorder, lineWidth: 1))
            .onChange(of: model.problem) { _, p in if p != nil { typing = true } }
            .agentField("question.field", model.problem.map { q.title + " — " + $0 } ?? q.title, text: $model.text, submit: { model.answer(true) }, focus: { typing = true })
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focusField() } }
    }
}
