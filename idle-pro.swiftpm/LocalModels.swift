import SwiftUI
import UIKit
#if canImport(llama)
import llama
#endif

// MARK: - Local models from Hugging Face (24 Dec, phase 4: PROTOTYPE)
// Open models that run on the iPad with llama.cpp and Metal: a short list chosen by us, downloaded when the user asks.
// This page only measures: does the model open, how fast it writes, how much memory it takes next to Python and the rest.
// The chat, the tools, the suggestions while typing and the images come after the numbers are known.

struct LocalModel: Identifiable, Equatable {
    let id: String
    let name: String
    let about: String
    let repo: String
    let file: String
    let size: Int64                      // about, for the free space and the progress

    var url: URL { URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")! }
    var page: String { "huggingface.co/" + repo }

    static let all: [LocalModel] = [
        LocalModel(id: "qwen3.5-0.8b", name: "Qwen3.5 0.8B", about: "The lightest. Many languages, simple questions.",
                   repo: "unsloth/Qwen3.5-0.8B-GGUF", file: "Qwen3.5-0.8B-Q4_K_M.gguf", size: 533_000_000),
        LocalModel(id: "qwen3.5-2b", name: "Qwen3.5 2B", about: "Better answers, many languages.",
                   repo: "unsloth/Qwen3.5-2B-GGUF", file: "Qwen3.5-2B-Q4_K_M.gguf", size: 1_280_000_000),
        LocalModel(id: "minicpm5-2b", name: "MiniCPM5 2B", about: "The strongest in code. Made for English and Chinese.",
                   repo: "openbmb/MiniCPM5-2B-GGUF", file: "MiniCPM5-2B-Q4_K_M.gguf", size: 1_560_000_000),
    ]

    static let folder: URL = {
        var u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        // they can be downloaded again: not in the backup of the iPad
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return u
    }()

    var local: URL { LocalModel.folder.appendingPathComponent(file) }
    var resume: URL { LocalModel.folder.appendingPathComponent(file + ".resume") }
    var isHere: Bool { FileManager.default.fileExists(atPath: local.path) }
}

// MARK: The memory of the app

enum AppMemory {
    // what iPadOS counts for the limit of the app
    static var used: Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return r == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    // what is left before iPadOS closes the app
    static var left: Int64 { Int64(os_proc_available_memory()) }

    static func text(_ n: Int64) -> String {
        n >= 1_000_000_000 ? String(format: "%.2f GB", Double(n) / 1_000_000_000) : "\(n / 1_000_000) MB"
    }
}

// MARK: The engine: one model at a time, on its own queue

struct LlamaRun: Sendable {
    var promptTokens = 0
    var tokens = 0
    var promptTime = 0.0                 // reading the question
    var writeTime = 0.0                  // writing the answer
    var problem: String?
    var stopped = false
}

final class LlamaEngine: @unchecked Sendable {
    static let context: UInt32 = 2048

    private let queue = DispatchQueue(label: "idle.llama", qos: .userInitiated)
    private let lock = NSLock()
    private var stopFlag = false

    func stop() { lock.lock(); stopFlag = true; lock.unlock() }
    private func start() { lock.lock(); stopFlag = false; lock.unlock() }
    private var stopping: Bool { lock.lock(); defer { lock.unlock() }; return stopFlag }

    #if canImport(llama)
    static let included = true
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?

    // nil = opened
    func open(_ url: URL, done: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in
            LlamaLog.begin()
            free()
            var mp = llama_model_default_params()
            mp.n_gpu_layers = 99
            guard let m = llama_model_load_from_file(url.path, mp) else {
                done("The model couldn't be opened. " + LlamaLog.last)
                return
            }
            var cp = llama_context_default_params()
            cp.n_ctx = LlamaEngine.context
            cp.n_batch = 512
            cp.n_ubatch = 512
            let threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
            cp.n_threads = threads
            cp.n_threads_batch = threads
            guard let c = llama_init_from_model(m, cp) else {
                llama_model_free(m)
                done("There isn't enough memory for this model. " + LlamaLog.last)
                return
            }
            model = m
            ctx = c
            done(nil)
        }
    }

    func close(done: @escaping @Sendable () -> Void) {
        stop()
        queue.async { [self] in
            free()
            done()
        }
    }

    private func free() {
        if let c = ctx { llama_free(c) }
        if let m = model { llama_model_free(m) }
        ctx = nil
        model = nil
    }

    private func add(_ batch: OpaquePointer, _ id: llama_token, _ at: Int, _ last: Bool) {
        let i = llama_batch_ext_add_token(batch, 0, id)
        guard i >= 0 else { return }
        var pos = llama_pos(at)
        _ = llama_batch_ext_set_pos(batch, i, &pos)
        _ = llama_batch_ext_set_output_logits(batch, i, last)
    }

    func ask(_ prompt: String, most: Int, text: @escaping @Sendable (String) -> Void, done: @escaping @Sendable (LlamaRun) -> Void) {
        start()
        queue.async { [self] in
            var run = LlamaRun()
            guard let ctx = ctx, let model = model, let vocab = llama_model_get_vocab(model),
                  let batch = llama_batch_ext_init(ctx) else {
                run.problem = "No model is open."
                done(run)
                return
            }
            defer { llama_batch_ext_free(batch) }
            var ids = [llama_token](repeating: 0, count: prompt.utf8.count + 16)
            let n = Int(llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &ids, Int32(ids.count), true, true))
            guard n > 0, n + 16 < Int(LlamaEngine.context) else {
                run.problem = "The question is too long for this test."
                done(run)
                return
            }
            run.promptTokens = n
            llama_memory_clear(llama_get_memory(ctx), true)
            var t = CACurrentMediaTime()
            var at = 0
            while at < n {
                if stopping { run.stopped = true; done(run); return }
                let end = min(n, at + 512)
                llama_batch_ext_clear(batch)
                for i in at..<end { add(batch, ids[i], i, i == n - 1) }
                let r = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
                guard r == 0 else {
                    run.problem = "The model stopped while reading (\(r)). " + LlamaLog.last
                    done(run)
                    return
                }
                at = end
            }
            llama_synchronize(ctx)
            run.promptTime = CACurrentMediaTime() - t

            let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
            defer { llama_sampler_free(chain) }
            llama_sampler_chain_add(chain, llama_sampler_init_top_k(20))
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.8, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_temp(0.7))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 1..<UInt32.max)))

            t = CACurrentMediaTime()
            var bytes: [UInt8] = []              // a letter can be split between two tokens
            var piece = [CChar](repeating: 0, count: 256)
            let limit = min(most, Int(LlamaEngine.context) - n - 1)
            while run.tokens < limit {
                if stopping { run.stopped = true; break }
                let id = llama_sampler_sample(chain, ctx, -1)
                if llama_vocab_is_eog(vocab, id) { break }
                let k = Int(llama_token_to_piece(vocab, id, &piece, Int32(piece.count), 0, false))
                if k > 0 { bytes += piece[0..<k].map { UInt8(bitPattern: $0) } }
                if let s = String(bytes: bytes, encoding: .utf8) {
                    if !s.isEmpty { text(s) }
                    bytes = []
                } else if bytes.count > 8 {
                    text(String(decoding: bytes, as: UTF8.self))
                    bytes = []
                }
                run.tokens += 1
                llama_batch_ext_clear(batch)
                add(batch, id, n + run.tokens - 1, true)
                let r = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
                if r != 0 {
                    run.problem = "The model stopped while writing (\(r)). " + LlamaLog.last
                    break
                }
            }
            run.writeTime = CACurrentMediaTime() - t
            done(run)
        }
    }
    #else
    static let included = false
    func open(_ url: URL, done: @escaping @Sendable (String?) -> Void) { done("llama.cpp isn't in this build.") }
    func close(done: @escaping @Sendable () -> Void) { done() }
    func ask(_ prompt: String, most: Int, text: @escaping @Sendable (String) -> Void, done: @escaping @Sendable (LlamaRun) -> Void) {
        done(LlamaRun(problem: "llama.cpp isn't in this build."))
    }
    #endif
}

#if canImport(llama)
// The last warnings of llama.cpp: they say why a model didn't open
enum LlamaLog {
    private static let lock = NSLock()
    private static var lines: [String] = []
    private static let start: Void = {
        llama_backend_init()
        llama_log_set({ level, text, _ in
            guard level.rawValue >= GGML_LOG_LEVEL_WARN.rawValue, let t = text else { return }
            LlamaLog.add(String(cString: t))
        }, nil)
    }()

    static func begin() {
        _ = start
        lock.lock(); lines = []; lock.unlock()
    }

    static func add(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 2 else { return }
        lock.lock()
        lines.append(t)
        if lines.count > 20 { lines.removeFirst() }
        lock.unlock()
    }

    static var last: String {
        lock.lock(); defer { lock.unlock() }
        return String(lines.suffix(3).joined(separator: " · ").prefix(400))
    }
}
#endif

// MARK: The download: it goes on from where it was if it stops

final class ModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let model: LocalModel
    private let progress: @Sendable (Int64) -> Void
    private let done: @Sendable (String?) -> Void
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var moved = false
    private var problem: String?

    init(_ m: LocalModel, progress: @escaping @Sendable (Int64) -> Void, done: @escaping @Sendable (String?) -> Void) {
        model = m
        self.progress = progress
        self.done = done
    }

    func start() {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 6 * 3600
        let s = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        session = s
        let t: URLSessionDownloadTask
        if let d = try? Data(contentsOf: model.resume) {
            try? FileManager.default.removeItem(at: model.resume)
            t = s.downloadTask(withResumeData: d)
        } else {
            t = s.downloadTask(with: model.url)
        }
        task = t
        t.resume()
    }

    // what was downloaded is kept for the next time
    func pause() {
        let to = model.resume
        task?.cancel { d in if let d = d { try? d.write(to: to) } }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite _: Int64) { progress(written) }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 206 else { problem = "Hugging Face answered \(code)."; return }
        // every GGUF file starts with its name: an error page doesn't
        let h = try? FileHandle(forReadingFrom: location)
        let magic = try? h?.read(upToCount: 4)
        try? h?.close()
        guard magic == Data("GGUF".utf8) else { problem = "What was downloaded isn't a model."; return }
        do {
            try? FileManager.default.removeItem(at: model.local)
            try FileManager.default.moveItem(at: location, to: model.local)
            moved = true
        } catch { problem = "Couldn't save the model: " + error.localizedDescription }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error as NSError? {
            if let d = e.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { try? d.write(to: model.resume) }
            done(e.code == NSURLErrorCancelled ? "" : "The download stopped: " + e.localizedDescription)
        } else {
            done(moved ? nil : problem ?? "The download didn't finish.")
        }
        s.finishTasksAndInvalidate()
    }
}

// MARK: What the page shows

@MainActor
final class LocalModels: ObservableObject {
    static let shared = LocalModels()

    enum Phase: Equatable { case closed, opening, ready, answering }

    @Published private(set) var here: Set<String> = []
    @Published private(set) var progress: [String: Int64] = [:]
    @Published private(set) var problem: String?
    @Published private(set) var openID: String?
    @Published private(set) var phase = Phase.closed
    @Published private(set) var answer = ""
    @Published private(set) var results: [String]
    @Published var question = LocalModels.examples[0]

    static let examples = [
        "Spiega in tre frasi che cosa fa questo codice:\n\ncounts = {}\nfor word in words:\n    counts[word] = counts.get(word, 0) + 1",
        "Write a Python function that says if a number is prime, with a short comment.",
        "Why does this Python code give an error, and how do I fix it?\n\nx = input(\"Age: \")\nprint(x + 1)",
    ]

    private let engine = LlamaEngine()
    private var downloads: [String: ModelDownload] = [:]
    private var openTime = 0.0
    private var peak: Int64 = 0
    private var least: Int64 = 0
    private var warnings = 0
    private var sampler: Timer?
    private static let markKey = "localModels.using"        // set while a model is in memory: still there at the launch = iPadOS closed the app

    private init() {
        let d = UserDefaults.standard
        results = d.stringArray(forKey: "localModels.results") ?? []
        if let was = d.string(forKey: LocalModels.markKey) {
            d.removeObject(forKey: LocalModels.markKey)
            note("Idle Pro was closed while it was " + was + " (probably too little memory).")
        }
        refresh()
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
        // in the background the GPU can't be used
        c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.phase == .answering { self?.stop() } }
        }
        // closed by the user with a model open: not a crash
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.removeObject(forKey: LocalModels.markKey)
        }
        c.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.openID != nil { self?.mark("using a local model") } }
        }
    }

    func refresh() { here = Set(LocalModel.all.filter(\.isHere).map(\.id)) }

    private func mark(_ s: String) { UserDefaults.standard.set(s, forKey: LocalModels.markKey) }
    private func unmark() { UserDefaults.standard.removeObject(forKey: LocalModels.markKey) }

    private func note(_ s: String) {
        results.insert(s, at: 0)
        if results.count > 12 { results.removeLast(results.count - 12) }
        UserDefaults.standard.set(results, forKey: "localModels.results")
    }

    func clearResults() {
        results = []
        UserDefaults.standard.removeObject(forKey: "localModels.results")
    }

    // MARK: Files

    var downloading: Bool { !downloads.isEmpty }

    func canResume(_ m: LocalModel) -> Bool { FileManager.default.fileExists(atPath: m.resume.path) }

    func download(_ m: LocalModel) {
        guard downloads[m.id] == nil, !m.isHere else { return }
        problem = nil
        let free = (try? LocalModel.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        // the file is written twice for a moment
        guard free > m.size + 1_000_000_000 else {
            problem = "There isn't enough free space on this iPad for \(m.name) (\(AppMemory.text(m.size)))."
            return
        }
        progress[m.id] = 0
        let d = ModelDownload(m, progress: { n in
            Task { @MainActor in LocalModels.shared.wrote(m, n) }
        }, done: { e in
            Task { @MainActor in LocalModels.shared.downloaded(m, e) }
        })
        downloads[m.id] = d
        UIApplication.shared.isIdleTimerDisabled = true
        d.start()
    }

    private func wrote(_ m: LocalModel, _ n: Int64) {
        guard downloads[m.id] != nil else { return }
        // not at every packet: the page would be drawn again hundreds of times
        if n - (progress[m.id] ?? 0) > 4_000_000 { progress[m.id] = n }
    }

    private func downloaded(_ m: LocalModel, _ e: String?) {
        downloads[m.id] = nil
        progress[m.id] = nil
        if let e = e, !e.isEmpty { problem = "\(m.name): " + e }
        if downloads.isEmpty { UIApplication.shared.isIdleTimerDisabled = false }
        refresh()
    }

    func pause(_ m: LocalModel) { downloads[m.id]?.pause() }

    func remove(_ m: LocalModel) {
        let go: @MainActor @Sendable () -> Void = {
            try? FileManager.default.removeItem(at: m.local)
            try? FileManager.default.removeItem(at: m.resume)
            LocalModels.shared.refresh()
        }
        if openID == m.id { close(then: go) } else { go() }
    }

    func removeAll() { for m in LocalModel.all { remove(m) } }

    // MARK: The model in memory

    func open(_ m: LocalModel) {
        guard phase == .closed || phase == .ready, m.isHere else { return }
        problem = nil
        answer = ""
        openID = m.id
        phase = .opening
        mark("opening \(m.name)")
        let t = CACurrentMediaTime()
        engine.open(m.local) { e in
            Task { @MainActor in LocalModels.shared.opened(m, e, CACurrentMediaTime() - t) }
        }
    }

    private func opened(_ m: LocalModel, _ e: String?, _ time: Double) {
        if let e = e {
            problem = "\(m.name): " + e
            openID = nil
            phase = .closed
            unmark()
            return
        }
        openTime = time
        phase = .ready
    }

    func close(then: (@MainActor @Sendable () -> Void)? = nil) {
        engine.close {
            Task { @MainActor in
                let me = LocalModels.shared
                me.openID = nil
                me.phase = .closed
                me.unmark()
                then?()
            }
        }
    }

    func stop() { engine.stop() }

    func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, !q.isEmpty, let m = LocalModel.all.first(where: { $0.id == openID }) else { return }
        problem = nil
        answer = ""
        phase = .answering
        mark("answering with \(m.name)")
        warnings = 0
        peak = AppMemory.used
        least = AppMemory.left
        sampler = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { LocalModels.shared.sample() }
        }
        // both families use this format; the empty "think" asks for the answer at once
        let prompt = [
            "<|im_start|>system",
            "You are the assistant of Idle Pro, a code editor for iPad. Answer briefly, in the language of the question.<|im_end|>",
            "<|im_start|>user", q + "<|im_end|>",
            "<|im_start|>assistant", "<think>", "", "</think>", "", ""
        ].joined(separator: "\n")
        engine.ask(prompt, most: 400, text: { s in
            Task { @MainActor in LocalModels.shared.answer += s }
        }, done: { r in
            Task { @MainActor in LocalModels.shared.answered(m, r) }
        })
    }

    private func sample() {
        peak = max(peak, AppMemory.used)
        least = min(least, AppMemory.left)
    }

    private func answered(_ m: LocalModel, _ r: LlamaRun) {
        sample()
        sampler?.invalidate()
        sampler = nil
        phase = .ready
        problem = r.problem
        let speed = r.writeTime > 0 ? Double(r.tokens) / r.writeTime : 0
        var parts: [String] = []
        parts.append(m.name + ": opened in " + String(format: "%.1f s", openTime))
        parts.append(String(format: "question %d tokens in %.1f s", r.promptTokens, r.promptTime))
        parts.append(String(format: "answer %d tokens, %.1f per second", r.tokens, speed))
        parts.append("memory of the app up to \(AppMemory.text(peak)), at least \(AppMemory.text(least)) left")
        if warnings > 0 { parts.append("\(warnings) memory warnings") }
        if r.stopped { parts.append("stopped") }
        note(parts.joined(separator: " · "))
    }

    private func memoryWarning() {
        warnings += 1
        // nobody is using it: its memory goes to the rest of the app
        if phase == .ready {
            problem = "iPadOS asked for memory: the model was closed."
            close()
        }
    }
}

// MARK: Settings › AI › Local models

struct LocalModelsSection: View {
    @ObservedObject private var models = LocalModels.shared
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LlamaEngine.included
                 ? "Prototype: open models that run on this iPad, offline. This page measures how fast they are and how much memory they take."
                 : "The engine of the local models isn't in this build.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            ForEach(LocalModel.all) { m in row(m) }
            if let p = models.problem {
                Text(p).font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
                    .agentControl("localModels.problem", p, role: "text", action: nil)
            }
            if models.phase == .ready || models.phase == .answering { test }
            if !models.results.isEmpty { measured }
        }
    }

    private func row(_ m: LocalModel) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(.system(size: 13)).foregroundStyle(VS.fg)
                Text(m.about + " " + AppMemory.text(m.size) + ".").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    .fixedSize(horizontal: false, vertical: true)
                if let n = models.progress[m.id] {
                    ProgressView(value: min(1, Double(n) / Double(m.size))).tint(VS.accent).frame(maxWidth: 220)
                }
            }
            Spacer(minLength: 8)
            buttons(m)
        }
    }

    @ViewBuilder private func buttons(_ m: LocalModel) -> some View {
        let id = "localModels." + m.id
        if let n = models.progress[m.id] {
            Text("\(Int(min(1, Double(n) / Double(m.size)) * 100))%").font(.system(size: 12)).foregroundStyle(VS.descFg)
            SettingsButton(title: "Pause", id: id + "/pause", label: "Pause the download of " + m.name, secondary: true) { models.pause(m) }
        } else if !models.here.contains(m.id) {
            SettingsButton(title: models.canResume(m) ? "Resume" : "Download", id: id + "/download",
                           label: "Download " + m.name + " (" + AppMemory.text(m.size) + ")",
                           enabled: LlamaEngine.included) { models.download(m) }
        } else if models.openID == m.id {
            if models.phase == .opening {
                ProgressView().controlSize(.small)
            } else {
                SettingsButton(title: "Close", id: id + "/close", label: "Take " + m.name + " out of the memory", secondary: true) { models.close() }
            }
        } else {
            SettingsButton(title: "Open", id: id + "/open", label: "Open " + m.name + " in the memory",
                           enabled: models.phase == .closed || models.phase == .ready) { models.open(m) }
            SettingsButton(title: "Remove", id: id + "/remove", label: "Delete the file of " + m.name, secondary: true,
                           sensitive: true) { models.remove(m) }
        }
    }

    private var test: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $models.question, axis: .vertical)
                .font(.system(size: 13)).foregroundStyle(VS.fg)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .lineLimit(2...8)
                .focused($focused)
                .padding(8)
                .background(VS.input, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(VS.inputBorder, lineWidth: 1))
                .agentField("localModels.question", "Question for the local model", text: $models.question, focus: { focused = true })
            HStack(spacing: 8) {
                if models.phase == .answering {
                    SettingsButton(title: "Stop", id: "localModels.stop", label: "Stop the answer", secondary: true) { models.stop() }
                    ProgressView().controlSize(.small)
                } else {
                    SettingsButton(title: "Ask", id: "localModels.ask", label: "Ask the local model") {
                        focused = false
                        models.ask()
                    }
                }
                ForEach(LocalModels.examples.indices, id: \.self) { i in
                    SettingsButton(title: "Example \(i + 1)", id: "localModels.example:\(i + 1)", secondary: true) {
                        models.question = LocalModels.examples[i]
                    }
                }
            }
            if !models.answer.isEmpty {
                Text(models.answer).font(.system(size: 13)).foregroundStyle(VS.fg).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 4))
                    .agentControl("localModels.answer", "Answer: " + String(models.answer.prefix(2500)), role: "text", action: nil)
            }
        }
    }

    private var measured: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Measured on this iPad").font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.fg)
                Spacer(minLength: 8)
                SettingsButton(title: "Clear", id: "localModels.clearResults", label: "Clear the measures", secondary: true) { models.clearResults() }
            }
            ForEach(Array(models.results.enumerated()), id: \.offset) { i, r in
                Text(r).font(.system(size: 11)).foregroundStyle(VS.descFg).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .agentControl("localModels.result:\(i + 1)", r, role: "text", action: nil)
            }
        }
    }
}
