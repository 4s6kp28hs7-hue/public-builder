import SwiftUI
import UIKit
import PDFKit
import ImageIO

// MARK: - The files attached to a question of the chats (+ in ChatAttach.swift; 23 Dec, asked by Tommaso)
// Any file of the folder. The text files go in the question; pictures (also HEIC, TIFF… turned into JPEG or PNG) and
// PDFs go as they are to the AIs that read them; Gemini also takes audio and video. The other files (archives, Office
// documents, databases…) are given by name, size and path: in Agent mode the AI opens them with Python.

struct ChatFilePart: Sendable {
    enum Kind: Sendable { case image, document }
    let kind: Kind
    let name: String
    let mime: String
    let data: String             // base64
}

enum ChatFiles {
    struct Source: Sendable {
        let path: String
        let url: URL
        let text: String?        // the text in the editor, when it's in memory (it may not be saved yet)
        var outside = false      // a copy of a file of the Files app or a screenshot: not in the folder
    }

    static let textLimit = 60_000
    static let allTextLimit = 400_000        // many files (a folder of the Files app): the rest is given by name

    // what a provider takes in one request, in bytes before base64 (which adds a third)
    private static func limit(_ a: AIAgent) -> Int {
        switch a {
        case .claude: return 20_000_000
        case .chatGPT: return 30_000_000
        case .gemini: return 13_000_000
        case .localAI: return 30_000_000         // only the pictures, for the models that look at them
        }
    }

    // audio and video that Gemini reads
    private static let media: [String: String] = [
        "mp3": "audio/mp3", "wav": "audio/wav", "aac": "audio/aac", "flac": "audio/flac", "ogg": "audio/ogg", "aiff": "audio/aiff",
        "mp4": "video/mp4", "mov": "video/mov", "webm": "video/webm", "mpg": "video/mpg", "mpeg": "video/mpeg"
    ]

    // does this AI get the content of the file? (else only its name); eyes: this model looks at pictures
    static func canSee(_ path: String, _ a: AIAgent, eyes: Bool) -> Bool {
        switch FileTypes.kind(path) {
        case .text, .pdf: return true
        case .image: return eyes
        case .audio, .video: return a == .gemini && media[Workspace.ext(path)] != nil
        default: return false
        }
    }

    // Reads the files away from the interface: the text to add to the question, and the parts for the provider
    // readPictures: the user wants the text of the pictures, for an AI that can't look at them
    static func load(_ list: [Source], for a: AIAgent, canRun: Bool, eyes: Bool, readPictures: Bool) async -> (text: String, parts: [ChatFilePart]) {
        guard !list.isEmpty else { return ("", []) }
        return await Task.detached(priority: .userInitiated) { read(list, a, canRun, eyes, readPictures) }.value
    }

    private static func read(_ list: [Source], _ a: AIAgent, _ canRun: Bool, _ eyes: Bool, _ readPictures: Bool) -> (text: String, parts: [ChatFilePart]) {
        var text = ""
        var parts: [ChatFilePart] = []
        var room = limit(a)
        // the local AI remembers little
        let most = a == .localAI ? max(600, 3000 / list.count) : textLimit
        for s in list {
            let kind = FileTypes.kind(s.path)
            let name = (s.path as NSString).lastPathComponent
            if text.count > allTextLimit {
                text += "\n\n<attached_file path=\"\(s.path)\">left out: too much text in this message</attached_file>"
                continue
            }
            func inText(_ t: String, _ what: String) {
                let cut = t.count > most
                text += "\n\n<attached_file path=\"\(s.path)\"\(what)>\n\(t.prefix(most))\n</attached_file>"
                if cut { text += "\n(only the first \(most) characters of \(name) are here)" }
            }
            func attached(_ d: Data, _ k: ChatFilePart.Kind, _ mime: String, _ what: String) {
                room -= d.count
                parts.append(ChatFilePart(kind: k, name: name, mime: mime, data: d.base64EncodedString()))
                text += "\n\n<attached_file path=\"\(s.path)\">\(what), in this message</attached_file>"
            }
            if kind == .text {
                if let t = s.text ?? Workspace.coordRead(s.url) { inText(t, "") } else { text += note(s, nil, canRun) }
                continue
            }
            let size = (try? s.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            // too big to be read whole here: by name
            let seen = canSee(s.path, a, eyes: eyes) || (kind == .image && readPictures)
            guard seen, size < 200_000_000, let d = Workspace.coordReadData(s.url) else {
                text += note(s, size, canRun)
                continue
            }
            switch kind {
            case .image where !eyes:
                guard let t = autoreleasepool(invoking: { MediaText.plain(d) }) else { text += note(s, size, canRun); continue }
                if t.isEmpty {
                    text += "\n\n<attached_file path=\"\(s.path)\">A picture you can't see: no text was found in it. Say so to the user.</attached_file>"
                } else {
                    inText(t, " type=\"the text read in a picture you can't see: letters can be wrong\"")
                }
            case .image:
                // a small model remembers little: a few pictures
                if a == .localAI, parts.count >= LocalModel.mostPictures {
                    text += "\n\n<attached_file path=\"\(s.path)\">left out: at most \(LocalModel.mostPictures) pictures in a message</attached_file>"
                    continue
                }
                if let (img, mime) = picture(d), img.count <= room { attached(img, .image, mime, "a picture") } else { text += note(s, size, canRun) }
            case .pdf:
                if d.count <= room, a != .localAI {
                    attached(d, .document, "application/pdf", "a PDF")
                } else if let t = PDFDocument(data: d)?.string, !t.isEmpty {
                    inText(t, " type=\"the text of a PDF\"")
                } else {
                    text += note(s, size, canRun)
                }
            default:
                if d.count <= room, let mime = media[Workspace.ext(s.path)] {
                    attached(d, .document, mime, "an audio or video file")
                } else {
                    text += note(s, size, canRun)
                }
            }
        }
        return (text, parts)
    }

    private static func note(_ s: Source, _ size: Int?, _ canRun: Bool) -> String {
        let bytes = size.map { ", " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
        return "\n\n<attached_file path=\"\(s.path)\">Its content is NOT in this message (type or size\(bytes)). "
            + (s.outside ? "It isn't in the open folder, so you can't open it: if you need it, ask the user to add it to the folder."
               : canRun ? "Open it with run_python: open(\"\(s.path)\", \"rb\"), zipfile, sqlite3… (up to 50 MB)."
                      : "In Ask mode you can't open it: if you need it, say so and suggest the Agent mode.")
            + "</attached_file>"
    }

    // A picture the providers accept: at most 2000 pixels on the long side, JPEG (PNG if it has transparent parts)
    private static func picture(_ d: Data) -> (Data, String)? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2000]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        let img = UIImage(cgImage: cg)
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        if !opaque.contains(cg.alphaInfo), let png = img.pngData(), png.count < 3_500_000 { return (png, "image/png") }
        return img.jpegData(compressionQuality: 0.85).map { ($0, "image/jpeg") }
    }
}

// The chips of the box, on as many lines as they need
struct ChipFlow: Layout {
    var spacing: CGFloat = 4

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], sizes: [CGSize], size: CGSize) {
        var points: [CGPoint] = []
        var sizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for v in subviews {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + s.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            sizes.append(s)
            x += s.width + spacing
            line = max(line, s.height)
            widest = max(widest, x - spacing)
        }
        return (points, sizes, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? 400, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = place(bounds.width, subviews)
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + p.points[i].x, y: bounds.minY + p.points[i].y),
                    proposal: ProposedViewSize(p.sizes[i]))
        }
    }
}
