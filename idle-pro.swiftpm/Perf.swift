import Foundation
import Darwin

// MARK: - Performance notes in OUTPUT
// Lines "[perf] …" tell how long the app took to open and when the interface stopped answering
// (and what was happening), so slow spots on the iPad can be found without a Mac.

enum Perf {
    private static let lock = NSLock()
    private static var currentPhase = "Launch"
    private static var phaseSince = CFAbsoluteTimeGetCurrent()
    private static var watching = false

    // What the app is doing (Run, Debug, coming back to the app…): written next to every block
    static var phase: String {
        get { lock.lock(); defer { lock.unlock() }; return currentPhase }
        set {
            lock.lock()
            currentPhase = newValue
            phaseSince = CFAbsoluteTimeGetCurrent()
            lock.unlock()
        }
    }

    private static func phaseInfo(at t: CFAbsoluteTime) -> String {
        lock.lock(); defer { lock.unlock() }
        let s = max(0, t - phaseSince)
        return s < 30 ? "\(currentPhase), \(String(format: "%.1f", s)) s after it started" : "nothing in particular"
    }

    static func note(_ text: String) {
        lock.lock()
        entries.append(String(format: "%7.1f s  ", CFAbsoluteTimeGetCurrent() - started) + text)
        if entries.count > 300 { entries.removeFirst(entries.count - 300) }
        lock.unlock()
        PythonRunner.current?.log("[perf] " + text, .info, output: true)
    }

    // every note since the launch (Developer: Show Performance Log)
    private static var entries: [String] = []
    private static let started = CFAbsoluteTimeGetCurrent()
    static var log: [String] { lock.lock(); defer { lock.unlock() }; return entries }

    // Times a piece of work; it's written when it takes longer than `over` milliseconds
    @discardableResult
    static func measure<T>(_ label: String, over: Double = 30, _ work: () throws -> T) rethrows -> T {
        let t0 = CFAbsoluteTimeGetCurrent()
        let r = try work()
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        if ms >= over { note("\(label): \(Int(ms)) ms") }
        return r
    }

    // When the process started (the tap on the icon)
    static let processStart: Date? = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let tv = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
    }()

    // Called when the first screen is up
    static func launched() {
        guard let s = processStart else { return }
        let ms = Int(Date().timeIntervalSince(s) * 1000)
        note("App opened in \(ms) ms (from the tap on the icon to the first screen)")
        phase = "Opening the app"
    }

    static func sinceLaunch() -> String {
        guard let s = processStart else { return "" }
        return String(format: "%.1f s after the tap on the icon", Date().timeIntervalSince(s))
    }

    // A thread that knocks on the main thread every 50 ms: if no answer comes for more than
    // 250 ms, the interface was frozen (touches wait in line) and it is written in OUTPUT
    static func startWatchdog() {
        guard !watching else { return }
        watching = true
        let t = Thread {
            let beat = Beat()
            var stallStart: CFAbsoluteTime?
            var stallPhase = ""
            while true {
                usleep(50_000)
                let now = CFAbsoluteTimeGetCurrent()
                if let sent = beat.sentAt() {
                    // still waiting for the main thread
                    if stallStart == nil && now - sent > 0.25 {
                        stallStart = sent
                        stallPhase = phaseInfo(at: sent)
                    }
                } else {
                    if let s = stallStart {
                        let ms = Int((beat.lastAnswer() - s) * 1000)
                        let p = stallPhase
                        DispatchQueue.main.async { note("Interface blocked for \(ms) ms (during: \(p))") }
                        stallStart = nil
                    }
                    beat.send()
                }
            }
        }
        t.name = "idle.watchdog"
        t.qualityOfService = .utility
        t.start()
    }

    private final class Beat {
        private let lock = NSLock()
        private var sent: CFAbsoluteTime?
        private var answered = CFAbsoluteTimeGetCurrent()

        func sentAt() -> CFAbsoluteTime? { lock.lock(); defer { lock.unlock() }; return sent }
        func lastAnswer() -> CFAbsoluteTime { lock.lock(); defer { lock.unlock() }; return answered }

        func send() {
            lock.lock()
            sent = CFAbsoluteTimeGetCurrent()
            lock.unlock()
            DispatchQueue.main.async { [self] in
                lock.lock()
                answered = CFAbsoluteTimeGetCurrent()
                sent = nil
                lock.unlock()
            }
        }
    }
}
