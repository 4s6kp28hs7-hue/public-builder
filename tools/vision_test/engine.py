# The engine of the app (LlamaEngine and LocalModel in LocalModels.swift) as a command for the Mac: engine.py > main.swift
import re
s = open("idle-pro.swiftpm/LocalModels.swift").read()
engine = s[s.index("struct LlamaRun: Sendable {"):s.index("// MARK: The download: it goes on")]
print('''import Foundation
import ImageIO
import QuartzCore
import llama
enum AppMemory {
    static var left: Int64 { 0 }
    static func text(_ n: Int64) -> String { "\\(n)" }
}
enum LocalModels { static let markKey = "test.mark" }
enum LaunchGuard { static func crash(_ t: String) { print("ABORT", t) } }
''')
print(engine)
print('''
setvbuf(stdout, nil, _IONBF, 0)
let a = CommandLine.arguments
let engine = LlamaEngine()
let end = DispatchSemaphore(value: 0)
engine.open(URL(fileURLWithPath: a[1])) { e in print("open:", e ?? "ok"); end.signal() }
end.wait()
for i in stride(from: 4, to: a.count - 1, by: 2) {
    let d = try! Data(contentsOf: URL(fileURLWithPath: a[i]))
    let q = "<|im_start|>system\\nYou are the assistant of a code editor. Answer briefly, in the language of the question.<|im_end|>\\n<|im_start|>user\\n<__media__>\\n" + a[i + 1] + "<|im_end|>\\n<|im_start|>assistant\\n<think>\\n\\n</think>\\n\\n"
    print("===", a[i])
    engine.ask(q, images: [d], model: URL(fileURLWithPath: a[1]), eyes: URL(fileURLWithPath: a[2]), detail: Int32(a[3])!, most: 400, heat: 0.1, text: { print($0, terminator: "") }, done: { r in
        print("\\n--- tokens \\(r.promptTokens) read in \\(r.promptTime) eyes \\(r.eyesTime) problem \\(r.problem ?? "none") blind \\(r.blind)")
        end.signal()
    })
    end.wait()
}
''')
