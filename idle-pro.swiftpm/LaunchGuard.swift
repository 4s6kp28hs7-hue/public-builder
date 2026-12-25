import UIKit
import Foundation

// MARK: - Safe start: if Idle Pro gets stuck while opening, the next launch knows it.
// Every step of the launch writes where it is; when the app has really opened, the mark is cleared.
// If the mark is still there at the next launch, the previous one never finished: this launch starts
// without extensions, pets, Focus and the Claude connector, and says where the last one stopped.

enum LaunchGuard {
    // Nothing here touches UserDefaults: writing there while SwiftUI draws makes the window draw
    // again (@AppStorage), so the marks themselves caused endless redraws. Everything goes to two
    // small files in Caches, written away from the main thread.
    private static let lock = NSLock()
    private static let queue = DispatchQueue(label: "idle.launch", qos: .utility)
    private static var trail: [String] = []
    private static var counts: [String: Int] = [:]
    private static var marks = 0
    private static var done = false
    private static let started = CFAbsoluteTimeGetCurrent()
    private static var previous = CFAbsoluteTimeGetCurrent()

    // the steps of this launch, with the time of each (Developer: Show Performance Log)
    static var steps: [String] { lock.lock(); defer { lock.unlock() }; return trail }

    private static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }
    private static var trailURL: URL { caches.appendingPathComponent("launch-trail.txt") }
    private static var pendingURL: URL { caches.appendingPathComponent("launch-pending") }

    // true = the last launch didn't finish: the extras stay off this time
    // (a mark left by another build says nothing about this one)
    static let safe: Bool = (try? String(contentsOf: pendingURL, encoding: .utf8)) == AppInfo.build

    // the steps of the last launch, the newest last
    static let lastTrail: [String] = {
        guard let t = try? String(contentsOf: trailURL, encoding: .utf8) else { return ["?"] }
        return t.split(separator: "\n").map(String.init)
    }()

    static var lastStage: String { lastTrail.last ?? "?" }

    static func begin() {
        _ = safe
        _ = lastTrail
        // iOS can prepare the app before it is opened, and close it again: that isn't a launch
        if ProcessInfo.processInfo.environment["ActivePrewarm"] != "1" { arm() }
        watchLeaving()
        noticeBackgroundStart()
        try? "".write(to: trailURL, atomically: false, encoding: .utf8)
        let before = Perf.processStart.map { Date().timeIntervalSince($0) } ?? 0
        mark(String(format: "starting (%.2f s after the tap on the icon)", before))
        installCrashCatcher()
        startHangWatch()
        if LaunchOptions.current.watchdogs { startLoopWatch() }
    }

    // Shortcuts can start the app without showing it (Ask Local AI, the list of files), and iOS closes it again: that isn't
    // a launch either. The main thread answers here, so it isn't a frozen one; becoming active puts the mark back
    private static func noticeBackgroundStart() {
        for t in [0.3, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard UIApplication.shared.applicationState == .background else { return }
                lock.lock()
                away = true
                let clear = !done && !looping
                lock.unlock()
                if clear { try? FileManager.default.removeItem(at: pendingURL) }
            }
        }
    }

    // The mark "this launch isn't over"
    private static func arm() {
        try? AppInfo.build.write(to: pendingURL, atomically: false, encoding: .utf8)
    }

    // Closing Idle Pro in its first seconds isn't a failed launch: when the user leaves, the main
    // thread is answering (a frozen app never gets here), so the mark is taken away; coming back
    // before the launch is over puts it back. A crash puts it back too (see crash), and a window that
    // is redrawn without end keeps it.
    private static var away = false
    private static var looping = false

    private static func watchLeaving() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { _ in
            lock.lock()
            away = true
            let clear = !done && !looping
            lock.unlock()
            if clear { try? FileManager.default.removeItem(at: pendingURL) }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            lock.lock()
            away = false
            lastPong = CFAbsoluteTimeGetCurrent()
            let again = !done
            lock.unlock()
            if again { arm() }
        }
    }

    // A frozen launch: if the main thread doesn't answer for 4 seconds, it is interrupted for a
    // moment to write down where it was (the functions), shown at the next launch as THE PROBLEM
    private static var mainThread: pthread_t?
    private static var lastPong = CFAbsoluteTimeGetCurrent()

    private static let stack = (at: UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 64),
                                count: UnsafeMutablePointer<Int32>.allocate(capacity: 1))

    private static func startHangWatch() {
        mainThread = pthread_self()
        // The main thread is stopped anywhere, also inside the system with a lock taken: here only the addresses are written
        // down, in memory made before. Asking for their names here closed the app (24 Dec): the other thread does it
        _ = stack
        signal(SIGUSR2) { _ in
            let b = LaunchGuard.stack
            b.count.pointee = backtrace(b.at, 60)
        }
        let t = Thread {
            var reported = false
            for _ in 0..<160 {
                usleep(500_000)
                lock.lock()
                let isDone = done
                // in the background iOS stops the whole app: that time isn't a freeze
                if away { lastPong = CFAbsoluteTimeGetCurrent() }
                let pong = lastPong
                lock.unlock()
                if isDone { return }
                DispatchQueue.main.async {
                    lock.lock()
                    lastPong = CFAbsoluteTimeGetCurrent()
                    lock.unlock()
                }
                if !reported, CFAbsoluteTimeGetCurrent() - pong > 4, let m = mainThread {
                    reported = true
                    stack.count.pointee = 0
                    pthread_kill(m, SIGUSR2)
                    usleep(200_000)
                    let n = stack.count.pointee
                    if n > 0, let names = backtrace_symbols(stack.at, n) {
                        let s = (0..<Int(n)).compactMap { names[$0].map { String(cString: $0) } }.joined(separator: "\n")
                        free(names)
                        LaunchGuard.crash("HANG: Idle Pro froze; the main thread was here:\n" + s)
                    }
                }
            }
        }
        t.name = "idle.hangwatch"
        t.qualityOfService = .userInitiated
        t.start()
    }

    // A step: kept in memory (and counted); the file is written in the background
    static func mark(_ stage: String) {
        lock.lock()
        if done { lock.unlock(); return }
        marks += 1
        counts[stage, default: 0] += 1
        let first = counts[stage] == 1
        if first {
            let now = CFAbsoluteTimeGetCurrent()
            trail.append(String(format: "%.2f s (+%.2f)  ", now - started, now - previous) + stage)
            previous = now
            if trail.count > 60 { trail.removeFirst(trail.count - 60) }
        }
        let text = first ? trail.joined(separator: "\n") : nil
        lock.unlock()
        // during the launch at once (a crash right after would lose a write in the background)
        if let t = text { try? t.write(to: trailURL, atomically: false, encoding: .utf8) }
    }

    private static func save(_ text: String) {
        let u = trailURL
        queue.async { try? text.write(to: u, atomically: false, encoding: .utf8) }
    }

    // A thread that watches the first 15 seconds: hundreds of redraws mean an endless loop, and the
    // parts drawn the most (and the stores that changed the most) are written down
    private static func startLoopWatch() {
        let t = Thread {
            var reported = false
            for _ in 0..<30 {
                usleep(500_000)
                lock.lock()
                let total = marks
                let isDone = done
                let top = counts.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) \($0.value)×" }.joined(separator: ", ")
                let stores = changes.sorted { $0.value > $1.value }.prefix(4).filter { $0.value > 0 }
                    .map { "\($0.key) \($0.value)×" }.joined(separator: ", ")
                lock.unlock()
                if isDone { return }
                if total > 400 && !reported {
                    reported = true
                    lock.lock()
                    looping = true
                    trail.append("ENDLESS REDRAWS (\(total) steps) — drawn the most: \(top)")
                    if !stores.isEmpty { trail.append("stores that changed the most: \(stores)") }
                    let text = trail.joined(separator: "\n")
                    lock.unlock()
                    try? text.write(to: trailURL, atomically: false, encoding: .utf8)
                }
            }
        }
        t.name = "idle.launchwatch"
        t.qualityOfService = .utility
        t.start()
    }

    // how many times each shared store announced a change during the launch
    private static var changes: [String: Int] = [:]
    static func countChange(_ name: String) {
        lock.lock()
        if !done { changes[name, default: 0] += 1 }
        lock.unlock()
    }

    // the app is up and answering: next launch is a normal one
    static func finish() {
        mark("opened")
        lock.lock()
        done = true
        let text = trail.joined(separator: "\n")
        lock.unlock()
        save(text)
        try? FileManager.default.removeItem(at: pendingURL)
    }

    // A crash: why, and the functions it was in (written at once, read by the next launch)
    static func crash(_ text: String) {
        if !done { arm() }
        let all = (trail + ["CRASH: " + text]).joined(separator: "\n")
        try? all.write(to: trailURL, atomically: false, encoding: .utf8)
    }

    // the text of the crash of the last launch, if there was one
    static var lastCrash: String? {
        guard let i = lastTrail.firstIndex(where: { $0.hasPrefix("CRASH: ") || $0.hasPrefix("ENDLESS") }) else { return nil }
        return lastTrail[i...].joined(separator: "\n")
    }

    // Catches Objective-C exceptions and the signals of a crash (Swift errors like an index out of range)
    static func installCrashCatcher() {
        NSSetUncaughtExceptionHandler { e in
            LaunchGuard.crash("exception \(e.name.rawValue): \(e.reason ?? "")\n" + e.callStackSymbols.prefix(40).joined(separator: "\n"))
        }
        // a stack of its own for the handler: when the stack overflows (a function calling itself
        // forever) the handler can still run and write where it happened
        let size = 512 * 1024
        var alt = stack_t()
        alt.ss_sp = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        alt.ss_size = size
        alt.ss_flags = 0
        sigaltstack(&alt, nil)
        for sig in [SIGTRAP, SIGILL, SIGABRT, SIGSEGV, SIGBUS, SIGFPE] {
            var sa = sigaction()
            sa.__sigaction_u.__sa_handler = { s in
                LaunchGuard.crash("signal \(s)")            // in case the names can't be asked for here
                LaunchGuard.crash("signal \(s)\n" + Thread.callStackSymbols.prefix(60).joined(separator: "\n"))
                signal(s, SIG_DFL)
                raise(s)
            }
            sa.sa_flags = SA_ONSTACK
            sigaction(sig, &sa, nil)
        }
    }
}

// MARK: - Endless redraws: if the window is redrawn hundreds of times in its first seconds, something
// keeps changing (an object that publishes all the time). The launch then counts as failed — the next
// one starts safe — and the objects that changed the most are written as the place where it stopped.

import Combine

enum RenderWatch {
    private static var subs: [AnyCancellable] = []

    static func tick() { LaunchGuard.mark("drawing: whole window") }

    // every change announced by a store during the launch is counted (shown if the window loops)
    static func watch(_ name: String, _ object: some ObservableObject) {
        subs.append(object.objectWillChange.sink { _ in LaunchGuard.countChange(name) })
    }

    // a few seconds after the first screen, still answering: a good launch
    static func check(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            subs = []
            LaunchGuard.finish()
        }
    }
}

// MARK: - Launch options: one switch for each part added recently, to find (without new builds) the one
// that blocks the app while it opens. Kept in a file (not UserDefaults), read once at launch: a change
// applies at the next launch.

struct LaunchOptions: Codable, Equatable {
    var extensions = true
    var pets = true
    var focus = true
    var claudeButton = true
    var connector = true
    var browser = true
    var newTabButton = true
    var settingsFiles = true
    var watchdogs = true
    var showAtLaunch = false

    private static var url: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("launch-options.json")
    }

    // the options of this launch
    static let current: LaunchOptions = {
        guard let d = try? Data(contentsOf: url), let o = try? JSONDecoder().decode(LaunchOptions.self, from: d) else {
            return LaunchOptions()
        }
        return o
    }()

    func save() {
        if let d = try? JSONEncoder().encode(self) { try? d.write(to: LaunchOptions.url) }
    }

    // the options saved now (they can differ from `current`, read at launch)
    static var saved: LaunchOptions {
        guard let d = try? Data(contentsOf: url), let o = try? JSONDecoder().decode(LaunchOptions.self, from: d) else {
            return LaunchOptions()
        }
        return o
    }

    // changes one saved option (it applies at the next launch)
    static func change(_ f: (inout LaunchOptions) -> Void) {
        var o = saved
        f(&o)
        o.save()
    }

    // the parts, with their names on the screen
    static let parts: [(WritableKeyPath<LaunchOptions, Bool>, String, String)] = [
        (\.extensions, "Extensions", "they start when the window opens"),
        (\.pets, "Pets", "the pet over the status bar"),
        (\.focus, "Focus", "the moon in the title bar and its store"),
        (\.claudeButton, "Claude button", "the orange icon in the title bar"),
        (\.connector, "Claude app connector", "its store and the item of the status bar"),
        (\.browser, "Integrated browser", "the globe next to the search box"),
        (\.newTabButton, "+ of the tabs", "the new-file menu after the tabs"),
        (\.settingsFiles, "Settings files", "settings.json in the Files folder, read and written"),
        (\.watchdogs, "Launch checks", "the performance watchdog and the counters"),
    ]
}

// MARK: - The screen of a safe start: shown before the workbench, so it appears even if the
// workbench can't be drawn. It says where the last launch stopped and lets you open without extras.

import SwiftUI

struct RootView: View {
    @State private var open = !(LaunchGuard.safe || LaunchOptions.current.showAtLaunch)
    // The workbench is built only after a light first screen is up: iOS sees the app open at once,
    // and the heavy first drawing of the workbench happens after the launch (like opening it from the
    // gray screen, which always worked)
    @State private var ready = false

    var body: some View {
        if !open {
            SafeStartView { open = true }
        } else if ready {
            ContentView()
        } else {
            LoadingView()
                .onAppear {
                    LaunchGuard.mark("loading screen")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ready = true }
                }
        }
    }
}

// The screen while Idle Pro opens: the icon on the color of the editor
struct LoadingView: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Color(red: 0.12, green: 0.12, blue: 0.12).ignoresSafeArea()
            VStack(spacing: 18) {
                Image("AboutIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .opacity(pulse ? 1 : 0.55)
                    .scaleEffect(pulse ? 1 : 0.96)
                Text("Idle Pro")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                ProgressView()
                    .tint(Color.white.opacity(0.6))
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

struct SafeStartView: View {
    let onOpen: () -> Void
    @State private var options = LaunchOptions.current
    @State private var copied = false

    private var changed: Bool { options != LaunchOptions.current }

    var body: some View {
        ZStack {
            Color(red: 0.12, green: 0.12, blue: 0.12).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(LaunchGuard.safe ? "Idle Pro didn't open properly last time" : "Launch options")
                        .font(.system(size: 24, weight: .semibold)).foregroundStyle(Color.white)
                    steps
                    Text("PARTS TO START")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.gray)
                        .padding(.top, 6)
                    Text("Turn off some parts, then Save and Restart and open the app again. When it opens, the culprit is among the parts that are off.")
                        .font(.system(size: 13)).foregroundStyle(Color.gray)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(0..<LaunchOptions.parts.count, id: \.self) { k in
                        let p = LaunchOptions.parts[k]
                        Toggle(isOn: Binding(get: { options[keyPath: p.0] }, set: { options[keyPath: p.0] = $0 })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.1).font(.system(size: 14)).foregroundStyle(Color.white)
                                Text(p.2).font(.system(size: 11)).foregroundStyle(Color.gray)
                            }
                        }
                        .tint(Color.orange)
                    }
                    HStack(spacing: 10) {
                        Button("All On") { setAll(true) }
                        Button("All Off") { setAll(false) }
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.orange)
                    Toggle(isOn: $options.showAtLaunch) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Show this screen at every launch").font(.system(size: 14)).foregroundStyle(Color.white)
                            Text("Keep it on while you try the parts one by one").font(.system(size: 11)).foregroundStyle(Color.gray)
                        }
                    }
                    .tint(Color.orange)
                    .padding(.top, 6)
                    Button {
                        if changed {
                            options.save()
                            exit(0)                  // the options apply at the next launch
                        } else {
                            onOpen()
                        }
                    } label: {
                        Text(changed ? "Save and Restart" : "Open Idle Pro")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity).frame(height: 40)
                            .background(Color(red: 0, green: 0.47, blue: 0.83), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    if changed {
                        Text("The app closes: open it again from the Home Screen.")
                            .font(.system(size: 12)).foregroundStyle(Color.gray)
                    }
                }
                .padding(28)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func setAll(_ on: Bool) {
        for p in LaunchOptions.parts { options[keyPath: p.0] = on }
    }

    @ViewBuilder private var steps: some View {
        let all = LaunchGuard.lastTrail.filter { !$0.hasPrefix("CRASH: ") && !$0.hasPrefix("ENDLESS") && !$0.hasPrefix("stores that") }
        VStack(alignment: .leading, spacing: 6) {
            Text(LaunchGuard.safe ? "THE LAST STEPS (THE LAST ONE IS WHERE IT STOPPED)" : "THE LAST STEPS OF THE LAST LAUNCH")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.gray)
            Text(all.suffix(8).joined(separator: "\n"))
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(Color.orange)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let c = LaunchGuard.lastCrash {
                HStack {
                    Text("THE PROBLEM").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.gray)
                    Spacer()
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = (all.suffix(8) + [c]).joined(separator: "\n")
                        copied = true
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.orange)
                }
                ScrollView {
                    Text(c)
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(Color.white.opacity(0.85))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .padding(8)
                .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}
