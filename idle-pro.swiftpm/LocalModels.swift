import SwiftUI
import UIKit
import ImageIO
#if canImport(llama)
import llama
#endif

// MARK: - Local models from Hugging Face (24 Dec, phase 4)
// Open models that run on the iPad with llama.cpp and Metal: a list chosen by us, in families, with what each one is
// good at and the memory it wants (the idea of the list comes from Locally AI). The downloaded ones answer in the chats
// (Local AI). They only answer for now: the changes to the code go through Apply… (CodeEditView), the suggestions while typing are in InlineSuggestion.swift.
// The ones with eyes also look at pictures: a second file (mmproj), opened only while a question with pictures is read.

struct LocalModel: Identifiable, Equatable, Sendable {
    // what a model can do by itself (in Idle Pro they get only text for now)
    enum Badge: String, CaseIterable, Sendable {
        case new = "New", fast = "Fast", code = "Code", tools = "Tools", thinking = "Thinking", vision = "Vision", languages = "Multilingual"

        var color: UInt32 {
            switch self {
            case .new: return 0x3794FF
            case .fast: return 0x89D185
            case .code: return 0xE5C07B
            case .tools: return 0x4EC9B0
            case .thinking: return 0xC586C0
            case .vision: return 0xE07A5F
            case .languages: return 0x9CDCFE
            }
        }
    }

    // how the model wants the conversation written
    enum Format: Sendable { case chatML, chatMLNoThink, gemma, mistral }

    // the memory of this iPad is enough, only just enough, or too little
    enum Fit: Sendable { case good, tight, no }

    let id: String
    let name: String
    let about: String
    let repo: String
    let file: String
    let size: Int64                      // about, for the free space and the progress
    let least: Int                       // GB of memory of the iPad: under this it can't be downloaded
    let good: Int                        // GB of memory it is recommended for
    let badges: [Badge]
    let format: Format
    var heat: Float = 0.7
    var eyes: Int64 = 0                  // about, the second file, to look at pictures (0: this model can't)

    var total: Int64 { size + eyes }
    var url: URL { URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")! }

    // GB of memory of this iPad (iPadOS reports a little less than what is written on the box)
    static let deviceMemory = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded(.up))

    var fit: Fit { LocalModel.deviceMemory >= good ? .good : (LocalModel.deviceMemory >= least ? .tight : .no) }

    var advice: String {
        switch fit {
        case .good: return "Recommended for iPads with \(good) GB of memory or more, like this one."
        case .tight: return "Recommended for iPads with \(good) GB of memory or more. This one has \(LocalModel.deviceMemory) GB: it can be slow, or close."
        case .no: return "Needs an iPad with at least \(least) GB of memory."
        }
    }

    static var best: LocalModel {
        let id = deviceMemory >= 16 ? "qwen3.5-9b" : (deviceMemory >= 8 ? "qwen3.5-4b" : (deviceMemory >= 4 ? "qwen3.5-2b" : "qwen3.5-0.8b"))
        return find(id) ?? all[0]
    }

    static func find(_ id: String) -> LocalModel? { all.first { $0.id == id } }
    static let all: [LocalModel] = LocalFamily.all.flatMap(\.models)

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

    // the part that looks at pictures: every repository calls it the same, here it has the name of its model
    var eyesURL: URL { URL(string: "https://huggingface.co/\(repo)/resolve/main/mmproj-F16.gguf")! }
    var eyesLocal: URL { LocalModel.folder.appendingPathComponent(file.replacingOccurrences(of: ".gguf", with: "-vision.gguf")) }
    var eyesResume: URL { LocalModel.folder.appendingPathComponent(eyesLocal.lastPathComponent + ".resume") }
    var hasEyes: Bool { eyes > 0 && FileManager.default.fileExists(atPath: eyesLocal.path) }
    var isWhole: Bool { isHere && (eyes == 0 || hasEyes) }

    static let mostPictures = 3

    // The detail of each picture, in tokens (1024 are about a million pixels). The memory it takes grows with its square:
    // measured with Metal, 1.1 GB for 1024 and 0.3 GB for 512, and a 2B answers the same. Gemma reads a picture all at once: less.
    // idle.localModels.pictureDetail in settings.json tries another value; after a crash on a picture, half
    func detail(_ pictures: Int) -> Int32 {
        if format == .gemma { return 280 }
        let mine = UserDefaults.standard.integer(forKey: "localModels.detail")
        var one = mine > 0 ? mine : (LocalModel.deviceMemory > 6 ? 1024 : 512)
        if mine == 0, lookFails > 0 { one /= 2 }
        return Int32(pictures <= 1 ? one : one * 5 / 4 / pictures)
    }

    // the memory to look at pictures with that detail: the file, the work, and something for the rest of the app
    func lookMemory(_ pictures: Int) -> Int64 {
        let k = Double(detail(pictures)) / 1024
        return eyes + Int64(k * k * 1_130_000_000) + 450_000_000
    }

    // how many times iPadOS closed the app while this model looked at a picture
    var lookFails: Int { (UserDefaults.standard.dictionary(forKey: "localModels.lookFails.2") as? [String: Int])?[id] ?? 0 }
    func setLookFails(_ n: Int) {
        var d = UserDefaults.standard.dictionary(forKey: "localModels.lookFails.2") as? [String: Int] ?? [:]
        d[id] = n == 0 ? nil : n
        UserDefaults.standard.set(d, forKey: "localModels.lookFails.2")
    }

    // MARK: The conversation as the model reads it

    struct Turn: Sendable {
        let user: Bool
        let text: String
        var images: [Data] = []
    }

    static let imageMark = "<__media__>"             // where llama.cpp puts a picture

    func prompt(_ system: String, _ turns: [Turn]) -> String {
        // a file that contains the marks of the conversation must not end it
        func clean(_ t: String) -> String {
            t.replacingOccurrences(of: "<|", with: "<\u{200B}|").replacingOccurrences(of: "<turn|>", with: "<turn\u{200B}|>")
                .replacingOccurrences(of: LocalModel.imageMark, with: "<__media\u{200B}__>")
        }
        func said(_ t: Turn) -> String { String(repeating: LocalModel.imageMark + "\n", count: t.images.count) + clean(t.text) }
        var s = ""
        switch format {
        case .chatML, .chatMLNoThink:
            s = "<|im_start|>system\n" + system + "<|im_end|>\n"
            for t in turns { s += "<|im_start|>" + (t.user ? "user" : "assistant") + "\n" + said(t) + "<|im_end|>\n" }
            s += "<|im_start|>assistant\n"
            // an empty thought: it answers at once
            if format == .chatMLNoThink { s += "<think>\n\n</think>\n\n" }
        case .gemma:
            s = "<|turn>system\n" + system + "<turn|>\n"
            for t in turns { s += "<|turn>" + (t.user ? "user" : "model") + "\n" + said(t) + "<turn|>\n" }
            s += "<|turn>model\n<|channel>thought\n<channel|>"
        case .mistral:
            s = "[SYSTEM_PROMPT]" + system + "[/SYSTEM_PROMPT]"
            for t in turns { s += t.user ? "[INST]" + said(t) + "[/INST]" : clean(t.text) + "</s>" }
        }
        return s
    }
}

struct LocalFamily: Identifiable, Sendable {
    let id: String
    let name: String
    let maker: String
    let about: String
    let color: UInt32
    let models: [LocalModel]

    // what at least one of its models can do
    var badges: [LocalModel.Badge] { LocalModel.Badge.allCases.filter { b in models.contains { $0.badges.contains(b) } } }

    // one by one: a single long list is too slow for the compiler
    static let all: [LocalFamily] = [qwen, minicpm, gemma, ministral, lfm, coder]

    private static let qwen = LocalFamily(id: "qwen3.5", name: "Qwen3.5", maker: "Alibaba", about: "All-round models that know many languages, Italian too. The first to try.",
                color: 0x7C3AED, models: [
        LocalModel(id: "qwen3.5-0.8b", name: "Qwen3.5 0.8B", about: "The lightest one: quick answers to simple questions. It is often wrong about code.",
                   repo: "unsloth/Qwen3.5-0.8B-GGUF", file: "Qwen3.5-0.8B-Q4_K_M.gguf", size: 533_000_000, least: 3, good: 4,
                   badges: [.fast, .tools, .thinking, .vision, .languages], format: .chatMLNoThink, eyes: 205_000_000),
        LocalModel(id: "qwen3.5-2b", name: "Qwen3.5 2B", about: "Clearer answers while still small: explanations, errors, short functions.",
                   repo: "unsloth/Qwen3.5-2B-GGUF", file: "Qwen3.5-2B-Q4_K_M.gguf", size: 1_280_000_000, least: 4, good: 4,
                   badges: [.tools, .thinking, .vision, .languages], format: .chatMLNoThink, eyes: 668_000_000),
        LocalModel(id: "qwen3.5-4b", name: "Qwen3.5 4B", about: "A good balance for iPads with an M chip: code, explanations, longer texts.",
                   repo: "unsloth/Qwen3.5-4B-GGUF", file: "Qwen3.5-4B-Q4_K_M.gguf", size: 2_740_000_000, least: 6, good: 8,
                   badges: [.tools, .thinking, .vision, .languages], format: .chatMLNoThink, eyes: 672_000_000),
        LocalModel(id: "qwen3.5-9b", name: "Qwen3.5 9B", about: "The most capable of this list, for the iPads with the most memory.",
                   repo: "unsloth/Qwen3.5-9B-GGUF", file: "Qwen3.5-9B-Q4_K_M.gguf", size: 5_680_000_000, least: 12, good: 16,
                   badges: [.code, .tools, .thinking, .vision, .languages], format: .chatMLNoThink, eyes: 918_000_000),
    ])

    private static let minicpm = LocalFamily(id: "minicpm5", name: "MiniCPM5", maker: "OpenBMB", about: "Small models made for coding and for using tools. Best in English.",
                color: 0x2F80ED, models: [
        LocalModel(id: "minicpm5-1b", name: "MiniCPM5 1B", about: "Light, for short pieces of code in English.",
                   repo: "openbmb/MiniCPM5-1B-GGUF", file: "MiniCPM5-1B-Q4_K_M.gguf", size: 688_000_000, least: 3, good: 4,
                   badges: [.fast, .code, .tools, .thinking], format: .chatMLNoThink),
        LocalModel(id: "minicpm5-2b", name: "MiniCPM5 2B", about: "The strongest in code among the small ones. Ask in English: in other languages it makes things up.",
                   repo: "openbmb/MiniCPM5-2B-GGUF", file: "MiniCPM5-2B-Q4_K_M.gguf", size: 1_560_000_000, least: 4, good: 4,
                   badges: [.new, .code, .tools, .thinking], format: .chatMLNoThink),
    ])

    private static let gemma = LocalFamily(id: "gemma4", name: "Gemma 4", maker: "Google", about: "Conversation and reasoning, with care for how the answer is written.",
                color: 0x4A9DFF, models: [
        LocalModel(id: "gemma4-e2b", name: "Gemma 4 E2B", about: "Clear explanations and good writing.",
                   repo: "unsloth/gemma-4-E2B-it-GGUF", file: "gemma-4-E2B-it-Q4_K_M.gguf", size: 3_110_000_000, least: 6, good: 8,
                   badges: [.thinking, .vision, .languages], format: .gemma, heat: 1.0, eyes: 986_000_000),
        LocalModel(id: "gemma4-e4b", name: "Gemma 4 E4B", about: "The bigger one: deeper answers, slower.",
                   repo: "unsloth/gemma-4-E4B-it-GGUF", file: "gemma-4-E4B-it-Q4_K_M.gguf", size: 4_980_000_000, least: 8, good: 12,
                   badges: [.thinking, .vision, .languages], format: .gemma, heat: 1.0, eyes: 990_000_000),
    ])

    private static let ministral = LocalFamily(id: "ministral3", name: "Ministral 3", maker: "Mistral AI", about: "A European model, at ease with European languages.",
                color: 0xF28C28, models: [
        LocalModel(id: "ministral3-3b", name: "Ministral 3 3B", about: "Direct answers, good in Italian, French, Spanish and German.",
                   repo: "unsloth/Ministral-3-3B-Instruct-2512-GGUF", file: "Ministral-3-3B-Instruct-2512-Q4_K_M.gguf", size: 2_150_000_000,
                   least: 6, good: 8, badges: [.tools, .vision, .languages], format: .mistral, heat: 0.2, eyes: 840_000_000),
    ])

    private static let lfm = LocalFamily(id: "lfm2.5", name: "LFM2.5", maker: "Liquid AI", about: "Made for phones and tablets: very quick, little memory.",
                color: 0x6FCF97, models: [
        LocalModel(id: "lfm2.5-1.2b", name: "LFM2.5 1.2B", about: "Quick everyday questions and summaries. Not made for code.",
                   repo: "LiquidAI/LFM2.5-1.2B-Instruct-GGUF", file: "LFM2.5-1.2B-Instruct-Q4_K_M.gguf", size: 731_000_000, least: 3, good: 4,
                   badges: [.fast, .tools, .languages], format: .chatML, heat: 0.3),
    ])

    private static let coder = LocalFamily(id: "qwen2.5-coder", name: "Qwen2.5 Coder", maker: "Alibaba", about: "An older model that only thinks about code.",
                color: 0xE5C07B, models: [
        LocalModel(id: "qwen2.5-coder-1.5b", name: "Qwen2.5 Coder 1.5B", about: "Writes and fixes short functions in many programming languages.",
                   repo: "Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF", file: "qwen2.5-coder-1.5b-instruct-q4_k_m.gguf", size: 1_120_000_000,
                   least: 4, good: 4, badges: [.fast, .code], format: .chatML, heat: 0.4),
    ])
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
    var text = ""                        // only of the suggestions while typing
    var pictures = 0
    var eyesTime = 0.0                   // opening the part that looks at pictures
    var closed = false                   // the model couldn't be opened again after looking
    var blind = false                    // the pictures couldn't be read: the problem is there, not in the model
}

// The words of an answer arrive one by one, and the chat was drawn again for each: they are shown in groups, ten a second
final class TextGroups: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting = ""
    private var planned = false
    private let show: @MainActor (String) -> Void

    init(_ show: @escaping @MainActor (String) -> Void) { self.show = show }

    func add(_ s: String) {
        lock.lock()
        waiting += s
        let first = !planned
        planned = true
        lock.unlock()
        if first {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [self] in MainActor.assumeIsolated { flush() } }
        }
    }

    @MainActor func flush() {
        lock.lock()
        let s = waiting
        waiting = ""
        planned = false
        lock.unlock()
        if !s.isEmpty { show(s) }
    }
}

final class LlamaEngine: @unchecked Sendable {
    static let context: UInt32 = 4096

    private let queue = DispatchQueue(label: "idle.llama", qos: .userInitiated)
    private let lock = NSLock()
    // every request has a number: stop() ends the ones asked until then, not the ones after
    private var asked = 0
    private var stopped = 0

    func stop() { lock.lock(); stopped = asked; lock.unlock() }
    private func number() -> Int { lock.lock(); defer { lock.unlock() }; asked += 1; return asked }
    private func stopping(_ n: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return stopped >= n }

    #if canImport(llama)
    static let included = true
    private var model: OpaquePointer?
    private var ctx: OpaquePointer?

    // nil = opened
    func open(_ url: URL, done: @escaping @Sendable (String?) -> Void) {
        queue.async { [self] in done(load(url)) }
    }

    private func load(_ url: URL) -> String? {
        LlamaLog.begin()
        free()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99
        guard let m = llama_model_load_from_file(url.path, mp) else {
            return "The model couldn't be opened. " + LlamaLog.last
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
            return "There isn't enough memory for this model. " + LlamaLog.last
        }
        model = m
        ctx = c
        return nil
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
        kept = []
        state = []
    }

    // what the model had read of the last suggestion, and its state right after: the next one starts from there
    private var kept: [llama_token] = []
    private var state: [UInt8] = []

    private func tokens(_ vocab: OpaquePointer, _ s: String, _ first: Bool) -> [llama_token] {
        guard !s.isEmpty else { return [] }
        var ids = [llama_token](repeating: 0, count: s.utf8.count + 16)
        let n = Int(llama_tokenize(vocab, s, Int32(s.utf8.count), &ids, Int32(ids.count), first, true))
        return n > 0 ? Array(ids[0..<n]) : []
    }

    // Suggestions while typing: head changes only with the line, tail at every key. step gets all the text written so
    // far, and says if it is enough
    func complete(_ head: String, _ tail: String, most: Int, step: @escaping @Sendable (String) -> Bool, done: @escaping @Sendable (LlamaRun) -> Void) {
        let me = number()
        queue.async { [self] in
            var run = LlamaRun()
            guard !stopping(me) else { run.stopped = true; done(run); return }
            guard let ctx = ctx, let model = model, let vocab = llama_model_get_vocab(model), let batch = llama_batch_ext_init(ctx) else {
                run.problem = "No model is open."
                done(run)
                return
            }
            defer { llama_batch_ext_free(batch) }
            var a = tokens(vocab, head, true)
            var b = tokens(vocab, tail, false)
            // at least one token is read now: the first new one comes from it
            if b.isEmpty, let l = a.popLast() { b = [l] }
            let n = a.count + b.count
            guard !b.isEmpty, n + most + 8 < Int(LlamaEngine.context) else {
                run.problem = "Too long."
                done(run)
                return
            }
            run.promptTokens = n
            // reads ids from a position; false: stopped or failed
            func read(_ ids: [llama_token], at from: Int, answer: Bool) -> Bool {
                var i = 0
                while i < ids.count {
                    if stopping(me) { run.stopped = true; return false }
                    let end = min(ids.count, i + 256)
                    llama_batch_ext_clear(batch)
                    for k in i..<end { add(batch, ids[k], from + k, answer && k == ids.count - 1) }
                    let r = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
                    guard r == 0 else { run.problem = "The model stopped while reading (\(r))."; return false }
                    i = end
                }
                return true
            }
            let t0 = CACurrentMediaTime()
            let memory = llama_get_memory(ctx)
            llama_memory_clear(memory, true)
            var had = 0
            if !kept.isEmpty, a.starts(with: kept), !state.isEmpty {
                if llama_state_seq_set_data(ctx, state, state.count, 0) > 0 { had = kept.count } else { llama_memory_clear(memory, true) }
            }
            if had < a.count {
                guard read(Array(a[had...]), at: had, answer: false) else { done(run); return }
                llama_synchronize(ctx)
                let size = llama_state_seq_get_size(ctx, 0)
                // some models keep a lot: then it is read again every time
                if size > 0, size < 120_000_000 {
                    var d = [UInt8](repeating: 0, count: size)
                    let got = llama_state_seq_get_data(ctx, &d, size, 0)
                    state = got == size ? d : []
                    kept = got == size ? a : []
                } else {
                    state = []
                    kept = []
                }
            }
            guard read(b, at: a.count, answer: true) else { done(run); return }
            run.promptTime = CACurrentMediaTime() - t0

            // always the most probable: the same code gives the same suggestion
            let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
            defer { llama_sampler_free(chain) }
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
            let t = CACurrentMediaTime()
            var bytes: [UInt8] = []
            var piece = [CChar](repeating: 0, count: 256)
            while run.tokens < most, CACurrentMediaTime() - t0 < 8 {
                if stopping(me) { run.stopped = true; break }
                let id = llama_sampler_sample(chain, ctx, -1)
                if llama_vocab_is_eog(vocab, id) { break }
                let k = Int(llama_token_to_piece(vocab, id, &piece, Int32(piece.count), 0, false))
                if k > 0 { bytes += piece[0..<k].map { UInt8(bitPattern: $0) } }
                run.tokens += 1
                if let s = String(bytes: bytes, encoding: .utf8) {
                    run.text = s
                    if step(s) { break }
                }
                llama_batch_ext_clear(batch)
                add(batch, id, n + run.tokens - 1, true)
                if llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 { break }
            }
            run.writeTime = CACurrentMediaTime() - t
            done(run)
        }
    }

    private func add(_ batch: OpaquePointer, _ id: llama_token, _ at: Int, _ last: Bool) {
        let i = llama_batch_ext_add_token(batch, 0, id)
        guard i >= 0 else { return }
        var pos = llama_pos(at)
        _ = llama_batch_ext_set_pos(batch, i, &pos)
        _ = llama_batch_ext_set_output_logits(batch, i, last)
    }

    // written before every step: if iPadOS closes the app, the next launch says where it was
    private static func stage(_ s: String) {
        UserDefaults.standard.set("looking at a picture (" + s + ", " + AppMemory.text(AppMemory.left) + " left)", forKey: LocalModels.markKey)
    }

    // the pixels of a picture, on white where it is transparent
    private static func pixels(_ d: Data) -> (w: Int, h: Int, rgb: [UInt8])? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                  kCGImageSourceThumbnailMaxPixelSize: 1800]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: w, height: h)
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.fill(all)
        c.draw(cg, in: all)
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = c.bytesPerRow
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        withExtendedLifetime(c) { rgb.withUnsafeMutableBufferPointer { b in
            var k = 0
            for y in 0..<h {
                var q = p + y * row
                for _ in 0..<w {
                    b[k] = q[0]
                    b[k + 1] = q[1]
                    b[k + 2] = q[2]
                    k += 3
                    q += 4
                }
            }
        } }
        return (w, h, rgb)
    }

    // A question with pictures, in pieces ready for the model: the words, and the numbers that stand for a picture
    private enum Piece {
        case words([llama_token])
        case picture(numbers: [Float], tokens: Int, places: [llama_pos], perToken: Int, length: llama_pos, together: Bool)
    }

    // Looks at the pictures with the model CLOSED: on an iPad with 4 GB the two together take all the memory that can't be
    // moved (3.1 GB, 24 Dec) and iPadOS closes the app. Of the model only the words and the sizes are read, not its weights
    private func look(_ prompt: String, _ images: [Data], _ url: URL, _ eyes: URL, _ detail: Int32, _ me: Int, _ run: inout LlamaRun) -> [Piece]? {
        LlamaLog.begin()
        free()
        run.blind = true                 // until everything is read
        LlamaEngine.stage("opening the part for pictures")
        let t = CACurrentMediaTime()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 0
        mp.no_alloc = true
        mp.load_mode = LLAMA_LOAD_MODE_NONE         // required with no_alloc, or llama.cpp closes the app
        mp.lazy_mode = LLAMA_LAZY_MODE_OFF
        guard let words = llama_model_load_from_file(url.path, mp) else {
            run.problem = "The model couldn't be opened. " + LlamaLog.last
            return nil
        }
        defer { llama_model_free(words) }
        let size = Int(llama_model_n_embd_inp(words))
        var p = mtmd_context_params_default()
        p.use_gpu = true
        p.print_timings = false
        p.warmup = true                  // no picture is read: it only chooses the way that takes less memory
        p.n_threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)))
        p.image_max_tokens = detail
        guard let see = mtmd_init_from_file(eyes.path, words, p) else {
            run.problem = "The part that looks at pictures couldn't be opened. " + LlamaLog.last
            return nil
        }
        defer { mtmd_free(see) }
        run.eyesTime = CACurrentMediaTime() - t
        LlamaEngine.stage("preparing the picture" + (LlamaLog.last.contains("flash attention is disabled") ? " (the way that takes more memory)" : ""))
        guard mtmd_support_vision(see), let chunks = mtmd_input_chunks_init() else {
            run.problem = "This model can't look at pictures."
            return nil
        }
        defer { mtmd_input_chunks_free(chunks) }
        var maps: [OpaquePointer?] = []
        defer { for m in maps { mtmd_bitmap_free(m) } }
        for d in images {
            guard let i = LlamaEngine.pixels(d), let m = mtmd_bitmap_init(UInt32(i.w), UInt32(i.h), i.rgb) else {
                run.problem = "A picture couldn't be read."
                return nil
            }
            maps.append(m)
        }
        let r = prompt.withCString { c -> Int32 in
            var q = mtmd_input_text(text: c, text_len: strlen(c), add_special: true, parse_special: true)
            return mtmd_tokenize(see, chunks, &q, maps, maps.count)
        }
        guard r == 0 else {
            run.problem = "The pictures couldn't be read (\(r)). " + LlamaLog.last
            return nil
        }
        run.promptTokens = Int(mtmd_helper_get_n_tokens(chunks))
        guard run.promptTokens + 64 < Int(LlamaEngine.context) else {
            run.blind = false
            run.problem = "The question is too long for a local model: attach less, or start a new chat."
            return nil
        }
        run.pictures = images.count
        let perToken = mtmd_decode_use_mrope(see) ? 4 : 1
        var out: [Piece] = []
        var at: llama_pos = 0
        for i in 0..<Int(mtmd_input_chunks_size(chunks)) {
            if stopping(me) { run.stopped = true; run.blind = false; return nil }
            guard let c = mtmd_input_chunks_get(chunks, i) else { continue }
            if mtmd_input_chunk_get_type(c) == MTMD_INPUT_CHUNK_TYPE_TEXT {
                var n = 0
                guard let ids = mtmd_input_chunk_get_tokens_text(c, &n), n > 0 else { continue }
                out.append(.words(Array(UnsafeBufferPointer(start: ids, count: n))))
                at += llama_pos(n)
                continue
            }
            let n = Int(mtmd_input_chunk_get_n_tokens(c))
            let together = mtmd_decode_use_non_causal(see, c)
            // read all at once, it has to fit in one step: llama.cpp would close the app
            guard !together || n <= 512 else {
                run.problem = "This picture is too large for the model."
                return nil
            }
            LlamaEngine.stage("looking, \(n) tokens")
            let e = mtmd_encode_chunk(see, c)
            guard e == 0, let f = mtmd_get_output_embd(see), let shape = mtmd_input_chunk_get_tokens_image(c) else {
                run.problem = "The picture couldn't be looked at (\(e)). " + LlamaLog.last
                return nil
            }
            // where every token is: in the time of the conversation, and in the picture
            var places: [llama_pos] = []
            for k in 0..<n {
                if perToken == 1 { places.append(at + llama_pos(k)); continue }
                let q = mtmd_image_tokens_get_decoder_pos(shape, at, k)
                places += [llama_pos(q.t), llama_pos(q.y), llama_pos(q.x), llama_pos(q.z)]
            }
            let length = mtmd_input_chunk_get_n_pos(c)
            out.append(.picture(numbers: Array(UnsafeBufferPointer(start: f, count: n * size)), tokens: n, places: places,
                                perToken: perToken, length: length, together: together))
            at += length
        }
        run.blind = false
        return out
    }

    // the pieces go into the model, open again; the position after them (a picture takes fewer positions than tokens)
    private func read(_ pieces: [Piece], _ me: Int, _ run: inout LlamaRun) -> Int? {
        guard let ctx = ctx, let batch = llama_batch_ext_init(ctx) else { return nil }
        defer { llama_batch_ext_free(batch) }
        LlamaEngine.stage("giving the picture to the model")
        var at = 0
        for (i, piece) in pieces.enumerated() {
            let count: Int
            switch piece {
            case .words(let ids): count = ids.count
            case .picture(_, let n, _, _, _, _): count = n
            }
            var from = 0
            while from < count {
                if stopping(me) { run.stopped = true; return nil }
                let end = min(count, from + 512)
                llama_batch_ext_clear(batch)
                var r: Int32 = 0
                switch piece {
                case .words(let ids):
                    for k in from..<end { add(batch, ids[k], at + k, i == pieces.count - 1 && k == count - 1) }
                    r = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
                case .picture(let numbers, let n, let places, let perToken, _, let together):
                    let size = numbers.count / n
                    numbers.withUnsafeBufferPointer { b in
                        places.withUnsafeBufferPointer { q in
                            for k in from..<end {
                                let x = llama_batch_ext_add_embd(batch, 0, llama_embd(data: b.baseAddress! + k * size, n_rows: 1, n_embd: size))
                                if x >= 0 { _ = llama_batch_ext_set_pos(batch, x, q.baseAddress! + k * perToken) }
                            }
                            if together { llama_set_causal_attn(ctx, false) }
                            r = llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch)
                            if together { llama_set_causal_attn(ctx, true) }
                        }
                    }
                }
                guard r == 0 else {
                    run.problem = "The model stopped while reading the picture (\(r)). " + LlamaLog.last
                    return nil
                }
                from = end
            }
            switch piece {
            case .words(let ids): at += ids.count
            case .picture(_, _, _, _, let length, _): at += Int(length)
            }
        }
        llama_synchronize(ctx)
        return at
    }

    // model: with pictures it is closed and opened again here
    func ask(_ prompt: String, images: [Data], model url: URL, eyes: URL, detail: Int32, most: Int, heat: Float, text: @escaping @Sendable (String) -> Void, done: @escaping @Sendable (LlamaRun) -> Void) {
        let me = number()
        queue.async { [self] in
            var run = LlamaRun()
            var t = CACurrentMediaTime()
            var pieces: [Piece] = []
            if !images.isEmpty {
                // the memory of one part is really free before the other opens
                let r = autoreleasepool { look(prompt, images, url, eyes, detail, me, &run) }
                let e = autoreleasepool { load(url) }
                run.closed = e != nil
                guard let got = r, e == nil else {
                    run.problem = run.problem ?? e
                    done(run)
                    return
                }
                pieces = got
            }
            guard let ctx = ctx, let model = model, let vocab = llama_model_get_vocab(model),
                  let batch = llama_batch_ext_init(ctx) else {
                run.problem = "No model is open."
                done(run)
                return
            }
            defer { llama_batch_ext_free(batch) }
            var start = 0                        // the position of the first token of the answer
            var n = 0
            if !images.isEmpty {
                guard let next = read(pieces, me, &run) else { done(run); return }
                n = run.promptTokens
                start = next
                pieces = []
            }
            var ids = [llama_token](repeating: 0, count: images.isEmpty ? prompt.utf8.count + 16 : 0)
            if images.isEmpty { n = Int(llama_tokenize(vocab, prompt, Int32(prompt.utf8.count), &ids, Int32(ids.count), true, true)) }
            guard n > 0, n + 16 < Int(LlamaEngine.context) else {
                run.problem = "The question is too long for a local model: attach less, or start a new chat."
                done(run)
                return
            }
            run.promptTokens = n
            if images.isEmpty {
                llama_memory_clear(llama_get_memory(ctx), true)
                start = n
            }
            var at = images.isEmpty ? 0 : n
            while at < n {
                if stopping(me) { run.stopped = true; done(run); return }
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
            // the question already closes the thinking: a mark written again would stay in the answer, and the model answers twice
            var never: [llama_logit_bias] = []
            for w in ["<think>", "</think>"] {
                var ids = [llama_token](repeating: 0, count: 8)
                if llama_tokenize(vocab, w, Int32(w.utf8.count), &ids, 8, false, true) == 1 {
                    never.append(llama_logit_bias(token: ids[0], bias: -Float.infinity))
                }
            }
            if !never.isEmpty {
                llama_sampler_chain_add(chain, llama_sampler_init_logit_bias(llama_vocab_n_tokens(vocab), Int32(never.count), never))
            }
            llama_sampler_chain_add(chain, llama_sampler_init_top_k(20))
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(0.8, 1))
            llama_sampler_chain_add(chain, llama_sampler_init_temp(heat))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 1..<UInt32.max)))

            t = CACurrentMediaTime()
            var bytes: [UInt8] = []              // a letter can be split between two tokens
            var piece = [CChar](repeating: 0, count: 256)
            let limit = min(most, Int(LlamaEngine.context) - n - 1)
            while run.tokens < limit {
                if stopping(me) { run.stopped = true; break }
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
                add(batch, id, start + run.tokens - 1, true)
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
    func ask(_ prompt: String, images: [Data], model url: URL, eyes: URL, detail: Int32, most: Int, heat: Float, text: @escaping @Sendable (String) -> Void, done: @escaping @Sendable (LlamaRun) -> Void) {
        done(LlamaRun(problem: "llama.cpp isn't in this build."))
    }
    func complete(_ head: String, _ tail: String, most: Int, step: @escaping @Sendable (String) -> Bool, done: @escaping @Sendable (LlamaRun) -> Void) {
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
        // when llama.cpp gives up it closes the app: at least it says why
        _ = ggml_set_abort_callback({ m in
            guard let m = m else { return }
            let t = String(cString: m)
            UserDefaults.standard.set("using a local model: llama.cpp stopped with \"" + String(t.prefix(300)) + "\"", forKey: LocalModels.markKey)
            LaunchGuard.crash("llama.cpp: " + t)
        })
        mtmd_helper_log_set({ level, text, _ in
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
    private let url: URL
    private let local: URL
    private let resume: URL
    private let progress: @Sendable (Int64) -> Void
    private let done: @Sendable (String?) -> Void
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var moved = false
    private var problem: String?

    // eyes: the second file, to look at pictures
    init(_ m: LocalModel, eyes: Bool, progress: @escaping @Sendable (Int64) -> Void, done: @escaping @Sendable (String?) -> Void) {
        url = eyes ? m.eyesURL : m.url
        local = eyes ? m.eyesLocal : m.local
        resume = eyes ? m.eyesResume : m.resume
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
        if let d = try? Data(contentsOf: resume) {
            try? FileManager.default.removeItem(at: resume)
            t = s.downloadTask(withResumeData: d)
        } else {
            t = s.downloadTask(with: url)
        }
        task = t
        t.resume()
    }

    // what was downloaded is kept for the next time
    func pause() {
        let to = resume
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
            try? FileManager.default.removeItem(at: local)
            try FileManager.default.moveItem(at: location, to: local)
            moved = true
        } catch { problem = "Couldn't save the model: " + error.localizedDescription }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error as NSError? {
            if let d = e.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { try? d.write(to: resume) }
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
    @Published private(set) var seeing: Set<String> = []          // with the part that looks at pictures
    @Published private(set) var progress: [String: Int64] = [:]
    private var goals: [String: Int64] = [:]                      // all that is being downloaded, in bytes
    private var blind: Set<String> = []                           // the pictures failed here: not again until the app opens again
    @Published private(set) var problem: String?
    @Published private(set) var openID: String?
    @Published private(set) var phase = Phase.closed
    @Published private(set) var answer = ""
    @Published private(set) var results: [String]
    @Published private(set) var speeds: [String: Double]          // tokens per second, measured here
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
    private var idle: Timer?
    private var lastUse = Date()
    private var opening: CheckedContinuation<String?, Never>?
    private var running: CheckedContinuation<LlamaRun, Never>?
    private var onText: (@MainActor (String) -> Void)?
    nonisolated static let markKey = "localModels.using"        // set while a model is in memory: still there at the launch = iPadOS closed the app

    private init() {
        let d = UserDefaults.standard
        results = d.stringArray(forKey: "localModels.results") ?? []
        speeds = d.dictionary(forKey: "localModels.speeds") as? [String: Double] ?? [:]
        if let was = d.string(forKey: LocalModels.markKey) {
            d.removeObject(forKey: LocalModels.markKey)
            // it opened by itself: not again until the user wants it
            if was.contains("suggestions") { DispatchQueue.main.async { SettingsStore.shared.inlineSuggest = false } }
            note("Idle Pro was closed while it was " + was + (was.contains("llama.cpp stopped") ? "." : " (probably too little memory)."))
        }
        // it was looking at a picture: the next time with less detail, then not any more
        if let id = d.string(forKey: "localModels.looking") {
            d.removeObject(forKey: "localModels.looking")
            if let m = LocalModel.find(id) { m.setLookFails(m.lookFails + 1) }
        }
        refresh()
        let c = NotificationCenter.default
        c.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
        // in the background the GPU can't be used
        c.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.phase == .answering || self?.suggesting == true { self?.stop() } }
        }
        // closed by the user with a model open: not a crash
        c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            UserDefaults.standard.removeObject(forKey: LocalModels.markKey)
            UserDefaults.standard.removeObject(forKey: "localModels.looking")
        }
        c.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.openID != nil { self?.mark("using a local model") } }
        }
    }

    func refresh() {
        here = Set(LocalModel.all.filter(\.isHere).map(\.id))
        let see = Set(LocalModel.all.filter { $0.isHere && $0.hasEyes }.map(\.id))
        let changed = see != seeing
        seeing = see
        // the chats offer the ones that are here
        DispatchQueue.main.async {
            ChatLibrary.shared.refreshLocal()
            if changed { ChatLibrary.shared.objectWillChange.send() }
        }
    }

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

    func canResume(_ m: LocalModel) -> Bool { FileManager.default.fileExists(atPath: (m.isHere ? m.eyesResume : m.resume).path) }

    // how much of the download is done, from 0 to 1
    func done(_ m: LocalModel) -> Double { min(1, Double(progress[m.id] ?? 0) / Double(max(1, goals[m.id] ?? m.total))) }

    func sees(_ m: LocalModel) -> Bool { seeing.contains(m.id) && !failedToSee(m) }
    func failedToSee(_ m: LocalModel) -> Bool {
        blind.contains(m.id) || (m.lookFails > 1 && UserDefaults.standard.integer(forKey: "localModels.detail") == 0)
    }

    func download(_ m: LocalModel) {
        guard downloads[m.id] == nil, !m.isWhole else { return }
        problem = nil
        let free = (try? LocalModel.folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        let need = m.isHere ? m.eyes : m.total
        // the file is written twice for a moment
        guard free > need + 1_000_000_000 else {
            problem = "There isn't enough free space on this iPad for \(m.name) (\(AppMemory.text(need)))."
            return
        }
        goals[m.id] = need
        progress[m.id] = 0
        next(m)
    }

    // the model, then the part that looks at pictures
    private func next(_ m: LocalModel) {
        let eyes = m.isHere
        let before = eyes && goals[m.id] != m.eyes ? m.size : 0
        let d = ModelDownload(m, eyes: eyes, progress: { n in
            Task { @MainActor in LocalModels.shared.wrote(m, before + n) }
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
        if e == nil, !m.isWhole {
            refresh()
            next(m)
            return
        }
        progress[m.id] = nil
        goals[m.id] = nil
        if let e = e, !e.isEmpty { problem = "\(m.name): " + e }
        if downloads.isEmpty { UIApplication.shared.isIdleTimerDisabled = false }
        refresh()
    }

    func pause(_ m: LocalModel) { downloads[m.id]?.pause() }

    func remove(_ m: LocalModel) {
        let go: @MainActor @Sendable () -> Void = {
            for u in [m.local, m.resume, m.eyesLocal, m.eyesResume] { try? FileManager.default.removeItem(at: u) }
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
        engine.stop()                    // a suggestion being written
        mark("opening \(m.name)" + (whenOpen == nil ? "" : " for the suggestions while typing, now off"))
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
        } else {
            openTime = time
            phase = .ready
            used()
        }
        opening?.resume(returning: e)
        opening = nil
        if let w = whenOpen {
            whenOpen = nil
            if e != nil { pausedUntil = Date().addingTimeInterval(300) }
            w(e == nil)
        }
    }

    // MARK: Suggestions while typing (InlineSuggestion.swift)

    private(set) var suggesting = false
    private var whenOpen: ((Bool) -> Void)?
    private var pausedUntil = Date.distantPast       // after a problem with the memory: not again right away

    // the one chosen in Settings; otherwise the one already open, the one used last, or the best that is here
    var modelForSuggestions: LocalModel? {
        let mine = LocalModel.all.filter { here.contains($0.id) }
        func find(_ id: String?) -> LocalModel? { mine.first { $0.id == id } }
        return find(SettingsStore.shared.inlineModel) ?? find(openID)
            ?? find(UserDefaults.standard.string(forKey: "localModels.suggestedWith")) ?? find(LocalModel.best.id) ?? mine.first
    }

    // opens it if needed; false: not now. Only the last request waits
    func prepare(_ m: LocalModel, _ then: @escaping (Bool) -> Void) {
        if phase == .opening {
            let id = openID
            whenOpen = { ok in then(ok && id == m.id) }
            return
        }
        if openID == m.id { then(phase == .ready); return }
        guard phase == .closed || phase == .ready, Date() > pausedUntil, AppMemory.left > 700_000_000, m.isHere else { then(false); return }
        whenOpen = then
        open(m)
    }

    func suggest(_ m: LocalModel, head: String, tail: String, step: @escaping @Sendable (String) -> Bool, done: @escaping @MainActor (LlamaRun) -> Void) {
        guard phase == .ready, openID == m.id else { done(LlamaRun(problem: "Not ready.")); return }
        suggesting = true
        used()
        engine.complete(head, tail, most: 110, step: step) { r in
            Task { @MainActor in
                LocalModels.shared.suggesting = false
                done(r)
            }
        }
    }

    // never a chat that is answering
    func stopSuggesting() { if phase == .ready { engine.stop() } }

    // how long the first line takes: shown in Settings
    func suggested(_ m: LocalModel, in time: Double) {
        let d = UserDefaults.standard
        var all = d.dictionary(forKey: "localModels.suggestTimes") as? [String: Double] ?? [:]
        all[m.id] = all[m.id].map { $0 * 0.8 + time * 0.2 } ?? time
        d.set(all, forKey: "localModels.suggestTimes")
        d.set(m.id, forKey: "localModels.suggestedWith")
    }

    func suggestTime(_ m: LocalModel) -> Double? { (UserDefaults.standard.dictionary(forKey: "localModels.suggestTimes") as? [String: Double])?[m.id] }

    // a model nobody uses leaves the memory after five minutes; after one on an iPad with little of it: with the model
    // open the whole app stops for half a second or more now and then, and opening it again takes a few seconds
    static let restAfter: TimeInterval = ProcessInfo.processInfo.physicalMemory < 6_000_000_000 ? 60 : 300

    private func used() {
        lastUse = Date()
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: LocalModels.restAfter, repeats: false) { _ in
            MainActor.assumeIsolated { if LocalModels.shared.phase == .ready { LocalModels.shared.close() } }
        }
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

    static let system = "You are the assistant of Idle Pro, a code editor for iPad. Answer briefly, in the language of the question. Put code in markdown code blocks."

    // how to write a change: CodeFit puts it in the file, the user accepts it
    static let editing = " When the user asks to change the code, write only the functions or the lines that change, each function complete, in ONE code block; if the file is short write all of it. Never write \"...\" in place of code. Say in one sentence what you changed. The user applies the code with a button."

    // the test of the page
    func ask() {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .ready, !q.isEmpty, let m = openID.flatMap(LocalModel.find) else { return }
        answer = ""
        Task {
            let r = await run(m, m.prompt(LocalModels.system, [LocalModel.Turn(user: true, text: q)]), most: 400) { [weak self] s in self?.answer += s }
            problem = r.problem
        }
    }

    // a chat: the model opens by itself; what comes back is a problem to show, or nil
    func reply(_ m: LocalModel, _ turns: [LocalModel.Turn], text: @escaping @MainActor (String) -> Void) async -> String? {
        guard m.isHere else { return "\(m.name) isn't on this iPad any more: download it again, or choose another model." }
        // the suggestions while typing may be opening it now
        while phase == .opening, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard phase == .closed || phase == .ready else { return "Another chat is using the local model: wait for its answer." }
        let images = turns.flatMap(\.images)
        if !images.isEmpty, AppMemory.left < m.lookMemory(images.count) {
            blind.insert(m.id)
            return LocalModels.cantSee
        }
        if !images.isEmpty, openID != m.id {
            // the engine opens it by itself, after looking at the pictures
            openID = m.id
            openTime = 0
            phase = .ready
        }
        if openID != m.id {
            let e: String? = await withCheckedContinuation { c in
                opening = c
                open(m)
            }
            if let e = e { return e }
            if Task.isCancelled { return nil }
        }
        let system = LocalModels.system + LocalModels.editing + (images.isEmpty ? "" : LocalModels.looking)
        if !images.isEmpty { UserDefaults.standard.set(m.id, forKey: "localModels.looking") }
        defer { UserDefaults.standard.removeObject(forKey: "localModels.looking") }
        let r = await withTaskCancellationHandler {
            await run(m, m.prompt(system, turns), images: images, most: 1500, text: text)
        } onCancel: { [engine] in
            engine.stop()
        }
        if r.closed { close() }
        if r.blind {
            blind.insert(m.id)
            return LocalModels.cantSee + (r.problem.map { " (" + $0 + ")" } ?? "")
        }
        return r.problem
    }

    static let looking = " When there is a picture, look at it carefully before answering. If it shows code or an error, copy the words exactly. If you can't read something, say so."
    static let cantSee = "The model couldn't look at the picture, probably for lack of memory. Press Try Again: you can send the text that iPadOS reads in it."

    private func run(_ m: LocalModel, _ prompt: String, images: [Data] = [], most: Int, text: @escaping @MainActor (String) -> Void) async -> LlamaRun {
        guard phase == .ready else { return LlamaRun(problem: "The model isn't ready.") }
        problem = nil
        engine.stop()                    // a suggestion being written
        phase = .answering
        mark("answering with \(m.name)")
        idle?.invalidate()
        warnings = 0
        peak = AppMemory.used
        least = AppMemory.left
        onText = text
        sampler = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { LocalModels.shared.sample() }
        }
        let words = TextGroups { s in LocalModels.shared.onText?(s) }
        return await withCheckedContinuation { c in
            running = c
            engine.ask(prompt, images: images, model: m.local, eyes: m.eyesLocal, detail: m.detail(images.count), most: most, heat: m.heat, text: { s in
                words.add(s)
            }, done: { r in
                Task { @MainActor in
                    words.flush()
                    LocalModels.shared.answered(m, r)
                }
            })
        }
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
        onText = nil
        used()
        let speed = r.writeTime > 0 ? Double(r.tokens) / r.writeTime : 0
        var parts: [String] = []
        parts.append(m.name + (openTime > 0 ? ": opened in " + String(format: "%.1f s", openTime) : ""))
        parts.append(String(format: "question %d tokens in %.1f s", r.promptTokens, r.promptTime))
        if r.pictures > 0 { parts.append(String(format: r.pictures == 1 ? "%d picture (opened in %.1f s)" : "%d pictures (opened in %.1f s)", r.pictures, r.eyesTime)) }
        parts.append(String(format: "answer %d tokens, %.1f per second", r.tokens, speed))
        parts.append("memory of the app up to \(AppMemory.text(peak)), at least \(AppMemory.text(least)) left")
        if warnings > 0 { parts.append("\(warnings) memory warnings") }
        if r.stopped { parts.append("stopped") }
        note(parts.joined(separator: " · "))
        if r.tokens >= 20 {
            speeds[m.id] = speed
            UserDefaults.standard.set(speeds, forKey: "localModels.speeds")
        }
        running?.resume(returning: r)
        running = nil
    }

    // iPadOS warns every app when the iPad is short of memory, also right after a model of 1 GB is opened. The model is
    // read from its file, so iPadOS can take that memory back by itself: it is closed only if nobody is using it, or if
    // the app is really near its own limit
    private func memoryWarning() {
        warnings += 1
        let left = AppMemory.left
        if phase == .answering, left < 200_000_000 {
            stop()
            problem = "The answer was stopped: there was almost no memory left."
        } else if phase == .ready, left < 300_000_000 || Date().timeIntervalSince(lastUse) > 60 {
            problem = "iPadOS asked for memory: the model was closed. It opens again when you use it."
            pausedUntil = Date().addingTimeInterval(120)
            close()
        }
    }
}

// MARK: The list: in Settings › AI, and on the page of Local AI in the panel of the chats

struct ModelBadge: View {
    let text: String
    let color: UInt32
    var strong = false

    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(strong ? Color.white : Color(hex: color))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color(hex: color).opacity(strong ? 0.9 : 0.16), in: Capsule())
    }
}

struct LocalModelsSection: View {
    @ObservedObject private var models = LocalModels.shared
    @ObservedObject private var library = ChatLibrary.shared
    @State private var unfolded: Set<String> = []
    @FocusState private var focused: Bool

    private var mine: [LocalModel] { LocalModel.all.filter { models.here.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LlamaEngine.included
                 ? "AI models that run on this iPad: they work offline, and nothing you write leaves the device. This iPad has \(LocalModel.deviceMemory) GB of memory."
                 : "The engine of the local models isn't in this build.")
                .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            if let p = models.problem {
                Text(p).font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
                    .agentControl("localModels.problem", p, role: "text", action: nil)
            }
            if !mine.isEmpty {
                heading("ON THIS IPAD")
                ForEach(mine) { m in
                    card(m)
                    if models.openID == m.id, models.phase == .ready || models.phase == .answering { test }
                }
            }
            if library.local != .notSupported {
                heading("BUILT INTO THIS IPAD")
                apple
            }
            if !models.here.contains(LocalModel.best.id) {
                heading("RECOMMENDED")
                card(LocalModel.best)
            }
            heading("ALL THE MODELS")
            VStack(spacing: 8) { ForEach(LocalFamily.all) { f in family(f) } }
            Text("The labels say what a model is made for. In Idle Pro the local models answer in the chats and propose changes to your code, which you accept or discard, and suggest code while you type. The ones with the Vision label also look at the pictures you attach. Models from Hugging Face, each with its own license.")
                .font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            if !models.results.isEmpty { measured }
        }
        .onAppear { library.refreshLocal() }
    }

    // Apple's own model: nothing to download, only on the iPads with Apple Intelligence
    private var apple: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Apple Intelligence").font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
            Text("Apple's model. In the chats it can also open your files, change them and run them.")
                .font(.system(size: 12)).foregroundStyle(VS.fg.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            Text(appleState).font(.system(size: 11)).foregroundStyle(library.local == .available ? VS.descFg : Color(hex: 0xE2C08D))
                .fixedSize(horizontal: false, vertical: true)
            ChipFlow {
                ForEach([LocalModel.Badge.tools, .languages], id: \.self) { b in ModelBadge(text: b.rawValue, color: b.color) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(VS.border, lineWidth: 1))
        .agentControl("localModels.apple", "Apple Intelligence: " + appleState, role: "text", action: nil)
    }

    private var appleState: String {
        switch library.local {
        case .available: return "Ready: choose it as the model of Local AI in a chat."
        case .turnedOff: return "It is off: turn it on in the Settings of the iPad › Apple Intelligence & Siri."
        case .downloading: return "iPadOS is still downloading it: try again later."
        default: return "It can't be used now."
        }
    }

    private func heading(_ t: String) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(VS.descFg)
    }

    // MARK: A family: closed it says what it is, open it shows its models

    private func family(_ f: LocalFamily) -> some View {
        let open = unfolded.contains(f.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button { toggle(f) } label: { familyRow(f, open) }
                .buttonStyle(.plain)
                .agentControl("localModels.family:" + f.id, f.name + " by " + f.maker + ": " + f.about, role: "section",
                              value: open ? "expanded" : "collapsed") { toggle(f) }
            if open { ForEach(f.models) { m in card(m) } }
        }
        .padding(10)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func toggle(_ f: LocalFamily) {
        if unfolded.contains(f.id) { unfolded.remove(f.id) } else { unfolded.insert(f.id) }
    }

    private func familyRow(_ f: LocalFamily, _ open: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(f.name.prefix(1))).font(.system(size: 15, weight: .bold)).foregroundStyle(Color.white)
                .frame(width: 30, height: 30)
                .background(Color(hex: f.color), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(f.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(VS.fg)
                    Text(f.maker).font(.system(size: 11)).foregroundStyle(VS.descFg)
                }
                Text(f.about).font(.system(size: 12)).foregroundStyle(VS.descFg)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                ChipFlow {
                    Text(f.models.count == 1 ? "1 model" : "\(f.models.count) models").font(.system(size: 11)).foregroundStyle(VS.descFg)
                    ForEach(f.badges, id: \.self) { b in ModelBadge(text: b.rawValue, color: b.color) }
                }
            }
            Spacer(minLength: 4)
            Codicon(open ? .chevronDown : .chevronRight, size: 14, color: VS.descFg)
        }
        .contentShape(Rectangle())
    }

    // MARK: A model

    private func card(_ m: LocalModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(m.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(VS.fg)
                Text(AppMemory.text(m.size) + (m.eyes > 0 ? " + " + AppMemory.text(m.eyes) + " for pictures" : ""))
                    .font(.system(size: 11)).foregroundStyle(VS.descFg)
                Spacer(minLength: 4)
            }
            Text(m.about).font(.system(size: 12)).foregroundStyle(VS.fg.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            Text(m.advice).font(.system(size: 11)).foregroundStyle(m.fit == .good ? VS.descFg : Color(hex: 0xE2C08D))
                .fixedSize(horizontal: false, vertical: true)
            if let v = models.speeds[m.id] {
                Text("Measured here: \(Int(v.rounded())) tokens per second.").font(.system(size: 11)).foregroundStyle(VS.descFg)
            }
            ChipFlow {
                if m == LocalModel.best { ModelBadge(text: "Best for this iPad", color: 0x6F5DE5, strong: true) }
                ForEach(m.badges, id: \.self) { b in ModelBadge(text: b.rawValue, color: b.color) }
            }
            if models.progress[m.id] != nil {
                ProgressView(value: models.done(m)).tint(VS.accent)
            }
            HStack(spacing: 8) { buttons(m) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(m == LocalModel.best ? VS.accent.opacity(0.6) : VS.border, lineWidth: 1))
    }

    @ViewBuilder private func buttons(_ m: LocalModel) -> some View {
        let id = "localModels." + m.id
        if models.progress[m.id] != nil {
            Text("\(Int(models.done(m) * 100))%").font(.system(size: 12)).foregroundStyle(VS.descFg)
            SettingsButton(title: "Pause", id: id + "/pause", label: "Pause the download of " + m.name, secondary: true) { models.pause(m) }
        } else if !models.here.contains(m.id) {
            SettingsButton(title: models.canResume(m) ? "Resume" : "Download", id: id + "/download",
                           label: "Download " + m.name + " (" + AppMemory.text(m.total) + ")",
                           enabled: LlamaEngine.included && m.fit != .no) { models.download(m) }
        } else if models.openID == m.id {
            if models.phase == .opening {
                ProgressView().controlSize(.small)
            } else {
                SettingsButton(title: "Close", id: id + "/close", label: "Take " + m.name + " out of the memory", secondary: true) { models.close() }
            }
        } else {
            SettingsButton(title: "Try", id: id + "/open", label: "Open " + m.name + " in the memory, to try it here", secondary: true,
                           enabled: models.phase == .closed || models.phase == .ready) { models.open(m) }
            SettingsButton(title: "Remove", id: id + "/remove", label: "Delete the file of " + m.name, secondary: true,
                           sensitive: true) { models.remove(m) }
        }
        // downloaded before it could look at pictures, or stopped halfway
        if models.progress[m.id] == nil, models.here.contains(m.id), m.eyes > 0, !models.seeing.contains(m.id) {
            SettingsButton(title: models.canResume(m) ? "Resume Pictures" : "Add Pictures", id: id + "/pictures",
                           label: "Download the part of " + m.name + " that looks at pictures (" + AppMemory.text(m.eyes) + ")") { models.download(m) }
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
                Text(models.answer).font(.system(size: 13)).foregroundStyle(VS.fg).copyMenu { models.answer }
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
                Text(r).font(.system(size: 11)).foregroundStyle(VS.descFg).copyMenu { r }
                    .fixedSize(horizontal: false, vertical: true)
                    .agentControl("localModels.result:\(i + 1)", r, role: "text", action: nil)
            }
        }
    }
}
