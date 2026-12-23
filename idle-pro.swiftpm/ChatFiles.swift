import SwiftUI
import UIKit
import PDFKit
import ImageIO

// MARK: - The files attached to a question of the chats (+ next to the open file; 23 Dec, asked by Tommaso)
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
    }

    static let textLimit = 60_000

    // what a provider takes in one request, in bytes before base64 (which adds a third)
    private static func limit(_ a: AIAgent) -> Int {
        switch a {
        case .claude: return 20_000_000
        case .chatGPT: return 30_000_000
        case .gemini: return 13_000_000
        case .localAI: return 0
        }
    }

    // audio and video that Gemini reads
    private static let media: [String: String] = [
        "mp3": "audio/mp3", "wav": "audio/wav", "aac": "audio/aac", "flac": "audio/flac", "ogg": "audio/ogg", "aiff": "audio/aiff",
        "mp4": "video/mp4", "mov": "video/mov", "webm": "video/webm", "mpg": "video/mpg", "mpeg": "video/mpeg"
    ]

    // does this AI get the content of the file? (else only its name)
    static func canSee(_ path: String, _ a: AIAgent) -> Bool {
        switch FileTypes.kind(path) {
        case .text, .pdf: return true
        case .image: return a != .localAI
        case .audio, .video: return a == .gemini && media[Workspace.ext(path)] != nil
        default: return false
        }
    }

    // Reads the files away from the interface: the text to add to the question, and the parts for the provider
    static func load(_ list: [Source], for a: AIAgent, canRun: Bool) async -> (text: String, parts: [ChatFilePart]) {
        guard !list.isEmpty else { return ("", []) }
        return await Task.detached(priority: .userInitiated) { read(list, a, canRun) }.value
    }

    private static func read(_ list: [Source], _ a: AIAgent, _ canRun: Bool) -> (text: String, parts: [ChatFilePart]) {
        var text = ""
        var parts: [ChatFilePart] = []
        var room = limit(a)
        // the local AI remembers little
        let most = a == .localAI ? max(600, 3000 / list.count) : textLimit
        for s in list {
            let kind = FileTypes.kind(s.path)
            let name = (s.path as NSString).lastPathComponent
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
            guard canSee(s.path, a), size < 200_000_000, let d = Workspace.coordReadData(s.url) else {
                text += note(s, size, canRun)
                continue
            }
            switch kind {
            case .image:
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
            + (canRun ? "Open it with run_python: open(\"\(s.path)\", \"rb\"), zipfile, sqlite3… (up to 50 MB)."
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

// MARK: - The list of the files (over the box of the chat): a search, and a tap to add or remove

struct ChatFilePicker: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var ws: Workspace
    @State private var query = ""
    @FocusState private var focused: Bool

    private var all: [String] {
        let list = (ws.names + ws.documents).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? list : list.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        let list = all
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Codicon(.search, size: 13, color: VS.descFg)
                TextField("", text: $query, prompt: Text("Search files to add").foregroundStyle(VS.descFg))
                    .font(.system(size: 12)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused)
                    .onSubmit { if let f = list.first { toggle(f) } }
                    .agentField("chat.attachSearch", "Search the files to add to the question", text: $query,
                                submit: { if let f = all.first { toggle(f) } }, focus: { focused = true })
                ActionButton(icon: .close, help: "Close the list of the files", size: 20, iconSize: 13,
                             agentID: "chat.attachClose") { store.pickingFiles = false }
            }
            if list.isEmpty {
                Text("No matching files").font(.system(size: 12)).foregroundStyle(VS.descFg).padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(list, id: \.self) { p in row(p) }
                    }
                }
                .frame(height: min(CGFloat(list.count) * 24, 216))
            }
            VS.border.frame(height: 1)
        }
    }

    private func row(_ p: String) -> some View {
        let on = store.files.contains(p)
        let folder = Workspace.parent(p)
        return HStack(spacing: 6) {
            Group { if on { Codicon(.check, size: 13, color: VS.accent) } else { Color.clear } }.frame(width: 14, height: 14)
            FileIcon(path: p, size: 13)
            Text(Workspace.displayName(p)).font(.system(size: 12)).foregroundStyle(VS.fg).lineLimit(1)
            Text(folder).font(.system(size: 11)).foregroundStyle(VS.descFg).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 24)
        .contentShape(Rectangle())
        .listRow(selected: on)
        .onTapGesture { toggle(p) }
        .agentControl("chat.attachFile:" + p, (on ? "Remove from the question: " : "Add to the question: ") + p, role: "item",
                      selected: on) { toggle(p) }
    }

    private func toggle(_ p: String) {
        if store.files.contains(p) { store.removeFile(p) } else { store.addFile(p) }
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
