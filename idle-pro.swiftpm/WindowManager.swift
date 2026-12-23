import SwiftUI
import UIKit

// MARK: - iPadOS windows
// Each window of Idle is a whole workbench with its own folder, editors and Python.
// iPadOS opens more than one window only if the app declares it in its Info.plist
// (UIApplicationSupportsMultipleScenes): Swift Playgrounds can't add that key, the IPA built
// with GitHub Actions can.

// The UIWindow that shows this workbench: commands from the menu bar reach every window,
// and only the key one (the window you are typing in) acts on them
final class WindowRef {
    weak var window: UIWindow?

    var isKey: Bool {
        guard let w = window else { return true }
        if UIApplication.shared.connectedScenes.count <= 1 { return true }
        return w.isKeyWindow
    }

    var scene: UIWindowScene? { window?.windowScene }
}

// An invisible view that finds its window and gives the window a title
// (the folder name: it appears in the iPadOS window switcher and in Switch Window…)
struct WindowProbe: UIViewRepresentable {
    let ref: WindowRef
    let title: String

    func makeUIView(context: Context) -> ProbeView {
        let v = ProbeView()
        v.isUserInteractionEnabled = false
        v.ref = ref
        v.title = title
        return v
    }

    func updateUIView(_ v: ProbeView, context: Context) {
        v.ref = ref
        v.title = title
        v.apply()
    }

    final class ProbeView: UIView {
        weak var ref: WindowRef?
        var title = ""

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            ref?.window = window
            if let scene = window?.windowScene, scene.title != title { scene.title = title }
            installGlobalKeys()
        }
        
        // The debug keys (F5, ⇧F5, F10, F11, ⇧F11, ⌃F5) work in the whole window, like VS Code:
        // they're added to the root view controller, which is in the chain of every view of the window
        // (before, they were only in the editor, and did nothing with the terminal or a side view focused)
        private var installed: [UIKeyCommand] = []
        private var installedKey = ""
        private weak var installedOn: UIViewController?
        
        private func installGlobalKeys() {
            guard let vc = window?.rootViewController else { return }
            let list = GlobalKeys.commands()
            let key = list.map { "\($0.input ?? "")\($0.modifierFlags.rawValue)\($0.propertyList as? String ?? "")" }.joined(separator: ",")
            if vc === installedOn && key == installedKey { return }
            installedOn?.keyCommands?.forEach { c in if installed.contains(c) { installedOn?.removeKeyCommand(c) } }
            list.forEach { vc.addKeyCommand($0) }
            installed = list
            installedKey = key
            installedOn = vc
        }
    }
}

enum GlobalKeys {
    static let ids: [String: AppCommand] = [
        "workbench.action.debug.start": .debug,
        "workbench.action.debug.run": .run,
        "workbench.action.debug.stop": .stop,
        "workbench.action.debug.stepOver": .stepOver,
        "workbench.action.debug.stepInto": .stepInto,
        "workbench.action.debug.stepOut": .stepOut,
    ]
    
    // the keys of Customize Layout: also here, because a text or a web page with the keyboard can take them
    // before the menu bar does
    static let layout: [(id: String, title: String, input: String, flags: UIKeyModifierFlags, send: () -> Void)] = [
        ("layout.sideBar", "Toggle Primary Side Bar", "b", .command, { AppCommand.toggleExplorer.send() }),
        ("layout.panel", "Toggle Panel", "j", .command, { AppCommand.toggleTerminal.send() }),
        ("layout.secondarySideBar", "Toggle Secondary Side Bar", "b", [.command, .alternate], { AppCommand.togglePDF.send() }),
        ("layout.chord", "⌘K…", "k", .command, { ExtraCommand.layoutChord.send() }),
    ]
    // the menu bar and the window must not answer the same key twice (it would open and close)
    private static var last: (id: String, at: Date)?
    static func once(_ id: String) -> Bool {
        if let l = last, l.id == id, Date().timeIntervalSince(l.at) < 0.12 { return false }
        last = (id, Date())
        return true
    }
    
    private static func layoutCommands() -> [UIKeyCommand] {
        layout.map { k in
            let c = UIKeyCommand(title: k.title, action: #selector(UIViewController.idleGlobalKey(_:)),
                                 input: k.input, modifierFlags: k.flags, propertyList: k.id)
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
    }
    
    static func commands() -> [UIKeyCommand] {
        layoutCommands() + EditorCommand.all.compactMap { c in
            guard ids[c.id] != nil, let k = Keybindings.shared.key(for: c) else { return nil }
            let cmd = UIKeyCommand(title: c.title, action: #selector(UIViewController.idleGlobalKey(_:)),
                                   input: k.input, modifierFlags: k.flags, propertyList: c.id)
            cmd.wantsPriorityOverSystemBehavior = true
            return cmd
        }
    }
}

extension UIViewController {
    @objc func idleGlobalKey(_ sender: UIKeyCommand) {
        guard let id = sender.propertyList as? String else { return }
        if let k = GlobalKeys.layout.first(where: { $0.id == id }) { k.send(); return }
        guard let c = GlobalKeys.ids[id] else { return }
        c.send()
    }
}

enum WindowManager {
    struct Info: Identifiable {
        let id: String
        let title: String
        let session: UISceneSession
        let isCurrent: Bool
    }

    static var supportsMultipleWindows: Bool { UIApplication.shared.supportsMultipleScenes }

    static let notSupportedMessage = "This copy of Idle can't open more windows: Swift Playgrounds doesn't let an app declare it. In the IPA built with GitHub Actions it works (UIApplicationSupportsMultipleScenes in the Info.plist)."

    // The windows of Idle on this iPad, the current one first
    static func windows(current: UIWindowScene?) -> [Info] {
        UIApplication.shared.openSessions.map { s in
            let scene = s.scene as? UIWindowScene
            let t = scene?.title ?? ""
            return Info(id: s.persistentIdentifier,
                        title: t.isEmpty ? "Idle" : "\(t) — Idle",
                        session: s,
                        isCurrent: scene != nil && scene === current)
        }
        .sorted { a, b in a.isCurrent && !b.isCurrent }
    }

    static func newWindow(onError: @escaping (String) -> Void) {
        guard supportsMultipleWindows else {
            onError(notSupportedMessage)
            return
        }
        UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil) { e in
            DispatchQueue.main.async { onError("Couldn't open a new window: \(e.localizedDescription)") }
        }
    }

    static func activate(_ s: UISceneSession) {
        UIApplication.shared.requestSceneSessionActivation(s, userActivity: nil, options: nil, errorHandler: nil)
    }

    static func close(_ scene: UIWindowScene?, onError: @escaping (String) -> Void) {
        guard supportsMultipleWindows else {
            onError(notSupportedMessage)
            return
        }
        guard let s = scene?.session else { return }
        UIApplication.shared.requestSceneSessionDestruction(s, options: nil) { e in
            DispatchQueue.main.async { onError("Couldn't close the window: \(e.localizedDescription)") }
        }
    }
}

extension ContentView {
    func newWindow() {
        let w = ws
        WindowManager.newWindow { m in w.notice = m }
    }

    func closeWindow() {
        let w = ws
        w.flush(sync: true)
        WindowManager.close(windowRef.scene) { m in w.notice = m }
    }
}
