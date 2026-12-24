import UIKit
import PDFKit
import Vision
import Speech
import ImageIO

// MARK: - Extensions: idle.vision and idle.speech (24 Dec, for MarkItDown)
// The text of a picture or of a scanned page (Vision), and what is said in an audio or video file (Speech): both of
// iPadOS. The OCR is always on the iPad; the speech too when iPadOS has that language on it.

extension ExtensionHost {
    func mediaCall(_ ext: String, _ m: String, _ a: [Any]) -> (handled: Bool, value: Any?) {
        guard m == "recognizeText" || m == "transcribe" else { return (false, nil) }
        guard let p = ExtensionHost.insideFolder(a.first as? String ?? ""), !p.isEmpty, let ws = ws,
              ws.isListed(p) else { return (true, ExtFail(message: "There is no such file in the folder.")) }
        return (true, ExtensionHost.later)
    }

    @MainActor func mediaLater(_ ext: String, _ m: String, _ a: [Any]) async -> Any? {
        guard let p = ExtensionHost.insideFolder(a.first as? String ?? ""), let ws = ws else { return nil }
        let o = (a.count > 1 ? a[1] as? [String: Any] : nil) ?? [:]
        guard let data = await ExtensionHost.readData(ws.absoluteURL(p)) else { return ExtFail(message: "Couldn't read \(p).") }
        if m == "recognizeText" {
            let page = (o["page"] as? NSNumber)?.intValue ?? 0
            let pdf = Workspace.ext(p) == "pdf"
            let r: [String: Any]? = await withCheckedContinuation { c in
                DispatchQueue.global(qos: .userInitiated).async {
                    c.resume(returning: autoreleasepool { MediaText.recognize(data, pdf: pdf, page: page) })
                }
            }
            if let r = r { return r }
            return ExtFail(message: "Couldn't read the picture.")
        }
        switch await MediaText.transcribe(data, ext: Workspace.ext(p), language: o["language"] as? String ?? "") {
        case .success(let t): return ["text": t]
        case .failure(let e): return ExtFail(message: e.message)
        }
    }
}

enum MediaText {
    struct Failure: Error { let message: String }

    // MARK: The text of a picture → lines with their place, in points from the top left

    static func recognize(_ data: Data, pdf: Bool, page: Int) -> [String: Any]? {
        var image: CGImage?
        var size = CGSize(width: 600, height: 800)
        if pdf {
            guard let doc = PDFDocument(data: data), let p = doc.page(at: page) else { return nil }
            let box = p.bounds(for: .cropBox)
            let turned = p.rotation % 180 != 0
            size = turned ? CGSize(width: box.height, height: box.width) : box.size
            guard size.width > 1, size.height > 1 else { return nil }
            let k = min(4, 2600 / max(size.width, size.height))
            image = p.thumbnail(of: CGSize(width: size.width * k, height: size.height * k), for: .cropBox).cgImage
        } else {
            guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                      kCGImageSourceThumbnailMaxPixelSize: 3200]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary)
            if let i = image, i.width > 0 { size = CGSize(width: 600, height: 600 * CGFloat(i.height) / CGFloat(i.width)) }
        }
        guard let cg = image else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request]) } catch { return nil }
        var lines: [[String: Any]] = []
        for r in request.results ?? [] {
            guard let t = r.topCandidates(1).first, t.confidence > 0.25 else { continue }
            if t.string.count < 3 && t.confidence < 0.4 { continue }      // an icon read as a letter
            let b = r.boundingBox                                    // from 0 to 1, from the bottom left
            lines.append(["text": t.string, "x": Double(b.minX * size.width), "y": Double((1 - b.maxY) * size.height),
                          "w": Double(b.width * size.width), "h": Double(b.height * size.height)])
        }
        return ["lines": lines, "width": Double(size.width), "height": Double(size.height)]
    }

    // The same as plain text, for an AI that can't look at pictures: the pieces of a row together, and the spaces at the
    // start of the lines (they count in code). nil: the picture couldn't be read
    static func plain(_ data: Data) -> String? {
        guard let r = recognize(data, pdf: false, page: 0), let list = r["lines"] as? [[String: Any]] else { return nil }
        struct Piece { let text: String; let x, y, w, h: Double }
        let pieces = list.compactMap { l -> Piece? in
            guard let t = l["text"] as? String, !t.isEmpty, let x = l["x"] as? Double, let y = l["y"] as? Double,
                  let w = l["w"] as? Double, let h = l["h"] as? Double else { return nil }
            return Piece(text: t, x: x, y: y, w: w, h: h)
        }.sorted { $0.y < $1.y }
        guard let left = pieces.map(\.x).min() else { return "" }
        var rows: [[Piece]] = []
        for p in pieces {
            if let f = rows.last?.first, abs((p.y + p.h / 2) - (f.y + f.h / 2)) < min(p.h, f.h) * 0.5 {
                rows[rows.count - 1].append(p)
            } else {
                rows.append([p])
            }
        }
        let widths = pieces.filter { $0.text.count > 3 }.map { $0.w / Double($0.text.count) }.sorted()
        let letter = max(0.5, widths.isEmpty ? 6 : widths[widths.count / 2])
        return rows.map { row in
            let r = row.sorted { $0.x < $1.x }
            let spaces = min(40, Int(((r[0].x - left) / letter).rounded()))
            return String(repeating: " ", count: max(0, spaces)) + r.map(\.text).joined(separator: "  ")
        }.joined(separator: "\n")
    }

    // MARK: What is said in an audio or video file

    private static func allowed() async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { s in c.resume(returning: s == .authorized) }
        }
    }

    // the pieces of a long recording: iPadOS closes one at every pause
    private final class Listener {
        var pieces: [String] = []
        var last = ""
        var answered = false
        var task: SFSpeechRecognitionTask?
        var recognizer: SFSpeechRecognizer?
    }

    @MainActor static func transcribe(_ data: Data, ext: String, language: String) async -> Result<String, Failure> {
        // without this line in the Info.plist (a Swift Playgrounds build) iPadOS would close the app
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
            return .failure(Failure(message: "the speech recognition isn't in this version of Idle Pro"))
        }
        guard await allowed() else {
            return .failure(Failure(message: "allow the speech recognition in Settings › Apps › Idle Pro"))
        }
        let locale = language.isEmpty ? Locale.current : Locale(identifier: language)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            return .failure(Failure(message: "this language isn't available now (\(locale.identifier))"))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("listen-" + UUID().uuidString + "." + ext)
        guard (try? data.write(to: file)) != nil else { return .failure(Failure(message: "there is no space on the iPad")) }
        defer { try? FileManager.default.removeItem(at: file) }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let l = Listener()
        l.recognizer = recognizer
        return await withCheckedContinuation { (c: CheckedContinuation<Result<String, Failure>, Never>) in
            func answer(_ r: Result<String, Failure>) {
                guard !l.answered else { return }
                l.answered = true
                l.task?.cancel()
                c.resume(returning: r)
            }
            func text() -> String {
                (l.pieces + (l.last.isEmpty ? [] : [l.last])).joined(separator: "\n\n")
            }
            l.task = recognizer.recognitionTask(with: request) { result, error in
                if let r = result {
                    l.last = r.bestTranscription.formattedString
                    if r.speechRecognitionMetadata != nil, !l.last.isEmpty {
                        if l.pieces.last != l.last { l.pieces.append(l.last) }
                        l.last = ""
                    }
                    if r.isFinal { answer(.success(text())) }
                }
                if let e = error {
                    let t = text()
                    answer(t.isEmpty ? .failure(Failure(message: e.localizedDescription)) : .success(t))
                }
            }
            // a recording that never ends: what there is after 15 minutes
            DispatchQueue.main.asyncAfter(deadline: .now() + 900) { answer(.success(text())) }
        }
    }
}
