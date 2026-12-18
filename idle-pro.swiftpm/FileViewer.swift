import SwiftUI
import UIKit

// MARK: - The tab of a file that isn't text (image, audio, video, font, archive, binary, unknown extension)
//
// Like VS Code: "The file is not displayed in the text editor because it is either binary or uses an
// unsupported text encoding", with "Open Anyway" (as text) and a hexadecimal view of the first bytes.
// Images, audio, video, fonts, 3D models, SQLite databases and archives have a real preview (Previews.swift),
// with a small bar on top: what the file is, Show Hex, Share. The rest shows the message.

struct FileViewer: View {
    let path: String
    @ObservedObject var ws: Workspace
    @State private var size: Int64?
    @State private var looksText = false
    @State private var hex: [String]?
    @State private var loadingHex = false

    private var kind: FileKind { FileTypes.kind(path) }
    private var name: String { Workspace.displayName(path) }
    private var key: String { "viewer:" + path }

    enum Preview { case image, media, font, model, sqlite, archive, pdf }

    // the preview this file has, if any
    static func preview(_ path: String) -> Preview? {
        let e = Workspace.ext(path)
        if ["sqlite", "sqlite3", "db", "db3", "sdb"].contains(e) { return .sqlite }
        switch FileTypes.kind(path) {
        case .pdf: return .pdf
        case .image: return .image
        case .audio, .video: return .media
        case .font: return .font
        case .model3D: return .model
        case .archive: return .archive
        default: return nil
        }
    }

    var body: some View {
        Group {
            if let lines = hex {
                hexView(lines)
            } else if let p = FileViewer.preview(path) {
                VStack(spacing: 0) {
                    previewBar
                    VS.border.frame(height: 1)
                    previewView(p)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                message
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VS.editor)
        .task(id: path) { await inspect() }
    }

    // MARK: The preview

    @ViewBuilder
    private func previewView(_ p: Preview) -> some View {
        let u = ws.absoluteURL(path)
        switch p {
        case .image: ImagePreview(url: u)
        case .media: MediaPreview(url: u)
        case .font: FontPreview(url: u)
        case .model: ModelPreview(url: u)
        case .sqlite: SQLitePreview(url: u)
        case .archive: ArchivePreview(path: path, ws: ws)
        case .pdf: PDFPreview(url: u, key: ws.fileKey(path))
        }
    }

    private var previewBar: some View {
        HStack(spacing: 6) {
            let st = FileIcon.style(for: path)
            Codicon(st.0, size: 14, color: st.1)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
                .lineLimit(1)
            if loadingHex { ProgressView().controlSize(.small) }
            Spacer(minLength: 0)
            if kind == .pdf { PDFPageControls(key: ws.fileKey(path)) }
            ActionButton(icon: .fileBinary, help: "Show Hex", agentID: "viewer.hex.show") { Task { await loadHex() } }
            ActionButton(icon: .linkExternal, help: "Share…", agentID: "viewer.share") { share() }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(VS.editor)
        .agentControl(key, "\(name): \(subtitle), preview", role: "text", enabled: false, action: nil)
    }

    // MARK: The message

    private var message: some View {
        VStack(spacing: 14) {
            let st = FileIcon.style(for: path)
            Codicon(st.0, size: 48, color: st.1)
            Text(name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(VS.fg)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(VS.descFg)
            Text(explanation)
                .font(.system(size: 13))
                .foregroundStyle(VS.fg.opacity(0.85))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            HStack(spacing: 8) {
                VSButton(title: "Open Anyway", secondary: !looksText) { ws.openAsText(path) }
                VSButton(title: "Show Hex", secondary: true) { Task { await loadHex() } }
                VSButton(title: "Share…", secondary: true) { share() }
            }
            .padding(.top, 4)
            if loadingHex {
                ProgressView().controlSize(.small)
            }
        }
        .padding(24)
        .agentControl(key, "\(name): \(subtitle). \(explanation)", role: "text", enabled: false, action: nil)
    }

    private var subtitle: String {
        var parts = [FileTypes.displayName(path)]
        if let s = size { parts.append(ByteCountFormatter.string(fromByteCount: s, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    private var explanation: String {
        if looksText {
            return "This file seems to be text, but its type is unknown. Open Anyway shows it in the editor (and every file with this extension from now on)."
        }
        switch kind {
        case .image: return "This is an image. Its preview isn't available yet: you can share it or look at its bytes."
        case .audio: return "This is an audio file. Playing it isn't available yet: you can share it or look at its bytes."
        case .video: return "This is a video. Playing it isn't available yet: you can share it or look at its bytes."
        case .font: return "This is a font. Its preview isn't available yet: you can share it or look at its bytes."
        case .archive: return "This is an archive. Opening it isn't available yet: you can share it or look at its bytes."
        case .model3D: return "This is a 3D model. Its preview isn't available yet: you can share it or look at its bytes."
        case .pdf: return "This is a PDF. It can't be shown: you can share it or look at its bytes."
        case .binary, .text:
            return "The file is not displayed in the text editor because it is either binary or uses an unsupported text encoding."
        }
    }

    // MARK: The bytes

    private func hexView(_ lines: [String]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("\(name) — first \(ByteCountFormatter.string(fromByteCount: Int64(min(Int(size ?? 0), FileViewer.hexLimit)), countStyle: .file))")
                    .font(.system(size: 12))
                    .foregroundStyle(VS.descFg)
                    .lineLimit(1)
                Spacer(minLength: 0)
                ActionButton(icon: .close, help: "Close the Hex View", agentID: "viewer.hexClose") { hex = nil }
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            VS.border.frame(height: 1)
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i])
                            .font(MonoFont.font(12))
                            .foregroundStyle(VS.fg)
                            .fixedSize()
                            .frame(height: 18, alignment: .leading)
                    }
                }
                .padding(12)
            }
            .agentControl("viewer.hex", "Hex view of \(name): \(lines.prefix(4).joined(separator: " / "))", role: "text",
                          enabled: false, action: nil)
        }
    }

    static let hexLimit = 64 * 1024

    private func inspect() async {
        let u = ws.absoluteURL(path)
        let (s, text) = await Task.detached(priority: .utility) { () -> (Int64?, Bool) in
            var s: Int64?
            if let v = try? u.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey]) {
                s = Int64(v.totalFileSize ?? v.fileSize ?? 0)
            }
            let known = FileTypes.kindByExt[Workspace.ext(u.path)] != nil
            // only an unknown extension is looked at: an image or a zip is never "text"
            let t = !known && Workspace.isOnDevice(u) && FileTypes.looksLikeText(u)
            return (s, t)
        }.value
        size = s
        looksText = text
    }

    private func loadHex() async {
        loadingHex = true
        let u = ws.absoluteURL(path)
        let limit = FileViewer.hexLimit
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            var out: Data?
            var err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &err) { real in
                if let h = try? FileHandle(forReadingFrom: real) {
                    out = try? h.read(upToCount: limit)
                    try? h.close()
                }
            }
            return out
        }.value
        loadingHex = false
        guard let d = data else {
            ws.notice = "Couldn't read \(name)."
            return
        }
        hex = FileViewer.hexLines(d)
    }

    // "00000000  48 65 6c 6c 6f 20 77 6f  72 6c 64 0a 00 01 02 03  |Hello world.....|"
    static func hexLines(_ d: Data) -> [String] {
        let bytes = [UInt8](d)
        var out: [String] = []
        out.reserveCapacity(bytes.count / 16 + 1)
        let digits = Array("0123456789abcdef")
        var i = 0
        while i < bytes.count {
            var line = String(format: "%08x  ", i)
            var ascii = ""
            for j in 0..<16 {
                if i + j < bytes.count {
                    let b = bytes[i + j]
                    line.append(digits[Int(b >> 4)])
                    line.append(digits[Int(b & 15)])
                    line.append(" ")
                    ascii.append(b >= 32 && b < 127 ? Character(UnicodeScalar(b)) : ".")
                } else {
                    line += "   "
                }
                if j == 7 { line += " " }
            }
            out.append(line + " |" + ascii + "|")
            i += 16
        }
        if out.isEmpty { out = ["(empty file)"] }
        return out
    }

    // MARK: Share (AirDrop, Save to Files, open in another app…)

    private func share() {
        guard let top = Prompt.topController() else { return }
        let vc = UIActivityViewController(activityItems: [ws.absoluteURL(path)], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: 60, width: 1, height: 1)
        }
        top.present(vc, animated: true)
    }
}

extension Workspace {
    // "Open Anyway": this extension (or this name, for a file without one) opens as text from now on
    func openAsText(_ path: String) {
        var a = FileTypes.textAssociations
        a.insert(FileTypes.associationKey(path))
        FileTypes.textAssociations = a
        refresh()           // the file moves from the other files to the text files
        open(path)
    }
}
